# Changelog

## 1.1.0 - 2026-12-18

[Download the Mac app](https://github.com/rob-didio/usage-dashboard/releases/download/v1.1.0/Usage-Dashboard-macOS.zip) for macOS 14 or later on Apple Silicon or Intel. Unzip it and drag **Usage Dashboard.app** to **Applications**.

The app is ad hoc signed and has no Apple notarization. See the [first-open instructions](https://github.com/rob-didio/usage-dashboard/blob/v1.1.0/README.md#download-and-install).

Antigravity now shows reported quota separately from cached thread estimates. Hover over a usage bar or focus it with the keyboard to see token or cost shares and gaps in the cached records. Stripes mark usage that cannot be attributed to a thread.

[Changes since v1.0.0](https://github.com/rob-didio/usage-dashboard/compare/v1.0.0...v1.1.0)

## 1.0.0 - 2026-12-18

[Download the Mac app](https://github.com/rob-didio/usage-dashboard/releases/download/v1.0.0/Usage-Dashboard-macOS.zip) for macOS 14 or later. The same download works on Apple Silicon and Intel. Unzip it, drag **Usage Dashboard.app** to **Applications** and open it. No compiler or developer tools are needed.

This build is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer, confirm the download came from this repository. If you trust it, try opening the app once, then use **System Settings → Privacy & Security → Open Anyway** for Usage Dashboard. See [Apple's guidance](https://support.apple.com/en-us/102445). Stop if macOS reports damage or malware.

- Track subscription limits, window pace and reset times across Work and Personal accounts.
- Review local thread token counts, live rates and estimated API costs from cached prices.
- Hover over or focus a segmented quota bar to see the three largest contributors and the remaining threads grouped as Other.
- Use an optional linked T3 environment for Personal limits and partial thread summaries.
- Choose a display for full screen and restore it on the next launch.

The app uses read-only T3 records and consumes zero additional AI tokens. Coverage depends on the local cache. Cost and quota shares are estimates.
