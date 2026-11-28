#!/usr/bin/env bash
# audit.sh <iteration> — isolated review of .omega/drafts/latest.diff. Stdout = JSON verdict.
# Failover: tries providers in order; if one is exhausted/errors/returns no valid JSON, moves to the next.
# Order: codex qwen claude (if codex is available), otherwise qwen claude codex. Qwen = local Ollama/LM Studio, skipped if absent.
# If claude is exhausted, codex steps in.
# Overrides (routing rule: audit-routing.md next to this script): OMEGA_AUDIT_ORDER="claude" | "qwen claude" ...,
# OMEGA_AUDIT_MODEL=sonnet|opus|fable (claude provider), OMEGA_AUDIT_RISK=low (required to use Qwen: unset or any other value excludes it),
# OMEGA_QWEN_TIMEOUT=seconds (default 900).
set -u
O="$(cd "$(dirname "$0")" && pwd)"; IT="${1:-1}"
. "$O/lib.sh"
python3 "$O/skills/fallback_manager.py" >/dev/null
MODE=$(python3 -c 'import json;print(json.load(open(".omega/PROVIDER_STATE.json"))["mode"])')
[ "${OMEGA_FORCE_FALLBACK:-0}" = 1 ] && MODE=CLAUDE_ISOLATED_FULL_STACK
P="$(cat "$O/agents/adversary_prompt.md")

iteration_round: $IT

## PLAN
$(cat .omega/PLAN.md 2>/dev/null)

## DIFF
$(cat .omega/drafts/latest.diff)"

# extracts the last JSON object with "verdict" from the raw output; exit 1 if none
extract() { python3 -c '
import sys,json
t=sys.stdin.read(); d=json.JSONDecoder(); best=None; i=t.find("{")
while i!=-1:
    try:
        o,e=d.raw_decode(t,i)
        if isinstance(o,dict) and "verdict" in o: best=o
        i=t.find("{",e)
    except ValueError: i=t.find("{",i+1)
if not best: sys.exit(1)
print(json.dumps(best))'; }

run_codex()  { codex exec --sandbox read-only --skip-git-repo-check "$P" </dev/null 2>&1; }
run_claude() { claude -p "$P" ${OMEGA_AUDIT_MODEL:+--model "$OMEGA_AUDIT_MODEL"} --no-session-persistence --tools "" </dev/null 2>&1; }

run_qwen() {
  local q; q=$(OMEGA_NOWRITE=1 python3 "$O/skills/fallback_manager.py") || return 1
  local url model
  url=$(printf '%s' "$q" | python3 -c 'import json,sys;q=json.load(sys.stdin)["qwen"];print(q["url"] if q else "")')
  [ -n "$url" ] || return 1
  local max bytes
  max=$(printf '%s' "$q" | python3 -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["max_prompt_bytes"])')
  bytes=$(printf '%s' "$P" | wc -c | tr -d ' ')
  [ "$bytes" -le "$max" ] || { echo "qwen skipped: prompt $bytes bytes over budget $max"; return 1; }
  model=$(printf '%s' "$q" | python3 -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["model"])')
  ANTHROPIC_BASE_URL=$url ANTHROPIC_AUTH_TOKEN=local ANTHROPIC_API_KEY= capped "${OMEGA_QWEN_TIMEOUT:-900}" claude -p "$P" --bare --model "$model" --no-session-persistence --tools "" </dev/null 2>&1
}

if [ "$MODE" = HYBRID_MULTI_MODEL ]; then ORDER="codex qwen claude"; else ORDER="qwen claude codex"; fi
ORDER=${OMEGA_AUDIT_ORDER:-$ORDER}
BYTES=$(printf '%s' "$P" | wc -c | tr -d ' ')
for prov in $ORDER; do
  case "$prov" in codex|qwen|claude) ;; *) echo "[audit] unknown provider '$prov', ignored" >&2; continue ;; esac
  [ "$prov" = qwen ] && [ "${OMEGA_AUDIT_RISK:-}" != low ] && { echo "[audit] qwen excluded: chunk not declared OMEGA_AUDIT_RISK=low" >&2
    echo "$(date +%FT%T) audit it=$IT qwen excluded: chunk not declared OMEGA_AUDIT_RISK=low" >> .omega/ledger/DECISIONS.log; continue; }
  [ "$prov" = codex ] && ! command -v codex >/dev/null && continue
  echo "[audit] provider=$prov" >&2
  START=$SECONDS
  if OUT=$(run_$prov) && V=$(printf '%s' "$OUT" | extract); then
    echo "$(date +%FT%T) audit it=$IT provider=$prov model=$([ $prov = claude ] && echo "${OMEGA_AUDIT_MODEL:-default}" || echo $prov) bytes=$BYTES secs=$((SECONDS-START))" >> .omega/ledger/DECISIONS.log
    echo "$V"; exit 0
  fi
  echo "[audit] $prov failed/exhausted, trying the next one" >&2
  echo "$(date +%FT%T) audit it=$IT provider=$prov FAILED: $(printf '%s' "$OUT" | tail -c 200 | tr '\n' ' ')" >> .omega/ledger/DECISIONS.log
done
echo '{"verdict":"REJECTED","critical_flaws":["no provider produced a valid verdict"],"required_remediations":["retry later or ask the user"],"security_score":0}'
exit 2
