"""Check and optionally package a reviewed, source-only working tree."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
# Only these two reviewed, metadata-free fixture captures can enter source ZIPs.
SCREENSHOTS = {
    "assets/dashboard.png": "2fc88d90d5bd72927578752f0304afa915006b323d7765623178732cb65a5f4f",
    "assets/threads.png": "28b6318b092ba8db6560a050d12efb7acf5b8384756ee37e02e585bf570bc845",
}
# Review additions here. Never recurse through the checkout or export Git refs.
FILES = """
.github/workflows/release.yml .gitignore AGENTS.md CHANGELOG.md CONTRIBUTING.md
LICENSE Makefile README.md RELEASING.md THIRD_PARTY_NOTICES.md assets/icon.svg
Sources/Info.plist Sources/main.swift Sources/Attribution.swift
Sources/CacheMonitor.swift Sources/EnvironmentCache.swift Sources/ModelRates.swift
Sources/PersonalUsage.swift Sources/Provider.swift Sources/ThreadUsage.swift Sources/Reviews.swift Sources/InFlight.swift Sources/MainHistory.swift Sources/FlightBridge.swift
Tests/Cache.swift Tests/Layout.swift Tests/FlightLayout.js Tests/Threads.swift Tests/FlightRecords.swift
Tests/attribution.test.js Tests/limits.test.js Tests/test_release.py
Tools/review_gate.py Tests/test_review_gate.py Tools/QuitBuild.swift Tools/Icon.swift Tools/release.py Tools/package_app.py Tools/prepare_release.py
Web/attribution.js Web/dashboard.js Web/index.html Web/limits.js Web/style.css Web/threads.js Web/reviews.js Web/flight.css Web/flight.js
""".split() + list(SCREENSHOTS)

# Conservative tripwires for accidental pastes. Diagnostics never echo matches.
CHECKS = {
    "absolute user or machine path": r"/(?:Users|Volumes|home|private/var/folders|private/tmp|opt/homebrew)/|[A-Z]:\\Users\\",
    "email": r"[\w.+-]+@(?!(?:example\.(?:com|org|net|invalid)|[\w.-]+\.invalid)\b)[\w.-]+\.\w+",
    "UUID": r"\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b",
    "account or environment ID": r"""(?:environment|account|workspace|user)[_-]?id["']?\s*[:=]\s*["'](?!private-workspace["'])[\w.-]+""",
    "credential": r"-----BEGIN [\w ]*PRIVATE KEY-----|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|ASIA|eyJ)[\w.-]{12,}"
                  r"|\bbearer\s+\S{8,}|://[^/\s]+:[^/\s]+@",
    "sensitive assignment": r"""\b(?:api[_-]?key|password|(?:access|refresh|auth)[_-]?token|client[_-]?secret)["']?\s*[:=]\s*["']?[\w./+-]+""",
    "raw event": r"^\s*\[\d{4}-\d\d-\d\dT.+\]\s+\w+:\s*\{",
}
RUNTIME = (r"(?:https?|wss?)://|\b(?:URLSession|NWConnection|Process|openApplication|"
           r"XMLHttpRequest|WebSocket|EventSource|sendBeacon|fetch|posix_spawn|popen)\b")


def collect(root):
    files = {}
    for name in FILES:
        path = root / name
        if any((root / part).is_symlink() for part in Path(name).parents) or path.is_symlink() or not path.is_file():
            raise ValueError(f"{name}: missing or unsafe source file")
        data = path.read_bytes()
        if name in SCREENSHOTS:
            if hashlib.sha256(data).hexdigest() != SCREENSHOTS[name]:
                raise ValueError(f"{name}: screenshot changed, review for private data")
            files[name] = data
            continue
        if b"\0" in data:
            raise ValueError(f"{name}: unexpected binary")
        rules = CHECKS.copy()
        if (name.endswith(".swift") and name.startswith("Sources/")) or name.startswith("Web/"):
            rules["review network or process access"] = RUNTIME
        for number, line in enumerate(data.decode("utf-8").splitlines(), 1):
            for reason, pattern in rules.items():
                if reason == "raw event" and name == "Tests/Threads.swift" and line.lstrip().startswith("[2026-01-01T12:00:"):
                    continue  # Known synthetic event fixtures.
                if re.search(pattern, line, re.I):
                    raise ValueError(f"{name}:{number}: {reason}")
        files[name] = data
    policy = (b"<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; "
              b"connect-src 'none'; base-uri 'none'; form-action 'none'; "
              b"script-src 'self'; style-src 'self' 'unsafe-inline'\">")
    if policy not in files["Web/index.html"]:
        raise ValueError("Review the WebKit content security policy")
    return files


def release_notes(files, tag):
    version = plistlib.loads(files["Sources/Info.plist"])["CFBundleShortVersionString"]
    if not re.fullmatch(r"(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}", version) or tag != "v" + version:
        raise ValueError("Tag must match the app version as vMAJOR.MINOR.PATCH")
    changelog = files["CHANGELOG.md"].decode()
    heading = re.search(r"^## (.+)$", changelog, re.M)
    if not heading or not re.fullmatch(re.escape(version) + r" - \d{4}-\d{2}-\d{2}", heading[1]):
        raise ValueError("First changelog entry must match the app version and include a date")
    notes = changelog[heading.end():].split("\n## ", 1)[0].strip()
    if not notes:
        raise ValueError("Missing release notes")
    return notes + "\n"


def check_index(root, files):
    def git(*args, data=None):
        return subprocess.check_output(["git", *args], cwd=root, input=data, stderr=subprocess.DEVNULL)

    entries = git("ls-files", "--stage", "-z").split(b"\0")[:-1]
    expected = {b"100644 " + git("hash-object", "--stdin", data=data).strip() + b" 0\t" + name.encode()
                for name, data in files.items()}
    if set(entries) != expected:
        raise ValueError("Git index differs from the reviewed file list, modes or contents")


def archive(root, files, tag=None):
    notes = release_notes(files, tag) if tag is not None else None
    directory = root / ".build"
    if directory.is_symlink():
        raise ValueError("Unsafe build directory")
    directory.mkdir(exist_ok=True)
    stem = "usage-dashboard" + (f"-{tag}" if tag else "")
    target = directory / f"{stem}-source.zip"
    # Write exactly the bytes checked above. ZipInfo omits local times and xattrs.
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        path = Path(temp) / target.name
        with zipfile.ZipFile(path, "w") as output:
            for name, data in files.items():
                info = zipfile.ZipInfo(stem + "/" + name)
                info.external_attr = 0o100644 << 16
                output.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
        if notes:
            checksum = hashlib.sha256(path.read_bytes()).hexdigest()
            (Path(temp) / (target.name + ".sha256")).write_text(f"{checksum}  {target.name}\n")
            (Path(temp) / "release-notes.md").write_text(notes, encoding="utf-8")
        for artifact in Path(temp).iterdir():
            os.replace(artifact, directory / artifact.name)
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", action="store_true", help="write a local source ZIP under .build")
    parser.add_argument("--staged", action="store_true", help="also require an exact Git index match")
    parser.add_argument("--tag", help="check version and changelog, then write a versioned ZIP, checksum and notes")
    args = parser.parse_args()
    try:
        files = collect(ROOT)
        if args.staged:
            check_index(ROOT, files)
        print(f"Checked {len(files)} source files")
        if args.zip or args.tag is not None:
            print(archive(ROOT, files, args.tag).relative_to(ROOT))
    except (OSError, UnicodeError, subprocess.CalledProcessError):
        raise SystemExit("Cannot read the UTF-8 source set, check Git or write the archive")
    except ValueError as error:
        raise SystemExit(str(error))
