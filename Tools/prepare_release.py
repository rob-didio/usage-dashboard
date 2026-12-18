"""Prepare version metadata in the manual release job's clean checkout."""
import argparse
from datetime import datetime, timezone
import os
import plistlib
import re
import subprocess

from Tools import release


def next_version(current, bump):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", current):
        raise ValueError("Expected a three-part app version")
    index = ("major", "minor", "patch").index(bump)
    parts = [int(part) for part in current.split(".")]
    parts[index] += 1
    parts[index + 1:] = [0] * (2 - index)
    return ".".join(map(str, parts))


def prepare(root, bump, summary):
    files = release.collect(root)
    release.check_index(root, files)
    info = plistlib.loads(files["Sources/Info.plist"])
    current = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    version = next_version(current, bump)
    tag = "v" + version
    release.release_notes(files, "v" + current)
    tags = subprocess.check_output(["git", "tag", "--list", "v*"], cwd=root, text=True).splitlines()
    for existing in tags:
        if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", existing):
            if tuple(map(int, existing[1:].split("."))) >= tuple(map(int, version.split("."))):
                raise ValueError("The requested version already exists or is older than a release tag")
    if not build.isdigit() or not summary.isprintable():
        raise ValueError("Expected a numeric build and a single line of release notes")
    xml = files["Sources/Info.plist"].decode()
    for key, old, new in [("CFBundleShortVersionString", current, version),
                          ("CFBundleVersion", build, str(int(build) + 1))]:
        pattern = rf"(<key>{key}</key>\s*<string>){re.escape(old)}</string>"
        xml, count = re.subn(pattern, rf"\g<1>{new}</string>", xml)
        if count != 1:
            raise ValueError("Unexpected bundle metadata layout")
    date = datetime.now(timezone.utc).date().isoformat()
    base = "https://github.com/rob-didio/usage-dashboard"
    detail = summary.strip() + "\n\n" if summary.strip() else ""
    notes = f"""## {version} - {date}

[Download the Mac app]({base}/releases/download/{tag}/Usage-Dashboard-macOS.zip) for macOS 14 or later on Apple Silicon or Intel. Unzip it and drag **Usage Dashboard.app** to **Applications**.

The app is ad hoc signed and has no Apple notarization. See the [first-open instructions]({base}/blob/{tag}/README.md#download-and-install).

{detail}[Changes since v{current}]({base}/compare/v{current}...{tag})

"""
    changelog = files["CHANGELOG.md"].decode()
    pos = changelog.index("## ")
    (root / "Sources/Info.plist").write_text(xml, encoding="utf-8")
    (root / "CHANGELOG.md").write_text(changelog[:pos] + notes + changelog[pos:], encoding="utf-8")
    release.release_notes(release.collect(root), tag)
    return tag


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bump", choices=["patch", "minor", "major"])
    args = parser.parse_args()
    try:
        print(prepare(release.ROOT, args.bump, os.environ.get("RELEASE_SUMMARY", "")))
    except ValueError as error:
        raise SystemExit(str(error))
