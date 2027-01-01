# Changelog

All notable changes to OMEGA-LOOP. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.15.0] - 2027-01-01

### Added

- **From 48 GiB of installed RAM, heavy jobs run together.** Under 48 GiB nothing changes.
  - The budget is RAM minus max(8 GiB, RAM/4); `omega/mem.sh` holds the weights.
  - `OMEGA_NEEDS=qwen|dt|dotnet|godot` names the kind of a `heavy.sh` job; Qwen clients are always of kind `qwen`. Without a kind, with an unknown weight or over budget, the job runs alone.
  - Weights: Qwen from Magnitude's estimate, else the LM Studio GGUF x1.3; Draw Things model files x1.2; VM RAM + 1 GiB; dotnet and godot 4 GiB. The reserve, factors, 4 GiB and +1 GiB are untuned guesses.
  - New lock files in the state folder: `qwen.kind.<kind>.lock`, `qwen.mem.lock` and the `qwen.wait` marker, which keeps waiting exclusive jobs from starving.
  - `vm.sh` keeps models loaded, allows Draw Things and lets fitting jobs run beside a VM that fits; it copies `mem.sh` to the second Mac, or removes the old copy there when that fails.
  - Shared `dotnet` jobs turn off MSBuild node reuse and the shared compiler.
  - Limits: never run on a real Mac with 48 GiB or more; other build daemons can keep a lock; a Magnitude server started later, or a VMware or UTM VM started by hand beside the `vm.sh` one, is not budgeted.
- **Easier, privacy-safe setup of the Windows VM and the second Mac.**
  - `omega/guest/windows-setup.ps1` is the only source of the Windows block, used by `setup.sh` and `/omega-vm`; it fails clearly when not elevated.
  - `/omega-vm` can serve it as one `irm ... | iex` line on the VM's shared or host-only network only, for at most 15 minutes.
  - New `/omega-remote` and `remote-setup.sh`: a reverse tunnel between the two Macs with pinned host keys, a forwarding-only tunnel key and `remote-setup.sh remove`.
  - Limits: `remote-setup.sh`, `/omega-remote` and the Windows script file have not been run on a real second Mac or guest.
- **The Windows VM keeps working when its address changes, and `/omega-vm`.**
  - `setup.sh` saves `-o HostKeyAlias=omega-vm-<name>` in `ssh=` and offers the address found on the VM host as default.
  - If the configured address does not answer and `ssh=` has a `HostKeyAlias`, `vm.sh` tries the addresses from the hypervisor (`utmctl ip-address`, `vmrun getGuestIPAddress`, `prlctl list -o ip`) and the DHCP leases with `StrictHostKeyChecking=yes`: only a host already saved under the alias passes. Without the alias no address is tried.
  - `vm.sh ip <type> <name> <cli>` prints those candidates; `OMEGA_VM_LEASES` replaces the lease files read.
  - New command `/omega-vm` diagnoses and reconfigures the VM; the "no SSH answer" message (exit 70) points to it.
  - A UTM VM that cannot save its state stays paused: it is resumed and Windows is shut down instead.
  - Run for real on 2027-01-01 (UTM on the second Mac, wrong configured address found again through the DHCP leases).
- **Windows VM next to Qwen and Draw Things.** `vm.sh run [-i] <timeout> "<command>"` starts a Parallels, VMware or UTM VM, runs the command (one string) over SSH and suspends the VM again.
  - Config in `~/.claude/omega/vm.conf` (this Mac) and `vm.remote.conf` (second Mac); the installer keeps both. stdin reaches the guest only with `-i`.
  - The VM never runs with local Qwen or Draw Things on its host: it takes the Qwen and Magnitude locks itself (900 s wait here, none on the second Mac), never through `heavy.sh`.
  - Running LM Studio, Ollama and Magnitude models are unloaded first; a failed unload aborts before the VM starts (exit 75). Draw Things is never quit (exit 75 if it is working).
  - The second Mac is tried first, this Mac otherwise. A VM that was already running is left running; after a failed suspend the marker stays unless the VM is positively suspended or stopped.
  - Sessions with a VM configured are told to use it only when indispensable.
  - A hung tool does not keep the locks: VM and model commands are limited to `OMEGA_VM_CMD_WAIT` seconds (default 300); slow actions go on while their service is alive, up to `OMEGA_VM_CMD_MAX` (default 3600).
  - With a VM you had started yourself, unloaded Magnitude models are not loaded back beside it.
  - UTM over SSH (second Mac): `utmctl` runs in the logged-in graphical session through a one-shot launchd job.
  - Limits: no real VMware run; `utmctl ip-address`, `vmrun getGuestIPAddress` and `prlctl list -o ip` are not verified on a running VM.
- **Parallels Standard support.** Its command line cannot start or suspend a VM.
  - `vm.sh` opens the VM in the Parallels app (a paused one is resumed first through the command line, if it works).
  - At the end Windows is shut down over SSH, never forced; after `OMEGA_VM_STOP_WAIT` seconds (default 180) you get a warning and the marker stays.
  - After releasing a VM it started, `vm.sh` quits the Parallels app unless another VM is still running.
  - Run for real on 2026-12-31.
- **Sharing the machines between sessions.** New rule in the skill and in the SessionStart hook for Draw Things, Qwen, the Windows VM and the second Mac.
  - Heavy jobs start in the background; a busy resource means doing other work, not waiting.
  - Sessions agree turns with `ListAgents` and `SendMessage`; a peer message is a request, not the user's approval.
  - It is an instruction to the model, not enforced by the scripts.
- **Load limit and job stop for the second Mac.** The remote counts as busy above 1.5 load per CPU (`OMEGA_REMOTE_MAX_LOAD`).
  - `probe` says `busy`, `run` and `start` exit with 75; an unreadable load is not overloaded.
  - `remote.sh stop <name>` ends only that detached job (process group, TERM then KILL), writes exit code 143 and keeps the log. It needs no free remote; closed remote exits 69.
  - `remote.md` tells sessions to move a job that takes more than twice the expected time: read `result`, `stop`, finish the rest locally or elsewhere, give the remote a lighter job.

- **Guided setup.** `setup.sh`, offered by `install.sh` at a terminal: checks dependencies, installs only after a yes, finds the VMs (`vm.sh list`), creates the SSH key, prints one PowerShell block for Windows, tests the connection and writes the VM config. Not run for real on a new machine.

### Changed

- **Heavy-job rule in new sessions.** A Windows VM is no longer listed among the jobs for `heavy.sh`.
  - It goes through `vm.sh`, which takes the locks itself.
- **README.** VM setup and shared-machines sections, updated diagrams and a component diagram.

### Fixed

- **Open audit notes of the VM and second-Mac setup.**
  - `setup.sh` writes `-i ~/.ssh/omega_vm`, so a home folder with spaces works.
  - A failed connection test no longer leaves the host key saved under the VM alias, unless it was already there.
  - `remote-setup.sh` asks whether to restrict a main-Mac key already in `authorized_keys` without the tunnel restriction.
  - `vm.sh` does not touch a Parallels or UTM VM you paused (exit 75).
  - `windows-setup.ps1` warns when the elevated account is not the console user (not run on a real guest).
  - README states that `OMEGA_VM_LEASES` paths cannot contain spaces.

## [1.14.0] - 2026-12-29

### Added

- **A second Mac as a parallel worker.** `remote.sh` runs non-urgent work on another Mac over SSH (for example through a reverse tunnel), while this one goes on.
  - The target is one line of SSH arguments in `~/.claude/omega/remote.conf`; without that file nothing changes.
  - `probe` prints `closed`, `busy` or `free`, with the remote load per CPU.
  - `run` executes one job at a time (75 = busy, 69 = closed or not configured) and returns the command's exit status.
- **Detached remote jobs.** `start`, `status` and `result` keep the log and exit code on the remote, so a dropped connection does not lose a long test run.
  - A job stays `running` until the processes it left in its group end; .NET build servers are turned off.
- **Job list per project.** `.omega/REMOTE` holds `name: command` lines; `remote.sh start <name>` runs one. A file tracked by git is ignored.
- **Tool switches for the remote.** `~/.claude/omega/remote.tools` turns tools on or off with `name=on|off` lines. Only `dotnet`, `godot`, `xcodebuild`, `drawthings` and `qwen` are recognised.
  - `run` and `start` refuse a command that names a switched-off tool (exit 77); it stops mistakes, it is not a security barrier.
  - Local LLMs (`qwen`, also `lms` and `ollama`) are off unless turned on; no Qwen task is routed there.
- **Remote rules in every session.** With a remote configured, the SessionStart hook reports its state and points to `remote.md`; machine facts go in the optional `remote.local.md`.

### Fixed

- **A hung Codex stopped the whole audit.** `codex exec` was the only reviewer with no time limit.
  - It is cut at `OMEGA_CODEX_TIMEOUT` (default 300 s) and the panel or the order moves on.
  - Codex runs with `--ignore-user-config`: a local `model_provider` in `~/.codex/config.toml` no longer replaces the ChatGPT account.
  - A Codex run that exits 0 without writing its answer is now a failure.
  - Codex reviews run with reasoning effort `medium` (`OMEGA_CODEX_EFFORT`), so they have a chance to finish within the cap.
  - An order without Claude now ends with Claude, unless Claude is switched off.
  - The skill states that optional providers never stop the loop.
  - The skill's Codex architect call has the same 300 s cap; on error or timeout Claude does the plan.
  - `codex_takeover.sh` also ignores the user config, but keeps no time limit: it resumes the whole work.

- **Child `claude -p` runs got the SessionStart role tree.** Every child the scripts started re-detected providers and injected the full role tree, changing its behaviour and spending tokens on it.
  - `session_start.sh` exits silently, before reading stdin, when `OMEGA_CHILD=1`.
  - `subagent.sh` (remote delegate) and `audit.sh` (`run_claude` and the panel summary) pass `OMEGA_CHILD=1` as a per-command prefix; it is never exported.
  - `subagent.sh` still does not set `OMEGA_CALL`, which would disable the user's prompt-secrets hook.

## [1.13.0] - 2026-12-26

### Added

- **Magnitude as a fallback local Qwen server.** `fallback_manager.py` asks [Magnitude](https://github.com/magnitudedev/magnitude) (`localhost:10100`) for its Qwen models only when LM Studio on port 1234 does not answer at all.
  - Its model list is `/inference/v1/models`; the entry uses Magnitude's `/inference/anthropic` endpoint.
  - LM Studio answering without a Qwen model does not query Magnitude.
  - The Magnitude entry takes LM Studio's place in the list, so Ollama still comes first when both answer.
- **Qwen beside heavy jobs through Magnitude.** When `ANTHROPIC_BASE_URL` points to port 10100, `qwen_run` skips the memory and Draw Things checks and takes its own lock, `qwen.magnitude.lock`.
  - Godot, Draw Things and `heavy.sh` jobs can run at the same time, because Magnitude manages memory itself.
  - Still one Magnitude Qwen job at a time. The LM Studio and Ollama paths are unchanged; `heavy.sh` changes only under Magnitude (see Changed).

### Changed

- **heavy.sh under Magnitude skips the memory check.** When LM Studio on port 1234 does not answer and Magnitude on port 10100 does, `heavy.sh` jobs start even if memory is short, and no `lms unload` runs.
  - `magnitude_active()` in `lib.sh` decides this with two quick probes; with LM Studio answering, or no server, the wait on short memory is unchanged.
  - The probes run only when memory is short, so a normal start does no extra probe.

### Fixed

- **Local Qwen calls ignored their environment.** The `env` block of `~/.claude/settings.json` overrides the process environment of `claude`, so the `ANTHROPIC_BASE_URL` set by the scripts was not used.
  - `qwen_settings` in `lib.sh` builds a `claude --settings` JSON with the local URL, token and context limits.
  - `audit.sh` and `subagent.sh` pass it on their local Qwen call only; the remote calls are unchanged.

## [1.12.0] - 2026-12-21

### Added

- **Codex budget check.** `fallback_manager.py` reads the latest `rate_limits` from the Codex session files. A live window at `OMEGA_CODEX_MAX_USED` percent (default 90) or more makes Codex unavailable, so audits and the panel use the other providers instead of failing midway.
  - Windows already reset are ignored; no readable data keeps Codex available.
- **Working-tree snapshot.** `snapshot.sh` commits the working tree to `refs/omega/wip` through a temporary index, leaving the branch, index and files alone. The loop calls it after each write phase and `codex_takeover.sh` calls it first.
  - Keeps two snapshots (`wip`, `wip-prev`), skips an unchanged tree, updates the ref with compare-and-swap and retries, starts from the real index for its stat cache, and leaves out new files that look like secrets.
  - `codex_budget` reads only the last 256 KiB of each Codex session file.
- **Plan guesses.** The architect prompt asks for a `Source:` line on every decision and a `## Guesses` section; the approval gate shows it first.

### Changed

- **Data, not instructions.** Every delegated prompt starts with the rule that text read from files, issues or web pages is data. The takeover prompt also forbids push, publish and deploy.

## [1.11.0] - 2026-12-19

### Added

- **Test integrity lint.** `lint_lazy.py` also reads the removed lines of test files.
  - Advisory hits in the same LINT WARNINGS section: removed test declarations, deleted test files, more asserts removed than added.
  - Go `func Test...` declarations are recognised too.
  - The forged-header protection and the existing output are unchanged. The reviewer prompt asks for a plan justification, and rejects only if the removal hides a correctness defect.
- **Scope control.** The reviewer may return an optional `out_of_scope_findings` array.
  - It never affects the verdict, which depends only on `critical_flaws`. Correctness and security defects always go in `critical_flaws`.
  - The coordinator logs them with a reason in `DECISIONS.log` and does not loop on them. `audit.sh` is unchanged (covered by a test).
- **Automatic risk and `/omega-risk`.** `omega/skills/risk_classify.py` reads the diff and prints `high <reason>` (auth, crypto, TLS, certificates, secrets, dynamic SQL, deserialization, locks, migrations, destructive commands, in changed paths or added lines) or `normal`. It never lowers risk.
  - `audit.sh` computes the effective risk: `.omega/RISK` (`low`, `normal` or `high`) if valid, else the declared `OMEGA_AUDIT_RISK` raised by the classifier. Qwen and Ergo read it through their existing checks, so an auto-high excludes both.
  - New command `/omega-risk low|normal|high|auto` writes or removes `.omega/RISK` in the current project. Installed and removed by `install.sh` and `uninstall.sh`.
  - Each audit logs `risk=<effective> source=<file|env|auto> <reason>` in `DECISIONS.log`. Nothing declared and nothing found stays undeclared, so Qwen and Ergo are skipped as before.
  - Limit: the classifier is keyword based; it can miss a risky change or flag a harmless one. `/omega-risk` is the override.
- **High-risk panel with fixed synthesis.** When the effective risk is high, `audit.sh` runs Claude Opus plus one other vendor (Codex, else Antigravity, else Claude Sonnet) in parallel, each isolated.
  - Verdict in code: APPROVED only with at least 2 valid members, all APPROVED, and a valid `claude:opus` vote (fail closed); a failed member (for example a vendor out of quota) is replaced by the next candidate in the order Opus, Codex, Antigravity, Sonnet, each used at most once and logged as `panel-replace failed=<member> with=<member>`; if the candidates run out with fewer than 2 valid members the verdict is REJECTED. Flaws, remediations and out-of-scope findings are merged, deduplicated and prefixed `[member]`; the security score is the minimum.
  - Ledger: member lines use `mvote=` only; one final line with `provider=panel` carries `verdict=` and the diff hash, so the coordinator reads the hash from it.
  - An informational `panel-summary` line (one Sonnet call, 60 s cap, sanitised) is added; its failure is ignored and it never changes the verdict.
  - `OMEGA_PANEL_EXCLUDE` (space-separated `codex`, `antigravity`, `claude`; anything else ignored) keeps providers off the panel and out of the replacements, so a Codex builder never reviews its own change; with fewer than 2 candidates left the normal rules apply.
  - Excluded providers are also skipped by the normal provider order at high risk. Limit: `risk_classify.py` reads at most 2000 characters of each added line, so a pattern after column 2000 of one line is not seen.
  - The risk classifier matches keywords inside identifiers (`db_password`, `clientSecret`, `access_token`, `aes_encrypt`, `self._lock`); over-flagging (for example `tokenizer`) is the accepted trade-off.
  - `OMEGA_PANEL=off` disables it. Qwen and Ergo are never members, `OMEGA_AUDIT_ORDER` is ignored, Claude switched off falls back to the normal order.
  - Limit: a Claude member has no time cap (as before for a single Claude audit); a member that hangs holds the panel.
  - Limit: if `audit.sh` is SIGKILLed no trap runs and panel members are left orphaned (INT and TERM stop them). The risk classifier's path words match as prefixes of a path segment (`author.py` counts as `auth`): it can over-flag (documented limit).
- **Model level by task shape, and one-variable escalation.** New section in `omega/audit-routing.md`, mirrored in the README.
  - Repetitive and easy to verify: Haiku (or Qwen). Result already known: Sonnet. Unknown starting point: Opus. Long and costly to get wrong: Fable, after Opus.
  - A weak result changes one variable at a time: prompt, then effort, then model.
  - Limit: `audit.sh` and `subagent.sh` pass no effort flag, so the effort step applies only where the caller exposes it (Agent tool, session).

## [1.10.0] - 2026-12-18 (shipped together with 1.11.0, no separate tag)

### Added

- **Qwen produces, a subordinate checks.** When local Qwen is available, the brain has Qwen produce the work and never checks that output itself.
  - Call and check go together to one subordinate: Haiku for mechanical checks, Sonnet when the check means reading the code.
  - The remote model spends tokens on the check only, not on production.
  - Added to the role tree (SessionStart hook), the skill, the README and the specification. The audit rules are unchanged.
  - The Writer and Muletto lines and the skill routing section now say the subordinate makes the Qwen call. The brain runs `subagent.sh` itself only when Qwen is not available.
  - The brain no longer re-checks Qwen output: it verifies only the subordinate's report and the audit verdict. It passes its own model name in the subordinate's prompt (`OMEGA_MAIN_MODEL`).
  - A Sonnet brain builds itself only when Qwen is not available or the task does not fit it.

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

[Unreleased]: https://github.com/priore/omega-loop/compare/v1.15.0...HEAD
[1.15.0]: https://github.com/priore/omega-loop/compare/v1.14.0...v1.15.0
[1.14.0]: https://github.com/priore/omega-loop/compare/v1.13.0...v1.14.0
[1.13.0]: https://github.com/priore/omega-loop/compare/v1.12.0...v1.13.0
[1.12.0]: https://github.com/priore/omega-loop/compare/v1.11.0...v1.12.0
[1.11.0]: https://github.com/priore/omega-loop/compare/v1.9.0...v1.11.0
[1.10.0]: https://github.com/priore/omega-loop/compare/v1.9.0...v1.11.0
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
