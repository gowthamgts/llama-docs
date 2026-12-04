#!/usr/bin/env bash
# Download one GGUF file from Hugging Face and verify its SHA-256 against the repo.
# Resumes partial downloads. Set HF_TOKEN for gated or private repos.
#
# Usage: download-model.sh <hf-repo> <file.gguf> <dest-dir>
set -euo pipefail

repo="$1"
file="$2"
dest_dir="$3"
dest="$dest_dir/$(basename "$file")"

mkdir -p "$dest_dir"

auth=()
[[ -n "${HF_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer $HF_TOKEN")

subdir=$(dirname "$file"); [[ "$subdir" == "." ]] && subdir="" || subdir="/$subdir"
expected=$(curl -sSfL "${auth[@]}" "https://huggingface.co/api/models/${repo}/tree/main${subdir}" \
  | python3 -I -c 'import json,sys
f=sys.argv[1]
for x in json.load(sys.stdin):
    if x["path"]==f and x.get("lfs"): print(x["lfs"]["oid"]); break' "$file")

if [[ -z "$expected" ]]; then
  echo "Couldn't find $file in $repo." >&2
  exit 1
fi

if [[ -f "$dest" ]] && [[ "$(sha256sum "$dest" | cut -d' ' -f1)" == "$expected" ]]; then
  echo "Already downloaded and verified: $dest"
  exit 0
fi

echo "Downloading $repo/$file -> $dest"
curl -fL -C - --progress-bar "${auth[@]}" -o "$dest" "https://huggingface.co/${repo}/resolve/main/${file}"

echo "Verifying checksum..."
actual=$(sha256sum "$dest" | cut -d' ' -f1)
if [[ "$actual" != "$expected" ]]; then
  echo "Checksum mismatch for $dest (expected $expected, got $actual)." >&2
  echo "Delete the file and rerun." >&2
  exit 1
fi
echo "OK: $dest"
