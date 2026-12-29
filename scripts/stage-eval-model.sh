#!/bin/sh
set -eu

# This phase runs before Xcode seals resources. Never stage model data in a
# production or Release bundle, even if a caller sets the build input.
if [ "${PRODUCT_BUNDLE_IDENTIFIER:-}" != com.fibo.personalai.eval ] ||
   [ "${CONFIGURATION:-}" != Debug ]; then
    exit 0
fi

payload="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/EvalModels"
if [ -d "$payload" ]; then
    /bin/rm -rf "$payload"
fi
[ -n "${FIBO_EVAL_MODEL_DIRECTORY:-}" ] || exit 0

source_dir="$FIBO_EVAL_MODEL_DIRECTORY"
if [ ! -r "$source_dir/config.json" ]; then
    echo "error: Evaluation model directory is missing config.json" >&2
    exit 1
fi

model_name="$(basename "$source_dir")"
case "$model_name" in
    ''|.*|*[!a-zA-Z0-9._-]*)
        echo "error: Evaluation model directory has an unsupported name" >&2
        exit 1 ;;
esac
mkdir -p "$payload/$model_name"
for model_file in "$source_dir"/*.json "$source_dir"/*.safetensors "$source_dir"/*.model "$source_dir"/*.txt; do
    [ -f "$model_file" ] || continue
    if [ -L "$model_file" ]; then
        echo "error: Evaluation model files must be materialized, not symlinked" >&2
        exit 1
    fi
    /bin/cp -c "$model_file" "$payload/$model_name/"
done
