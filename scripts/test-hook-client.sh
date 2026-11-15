#!/usr/bin/env bash
# Black-box test of the embedded nb-hook.py: request-id handshake and concurrent requests.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I tests/hook_client_test.py
