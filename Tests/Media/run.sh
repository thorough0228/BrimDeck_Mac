#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/../..
case "${1:-}" in
  ""|--silent-local) ;;
  *) echo "Usage: Tests/Media/run.sh [--silent-local]" >&2; exit 2 ;;
esac
work="$PWD/.build/agent-141-C"
mkdir -p "$work/cache"
swiftc -swift-version 5 -module-cache-path "$work/cache" \
  Sources/MacDeck/Services/*.swift Sources/MacDeck/Native/*.swift \
  Tests/Media/*.swift -o "$work/media-check"
"$work/media-check" "$@"
