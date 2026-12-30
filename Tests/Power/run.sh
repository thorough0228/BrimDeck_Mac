#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/../..
work="$PWD/.build/agent-05-C"
mkdir -p "$work/cache"
swiftc -swift-version 5 -module-cache-path "$work/cache" \
  Sources/MacDeck/Services/Power/*.swift Tests/Power/*.swift -o "$work/power-check"
"$work/power-check"
