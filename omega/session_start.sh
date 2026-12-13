#!/usr/bin/env bash
# SessionStart hook: detects providers (without writing files) and injects the OMEGA context into the new chat.
# hook stdin may carry the session model; it feeds main-model detection
HM=$(python3 -I -c 'import json,sys;print(json.load(sys.stdin).get("model") or "")' 2>/dev/null)
S=$(OMEGA_MAIN_MODEL="${OMEGA_MAIN_MODEL:-$HM}" OMEGA_NOWRITE=1 python3 "$HOME/.claude/omega/skills/fallback_manager.py" 2>/dev/null)
MODE=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["mode"])' 2>/dev/null || echo UNKNOWN)
DEL=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["delegate"])' 2>/dev/null || echo sonnet)
MM=$(printf '%s' "$S" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["main_model"])' 2>/dev/null)
python3 -I - "$MODE" "$DEL" "$MM" <<'PY'
import json,sys
brain = any(m in sys.argv[3].lower() for m in ("fable", "opus"))
tree = """ROLE TREE (mandatory, from the first message; do not wait for the user to restate it):
- Brain = the model selected in this session: coordinator and verifier only. """ + ("""You are the brain: you write NO code and do NO side work (no edits, no searches, no summaries, no validations). You plan, delegate, read results, verify, decide.""" if brain else """Orchestrator is Sonnet or unknown: you may build yourself; still delegate side work to the muletto.""") + """
- Writer (code edits): local Qwen if the task fits its context, else Sonnet: OMEGA_WRITE=1 OMEGA_MAIN_MODEL=<your model> ~/.claude/omega/subagent.sh "<prompt>" (Qwen first, Sonnet fallback; it has Edit/Write, no Bash). Or Agent tool with model sonnet for large edits.
- Auditor: isolated, chosen per chunk from audit-routing.md (usually opus), via audit.sh. Writer never audits its own diff.
- Muletto (searches, summaries, validations, read-only side tasks): Haiku via Agent tool with model haiku (subagent.sh without OMEGA_WRITE is the read-only alternative on local Qwen).
""" + ("" if brain else "Delegating is the default; doing it yourself is the exception (one-line trivial edit).\n")
ctx=tree+f"""OMEGA-LOOP ACTIVE (global). Provider mode: {sys.argv[1]} (Codex re-detected each session). Delegate model for non-orchestrator work: {sys.argv[2]} (local Qwen if the prompt fits its context > Sonnet; Haiku if the orchestrator is Sonnet). Delegate side tasks with: OMEGA_MAIN_MODEL=<your model> ~/.claude/omega/subagent.sh "<prompt>".
For any non-trivial code change (multi-step feature/fix/refactor) in a git repo, follow the `omega-loop` skill protocol: plan with approval gate, builder edits, isolated adversarial audit via ~/.claude/omega/audit.sh (writer never reviews own diff; you choose the auditor per chunk: read ~/.claude/omega/audit-routing.md first), verify, commit per project rules. Every applied change must be audited: an edit made after an APPROVED verdict voids it. Skip for questions, reading code, one-line trivial edits. Project CLAUDE.md rules take precedence.
Other sessions may be running on this machine: run every heavy local job (image generation, TTS, VM boot, big build, local model batch) as ~/.claude/omega/heavy.sh <timeout-seconds> <command...> so they do not run together (exit 75 = still busy after the wait: do not bypass it on your own, retry later or tell the user). Never wrap audit.sh or subagent.sh."""
print(json.dumps({"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":ctx}}))
PY
