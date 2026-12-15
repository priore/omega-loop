#!/usr/bin/env bash
# audit.sh <iteration> — isolated review of .omega/drafts/latest.diff. Stdout = JSON verdict.
# Failover: tries providers in order; if one is exhausted/errors/returns no valid JSON, moves to the next.
# Order: codex qwen claude (if codex is available), otherwise qwen claude codex. Qwen = local Ollama/LM Studio, skipped if absent.
# If claude is exhausted, codex steps in.
# Overrides (routing rule: audit-routing.md next to this script): OMEGA_AUDIT_ORDER="claude" | "qwen claude" ...,
# OMEGA_AUDIT_MODEL=sonnet|opus|fable (claude provider), OMEGA_AUDIT_RISK=low (required to use Qwen: unset or any other value excludes it),
# OMEGA_QWEN_TIMEOUT=seconds (default 900). Opt-in providers, only when named in the order: ergo (Amazon Ergo straight
# from Bedrock, key in AWS_BEARER_TOKEN_BEDROCK, OMEGA_ERGO_REGION / OMEGA_ERGO_MODEL, needs OMEGA_AUDIT_RISK=low|normal) and antigravity
# (agy CLI, OMEGA_AGY_MODEL, OMEGA_AGY_TIMEOUT=seconds, default 900). OMEGA_ERGO_TIMEOUT=seconds (default 900) caps ergo. One Qwen job at a time on the machine; after a Qwen failure
# it is excluded for the rest of the session (OMEGA_QWEN_RETRY=1 lifts the block).
set -u
O="$(cd "$(dirname "$0")" && pwd)"; IT="${1:-1}"
. "$O/lib.sh"
reject() { echo "{\"verdict\":\"REJECTED\",\"critical_flaws\":[\"$1\"],\"required_remediations\":[\"$2\"],\"security_score\":0}"; exit 2; }
# nothing to review must never be approved
[ -s .omega/drafts/latest.diff ] || reject "no diff to review: .omega/drafts/latest.diff is missing or empty" "run from the repo root and write the diff first"
python3 "$O/skills/fallback_manager.py" >/dev/null
# the Bedrock key is for Ergo only: after detection it leaves the environment, so no other provider (Codex, Claude,
# Qwen, agy: agents or tools that a prompt injection in the diff could steer) can read it; run_ergo passes it back
ERGO_KEY=${AWS_BEARER_TOKEN_BEDROCK:-}; unset AWS_BEARER_TOKEN_BEDROCK
# private per-run files: the diff is read once, so the reviewed text and the logged hash cannot differ,
# and concurrent audits do not overwrite each other
RUN=$(mktemp -d "${TMPDIR:-/tmp}/omega-audit.XXXXXX") || reject "cannot create a temporary folder" "check TMPDIR"
trap 'rm -rf "$RUN"' EXIT
cp .omega/drafts/latest.diff "$RUN/diff" && [ -s "$RUN/diff" ] || reject "diff copy failed or empty" "regenerate .omega/drafts/latest.diff"
# secrets guard: never send a diff that touches a secrets file or carries a credential to an external provider
if grep -Eiq '^(diff --git|\+\+\+|---) .*([Ww]eb|[Aa]pp)\.config|^(diff --git|\+\+\+|---) .*(appsettings[^ ]*\.json|/\.env|\.p8|\.p12|\.pfx|\.pem|id_rsa|\.netrc|credentials)' "$RUN/diff" \
   || grep -Eiq '^[+-].*(password|passwd|pwd|secret|api[_-]?key|token)[^=:]{0,20}[=:] *["'"'"'][^"'"'"' ]{4,}' "$RUN/diff"; then
  reject "diff touches a secrets file or contains a credential: not sent to any provider" "remove or redact the secret from the diff, then rerun"
fi
DIFF_HASH=$(git hash-object --no-filters "$RUN/diff")
MODE=$(python3 -I -c 'import json;print(json.load(open(".omega/PROVIDER_STATE.json"))["mode"])')
[ "${OMEGA_FORCE_FALLBACK:-0}" = 1 ] && MODE=CLAUDE_ISOLATED_FULL_STACK
# advisory context from the diff alone: language rules for the changed files (user rules, else the pack) and lint
# warnings on the added lines; both are optional, any failure here just leaves the section out
CHANGED=$(python3 -I "$O/skills/lint_lazy.py" --files "$RUN/diff" 2>/dev/null)
RULES=$(printf '%s\n' "$CHANGED" | "$O/rules_for.sh" 2>/dev/null) || RULES=""
LINT=$(python3 -I "$O/skills/lint_lazy.py" "$RUN/diff" 2>/dev/null | head -n 40) || LINT=""
EXTRA=""
[ -n "$RULES" ] && EXTRA="$EXTRA
## LANGUAGE RULES (advisory)
$RULES
"
[ -n "$LINT" ] && EXTRA="$EXTRA
## LINT WARNINGS (advisory)
$LINT
"
P="$(cat "$O/agents/adversary_prompt.md")

iteration_round: $IT
$EXTRA
## PLAN
$(cat .omega/PLAN.md 2>/dev/null)

## DIFF
$(cat "$RUN/diff")"

# extracts the last JSON object with a valid verdict from the provider answer (stdout only: stderr may echo
# the prompt, and the diff in it can contain a verdict-looking object); exit 1 if none
extract() { python3 -I -c '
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

NOTE for this session only: you may read repository files to verify the diff (read-only, never modify anything). Never open or print secrets files (Web.config, .env, *.p8, *.pem, keys, credentials): skip them." </dev/null >&2 && cat "$RUN/codex.last"
}
# OMEGA_CALL=1 only here, after the secrets guard above: lets the user prompt-secrets hook skip the diff
run_claude() { OMEGA_CALL=1 claude -p "$P" ${OMEGA_AUDIT_MODEL:+--model "$OMEGA_AUDIT_MODEL"} --no-session-persistence --tools "" </dev/null; }

run_qwen() {
  qwen_blocked && { echo "qwen skipped: blocked for this session after: $(cat "$BLOCK")"; return $QWEN_SKIP; }
  local q; q=$(OMEGA_NOWRITE=1 python3 "$O/skills/fallback_manager.py") || return $QWEN_SKIP
  local url model
  url=$(printf '%s' "$q" | python3 -I -c 'import json,sys;q=json.load(sys.stdin)["qwen"];print(q["url"] if q else "")')
  [ -n "$url" ] || { echo "qwen skipped: not available"; return $QWEN_SKIP; }
  local max bytes ctx
  ctx=$(printf '%s' "$q" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["context"] or 0)')
  max=$(printf '%s' "$q" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["max_prompt_bytes"])')
  bytes=$(printf '%s' "$P" | wc -c | tr -d ' ')
  [ "$bytes" -le "$max" ] || { echo "qwen skipped: prompt $bytes bytes over budget $max"; return $QWEN_SKIP; }
  model=$(printf '%s' "$q" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["qwen"]["model"])')
  echo " model=$model ctx=$ctx" > "$RUN/qwen.ctx"
  echo "[audit] qwen live context=$ctx budget=$max bytes, prompt=$bytes bytes" >&2
  ANTHROPIC_BASE_URL=$url ANTHROPIC_AUTH_TOKEN=local ANTHROPIC_API_KEY= CLAUDE_CODE_MAX_CONTEXT_TOKENS=$ctx qwen_run "${OMEGA_QWEN_TIMEOUT:-900}" claude -p "$P" --bare --model "$model" --no-session-persistence --tools "" </dev/null
}

# Ergo: one Chat Completions call to Bedrock's OpenAI-compatible endpoint, text only (no tools), capped, so a
# stalled call moves the audit to the next provider. The prompt goes through a file, never the command line (size
# limit); the key comes from the environment, and no redirect is followed, so it only reaches the Bedrock URL.
# Every python3 in these scripts runs with -I: the audited repository is the working directory, and a json.py
# planted there must not replace the standard library (Bedrock key, verdict parsing).
# Ergo always reasons and needs at least 8192 output tokens (AWS model card).
ERGO_PY='import http.client,json,os,re,sys,urllib.request
url, model, pf = sys.argv[1:4]
# the key goes only to Bedrock: the URL from PROVIDER_STATE.json is checked again here (a local http seam only for tests)
test = os.environ.get("OMEGA_ERGO_TEST_ENDPOINT") == "1" and re.fullmatch(r"http://127\.0\.0\.1:[0-9]+/openai/v1", url)
if not (test or re.fullmatch(r"https://bedrock-runtime\.[a-z0-9-]+\.amazonaws\.com/openai/v1", url)): sys.exit("ergo: refused endpoint " + url[:80])
if not re.fullmatch(r"[A-Za-z0-9._:/-]+", model): sys.exit("ergo: refused model name")
k = os.environ.get("AWS_BEARER_TOKEN_BEDROCK", "")
# a key with control characters would make http.client quote it in its error message, which reaches the ledger
if not re.fullmatch(r"[\x21-\x7e]+", k): sys.exit("ergo: invalid AWS_BEARER_TOKEN_BEDROCK format")
def fail(msg): sys.exit(msg.replace(k, "<redacted>")[:300])  # the exact key string is redacted, then the text is cut
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a): return None
# env proxies only for https, where the header stays inside the TLS tunnel
handlers = [NoRedirect] + ([urllib.request.ProxyHandler({})] if test else [])
try:
    body = json.dumps({"model": model, "messages": [{"role": "user", "content": open(pf, encoding="utf-8", errors="replace").read()}],
                       "max_completion_tokens": 16384, "reasoning_effort": "medium"}).encode()
    req = urllib.request.Request(url + "/chat/completions", body, {"Content-Type": "application/json",
                                 "Authorization": "Bearer " + k})
    with urllib.request.build_opener(*handlers).open(req, timeout=900) as r: d = json.load(r)
    ch = d["choices"][0]; c = ch["message"]["content"]
# an HTTP error logs only its code and reason, never the body (it could echo part of the request)
except urllib.error.HTTPError as e: fail("ergo HTTP %d: %s" % (e.code, e.reason))
except (OSError, ValueError, KeyError, IndexError, TypeError, http.client.HTTPException) as e: fail("ergo: %s: %s" % (type(e).__name__, e))
# a cut-off answer (finish_reason length) is not a verdict
if ch.get("finish_reason") != "stop" or not isinstance(c, str): fail("ergo: incomplete answer (finish_reason=%s)" % ch.get("finish_reason"))
print(c)'
run_ergo() {
  local url model extra
  read -r url model extra <<<"$ERGO"  # resolved once in the provider loop: the ledger names the same model
  [ -z "$extra" ] || { echo "ergo: malformed PROVIDER_STATE.json entry" >&2; return 1; }
  [ -n "$ERGO_KEY" ] || { echo "ergo: AWS_BEARER_TOKEN_BEDROCK not set" >&2; return 1; }
  printf '%s' "$P" > "$RUN/ergo.prompt" || return 1
  AWS_BEARER_TOKEN_BEDROCK=$ERGO_KEY capped_run "${OMEGA_ERGO_TIMEOUT:-900}" python3 -I -c "$ERGO_PY" "$url" "$model" "$RUN/ergo.prompt" </dev/null >"$RUN/ergo.out" || return
  cat "$RUN/ergo.out"
}

# agy is an agent that may edit its workspace in headless mode and is known to hang (upstream issue #318):
# it runs in an empty private folder under a hard cap, and its answer is discarded if the repo changed anyway.
# The check covers the whole git dir except the object store (HEAD and its branch, refs, index, config, hooks,
# info/, objects/info, submodule git dirs), every tracked and untracked file, submodule work trees, and the OMEGA
# files the verdict depends on. Other git-ignored paths (build output, dependencies) are out of scope. It runs no
# git command that could execute code planted in the repo (no status or diff: filters, external diff, textconv;
# fsmonitor off), reads every path with lstat (a symlink is recorded by its target name, a FIFO or device by its
# type, never opened) and is capped: a check that fails or times out counts as a change.
REPO_STATE_PY='import hashlib,os,stat,subprocess,sys
out = hashlib.sha256()
def git(cwd, *a): return subprocess.run(["git","-c","core.fsmonitor=false",*a],cwd=cwd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,stdin=subprocess.DEVNULL).stdout
def h(p):
    try: s = os.lstat(p)
    except OSError as e: return b"missing:%d" % e.errno
    if stat.S_ISLNK(s.st_mode): return b"link:" + os.readlink(p)
    if not stat.S_ISREG(s.st_mode): return b"type:%o" % stat.S_IFMT(s.st_mode)
    try: f = os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb")
    except OSError as e: return b"unreadable:%d" % e.errno
    x = hashlib.sha256()
    with f:
        for c in iter(lambda: f.read(1 << 20), b""): x.update(c)
    return x.hexdigest().encode()
def tree(r, paths):
    paths.add(r)
    for d, dirs, files in os.walk(r):  # does not follow symlinks
        if os.path.basename(d) == b"objects": dirs[:] = [n for n in dirs if n == b"info"]; files = []  # object store: too large, immutable
        paths.update(os.path.join(d, n) for n in dirs + files)
def state(w, seen):
    w = os.path.realpath(w)
    if w in seen: return
    seen.add(w); out.update(b"repo " + w + b"\n")
    for a in (("rev-parse","HEAD"),("for-each-ref",),("ls-files","-s")): out.update(git(w, *a))
    paths = set(os.path.join(w, p) for p in filter(None, git(w,"ls-files","-z","-c","-o","--exclude-standard").split(b"\0")))
    for g in ("--git-common-dir", "--git-dir"):
        tree(os.path.join(w, git(w, "rev-parse", g).strip()), paths)
    for p in sorted(paths): out.update(p + b"\0" + h(p) + b"\n")
    for line in git(w, "ls-files", "-s", "-z").split(b"\0"):  # submodules: their own work tree and HEAD
        if line.startswith(b"160000 "):
            sub = os.path.join(w, line.split(b"\t", 1)[1])
            if os.path.exists(os.path.join(sub, b".git")): state(sub, seen)
paths = set(); tree(b".omega", paths)
for p in sorted(paths): out.update(p + b"\0" + h(p) + b"\n")
state(os.getcwd().encode(), set())
print(out.hexdigest())'
repo_state() { capped_run 300 python3 -I -c "$REPO_STATE_PY" </dev/null >"$RUN/state" && cat "$RUN/state"; }
run_antigravity() {
  local t="${OMEGA_AGY_TIMEOUT:-900}" before after rc
  [[ "$t" =~ ^[1-9][0-9]{0,5}$ ]] || t=900
  # outside a work tree the change check would compare two empty states: fail closed
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "antigravity skipped: not inside a git work tree" >&2; return 1; }
  mkdir "$RUN/agy" || return 1
  before=$(repo_state) || { echo "antigravity skipped: repository state check failed" >&2; return 1; }
  (cd "$RUN/agy" && capped_run "$t" agy -p "$P" --output-format json --print-timeout "${t}s" ${OMEGA_AGY_MODEL:+--model "$OMEGA_AGY_MODEL"} </dev/null >"$RUN/agy.out")
  rc=$?
  # written to the ledger here too: if the audit was told to stop meanwhile, its own failure line is never written
  after=$(repo_state) && [ "$after" = "$before" ] || { echo "antigravity changed the repository: answer discarded" >&2
    echo "$(date +%FT%T) audit it=$IT antigravity changed the repository during the run: answer discarded, inspect the work tree" >> .omega/ledger/DECISIONS.log; return 1; }
  [ $rc = 0 ] || { echo "antigravity exit=$rc" >&2; return $rc; }
  python3 -I -c 'import json,sys
d=json.loads(sys.stdin.read() or "{}")
if d.get("status")!="SUCCESS": sys.exit(1)
print(d.get("response",""))' < "$RUN/agy.out"
}

qwen_history() {
  [ "$prov" = qwen ] && [ -f "$RUN/qwen.ctx" ] && [ "${RC:-0}" != $QWEN_BUSY ] && [ "${RC:-0}" != $QWEN_SKIP ] || return 0
  mkdir -p "$STATE_DIR" && echo "$(date +%FT%T)$(cat "$RUN/qwen.ctx") bytes=$BYTES secs=$((SECONDS-START)) $1" >> "$STATE_DIR/qwen.runs.log"
}

if [ "$MODE" = HYBRID_MULTI_MODEL ]; then ORDER="codex qwen claude"; else ORDER="qwen claude codex"; fi
ORDER=${OMEGA_AUDIT_ORDER:-$ORDER}
BYTES=$(printf '%s' "$P" | wc -c | tr -d ' ')
for prov in $ORDER; do
  case "$prov" in codex|qwen|claude|ergo|antigravity) ;; *) echo "[audit] unknown provider '$prov', ignored" >&2; continue ;; esac
  [ "$prov" = qwen ] && [ "${OMEGA_AUDIT_RISK:-}" != low ] && { echo "[audit] qwen excluded: chunk not declared OMEGA_AUDIT_RISK=low" >&2
    echo "$(date +%FT%T) audit it=$IT qwen excluded: chunk not declared OMEGA_AUDIT_RISK=low" >> .omega/ledger/DECISIONS.log; continue; }
  provider_disabled "$prov" && { echo "[audit] $prov disabled by the user (providers.json / OMEGA_DISABLED)" >&2
    echo "$(date +%FT%T) audit it=$IT $prov skipped: disabled by the user" >> .omega/ledger/DECISIONS.log; continue; }
  # Ergo is weaker than Sonnet on long, intricate work in public tests: never the reviewer of a high-risk chunk
  [ "$prov" = ergo ] && case "${OMEGA_AUDIT_RISK:-}" in low|normal) false ;; *) true ;; esac && { echo "[audit] ergo excluded: chunk not declared OMEGA_AUDIT_RISK=low or normal" >&2
    echo "$(date +%FT%T) audit it=$IT ergo excluded: chunk not declared OMEGA_AUDIT_RISK=low or normal" >> .omega/ledger/DECISIONS.log; continue; }
  [ "$prov" = ergo ] && { ERGO=$(python3 -I -c 'import json,re
e=json.load(open(".omega/PROVIDER_STATE.json")).get("ergo")
# both fields go to a shell read and the ledger: a tampered state file yields nothing
ok=isinstance(e,dict) and all(isinstance(e.get(f),str) and re.fullmatch(r"[A-Za-z0-9._:/-]+",e[f]) for f in ("url","model"))
print(e["url"],e["model"]) if ok else None' 2>/dev/null); [ -n "$ERGO" ] || { echo "[audit] ergo skipped: not configured (AWS_BEARER_TOKEN_BEDROCK not set) or invalid state entry" >&2; continue; }; }
  [ "$prov" = codex ] && ! command -v codex >/dev/null && continue
  # the model name reaches the command line and the ledger: plain model-id characters only
  [ "$prov" = antigravity ] && [ -n "${OMEGA_AGY_MODEL:-}" ] && ! [[ "$OMEGA_AGY_MODEL" =~ ^[A-Za-z0-9._:/-]+$ ]] && { echo "[audit] antigravity skipped: invalid OMEGA_AGY_MODEL" >&2
    echo "$(date +%FT%T) audit it=$IT antigravity skipped: invalid OMEGA_AGY_MODEL" >> .omega/ledger/DECISIONS.log; continue; }
  [ "$prov" = antigravity ] && ! command -v agy >/dev/null && { echo "[audit] antigravity skipped: agy not found" >&2; continue; }
  echo "[audit] provider=$prov" >&2
  START=$SECONDS
  ERR="$RUN/err"
  OUT=$(run_$prov 2>"$ERR"); RC=$?
  [ $prov = qwen ] && grep "^\[" "$ERR" >&2  # surface our own messages
  if [ $RC = 0 ] && V=$(printf '%s' "$OUT" | extract); then
    # bash 3.2 (macOS) misparses a case statement inside $(...): resolve the model name first
    case $prov in
      claude) M="${OMEGA_AUDIT_MODEL:-default}" ;;
      ergo) M=$(echo "$ERGO" | cut -d" " -f2) ;;
      antigravity) M="${OMEGA_AGY_MODEL:-default}" ;;
      *) M=$prov ;;
    esac
    echo "$(date +%FT%T) audit it=$IT provider=$prov model=$M verdict=$(printf '%s' "$V" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["verdict"])') diff=$DIFF_HASH bytes=$BYTES secs=$((SECONDS-START))$([ $prov = qwen ] && sed "s/ model=[^ ]*//" "$RUN/qwen.ctx" 2>/dev/null)" >> .omega/ledger/DECISIONS.log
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
