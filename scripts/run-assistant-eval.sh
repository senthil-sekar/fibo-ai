#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [[ $# -lt 4 || $# -gt 7 ]]; then
    echo "Usage: $0 sim|device|mac DESTINATION scripted|apple|mlx|cloud smoke|nightly|release|legacy [shard-index shard-count [model-path]]" >&2
    exit 2
fi

target="$1"
destination="$2"
engine="$3"
suite="$4"
shard_index="${5:-0}"
shard_count="${6:-1}"
model_path="${7:-}"
app_id=com.fibo.personalai.eval

case "$engine" in scripted|apple|mlx|cloud) ;; *) echo "Unknown engine" >&2; exit 2 ;; esac
case "$suite" in smoke|nightly|release|legacy) ;; *) echo "Unknown suite" >&2; exit 2 ;; esac
if [[ "$suite" == legacy && ( "$shard_index" != 0 || "$shard_count" != 1 || "$engine" == scripted ) ]]; then
    echo "Legacy only supports one shard and a real engine." >&2
    exit 2
fi
case "$target" in
    sim) build_destination="platform=iOS Simulator,id=$destination"; products=Debug-iphonesimulator ;;
    device) build_destination="platform=iOS,id=$destination"; products=Debug-iphoneos ;;
    mac) build_destination="platform=macOS,arch=arm64"; products=Debug-iphoneos ;;
    *) echo "Unknown target" >&2; exit 2 ;;
esac
if [[ "$target" == sim && "$engine" == mlx ]]; then
    echo "MLX is not available in Fibo's Simulator build." >&2
    exit 2
fi

umask 077
mkdir -p .build/evaluations
run_dir="$(mktemp -d ".build/evaluations/$engine-$suite.XXXXXX")"
build_dir=".build/eval-host-$target"
lock=".build/evaluations/host-$target.lock"
if ! mkdir "$lock"; then
    echo "An evaluation already owns the $target host." >&2
    exit 2
fi
trap 'rmdir "$lock"' EXIT
echo "Artifacts: $run_dir"
git rev-parse HEAD > "$run_dir/commit"
# Record a source fingerprint that includes unstaged tracked and new evaluation code.
source_digest() {
    git ls-files -co --exclude-standard -z -- Fibo FiboWidget FiboShare Fibo.xcodeproj Tests scripts \
        | xargs -0 shasum -a 256 | LC_ALL=C sort | shasum -a 256 | cut -d ' ' -f 1
}
source_digest > "$run_dir/source"
printf '%s\n' "$target" > "$run_dir/target"

options=()
if [[ "$target" != sim ]]; then options+=(-allowProvisioningUpdates); fi
if [[ "$target" == mac && "$engine" == mlx && -n "$model_path" ]]; then
    model_path="$(cd "$model_path" && pwd -P)"
    options+=("FIBO_EVAL_MODEL_DIRECTORY=$model_path")
fi
if [[ -n "${FIBO_EVAL_PACKAGES_DIR:-}" ]]; then
    options+=(-clonedSourcePackagesDirPath "$FIBO_EVAL_PACKAGES_DIR" -disableAutomaticPackageResolution)
fi
if ! xcodebuild build -project Fibo.xcodeproj -scheme Fibo -configuration Debug \
    -destination "$build_destination" -derivedDataPath "$build_dir" \
    FIBO_APP_BUNDLE_IDENTIFIER="$app_id" SWIFT_OPTIMIZATION_LEVEL=-O ${options[@]+"${options[@]}"} \
    > "$run_dir/build.log" 2>&1; then
    tail -35 "$run_dir/build.log" >&2
    exit 2
fi

app="$build_dir/Build/Products/$products/Fibo.app"
if [[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" != "$app_id" ]]; then
    echo "Refusing to run a non-evaluation bundle." >&2
    exit 2
fi
args=(--run-golden-eval --engine "$engine" --suite "$suite" --shard-index "$shard_index" --shard-count "$shard_count")
if [[ -n "$model_path" ]]; then
    if [[ "$target" == mac && "$engine" == mlx ]]; then
        args+=(--bundled-model "$(basename "$model_path")")
    else
        args+=(--model-path "$model_path")
    fi
fi
if [[ "${FIBO_EVAL_REVIEW:-0}" == 1 ]]; then args+=(--review-output); fi

case "$target" in
    sim)
        if ! xcrun simctl list devices booted -j | grep -Fq "$destination"; then
            xcrun simctl boot "$destination"
        fi
        xcrun simctl bootstatus "$destination" -b
        xcrun simctl install "$destination" "$app"
        launch=(xcrun simctl launch --console --terminate-running-process "$destination" "$app_id" "${args[@]}")
        ;;
    device)
        xcrun devicectl device install app --device "$destination" "$app"
        launch=(xcrun devicectl device process launch --console --terminate-existing --device "$destination" "$app_id" "${args[@]}")
        ;;
    mac)
        wrapper="$run_dir/FiboEvalMac.app"
        mkdir -p "$wrapper/Wrapper"
        cp -ac "$app" "$wrapper/Wrapper/Fibo.app"
        ln -s Wrapper/Fibo.app "$wrapper/WrappedBundle"
        launch=(open -n -W --stdout "$PWD/$run_dir/console.log" --stderr "$PWD/$run_dir/stderr.log" "$wrapper" --args "${args[@]}")
        ;;
esac

budget="${FIBO_EVAL_TIMEOUT_SECONDS:-1800}"
if [[ "$target" == mac ]]; then
    /usr/bin/ruby scripts/eval-timeout.rb "$budget" "${launch[@]}" || true
else
    /usr/bin/ruby scripts/eval-timeout.rb "$budget" "${launch[@]}" > "$run_dir/console.log" 2>&1 || true
fi
if [[ "$(source_digest)" != "$(cat "$run_dir/source")" ]]; then
    echo "Source changed during evaluation; refusing to certify the run." >&2
    exit 2
fi
/usr/bin/ruby scripts/eval-report.rb collect "$run_dir" "$engine" "$suite" "$shard_index" "$shard_count"
