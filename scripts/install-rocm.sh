#!/usr/bin/env bash
# Install AMD ROCm 10.2 on Ubuntu 26.04 (resolute) via AMD's amdgpu-install.
#
# - Uses Ubuntu's in-kernel amdgpu driver (--no-dkms): kernel 7.0 already ships it.
# - Installs the runtime for every GPU target (AMD's installer has no per-target option);
#   run trim-rocm.sh afterwards to keep only your GPU's target.
# - Adds only the dev packages llama.cpp needs (HIP + rocBLAS/hipBLAS CMake configs).
#   Do NOT install amdrocm-core-dev10.2: it pulls every GPU target back in (~230 packages).
set -euo pipefail

AMDGPU_INSTALL_URL="https://repo.radeon.com/amdgpu-install/31.70/ubuntu/resolute/amdgpu-install_31.70.317000-1_all.deb"

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
cd "$workdir"

echo "==> Prerequisites"
sudo apt update
sudo apt install -y libatomic1 libquadmath0 wget

echo "==> amdgpu-install (adds AMD's apt repo)"
wget -q "$AMDGPU_INSTALL_URL"
sudo apt install -y "./$(basename "$AMDGPU_INSTALL_URL")"

echo "==> ROCm runtime"
sudo amdgpu-install -y --usecase=rocm --gfxversion=auto --no-dkms

echo "==> ROCm dev files for building llama.cpp"
sudo apt install -y amdrocm-runtime-dev10.2 amdrocm-blas-dev10.2

echo "==> GPU access for $LOGNAME (render, video groups; effective after next login)"
sudo usermod -a -G render,video "$LOGNAME"

echo
echo "Done. Next: 'just rocm-trim' to drop other GPU targets, then 'just rocm-status'."
