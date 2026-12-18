#!/bin/bash
# Prints the release notes for a version: its CHANGELOG.md section, then how to verify the
# download. Used by .github/workflows/release.yml for the draft release's body. Reads files and
# prints; touches nothing.
#
#   scripts/release-notes.sh [<version>]    default: the version in the source
#   CHANGELOG_FILE=<path> scripts/release-notes.sh   read another changelog (the tests do)
set -euo pipefail
source "$(dirname "$0")/common.sh"

VERSION="${1:-$(app_version)}"
CHANGELOG="${CHANGELOG_FILE:-$ROOT/CHANGELOG.md}"
REPO="Enzojol/LastTrack"

[[ -f "$CHANGELOG" ]] || { echo "release notes: no changelog at $CHANGELOG" >&2; exit 1; }

# The lines after `## <version>` up to the next `## ` heading, without leading or trailing blanks.
section="$(awk -v v="$VERSION" '
    /^## / { if (on) exit; split($0, w, " "); if (w[2] == v) { on = 1; next } }
    on { print }
' "$CHANGELOG" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' | sed '/./,$!d')"
[[ -n "$section" ]] || { echo "release notes: $CHANGELOG has no '## $VERSION' section, or it is empty" >&2; exit 1; }

zip="$PRODUCT_SLUG-$VERSION.zip"
printf '%s\n\n' "$section"
cat <<NOTES
## Verify the download

Both files are in this release. In the folder you downloaded them to:

\`\`\`sh
shasum -a 256 -c SHA256SUMS
gh attestation verify $zip --repo $REPO
\`\`\`

The first line checks the zip against the checksum file, the second checks the build provenance signed by this repository's release workflow.
NOTES
