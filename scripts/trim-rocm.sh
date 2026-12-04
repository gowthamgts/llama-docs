#!/usr/bin/env bash
# Keep ROCm libraries only for one GPU target (default gfx1100 = RX 7900 XT/XTX/GRE)
# and remove the rest. Saves ~12 GB.
#
# Usage: trim-rocm.sh [gfx-target]
set -euo pipefail

target="${1:-gfx1100}"

if ! dpkg-query -W "amdrocm10.2-${target}" >/dev/null 2>&1; then
  echo "amdrocm10.2-${target} is not installed; refusing to trim." >&2
  exit 1
fi

pkgs=$(dpkg-query -W -f='${Package}\n' 'amdrocm*' | grep -E -- '-gfx[0-9a-f]+$' | grep -v -- "-${target}\$" || true)
if [[ -z "$pkgs" ]]; then
  echo "Nothing to trim: only ${target} packages are installed."
  exit 0
fi
echo "Removing $(wc -l <<<"$pkgs") packages for GPU targets other than ${target}."

# Pin the kept stack as manually installed. Removing the per-target packages also
# removes the umbrella packages (amdrocm, amdrocm10.2), which would otherwise leave
# the kept stack eligible for 'apt autoremove'.
sudo apt-mark manual "amdrocm10.2-${target}" amdrocm-opencl

# shellcheck disable=SC2086
sudo apt-get remove -y $pkgs

# Every amdrocm-core10.2-gfx* package registers the same /opt/rocm/* and /usr/bin/*
# alternatives; removing any one deletes them for all. Recreate them for the kept target.
"$(dirname "$0")/fix-rocm-links.sh" "$target"

echo
echo "ROCm packages orphaned (should be none):"
apt-get -s autoremove 2>/dev/null | grep '^Remv' | grep -i amdrocm || echo "  none"
