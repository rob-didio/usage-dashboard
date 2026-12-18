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
(cd .build && shasum -a 256 -c "usage-dashboard-$tag-source.zip.sha256")
```

Extract the ZIP into a fresh directory. Confirm that it builds and passes `make test` and `make layout` there. Review the generated notes and create the annotated tag once.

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

GitHub Actions runs the source checks, unit tests and signature verification. An annotated version tag that matches the app version and changelog creates a **draft** GitHub release with a versioned source ZIP and SHA-256 checksum. The WebKit layout check runs locally because it needs a graphical session.

Review the draft, download its two attached files into one folder and run `shasum -a 256 -c usage-dashboard-v1.0.0-source.zip.sha256` there, substituting the current version. The checksum covers the attached ZIP. GitHub's automatic source archives are generated separately. Publish the draft after review.
