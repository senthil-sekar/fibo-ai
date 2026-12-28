#!/usr/bin/env bash
set -euo pipefail

# Runs Fibo's complete automated eval & regression suite:
#   1. Fast Foundation logic tests (scripts/test-logic.sh)
#   2. Full FiboTests suite including the 44-case Golden Eval fixtures & deterministic guardrails
#
# Usage:
#   ./scripts/run-eval.sh [simulator-UUID]

export PATH="/Applications/Xcode.app/Contents/Developer/usr/bin:$PATH"
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

SIM_ID="${1:-CF179163-6BA8-4EDA-898B-EFDD6750EEF9}"

echo "=== [1/2] Logic Tests ==="
./scripts/test-logic.sh

echo "=== [2/2] FiboTests + Golden Eval Suite ==="
xcodebuild test -project Fibo.xcodeproj -scheme Fibo \
  -destination "platform=iOS Simulator,id=${SIM_ID}" \
  -only-testing:FiboTests
