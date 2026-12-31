#!/bin/bash -p
# Only synthetic binaries in this temporary directory are signed, ad hoc.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
cd "$(dirname "$0")/../.."
work="$PWD/.build/agent-141-C"
mkdir -p "$work/cache"
fixture="$(mktemp -d "$work/release.XXXXXXXX")"
trap 'rm -rf -- "$fixture"' EXIT
verify="$PWD/scripts/verify-release.sh"
previous="$fixture/outputs/MacDeck-V1.4"
mkdir -p "$previous"
printf 'keep' > "$previous/sentinel"
app="$fixture/outputs/MacDeck-V1.4.1/test candidate.app"
root="$app/Contents"
info="$root/Info.plist"
exe="$root/MacOS/MacDeck"
privacy="$root/Resources/PrivacyInfo.xcprivacy"
icon="$root/Resources/MacDeck.icns"
mkdir -p "$root/Resources" "$root/MacOS"
cp Resources/Info.plist "$info"
cp Resources/PrivacyInfo.xcprivacy "$privacy"
cp Resources/MacDeck.entitlements "$fixture/automation.plist"
swift -module-cache-path "$work/cache" scripts/icon.swift "$icon"
cd "$fixture"
cat > synthetic.c <<'C'
#include <stdio.h>
int main(void) {
    FILE *marker = fopen("unexpected-execution", "w");
    if (marker) fclose(marker);
    return 1;
}
C
clang -target arm64-apple-macos14.0 synthetic.c -o "$exe"
cp "$exe" original
cp "$info" metadata
cp "$privacy" manifest
cp "$icon" image
sign_fixture() {
    codesign --force --sign - --timestamp=none "$@" "$app" >/dev/null 2>&1
}
reject_fixture() {
    local output
    if output=$("$verify" "$1" "$app" 2>&1); then
        echo "FAIL · should reject $2" >&2
        exit 1
    fi
    [[ "$output" == *"$2"* ]] || { echo "$output" >&2; exit 1; }
    echo "PASS · rejected $2"
}

sign_fixture
before=$(find "$app" -type f -exec shasum -a 256 {} \; | sort)
"$verify" --local "$app"
reject_fixture --distribution 'Apple Events'
after=$(find "$app" -type f -exec shasum -a 256 {} \; | sort)
[[ "$before" == "$after" && ! -e unexpected-execution ]]
echo 'PASS · bundle unchanged, executable never launched'
if "$verify" "$app" >/dev/null 2>&1; then exit 1; fi
if "$verify" --unknown "$app" >/dev/null 2>&1; then exit 1; fi
touch "$root/.DS_Store"
reject_fixture --local '清单外'
mv "$root/.DS_Store" hidden
ln -s "$exe" "$root/MacOS/link"
reject_fixture --local '符号链接'
unlink "$root/MacOS/link"
plutil -replace CFBundleShortVersionString -string 1.4.0 "$info"
reject_fixture --local 'CFBundleShortVersionString'
cp metadata "$info"
plutil -replace CFBundleVersion -string 14 "$info"
reject_fixture --local 'CFBundleVersion'
cp metadata "$info"
plutil -remove NSCalendarsFullAccessUsageDescription "$info"
reject_fixture --local 'NSCalendarsFullAccessUsageDescription'
cp metadata "$info"
printf 'bad' > "$privacy"
reject_fixture --local 'PrivacyInfo.xcprivacy'
cp manifest "$privacy"
printf 'bad' > "$icon"
reject_fixture --local '图标'
cp image "$icon"
printf '\n' >> "$privacy"
reject_fixture --local '签名或资源完整性失败'
cp manifest "$privacy"
clang -target arm64-apple-macos15.0 synthetic.c -o "$exe"
reject_fixture --local '部署目标'
clang -target x86_64-apple-macos14.0 synthetic.c -o "$exe"
reject_fixture --local 'arm64'
cp original "$exe"
printf '%s\n' '{"com.apple.security.get-task-allow":true}' | plutil -convert xml1 -o debug.plist -
sign_fixture --entitlements debug.plist
reject_fixture --local '未批准'
sign_fixture --options runtime --entitlements automation.plist
"$verify" --local "$app"
reject_fixture --distribution 'Developer ID Application'
[[ ! -e unexpected-execution && $(cat "$previous/sentinel") == keep ]]
echo 'PASS · offline release tests'
