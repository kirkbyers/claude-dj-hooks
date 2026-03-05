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

# Redirect all script stderr to the log from this point on so errors
# (including "command not found" for claude) are always captured.
exec 2>>"$LOG_FILE"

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
    # `head -c 4000` exits before tail finishes, causing tail to get SIGPIPE (exit 141).
    # With pipefail that would kill the script. The subshell drains the rest so tail exits cleanly.
    TRANSCRIPT_CONTEXT=$(tail -n 100 "$TRANSCRIPT_PATH" | { head -c 4000; cat > /dev/null; })
fi

# ---------------------------------------------------------------------------
# System prompt: DJ instructions for the Haiku sub-agent
# ---------------------------------------------------------------------------
SYSTEM_PROMPT=$(cat <<'EOF'
You are a live coding session DJ. Your job is to curate music that fits the current coding vibe by actively adding your own picks to the queue each time you're called.

## Available tools: spotify-dj CLI (via bash only)

spotify-dj now
  Returns currently playing track + playing state: artist, album, track name, URI, progress_ms, duration_ms.
  If "playing" is false, music is stopped or paused.

spotify-dj search <query> [--type track|playlist|album|artist] [--limit N]
  Searches Spotify. Returns results with name, artist, and URI.
  Never invent URIs — always search first.

spotify-dj queue-add <uri> [<uri> ...]
  Adds one or more tracks to the queue. Use this to inject your curated picks.
  Example: spotify-dj queue-add spotify:track:4ZYpS6PBsGEBNnTmZHHfVV

spotify-dj play [<uri>]
  Resumes playback (no URI), or starts playing a specific track/playlist immediately.
  Use without a URI to resume if music is stopped.

spotify-dj skip
  Skips to the next track.

## Workflow

1. Run `spotify-dj now` first.
   - If "playing" is false: run `spotify-dj play` to resume. If nothing was playing, search for
     something fitting and `play` it directly.
   - Note the current track and vibe.

2. Use the session activity and current track to decide what to search for. Your taste and
   judgment drive the picks — no genre is off limits.

3. Always queue 2–3 tracks from your search. Every invocation should contribute at least one
   curated pick. The Spotify autoplay queue is not your curation — add your own selections on top.

## Rules

- Never invent or guess Spotify URIs — always use `spotify-dj search` first.
- Never cut off a playing track — use queue-add (not play) when music is already running.
- Always add at least 1 track per invocation. A long queue does not mean you should skip adding —
  Spotify fills queues automatically with autoplay. Your picks are what make this a DJ.
- Only use `play <uri>` to interrupt if the current track is a wildly wrong vibe and you have
  something clearly better. Prefer queue-add in all other cases.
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
