# Local LLMs on AMD: ROCm + llama.cpp on Ubuntu 26.04, RX 7900 XT (gfx1100).
# Run `just` to list recipes. Recipes marked (sudo) will ask for your password.

set shell := ["bash", "-euo", "pipefail", "-c"]

home       := home_directory()
llama_dir  := env("LLAMA_DIR", home / "code/llama.cpp")
models_dir := env("MODELS_DIR", home / "models")
gfx        := env("GPU_TARGET", "gfx1100")
jobs       := num_cpus()
scripts    := justfile_directory() / "scripts"

# Default model: Qwen4-35B-A3B, 3-bit (17.2 GB on the GPU + 11.5 GB engram read from SSD). 16K context, MTP on
qwen_repo  := "unsloth/Qwen4-35B-A3B-GGUF"
qwen_quant := "UD-IQ3_XXS"
qwen_model := models_dir / "Qwen4-35B-A3B-" + qwen_quant + "-00001-of-00002.gguf"
# engram stays on SSD (lazy), MTP speculative decoding, Unsloth's thinking-mode sampling
qwen_args  := "-np 1 --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --spec-type draft-mtp --spec-draft-n-max 2 --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0"

# Second model: Inkling 2 Mini, 4-bit (16.6 GB). MODEL=/path/to.gguf runs any single-file GGUF with the inkling recipes
model_repo := "unsloth/Inkling-2-Mini-GGUF"
model_file := "Inkling-2-Mini-UD-Q4_K_M.gguf"
model      := env("MODEL", models_dir / model_file)

# Only the discrete GPU; hides the Ryzen iGPU (gfx1036)
export HIP_VISIBLE_DEVICES := env("HIP_VISIBLE_DEVICES", "0")

[private]
default:
    @just --list --unsorted

# Everything from scratch: ROCm, build tools, llama.cpp, Qwen4, smoke test (sudo)
setup: rocm-install rocm-trim deps llama-clone llama-build qwen-download smoke

# ---------------------------------------------------------------- ROCm

# Install ROCm 10.2 runtime + the dev files llama.cpp needs (sudo)
[group('rocm')]
rocm-install:
    bash {{scripts}}/install-rocm.sh

# Remove ROCm libraries for every GPU except yours (GPU_TARGET, default gfx1100), saves ~12 GB (sudo)
[group('rocm')]
rocm-trim:
    bash {{scripts}}/trim-rocm.sh {{gfx}}

# Restore rocminfo/hipcc/amd-smi and /opt/rocm links after an apt remove/upgrade (sudo)
[group('rocm')]
rocm-fix-links:
    bash {{scripts}}/fix-rocm-links.sh {{gfx}}

# Show ROCm version, GPUs, tools and disk use
[group('rocm')]
rocm-status:
    #!/usr/bin/env bash
    set -uo pipefail
    echo "ROCm:      $(amd-smi version 2>/dev/null | grep -o 'ROCm version: [^|]*' || echo 'amd-smi not found (try: just rocm-fix-links)')"
    hip=$(hipcc --version 2>/dev/null) && echo "HIP:       ${hip%%$'\n'*}" || echo "HIP:       hipcc not found (try: just rocm-fix-links)"
    echo "Packages:  $(dpkg-query -W -f='${Status}\t${Installed-Size}\n' 'amdrocm*' 2>/dev/null | awk -F'\t' '$1 ~ /ok installed/ {n++; t+=$2} END{printf "%d amdrocm packages, %.1f GB", n, t/1048576}')"
    echo "Targets:   $(dpkg-query -W -f='${Package}\n' 'amdrocm10.2-gfx*' 2>/dev/null | sed 's/.*-//' | tr '\n' ' ')"
    echo "Groups:    $(id -nG | tr ' ' '\n' | grep -E '^(render|video)$' | tr '\n' ' ' || true)(render+video needed for SSH/services)"
    echo "GPUs:"
    rocminfo 2>/dev/null | awk '/^ +Name: +gfx/ {gfx=$2} /Marketing Name/ && gfx {sub(/.*Marketing Name: +/,""); sub(/ +$/,""); print "  " gfx "  " $0; gfx=""}'

# ---------------------------------------------------------------- llama.cpp

# Install build tools: cmake, ninja (sudo)
[group('llama')]
deps:
    sudo apt install -y cmake ninja-build git

# Clone llama.cpp (default ~/code/llama.cpp, override with LLAMA_DIR)
[group('llama')]
llama-clone:
    [ -d {{llama_dir}}/.git ] && echo "Already cloned: {{llama_dir}}" || git clone --depth 1 https://github.com/ggml-org/llama.cpp.git {{llama_dir}}

# Configure and build llama.cpp with ROCm for your GPU target
[group('llama')]
llama-build:
    cd {{llama_dir}} && \
      HIPCXX="$(hipconfig -l)/clang" HIP_PATH="$(hipconfig -R)" \
      cmake -S . -B build -G Ninja -DGGML_HIP=ON -DAMDGPU_TARGETS={{gfx}} -DCMAKE_BUILD_TYPE=Release
    cmake --build {{llama_dir}}/build -j {{jobs}}
    {{llama_dir}}/build/bin/llama-cli --list-devices 2>&1 | tail -n +2

# Pull the latest llama.cpp and rebuild
[group('llama')]
llama-update:
    git -C {{llama_dir}} pull --ff-only
    just llama-build

# Delete the build directory and rebuild from scratch
[group('llama')]
llama-rebuild:
    rm -rf {{llama_dir}}/build
    just llama-build

# ---------------------------------------------------------------- models

# Download Qwen4-35B-A3B (both parts, ~29 GB) and verify it
[group('models')]
qwen-download:
    for part in 00001 00002; do \
      bash {{scripts}}/download-model.sh {{qwen_repo}} {{qwen_quant}}/Qwen4-35B-A3B-{{qwen_quant}}-$part-of-00002.gguf {{models_dir}}; \
    done

# Download a GGUF from Hugging Face and verify it (default: Inkling 2 Mini Q4_K_M)
[group('models')]
model-download repo=model_repo file=model_file:
    bash {{scripts}}/download-model.sh {{repo}} {{file}} {{models_dir}}

# List downloaded models
[group('models')]
models:
    @ls -lh {{models_dir}}/*.gguf 2>/dev/null | awk '{print $5 "\t" $9}' || echo "No models in {{models_dir}}"

# Qwen4 chat UI + OpenAI-compatible API on http://localhost:<port>. Keep ctx at 16K: the GPU also runs the desktop
[group('models')]
serve ctx="16384" port="8080" *args="":
    {{llama_dir}}/build/bin/llama-server -m {{qwen_model}} -ngl 99 -fa on -c {{ctx}} {{qwen_args}} --host 127.0.0.1 --port {{port}} {{args}}

# Qwen4 in the terminal
[group('models')]
chat ctx="16384" *args="":
    {{llama_dir}}/build/bin/llama-cli -m {{qwen_model}} -ngl 99 -fa on -c {{ctx}} {{qwen_args}} {{args}}

# Inkling 2 Mini (or MODEL=...) chat UI + API, 4 conversation slots. e.g. just serve-inkling 32768
[group('models')]
serve-inkling ctx="16384" port="8080" *args="":
    {{llama_dir}}/build/bin/llama-server -m {{model}} -ngl 99 -fa on -c {{ctx}} --host 127.0.0.1 --port {{port}} {{args}}

# Inkling 2 Mini with one slot and an 8-bit context cache, for long contexts
[group('models')]
serve-inkling-long ctx="131072" port="8080" *args="":
    just serve-inkling {{ctx}} {{port}} -np 1 -ctk q8_0 -ctv q8_0 {{args}}

# Inkling 2 Mini (or MODEL=...) in the terminal
[group('models')]
chat-inkling ctx="16384" *args="":
    {{llama_dir}}/build/bin/llama-cli -m {{model}} -ngl 99 -fa on -c {{ctx}} {{args}}

# Benchmark Qwen4 prompt reading and generation speed (no MTP: llama-bench doesn't speculate)
[group('models')]
bench:
    {{llama_dir}}/build/bin/llama-bench -m {{qwen_model}} -ngl 99 -fa 1 -lm mmap -lzm on -ot per_layer_token_embd=CPU -p 512,4096 -n 128

# Benchmark Inkling 2 Mini (or MODEL=...)
[group('models')]
bench-inkling:
    {{llama_dir}}/build/bin/llama-bench -m {{model}} -ngl 99 -fa 1 -p 512,4096 -n 128

# Load Qwen4, ask one question, show reply and speed
[group('models')]
smoke:
    bash {{scripts}}/smoke-test.sh {{llama_dir}} {{qwen_model}} 18080 {{qwen_args}}

# Load Inkling 2 Mini (or MODEL=...), ask one question
[group('models')]
smoke-inkling:
    bash {{scripts}}/smoke-test.sh {{llama_dir}} {{model}}

# Stop any running llama-server
[group('models')]
stop:
    pkill -x llama-server && echo "Stopped." || echo "No llama-server running."

# GPU memory and utilisation
[group('models')]
gpu:
    @rocm-smi --showmeminfo vram --showuse 2>/dev/null | grep -E 'GPU\[[0-9]\]' | grep -vE '^\s*$'
