#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/../..
# Keep parallel release builds and service test executables independent.
mkdir -p "$PWD/.build/agent-10-C"
work="$(mktemp -d "$PWD/.build/agent-10-C/integration.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
swiftc -module-cache-path "$work/cache" \
  Sources/MacDeck/Integration/*.swift Sources/MacDeck/Monitor/*.swift \
  Tests/Integration/OfflineIntegrationTests.swift \
  -o "$work/macdeck-integration-test"
"$work/macdeck-integration-test"
