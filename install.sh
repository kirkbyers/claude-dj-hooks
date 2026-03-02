#!/usr/bin/env bash
# install.sh — Deploy dj-hook.sh to .claude/hooks/ and register it in .claude/settings.json
set -euo pipefail

# ---------------------------------------------------------------------------
# Verify we're running from the project root (hooks/ must be present)
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

if [[ ! -f "$PROJECT_ROOT/hooks/dj-hook.sh" ]]; then
    echo "ERROR: Run this script from the project root:" >&2
    echo "  bash hooks/install.sh" >&2
    exit 1
fi

USER_CLAUDE_DIR="$HOME/.claude"
HOOKS_DIR="$USER_CLAUDE_DIR/hooks"
SETTINGS_FILE="$USER_CLAUDE_DIR/settings.json"
HOOK_SCRIPT="$HOOKS_DIR/dj-hook.sh"

# ---------------------------------------------------------------------------
# Create .claude/hooks/ if it doesn't exist
# ---------------------------------------------------------------------------
mkdir -p "$HOOKS_DIR"

# ---------------------------------------------------------------------------
# Copy the hook script and make it executable
# ---------------------------------------------------------------------------
cp "$PROJECT_ROOT/hooks/dj-hook.sh" "$HOOK_SCRIPT"
chmod +x "$HOOK_SCRIPT"
echo "Copied hooks/dj-hook.sh → ~/.claude/hooks/dj-hook.sh"

# ---------------------------------------------------------------------------
# Backup existing settings.json if present
# ---------------------------------------------------------------------------
MADE_BACKUP=false
if [[ -f "$SETTINGS_FILE" ]]; then
    cp "$SETTINGS_FILE" "${SETTINGS_FILE}.bak"
    MADE_BACKUP=true
    echo "Backed up ~/.claude/settings.json → ~/.claude/settings.json.bak"
fi

# ---------------------------------------------------------------------------
# Merge the PostToolUse hook entry into .claude/settings.json
#
# Strategy:
#   1. Read existing settings (or start with {})
#   2. Strip any existing DJ hook entry with the same command (dedup)
#   3. Append the new entry
#
# The command uses an absolute path expanded at install time.
# ---------------------------------------------------------------------------
HOOK_CMD="$HOME/.claude/hooks/dj-hook.sh"

CURRENT=$(if [[ -f "$SETTINGS_FILE" ]]; then cat "$SETTINGS_FILE"; else echo '{}'; fi)

echo "$CURRENT" | jq \
    --arg cmd "$HOOK_CMD" \
    '
    .hooks.PostToolUse = (
        ((.hooks // {}).PostToolUse // [])
        | map(select(
            (.hooks // []) | map(.command == $cmd) | any | not
          ))
        | . + [{
            "matcher": "Edit|Write|MultiEdit|Bash|Agent|Read",
            "hooks": [{
                "type": "command",
                "command": $cmd,
                "async": true,
                "timeout": 120
            }]
          }]
    )
    ' > "${SETTINGS_FILE}.tmp"

# ---------------------------------------------------------------------------
# Validate the written JSON before committing
# ---------------------------------------------------------------------------
if ! jq empty "${SETTINGS_FILE}.tmp" 2>/dev/null; then
    rm -f "${SETTINGS_FILE}.tmp"
    if [[ "$MADE_BACKUP" == true ]]; then
        cp "${SETTINGS_FILE}.bak" "$SETTINGS_FILE"
        echo "ERROR: JSON validation failed. Restored from backup." >&2
    else
        echo "ERROR: JSON validation failed. settings.json was not modified." >&2
    fi
    exit 1
fi

mv "${SETTINGS_FILE}.tmp" "$SETTINGS_FILE"

# ---------------------------------------------------------------------------
# Success
# ---------------------------------------------------------------------------
echo ""
echo "Installation complete."
echo "  Hook script : ~/.claude/hooks/dj-hook.sh"
echo "  Settings    : ~/.claude/settings.json"
if [[ "$MADE_BACKUP" == true ]]; then
    echo "  Backup      : ~/.claude/settings.json.bak"
fi
echo ""
echo "The DJ hook will fire after Edit, Write, MultiEdit, Bash, Agent, and Read"
echo "tool calls in ALL Claude Code sessions on this machine."
echo ""
echo "To view DJ logs:"
echo "  tail -f ~/.cache/spotify-dj/dj-<session_id>.log"
