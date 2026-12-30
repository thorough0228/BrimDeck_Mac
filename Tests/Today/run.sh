#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/../..
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --live-weather ) ]]; then
  echo 'usage: Tests/Today/run.sh [--live-weather]' >&2
  exit 2
fi
work="$PWD/.build/agent-12-C"
mkdir -p "$work/cache"
swiftc -swift-version 5 -module-cache-path "$work/cache" \
  Sources/MacDeck/Native/Today/SystemAlerts.swift Sources/MacDeck/Services/Today/*.swift \
  Tests/Today/*.swift -o "$work/today-check"
"$work/today-check" "$@"
