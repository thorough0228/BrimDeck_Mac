#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

fail() { printf 'MacDeck build: %s\n' "$*" >&2; exit 1; }
# No implicit release identity. Accept only an explicit, full Developer ID Application name.
identity=""
if [[ $# -ne 0 ]]; then
    [[ $# == 2 && $1 == --developer-id ]] || fail "usage: scripts/build-app.sh [--developer-id 'Developer ID Application: Name (TEAMID)']"
    identity=$2
    pattern='^Developer ID Application: [^[:cntrl:]]+ \([A-Z0-9]{10}\)$'
    [[ "$identity" =~ $pattern ]] || fail "a full Developer ID Application identity is required"
fi

cache="$PWD/.build"
dest="$PWD/dist"
output="$dest/MacDeck.app"
[[ ! -L "$dest" && ! -L "$output" ]] || fail "refusing a symbolic link in the output path"
[[ ! -e "$dest" || -d "$dest" ]] || fail "dist is not a directory"
[[ ! -e "$output" || -d "$output" ]] || fail "MacDeck.app is not a directory"
export CLANG_MODULE_CACHE_PATH="$cache/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache/ModuleCache"
mkdir -p "$cache"/{ModuleCache,cache,config,security}
args=(--arch arm64 --cache-path "$cache/cache" --config-path "$cache/config" --security-path "$cache/security" -c release)
# The package is local. Nested sandboxes can prevent SwiftPM's child sandbox.
if [[ "${MACDECK_NESTED_SANDBOX:-0}" == 1 ]]; then args+=(--disable-sandbox); fi
swift build "${args[@]}" --product MacDeck
product="$(swift build "${args[@]}" --show-bin-path)/MacDeck"
[[ "$(lipo -archs "$product")" == arm64 ]] || fail "expected a single arm64 executable"
"$product" --self-test

# Use a new, private directory on the destination volume. Never copy an old bundle.
mkdir -p "$dest"
[[ ! -L "$dest" ]] || fail "dist must not be a symbolic link"
stage="$(mktemp -d "$dest/.macdeck-build.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/MacDeck.app"
root="$app/Contents"
mkdir -p "$root/MacOS" "$root/Resources"
install -m 755 "$product" "$root/MacOS/MacDeck"
# SwiftPM's linker debug map contains absolute source and object file paths.
# Strip only the staged copy, before signing, leaving the local product intact.
/usr/bin/strip -S "$root/MacOS/MacDeck"
LC_ALL=C /usr/bin/nm -ap "$root/MacOS/MacDeck" | /usr/bin/awk '
    $2 == "-" && ($5 == "SO" || $5 == "OSO") { found = 1 }
    END { exit found + 0 }
' || fail "could not verify removal of the Mach-O debug map"
install -m 644 Resources/Info.plist "$root/Info.plist"
install -m 644 Resources/PrivacyInfo.xcprivacy "$root/Resources/PrivacyInfo.xcprivacy"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/icon.swift "$root/Resources/MacDeck.icns"
[[ -s "$root/Resources/MacDeck.icns" && $(head -c 4 "$root/Resources/MacDeck.icns") == icns ]] || fail "invalid application icon"
plutil -lint "$root/Info.plist" "$root/Resources/PrivacyInfo.xcprivacy"
[[ "$(plutil -extract CFBundleIdentifier raw "$root/Info.plist")" == app.macdeck.island ]] || fail "incorrect bundle ID"
[[ "$(plutil -extract CFBundleExecutable raw "$root/Info.plist")" == MacDeck ]] || fail "incorrect executable name"
for usage in NSCalendarsFullAccessUsageDescription NSAppleEventsUsageDescription NSAudioCaptureUsageDescription; do
    [[ -n "$(plutil -extract "$usage" raw -expect string "$root/Info.plist" 2>/dev/null)" ]] || fail "missing $usage"
done

if [[ -z "$identity" ]]; then
    codesign --force --sign - --timestamp=none "$app"
else
    entitlements=Resources/MacDeck.entitlements
    expected='{"com.apple.security.automation.apple-events":true}'
    [[ "$(plutil -convert json -o - "$entitlements")" == "$expected" ]] || fail "unexpected signing entitlements"
    codesign --force --sign "$identity" --options runtime --timestamp --entitlements "$entitlements" "$app"
fi
codesign --verify --strict --all-architectures "$app"
signature="$(codesign -d --verbose=4 "$app" 2>&1)"
grep -Fxq 'Identifier=app.macdeck.island' <<<"$signature" || fail "wrong signature identifier"
if [[ -z "$identity" ]]; then
    grep -Fxq 'Signature=adhoc' <<<"$signature" || fail "ad hoc signature not found"
else
    grep -Fxq "Authority=$identity" <<<"$signature" || fail "wrong signing identity"
    grep -Eq '^CodeDirectory .*flags=.*[(,]runtime[,)]' <<<"$signature" || fail "missing hardened runtime"
    grep -Eq '^Timestamp=.+' <<<"$signature" || fail "missing trusted timestamp"
    requirement='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
    codesign --verify --strict -R="$requirement" "$app"
    actual="$(codesign -d --entitlements - --xml "$app" | plutil -convert json -o - -)"
    [[ "$actual" == "$expected" ]] || fail "signed entitlements differ"
fi
"$root/MacOS/MacDeck" --self-test
# The previous, identified bundle moves into our private stage in one filesystem operation.
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/replace-app.swift "$stage"
echo "Built $output"
