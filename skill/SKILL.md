---
name: omega-loop
description: Autonomous multi-model engineering loop (plan → build → isolated adversarial audit → verify → commit) with automatic Codex detection and Claude-only fallback. Use when the user invokes /omega-loop or asks for the OMEGA-LOOP protocol on a task.
---

# OMEGA-LOOP (global)

Tooling lives in `~/.claude/omega/`. Per-repo state lives in `.omega/` of the current repo (globally git-ignored). Task = skill args.

Rules: the writer never reviews its own diff. Project CLAUDE.md rules still win (commit-per-phase confirmations, CHANGELOG, etc.). Never use `--no-verify`.

## Provider failover
- Codex out of tokens/erroring: its role (architect, builder, auditor) moves to Claude immediately, without stopping the loop. `audit.sh` does this by itself (codex → claude).
- Claude out of tokens: `audit.sh` falls back to Codex; the rest of the loop resumes from the terminal with `~/.claude/omega/codex_takeover.sh` (reads `.omega/` and continues). Claude cannot launch it once exhausted: ask the user to do it, and always keep STATE.json/DECISIONS.log current so resuming is possible.
- Every provider switch must be written to DECISIONS.log.

## Model routing (runtime)
Orchestrator = the model selected in the session (Sonnet, Opus, Fable). Everything else goes to local Qwen (Ollama :11434 / LM Studio :1234) when available.
- Qwen unavailable: Sonnet replaces it; if Sonnet is already the orchestrator, Haiku is used.
- Delegate read-only side tasks (searches, summaries, validations) with `OMEGA_MAIN_MODEL=<your model> ~/.claude/omega/subagent.sh "<prompt>"` instead of the Agent tool. `PROVIDER_STATE.json` shows `qwen` and `delegate`.
- **Audit routing is your call**: before every audit, read `~/.claude/omega/audit-routing.md` and pick the auditor per chunk (local Qwen, Sonnet, Opus, Fable, optionally Codex) from risk, urgency, size, token budget and Qwen's live state, without asking. Pass it with `OMEGA_AUDIT_ORDER` / `OMEGA_AUDIT_MODEL`; Qwen runs only if you also set `OMEGA_AUDIT_RISK=low` (never for high-risk chunks). Log every routing choice in DECISIONS.log.
- Qwen's context budget (`qwen.max_prompt_bytes` in `PROVIDER_STATE.json`) is read live; the same routing limits apply to delegated tasks.

## Phase 0 — Bootstrap (every run, re-detects Codex)
1. `python3 ~/.claude/omega/skills/fallback_manager.py` → `.omega/PROVIDER_STATE.json`. Report mode: `HYBRID_MULTI_MODEL` (codex ok) or `CLAUDE_ISOLATED_FULL_STACK`.
2. Write `.omega/STATE.json` `{"state":"RECON","iteration":0}`. Append every transition/decision to `.omega/ledger/DECISIONS.log`.

## Phase 1 — Recon + Strategy
1. Read repo rules/docs, detect stack. Validators in `~/.claude/omega/skills/validate.sh <files>` (scad, swift, cs; AngularJS only with `OMEGA_NG=1`).
2. Architect role: Codex mode → `codex exec --sandbox read-only` with `~/.claude/omega/agents/architect_prompt.md`; fallback → do it yourself as architect persona (no code). 
3. Write `.omega/PLAN.md`: goals, invariants, acceptance criteria, exact proof commands.
4. GATE: show the plan, get explicit user approval (AskUserQuestion) before any edit.

## Phase 2 — Execution (Builder)
State `EXECUTION`. Minimal atomic edits (Builder = you; in Codex mode may delegate to `codex exec --full-auto` if the user chose it). Run `validate.sh` on changed files. Then `git diff > .omega/drafts/latest.diff` (include untracked via `git add -N` first).

## Phase 3 — Adversarial audit
State `ADVERSARIAL_AUDIT`. Choose the auditor per chunk (`~/.claude/omega/audit-routing.md`), then run `~/.claude/omega/audit.sh <iteration>` with `OMEGA_AUDIT_ORDER` / `OMEGA_AUDIT_MODEL`: every auditor is isolated, with no memory of the build. Split diffs need every chunk APPROVED. Parse the JSON verdict.
- REJECTED: log flaws, iteration+1, back to Phase 2 with remediations. Max 5 iterations, then stop and ask the user.
- APPROVED: log, continue. Unparseable output = treat as REJECTED once, then ask user.

## Phase 4 — Verification + commit
State `VERIFICATION`: run the PLAN proof commands (build/tests). If green: write `.omega/SUMMARY.md`, state `COMMITTED`, commit following the project's commit rules (ask first if project requires it).
