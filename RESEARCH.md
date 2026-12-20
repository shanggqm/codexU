# Codex usage and remaining limit notes

Date checked: 2026-07-15.

## Official model

Codex has two materially different accounting paths:

- ChatGPT sign-in: Codex usage follows the ChatGPT workspace, plan, RBAC, retention, and residency settings. The plan exposes usage limits and credits through ChatGPT/Codex account surfaces.
- API key sign-in: Codex usage follows the OpenAI Platform organization and standard API token pricing.

Official Codex pages used:

- https://developers.openai.com/codex/pricing
- https://developers.openai.com/codex/auth
- https://developers.openai.com/codex/app-server
- https://developers.openai.com/codex/cli/slash-commands
- https://developers.openai.com/codex/app/settings

## Account remaining limit

The stable-looking local path is Codex app-server JSON-RPC:

1. Start `codex app-server` over stdio.
2. Send `initialize` with `capabilities.experimentalApi = true`.
3. Send `initialized`.
4. Call:
   - `account/read`
   - `account/rateLimits/read`
   - `account/usage/read`

The generated schema for the installed Codex 0.144.2 runtime includes:

- `GetAccountRateLimitsResponse`
- `RateLimitSnapshot`
- `RateLimitWindow`
- `RateLimitResetCreditsSummary`
- `RateLimitResetCredit`
- `GetAccountTokenUsageResponse`
- `AccountTokenUsageSummary`

`account/rateLimits/read` returns rolling windows as percentages, not absolute token quota numbers. The response uses nullable `primary` and `secondary` transport slots. Those slot names do not define a fixed 5-hour or 7-day meaning; clients must classify each returned window by `windowDurationMins`. Known durations today: 300 (5h), 10080 (7d), and calendar-month style windows in the 28–31 day range (for example Team accounts returning 43800 minutes). The domain snapshot preserves 5h, 7d, and monthly windows independently, including responses that contain 7d and monthly together; display order and Palette primary/secondary roles are assigned only in the UI.

Observed response combinations on this machine include:

- primary: 300 minutes, secondary: 10080 minutes
- primary: 10080 minutes, secondary: null
- each window has `usedPercent` and `resetsAt`

The same response can include the optional top-level `rateLimitResetCredits` object. Its required `availableCount` is the authoritative number of earned reset credits currently available. The optional `credits` array is detail-only: `null` means the backend returned only the count, and the backend may cap the array, so clients must not infer the count from its length. Missing `rateLimitResetCredits` means unsupported or unknown; it is not treated as zero. A present count of zero means the account supports the field but has no available reset credits.

codexU reads `availableCount` and the optional `expiresAt` Unix timestamp from each returned available-credit detail row. It does not infer missing rows or expiry dates: when the backend omits or caps `credits`, the UI keeps the authoritative total and marks the unmatched expiry details as unavailable. Backend titles and descriptions are not displayed. codexU never calls `account/rateLimitResetCredit/consume`, because redeeming a credit is an account mutation and this widget is read-only.

The widget therefore normalizes all returned slots before exposing quota data to the UI:

- 300 minutes: 5-hour quota
- 10080 minutes: 7-day quota
- missing, duplicate, or unknown durations: left unclassified and never labeled as 5-hour or 7-day quota

So this widget computes account remaining limit as:

```text
remainingPercent = 100 - usedPercent
```

That is a real account-limit percentage from Codex, but it is not an absolute number of turns, messages, or tokens.

## Local token usage

Codex keeps local thread inventory in `~/.codex/state_5.sqlite`. The `threads` table has a `tokens_used` column. This widget uses it for local historical usage:

- lifetime: sum of all `threads.tokens_used`
- today: sum where `threads.updated_at` is after local day start
- last 7 days: sum where `threads.updated_at` is in the current local 7-day window

This is useful for local activity tracking, but it is not the authoritative remaining account quota. A thread can be updated later, so daily grouping is an approximation based on last update time.

## Detailed local token usage

Codex session JSONL files under `~/.codex/sessions/**/rollout-*.jsonl` and `~/.codex/archived_sessions/*.jsonl` include `event_msg` records with `payload.type = token_count`. Those records expose:

- `input_tokens`
- `cached_input_tokens`
- `output_tokens`
- `reasoning_output_tokens`
- `total_tokens`

The widget treats `cached_input_tokens` as a subset of input tokens. Cost estimation therefore uses:

```text
uncached_input = input_tokens - cached_input_tokens
estimated_cost =
  uncached_input / 1M * input_price
+ cached_input_tokens / 1M * cached_input_price
+ output_tokens / 1M * output_price
```

`reasoning_output_tokens` is shown only as a sub-detail of output and is not added again for cost.

The JSONL stream can contain repeated cumulative token snapshots, so the parser computes deltas from consecutive `total_token_usage` snapshots per session instead of summing every record directly. For daily and monthly buckets, each positive delta is assigned to the timestamp of its `token_count` event. This is more precise than grouping a whole thread by `threads.updated_at`, but it is still a local estimate rather than an official invoice.

## What this widget intentionally avoids

- It does not read `~/.codex/auth.json` token values.
- It does not call private ChatGPT web endpoints directly.
- It does not parse prompt or tool payloads from session logs; it filters only `token_count` event lines.

## Current implementation choice

The widget displays both kinds of data separately:

- Account limit remaining: from `account/rateLimits/read`
- Available rate-limit resets: `rateLimitResetCredits.availableCount`, with per-credit expiry from optional `credits[].expiresAt`
- Local token usage: from `threads.tokens_used`
- Detailed token split and API-equivalent value: from local JSONL `token_count` events, with SQLite as the source of session paths and model names.

If app-server is unavailable, the widget falls back to SQLite-only mode and marks account-limit data as unavailable.

## Claude Code local support

Claude Code does not expose the same local `account/rateLimits/read` app-server API as Codex. v0.4.0 therefore separates historical usage from active quota:

- Historical token usage: parsed from assistant `message.usage` fields in `~/.claude/projects/**/*.jsonl`.
- Cache split: `cache_read_input_tokens` maps to `cachedInputTokens`, while `cache_creation_input_tokens` maps to `cacheWriteInputTokens` (with `cache_creation.ephemeral_1h_input_tokens` tracked separately from 5-minute writes so 1.25× vs 2.0× cache-write pricing is preserved accurately). `usage.speed` (such as `"fast"`) and `usage.service_tier` are also extracted.
- Project attribution: uses transcript `cwd` first, then best-effort decoding of the Claude project directory name.
- Tool usage: counts only `tool_use.name`; it does not retain tool arguments or output.
- Skill usage: uses explicit Skill attribution fields when present and the `Skill` tool name as a fallback.
- Task board: reads `~/.claude/tasks/**/*.json` status and subject fields.
- Active quota: optional `~/Library/Caches/codexU/claude-code/statusline-snapshot.json` with 5-hour and 7-day used percentages. Missing snapshots are shown as unavailable, and snapshots older than 15 minutes are marked stale.

Claude Code API-equivalent value uses the shared `Resources/model-pricing.json` catalog (covering Claude Fable 5.2, Opus/Sonnet/Haiku 5.5, 4.x, and legacy 3.x models); uncataloged versions fall back to family or catalog reference rates and are explicitly flagged with `usesReferencePricing = true`.

## Google Antigravity local support (macOS)

Antigravity exposes both a documented CLI quota surface and local structured transcripts:

- Official quota: invoked via `agy usage --json` in an isolated POSIX process group (`posix_spawn` + `POSIX_SPAWN_SETPGROUP`) with bounded output (512 KiB) and an 8-second timeout. Responses return `groups[]` (typically `Gemini Models` as primary and `Claude and GPT models` as secondary) with 5-hour and weekly buckets. Plans without separate quota buckets (for example Google Workspace) return empty groups and are marked as having no independent 5h/7d buckets; missing `agy` degrades to local-only statistics.
- Local token usage: ingested into the local SQLite warehouse (`mart.sqlite`, schema v3) from `transcript.jsonl` under `~/.gemini/antigravity`, `~/.gemini/antigravity-cli`, and `~/.gemini/antigravity-ide` (deduplicated by `conversation_id`).
- Disjoint token semantics: unlike Codex, Antigravity `PLANNER_RESPONSE` and `CHECKPOINT` events report `input_tokens` (uncached) and `cache_read_tokens` as disjoint counters, so `totalInput = input_tokens + cache_read_tokens`.
- Model pricing: effort suffixes (`-high`, `-medium`, `-low`, `-thinking`) are normalized before matching `Resources/model-pricing.json`. Official Gemini 4 (Carbon/Argon/Neon/Helium/Hydrogen) and Claude 5.5/4.x rates are matched directly; uncataloged models and `CHECKPOINT` calls without a model name remain explicitly flagged with `usesReferencePricing = true`.
- Tools, Skills, projects, and tasks: only `tool_calls[].name` and `read_file` paths ending in `/SKILL.md` are retained (prompts, replies, thinking, and non-Skill arguments are discarded). Project attribution reads `workspace_uris` from read-only `conversation_summaries.db`, and the 4-column task board reflects main conversation states (`RUNNING`, `IDLE`, `archived`) while excluding subagent conversations.
- Inference performance: Antigravity transcripts do not currently record full call duration and reasoning token splits, so the Inference Performance tab explicitly renders an unsupported state rather than fabricating metrics.

## Cross-runtime summary, membership tiers, value progress & inference diagnostics

- **All-Runtimes summary mode (`全部` / `All`)**: `RuntimeAvailabilityDetector` performs O(1) local path/executable checks (zero subprocesses, zero network) to discover installed runtimes; when ≥ 2 runtimes are visible, the main window and menu bar default to `All` mode, showing side-by-side quota rings (never summing or averaging quota percentages across providers), exact token/cost sums across visible runtimes, unified 4-column tasks, cross-runtime canonicalized projects/Skills/tools, and a `Model | Runtime` dimension switch on the Usage Trend area chart. Menu bar summaries follow the bottleneck rule (lowest remaining percentage across visible windows/groups, excluding authoritatively unlimited accounts).
- **Membership tier provenance**: Codex reads official `account.type` and `account.planType` from `codex app-server` (`account/read`). Claude Code's `claude auth status` does not expose subscription tiers and codexU intentionally avoids reading OAuth credentials or Keychain tokens; Antigravity's `agy usage --json` exposes bucket topology (5h+weekly consumer paid vs weekly-only vs Workspace/no buckets) rather than exact tier names. `RuntimeMembershipTierResolver` therefore combines official Codex fields, honest Antigravity bucket-structure inference, and optional local user overrides (`UserDefaults`), leaving undetected tiers visually neutral rather than fabricating values.
- **Per-runtime Value Progress (`WoolProgressScale`)**: Uses runtime-specific subscription milestones—Codex (`Plus $20`, `Pro 100`, `Pro 200`, `Pro 500`), Claude Code (`Pro $20`, `Max $100`, `Ultra $200`), and Antigravity (`AI Pro $20`, `Ultra 5× $100`, `Ultra 20× $200`)—on a smooth logarithmic scale (`log1p(v / 40) / log1p(cap / 40)`) with automatic ceiling expansion from `$10K`, month-end run-rate projection (using rolling 30-day smoothing during the first two days of a month), and automatic switch to `Monthly API estimate` for verified usage-based accounts (`apiKey`, Bedrock, GCP, `usage_based`).
- **Multi-perspective Inference Performance & Home Pulse (Codex)**: Built from bounded, deduplicated local rollout samples persisted in `~/Library/Application Support/codexU/inference-performance-v1.json` (plus warehouse detail rows) without storing prompts, replies, or paths. Surfaces an always-visible Home **Inference Pulse** strip (status verdict, `model × effort` switcher, 28d-baseline EQ rhythm bars, throughput/P50/reasoning share, and cache-miss slowdown alerts) alongside four diagnostic views under a unified `Today / 7d / 28d` selector: (1) latency & throughput P50→P90 scatter with automatic broken-axis outlier slot, (2) reasoning token share (`Share %` / `Avg / call`) with per-call P50/P90, trigger rate, visible delivery throughput, and standard-rate estimated reasoning cost, (3) 24-hour time rhythm & drift monitor (`risk` / `throughput` / `P50 duration` with US workday highlight plus daily/intraday dual-track trends) powered by a context-stratified 5-bucket Empirical Bayes expected baseline, leave-one-out 28-day baseline isolation (`[-28d, +1d)` reference pool), sample-size confidence shrinkage, healthy-side upper semi-IQR volatility calibration, and a single-session Watch cap (`≤44`) until corroborated across `≥2` distinct sessions, and (4) context load & cache impact (latency/throughput degradation across context buckets, context size donut distribution, and cache-hit impact).
