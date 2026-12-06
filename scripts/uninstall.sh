#!/bin/bash
# Reverses scripts/install.sh. No sudo in this script: resetting SleepDisabled (when AgentWake
# still owns it) and removing /etc/sudoers.d/agentwake and the boot-reset daemon
# /Library/LaunchDaemons/com.agentwake.boot-reset.plist are done by the installed app's
# --uninstall-cleanup mode, through the sudoers rule and the single administrator prompt.
#
#   scripts/uninstall.sh                   remove everything, including the sudoers rule
#   scripts/uninstall.sh --keep-privilege  leave the sudoers rule and the boot-reset daemon in place
#   scripts/uninstall.sh --purge           also delete logs and settings
set -euo pipefail

LABEL="com.agentwake.app"
APP="$HOME/Applications/AgentWake.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CLI_LINK="$HOME/.local/bin/agentwake"
SKILL_LINK="$HOME/.claude/skills/agentwake"
SUPPORT="$HOME/Library/Application Support/AgentWake"
BOOT_RESET="/Library/LaunchDaemons/com.agentwake.boot-reset.plist"
LOGS="$HOME/Library/Logs/AgentWake"
DOMAIN="gui/$(id -u)"

# Real-mode ownership flags: sleep-disabled-owned.<id>, plus the legacy name. The dry-run ones
# (sleep-disabled-owned-dry-run.*) are not ours to report here.
owned_flags() {
    local f
    for f in "$SUPPORT"/sleep-disabled-owned "$SUPPORT"/sleep-disabled-owned.*; do
        [[ -e "$f" ]] && printf '%s\n' "$f"
    done
    return 0
}

KEEP_PRIVILEGE=0
PURGE=0
for arg in "$@"; do
    case "$arg" in
        --keep-privilege) KEEP_PRIVILEGE=1 ;;
        --purge) PURGE=1 ;;
        *) echo "usage: $0 [--keep-privilege] [--purge]" >&2; exit 2 ;;
    esac
done

# Quit the app. SIGTERM makes it reset SleepDisabled and close its socket before it exits.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
pkill -TERM -x AgentWakeApp 2>/dev/null || true
for _ in $(seq 1 50); do
    pgrep -x AgentWakeApp >/dev/null || break
    sleep 0.2
done
if pgrep -x AgentWakeApp >/dev/null; then
    echo "AgentWake ne s'est pas arrêté : quittez-le puis relancez la désinstallation" >&2
    exit 1
fi

CLEANUP_OK=1
if [[ -x "$APP/Contents/MacOS/AgentWakeApp" ]]; then
    cleanup_args=(--uninstall-cleanup)
    [[ $KEEP_PRIVILEGE -eq 1 ]] && cleanup_args+=(--keep-privilege)
    "$APP/Contents/MacOS/AgentWakeApp" "${cleanup_args[@]}" || CLEANUP_OK=0
else
    if [[ -n "$(owned_flags)" ]]; then
        echo "L'app est absente mais AgentWake possède encore SleepDisabled = 1." >&2
        echo "À faire à la main : sudo pmset -a disablesleep 0 ; rm \"$SUPPORT\"/sleep-disabled-owned*" >&2
        CLEANUP_OK=0
    fi
    if [[ $KEEP_PRIVILEGE -eq 0 && -e "$BOOT_RESET" ]]; then
        echo "L'app est absente : à retirer à la main : sudo rm $BOOT_RESET /etc/sudoers.d/agentwake" >&2
        CLEANUP_OK=0
    fi
fi

rm -f "$PLIST"
[[ -L "$CLI_LINK" ]] && rm -f "$CLI_LINK"
[[ -L "$SKILL_LINK" ]] && rm -f "$SKILL_LINK"
rm -rf "$APP"

# The ownership flags stay when the reset failed, so a reinstalled app (or the boot-reset daemon)
# can still reset it.
if [[ -z "$(owned_flags)" ]]; then
    rm -rf "$SUPPORT"
fi
if [[ $PURGE -eq 1 ]]; then
    rm -rf "$LOGS"
    defaults delete "$LABEL" 2>/dev/null || true
    defaults delete "$LABEL.dry-run" 2>/dev/null || true
fi

if [[ $CLEANUP_OK -eq 1 ]]; then
    echo "AgentWake est désinstallé."
else
    echo "AgentWake est désinstallé, avec les avertissements ci-dessus." >&2
    exit 1
fi
