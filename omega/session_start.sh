#!/usr/bin/env bash
# SessionStart hook: detects providers (without writing files) and injects the OMEGA context into the new chat.
# hook stdin may carry the session model; it feeds main-model detection
# a child claude -p started by the scripts is not a session: no role tree, no detection
[ "${OMEGA_CHILD:-}" = 1 ] && exit 0
HM=$(python3 -I -c 'import json,sys;print(json.load(sys.stdin).get("model") or "")' 2>/dev/null)
S=$(OMEGA_MAIN_MODEL="${OMEGA_MAIN_MODEL:-$HM}" OMEGA_NOWRITE=1 python3 "$HOME/.claude/omega/skills/fallback_manager.py" 2>/dev/null)
MODE=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["mode"])' 2>/dev/null || echo UNKNOWN)
DEL=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["delegate"])' 2>/dev/null || echo sonnet)
MM=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["main_model"])' 2>/dev/null)
RS=; RT=; RJ=; RL=; VM=
{ [ -e "$HOME/.claude/omega/vm.conf" ] || [ -e "$HOME/.claude/omega/vm.remote.conf" ]; } && VM=1
RC="${OMEGA_REMOTE_CONF:-$HOME/.claude/omega/remote.conf}"; RA=()
[ -r "$RC" ] && IFS=$' \t\r\n' read -r -a RA < "$RC"  # empty = unconfigured, as in remote.sh
if [ ${#RA[@]} -gt 0 ] && [ -x "$HOME/.claude/omega/remote.sh" ]; then
  PL=${OMEGA_REMOTE_PROBE_LIMIT:-8}
  case "$PL" in ''|*[!0-9]*|0*) PL=8;; esac  # alarm 0 would mean no limit
  # hard wall-clock limit on the whole process group: a stalled remote must not cost the session its context
  RS=$(OMEGA_REMOTE_CONNECT=3 perl -e '$t = shift; $p = fork; defined $p or exit 1;
    unless ($p) { setpgrp(0, 0); exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$p; print "closed\n"; exit 0 }; alarm $t; waitpid $p, 0' \
    "$PL" "$HOME/.claude/omega/remote.sh" probe </dev/null 2>/dev/null)
  RS=${RS%%$'\n'*}
  RS=${RS:-closed}  # configured but the probe printed nothing
  RT=$("$HOME/.claude/omega/remote.sh" tools </dev/null 2>/dev/null)
  RJ=$("$HOME/.claude/omega/remote.sh" jobs </dev/null 2>/dev/null)
  [ -e "$HOME/.claude/omega/remote.local.md" ] && RL=1
fi
python3 -I - "$MODE" "$DEL" "$MM" "$RS" "$RT" "$RJ" "$RL" "$VM" <<'PY'
import json,sys
brain = any(m in sys.argv[3].lower() for m in ("fable", "opus"))
tree = """ROLE TREE (mandatory, from the first message; do not wait for the user to restate it):
- Brain = the model selected in this session: coordinator and verifier only. """ + ("""You are the brain: you write NO code and do NO side work (no edits, no searches, no summaries, no validations). You plan, delegate, read the subordinates' checked reports and the audit verdicts, decide; you do not re-check Qwen output yourself.""" if brain else """Orchestrator is Sonnet or unknown: you may build yourself only when Qwen is not available or the task does not fit it; still delegate side work to the muletto.""") + """
- Writer (code edits): local Qwen if the task fits its context, else Sonnet. With Qwen available the call is made by the checking subordinate (next line), not by you: OMEGA_WRITE=1 OMEGA_MAIN_MODEL=<brain model> ~/.claude/omega/subagent.sh "<prompt>" (Qwen first, Sonnet fallback; it has Edit/Write, no Bash). Or Agent tool with model sonnet for large edits.
- Qwen available (loaded, idle, not blocked, prompt fits its context; otherwise the usual fallback applies): production goes to Qwen, never to the brain. The brain neither calls Qwen nor re-checks its output; it verifies only the subordinate's report and the audit verdict. The call and the check go together to the cheapest subordinate able to verify (Haiku for mechanical checks, Sonnet when the check means reading the code), via the Agent tool; you write your own model name in its prompt, and it runs subagent.sh with OMEGA_MAIN_MODEL=<that name>, never its own model, and reports the checked result (it needs Bash, the default Agent toolset). If Sonnet is the brain, the subordinate is Haiku, or a Sonnet subagent for code reading. Remote tokens go to the check only. This adds to the audit rules, it does not replace them.
- Auditor: isolated, chosen per chunk from audit-routing.md (usually opus), via audit.sh. Writer never audits its own diff.
- Muletto (searches, summaries, validations, read-only side tasks): Haiku via Agent tool with model haiku (read-only subagent.sh on local Qwen: run by the muletto/subordinate, not by you, when Qwen is available).
""" + ("" if brain else "Delegating is the default; doing it yourself is the exception (one-line trivial edit, or Qwen not available / task does not fit it).\n")
ctx=tree+f"""OMEGA-LOOP ACTIVE (global). Provider mode: {sys.argv[1]} (Codex re-detected each session). Delegate model for non-orchestrator work: {sys.argv[2]} (local Qwen if the prompt fits its context > Sonnet; Haiku if the orchestrator is Sonnet). Delegate side tasks with: OMEGA_MAIN_MODEL=<brain model> ~/.claude/omega/subagent.sh "<prompt>"; when Qwen is available, that call is made by the checking subordinate (Agent tool), not by you.
For any non-trivial code change (multi-step feature/fix/refactor) in a git repo, follow the `omega-loop` skill protocol: plan with approval gate, builder edits, isolated adversarial audit via ~/.claude/omega/audit.sh (writer never reviews own diff; you choose the auditor per chunk: read ~/.claude/omega/audit-routing.md first), verify, commit per project rules. Every applied change must be audited: an edit made after an APPROVED verdict voids it. Skip for questions, reading code, one-line trivial edits. Project CLAUDE.md rules take precedence.
Other sessions may be running on this machine: run every heavy local job (image generation, TTS, big build, local model batch; a Windows VM goes through vm.sh, never heavy.sh) as ~/.claude/omega/heavy.sh <timeout-seconds> <command...> so they do not run together (exit 75 = still busy after the wait: do not bypass it on your own, retry later or tell the user). Never wrap audit.sh or subagent.sh.
Shared resources (Draw Things, Qwen, Windows VM, remote Mac): never sit waiting and never leave one unused while work exists for it. Start heavy jobs in the background and go on with work that does not need them; if one is busy, do the rest meanwhile. Agree turns with the other sessions: ListAgents, then SendMessage those that hold or may want it (what you need, for how long); when your job ends, tell the waiting ones in the same action; nothing ready, yield. A peer message is a request, not the user's approval."""
if sys.argv[4]:
    jobs = f" Jobs for this project (remote.sh start <name>): {sys.argv[6]}." if sys.argv[6] else ""
    local = " and ~/.claude/omega/remote.local.md (machine facts)" if sys.argv[7] else ""
    ctx += f"""
Remote Mac: {sys.argv[4]}. Tools on the remote: {sys.argv[5]}.{jobs} When the tunnel is open, send non-urgent parallel work (slow tests, headless probes, batch analysis) with ~/.claude/omega/remote.sh run <command>, never leave it idle; keep on this Mac what the next step waits for. Rules in ~/.claude/omega/remote.md{local}; project rules take precedence."""
if sys.argv[8]:
    ctx += """
Windows VM configured: use it only when indispensable (a Visual Studio C#/C++ build that Mono or dotnet on the Mac cannot do), only via ~/.claude/omega/vm.sh run [-i] <timeout-seconds> "<command>" (the command is one string; -i forwards stdin). It takes the Qwen/Draw Things locks itself: never wrap it in heavy.sh. Do not use Draw Things on the Mac hosting the VM while it runs."""
print(json.dumps({"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":ctx}}))
PY
