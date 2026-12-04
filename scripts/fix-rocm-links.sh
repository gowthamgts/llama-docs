#!/usr/bin/env bash
# Recreate ROCm's /opt/rocm/{bin,lib,include,...} links and /usr/bin/{rocminfo,hipcc,amd-smi,...}.
#
# They're update-alternatives entries shared by every amdrocm-core10.2-gfx* package, and
# removing or upgrading any of those packages deletes them. Symptom: 'rocminfo: command not found'
# while /opt/rocm/core-10.2/bin/rocminfo still exists. Rerunning the kept package's own
# postinst puts them back and changes nothing else.
#
# Usage: fix-rocm-links.sh [gfx-target]
set -euo pipefail

target="${1:-gfx1100}"
postinst="/var/lib/dpkg/info/amdrocm-core10.2-${target}.postinst"

if [[ ! -x "$postinst" ]]; then
  echo "$postinst not found; is amdrocm-core10.2-${target} installed?" >&2
  exit 1
fi

sudo "$postinst" configure >/dev/null
echo "ROCm links restored: $(command -v rocminfo) $(command -v hipcc) $(command -v amd-smi)"
