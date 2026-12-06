#!/bin/bash
# Prints the single source of truth for the version (AgentWakeVersion.current).
#
#   scripts/version.sh                 0.1.0
#   scripts/version.sh --bundle-id     the bundle identifier
#   scripts/version.sh --min-os        the minimum macOS version from Package.swift
set -euo pipefail
source "$(dirname "$0")/common.sh"

case "${1:-}" in
    "") app_version ;;
    --bundle-id) bundle_identifier ;;
    --min-os) min_system_version ;;
    *) echo "usage: $0 [--bundle-id|--min-os]" >&2; exit 2 ;;
esac
