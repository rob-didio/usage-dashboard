# Release from GitHub

Open [Actions → Check and release](https://github.com/rob-didio/usage-dashboard/actions/workflows/release.yml), click **Run workflow** and select **main**. You need write access. Merge the changes you want included first.

1. Choose **patch** for a fix, **minor** for new features or **major** for incompatible changes. From 1.2.3 the next versions are 1.2.4, 1.3.0 and 2.0.0 respectively.
2. Choose a mode. **Draft** is the default.
3. Optionally enter a one-line public summary. The workflow includes installation instructions and a link to the changes since the previous version. Click **Run workflow**.

| Mode | Outcome |
| --- | --- |
| `verify` | Prepare the next version and run all release checks in CI. Leave the branch, tags and GitHub Releases unchanged. |
| `draft` | Create a public annotated tag with the version and changelog on a separate commit and attach the downloads to a draft. Review it in [Releases](https://github.com/rob-didio/usage-dashboard/releases), then click **Publish release**. |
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

The manual workflow reads the highest stable version tag, including draft tags, and uses its build number and changelog for the next release. It creates the version commit on top of the selected main revision and pushes only the tag. The development branch stays protected. Use [Releases](https://github.com/rob-didio/usage-dashboard/releases) for published versions and download the tagged source for the matching bundle version.

If main has advanced at the final check, rerun from the updated main. If uploading failed after the tag was created, finish the existing draft or use the tagged commit to recover its assets. Avoid moving a public tag.

A separately pushed annotated version tag still runs the packaging checks and creates a draft. The tag must match the app version and first dated changelog entry. Ordinary pushes to main and pull requests only run tests.
