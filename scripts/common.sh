# Shared by the scripts in this folder. Sourced, never run.
#
# The names and the version are read from the Swift sources and Package.swift, so that there is
# one place to change each of them: LastTrackVersion in Sources/LastTrackCore/Basics.swift for the
# version and the bundle identifier, the platform line of Package.swift for the minimum macOS.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Display name of the product and name of the bundle, the same name without the space for the zip,
# and the holder named in the copyright line. Change them here when the project is renamed (the
# Swift product names are in Package.swift).
PRODUCT_NAME="Last Track"
PRODUCT_SLUG="LastTrack"
COPYRIGHT_HOLDER_DEFAULT="the Last Track authors"
APP_EXECUTABLE="LastTrackApp"
CLI_NAME="lasttrack"

BASICS_SWIFT="$ROOT/Sources/LastTrackCore/Basics.swift"
LANGUAGE_SWIFT="$ROOT/Sources/LastTrackCore/Localization/Language.swift"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$BUILD_DIR/$PRODUCT_NAME.app"
ENTITLEMENTS="$ROOT/scripts/app.entitlements"

# Prints the value of `static let <name> = "..."` from LastTrackVersion.
swift_constant() {
    local value
    value="$(sed -n "s/^[[:space:]]*public static let $1 = \"\\([^\"]*\\)\".*/\\1/p" "$BASICS_SWIFT" | head -n 1)"
    [[ -n "$value" ]] || { echo "cannot read $1 from $BASICS_SWIFT" >&2; return 1; }
    printf '%s\n' "$value"
}

app_version() { swift_constant current; }
bundle_identifier() { swift_constant bundleIdentifier; }

# Minimum macOS from the platforms line of Package.swift, e.g. `.macOS("14.0")` gives 14.0.
min_system_version() {
    local value
    value="$(sed -n 's/.*\.macOS("\([0-9][0-9.]*\)").*/\1/p' "$ROOT/Package.swift" | head -n 1)"
    [[ -n "$value" ]] || { echo "cannot read the macOS platform from Package.swift" >&2; return 1; }
    printf '%s\n' "$value"
}

# ISO codes of the languages the app speaks, one per line, from the cases of `Language`
# (`case french = "fr"`). English comes first: it is the base language.
app_languages() {
    local value
    value="$(sed -n 's/^[[:space:]]*case [a-zA-Z]* = "\([a-z][a-z]\)".*/\1/p' "$LANGUAGE_SWIFT")"
    [[ -n "$value" ]] || { echo "cannot read the languages from $LANGUAGE_SWIFT" >&2; return 1; }
    printf '%s\n' "$value"
}
