#!/bin/bash -p
# Offline inspection of the locally generated MacDeck product. Never install or launch it.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
umask 022
fail() { echo "FAIL · $1" >&2; exit 1; }
[[ $# == 2 ]] || { echo 'Usage: scripts/verify-pkg.sh <package.pkg> <reference/MacDeck.app>' >&2; exit 2; }
pkg="$1"
ref="${2%/}"
[[ "$pkg" == /* ]] || pkg="$PWD/$pkg"
[[ "$ref" == /* ]] || ref="$PWD/$ref"
[[ "$pkg" == *.pkg && -f "$pkg" && ! -L "$pkg" && -s "$pkg" ]] || fail "需要本地 PKG 文件"
[[ "$ref" == */MacDeck.app && -d "$ref" && ! -L "$ref" ]] || fail "需要已验证的 MacDeck.app"
work=$(mktemp -d "${TMPDIR:-/private/tmp}/macdeck-pkg.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
root="$work/expanded"
component="$root/MacDeck.pkg"
payload="$component/Payload"
app="$payload/MacDeck.app"

# Reject additional components, scripts and unrelated files before expansion.
expected=$(printf '%s\n' Distribution MacDeck.pkg MacDeck.pkg/{Bom,PackageInfo,Payload} \
    Resources Resources/{conclusion,welcome}.html | sort)
entries=$(xar -tf "$pkg" | sort) || fail "无法读取 PKG 目录"
[[ "$entries" == "$expected" ]] || fail "安装包目录不符或包含多余项"
pkgutil --expand-full "$pkg" "$root" || fail "展开失败"
bad=$(find "$root" "$ref" \( ! -type d ! -type f \) -o \( -type f -links +1 \))
[[ -z "$bad" ]] || fail "发现链接或特殊文件"
for page in welcome conclusion; do
    [[ -s "$root/Resources/$page.html" ]] || fail "缺少安装页面"
done

check_xml() {
    local file="$1" predicate="$2"
    if grep -Eiq '<!DOCTYPE|<!ENTITY' "$file"; then fail "不支持外部 XML 声明"; fi
    [[ $(xmllint --nonet --xpath "boolean($predicate)" "$file") == true ]] || fail "${file##*/} 不符合安装约定"
}
check_xml "$root/Distribution" '
 /installer-gui-script[
 count(product)=1 and product[@id="app.macdeck.island.pkg" and @version="1.2.0"]
 and count(options)=1 and options[@hostArchitectures="arm64" and @require-scripts="false"
     and @customize="never" and not(@allow-external-scripts="true")]
 and count(domains)=1 and domains[@enable_localSystem="true" and @enable_anywhere="false"
     and @enable_currentUserHome="false"]
 and count(choice)=1 and choice[@id=../choices-outline/line/@choice and pkg-ref/@id="app.macdeck.island.pkg"]
 and count(volume-check/allowed-os-versions/os-version)=1
 and volume-check/allowed-os-versions/os-version[@min="14.0" and not(@before)]
 and count(welcome)=1 and welcome/@file="welcome.html"
 and count(conclusion)=1 and conclusion/@file="conclusion.html"
 and not(.//script or .//@script or .//scripts or .//installation-check)
 and not(.//pkg-ref[not(@id="app.macdeck.island.pkg") or @version!="1.2.0"])
 and count(pkg-ref/must-close/app)=1 and pkg-ref/must-close/app/@id="app.macdeck.island"
 and count(.//pkg-ref[text()[normalize-space()]])=1
 and pkg-ref[@version="1.2.0" and normalize-space(.)="#MacDeck.pkg"]]'
check_xml "$component/PackageInfo" '
 /pkg-info[@identifier="app.macdeck.island.pkg" and @version="1.2.0"
 and @install-location="/Applications" and @auth="root" and @relocatable="false" and @postinstall-action="none"
 and count(payload)=1 and count(bundle)=1 and not(relocate/bundle or .//scripts or .//script)
 and count(bundle-version/bundle)=1 and count(upgrade-bundle/bundle)=1 and count(strict-identifier/bundle)=1
 and not(.//bundle[not(@id="app.macdeck.island")])
 and bundle[@path="./MacDeck.app" and @id="app.macdeck.island"
 and @CFBundleShortVersionString="1.2.0" and @CFBundleVersion="12"]]'
[[ $(find "$payload" -mindepth 1 -maxdepth 1 -print) == "$app" && -d "$app" ]] || fail "载荷必须仅含 MacDeck.app"

# Compare installed modes and ownership in the BOM against the expanded tree.
# pkgbuild can emit zero-sized AppleDouble placeholders that pkgutil consumes.
lsbom "$component/Bom" | awk '
 $3 != "0/0" { exit 1 }
 /\/\._/ && NF==5 && $4=="0" && $5=="0" { next }
 { print $1, $2 }
' | sort > "$work/bom" || fail "安装清单所有者异常"
(cd "$payload" && find . -exec stat -f '%N %Op' {} +) | sort > "$work/tree"
diff -q "$work/bom" "$work/tree" >/dev/null || fail "载荷路径或权限与安装清单不一致"
awk '$1=="./MacDeck.app/Contents/MacOS/MacDeck" { if ($2!="100755") exit 1; next }
     $2!="40755" && $2!="100644" { exit 1 }' "$work/tree" || fail "载荷权限不符"
diff -qr "$ref" "$app" >/dev/null || fail "应用与已验证参考版本不同"
"$(dirname "$0")/verify-release.sh" --local "$app"
echo 'PASS · 单组件 MacDeck.pkg 1.2.0 · /Applications/MacDeck.app · 无安装脚本 · 原版逐文件一致'
