# llama-docs

Running local LLMs on an AMD GPU with ROCm and llama.cpp.

**This machine:** Ubuntu 26.04.1, kernel 7.0, Ryzen 7 7800X3D, Radeon RX 7900 XT (20 GB, `gfx1100`).
**Stack:** ROCm 10.2.0 (HIP 7.17), llama.cpp built from source in `~/code/llama.cpp`, models in `~/models`.

Run `just` to see every command.

## Quick start

```sh
just serve          # chat UI + OpenAI-compatible API at http://localhost:8080 (16K context)
just serve-long     # 128K context: one conversation at a time, 8-bit context cache
just chat           # chat in the terminal
just stop           # stop the server
```

A different model or context:

```sh
just model-download bartowski/Some-Model-GGUF Some-Model-Q4_K_M.gguf
MODEL=~/models/Some-Model-Q4_K_M.gguf just serve 32768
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
| Download Inkling 2 Mini (16.6 GB) | `model-download` | |
| Load model, ask one question | `smoke` | |

For a different AMD GPU, set `GPU_TARGET`: `GPU_TARGET=gfx1101 just setup`. Run `rocminfo | grep gfx` to find yours.

## Maintenance

```sh
just rocm-status     # ROCm version, GPUs, packages, disk use
just llama-update    # git pull + rebuild
just bench           # speed test
just gpu             # VRAM and utilisation
```

**If `rocminfo`, `hipcc` or `amd-smi` say "command not found"** after an apt upgrade or removal, run `just rocm-fix-links`. Each per-GPU ROCm package registers the same shared links, and removing or upgrading any one of them deletes the links for all. The files are still in `/opt/rocm/core-10.2/`; this restores the links.

**After a ROCm upgrade with `amdgpu-install`**, every GPU target comes back. Run `just rocm-trim` again.

## Inkling 2 Mini on the RX 7900 XT

`unsloth/Inkling-2-Mini-GGUF`, file `UD-Q4_K_M` (16.6 GB, 26B parameters, Apache-2.0).

| Test | Result |
|---|---|
| Prompt reading, 512 / 4096 tokens | ~1,700 / ~1,560 tokens/s |
| Generation | ~62 tokens/s (bench), ~55–57 tokens/s in chat |
| 16K context, 4 slots (`just serve`) | fits, ~20.0 GB VRAM |
| 128K context, 1 slot, q8_0 cache (`just serve-long`) | fits, all 49 layers on GPU, ~21.1 GB VRAM |

It's a thinking model: it reasons before answering. Over the API, allow a generous `max_tokens` (1000+) or the visible reply can come back empty.

## Decisions and gotchas

- **ROCm from AMD, not Ubuntu.** Ubuntu's archive has ROCm 7.1; AMD's repo has 10.2.
- **`--no-dkms`.** Ubuntu's built-in `amdgpu` kernel driver is used. No reboot was needed after install.
- **Dev packages.** The `rocm` use case is runtime only. llama.cpp also needs `amdrocm-runtime-dev10.2` and `amdrocm-blas-dev10.2`. Don't install `amdrocm-core-dev10.2`: it pulls all ~25 GPU targets back in.
- **GPU access.** A local desktop session gets access to `/dev/kfd` and `/dev/dri/renderD*` automatically. Membership of the `render` and `video` groups is only needed for SSH sessions and system services, and takes effect at the next login.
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
