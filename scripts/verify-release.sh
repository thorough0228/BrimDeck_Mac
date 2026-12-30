#!/bin/bash -p
# Inspect an existing MacDeck app. Never run, modify, sign or submit it.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
usage() {
    echo 'Usage: scripts/verify-release.sh --local|--distribution /path/to/MacDeck.app' >&2
    exit 2
}
fail() { printf 'FAIL · %s\n' "$1" >&2; exit 1; }
[[ $# == 2 ]] || usage
mode="$1"
case "$mode" in --local|--distribution) ;; *) usage ;; esac
app="${2%/}"
[[ "$app" == *.app && -d "$app" && ! -L "$app" && "$app" != *[[:cntrl:]]* ]] || fail "需要本地 .app 实体目录"
[[ "$app" == /* ]] || app="$PWD/$app"
root="$app/Contents"
info="$root/Info.plist"
exe="$root/MacOS/MacDeck"
icon="$root/Resources/MacDeck.icns"
privacy="$root/Resources/PrivacyInfo.xcprivacy"

# A single executable with no embedded frameworks or helpers. Inspect each
# directory before descending. Do not follow links to outside the bundle.
shopt -s dotglob nullglob
for directory in "$app" "$root" "$root/MacOS" "$root/Resources" "$root/_CodeSignature"; do
    [[ -d "$directory" && ! -L "$directory" && -r "$directory" && -x "$directory" ]] || fail "目录结构无效"
    for item in "$directory"/*; do
        [[ ! -L "$item" ]] || fail "发现符号链接"
        case "$item" in
            "$root"|"$root/MacOS"|"$root/Resources"|"$root/_CodeSignature") continue ;;
            "$info"|"$exe"|"$icon"|"$privacy"|"$root/_CodeSignature/CodeResources") ;;
            "$root/CodeResources") [[ "$mode" == --distribution ]] || fail "候选包包含额外票据文件" ;;
            *) fail "发现清单外文件或目录" ;;
        esac
        [[ -f "$item" && -s "$item" && -r "$item" && $(stat -f %l "$item") == 1 ]] || fail "资源为空、不可读或存在硬链接"
    done
done
[[ -f "$exe" && -x "$exe" && -f "$root/_CodeSignature/CodeResources" ]] || fail "缺少可执行文件或签名资源"
plutil -lint "$info" >/dev/null || fail "Info.plist 语法错误"
field() { plutil -extract "$1" raw -expect string -o - "$info" 2>/dev/null; }
expect() { [[ "$(field "$1")" == "$2" ]] || fail "Info.plist $1 不符合版本要求"; }
expect CFBundleIdentifier app.macdeck.island
expect CFBundlePackageType APPL
expect CFBundleName MacDeck
expect CFBundleDisplayName MacDeck
expect CFBundleExecutable MacDeck
expect CFBundleIconFile MacDeck.icns
expect CFBundleShortVersionString 1.0.0
expect CFBundleVersion 10
expect LSMinimumSystemVersion 14.0
[[ $(plutil -extract LSUIElement raw -expect bool -o - "$info") == true ]] || fail "LSUIElement 无效"
for key in NSCalendarsFullAccessUsageDescription NSAppleEventsUsageDescription NSAudioCaptureUsageDescription; do
    value="$(field "$key")" || fail "缺少 $key 用途说明"
    [[ "$value" == *[![:space:]]* && "$value" != *'$('* ]] || fail "$key 用途说明为空或未展开"
done

[[ -s "$icon" && $(head -c 4 "$icon") == icns ]] || fail "图标缺失或格式错误"
iconLength=$(od -An -tu1 -j4 -N4 "$icon" | awk 'NF==4 {print (($1*256+$2)*256+$3)*256+$4}')
[[ "$iconLength" == "$(stat -f %z "$icon")" && "$iconLength" -gt 16 ]] || fail "图标长度无效"
[[ -s "$privacy" ]] && plutil -lint "$privacy" >/dev/null || fail "PrivacyInfo.xcprivacy 缺失或语法错误"
[[ $(plutil -extract NSPrivacyTracking raw -expect bool -o - "$privacy") == false ]] || fail "隐私跟踪声明无效"
for key in NSPrivacyAccessedAPITypes NSPrivacyCollectedDataTypes; do
    [[ $(plutil -type "$key" "$privacy") == array ]] || fail "隐私清单缺少 $key 数组"
done
[[ $(lipo -archs "$exe") == arm64 ]] || fail "需要单一 arm64 架构"
otool -hv "$exe" | grep -Eq '[[:space:]]EXECUTE[[:space:]]' || fail "非 Mach-O 可执行文件"
vtool -show-build "$exe" | awk '
    $1=="platform" { platforms++; mac=($2=="MACOS") }
    $1=="minos" { versions++; valid=($2 ~ /^14\.0(\.0)?$/) }
    END { exit !(mac && valid && platforms==1 && versions==1) }
' || fail "Mach-O 部署目标必须为 macOS 14.0"
echo 'PASS · MacDeck 1.0.0 (10) · arm64 · macOS 14.0 · 资源与用途声明'

codesign --verify --deep --strict --all-architectures "$app" || fail "签名或资源完整性失败"
signature=$(codesign -d --verbose=4 "$app" 2>&1) || fail "无法读取签名"
grep -Fxq 'Identifier=app.macdeck.island' <<<"$signature" || fail "签名标识不符"
# This product needs at most Apple Events automation under hardened runtime.
# Request XML explicitly. The default display is human-readable on recent macOS.
automation=false
entitlements=$(codesign -d --entitlements - --xml "$app" 2>/dev/null) || fail "无法读取签名权限"
if [[ -n "$entitlements" ]]; then
    json=$(plutil -convert json -o - - <<<"$entitlements") || fail "签名权限格式错误"
    case "$json" in
        '{}') ;;
        '{"com.apple.security.automation.apple-events":true}') automation=true ;;
        *) fail "存在调试或未批准的签名权限" ;;
    esac
else
    display=$(codesign -d --entitlements - "$app" 2>/dev/null) || fail "无法确认签名权限"
    [[ -z "$display" ]] || fail "存在无法核对的非 XML 权限"
fi
echo 'PASS · 签名完整性与权限'
if [[ "$mode" == --local ]]; then
    echo 'PASS · 仅限本地候选检查，未验证正式签名、公证或系统分发策略'
    exit 0
fi

# All offline checks, including the certificate requirement, precede any
# optional system distribution checks. Never submit artifacts or use a keychain profile.
[[ "$automation" == true ]] || fail "正式分发必须仅启用 Apple Events 自动化权限"
grep -Eq '^Authority=Developer ID Application: .+ \([A-Z0-9]{10}\)$' <<<"$signature" || fail "缺少 Developer ID Application 签名"
grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' <<<"$signature" || fail "缺少开发团队标识"
grep -Eq '^CodeDirectory .*flags=.*[(,]runtime[,)]' <<<"$signature" || fail "未启用 hardened runtime"
grep -Eq '^Timestamp=.+' <<<"$signature" || fail "缺少安全时间戳"
requirement='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
codesign --verify --strict -R="$requirement" "$app" || fail "Developer ID 证书链不符合要求"
echo 'PASS · 正式签名离线前置检查，开始系统分发验证'
stapler validate "$app" || fail "公证票据验证失败"
syspolicy_check distribution "$app" || fail "macOS 分发策略检查失败"
echo 'PASS · 正式分发检查通过'
