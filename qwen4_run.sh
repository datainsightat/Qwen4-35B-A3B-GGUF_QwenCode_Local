#!/usr/bin/env bash
set -euo pipefail

# --- Configuration ---
MODEL_DIR="${HOME}/.lmstudio/models/lmstudio-community/Qwen4-35B-A3B-GGUF"
PORT=8080
ALIAS="qwen4-35b-a3b"
CTX_SIZE=400000
LOG_FILE="/tmp/llama-server-qwen4.log"
SERVER_PID=""
ENABLE_VISION=false  # Set to true to also load mmproj for image inputs

# Ensure llama-server stops when this script exits or is interrupted
cleanup() {
    if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
        echo ""
        echo "Stopping llama-server (PID $SERVER_PID)..."
        kill "$SERVER_PID"
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

# 1. Locate the main GGUF file (excluding mmproj vision projector files)
mapfile -t GGUF_FILES < <(find "$MODEL_DIR" -maxdepth 2 -type f -name "*.gguf" ! -name "mmproj*" 2>/dev/null | sort)
if [[ ${#GGUF_FILES[@]} -eq 0 ]]; then
    echo "Error: No main .gguf model files found in $MODEL_DIR" >&2
    exit 1
fi
MODEL_PATH="${GGUF_FILES[0]}"

# Optional: Locate mmproj file if vision is enabled
EXTRA_ARGS=()
if [[ "$ENABLE_VISION" == "true" ]]; then
    mapfile -t MMPROJ_FILES < <(find "$MODEL_DIR" -maxdepth 2 -type f -name "mmproj*.gguf" 2>/dev/null | sort)
    if [[ ${#MMPROJ_FILES[@]} -gt 0 ]]; then
        EXTRA_ARGS+=(--mmproj "${MMPROJ_FILES[0]}")
        echo "Found vision projector: ${MMPROJ_FILES[0]}"
    fi
fi

echo "Found model: $MODEL_PATH"
echo "Starting llama-server on port $PORT (logs: $LOG_FILE)..."

# 2. Start llama-server in the background
llama-server \
    -m "$MODEL_PATH" \
    "${EXTRA_ARGS[@]}" \
    -a "$ALIAS" \
    --n-cpu-moe 30 \
    -t 8 \
    --jinja \
    --load-mode mmap \
    --lazy-mode on \
    -ot per_layer_token_embd=CPU \
    -ngl 99 \
    --ctx-size "$CTX_SIZE" \
    --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 \
    --host 127.0.0.1 \
    --port "$PORT" > "$LOG_FILE" 2>&1 &

SERVER_PID=$!

# 3. Wait for llama-server to finish loading the model
printf "Waiting for model to load"
while true; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        echo ""
        echo "Error: llama-server exited unexpectedly. Last 20 lines of log:" >&2
        tail -n 20 "$LOG_FILE" >&2
        exit 1
    fi

    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:${PORT}/health" || true)
    if [[ "$HTTP_CODE" == "200" ]]; then
        echo " Ready!"
        break
    fi

    printf "."
    sleep 1
done

# 4. Launch Qwen Code connected to the local server
export OPENAI_API_KEY="local"
export OPENAI_BASE_URL="http://127.0.0.1:${PORT}/v1"
export OPENAI_MODEL="$ALIAS"

qwen --model "local-llama-server/${ALIAS}" "$@"
