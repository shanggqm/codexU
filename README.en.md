# codexU

codexU is a macOS menu bar and desktop app built with Swift for tracking **OpenAI Codex / ChatGPT Codex**, **Claude Code**, and **Google Antigravity** quota windows, token usage, monthly API-equivalent value (Value Progress), observed inference performance, today's tasks, and local AI leadership. It keeps high-frequency metrics in the menu bar and a Liquid Glass main window so you can quickly assess remaining quotas, reset times, real-world model behavior, daily progress, and how much AI labor one person is directing.

A [Windows adaptation](docs/WINDOWS.en.md), built with Tauri + Rust, provides a subset of the macOS app’s Codex features. Feature and usage descriptions below focus on the macOS app.

![codexU All-Runtimes summary mode, unified tier titlebar, and usage trends](docs/screenshot-all-runtimes-overview.png)

## A First-of-Its-Kind AI Leadership Assessment Model

- **See the AI organization at a glance:** score, 28-day led agents, AI hours, and peak concurrency sit beside a live command-radius orbit driven by today's agents.
- **No token-based score inflation:** only locally verifiable or derived worker lifecycles, parent-child relationships, concurrency, and autonomous runs count. Unreliable cost, delivery, and estimated intervals stay outside the score.
- **Codex + Claude Code + Antigravity, evaluated together:** AI leadership represents the complete workforce you direct across all three runtimes, without runtime filters or naïve addition of per-project peaks.
- **Seven memorable ranks:** a fixed 0–100 progression, seven badge identities, and a living orbit turn an explainable score into a recognizable growth marker.
- **Local and private:** evaluation stays on your Mac and does not upload usage, threads, paths, logs, or account data.

![codexU AI Leadership assessment detail view](docs/screenshot-v1.2.0-ai-leadership.png)

[Website](https://shanggqm.github.io/codexU-site/) · [Latest Release](https://github.com/shanggqm/codexU/releases/latest) · [中文](README.md)

## Screenshots

### Google Antigravity: Multi-Group Quotas, Value Progress & Task Board

![codexU Google Antigravity view with multi-group quota, Value Progress, and task board](docs/screenshot-antigravity-wool.png)

### Codex 4-Tier Value Progress & Inference Latency / Throughput

![codexU Codex Value Progress milestones and inference latency/throughput scatter plot](docs/screenshot-codex-inference-overview.png)

### Inference Performance: Reasoning Token Share & Per-Call Breakdown

![codexU Inference Performance reasoning token share with per-call hover breakdown](docs/screenshot-inference-reasoning-share.png)

### Inference Performance: 24h Time Rhythm, Drift Monitor & Context Cache Load

![codexU Inference Performance 24h drift monitor and context load/cache impact](docs/screenshot-inference-drift-context.png)

### UI Theme Integration: 12 Liquid Glass Palettes & Codex Reader Styles Gallery

![codexU 12 built-in Liquid Glass palettes with Metal hover-flow motifs](docs/screenshot-palette-gallery-12.png)

![codexU Codex Reader Styles 3-column folio gallery](docs/screenshot-codex-reader-gallery.png)

## Who It Is For

- Developers who use OpenAI Codex, Codex CLI, Claude Code, or Google Antigravity (App / CLI / IDE) every day.
- Multi-subscription developers who want one local dashboard to compare remaining quotas, subscription tiers, monthly payback progress, and combined usage across tools.
- Heavy users who want to monitor real-world latency, reasoning token share, time-of-day drift, and context cache hit impact on-device.
- macOS users who want quick desktop visibility and Codex Reader theme switching without repeatedly jumping between browsers and terminals.

## Key Features

### Multi-Runtime "All" Summary Mode & Unified Tier Titlebar

- **Auto-detect + "All" cross-runtime summary mode:** performs O(1) local path detection on startup to discover installed runtimes (`Codex` / `Claude Code` / `Antigravity`), with manual override and one-click reset to auto-detect in Settings. When two or more runtimes are visible, the titlebar automatically inserts **All** on the far left and selects it by default; the menu bar item and popover follow **All** mode with a combined summary strip and bottleneck remaining quota.
- **Unified membership tier ghost buttons:** removes outer tray nesting and loose pills in favor of monolithic ghost buttons combining each runtime's icon, name, short tier label, and subtle static optical artwork. Visual material scales map to real subscription tiers rather than literal words—Flagship (champagne gold + diamond sparkle + occasional diagonal gold sheen sweep mounted only on the active flagship tab when the window is focused and energy-normal, zero animation layers on inactive tabs, e.g., Codex `PRO` / Claude `20X` / Antigravity `ULTRA`), High (amethyst, e.g., `PRO 100` / `5X` / `TEAM+`), Standard (cobalt glass, e.g., `PLUS` / Claude `PRO` / Antigravity `PRO`), Team/Enterprise (squared platinum/cyan + building glyph), Usage-based (dashed teal + monospace `API` / `PAYG`), and Free/Unclassified (clean neutral glass). Codex resolves automatically from `account/read`, Antigravity infers coarse bucket tiers honestly, and any runtime can be set via **right-click context menu** or **Settings**—synced directly into the top-left labels of the three overview ring cards.
- **Side-by-side quota rings, cache-hit rates & unified aggregations:** in **All** mode, the overview keeps AI Leadership on the left, displays 2–3 equal-height quota ring cards side-by-side (never summing or averaging quota percentages across providers; click any ring card to jump straight to that runtime), sums Today / 7-day / Lifetime tokens below with inline cache-hit percentages (hover for per-runtime shares), and keeps the month-to-date estimate visible on the tab bar. Tasks, Projects (merged by canonical repository path), top 20 Skills, and top 20 Tools all aggregate across visible runtimes, and the Usage Trend area chart includes a `Model | Runtime` switch.

### Google Antigravity Support (macOS)

- **Official multi-group quota via `agy usage --json`:** executes `agy` in an isolated, timeout-bounded subprocess to read multiple quota groups—binding the main ring and menu bar to `Gemini Models` (5h/7d) while showing third-party `Claude and GPT models` remaining % on the compact tile with hover breakdown and click-to-inspect toggle. Workspace plans without independent buckets, weekly-only tiers, and machines without `agy` degrade cleanly to local-only stats without fabricating `0%`.
- **Deduplicated local warehouse across App / CLI / IDE:** ingests `~/.gemini/antigravity`, `~/.gemini/antigravity-cli`, and `~/.gemini/antigravity-ide` transcripts (`conversation_id` deduplication, disjoint input/cache-read accounting, and `CHECKPOINT` compaction calls) alongside read-only `conversation_summaries.db` to power the 180-day heatmap, model area chart, workspace-accurate project rankings, tool/Skill rankings, 4-column read-only task board, and unified AI Leadership scoring.

### Home Inference Pulse Strip & 4-Card Inference Performance Diagnostics

- **Always-visible Home Inference Pulse Strip:** sits directly below the overview so you can monitor real-world model health without switching tabs—displaying a live status pill (`Normal` / `Watch` / `High risk` / `Congested` / `Low-reasoning`), a `model × effort` switcher, a **recent-rhythm EQ bar strip** against the 28-day baseline, live throughput / P50 / reasoning share metrics, and cache-miss slowdown alerts; click anywhere on the strip to jump straight into the **Inference Performance** tab locked to that combo.
- **Dedicated Inference Performance Tab (4 Stacked Cards):** sits after **Usage Trend** with a shared `Today` (default) / `7d avg` / `28d avg` selector and call summary (displaying an explicit `Scope: Codex only` chip in **All** mode; Claude Code and Antigravity render honest unsupported notices because their local transcripts do not yet record full call duration). Four stacked diagnostic cards provide complementary views:

1. **Latency & throughput:** on-device `model × reasoning effort` scatter plot with P50 full-call duration and P50→P90 whiskers (x-axis capped at 1.4× max P90), output tokens ÷ full duration on Y, and an automatic top broken-axis outlier slot when a single high-throughput group would compress the rest. Bubble area represents call count for Today and daily-average calls over recorded coverage for 7/28 days.
2. **Reasoning token share:** grouped by model and ordered by reasoning effort as horizontal two-segment stacked bars (solid reasoning tokens vs. tinted visible output), switching between `Share %` and `Avg / call`. Hover reveals per-call reasoning P50/P90, trigger rate, visible delivery throughput, and estimated reasoning cost at the model's standard output rate.
3. **Time rhythm & drift:** locks onto a single `model × effort` combination with a headline verdict strip (`Normal` / `Watch` / `High risk` / `Low-reasoning` / `Low sample`), a local-timezone 24-hour distribution (`Drift risk` / `Throughput` / `P50` with US workday reference shading and dashed `<15` low-sample bars), and a shared-axis dual-track `Throughput + Reasoning share` trend (`Daily` / `Intraday hourly`) that distinguishes congestion slowdown from reasoning degradation.
4. **Context load & cache:** bins single-call `input_tokens` into five buckets (`<32K`, `32–64K`, `64–128K`, `128–200K`, `200K+`) to chart latency/throughput scaling with a context-share donut, paired with a `≥32K` cache-hit impact panel comparing high hit (≥80%), partial hit (20–80%), and cache-miss (<20%) latency multipliers.

> Bounded, deduplicated aggregates are persisted locally in `~/Library/Application Support/codexU/inference-performance-v1.json` and the local warehouse—never storing prompts, responses, or paths, and never mislabeling metrics as TTFT or visible-text decode TPS.

### Per-Runtime Value Progress & Shared Model Pricing

- **Runtime-specific milestones & smooth log scale:** single-runtime views show month-to-date API-equivalent value below the three token cards with tailored subscription milestones—Codex (`Plus $20`, `Pro 100`, `Pro 200`, `Pro 500`), Claude Code (`Pro $20`, `Max $100`, `Ultra $200`), and Antigravity (`AI Pro $20`, `Ultra 5× $100`, `Ultra 20× $200`)—rendered on a smooth logarithmic scale (`log1p`) with dynamic ceiling expansion from `$10K`.
- **Month-end pace projection & usage-based mode:** hovering the headline amount reveals calendar-month total, projected month-end cost (using rolling 30-day smoothing on days 1–2), rolling 30-day total, and the 4-way token split. Verified usage-based accounts (`apiKey`, Bedrock, GCP, `usage_based`) automatically switch to **Monthly API estimate** without subscription payback framing.
- **Up-to-date shared pricing table:** macOS and Windows share `Resources/model-pricing.json` (see [docs/MODEL_PRICING.md](docs/MODEL_PRICING.md)), covering GPT-6.3/6.2/6.1/6/5.6 (including >272K long-context and Fast/Ultrafast/Batch multipliers), Claude Fable 5.2 / Opus 5.5 / Sonnet 5.5 / Haiku 5.5 (with separate 5m/1h cache-write pricing and Fast multipliers), and Gemini 4 Carbon/Argon/Neon/Helium/Hydrogen; uncataloged models are marked explicitly with `≈`.

### UI Theme Integration: 12 Liquid Glass Palettes & Codex Reader Styles

- **12 controlled Liquid Glass palettes with Metal hover-flow art motifs:** ships 12 curated palettes—**Default, Blue & White Porcelain, Forbidden City Red, A Thousand Li of Rivers, Dunhuang Apsara, Monterey Dawn, Ink & Xuan, Gilded Ginkgo, Sakura Mist, Arctic Aurora, Celestial Indigo, and Sunset Coral**—accessible directly from the new titlebar **🎨 Palette Gallery** button. Each card renders a dedicated Metal GPU optical motif (`artworkMotif`) that flows smoothly on hover under strict window-focus, occlusion, Low Power, thermal, and Reduce Motion gates. Community palettes enter only via repository review, license checks, and CI rendering validation.
- **AI Reader dual-client launcher & shared "Reader Styles" folio gallery (macOS):** integrates a unified titlebar `Reader` quick-launcher popover (dual status dots for Codex and Antigravity standalone apps; Antigravity IDE is unsupported), a compact menu bar quick strip, and a 3-column Liquid Glass folio gallery bridging a locally installed `@easyuseai/codex-md-reader` (`~/Applications/Codex Reader/reader` or global `cmr`, `≥ v0.3.0` for Antigravity, `≥ v0.3.1` recommended for Antigravity live hot-reload across routes and child windows). Supports light/dark specimen previews, one-click live theme hot-reloading across all running Reader clients, compatibility and honest upgrade hints on older `v0.1.x / v0.2.x` installs, and per-client confirmation-gated graceful restart when toggling between Native and Reader modes (never silent `SIGKILL` or silent `npm install`).

### Quotas, Menu Bar, Trends, Tasks & Native macOS Experience

- **Accurate rolling quotas & reset credits:** classifies Codex 5-hour, 7-day, and monthly windows (e.g., Team 43800-minute windows) by protocol duration and collapses automatically between single- and dual-ring layouts; surfaces available reset credits and full expiry tooltips when reported by Codex. Claude Code supports local transcript analytics and optional active `statusLine` quota snapshots.
- **Last public reset** in the macOS Codex view shows announcements from [GPT Resets](https://gpt-resets.com/?ref=gh-codexu) in local time. Click for the original post or turn it off in Settings → Window.
- **Transparent menu bar modes:** Minimal, Classic, and Rich densities with direction-encoded Used/Remaining progress (clockwise/left-to-right for used, counterclockwise/right-to-left for remaining), monochrome runtime templates matching effective menu bar appearance, and power-aware ring particles that pause when unfocused, occluded, on Low Power, under thermal pressure, or with Reduce Motion enabled.
- **Usage Trends, Projects, Tools & Skills:** 180-day daily heatmap, 30/60/90/180-day Top 8 + Other model area chart with dashed total curve and Token/Cost toggle, 7-day and all-time project rankings, and top 20 tool and Skill lists.
- **Dual-mode Task Boards (`Status` / `Projects`):** switches cleanly between source-faithful 4-column **Status** boards (Codex: Recent / To continue / Scheduled / Archived today; Claude Code: Active / Pending / Planned / Completed; Antigravity: Running / To continue / Scheduled / Archived today) and a 3-column **Projects** grouped view (pinning Scheduled automations at the top of the rightmost column), with clickable affordances only on cards backed by valid Session deep links.
- **Native window, typography controls, shortcuts & release-notes update prompt:** aligns with macOS HIG semantic typography (13pt / Regular default with 4-level Font Size and 4-level Font Weight sliders in Settings and automatic Bold Text accessibility adaptation), resizable from 820pt with native macOS full-screen support (`⌃⌘F`), optional background menu-bar-only mode after closing the window, customizable `Command + U` global toggle with exclusive-hotkey conflict detection, and a Liquid Glass update prompt that parses GitHub Release notes with one-click architecture-matched DMG download, 24-hour snooze, or skip-version controls (never silent installs).

## Keyboard Shortcuts & Actions

- `Command + U`: shows or hides the main window by default (customizable in Settings with at least two modifiers including Command or Control; blocks high-risk system shortcuts and detects exclusive conflicts; Backspace clears, Escape cancels).
- Titlebar unified runtime ghost buttons: **left-click** switches between `All / Codex / Claude Code / Antigravity`; **hover** shows full membership tier and source provenance; **right-click** lets you switch between `Auto-detect` and manual tier selection right from the titlebar.
- Titlebar `Reader` & `🎨` Palette buttons: `Reader` opens the dual-client mini folio popover to launch/activate Codex or Antigravity, hot-switch shared reading themes, or open the full "AI Reader Styles" gallery; `🎨` opens the 12-palette Liquid Glass gallery directly.
- Menu bar gauge icon: opens the runtime popover with the top **All Runtimes** strip and per-runtime quota/token cards; clicking any card opens the main window directly to that view.
- Main-window Refresh / Settings buttons: trigger an immediate refresh or configure language, appearance, font size and weight (4-level sliders), palette gallery, desktop & shared Reader styles (per-client Codex / Antigravity default launch modes), visible runtimes, per-runtime membership tiers, statistics time zone, menu bar preview, local warehouse maintenance, and update checks.
- System window controls: close, minimize, or enter native full screen (`⌃⌘F`); reopen after closing from the menu bar item or shortcut, and quit from the menu bar popover or app menu.

## First Install: Privacy & Security

codexU is distributed outside the Mac App Store. On first launch, macOS may block it until you manually allow it:

1. Open `codexU.app` once. If macOS says it cannot be opened, cancel the dialog.
2. Open **System Settings > Privacy & Security**.
3. In the **Security** section, click **Open Anyway** for `codexU.app`.
4. Confirm with Touch ID or your password, then click **Open**.

You can also right-click `codexU.app` in Finder and choose **Open**, then confirm the same security prompt.

codexU needs access to local Codex data under `~/.codex/`. When Claude Code or Antigravity stats are enabled, it also reads local transcripts, conversation metadata, and caches under `~/.claude/` or `~/.gemini/antigravity*`. If macOS asks for file or folder access, allow it so the app can read local usage, threads, and automation metadata.

## Install

### macOS

Download the DMG for your Mac architecture from GitHub Releases:

- Apple Silicon: `codexU-<version>-mac-arm64.dmg`
- Intel: `codexU-<version>-mac-x86_64.dmg`

1. Open the DMG.
2. Drag `codexU.app` into the `Applications` folder.
3. Open codexU from `Applications`.
4. Complete the **First Install: Privacy & Security** steps above if macOS blocks the first launch.

After installation, codexU checks GitHub Releases for new versions at most once per day by default, including beta releases. The check reads public release metadata only. When an update is available, codexU opens the browser to download the DMG or view the Release page; installation remains manual. You can turn off automatic checks or run a manual check from the System section in Settings.

### Windows

Download a Windows x86_64 installer from the [v1.6.1 Release](https://github.com/shanggqm/codexU/releases/tag/v1.6.1):

- MSI: `codexU-<version>-windows-x86_64.msi`
- NSIS: `codexU-<version>-windows-x86_64-setup.exe`

Choose either installer, double-click it, and follow the setup wizard. Install and use Codex locally first so it can generate usage data.

The Windows installers are not code-signed, so Windows may show a security prompt on first launch. Each installer has a matching `.sha256` checksum file. See [DISTRIBUTION.md](DISTRIBUTION.md) for verification instructions.

See the [Windows guide](docs/WINDOWS.en.md) for supported features and contribution links.

## Requirements

### macOS

- macOS 13 or later.
- At least one of Codex, Claude Code, or Google Antigravity installed or used locally (auto-detected by default; Codex quota requires a signed-in Codex account and `~/.codex/state_5.sqlite`).
- Claude Code support is optional: historical tokens come from `~/.claude/projects/**/*.jsonl`; quota requires a local `statusLine` snapshot cache.
- Google Antigravity support is optional (macOS): historical tokens and tasks come from `~/.gemini/antigravity*` transcripts and read-only `conversation_summaries.db`; official 5h/7d quota is read via the local `agy` CLI (`agy usage --json`), degrading cleanly to local-only stats when `agy` is absent.
- AI Reader Styles is optional (macOS): requires a locally installed `@easyuseai/codex-md-reader` (`~/Applications/Codex Reader/reader` or global `cmr`; Antigravity standalone app support requires `≥ 0.3.0`, and `≥ 0.3.1` is recommended for live theme hot-reloading across Antigravity routes and child windows; Antigravity IDE is not supported).
- Xcode Command Line Tools for building from source.

### Windows

- Windows 10/11 (x86_64). Verified on Windows 11; Windows 10 has not been tested on a physical machine.
- Codex installed locally, with local data generated under `%USERPROFILE%\.codex\`.
- The Windows version currently supports Codex only; Windows ARM64 is not currently in the release scope.

## Build From Source

```sh
make build
```

Run the app:

```sh
make run
```

Install to `/Applications`:

```sh
make install
```

Inspect the data source output:

```sh
make probe
```

## Package A DMG

```sh
make release
```

`make release` builds a DMG for the current build machine architecture. You can also build explicit Mac architectures:

```sh
make release-arm64
make release-intel
make release-all
```

Release artifacts are written to `dist/`, for example:

```text
dist/codexU-1.6.2-mac-arm64.dmg
dist/codexU-1.6.2-mac-arm64.dmg.sha256
dist/codexU-1.6.2-mac-x86_64.dmg
dist/codexU-1.6.2-mac-x86_64.dmg.sha256
```

For Developer ID signing and notarization, see [DISTRIBUTION.md](DISTRIBUTION.md).

## Data Sources

- **Codex account & quota:** resolves ChatGPT/Codex by bundle identity (`codex-cli/CodexCLI.app`, `codex-cli/bin/codex`, legacy app paths, standard CLI paths, and `~/.local/bin/codex` fallback) and queries `codex app-server` JSON-RPC (`account/read`, `account/rateLimits/read`, `account/usage/read`).
- **Codex local usage, tasks & automations:** `~/.codex/state_5.sqlite`, `token_count` / tool / Skill events in `~/.codex/sessions/**/rollout-*.jsonl{,.zst}` and `~/.codex/archived_sessions/*.jsonl{,.zst}`, and `~/.codex/automations/**/automation.toml`.
- **Claude Code local stats & optional quota:** assistant `message.usage` (preserving 5m vs. 1h cache writes, `speed`, and `service_tier`) and `tool_use.name` / explicit Skill attribution in `~/.claude/projects/**/*.jsonl`, `~/.claude/tasks/**/*.json`, and optional `~/Library/Caches/codexU/claude-code/statusline-snapshot.json`. Never reads Keychain or OAuth credentials.
- **Google Antigravity official quota & local stats:** isolated `agy usage --json` subprocess for multi-group 5h/7d quotas; deduplicated incremental ingestion of `transcript.jsonl` across `~/.gemini/antigravity`, `~/.gemini/antigravity-cli`, and `~/.gemini/antigravity-ide` (disjoint input/cache-read counts) plus read-only `conversation_summaries.db` (workspace URIs, run status, and parent/subagent hierarchy—never `preview` or message text).
- **4-card Inference Performance diagnostics:** completed Codex model calls from the latest 28 days of local rollouts, persisted as bounded deduplicated aggregates in `~/Library/Application Support/codexU/inference-performance-v1.json` and the local warehouse to drive latency/throughput scatter, reasoning share, 24h drift monitoring, and context load & cache impact without storing prompts, responses, or paths.
- **AI leadership:** merges factual and derived worker intervals from Codex (`task_started`/`task_complete` & threads), Claude Code (`turn_duration` & subagents), and Antigravity (main & subagent intervals) under ScoreModel v1.3, with evidence confidence displayed independently.
- **Value Progress & shared pricing:** estimates API-equivalent value locally from `Resources/model-pricing.json` (see [docs/MODEL_PRICING.md](docs/MODEL_PRICING.md)); not an official billing statement.
- **AI Reader Styles (optional):** reads local theme metadata and bundled WebP covers under `~/Applications/Codex Reader/` or global `cmr` read-only, and delegates per-client Reader Mode launch/switching for Codex and Antigravity standalone apps to the user's installed `reader` / `cmr` binary.
- **Update checks:** requests public GitHub Releases metadata for `shanggqm/codexU`, cached in `~/Library/Caches/codexU/update-check.json`.

See [RESEARCH.md](RESEARCH.md) and [SECURITY.md](SECURITY.md) for the complete data model, privacy boundaries, and fallback behavior.

## FAQ

### Is codexU an official OpenAI / Anthropic / Google product?

No. codexU is an unofficial, local-first open-source utility reading public local CLI protocols and structured local logs on your Mac.

### Does codexU upload my threads, code, credentials, or usage data?

No. codexU stays local-first, never reads OAuth credentials or Keychain secrets, never persists prompts, replies, or tool arguments, and never uploads usage, threads, paths, logs, or account data. Update checks request public GitHub Release metadata only.

### Why does codexU show remaining percentage instead of absolute quota?

Current local Codex and Antigravity APIs expose rolling-window percentages and reset times rather than absolute quota sizes, so codexU displays remaining or used percentages for each window.

### Why don't Claude Code and Antigravity automatically display my exact subscription tier?

Codex's `account/read` returns an official `planType`, so it resolves automatically. Claude Code's `claude auth status` does not expose subscription names (and codexU never reads Keychain or OAuth tokens), while Antigravity's `agy usage --json` returns bucket topology without a tier name. Right-click any runtime button in the titlebar or open **Settings → Runtime → Membership tiers** to pin your exact tier.

### Why is some data still syncing right after launch?

On startup, Home restores a compact `home-snapshot-v2.json` baseline (≤ 256 KiB, zero prompts or raw paths) while quota and tasks refresh independently. On a cross-day first launch, historical trends, 7-day/monthly/lifetime totals, and 7-day/28-day AI Leadership render immediately with an explicit baseline-syncing status, while today's card stays pending instead of showing fabricated zeros or yesterday's totals; today's hot sessions are then incrementally synced first. Long-term history is stored in a single-writer local incremental SQLite warehouse (`~/Library/Application Support/codexU/warehouse/v1/<root>/mart.sqlite`: 15-minute UTC buckets + 35-day rolling details, 128 MiB hard ceiling, supporting both `.jsonl` and `.jsonl.zst` sessions) with zero SQLite writes during quiet periods and zero reparsing on timezone or pricing rate changes. Settings provides manual warehouse rebuild and, once converged, optional manual cleanup of legacy `usage-index/v1` caches.

### Does codexU support Intel Macs?

Yes. Intel Macs should use `codexU-<version>-mac-x86_64.dmg`. From source, package it with `make release-intel`, or override `TARGET_TRIPLE="x86_64-apple-macos13.0"` from a compatible toolchain.

## License

MIT. See [LICENSE](LICENSE).

## WeChat Official Account

Scan the QR code to follow my WeChat official account for AI tools, Codex usage notes, and independent product building.

<img src="docs/wechat-official-account-qr.png" alt="WeChat official account QR code" width="220" />

## User Community

Scan to join the Chinese-language codexU user community for usage tips, issue feedback, and open-source collaboration.

<img src="docs/codexu-community-qr.jpg" alt="codexU user community WeChat QR code" width="320" />
