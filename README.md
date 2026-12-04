# llama-docs

Running local LLMs on an AMD GPU with ROCm and llama.cpp.

**This machine:** Ubuntu 26.04.1, kernel 7.0, Ryzen 7 7800X3D, Radeon RX 7900 XT (20 GB, `gfx1100`).
**Stack:** ROCm 10.2.0 (HIP 7.17), llama.cpp built from source in `~/code/llama.cpp`, models in `~/models`.

Run `just` to see every command.

## Quick start

```sh
just serve               # Qwen4-35B-A3B: chat UI + OpenAI-compatible API at http://localhost:8080 (16K context)
just chat                # Qwen4 in the terminal
just serve-inkling       # Inkling 2 Mini, 16K context, 4 conversations at once
just serve-inkling-long  # Inkling 2 Mini, 128K context: one conversation at a time, 8-bit context cache
just stop                # stop the server
```

A different single-file model, through the Inkling recipes:

```sh
just model-download bartowski/Some-Model-GGUF Some-Model-Q4_K_M.gguf
MODEL=~/models/Some-Model-Q4_K_M.gguf just serve-inkling 32768
```

Pass extra llama-server flags after the port: `just serve 16384 8080 --api-key secret`.

## From scratch on a new machine

```sh
just setup
```

That runs, in order:

| Step | Recipe | Needs sudo |
|---|---|---|
| Install ROCm runtime + dev files | `rocm-install` | yes |
| Remove other GPUs' libraries (~12 GB) | `rocm-trim` | yes |
| Install cmake, ninja | `deps` | yes |
| Clone llama.cpp | `llama-clone` | |
| Build for gfx1100 (~3 min) | `llama-build` | |
| Download Qwen4-35B-A3B (28.7 GB) | `qwen-download` | |
| Load model, ask one question | `smoke` | |

For a different AMD GPU, set `GPU_TARGET`: `GPU_TARGET=gfx1101 just setup`. Run `rocminfo | grep gfx` to find yours.

## Maintenance

```sh
just rocm-status     # ROCm version, GPUs, packages, disk use
just llama-update    # git pull + rebuild
just bench           # speed test (Qwen4; bench-inkling for Inkling)
just gpu             # VRAM and utilisation
```

**If `rocminfo`, `hipcc` or `amd-smi` say "command not found"** after an apt upgrade or removal, run `just rocm-fix-links`. Each per-GPU ROCm package registers the same shared links, and removing or upgrading any one of them deletes the links for all. The files are still in `/opt/rocm/core-10.2/`; this restores the links.

**After a ROCm upgrade with `amdgpu-install`**, every GPU target comes back. Run `just rocm-trim` again.

## Qwen4-35B-A3B on the RX 7900 XT (default)

`unsloth/Qwen4-35B-A3B-GGUF`, quant `UD-IQ3_XXS`, in two files: `-00001-of-00002` (17.2 GB, the weights, on the GPU) and `-00002-of-00002` (11.5 GB, the "engram" embedding table). A mixture-of-experts model: 35B parameters, 3B active per token. Needs llama.cpp with [#33626](https://github.com/ggml-org/llama.cpp/pull/33626) (merged 2026-12-03).

| Test (16K context, 1 slot) | Result |
|---|---|
| Prompt reading, 6.2K tokens | ~2,640 tokens/s (~2,200–2,450 with MTP) |
| Generation | ~69 tokens/s; **~101 tokens/s with MTP** (~60% of draft tokens accepted) |
| VRAM, desktop included | 19.2 GB; 20.0 GB with MTP (`just serve` has MTP on) |

How `just serve` runs it:

- **Engram on the SSD.** `--lazy-mode on -ot per_layer_token_embd=CPU` leaves the 11.5 GB engram on the SSD and reads rows as needed, so only the 17.2 GB part takes VRAM. llama.cpp finds part 2 from the part 1 file name.
- **MTP** (`--spec-type draft-mtp --spec-draft-n-max 2`). Qwen4's built-in draft head predicts the next tokens. It costs ~0.7 GB of VRAM. `llama-bench` doesn't use it, so `just bench` shows the speed without MTP.
- **Sampling.** Unsloth's thinking-mode values: `--temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0`. To turn thinking off, add `--reasoning off --temp 0.7 --top-p 0.8 --presence-penalty 1.5`. Like Inkling, it reasons before answering, so allow a generous `max_tokens`.
- **Why 3-bit.** The next quants up, `UD-Q3_K_XL` (19.4 GB) and `UD-IQ4_XS` (20.5 GB), don't fit next to the desktop. They would need some experts kept in system RAM (`--n-cpu-moe`, `--moe-cache-mib`). That isn't tested.
- **Why 16K, one slot.** Only 10 of the 40 layers keep a context cache, so an 8-bit cache saves almost nothing: 0.08 GB at 16K. 64K with an 8-bit cache reached 20.9 GB, too close to the limit.

## Inkling 2 Mini on the RX 7900 XT

`unsloth/Inkling-2-Mini-GGUF`, file `UD-Q4_K_M` (16.6 GB, 26B parameters, Apache-2.0).

| Test | Result |
|---|---|
| Prompt reading, 512 / 4096 tokens | ~1,700 / ~1,560 tokens/s |
| Generation | ~62 tokens/s (bench), ~55–57 tokens/s in chat |
| 16K context, 4 slots (`just serve-inkling`) | fits, ~20.0 GB VRAM |
| 128K context, 1 slot, q8_0 cache (`just serve-inkling-long`) | fits, all 49 layers on GPU, ~21.1 GB VRAM |

It's a thinking model: it reasons before answering. Over the API, allow a generous `max_tokens` (1000+) or the visible reply can come back empty.

## Decisions and gotchas

- **ROCm from AMD, not Ubuntu.** Ubuntu's archive has ROCm 7.1; AMD's repo has 10.2.
- **`--no-dkms`.** Ubuntu's built-in `amdgpu` kernel driver is used. No reboot was needed after install.
- **Dev packages.** The `rocm` use case is runtime only. llama.cpp also needs `amdrocm-runtime-dev10.2` and `amdrocm-blas-dev10.2`. Don't install `amdrocm-core-dev10.2`: it pulls all ~25 GPU targets back in.
- **GPU access.** A local desktop session gets access to `/dev/kfd` and `/dev/dri/renderD*` automatically. Membership of the `render` and `video` groups is only needed for SSH sessions and system services, and takes effect at the next login.
- **The 7900 XT also runs the desktop** (~1.9 GB at idle). If a model asks for more VRAM than is left, the desktop crashes along with llama-server: amdgpu logs `Not enough memory for command submission`, then gnome-shell, Xwayland and every GPU app exit and you're back at the login screen. Keep total use, as `just gpu` reports it, under ~20.3 of 21.5 GB. To experiment with bigger contexts, log out and use SSH.
- **iGPU.** The Ryzen's integrated GPU (`gfx1036`) is also visible to ROCm. The justfile sets `HIP_VISIBLE_DEVICES=0` so only the 7900 XT is used.
- **Built from source rather than the release binary.** llama.cpp's releases include a ROCm 10.0 build. Building locally uses the installed ROCm 10.2, targets only gfx1100, and tunes CPU code for this processor.

## Files

```
justfile                    all commands
scripts/install-rocm.sh     ROCm 10.2 via amdgpu-install, plus dev files and groups
scripts/trim-rocm.sh        keep one GPU target, then restore links
scripts/fix-rocm-links.sh   recreate /opt/rocm/* and /usr/bin/* ROCm links
scripts/download-model.sh   resumable Hugging Face download with SHA-256 check
scripts/smoke-test.sh       start a temporary server, ask one question, report speed
```
