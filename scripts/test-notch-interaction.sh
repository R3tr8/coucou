#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp "${TMPDIR:-/tmp}/coucou-notch-interaction.XXXXXX")"
trap 'rm -f "$BIN"' EXIT
swiftc NotchBuddy/Sources/App/NotchInteractionPolicy.swift \
    tests/NotchInteractionPolicyTests.swift -o "$BIN"
"$BIN"
