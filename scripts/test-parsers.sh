#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ "${CODEXU_SKIP_BUILD:-0}" != "1" ]]; then
  make build >/dev/null
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PROJECT_DIR="$TMP_DIR/.claude/projects/-tmp-claude-fixture"
CACHE_DIR="$TMP_DIR/cache"
mkdir -p "$PROJECT_DIR" "$CACHE_DIR/claude-code"
cp tests/fixtures/claude-code-session.jsonl "$PROJECT_DIR/session.jsonl"
PATH=/usr/bin:/bin /usr/bin/ruby -e 'time = Time.at(1_783_954_496, 492_086); File.utime(time, time, ARGV[0])' "$PROJECT_DIR/session.jsonl"

cat > "$CACHE_DIR/claude-code/statusline-snapshot.json" <<'JSON'
{
  "schemaVersion": 1,
  "capturedAt": "2026-07-07T07:00:00.000Z",
  "rateLimits": {
    "fiveHour": {
      "usedPercentage": 25,
      "resetsAt": "2026-07-07T10:00:00.000Z"
    },
    "sevenDay": {
      "usedPercentage": 40,
      "resetsAt": "2026-07-14T07:00:00.000Z"
    }
  }
}
JSON

OUTPUT="$TMP_DIR/out.json"
CODEXU_HOME_OVERRIDE="$TMP_DIR" \
CODEXU_CACHE_OVERRIDE="$CACHE_DIR" \
CODEXU_RUNTIME_FILTER="claude-code" \
  build/codexU.app/Contents/MacOS/codexU --dump-json > "$OUTPUT"

grep -q '"schemaVersion" : 2' "$OUTPUT"
grep -q '"id" : "claude-code"' "$OUTPUT"
grep -q '"name" : "Read"' "$OUTPUT"
grep -q '"remainingPercent" : 75' "$OUTPUT"
grep -q '"visibleTotalTokens" : 1900' "$OUTPUT"

MART_DB="$(find "$CACHE_DIR/warehouse/v1" -name 'mart.sqlite' -print -quit)"
test -n "$MART_DB"
test -f "$MART_DB"

# Unreadable source file with unchanged stat must still serve the persisted warehouse
# totals without re-opening or zeroing out history.
chmod 000 "$PROJECT_DIR/session.jsonl"
MIGRATED_OUTPUT="$TMP_DIR/out-migrated.json"
CODEXU_HOME_OVERRIDE="$TMP_DIR" \
CODEXU_CACHE_OVERRIDE="$CACHE_DIR" \
CODEXU_RUNTIME_FILTER="claude-code" \
  build/codexU.app/Contents/MacOS/codexU --dump-json > "$MIGRATED_OUTPUT"

grep -q '"visibleTotalTokens" : 1900' "$MIGRATED_OUTPUT"

# A subsequent warm load must also leave the warehouse SQLite file untouched (zero writes).
FIRST_CACHE_MTIME="$(stat -f %m "$MART_DB")"
sleep 1
WARM_OUTPUT="$TMP_DIR/out-warm.json"
CODEXU_HOME_OVERRIDE="$TMP_DIR" \
CODEXU_CACHE_OVERRIDE="$CACHE_DIR" \
CODEXU_RUNTIME_FILTER="claude-code" \
  build/codexU.app/Contents/MacOS/codexU --dump-json > "$WARM_OUTPUT"

grep -q '"visibleTotalTokens" : 1900' "$WARM_OUTPUT"
test "$FIRST_CACHE_MTIME" = "$(stat -f %m "$MART_DB")"

echo "parser fixture checks passed"
