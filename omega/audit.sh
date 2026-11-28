#!/usr/bin/env bash
# audit.sh <iteration> — isolated review of .omega/drafts/latest.diff. Stdout = JSON verdict.
# Failover: tries providers in order; if one is exhausted/errors/returns no valid JSON, moves to the next.
# Order: codex qwen claude (if codex is available), otherwise qwen claude codex. Qwen = local Ollama/LM Studio, skipped if absent.
# If claude is exhausted, codex steps in.
# Overrides (routing rule: audit-routing.md next to this script): OMEGA_AUDIT_ORDER="claude" | "qwen claude" ...,
# OMEGA_AUDIT_MODEL=sonnet|opus|fable (claude provider), OMEGA_AUDIT_RISK=low (required to use Qwen: unset or any other value excludes it),
# OMEGA_QWEN_TIMEOUT=seconds (default 900). One Qwen job at a time on the machine; after a Qwen failure
# it is excluded for the rest of the session (OMEGA_QWEN_RETRY=1 lifts the block).
set -u
O="$(cd "$(dirname "$0")" && pwd)"; IT="${1:-1}"
. "$O/lib.sh"
reject() { echo "{\"verdict\":\"REJECTED\",\"critical_flaws\":[\"$1\"],\"required_remediations\":[\"$2\"],\"security_score\":0}"; exit 2; }
# nothing to review must never be approved
[ -s .omega/drafts/latest.diff ] || reject "no diff to review: .omega/drafts/latest.diff is missing or empty" "run from the repo root and write the diff first"
python3 "$O/skills/fallback_manager.py" >/dev/null
# private per-run files: the diff is read once, so the reviewed text and the logged hash cannot differ,
# and concurrent audits do not overwrite each other
RUN=$(mktemp -d "${TMPDIR:-/tmp}/omega-audit.XXXXXX") || reject "cannot create a temporary folder" "check TMPDIR"
trap 'rm -rf "$RUN"' EXIT
cp .omega/drafts/latest.diff "$RUN/diff" && [ -s "$RUN/diff" ] || reject "diff copy failed or empty" "regenerate .omega/drafts/latest.diff"
DIFF_HASH=$(git hash-object --no-filters "$RUN/diff")
MODE=$(python3 -c 'import json;print(json.load(open(".omega/PROVIDER_STATE.json"))["mode"])')
[ "${OMEGA_FORCE_FALLBACK:-0}" = 1 ] && MODE=CLAUDE_ISOLATED_FULL_STACK
P="$(cat "$O/agents/adversary_prompt.md")

iteration_round: $IT

## PLAN
$(cat .omega/PLAN.md 2>/dev/null)

## DIFF
$(cat "$RUN/diff")"

# extracts the last JSON object with a valid verdict from the provider answer (stdout only: stderr may echo
# the prompt, and the diff in it can contain a verdict-looking object); exit 1 if none
extract() { python3 -c '
import sys,json
t=sys.stdin.read(); d=json.JSONDecoder(); best=None; i=t.find("{")
while i!=-1:
    try:
        o,e=d.raw_decode(t,i)
        if isinstance(o,dict) and o.get("verdict") in ("APPROVED","REJECTED"): best=o
        i=t.find("{",e)
    except ValueError: i=t.find("{",i+1)
if not best: sys.exit(1)
print(json.dumps(best))'; }

# codex runs read-only inside the repo, so unlike the others it may check the diff against the files.
# Its answer is read from the last-message file: nothing echoed on the console can become the verdict.
run_codex() {
  codex exec --sandbox read-only --skip-git-repo-check -o "$RUN/codex.last" "$P

NOTE for this session only: you may read repository files to verify the diff (read-only, never modify anything)." </dev/null >&2 && cat "$RUN/codex.last"
}
run_claude() { claude -p "$P" ${OMEGA_AUDIT_MODEL:+--model "$OMEGA_AUDIT_MODEL"} --no-session-persistence --tools "" </dev/null; }

run_qwen() {
  qwen_blocked && { echo "qwen skipped: blocked for this session after: $(cat "$BLOCK")"; return $QWEN_SKIP; }
  local q; q=$(OMEGA_NOWRITE=1 python3 "$O/skills/fallback_manager.py") || return $QWEN_SKIP
  local url model
  url=$(printf '%s' "$q" | python3 -c 'import json,sys;q=json.load(sys.stdin)["qwen"];print(q["url"] if q else "")')
  [ -n "$url" ] || { echo "qwen skipped: not available"; return $QWEN_SKIP; }
  local max bytes ctx
  ctx=$(printf '%s' "$q" | python3 -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["context"] or 0)')
  max=$(printf '%s' "$q" | python3 -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["max_prompt_bytes"])')
  bytes=$(printf '%s' "$P" | wc -c | tr -d ' ')
  [ "$bytes" -le "$max" ] || { echo "qwen skipped: prompt $bytes bytes over budget $max"; return $QWEN_SKIP; }
  model=$(printf '%s' "$q" | python3 -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["model"])')
  echo " model=$model ctx=$ctx" > "$RUN/qwen.ctx"
  echo "[audit] qwen live context=$ctx budget=$max bytes, prompt=$bytes bytes" >&2
  ANTHROPIC_BASE_URL=$url ANTHROPIC_AUTH_TOKEN=local ANTHROPIC_API_KEY= CLAUDE_CODE_MAX_CONTEXT_TOKENS=$ctx qwen_run "${OMEGA_QWEN_TIMEOUT:-900}" claude -p "$P" --bare --model "$model" --no-session-persistence --tools "" </dev/null
}

qwen_history() {
  [ "$prov" = qwen ] && [ -f "$RUN/qwen.ctx" ] && [ "${RC:-0}" != $QWEN_BUSY ] && [ "${RC:-0}" != $QWEN_SKIP ] || return 0
  mkdir -p "$STATE_DIR" && echo "$(date +%FT%T)$(cat "$RUN/qwen.ctx") bytes=$BYTES secs=$((SECONDS-START)) $1" >> "$STATE_DIR/qwen.runs.log"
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
  ERR="$RUN/err"
  OUT=$(run_$prov 2>"$ERR"); RC=$?
  [ $prov = qwen ] && grep "^\[" "$ERR" >&2  # surface our own messages
  if [ $RC = 0 ] && V=$(printf '%s' "$OUT" | extract); then
    echo "$(date +%FT%T) audit it=$IT provider=$prov model=$([ $prov = claude ] && echo "${OMEGA_AUDIT_MODEL:-default}" || echo $prov) verdict=$(printf '%s' "$V" | python3 -c 'import json,sys;print(json.load(sys.stdin)["verdict"])') diff=$DIFF_HASH bytes=$BYTES secs=$((SECONDS-START))$([ $prov = qwen ] && sed "s/ model=[^ ]*//" "$RUN/qwen.ctx" 2>/dev/null)" >> .omega/ledger/DECISIONS.log
    qwen_history ok
    echo "$V"; exit 0
  fi
  # speed history of this machine, shared by all repos (only runs that really reached Qwen)
  qwen_history "failed exit=$RC"
  echo "[audit] $prov failed/exhausted, trying the next one" >&2
  echo "$(date +%FT%T) audit it=$IT provider=$prov FAILED: exit=$RC bytes=$BYTES secs=$((SECONDS-START)) $(printf '%s' "$OUT" | tail -c 200 | tr '\n' ' ') $(tail -c 200 "$ERR" 2>/dev/null | tr '\n' ' ')" >> .omega/ledger/DECISIONS.log
  if [ $prov = qwen ] && [ $RC != $QWEN_SKIP ] && [ $RC != $QWEN_BUSY ]; then
    qwen_block "audit exit=$RC (0 = no valid verdict)"
    echo "$(date +%FT%T) qwen blocked for the rest of the session (exit=$RC)" >> .omega/ledger/DECISIONS.log
  fi
done
reject "no provider produced a valid verdict" "retry later or ask the user"
