# Local LLMs on AMD: ROCm + llama.cpp on Ubuntu 26.04, RX 7900 XT (gfx1100).
# Run `just` to list recipes. Recipes marked (sudo) will ask for your password.

set shell := ["bash", "-euo", "pipefail", "-c"]

home       := home_directory()
llama_dir  := env("LLAMA_DIR", home / "code/llama.cpp")
models_dir := env("MODELS_DIR", home / "models")
gfx        := env("GPU_TARGET", "gfx1100")
jobs       := num_cpus()
scripts    := justfile_directory() / "scripts"

# Default model: Inkling 2 Mini. Use another with MODEL=/path/to.gguf just serve, 4-bit (16.6 GB; fits a 20 GB card with ~16K context)
model_repo := "unsloth/Inkling-2-Mini-GGUF"
model_file := "Inkling-2-Mini-UD-Q4_K_M.gguf"
model      := env("MODEL", models_dir / model_file)

# Only the discrete GPU; hides the Ryzen iGPU (gfx1036)
export HIP_VISIBLE_DEVICES := env("HIP_VISIBLE_DEVICES", "0")

[private]
default:
    @just --list --unsorted

# Everything from scratch: ROCm, build tools, llama.cpp, default model, smoke test (sudo)
setup: rocm-install rocm-trim deps llama-clone llama-build model-download smoke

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

# Download a GGUF from Hugging Face and verify it (default: Inkling 2 Mini Q4_K_M)
[group('models')]
model-download repo=model_repo file=model_file:
    bash {{scripts}}/download-model.sh {{repo}} {{file}} {{models_dir}}

# List downloaded models
[group('models')]
models:
    @ls -lh {{models_dir}}/*.gguf 2>/dev/null | awk '{print $5 "\t" $9}' || echo "No models in {{models_dir}}"

# Chat UI + OpenAI-compatible API on http://localhost:<port>. e.g. just serve 32768
[group('models')]
serve ctx="16384" port="8080" *args="":
    {{llama_dir}}/build/bin/llama-server -m {{model}} -ngl 99 -fa on -c {{ctx}} --host 127.0.0.1 --port {{port}} {{args}}

# serve with one conversation slot and an 8-bit context cache, for longer contexts
[group('models')]
serve-long ctx="131072" port="8080" *args="":
    just serve {{ctx}} {{port}} -np 1 -ctk q8_0 -ctv q8_0 {{args}}

# Chat in the terminal
[group('models')]
chat ctx="16384" *args="":
    {{llama_dir}}/build/bin/llama-cli -m {{model}} -ngl 99 -fa on -c {{ctx}} {{args}}

# Benchmark prompt reading and generation speed
[group('models')]
bench:
    {{llama_dir}}/build/bin/llama-bench -m {{model}} -ngl 99 -fa 1 -p 512,4096 -n 128

# Load the model, ask one question, show reply and speed
[group('models')]
smoke:
    bash {{scripts}}/smoke-test.sh {{llama_dir}} {{model}}

# Stop any running llama-server
[group('models')]
stop:
    pkill -x llama-server && echo "Stopped." || echo "No llama-server running."

# GPU memory and utilisation
[group('models')]
gpu:
    @rocm-smi --showmeminfo vram --showuse 2>/dev/null | grep -E 'GPU\[[0-9]\]' | grep -vE '^\s*$'
