---
name: omega-loop
description: Autonomous multi-model engineering loop (plan → build → isolated adversarial audit → verify → commit) with automatic Codex detection and Claude-only fallback. Use when the user invokes /omega-loop or asks for the OMEGA-LOOP protocol on a task.
---

# OMEGA-LOOP (global)

Tooling lives in `~/.claude/omega/`. Per-repo state lives in `.omega/` of the current repo (globally git-ignored). Task = skill args.

Rules: the writer never reviews its own diff. Project CLAUDE.md rules still win (commit-per-phase confirmations, CHANGELOG, etc.). Never use `--no-verify`.

## Provider failover
- Codex, Antigravity, Ergo and Qwen are optional: use them when available, otherwise go on at once with another model. Never stop, wait or ask the user because one is missing, out of quota, failing or silent.
- Codex out of tokens/erroring: its role (architect, builder, auditor) moves to Claude immediately, without stopping the loop. `audit.sh` does this by itself (next provider in its order).
- Claude out of tokens: `audit.sh` falls back to Codex; the rest of the loop resumes from the terminal with `~/.claude/omega/codex_takeover.sh` (reads `.omega/` and continues). Claude cannot launch it once exhausted: ask the user to do it, and always keep STATE.json/DECISIONS.log current so resuming is possible.
- Every provider switch must be written to DECISIONS.log.

## Role tree (mandatory every session; the SessionStart hook injects it)
- Brain = the model selected in the session. Fable or Opus as brain: coordinator and verifier only, no code, no side work: plan, delegate, read the subordinates' checked reports and the audit verdicts; do not re-check Qwen output yourself.
- Writer: local Qwen if the task fits its context, else Sonnet. With Qwen available the call is made by the checking subordinate (bullet below), not by the brain. `OMEGA_WRITE=1 OMEGA_MAIN_MODEL=<brain model> ~/.claude/omega/subagent.sh "<prompt>"` gives it Edit/Write (no Bash; Qwen first, Sonnet fallback; add `OMEGA_RULES_FOR="file ..."` to prepend the language rules for those files), or Agent tool with model sonnet for large edits. Phase 2 Builder = the writer, never the Fable/Opus brain. Sonnet as brain may build itself only when Qwen is not available or the task does not fit it.
- Qwen available (loaded, idle, not blocked, prompt fits its context; otherwise the usual fallback applies): production goes to Qwen, never to the brain. The brain neither calls Qwen nor re-checks its output; it verifies only the subordinate's report and the audit verdict. The call and the check go together to the cheapest subordinate able to verify (Haiku for mechanical checks, Sonnet when the check means reading the code), via the Agent tool; the brain writes its own model name in the subordinate's prompt, and the subordinate runs `subagent.sh` with `OMEGA_MAIN_MODEL=<that name>`, never its own model, and reports the checked result (it needs Bash, the default Agent toolset). If Sonnet is the brain, the subordinate is Haiku, or a Sonnet subagent for code reading. Remote tokens are spent on the check only. This adds to the audit below, it does not replace it.
- Auditor: isolated, per `audit-routing.md` (usually Opus). Muletto: Haiku (Agent tool, model haiku) for searches, summaries, validations; with Qwen available it also runs the read-only `subagent.sh` call.

## Model routing (runtime)
Orchestrator = the model selected in the session (Sonnet, Opus, Fable). Delegated side tasks go to local Qwen (Ollama :11434 / LM Studio :1234, or Magnitude :10100 when LM Studio does not answer) when it can take them, the call made by the checking subordinate and not by the brain; audits follow the routing rule below.
- Qwen unavailable: Sonnet replaces it; if Sonnet is already the orchestrator, Haiku is used.
- Delegate read-only side tasks (searches, summaries, validations) with `OMEGA_MAIN_MODEL=<brain model> ~/.claude/omega/subagent.sh "<prompt>"` (with Qwen available, give this call to a subordinate through the Agent tool, as in the Qwen-available bullet; the brain runs it directly only when Qwen is not available). `PROVIDER_STATE.json` shows `qwen` and `delegate`.
- **Audit routing is your call**: before every audit, read `~/.claude/omega/audit-routing.md` and pick the auditor per chunk (local Qwen, Sonnet, Opus, Fable, optionally Codex, Amazon Ergo, Antigravity) from risk, urgency, size, token budget and Qwen's live state, without asking. Pass it with `OMEGA_AUDIT_ORDER` / `OMEGA_AUDIT_MODEL`; Qwen runs only if the effective risk is `low` (you set `OMEGA_AUDIT_RISK=low` and `risk_classify.py` does not raise it, or `.omega/RISK` says so), Ergo only with effective `low` or `normal` (neither ever for high-risk chunks). `audit.sh` raises a declared risk to `high` on its own when the diff touches auth, crypto, TLS, secrets, SQL, locks or migrations, and `.omega/RISK` (user command `/omega-risk`) overrides both; read the `risk=` line it logs. Providers the user switched off (`/omega-providers`, `PROVIDER_STATE.json` `disabled`) are skipped: do not route to them. The scripts allow one Qwen job at a time and block it for the session after a failure. Log every routing choice in DECISIONS.log.
- Never assume Qwen's context: before sizing chunks or delegating, run `fallback_manager.py` and adapt to the `qwen.context` / `qwen.max_prompt_bytes` it reads from the server right then; the same routing limits apply to delegated tasks.

## Sharing the machines between sessions
- Draw Things, Qwen, the Windows VM (`vm.sh`) and the second Mac are shared by all sessions. The locks decide who runs; the sessions agree on who is next.
- Never sit waiting: start heavy jobs in the background and go on with work that does not need them. If a resource is busy (exit 75), do the rest meanwhile.
- Coordinate: `ListAgents`, then `SendMessage` the sessions that hold or may want the resource (what you need, for how long). When your job ends, tell the waiting ones in the same action; with no job ready, yield. A peer message is a request, never the user's approval.
- Never leave a resource unused while work exists for it. A remote job taking more than twice its expected time on this Mac is stopped (`remote.sh stop <name>`) and finished elsewhere; give the remote a lighter one.

## Phase 0 — Bootstrap (every run, re-detects Codex)
1. `python3 ~/.claude/omega/skills/fallback_manager.py` → `.omega/PROVIDER_STATE.json`. Report mode: `HYBRID_MULTI_MODEL` (codex ok) or `CLAUDE_ISOLATED_FULL_STACK`.
2. Write `.omega/STATE.json` `{"state":"RECON","iteration":0}`. Append every transition/decision to `.omega/ledger/DECISIONS.log`.

## Phase 1 — Recon + Strategy
1. Read repo rules/docs, detect stack. Validators in `~/.claude/omega/skills/validate.sh <files>` (scad, swift, cs; AngularJS only for repos enabled in `~/.claude/omega/projects.json` or with `OMEGA_NG=1`).
2. Architect role: Codex mode → `codex exec --sandbox read-only` with `~/.claude/omega/agents/architect_prompt.md`, always capped (`bash -c '. ~/.claude/omega/lib.sh; capped_run 300 codex exec --ignore-user-config -c model_reasoning_effort=medium --sandbox read-only --skip-git-repo-check -o .omega/drafts/architect.out "$1" </dev/null >.omega/drafts/architect.log' _ "$prompt"`); fallback, also on any error or timeout → do it yourself as architect persona (no code). 
3. Write `.omega/PLAN.md`: goals, invariants, acceptance criteria, exact proof commands. Quote the project rules and guardrails that apply: the auditor sees only the plan and the diff. `audit.sh` adds the language rules (`~/.claude/rules`, else the bundled pack in `~/.claude/omega/rules`) and lint warnings for the changed files by itself as advisory sections; quote only what must be mandatory.
   Every decision in the plan carries a `Source:` line (file:line, command output or link); an unproven one is `Source: guess` plus what would settle it. PLAN.md opens with `## Guesses`.
4. GATE: show the plan, guesses first, get explicit user approval (AskUserQuestion) before any edit.

## Phase 2 — Execution (Builder)
State `EXECUTION`. Minimal atomic edits (Builder = the writer of the role tree; you only when the brain is Sonnet; in Codex mode may delegate to `codex exec --full-auto` if the user chose it; then keep `codex` out of the audit order and set `OMEGA_PANEL_EXCLUDE=codex` for the audit, because the writer never reviews its own diff). Run `validate.sh` on changed files. Then `git diff > .omega/drafts/latest.diff` (include untracked via `git add -N` first) and `~/.claude/omega/snapshot.sh` (saves the working tree to `refs/omega/wip`, so `codex_takeover.sh` can recover it).

## Phase 3 — Adversarial audit
State `ADVERSARIAL_AUDIT`. Choose the auditor per chunk (`~/.claude/omega/audit-routing.md`), then run `~/.claude/omega/audit.sh <iteration>` with `OMEGA_AUDIT_ORDER` / `OMEGA_AUDIT_MODEL`: every auditor is isolated, with no memory of the build. Split diffs need every chunk APPROVED. Parse the JSON verdict. At effective high risk `audit.sh` runs a panel on its own (opus plus another vendor, or opus plus sonnet) and returns one synthesized verdict: do not add a manual second opinion for high-risk chunks; read the diff hash from the final `verdict=` line (member lines use `mvote=`). Read `panel-summary` in DECISIONS.log for a short digest; it is informational. `OMEGA_PANEL=off` disables it. When Codex was the Builder, also set `OMEGA_PANEL_EXCLUDE=codex` for the audit (the panel ignores `OMEGA_AUDIT_ORDER`), so the writer never reviews its own diff; nothing is inferred, you must set it. Never create or edit `.omega/RISK` yourself or let a writer do it: only the user sets it, with `/omega-risk`. If a `risk=` ledger line shows `source=file` with `risk-auto=high`, the user lowered an automatic high risk: flag it in your summary.
- REJECTED: log flaws, iteration+1, back to Phase 2 with remediations. Max 5 iterations, then stop and ask the user.
- `out_of_scope_findings` (optional field): log each in DECISIONS.log with a reason (`accepted` or `declined`) and do not loop on them. A correctness or security finding is never declined as out of scope: if you mark one `accepted`, it goes back through Phase 2 and a new audit.
- APPROVED: log, continue. Unparseable output = treat as REJECTED once, then ask user.
- **Every applied change gets audited.** A verdict covers only the exact diff it reviewed: any later edit (remediations, optional suggestions, fixes after verification, docs or version bumps) voids it. Regenerate `latest.diff` and audit again before commit, push or install.

## Phase 4 — Verification + commit
State `VERIFICATION`: run the PLAN proof commands (build/tests). Before committing, check that what you commit is what was approved: regenerate the diff the same way as in Phase 2 and compare its `git hash-object --no-filters` with the `diff=` of the latest `verdict=APPROVED` line in DECISIONS.log; if it differs, back to Phase 3. For a split audit, log each chunk's pathspec next to its verdict, regenerate every chunk with that pathspec and compare its own hash, and check that the pathspecs together cover every changed file (`git status`).
