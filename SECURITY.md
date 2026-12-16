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
- optional `~/Library/Caches/codexU/update-check.json` for cached GitHub Release update metadata

It should not upload local usage, transcript, task, thread, account, or path data to a third-party service. Claude Code transcript parsing must not store prompt text, assistant response text, tool arguments, or tool output.

## Network Scope

codexU is local-first. The update checker may request public GitHub Release metadata from `https://api.github.com/repos/shanggqm/codexU/releases` during automatic checks when enabled or when the user manually checks for updates.

Update requests must not include local usage, transcript, task, thread, account, path, prompt, response, tool argument, or tool output data. The update checker may send standard HTTPS headers such as `User-Agent` and `If-None-Match` for ETag caching.

codexU must not silently download, install, replace, or relaunch the app as part of the GitHub Release check. It may open the user's default browser to a matching DMG asset or the Release page.

## Derived startup data

The home display cache (`~/Library/Caches/codexU/home-snapshot-v2.json`) retains at most two 256 KiB snapshots containing compact daily trend rollups, leadership summaries, and bounded project/tool/skill display names (hashed IDs only, zero raw file paths, zero prompts/replies/tool arguments/account quotas). On a cross-day cold start, historical baselines render immediately while today's metrics stay explicitly pending (`isTodayPending`) rather than showing fabricated zeros or yesterday's totals. Files use mode 0600 inside a 0700 directory with atomic replacement and fsync. Local incremental analytics live in a single-writer SQLite warehouse (`~/Library/Application Support/codexU/warehouse/v1/<root-hash>/mart.sqlite`, mode 0600 inside 0700, `O_NOFOLLOW`, `flock`, 128 MiB `max_page_count` ceiling) storing 15-minute UTC usage buckets, tool/skill counts, and 35-day rolling inference/leadership detail rows—never prompts, replies, or raw transcripts. Compressed `.jsonl.zst` sessions are decoded to unlinked 0600 temporary descriptors inside isolated parser helper processes (`--warehouse-parse-helper`) with bounded frames, responses, and deadlines. Original Codex databases are opened read-only. No usage, path, transcript, or account information is uploaded.
