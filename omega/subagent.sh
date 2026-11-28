#!/usr/bin/env bash
# subagent.sh "<prompt>" — runs a delegated task on the resolved delegate model (stdout = answer).
# Resolution (fallback_manager.py): local Qwen (Ollama/LM Studio) > Sonnet; Haiku when Sonnet is the orchestrator.
# Qwen is skipped when the prompt exceeds its context budget (see audit-routing.md); if it fails or times out
# (OMEGA_QWEN_TIMEOUT, default 900 s) the remote delegate takes over.
# Set OMEGA_MAIN_MODEL to the orchestrator's model (sonnet|opus|fable) for exact resolution.
set -u
O="$(cd "$(dirname "$0")" && pwd)"
. "$O/lib.sh"
resolve() { OMEGA_NOWRITE=1 python3 "$O/skills/fallback_manager.py"; }
J() { printf '%s' "$S" | python3 -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
BYTES=$(printf '%s' "$1" | wc -c | tr -d ' ')
S=$(OMEGA_PROMPT_BYTES=$BYTES resolve)
D=$(J 'd["delegate"]')
if [ "$D" = qwen ]; then
  if OUT=$(ANTHROPIC_BASE_URL=$(J 'd["qwen"]["url"]') ANTHROPIC_AUTH_TOKEN=local ANTHROPIC_API_KEY= capped "${OMEGA_QWEN_TIMEOUT:-900}" claude -p "$1" --bare --model "$(J 'd["qwen"]["model"]')" --no-session-persistence --tools "Read,Grep,Glob" </dev/null) && [ -n "$OUT" ]; then
    printf '%s\n' "$OUT"; exit 0
  fi
  echo "[subagent] qwen failed, using the remote delegate" >&2
  # a zero budget forces the non-Qwen delegate
  S=$(OMEGA_QWEN_MAX_BYTES=0 OMEGA_PROMPT_BYTES=1 resolve); D=$(J 'd["delegate"]')
fi
exec claude -p "$1" --model "$D" --no-session-persistence --tools "Read,Grep,Glob" </dev/null
