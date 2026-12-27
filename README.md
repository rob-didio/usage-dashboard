<h1 align="center"><img src="assets/icon.svg" width="42" height="42" alt=""> Usage Dashboard</h1>

<p align="center">
  Keep subscription limits, reset times and live thread costs in view on a second screen.<br>
  <strong><a href="https://github.com/rob-didio/usage-dashboard/releases/latest/download/Usage-Dashboard-macOS.zip">Download for Mac</a></strong> · macOS 14+ · Apple Silicon and Intel
</p>

<p align="center">
  <img src="assets/dashboard.png" width="100%" alt="Work and Personal quotas for Claude, OpenAI and Antigravity with reset countdowns and three active threads">
</p>

<details>
<summary>See thread usage and estimated costs</summary>

<img src="assets/threads.png" width="100%" alt="Thread details showing token rates, cached input, output and estimated costs for three active and two recent threads">

</details>

*Both screenshots use sample data.*

**Usage Dashboard is an unofficial macOS companion for T3 Code.** T3 Tools, Inc. does not maintain, sponsor or endorse this project. One Mac and one supported account are enough to get started.

**The dashboard uses zero additional AI tokens.** Startup, refresh, background checks and error recovery use local reads and calculations. The app never submits prompts, starts agent turns, fetches prices or contacts a provider. It needs no API keys, web server or package manager.

## Download and install

**[Download Usage Dashboard for Mac](https://github.com/rob-didio/usage-dashboard/releases/latest/download/Usage-Dashboard-macOS.zip)** · macOS 14 or later · Apple Silicon and Intel

1. Double-click `Usage-Dashboard-macOS.zip` in Finder to extract **Usage Dashboard.app**.
2. Drag the app into **Applications** and open it. No developer tools are needed.
3. For usage readings, set up T3 Code desktop under the same macOS user with its standard data locations. Follow [Configure accounts](#configure-accounts) below.

The app is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer, check that you downloaded it from this project's [GitHub releases](https://github.com/rob-didio/usage-dashboard/releases). If you trust the download, try opening it once, then use **System Settings → Privacy & Security → Open Anyway** for Usage Dashboard. Follow [Apple's guidance](https://support.apple.com/en-us/102445). Stop if macOS reports that the app is damaged or malicious.

For an optional integrity check, download the matching `.zip.sha256` asset into the same folder as the ZIP and run `shasum -a 256 -c Usage-Dashboard-macOS.zip.sha256` there.

## Build from source

Use **macOS 14 or later** and Apple Command Line Tools for Xcode with the macOS 14 SDK or newer, Swift 5.9 or newer, Make, iconutil and codesign. A full Xcode installation with the corresponding tools also works.

1. For a stable version, open **Releases** on GitHub and download the versioned source ZIP. **Code → Download ZIP** gives you the current branch. Extract it to a writable folder. The folder containing `Makefile` is the project root.
2. If the developer tools are missing, run `xcode-select --install` in Terminal and finish the installer.
3. Open Terminal in the project root. You can type `cd `, drag the folder into Terminal and press Return. Build locally.

   ```sh
   make build
   open .build
   ```

4. In Finder, copy **Usage Dashboard.app** to the Applications folder in your home folder. Create that folder if needed. Open the copy from Finder or Spotlight. For local development, `make run` builds the app, quits any running instance from this checkout, then opens the app in `.build`.

The development build generates the icon from SVG, targets the architecture reported by `uname -m` and signs the app locally with an ad hoc signature.

## Configure accounts

1. In T3 Code, open **Settings → Providers**. Add or sign in to the instances you want to monitor. Verify that **Usage → Limits** shows quota windows. A ChatGPT connection alone may lack limits. For OpenAI, use a Codex instance with a Codex CLI subscription login that reports limits.
2. Open the dashboard and click the sliders for **Accounts**. Use **Add section** to create a named section, edit a section name to rename it, or use **Remove section** to remove a section and its cards. Under any section, use **Add account…** to add a Claude, OpenAI or Antigravity card. Select a T3 provider instance on each card. To show two accounts of the same type, add two cards and select a different instance on each. Click **Save** to keep the layout and assignments.
3. Review any automatic selections on the starting cards. Names containing Work or Personal help with matching. The default local Claude instance, a business/team/enterprise Codex instance and the default Antigravity instance can also be selected automatically. Use **Rescan** after changing providers in T3.

Use separate provider instances for different logins. A local hash of the email or workspace identifier, when available, helps detect changed logins. If you see **Check login**, verify the account in T3, select it again and save. Antigravity may identify only the instance. Review its assignment after switching Google accounts.

On wider displays, the dashboard puts Threads alongside a single section. On narrower displays, or when you have multiple sections, Threads appears below the quota cards. Extra threads scroll within that panel. Use the arrows in the footer when quotas span multiple pages.

### Optional linked environment

First link the other environment in T3 desktop and verify its limits there. In **View → Personal Source…** enter that environment's T3 UUID. Use the environment identifier shown by T3, never a pairing code, password or token. The dashboard reads the snapshot that T3 desktop has saved on this Mac. It cannot pair devices or contact the other host.

With this setting, OpenAI in the original Personal section must come from the linked environment. Personal Claude and Antigravity can use local or linked instances. The original Work section uses local instances. Sections you create can use local or linked instances for any provider. These rules follow the original sections when you rename them. Changing the source clears assignments in the original Personal section and any linked assignments in custom sections. Clear the field and save to return to local mode.

## Read the dashboard

**Remaining** and **Used** switch the quota scale. The white marker tracks time left or elapsed in the window. Amber indicates at least 80% consumed and red marks exhaustion. Hover over a countdown for its exact reset time. An expired reading shows **Awaiting update** until T3 saves another one. A missing reset time leaves the countdown blank.

Hover over a usage bar or focus it with the keyboard to see the top three cached threads and **Other**. The provider supplies the overall percentage. **Tokens/min** ranks threads by tokens and **Cost/min** by estimated API cost. If prices are missing, the split falls back to tokens. The split covers the quota window through the last provider check, even though the rate controls refer to a minute.

**Unattributed usage** appears as stripes on Antigravity and on any used bar with no matching totals. T3 supplies no per-thread quota measurements. For Antigravity, the entire used portion stays striped. A separate colored bar in the hover panel shows each thread's share of the cached total. The counts below it describe the available turn records. An unfinished snapshot may be out of date. Neither the number of missing turns nor their cost tells you how much quota is missing. Other providers with cached totals retain their estimated split on the main bar.

These shares can miss activity outside T3, missing logs and threads absent from the cache. Archived threads may contribute. For a linked source, only cached completed turns matching the environment, instance and supported window count, using completion time. A turn spanning a boundary can be counted entirely on one side. The split cannot establish the provider's actual per-thread quota charges.

**Threads** shows top-level T3 threads on this Mac. Coordinators stay visible while their delegated work is pending. Queued, starting and waiting runs also appear before usage arrives. Click a card or a linked title to open that thread in the running T3 Code app. Click **Threads** for usage details on all active and up to ten recent top-level threads. When idle, the strip shows up to three recent threads. Hover over counts for details.

- **Tokens/min** and **Cost/min** use usage events reported in the last 60 seconds. Input and output rates always show tokens. Events can arrive in batches. Codex and Claude support live estimates when events are available. Other providers may supply only final totals.
- **Latest turn** uses the current or most recent turn. T3's settled counts replace live estimates. Totals sum recorded main-agent turns. Input includes cache reads and output includes reasoning. Separately tracked agents are excluded.
- **Total cost** estimates USD using T3's cached API prices, model, service tier and token categories. Per-request counts allow long-context pricing. With only turn totals the estimate uses base rates for that tier. Prices may change and non-token fees are excluded. Subscription bills can differ.
- **—** means the reading or price is unavailable. **≥** indicates a partial total. Missing or rotated records can cause undercounts.

The dashboard opens in full screen. Use the monitor button to change displays. It remembers that display for the next launch and uses the main display if it is disconnected.

### In Flight

In Flight follows one local T3 project on the selected display. Set its exact GitHub repository in macOS preferences and relaunch the dashboard. Replace the sample value with the owner and repository. The project checkout name must match the repository name.

```sh
defaults write local.usage-dashboard.mac flightRepository -string example/project
```

To open the development build directly on this tab, run `make run OPEN_ARGS="--args --in-flight"`. Project reads, PR links and manual refresh work independently of the Usage scan. If the local bridge fails or takes more than ten seconds, use **Retry** or wait for the next automatic refresh.

The overview shows the last five merges into local `main`, reported Colab jobs and PRs grouped by destination. Select an epic to follow nested branches, or choose **Into main** for direct PRs. **Expand** uses the whole screen for a section. Use Previous and Next or the arrow keys to page through it. Escape returns to the previous level. On small windows, switch sections above the list. The dashboard never dispatches tests, refreshes Git refs or asks a provider to do work.

- PRs come from active T3 threads. The latest cached sync for each PR wins. An unknown sync time or one over an hour old is flagged as stale. Even recent data may lag GitHub. Checks and reviews describe the cache and do not establish merge readiness. A PR link opens the validated destination externally.
- Local history follows up to 64 first parents, recognizing GitHub merge subjects and squash subjects ending in a PR number. The tip may be a direct commit. The reader checks object IDs, supports loose and ordinary v2-indexed packed commits, and stops at unavailable or unsupported objects including reference deltas. If the tip is unavailable, dated merged PRs targeting main come from the cache. **Main → Expand → Metal history** shows the last reported render check and only counts later merges when the checkpoint is in that history.
- While the tab is open the dashboard samples private, regular, owner-only (0600) v1 JSON records in `build/in-flight/` at the project root and registered T3 worktree roots roughly every 16 seconds. Colab jobs in `colab/<run>.json` expire from active counts after 120 seconds. The local `~/.local/share/<repository>-colab/pool.json` supplies lock-confirmed busy sessions and an optional GPU queue. The dashboard reads these files locally without contacting Colab.
- **Next**, **Queue 2** and subsequent positions follow the pool’s GPU line after expired and inactive owners are removed. Positions cover participating jobs only. Older worktrees can jump ahead. Busy sessions take precedence over duplicate waits. A matching fresh note supplies elapsed time. GPU waits without confirmed positions are unranked. CPU waits are listed oldest first without a dispatch guarantee. A missing line or unreadable pool cannot establish an empty queue.
- The newest valid `metal.json` wins. A paused record wins equal timestamps. Data over 24 hours old is historical and a pause remains visible. Keep all reporting files ignored and free of commands, private logs and secrets. Project, PR, branch and test labels may be visible on screen.

### Reviews

**Needs you** counts mandatory decisions registered by an agent or explicitly assigned to you on this Mac. Use **Assign** on a PR or pending request, or **Assign a thread** for a plan or named checkpoint without a PR. Choose responsibility and record the project rule or reason. Use **Edit → Clear assignment** when done. This records a local preference, grants no permission and sends nothing to T3.

Agent reviews and work, optional feedback, unassigned T3 requests and unclassified PRs appear separately by project. The dashboard never parses project instructions or conversations. It cannot infer who owns a review from a branch, checks, draft status or a review request. The newest cached PR sync wins within a project. Check sync times before acting.

Assignments are scoped to the local project and PR, runtime request or thread. They appear only while the corresponding item is available. Merged and closed PRs and resolved requests disappear. A reopened PR can restore its assignment. Clear standalone decisions manually, even if the thread has finished.

The reader uses local statev2.sqlite project, v2 thread and runtime request projections and the local environment-id for navigation. It excludes archived and deleted projects and threads. It reads no message bodies or request text. Titles, repository names and reasons may appear on screen. Thread links open the running T3 app. Validated GitHub PR links open your browser. Refresh only rereads local data.

### Enable agent handoffs in another project

1. Keep this dashboard checkout readable to the project's local agents, or copy [review_gate.py](Tools/review_gate.py) into the project's tools directory. The helper requires Python 3.9+ with SQLite 3.38+ and read access to the local T3 database.
2. Keep the private directory out of Git. For a local rollout (including Snap Wilds), run the following once from the project's checkout with access to its common Git directory. Linked worktrees share this local exclude file. This changes no tracked files. Repeat for independent clones. If the sandbox blocks writes to Git metadata, have the checkout owner set this up before registration. Alternatively include `/.usage-dashboard-gates/` in the project's root `.gitignore`. Never stage handoff files.

   ```sh
   exclude="$(git rev-parse --git-path info/exclude)"
   grep -Fqx '/.usage-dashboard-gates/' "$exclude" || printf '\n/.usage-dashboard-gates/\n' >> "$exclude"
   git check-ignore -v .usage-dashboard-gates/owner.json
   ```

3. Add the following to the project's agent instructions. Replace the helper path with the actual absolute path or a project-relative copy. Identify the specific gates that require the owner in that project's rules.

> When a project rule requires an owner decision **now**, the coordinator records it once from the root of its own T3 worktree or project. Use the raw current T3 thread ID from thread metadata, a stable unique key for this decision, the rule reference and a short decision question. Run the registration command below and ask the owner through the usual channel. Keep waiting for explicit authorization. After the owner responds, resolve the same key from the same checkout and thread. Withdraw it if the request becomes unnecessary. If recording fails, report the failure and still ask through the usual channel. Never register routine agent reviews, optional playtests, CI or fixes. A dashboard record or its disappearance never grants permission.

Example commands for the coordinator, with `THREAD` set to its raw T3 thread ID and `HELPER` set to the helper path:

```sh
python3 "$HELPER" register --thread "$THREAD" --key phase-2-start-v1 \
  --rule 'AGENTS.md § Plan approval' --decision 'Start phase 2 of the approved design?'
# Later, only after the decision
python3 "$HELPER" resolve --thread "$THREAD" --key phase-2-start-v1
```

Use `withdraw` in place of `resolve` to cancel. For a PR decision, add `--pr 'owner/repository#42'` to registration only. The PR must be linked to that thread with a validated GitHub URL and cached open. Use a new key for a new decision. Identical retries are safe. A conflicting or closed key cannot be reused.

The helper writes just inside the current checkout, including when the dashboard is closed. No background service or dashboard preferences access is needed. The dashboard reads only `.usage-dashboard-gates/owner.json` under local T3 project and worktree roots in your home directory. It checks the private file mode, project, thread, optional PR and age on refresh or launch. Records are local assertions by the writer. The app cannot verify the rule text or read a conversation to decide whether the gate applies.

Pending handoffs have no time limit. The registration date stays visible until explicit resolution, withdrawal or loss of the matching source. Missing worktrees, inactive projects, archived or deleted threads, unavailable thread links and closed or missing PRs hide their requests. Resolve or withdraw before removing a worktree. The 512 KiB per-checkout file retains closed keys for retry protection. Keep decisions brief and free of private conversation text. The helper requires a writable, non-symlink checkout under the local home directory and an active T3 thread. Remote environments are unsupported.

## Refresh and troubleshooting

The dashboard watches cache changes, rescans every 15 seconds and on wake, samples thread usage every two seconds and updates the clock every second. **Command–R** rereads saved data. Only T3 can obtain newer provider readings.

| Symptom | What to check |
| --- | --- |
| Cache unavailable or no limits | Confirm the provider is enabled and signed in, check Usage → Limits in T3, then rescan and review Accounts. |
| Stale or linked data missing | Hover over the heading for the check time. Readings become stale after 15 minutes. Verify the selected environment ID, connection and host availability. Sleeping, locked or idle hosts may pause updates. Refresh limits in T3 and allow time for it to persist the snapshot. |
| Thread data or prices missing | Check that this Mac has recorded T3 turns. Logs may have rotated, prices may be absent, or the T3 storage format may have changed. Quota cards can still work. |

## Privacy and compatibility

The dashboard opens the local SQLite database read-only and reads existing files under the current user's home directory. No home path, account or environment ID needs to be edited into source.

| Local input | Purpose |
| --- | --- |
| `~/.t3/caches/` | Provider status, plan, account matching and limits |
| `~/.t3/userdata/statev2.sqlite` and `~/.t3/userdata/logs/provider/` | Local thread titles, turn metadata, usage totals and recent request counts |
| `~/.t3/userdata/usage-model-rates.json` | USD rate estimates |
| `~/Library/Application Support/t3code-v2/IndexedDB/` | Optional linked environment status and partial thread snapshots in LevelDB and associated blob files |

These are internal T3 formats. The original cache reader was checked with T3 Code Beta 0.1.16. Different releases, profiles or custom data directories may leave some or all readings unavailable. The linked thread reader expects store 3, schema 7, including inline and wrapped records.

Raw files may contain messages and other private data. The dashboard extracts usage and matching metadata in memory. It does not display message bodies or tool results. **Thread titles, provider labels, plans and usage can appear on screen**, including linked titles in bar details. Review screenshots before sharing. WebKit loads bundled files with a nonpersistent data store and a content security policy that blocks network requests.

macOS preferences under `local.usage-dashboard.mac` store account assignments and identity hashes, the optional environment ID, display choice and view modes. Treat these preferences as private.

## Update or move to another Mac

- **Update on this Mac** by downloading the latest app ZIP, quitting the old app and replacing the app in Applications. The same bundle identifier keeps your preferences. Run one copy at a time.
- **Move to another Mac** by downloading the same universal app. Sign in through T3 on the destination, reconnect any linked environment in T3 and repeat account and display selection. Recheck identifiers after migration. The dashboard has no separate history to transfer. Local thread history depends on records available to T3 on that Mac.
- **Keep private data local.** Leave credentials, pairing material, preferences, provider logs, databases, caches and `.build` out of the transfer. If macOS migrated preferences automatically, review the saved source and every assignment before relying on the readings.

## Test and package

Run from the project root. The default tests use synthetic data. No live provider login is required.

| Command | Purpose |
| --- | --- |
| `make test` | Build and run Swift fixtures and JavaScript tests. Requires Node.js 20+ for the tests. |
| `make layout` | Exercise bundled WebKit with synthetic data at eight sizes in a logged-in graphical session. Snapshots stay under `.build`. |
| `python3 -m unittest discover -s Tests` | Test the source packaging and privacy checks with Python 3.9+ and its standard library. |
| `python3 -m Tools.package_app` | Build and verify the universal app ZIP and SHA-256 checksum in `.build`. |
| `python3 Tools/release.py --zip` | Check the reviewed file list and write `.build/usage-dashboard-source.zip` from the current working files. |
| `python3 Tools/release.py --staged` | Before committing, verify that the entire Git index exactly matches the checked files, including file modes. |

The [contribution guide](CONTRIBUTING.md) covers local checks and safe bug reports. See [GitHub Releases](https://github.com/rob-didio/usage-dashboard/releases) for version history and the [release guide](RELEASING.md) for annotated tags, checksums and GitHub release drafts.

## License

Usage Dashboard is available under the [MIT License](LICENSE). Keep the copyright and permission notices with redistributed copies. See [third-party notices](THIRD_PARTY_NOTICES.md) for T3 Code attribution and the separate branding policy.
