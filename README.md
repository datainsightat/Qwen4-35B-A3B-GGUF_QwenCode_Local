# Local Qwen 4 + Qwen Code Setup (AMD Ryzen AI 9 HX 370 / Vulkan)

A lightweight setup and launcher toolkit for running **Qwen4-35B-A3B** locally via `llama.cpp` (with Vulkan GPU acceleration) and connecting it directly to **Qwen Code** (`qwen`) on Arch/CachyOS Linux.

## Repository Contents

* **`qwen4_install.sh`** — End-to-end installer that builds `llama.cpp` with Vulkan support, installs the official Qwen Code CLI, downloads `Qwen4-35B-A3B-UD-IQ4_XS.gguf`, writes a pre-configured `~/.qwen/settings.json`, and generates `~/bin/run-qwen4.sh`.
* **`qwen4_run.sh`** — Standalone launcher configured to load an existing GGUF from LM Studio (`~/.lmstudio/models/lmstudio-community/Qwen4-35B-A3B-GGUF`), start `llama-server` in the background with hybrid CPU/GPU MoE offloading, wait for the health check, launch Qwen Code, and clean up the server process on exit.

---

## Hardware & System Requirements

* **OS:** Arch Linux / CachyOS (uses `pacman` for build dependencies).
* **GPU / APU:** Tested on **AMD Ryzen AI 9 HX 370** (Radeon 890M iGPU, `gfx1150`) via Vulkan (`RADV`).
* **Memory:** 32 GB+ unified RAM recommended.
  * *BIOS Tip:* Set **UMA Frame Buffer Size** to **16 GB** (or `Auto` / `Gaming`) so Vulkan can allocate contiguous GPU memory without falling back to CPU.

---

## Quick Start

### 1. Full Installation (`qwen4_install.sh`)

If you do not have `llama-server`, `qwen`, or the Qwen 4 GGUF weights installed yet:

```bash
chmod +x qwen4_install.sh
./qwen4_install.sh
```

What this script does:
1. Installs build dependencies (`base-devel`, `git`, `cmake`, `ninja`, `vulkan-headers`, `shaderc`, `curl`).
2. Clones and compiles `ggml-org/llama.cpp` with `-DGGML_VULKAN=ON` into `~/.local/bin`.
3. Installs Qwen Code via Alibaba's official installer (`https://qwen-code.oss-accelerate.aliyuncs.com/install.sh`).
4. Downloads `unsloth/Qwen4-35B-A3B-GGUF` (`Qwen4-35B-A3B-UD-IQ4_XS.gguf`) to `~/.local/share/models/Qwen4-35B-A3B-GGUF/`.
5. Backs up any existing `~/.qwen/settings.json` and writes a local OpenAI-compatible provider config (`local-llama-server/qwen4-35b-a3b`).

Ensure your binaries are on your `$PATH` (Fish shell):

```fish
fish_add_path ~/.local/bin ~/.qwen/bin ~/bin
```

### 2. Daily Launch (`qwen4_run.sh`)

If you already have the GGUF model downloaded in LM Studio (`~/.lmstudio/models/lmstudio-community/Qwen4-35B-A3B-GGUF/`):

```bash
chmod +x qwen4_run.sh
./qwen4_run.sh
```

The script automatically:
1. Locates the main `.gguf` file (ignoring `mmproj*` vision projectors unless `ENABLE_VISION=true`).
2. Starts `llama-server` on `http://127.0.0.1:8080`.
3. Polls `/health` until the model is loaded.
4. Launches `qwen --model "local-llama-server/qwen4-35b-a3b"`.
5. Terminates `llama-server` cleanly when you exit Qwen Code (`Ctrl+C` or `/exit`).

---

## Configuration Options

### `qwen4_run.sh` Variables

Edit the top of `qwen4_run.sh` to customize runtime behavior:

| Variable | Default | Description |
| :--- | :--- | :--- |
| `MODEL_DIR` | `~/.lmstudio/models/lmstudio-community/Qwen4-35B-A3B-GGUF` | Directory searched for the main `.gguf` file. |
| `PORT` | `8080` | Local TCP port used by `llama-server`. |
| `ALIAS` | `qwen4-35b-a3b` | Model ID exposed by the OpenAI-compatible API. |
| `CTX_SIZE` | `400000` | Context window size in tokens (reduce to `32768` or `16384` if hitting OOM on 32 GB RAM). |
| `ENABLE_VISION` | `false` | Set to `true` to automatically load `mmproj*.gguf` alongside the main model. |

### Key `llama-server` Flags Explained

* **`-ot per_layer_token_embd=CPU` + `--load-mode mmap --lazy-mode on`**: Keeps Qwen 4's large n-gram embedding table mapped in system RAM/SSD while active transformer layers run on the GPU.
* **`--n-cpu-moe 30` / `-ngl 99`**: Offloads dense layers and active experts to Vulkan while balancing Mixture-of-Experts weights across CPU/GPU unified memory.
* **`--jinja`**: Enables Jinja chat template rendering required for Qwen Code's tool/function calling.

---

## Verification & Troubleshooting

* **Verify GPU Detection:**
  ```bash
  llama-server --list-devices
  ```
  Confirm `Vulkan0` (e.g., `AMD Radeon 890M`) appears in the output.

* **Verify Qwen Code Model Registration:**
  ```bash
  qwen --list-models
  ```
  Confirm `local-llama-server/qwen4-35b-a3b` is listed.

* **Inspect Server Logs:**
  If `llama-server` fails to start or disconnects mid-session, check the background log:
  ```bash
  tail -n 30 /tmp/llama-server-qwen4.log
  ```

* **Out of Memory (OOM) Errors:**
  If `CTX_SIZE=400000` exceeds your available unified RAM/VRAM, lower `CTX_SIZE` to `32768` and add `-fa on -ctk q8_0 -ctv q8_0 -np 1` to the `llama-server` flags in `qwen4_run.sh`.