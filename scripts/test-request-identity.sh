#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp "${TMPDIR:-/tmp}/coucou-request-identity.XXXXXX")"
trap 'rm -f "$BIN"' EXIT
swiftc NotchBuddy/Sources/App/RequestIdentity.swift \
    tests/RequestIdentityTests.swift -o "$BIN"
"$BIN"
