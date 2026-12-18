# Releasing Usage Dashboard

The repository contains all source, tests, build tools and documentation. Each release is an annotated tag on a reviewed commit on `main`. Use `vMAJOR.MINOR.PATCH`. Increment the major version for incompatible changes, minor for compatible features and patch for fixes. Leave released tags in place.

## Prepare locally

1. Set `CFBundleShortVersionString` in `Sources/Info.plist` to the three-part version without the leading `v`. Increment the integer `CFBundleVersion` for each new build.
2. Add a dated entry at the top of `CHANGELOG.md` using the existing heading format. Include any changes to privacy, compatibility or migration.
3. Review the source list in `Tools/release.py`, the author and tagger identity, and the staged diff. Keep local T3 refs, diagnostics, signing materials and generated files out of the public history.
4. Stage only the reviewed files. Run the checks in [CONTRIBUTING.md](CONTRIBUTING.md), then commit the release on `main`. From a clean checkout of that commit, run the following commands with the intended tag.

```sh
tag=v1.0.0
python3 Tools/release.py --staged --tag "$tag"
python3 -m Tools.package_app
(cd .build && shasum -a 256 -c Usage-Dashboard-macOS.zip.sha256 "usage-dashboard-$tag-source.zip.sha256")
```

The app packager builds in a fresh directory from the reviewed inputs. It combines Apple Silicon and Intel builds, ad hoc signs the universal bundle, then checks the extracted ZIP for both architectures, the signature, executable permissions and the exact resource set. The app has no Developer ID signature or notarization. Include that limitation and first-open instructions in every release.

Keep the app asset name `Usage-Dashboard-macOS.zip` stable so the README download always points to the latest version. Link to the specific tag's ZIP in each changelog entry.

Extract the source ZIP into a fresh directory. Confirm that it builds and passes `make test` and `make layout` there. Review the generated notes and create the annotated tag once.

```sh
git tag -a "$tag" -m "Usage Dashboard $tag"
git show --no-patch "$tag"
```

## Publish when ready

Verify the destination is the intended repository. Push only the reviewed branch and specific tag. For a release that already has a tag, skip tag creation.

```sh
git push origin main
git push origin "refs/tags/$tag"
```

GitHub Actions runs the source checks, unit tests and signature verification. An annotated version tag that matches the app version and changelog creates a **draft** GitHub release with the universal app ZIP, a versioned source ZIP and a SHA-256 checksum for each. The WebKit layout check runs locally because it needs a graphical session.

Review the draft. Download both ZIPs and both checksum files into one folder and run the checksum command above from that folder without the `cd .build` step. GitHub's automatic source archives are generated separately. Publish the draft after review.
