#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp "${TMPDIR:-/tmp}/coucou-pixel-bot.XXXXXX")"
trap 'rm -f "$BIN"' EXIT
swiftc NotchBuddy/Sources/CoucouKit/PixelBot.swift \
    tests/PixelBotTests.swift -o "$BIN"
"$BIN"
