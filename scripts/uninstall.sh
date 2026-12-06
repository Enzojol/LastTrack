#!/bin/bash
# Reverses scripts/install.sh. No sudo in this script: resetting SleepDisabled (when Last Track
# still owns it) and removing /etc/sudoers.d/lasttrack and the boot-reset daemon
# /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist are done by the installed app's
# --uninstall-cleanup mode, through the sudoers rule and the single administrator prompt.
#
#   scripts/uninstall.sh                   remove everything, including the sudoers rule
#   scripts/uninstall.sh --keep-privilege  leave the sudoers rule and the boot-reset daemon in place
#   scripts/uninstall.sh --purge           also delete logs and settings
set -euo pipefail

LABEL="dev.lasttrack.app"
APP="$HOME/Applications/Last Track.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CLI_LINK="$HOME/.local/bin/lasttrack"
SKILL_LINK="$HOME/.claude/skills/lasttrack"
SUPPORT="$HOME/Library/Application Support/LastTrack"
BOOT_RESET="/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist"
LOGS="$HOME/Library/Logs/LastTrack"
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
pkill -TERM -x LastTrackApp 2>/dev/null || true
for _ in $(seq 1 50); do
    pgrep -x LastTrackApp >/dev/null || break
    sleep 0.2
done
if pgrep -x LastTrackApp >/dev/null; then
    echo "Last Track did not stop: quit it, then run the uninstall again" >&2
    exit 1
fi

CLEANUP_OK=1
if [[ -x "$APP/Contents/MacOS/LastTrackApp" ]]; then
    cleanup_args=(--uninstall-cleanup)
    [[ $KEEP_PRIVILEGE -eq 1 ]] && cleanup_args+=(--keep-privilege)
    "$APP/Contents/MacOS/LastTrackApp" "${cleanup_args[@]}" || CLEANUP_OK=0
else
    if [[ -n "$(owned_flags)" ]]; then
        echo "The app is gone but Last Track still owns SleepDisabled = 1." >&2
        echo "To do by hand: sudo pmset -a disablesleep 0 ; rm \"$SUPPORT\"/sleep-disabled-owned*" >&2
        CLEANUP_OK=0
    fi
    if [[ $KEEP_PRIVILEGE -eq 0 && -e "$BOOT_RESET" ]]; then
        echo "The app is gone; remove by hand: sudo rm $BOOT_RESET /etc/sudoers.d/lasttrack" >&2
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
    echo "Last Track is uninstalled."
else
    echo "Last Track is uninstalled, with the warnings above." >&2
    exit 1
fi
