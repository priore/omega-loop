# Changelog

All notable changes to OMEGA-LOOP. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/).

## [1.9.0] - 2026-12-17

### Added

- **Draw Things and Qwen never run together.** `qwen_run` (`lib.sh`) refuses to start Qwen while Draw Things is busy. Exit 75, like any busy case.
  - Busy means a client connected on port 7860, or more than 5% CPU over a 1 s sample.
  - Draw Things not running counts as not busy.
  - Limit: an idle Draw Things left open is not seen as busy; if it holds RAM, Qwen waits on the memory check.
- **Idle models freed on demand.** When memory is short and LM Studio keeps idle models loaded, `heavy.sh` runs `lms unload --all` before giving up.
  - One process takes the machine lock, reads `lms ps --json` and unloads while still holding it, so no Qwen job can start in between.
  - Nothing is unloaded if the lock is held, a model is generating, or `lms ps` cannot be read.
  - Bounded: `lms ps` 40 s, `lms unload` 120 s. A hung `lms` is killed and the lock released.

### Changed

- **README:** Draw Things does not keep its API server setting across restarts.
  - Checked in its config database and preferences: no such key.
  - Switch it on again after each launch.
- **`test_routing.py`:** a fake `pgrep` keeps the real Draw Things from deciding the tests; new cases for Draw Things busy and not running.

## [1.8.0] - 2026-12-15

### Added

- **Language rules for the auditor.** `audit.sh` appends a `## LANGUAGE RULES (advisory)` section chosen from the extensions in the diff.
  - Selection is done by `rules_for.sh`, from the frontmatter `paths:` globs.
  - Sources: the bundled pack `omega/rules/` (C#, Swift, JavaScript/TypeScript) plus the user's `~/.claude/rules/*.md`. A user file replaces the pack file of the same name.
  - Size is capped by `OMEGA_RULES_MAX` (default 6000 bytes).
  - Before, only Claude loaded CLAUDE.md and no isolated auditor saw any path-scoped rule.
- **Lint warnings.** `skills/lint_lazy.py` adds a `## LINT WARNINGS (advisory)` section from the added lines.
  - Detects empty `catch {}`, suppressed warnings, disabled tests and `--no-verify`.
  - Docs are skipped. It never fails the audit.
- **Rules for the writer.** `OMEGA_RULES_FOR="file ..."` with `OMEGA_WRITE=1`: `subagent.sh` prepends the language rules to the writer prompt (a `--bare` Qwen writer loads none).

### Changed

- `adversary_prompt.md`: the new sections are advisory. REJECT for them only when the PLAN marks the rule mandatory, or the defect is about correctness or security.
- `architect_prompt.md`: no unproven claims about existing code.

## [1.7.2] - 2026-12-13

### Changed

- Changelog: comparison links for 1.7.x; no code change.
- Checked before release:
  - syntax of every script;
  - `test_routing.py` (repo and installed copy);
  - the prompt-secrets hook (blocks without `OMEGA_CALL`, skips with `OMEGA_CALL=1`, blocks with `OMEGA_CALL=0`);
  - role tree text per model (brain for Fable and Opus only);
  - `audit.sh` rejecting a diff with a credential before any provider;
  - `OMEGA_WRITE=1` creating a file while the default stays read-only.

## [1.7.1] - 2026-12-13

### Fixed

- `audit.sh` runs its `claude` provider with `OMEGA_CALL=1`.
  - A UserPromptSubmit hook that blocks secret-looking prompts may skip them only when the value is exactly `1` (manual step outside the repo).
  - `subagent.sh` is unchanged. `audit.sh` still runs its own secrets guard.
  - Before, a diff with a line like `API_KEY= CLAUDE_CODE_MAX_CONTEXT_TOKENS` made every `claude` audit fail.

## [1.7.0] - 2026-12-13

### Added

- **Role tree** injected by the SessionStart hook in every session. Before, new chats never got it and it had to be retyped.
  - Fable or Opus as brain only coordinate and verify (no code, no side work).
  - The writer is Qwen or Sonnet; the auditor is isolated; Haiku is the muletto.
- `OMEGA_WRITE=1` for `subagent.sh`: writer mode with Edit/Write (no Bash), Qwen first, Sonnet fallback (never Haiku).

## [1.6.1] - 2026-12-07

### Fixed

- The self-check run from the installed copy (`~/.claude/omega/skills/test_routing.py`) no longer crashes looking for `install.sh`.
- `heavy.sh` no longer applies the local Qwen server probes: a session running on a local Ollama or LM Studio could count itself as busy and always give up with 75.

### Changed

- README and script notes: exit codes of `heavy.sh`, chats opened before the install, loaded models and open apps still use memory.

## [1.6.0] - 2026-12-07

### Added

- **`heavy.sh <timeout-seconds> <command...>`**: heavy local jobs (image generation, TTS, VM boot, big builds) share the machine-wide Qwen lock across all projects and sessions.
  - It waits for its turn up to `OMEGA_HEAVY_WAIT` seconds (default 900), then exits 75.
  - New sessions are told to use it.
- **Memory check** before any locked job: macOS memory pressure above normal, or less than `OMEGA_MIN_FREE_PCT` percent free (default 10, 0 = off), counts as busy. Audits and delegated tasks then go remote without blocking Qwen.

## [1.5.0] - 2026-12-03

### Added

- **`ergo` auditor**: Amazon Ergo 1.0 called directly on Bedrock's OpenAI-compatible endpoint, with the Bedrock API key in `AWS_BEARER_TOKEN_BEDROCK` (`OMEGA_ERGO_REGION`, `OMEGA_ERGO_MODEL`, capped at `OMEGA_ERGO_TIMEOUT`, default 900 s). No proxy or extra tool.
  - Available when the key is set (detection makes no network call).
  - The prompt goes through a file. The key is sent only to a `bedrock-runtime.<region>.amazonaws.com` URL and to no other provider. Redirects are not followed and a cut-off answer is rejected.
  - Runs only for chunks declared `OMEGA_AUDIT_RISK=low` or `normal`, never for high risk.
  - Not yet verified with a live Bedrock call: the request follows AWS's documented OpenAI-compatible endpoint and parameters.
- **`antigravity` auditor**: Google Antigravity CLI (`agy -p`, JSON output, `OMEGA_AGY_MODEL`).
  - Runs from an empty private folder inside a git work tree. Its process group is killed at `OMEGA_AGY_TIMEOUT` (default 900 s).
  - Its answer is discarded if files, commits, refs, the index, git config or hooks, or `.omega/` changed during the run. The check is capped and runs no code planted in the repo; a failed check counts as a change.
  - Interrupting the audit kills it too; a child that detaches from its process group is not killed.
  - A non-zero exit is a failure even with a successful answer.
- **Provider switches**: `/omega-providers list | disable | enable <name...>` and `~/.claude/omega/providers.sh`, stored in `~/.claude/omega/providers.json` (kept by updates), plus `OMEGA_DISABLED` for a single run.
  - Audits skip switched-off providers and log it.
  - Delegated tasks go remote when Qwen is off; Codex off means Claude-only mode.
- `PROVIDER_STATE.json` reports `ergo`, `antigravity_available` and `disabled`.

### Security

- Every inline Python in the scripts runs isolated (`python3 -I`): a `json.py` planted in the audited repository can no longer replace the standard library (read keys, forge a verdict).

### Changed

- `codex_takeover.sh` audits with `claude ergo antigravity qwen` (Codex still excluded).
- The routing rule lists recommended orders per risk level.

## [1.4.0] - 2026-11-28

### Added

- **Machine-wide Qwen lock**: one local job at a time across all sessions. LM Studio generating for another client, or another open connection to Ollama (needs `lsof`), also counts as busy.
- **Session block**: after a Qwen failure, timeout, unusable answer or interruption, Qwen is excluded for the rest of the session (4 hours when there is no session id).
  - `OMEGA_QWEN_RETRY=1` lifts it.
  - Busy or skipped runs do not block.
- The real Qwen window is passed to Claude Code (`CLAUDE_CODE_MAX_CONTEXT_TOKENS`); delegated tasks also cap each file read to one eighth of it.
- **Watchdog**: if the Qwen wrapper is killed, even with `SIGKILL`, the job is killed too.
- Machine-wide Qwen speed history (`qwen.runs.log`); failed audits record exit code, size and duration.
- Rule: every applied change is audited; an edit after an approval voids it. The ledger records the verdict and the hash of the reviewed diff.
- This changelog.

### Changed

- The routing rule requires asking the server for the loaded context before sizing work. The fixed practical chunk size is gone: chunks are sized from measured speed.
- An unknown context (model not loaded) now skips Qwen instead of assuming a small window, which Claude Code rejects with `Prompt is too long`.
- A timeout, or the end of a job, kills the whole Qwen process group.
- Delegated tasks fall back to the remote model when Qwen fails, is busy or is skipped.
- The audit log records the context used by each Qwen audit.

### Fixed

- The auditor prompt pointed at files the auditor cannot read; in real runs Qwen answered with imitated tool calls and no verdict. The prompt now says everything is inline, so the plan must quote the project rules that apply (Codex may still read the repository, read-only).
- The Codex verdict is read from its last-message file.
- LM Studio activity no longer marks an Ollama Qwen as busy.
- A missing or empty diff is now rejected; it could be approved.
- Only `APPROVED` and `REJECTED` count as verdicts, read from the provider's standard output only: text echoed on standard error, including the diff itself, can no longer become the verdict.
- `codex_takeover.sh` no longer lets Codex audit the diff it wrote.
- `uninstall.sh` no longer fails when `settings.json` has no hooks.
- `install.sh` replaces files by rename, so an audit running in another session cannot execute half-new code; a re-run with nothing to change keeps the original settings backup.
- Delegated tasks fall back to Sonnet if provider detection fails.
- Outdated statements about audit order and reviewers in the README, specification and skill.
- An invalid or zero `OMEGA_QWEN_TIMEOUT` no longer expires the job at once; 900 s is used.
- A wedged `lms ps` can no longer hang a run (5 s limit).
- A missing command or an unopenable lock file skips Qwen instead of blocking it.
- A block marker that cannot be written is now reported.
- A compiled Python cache file is no longer tracked or installed.

## [1.3.1] - 2026-11-28

### Fixed

- The skill states that Qwen needs `OMEGA_AUDIT_RISK=low`, and the exclusion is written to `DECISIONS.log`.
- The routing rule says to load an unloaded Qwen before using it, so its real context can be read.

## [1.3.0] - 2026-11-28

### Added

- `omega/audit-routing.md`: the orchestrator chooses the auditor for each chunk (Qwen, Sonnet, Opus, Fable, optionally Codex) from risk, urgency, size, token budget and Qwen's state.
- `OMEGA_AUDIT_ORDER`, `OMEGA_AUDIT_MODEL`, `OMEGA_AUDIT_RISK` and `OMEGA_QWEN_TIMEOUT`.
- Qwen context budget read from the server (one third of the loaded context); oversized prompts skip Qwen.
- `omega/lib.sh` (hard timeout) and the `omega/skills/test_routing.py` self-check.
- Support section in the README, with updated donation details.

### Changed

- Qwen audits only chunks declared low risk.
- The audit log records model, prompt size and duration.
- Unknown providers in the audit order are ignored.

## [1.2.0] - 2026-11-11

### Added

- Runtime model routing: a local Qwen (Ollama or LM Studio) handles delegated tasks (`omega/subagent.sh`) and audits when available; otherwise Sonnet, or Haiku when Sonnet is the orchestrator.

### Changed

- Audit order includes Qwen.
- The installer removes the fixed routing introduced in 1.1.0.

### Fixed

- Qwen runs through `claude --bare`, because the LM Studio template rejects multiple system messages.

## [1.1.0] - 2026-10-30

### Added

- The installer sets fixed model routing: `opusplan`, with Haiku for subagents.

## [1.0.0] - 2026-10-30

### Added

- First public release (2026-10-29): installer and uninstaller, `/omega-loop` skill, session start hook, isolated adversarial audit with Codex and Claude failover, Codex takeover script, per-language validators, documentation.
- English documentation and scripts, `VERSION` file.

[1.9.0]: https://github.com/priore/omega-loop/compare/v1.8.0...v1.9.0
[1.8.0]: https://github.com/priore/omega-loop/compare/v1.7.2...v1.8.0
[1.7.2]: https://github.com/priore/omega-loop/compare/v1.7.1...v1.7.2
[1.7.1]: https://github.com/priore/omega-loop/compare/v1.7.0...v1.7.1
[1.7.0]: https://github.com/priore/omega-loop/compare/v1.6.1...v1.7.0
[1.6.1]: https://github.com/priore/omega-loop/compare/v1.6.0...v1.6.1
[1.6.0]: https://github.com/priore/omega-loop/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/priore/omega-loop/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/priore/omega-loop/compare/v1.3.1...v1.4.0
[1.3.1]: https://github.com/priore/omega-loop/compare/v1.3.0...v1.3.1
[1.3.0]: https://github.com/priore/omega-loop/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/priore/omega-loop/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/priore/omega-loop/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/priore/omega-loop/releases/tag/v1.0.0
