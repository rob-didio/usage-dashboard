# Release from GitHub

Open [Actions → Check and release](https://github.com/rob-didio/usage-dashboard/actions/workflows/release.yml), click **Run workflow** and select **main**. You need write access. Merge the changes you want included first.

1. Choose **patch** for a fix, **minor** for new features or **major** for incompatible changes. From 1.2.3 the next versions are 1.2.4, 1.3.0 and 2.0.0 respectively.
2. Choose a mode. **Draft** is the default.
3. Optionally enter a one-line public summary. The workflow includes installation instructions and a link to the changes since the previous version. Click **Run workflow**.

| Mode | Outcome |
| --- | --- |
| `verify` | Prepare the next version and run all release checks in CI. Leave the branch, tags and GitHub Releases unchanged. |
| `draft` | Commit the version and changelog on main, create a public annotated tag and attach the downloads to a draft. Review it in [Releases](https://github.com/rob-didio/usage-dashboard/releases), then click **Publish release**. |
| `publish` | Follow the draft process and publish the new release as latest after uploading the files. |

The workflow increments the build number, runs the privacy and unit tests, builds the app and verifies the extracted ZIP. It checks both CPU architectures, executable permissions, the ad hoc signature and bundled resources. The WebKit layout check still needs a graphical session. Run `make layout` locally before releasing UI changes.

## Release assets

The universal app ZIP, versioned source ZIP and their two SHA-256 checksum files are attached to each release. Keep the name `Usage-Dashboard-macOS.zip` stable for the README download. The app is ad hoc signed and has no Developer ID signature or notarization.

To check the downloaded files, put all four in one directory, open Terminal there and substitute the intended version.

```sh
tag=v1.0.1
shasum -a 256 -c Usage-Dashboard-macOS.zip.sha256 "usage-dashboard-$tag-source.zip.sha256"
```

GitHub generates additional source code archives separately.

## Recovery and manual tags

The workflow pushes the commit and tag together after verification. If main advances while the build runs, the push fails safely. Start a new run from the updated main. If a push succeeded but uploading failed, check for a draft and finish the existing tag's release. Avoid bumping the version again or moving a public tag.

You can still prepare a version manually. Update the version and build in `Sources/Info.plist` and add a matching dated entry to `CHANGELOG.md`. Commit those changes on main. From a clean checkout run the following commands with your chosen version.

```sh
tag=v1.0.1
python3 Tools/release.py --staged --tag "$tag"
python3 -m Tools.package_app
git tag -a "$tag" -m "Usage Dashboard $tag"
git push origin main
git push origin "refs/tags/$tag"
```

A separately pushed annotated version tag runs the same packaging checks and creates a draft. Ordinary pushes to main and pull requests only run tests.
