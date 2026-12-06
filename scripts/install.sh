#!/bin/bash
# Installs AgentWake for the current user. No sudo: the one administrator prompt (the sudoers
# rule for lid-closed mode and the forced shutdown tier) is triggered later from the app's popover.
#
#   scripts/install.sh            build if needed, install, start the app
#   scripts/install.sh --rebuild  rebuild build/AgentWake.app first
#
# Installs:
#   ~/Applications/AgentWake.app
#   ~/Library/LaunchAgents/com.agentwake.app.plist   (starts it at login, restarts it after a crash)
#   ~/.local/bin/agentwake           -> ~/Applications/AgentWake.app/Contents/MacOS/agentwake
#   ~/.claude/skills/agentwake       -> <this repo>/skill/agentwake
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.agentwake.app"
BUILT="$ROOT/build/AgentWake.app"
APP="$HOME/Applications/AgentWake.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN_DIR="$HOME/.local/bin"
CLI_LINK="$BIN_DIR/agentwake"
SKILL_SRC="$ROOT/skill/agentwake"
SKILL_LINK="$HOME/.claude/skills/agentwake"
DOMAIN="gui/$(id -u)"

if [[ "${1:-}" == "--rebuild" || ! -d "$BUILT" ]]; then
    "$ROOT/scripts/build-app.sh"
fi
[[ -x "$BUILT/Contents/MacOS/AgentWakeApp" ]] || { echo "build/AgentWake.app is incomplete: run scripts/build-app.sh" >&2; exit 1; }
[[ -f "$SKILL_SRC/SKILL.md" ]] || { echo "skill not found: $SKILL_SRC" >&2; exit 1; }

# Refuse to replace a skill folder or CLI that is not ours.
if [[ -e "$SKILL_LINK" && ! -L "$SKILL_LINK" ]]; then
    echo "$SKILL_LINK already exists and is not a link: remove it first" >&2
    exit 1
fi
if [[ -e "$CLI_LINK" && ! -L "$CLI_LINK" ]]; then
    echo "$CLI_LINK already exists and is not a link: remove it first" >&2
    exit 1
fi

# Stop a running copy. SIGTERM makes it give back SleepDisabled before it exits.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
pkill -TERM -x AgentWakeApp 2>/dev/null || true
for _ in $(seq 1 50); do
    pgrep -x AgentWakeApp >/dev/null || break
    sleep 0.2
done
if pgrep -x AgentWakeApp >/dev/null; then
    echo "AgentWake did not stop: quit it, then run the install again" >&2
    exit 1
fi

mkdir -p "$HOME/Applications"
rm -rf "$APP"
ditto "$BUILT" "$APP"
codesign --verify --strict "$APP"
echo "app      : $APP"

# Same keys as LaunchAgentFile in the app, which rewrites or removes this file from its footer menu.
mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP/Contents/MacOS/AgentWakeApp</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
PLIST
plutil -lint "$PLIST" >/dev/null
echo "login    : $PLIST"

mkdir -p "$BIN_DIR"
ln -sfn "$APP/Contents/MacOS/agentwake" "$CLI_LINK"
echo "cli      : $CLI_LINK"
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo "           (add $BIN_DIR to your PATH to type just \"agentwake\")" ;;
esac

mkdir -p "$(dirname "$SKILL_LINK")"
ln -sfn "$SKILL_SRC" "$SKILL_LINK"
echo "skill    : $SKILL_LINK"

# RunAtLoad starts the app now.
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "AgentWake is running. It always starts disarmed; the administrator permission is granted from its menu."
