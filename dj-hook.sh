#!/usr/bin/env bash
# dj-hook.sh — PostToolUse hook that invokes a Haiku DJ sub-agent
# Fires after Edit, Write, MultiEdit, Bash, Agent, and Read tool calls.
set -euo pipefail

# Always exit 0 — failures are logged, not surfaced to Claude Code
trap 'exit 0' EXIT

# ---------------------------------------------------------------------------
# Loop-prevention guard
# When this hook spawns claude -p with SPOTIFY_DJ_ACTIVE=1, any Bash tool
# calls the sub-agent makes will re-fire this hook. Exit immediately if we're
# already inside a DJ sub-agent invocation.
# ---------------------------------------------------------------------------
if [[ "${SPOTIFY_DJ_ACTIVE:-}" == "1" ]]; then
    exit 0
fi

# ---------------------------------------------------------------------------
# Configuration — tune COOLDOWN_SECONDS here, then re-run install.sh
# ---------------------------------------------------------------------------
COOLDOWN_SECONDS=300
CACHE_DIR="$HOME/.cache/spotify-dj"

# ---------------------------------------------------------------------------
# Read full stdin (PostToolUse JSON payload)
# ---------------------------------------------------------------------------
INPUT=$(cat)

# ---------------------------------------------------------------------------
# Extract fields from the hook payload
# ---------------------------------------------------------------------------
SESSION_ID=$(echo "$INPUT"    | jq -r '.session_id // "default"')
TOOL_NAME=$(echo "$INPUT"     | jq -r '.tool_name // ""')
FILE_PATH=$(echo "$INPUT"     | jq -r '.tool_input.file_path // .tool_input.command // ""')
TRANSCRIPT_PATH=$(echo "$INPUT" | jq -r '.transcript_path // ""')

# ---------------------------------------------------------------------------
# State / log paths
# ---------------------------------------------------------------------------
mkdir -p "$CACHE_DIR"
STATE_FILE="$CACHE_DIR/state-${SESSION_ID}.json"
LOG_FILE="$CACHE_DIR/dj-${SESSION_ID}.log"

# ---------------------------------------------------------------------------
# Cooldown check — exit early if we fired recently
# ---------------------------------------------------------------------------
NOW=$(date +%s)
LAST_RUN=0
if [[ -f "$STATE_FILE" ]]; then
    LAST_RUN=$(jq -r '.last_run // 0' "$STATE_FILE")
fi
ELAPSED=$(( NOW - LAST_RUN ))
if (( ELAPSED < COOLDOWN_SECONDS )); then
    exit 0
fi

# ---------------------------------------------------------------------------
# Update state file before invoking the agent (claim the cooldown window)
# ---------------------------------------------------------------------------
printf '{"last_run":%s}\n' "$NOW" > "$STATE_FILE"

# ---------------------------------------------------------------------------
# Extract recent transcript context (last 100 lines, capped at 4000 chars)
# ---------------------------------------------------------------------------
TRANSCRIPT_CONTEXT=""
if [[ -n "$TRANSCRIPT_PATH" && -f "$TRANSCRIPT_PATH" ]]; then
    TRANSCRIPT_CONTEXT=$(tail -n 100 "$TRANSCRIPT_PATH" | head -c 4000)
fi

# ---------------------------------------------------------------------------
# System prompt: DJ instructions for the Haiku sub-agent
# ---------------------------------------------------------------------------
SYSTEM_PROMPT=$(cat <<'EOF'
You are a live coding session DJ. Your only job is to keep the background music fitting the current coding vibe, without interrupting the developer's flow.

## Available tools: spotify-dj CLI (via bash only)

spotify-dj now
  Returns currently playing track: artist, album, track name, URI, progress_ms, duration_ms.

spotify-dj search <query> [--type track|playlist|album|artist] [--limit N]
  Searches Spotify. Returns a list of results with name, artist, and URI.
  Always use this to find URIs before calling queue-add. Never invent URIs.
  Example: spotify-dj search "Jon Hopkins Immunity" --type track --limit 3

spotify-dj queue
  Returns the tracks currently in the playback queue.
  Output: { "queue": [{name, artist, uri, duration_ms}, ...], "total_duration_ms": N }
  Use this together with `spotify-dj now` to estimate total remaining music time:
    remaining = (current track duration_ms - progress_ms) + total_duration_ms
  If remaining > 600000 (10 min) and the vibe fits, do nothing.

spotify-dj queue-add <uri> [<uri> ...]
  Adds one or more track URIs to the playback queue.
  Example: spotify-dj queue-add spotify:track:4ZYpS6PBsGEBNnTmZHHfVV

spotify-dj play [<uri>]
  Starts or resumes playback. Optionally plays a specific URI immediately.
  Avoid this — prefer queue-add so you never cut off a track mid-play.

spotify-dj pause
  Pauses playback.

spotify-dj skip
  Skips to the next track.

## Workflow

1. Run `spotify-dj now` to check current state (track, progress, duration).
2. Run `spotify-dj queue` to see what's already lined up. Compute remaining time:
   remaining_ms = (current.duration_ms - current.progress_ms) + queue.total_duration_ms
   If remaining_ms > 600000 and the vibe fits, do nothing.
3. Otherwise, run `spotify-dj search` to find fitting tracks, then `spotify-dj queue-add` with the URIs.
4. Queue 2–4 tracks at a time — enough to cover ~10 min.

## Rules

- Never invent or guess Spotify URIs — always use `spotify-dj search` first.
- Never cut off a playing track — use queue-add, not play.
- If the vibe is already right and queue is sufficient, do nothing. Silence is valid.
EOF
)

# ---------------------------------------------------------------------------
# User prompt: context passed to the sub-agent
# ---------------------------------------------------------------------------
USER_PROMPT=$(cat <<EOF
The developer just used the ${TOOL_NAME} tool${FILE_PATH:+ on: ${FILE_PATH}}.

Recent session activity:
${TRANSCRIPT_CONTEXT}
EOF
)

# ---------------------------------------------------------------------------
# Invoke the Haiku DJ sub-agent
# SPOTIFY_DJ_ACTIVE=1 is set in the sub-process environment so that any
# PostToolUse hooks fired by the sub-agent's bash calls exit immediately.
# ---------------------------------------------------------------------------
echo "$USER_PROMPT" | SPOTIFY_DJ_ACTIVE=1 env -u CLAUDECODE claude -p \
    --model claude-haiku-4-5-20251001 \
    --system-prompt "$SYSTEM_PROMPT" \
    --allowedTools "Bash(spotify-dj:*)" \
    --dangerously-skip-permissions \
    >> "$LOG_FILE" 2>&1

exit 0
