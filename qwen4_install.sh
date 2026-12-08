#!/usr/bin/env bash
set -euo pipefail

# --- Configuration ---
INSTALL_DIR="${HOME}/.local/share/qwen4-setup"
MODEL_DIR="${HOME}/.local/share/models/Qwen4-35B-A3B-GGUF"
MODEL_REPO="unsloth/Qwen4-35B-A3B-GGUF"
MODEL_FILE="Qwen4-35B-A3B-UD-IQ4_XS.gguf"
BIN_DIR="${HOME}/bin"
PORT=8080
ALIAS="qwen4-35b-a3b"

mkdir -p "$INSTALL_DIR" "$MODEL_DIR" "$BIN_DIR" "${HOME}/.qwen"

echo "=== [1/4] Installing build dependencies and Vulkan headers ==="
sudo pacman -S --needed --noconfirm \
    base-devel git cmake ninja vulkan-headers shaderc curl

echo "=== [2/4] Building and installing llama.cpp with Vulkan support ==="
if ! command -v llama-server >/dev/null 2>&1; then
    cd "$INSTALL_DIR"
    if [[ ! -d "llama.cpp" ]]; then
        git clone https://github.com/ggml-org/llama.cpp.git
    else
        git -C llama.cpp pull
    fi
    cmake -S llama.cpp -B llama.cpp/build -G Ninja \
        -DGGML_VULKAN=ON \
        -DLLAMA_CURL=ON \
        -DCMAKE_INSTALL_PREFIX="${HOME}/.local"
    cmake --build llama.cpp/build --config Release -j "$(nproc)"
    cmake --install llama.cpp/build
else
    echo "llama-server is already installed at $(command -v llama-server)"
fi

echo "=== [3/4] Installing Qwen Code CLI via official install script ==="
curl -fsSL 'https://qwen-code.oss-accelerate.aliyuncs.com/install.sh' | bash

echo "=== [4/4] Downloading Qwen4-35B-A3B ($MODEL_FILE) ==="
MODEL_URL="https://huggingface.co/${MODEL_REPO}/resolve/main/${MODEL_FILE}"
curl -L --fail --continue-at - -o "${MODEL_DIR}/${MODEL_FILE}" "$MODEL_URL"

# Back up existing Qwen Code config if present and write local provider settings
if [[ -f "${HOME}/.qwen/settings.json" ]]; then
    cp "${HOME}/.qwen/settings.json" "${HOME}/.qwen/settings.json.bak.$(date +%s)"
fi

cat << 'EOF' > "${HOME}/.qwen/settings.json"
{
  "$version": 4,
  "ui": {
    "autoModeAcknowledged": true
  },
  "env": {
    "QWEN_LOCAL_LLAMA_API_KEY": "local"
  },
  "security": {
    "auth": {
      "selectedType": "openai"
    }
  },
  "model": {
    "name": "local-llama-server/qwen4-35b-a3b",
    "baseUrl": "http://127.0.0.1:8080/v1"
  },
  "modelProviders": {
    "openai": [
      {
        "id": "qwen4-35b-a3b",
        "name": "Local Qwen4-35B-A3B (llama-server)",
        "baseUrl": "http://127.0.0.1:8080/v1",
        "envKey": "QWEN_LOCAL_LLAMA_API_KEY",
        "generationConfig": {
          "contextWindowSize": 32768
        }
      }
    ]
  },
  "providers": {
    "local-llama-server": {
      "baseUrl": "http://127.0.0.1:8080/v1",
      "apiKey": "local",
      "type": "openai-compatible",
      "protocol": "openai",
      "authType": "bearer",
      "displayName": "Local llama-server (127.0.0.1:8080)",
      "model": "qwen4-35b-a3b",
      "models": [
        {
          "model": "qwen4-35b-a3b",
          "displayName": "Local Qwen4-35B-A3B (llama-server)",
          "contextWindow": 32768,
          "maxOutputTokens": 16384,
          "capabilities": {
            "vision": false,
            "thinking": {
              "modes": ["enabled"],
              "requiresBudgetForEnabled": false,
              "supportsEffort": false
            }
          }
        }
      ]
    }
  }
}
EOF

# Generate the daily launcher script
cat << EOF > "${BIN_DIR}/run-qwen4.sh"
#!/usr/bin/env bash
set -euo pipefail

export PATH="\${HOME}/.local/bin:\${HOME}/.qwen/bin:\${PATH}"

MODEL_PATH="${MODEL_DIR}/${MODEL_FILE}"
PORT=${PORT}
ALIAS="${ALIAS}"
LOG_FILE="/tmp/llama-server-qwen4.log"
SERVER_PID=""

cleanup() {
    if [[ -n "\$SERVER_PID" ]] && kill -0 "\$SERVER_PID" 2>/dev/null; then
        echo ""
        echo "Stopping llama-server (PID \$SERVER_PID)..."
        kill "\$SERVER_PID"
        wait "\$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

echo "Starting llama-server on port \$PORT..."
llama-server \\
    -m "\$MODEL_PATH" \\
    -a "\$ALIAS" \\
    --jinja \\
    --no-reasoning-preserve \\
    --load-mode mmap \\
    --lazy-mode on \\
    -ot per_layer_token_embd=CPU \\
    -ngl 99 \\
    -fa on \\
    -ctk q8_0 -ctv q8_0 \\
    -np 1 \\
    --ctx-size 32768 \\
    --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 \\
    --host 127.0.0.1 \\
    --port "\$PORT" > "\$LOG_FILE" 2>&1 &

SERVER_PID=\$!

printf "Waiting for model to load"
while true; do
    if ! kill -0 "\$SERVER_PID" 2>/dev/null; then
        echo ""
        echo "Error: llama-server exited unexpectedly. Check \$LOG_FILE" >&2
        tail -n 20 "\$LOG_FILE" >&2
        exit 1
    fi
    HTTP_CODE=\$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:\${PORT}/health" || true)
    if [[ "\$HTTP_CODE" == "200" ]]; then
        echo " Ready!"
        break
    fi
    printf "."
    sleep 1
done

export OPENAI_API_KEY="local"
export OPENAI_BASE_URL="http://127.0.0.1:\${PORT}/v1"

qwen --model "local-llama-server/\${ALIAS}" "\$@"
EOF

chmod +x "${BIN_DIR}/run-qwen4.sh"

echo ""
echo "=== Setup Complete ==="
echo "Add ~/.local/bin, ~/.qwen/bin, and ~/bin to your Fish PATH if not already set:"
echo "  fish_add_path ~/.local/bin ~/.qwen/bin ~/bin"
echo "Then launch with:"
echo "  run-qwen4.sh"
