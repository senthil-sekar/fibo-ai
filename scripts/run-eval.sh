#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Foundation logic and hosted integration tests. This is not real-model evidence.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
./scripts/test-logic.sh
./scripts/fibo-eval fast smoke

sim_id="${1:-CF179163-6BA8-4EDA-898B-EFDD6750EEF9}"
options=()
if [[ -n "${FIBO_EVAL_PACKAGES_DIR:-}" ]]; then
    options+=(-clonedSourcePackagesDirPath "$FIBO_EVAL_PACKAGES_DIR" -disableAutomaticPackageResolution)
fi
xcodebuild test -project Fibo.xcodeproj -scheme Fibo \
  -destination "platform=iOS Simulator,id=$sim_id" \
  -derivedDataPath .build/eval-xctest -parallel-testing-enabled NO \
  -only-testing:FiboTests "${options[@]}"
