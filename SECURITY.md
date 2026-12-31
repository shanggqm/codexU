# Security Policy

## Supported Versions

The latest version on the default branch is the supported version.

## Reporting A Vulnerability

Please report security issues privately instead of opening a public issue when the report includes account data, local file paths, thread titles, local Codex database contents, or other sensitive information.

Include:

- macOS version.
- codexU version.
- Whether the issue affects app launch, local file reads, quota reads, packaging, or update distribution.
- Minimal reproduction steps without private Codex data.

## Local Data Scope

codexU reads:

- `~/.codex/state_5.sqlite`
- `~/.codex/automations/**/automation.toml`
- local responses from `codex app-server`
- `~/.codex/sessions/**/rollout-*.jsonl`, `~/.codex/sessions/**/rollout-*.jsonl.zst`, and `~/.codex/archived_sessions/*.jsonl{,.zst}` token metadata
- `~/.claude/projects/**/*.jsonl` assistant `message.usage` and `tool_use.name` metadata
- `~/.claude/tasks/**/*.json` task status/title metadata
- optional `~/Library/Caches/codexU/claude-code/statusline-snapshot.json`
- optional Google Antigravity local usage transcripts under `~/.gemini/antigravity`, `~/.gemini/antigravity-cli`, and `~/.gemini/antigravity-ide` (`PLANNER_RESPONSE` / `CHECKPOINT` token/model counts, `tool_calls[].name`, and `/SKILL.md` read paths only), read-only `conversation_summaries.db` (metadata, workspace URIs, and run status—never `preview` or prompt/reply/thinking text), and official quota output via an isolated `agy usage --json` subprocess (never reading OAuth/credential files or probing undocumented local ports)
- optional `~/Library/Caches/codexU/update-check.json` for cached GitHub Release update metadata
- optional local `@easyuseai/codex-md-reader` installation metadata, theme JSON files, and bundled WebP artwork under `~/Applications/Codex Reader/` (or a user-installed global `cmr` package), opened read-only with `O_NOFOLLOW` and bounded file-size limits
- local `UserDefaults` UI preferences (including optional user-selected membership tier display overrides; codexU never reads Keychain secrets or OAuth tokens to infer subscription tiers)

When the user explicitly launches or switches Desktop Reader Mode for Codex or Antigravity (standalone app; Antigravity IDE is unsupported), codexU bridges to the user's locally installed `~/Applications/Codex Reader/reader` (or global `cmr` / `codex-md-reader`, `≥ v0.3.0` for Antigravity), which starts `com.openai.codex` or `com.google.antigravity` via a local `--remote-debugging-pipe` solely to inject local Markdown preview styles without opening network debugging ports, reading document text, or uploading content. codexU never silently runs `npm install` or sends `SIGKILL` / `forceTerminate()` to either desktop app; switching between Native Mode and Reader Mode requires explicit per-client user confirmation and uses graceful termination only.

It should not upload local usage, transcript, task, thread, account, or path data to a third-party service. Local transcript parsing across Codex, Claude Code, and Antigravity must not store prompt text, assistant response text, thinking text, tool arguments, or tool output.

## Network Scope

codexU is local-first. The update checker may request public GitHub Release metadata from `https://api.github.com/repos/shanggqm/codexU/releases` during automatic checks when enabled or when the user manually checks for updates.

On macOS, **Show last public reset** (on by default under Settings → Window) makes a public GET to `https://gpt-resets.com/api/v1/status?format=codex-resets&ref=gh-codexu` only while the main window is active in the Codex view, at most once per 15 minutes including failures. The fixed referral identifies the integration. The server sees the connecting IP and standard HTTPS headers including `User-Agent: codexU/<version>`. No cookies, credentials, user identifiers, account or usage data are sent. The last valid response and attempt time are cached locally in user defaults. Turning the switch off stops requests. The post and tracker links open in the browser only on click.

Update requests must not include local usage, transcript, task, thread, account, path, prompt, response, tool argument, or tool output data. The update checker may send standard HTTPS headers such as `User-Agent` and `If-None-Match` for ETag caching.

codexU must not silently download, install, replace, or relaunch the app as part of the GitHub Release check. It may open the user's default browser to a matching DMG asset or the Release page.

## Derived startup data

The home display cache (`~/Library/Caches/codexU/home-snapshot-v2.json`) retains at most two 256 KiB snapshots containing compact daily trend rollups, leadership summaries, and bounded project/tool/skill display names (hashed IDs only, zero raw file paths, zero prompts/replies/tool arguments/account quotas). On a cross-day cold start, historical baselines render immediately while today's metrics stay explicitly pending (`isTodayPending`) rather than showing fabricated zeros or yesterday's totals. Files use mode 0600 inside a 0700 directory with atomic replacement and fsync. Local incremental analytics live in a single-writer SQLite warehouse (`~/Library/Application Support/codexU/warehouse/v1/<root-hash>/mart.sqlite`, mode 0600 inside 0700, `O_NOFOLLOW`, `flock`, 128 MiB `max_page_count` ceiling) storing 15-minute UTC usage buckets, tool/skill counts, and 35-day rolling inference/leadership detail rows—never prompts, replies, or raw transcripts. Compressed `.jsonl.zst` sessions are decoded to unlinked 0600 temporary descriptors inside isolated parser helper processes (`--warehouse-parse-helper`) with bounded frames, responses, and deadlines. Original Codex databases are opened read-only. No usage, path, transcript, or account information is uploaded.
