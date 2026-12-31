#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/../..
work="$PWD/.build/agent-13-C"
mkdir -p "$work/cache"
swiftc -swift-version 5 -module-cache-path "$work/cache" \
  Sources/MacDeck/Native/Transfer/TransferBoard.swift \
  Sources/MacDeck/Services/Transfer/*.swift Tests/Transfer/*.swift \
  -o "$work/transfer-check"
"$work/transfer-check"
