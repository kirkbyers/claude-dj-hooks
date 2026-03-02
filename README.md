# Hook Infrastructure — Setup & Usage

This directory contains the Claude Code hook that turns your coding session into a live DJ set. After any meaningful tool use (editing, running commands, spawning agents), a Haiku sub-agent checks the current Spotify state and quietly adjusts the queue to match your vibe.

---

## Prerequisites

Before running the install script, ensure the following are in place:

| Requirement | Check |
|---|---|
| `spotify-dj` CLI in `PATH` | `spotify-dj --version` |
| Spotify auth completed | `spotify-dj auth-status` |
| `claude` CLI in `PATH` | `claude --version` |
| `jq` installed | `jq --version` |
| `ANTHROPIC_API_KEY` set *(or claude already authenticated)* | `claude --version` succeeds without errors |

---

## Installation

Run from the **project root**:

```bash
bash hooks/install.sh
```

This will:
1. Copy `hooks/dj-hook.sh` to `.claude/hooks/dj-hook.sh` and make it executable.
2. Back up any existing `.claude/settings.json` to `.claude/settings.json.bak`.
3. Merge the `PostToolUse` hook configuration into `.claude/settings.json`.
4. Validate the resulting JSON and restore from backup if validation fails.

After installation, open any Claude Code session in this project — the hook is active immediately.

---

## Tuning the Cooldown

The default cooldown is **5 minutes** (300 seconds). To change it:

1. Open `hooks/dj-hook.sh`.
2. Find the line near the top:
   ```bash
   COOLDOWN_SECONDS=300
   ```
3. Change it to your preferred value (e.g., `60` for 1 minute, `600` for 10 minutes).
4. Re-run `bash hooks/install.sh` to redeploy the updated script.

Each Claude Code session window tracks its own cooldown independently via a per-session state file.

---

## Changing Which Tools Trigger the DJ

The hook matcher is set in `hooks/install.sh`. Look for the `"matcher"` key in the `jq` merge block:

```
"matcher": "Edit|Write|MultiEdit|Bash|Agent|Read"
```

Edit the regex to add or remove tool names (these are the Claude Code tool names as they appear in the PostToolUse event). Then re-run `bash hooks/install.sh` to apply the change.

---

## Viewing Logs

The DJ sub-agent's output (decisions, `spotify-dj` calls, errors) is written to:

```
~/.cache/spotify-dj/dj-<session_id>.log
```

To tail the log for the current session, find your session ID from the state files and run:

```bash
ls ~/.cache/spotify-dj/state-*.json
tail -f ~/.cache/spotify-dj/dj-<session_id>.log
```

Or tail all DJ logs at once:

```bash
tail -f ~/.cache/spotify-dj/dj-*.log
```

---

## Temporarily Disabling the Hook

**Option 1 — Disable all hooks for this project** (edit `.claude/settings.json`):

```json
{
  "disableAllHooks": true
}
```

**Option 2 — Use the `/hooks` menu** inside a Claude Code session:

Type `/hooks` to open the interactive hook manager where you can toggle individual hooks on or off.

Re-enable by removing the `disableAllHooks` key or re-toggling in the `/hooks` menu.
