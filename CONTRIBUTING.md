# Contributing to Usage Dashboard

Build with `make build` on macOS 14 or later. See the [README](README.md) for the toolchain and setup.

Keep the dashboard offline. Follow [AGENTS.md](AGENTS.md) for every runtime path, including manual actions and recovery. Use generated fixtures for new readers and test missing, partial and stale data. Preserve WebKit's network restrictions.

## Report a problem

Describe the macOS and T3 versions, what you expected, and the smallest steps that reproduce the problem. Omit account and environment IDs, local paths, thread names, prompts, raw logs, databases, preferences and credentials. Reproduce screenshots with synthetic data. Before updating the README images, remove image metadata, review all visible text and update only the matching SHA-256 values in `Tools/release.py`. Other PNGs stay ignored.

## Check a change

Use a feature branch and open a pull request against `main`. Keep the branch up to date, resolve review conversations and wait for the GitHub Actions `check` job before merging.

Run these commands from the repository root.

```sh
make test
make layout
python3 -m unittest discover -s Tests
python3 Tools/release.py
```

Review any new files and add intended source files to the list in `Tools/release.py`. After staging the change, run `git diff --cached --check` and `python3 Tools/release.py --staged`. Explain any changes to data access or calculations in the pull request.
