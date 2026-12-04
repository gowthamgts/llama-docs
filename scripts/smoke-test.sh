#!/usr/bin/env bash
# Start a temporary llama-server, ask one question, print the reply and speed, stop it.
#
# Usage: smoke-test.sh <llama.cpp-dir> <model.gguf> [port] [extra llama-server args...]
set -euo pipefail

llama_dir="$1"
model="$2"
port="${3:-18080}"
shift $(( $# < 3 ? $# : 3 ))
log=$(mktemp)

HIP_VISIBLE_DEVICES="${HIP_VISIBLE_DEVICES:-0}" \
  "$llama_dir/build/bin/llama-server" -m "$model" -ngl 99 -fa on -c 8192 -np 1 --port "$port" "$@" >"$log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$log"' EXIT

echo "Loading $(basename "$model")..."
for _ in $(seq 1 180); do
  curl -sf "localhost:$port/health" >/dev/null && break
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "llama-server exited early:" >&2; tail -20 "$log" >&2; exit 1
  fi
  sleep 1
done

curl -s "localhost:$port/v1/chat/completions" -H 'Content-Type: application/json' \
  -d '{"messages":[{"role":"user","content":"In two sentences, what is ROCm?"}],"max_tokens":2000}' \
  | python3 -I -c 'import json,sys
d=json.load(sys.stdin); c=d["choices"][0]; m=c["message"]; t=d.get("timings",{})
print("Reply:   ", (m.get("content") or "").strip())
print("Thinking:", len(m.get("reasoning_content") or ""), "chars")
print("Finish:  ", c["finish_reason"])
print("Speed:   ", round(t.get("predicted_per_second",0),1), "tokens/s generated,", round(t.get("prompt_per_second",0),1), "tokens/s prompt")'
