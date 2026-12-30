#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d "${TMPDIR:-/private/tmp}/macdeck-calendar.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors -module-cache-path "$work/cache" \
  Sources/MacDeck/Native/Today/*.swift Tests/Calendar/CalendarTests.swift \
  -o "$work/calendar-checks"
"$work/calendar-checks"
