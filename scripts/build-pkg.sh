#!/bin/bash -p
# Build a local unsigned product archive from the already verified release.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
umask 022
fail() { printf 'MacDeck PKG: %s\n' "$*" >&2; exit 1; }
[[ $# == 2 ]] || { echo 'Usage: scripts/build-pkg.sh <MacDeck.app> <output.pkg>' >&2; exit 2; }
repo="$(cd -P -- "$(dirname "$0")/.." && pwd -P)"
config="$repo/Packaging"
input="${1%/}"
[[ "${input##*/}" == MacDeck.app && ! -L "$input" ]] || fail '需要 MacDeck.app 实体目录'
[[ "$2" == *.pkg && "$2" != *[[:cntrl:]]* ]] || fail '输出文件名须以 .pkg 结束'
"$repo/scripts/verify-release.sh" --local "$input"
app="$(cd -P -- "$input" && pwd -P)"
parent="$(cd -P -- "$(dirname "$2")" && pwd -P)" || fail '输出目录不存在'
output="$parent/${2##*/}"
dir="$parent"
while [[ "$dir" != / ]]; do
    [[ ! "$dir" -ef "$app" ]] || fail '不能写入输入应用'
    dir="$(dirname "$dir")"
done
[[ ! -e "$output" && ! -L "$output" ]] || fail '输出已存在，拒绝覆盖'
for page in welcome.html conclusion.html; do
    [[ -f "$config/Resources/$page" && -s "$config/Resources/$page" && ! -L "$config/Resources/$page" ]] ||
        fail "缺少安装器页面 $page"
done
plutil -lint "$config/Component.plist"

# Stage only approved file bytes and fresh modes. No source ACLs, xattrs or Finder metadata.
work="$(mktemp -d "$parent/.macdeck-pkg.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir tmp resources components
export TMPDIR="$work/tmp"
root=payload/MacDeck.app/Contents
mkdir -p "$root"/{MacOS,Resources,_CodeSignature}
for file in Info.plist MacOS/MacDeck Resources/MacDeck.icns Resources/PrivacyInfo.xcprivacy _CodeSignature/CodeResources; do
    cat "$app/Contents/$file" > "$root/$file"
done
chmod 755 "$root/MacOS/MacDeck"
"$repo/scripts/verify-release.sh" --local "$work/payload/MacDeck.app"
for page in welcome.html conclusion.html; do
    cat "$config/Resources/$page" > "resources/$page"
done
cat "$config/Distribution.xml" > Distribution.xml
pkgbuild --root payload --component-plist "$config/Component.plist" \
    --identifier app.macdeck.island.pkg --version 1.3.0 --install-location /Applications \
    --ownership recommended original.pkg

# macOS may tag newly staged files with provenance. Strip the generated AppleDouble
# entries from the unsigned component and its BOM, without editing any app bytes.
pkgutil --expand original.pkg component
lsbom component/Bom > manifest
if grep -q '/\._' manifest; then
    grep -v '/\._' manifest > files
    count="$(awk 'END { print NR }' files)"
    bsdtar --format odc --no-mac-metadata --no-xattrs --no-acls --exclude '._*' \
        -czf component/Payload.clean @component/Payload
    mv component/Payload.clean component/Payload
    mkbom -i files component/Bom
    sed -i '' -E "s/numberOfFiles=\"[0-9]+\"/numberOfFiles=\"$count\"/" component/PackageInfo
fi
# Keep workstation owner names and extended attributes out of the outer archive.
(cd component && xar --distribution --no-compress='^Payload$' -cf ../components/MacDeck.pkg Bom Payload PackageInfo)
productbuild --distribution Distribution.xml --resources resources --package-path components archive.pkg
[[ -s archive.pkg ]] || fail '未生成安装包'
pkgutil --expand-full archive.pkg check
diff -qr payload check/MacDeck.pkg/Payload
codesign --verify --strict check/MacDeck.pkg/Payload/MacDeck.app
# link(2) publishes the completed file exclusively, even if the target appeared during the build.
/bin/link "$work/archive.pkg" "$output"
printf 'Built unsigned installer: %s\n' "$output"
