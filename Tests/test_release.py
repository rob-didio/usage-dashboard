"""Run from the project root with python3 -m unittest discover -s Tests."""
import hashlib
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import zipfile

from Tools import package_app, prepare_release, release


class DistributionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.files = release.collect(release.ROOT)
        for name, data in self.files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)

    def test_only_checked_bytes_are_archived(self):
        for extra in [".git/config", ".build/debug.log", ".env", "Web/extra.js",
                      "Tests/usage.json", "assets/Dashboard.icns", ".t3/userdata/statev2.sqlite"]:
            path = self.root / extra
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("excluded")
        checked = release.collect(self.root)
        (self.root / "README.md").write_text("changed after check")
        archive = release.archive(self.root, checked)
        with zipfile.ZipFile(archive) as package:
            self.assertEqual(package.namelist(), ["usage-dashboard/" + name for name in self.files])
            for name, data in self.files.items():
                self.assertTrue(package.read("usage-dashboard/" + name) == data)
        first = archive.read_bytes()
        self.assertTrue(first == release.archive(self.root, checked).read_bytes())

    def test_only_reviewed_screenshots_allowed(self):
        (self.root / "assets/dashboard.png").write_bytes(b"private replacement")
        with self.assertRaisesRegex(ValueError, "screenshot changed"):
            release.collect(self.root)

    def test_version_increment(self):
        for bump, expected in [("patch", "1.9.10"), ("minor", "1.10.0"), ("major", "2.0.0")]:
            self.assertEqual(prepare_release.next_version("1.9.9", bump), expected)
        for version in ["1.02.0", "1.0", "1.2.3-rc1", "v1.2.3"]:
            with self.assertRaises(ValueError):
                prepare_release.next_version(version, "patch")

    def test_manual_release_prepares_only_metadata(self):
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=self.root)
        git("init", "-q")
        git("add", "--force", "--", *self.files)
        original = plistlib.loads(self.files["Sources/Info.plist"])
        summary = "Improve the settings panel"
        tag = prepare_release.prepare(self.root, "patch", summary)
        updated = release.collect(self.root)
        self.assertEqual({name for name in updated if self.files[name] != updated[name]},
                         {"CHANGELOG.md", "Sources/Info.plist"})
        info = plistlib.loads(updated["Sources/Info.plist"])
        self.assertEqual(info["CFBundleVersion"], str(int(original["CFBundleVersion"]) + 1))
        self.assertEqual("v" + info["CFBundleShortVersionString"], tag)
        notes = release.release_notes(updated, tag)
        self.assertIn(summary, notes)
        self.assertIn("/download/" + tag + "/" + package_app.ZIP, notes)
        self.assertEqual(git("tag", "--list"), b"")
        git("restore", "--worktree", "--", "Sources/Info.plist", "CHANGELOG.md")
        git("update-ref", "refs/tags/" + tag, git("write-tree").decode().strip())
        with self.assertRaisesRegex(ValueError, "already exists"):
            prepare_release.prepare(self.root, "patch", "")
        self.assertEqual(self.files, release.collect(self.root))

    def test_symlinks_rejected(self):
        path = self.root / "README.md"
        path.unlink()
        path.symlink_to("Makefile")
        with self.assertRaises(ValueError):
            release.collect(self.root)

    def test_versioned_source_and_notes(self):
        version = plistlib.loads(self.files["Sources/Info.plist"])["CFBundleShortVersionString"]
        tag = "v" + version
        archive = release.archive(self.root, self.files, tag)
        self.assertEqual(archive.name, f"usage-dashboard-{tag}-source.zip")
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        self.assertEqual(Path(str(archive) + ".sha256").read_text(), f"{digest}  {archive.name}\n")
        notes = (archive.parent / "release-notes.md").read_text()
        self.assertTrue(notes.strip())
        self.assertNotIn("\n## ", notes)
        with zipfile.ZipFile(archive) as package:
            self.assertEqual(package.namelist(), [f"usage-dashboard-{tag}/{name}" for name in self.files])
        for invalid in [version, "v" + version + ".0", "../private", ""]:
            with self.assertRaises(ValueError):
                release.archive(self.root, self.files, invalid)
        with self.assertRaises(ValueError):
            release.release_notes({**self.files, "CHANGELOG.md": b"# Missing version"}, tag)

    def test_redacted_diagnostics(self):
        for value in ["/" + "Users/fixture", "sample@" + "domain.test", "sk-" + "x" * 24,
                      "0" * 8 + "-0000" * 3 + "-" + "0" * 12, "password" + "=fixture",
                      "environmentId" + '="fixture"', "workspaceId" + '="fixture"']:
            (self.root / "README.md").write_text(value)
            with self.assertRaises(ValueError) as failure:
                release.collect(self.root)
            self.assertNotIn(value, str(failure.exception))

    def test_runtime_guardrails(self):
        page = self.root / "Web/index.html"
        original = page.read_text()
        for value in [original.replace("default-src", "disabled"), original + "\nfetch('test')"]:
            page.write_text(value)
            with self.assertRaises(ValueError):
                release.collect(self.root)

    def test_app_bundle_rejects_private_or_changed_files(self):
        app = self.root / package_app.APP
        resources = app / "Contents/Resources"
        resources.mkdir(parents=True)
        for name, data in self.files.items():
            if name.startswith("Web/") or name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
                (resources / Path(name).name).write_bytes(data)
        (app / "Contents/Info.plist").write_bytes(self.files["Sources/Info.plist"])
        for name in [package_app.BINARY, "Contents/_CodeSignature/CodeResources",
                     "Contents/Resources/Dashboard.icns"]:
            path = app / name
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(b"fixture")
        package_app.bundle_files(app, self.files)
        extra = resources / "debug.log"
        extra.write_text("excluded")
        with self.assertRaises(ValueError):
            package_app.bundle_files(app, self.files)
        extra.unlink()
        extra.symlink_to(resources / "LICENSE")
        with self.assertRaises(ValueError):
            package_app.bundle_files(app, self.files)
        extra.unlink()
        binary = app / package_app.BINARY
        binary.write_bytes(b"/" + b"Users/fixture")
        with self.assertRaises(ValueError):
            package_app.bundle_files(app, self.files)
        binary.write_bytes(b"fixture")
        (resources / "index.html").write_text("changed after review")
        with self.assertRaises(ValueError):
            package_app.bundle_files(app, self.files)
