"""Build a universal macOS app from reviewed inputs and verify the extracted ZIP."""
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import zipfile

from Tools import release

APP = "Usage Dashboard.app"
ZIP = "Usage-Dashboard-macOS.zip"
BINARY = "Contents/MacOS/Dashboard"


def build(directory, files):
    # A fresh directory keeps previously installed or local build files out.
    for name, data in files.items():
        dest = directory / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    subprocess.run(["make", "build"], cwd=directory, check=True)
    app = directory / ".build" / APP
    executable = app / BINARY
    native = subprocess.check_output(["lipo", "-archs", executable], text=True).strip()
    other = {"arm64": "x86_64", "x86_64": "arm64"}[native]
    minimum = plistlib.loads(files["Sources/Info.plist"])["LSMinimumSystemVersion"]
    sources = sorted(name for name in files if name.startswith("Sources/") and name.endswith(".swift"))
    subprocess.run(["swiftc", "-O", "-module-cache-path", ".build/modules", "-target",
                    f"{other}-apple-macosx{minimum}", *sources, "-o", ".build/other"],
                   cwd=directory, check=True)
    combined = directory / ".build/universal"
    subprocess.run(["lipo", "-create", executable, directory / ".build/other",
                    "-output", combined], check=True)
    os.replace(combined, executable)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    return app


def bundle_files(app, files):
    expected = {"Contents/Info.plist": files["Sources/Info.plist"],
                BINARY: None, "Contents/_CodeSignature/CodeResources": None,
                "Contents/Resources/Dashboard.icns": None}
    for name, data in files.items():
        if name.startswith("Web/") or name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            expected["Contents/Resources/" + Path(name).name] = data
    actual = {}
    if app.is_symlink():
        raise ValueError("Unexpected app symlink")
    for path in app.rglob("*"):
        if path.is_symlink():
            raise ValueError("Unexpected symlink in app")
        if path.is_dir():
            continue
        name = path.relative_to(app).as_posix()
        if name not in expected or not path.is_file():
            raise ValueError("Unexpected file in app")
        data = path.read_bytes()
        if expected[name] is not None and data != expected[name]:
            raise ValueError("App resource differs from reviewed source")
        if expected[name] is None and re.search(release.CHECKS["absolute user or machine path"].encode(), data):
            raise ValueError("Local build path in app")
        actual[name] = data
    if actual.keys() != expected.keys():
        raise ValueError("Incomplete app bundle")
    return actual


def package(app, files, output):
    contents = bundle_files(app, files)
    with tempfile.TemporaryDirectory(dir=output) as temporary:
        directory = Path(temporary)
        archive = directory / ZIP
        # Store only file bytes and required permissions. Skip Finder metadata.
        with zipfile.ZipFile(archive, "w") as package:
            for name, data in sorted(contents.items()):
                entry = zipfile.ZipInfo(APP + "/" + name)
                entry.external_attr = (0o100755 if name == BINARY else 0o100644) << 16
                package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)
        subprocess.run(["ditto", "-x", "-k", archive, directory], check=True)
        extracted = directory / APP
        if not os.access(extracted / BINARY, os.X_OK) or bundle_files(extracted, files) != contents:
            raise ValueError("Extracted app differs from packaged build")
        archs = subprocess.check_output(["lipo", "-archs", extracted / BINARY], text=True)
        if set(archs.split()) != {"arm64", "x86_64"}:
            raise ValueError("Expected a universal Apple Silicon and Intel executable")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures",
                        extracted], check=True)
        checksum = directory / (ZIP + ".sha256")
        checksum.write_text(f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {ZIP}\n")
        os.replace(archive, output / ZIP)
        os.replace(checksum, output / checksum.name)


if __name__ == "__main__":
    inputs = release.collect(release.ROOT)
    output = release.ROOT / ".build"
    if output.is_symlink():
        raise SystemExit("Unsafe build directory")
    output.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as work:
        package(build(Path(work), inputs), inputs, output)
    print(f"Verified .build/{ZIP} and .build/{ZIP}.sha256")
