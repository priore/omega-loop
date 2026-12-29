# Audit routing: which model reviews what

The coordinator (the session model) decides this on its own, per audit chunk, without asking the user. There is no fixed table to follow top-down: weigh the factors below for the work at hand, then pick the cheapest option that is safe enough and fast enough *right now*.

## The options
| Auditor | Token cost | Speed | Strength | Typical use |
|---|---|---|---|---|
| `qwen` (local) | none | much slower | limited, small context | low risk, small, nothing is waiting on it |
| `sonnet` | moderate | much faster | good | ordinary logic, blocking work, anything too big for Qwen |
| `opus` | high | fast | very good | security, subtle or hard-to-get-right code |
| `fable` | highest | fast | best | the few chunks where a missed flaw is very expensive: large or intricate security-critical design, a disputed or repeatedly rejected verdict, final gate before an irreversible release |
| `codex` | other vendor's quota | fast | independent vendor | optional second opinion on a risky chunk, or fallback when Claude is out of tokens |
| `ergo` | low (Bedrock list price $1 / $3 per million input / output tokens; it writes many output tokens) | fast | independent vendor (Amazon); in public tests below Sonnet, weak on long intricate work, follows instructions slightly worse than Sonnet | first remote reviewer for low-risk chunks, cheap second opinion or fallback for ordinary ones, very large chunks (1M context). Never high risk |
| `antigravity` | Google quota (Gemini) | fast, but may hang (capped) | independent vendor | second opinion on a risky chunk next to opus / fable, or fallback after codex |

## Factors to weigh
1. **Risk**: what does a missed flaw cost? Auth, crypto, TLS, certificates, signatures, parsing untrusted data, concurrency, data loss and migrations are high risk.
2. **Urgency**: is the verdict blocking (user waiting, commit pending, next step depends on it), or can other work continue / is the user away? Idle time makes Qwen free; blocking time makes it expensive.
3. **Size**: does the whole prompt fit Qwen's current budget (see below)?
4. **Tokens**: how much budget is left in this session or plan? When it is tight, move more low-risk work to Qwen and reserve opus / fable for high risk. When it is plentiful and time matters, prefer remote.
5. **Qwen right now**: is it loaded, idle, and has it behaved in this session? Estimate its duration from `~/.claude/omega/state/qwen.runs.log`.

Recommended orders, capability first:

| Chunk | Order |
|---|---|
| low risk | `qwen ergo claude codex` (`OMEGA_AUDIT_RISK=low`, `OMEGA_AUDIT_MODEL=sonnet`) |
| ordinary | `claude ergo codex antigravity` (`OMEGA_AUDIT_RISK=normal`, `OMEGA_AUDIT_MODEL=sonnet`) |
| high risk | automatic panel (see below); manual: `claude` with `opus` / `fable`, then a second opinion in a separate run: `codex` or `antigravity` |

The effective risk is computed by `audit.sh`: `.omega/RISK` (`/omega-risk low|normal|high|auto`) if present, else `OMEGA_AUDIT_RISK` raised to `high` when `skills/risk_classify.py` finds a risky change in the diff. Auto never lowers it; a high effective risk excludes Qwen and Ergo whatever was declared.

When the effective risk is `high` (and `OMEGA_PANEL` is not `off`), `audit.sh` runs a panel and ignores `OMEGA_AUDIT_ORDER` / `OMEGA_AUDIT_MODEL`: candidates in order opus, codex, antigravity, sonnet (only the enabled, available ones); the first two run in parallel. APPROVED needs at least 2 valid members, all APPROVED, and a valid opus vote (fail closed); a failed member is replaced by the next candidate (each candidate at most once, ledger line `panel-replace`); with fewer than 2 valid members when they run out the verdict is REJECTED. Qwen and Ergo never sit on it, and `OMEGA_PANEL_EXCLUDE` (for example `codex` when Codex built the change) removes providers from the candidates. The diff hash is in the final `verdict=` ledger line (members write `mvote=`); `panel-summary` is an informational digest. With claude disabled or excluded the normal order runs, minus the excluded providers.

Split a mixed diff by risk (`git diff -- <paths>`) so only the risky part pays for opus / fable, and independent low-risk chunks can go to Qwen while the rest runs remotely.

## Level by task shape, and escalation
Writer / muletto / auditor level follows the task, not habit (Haiku, Sonnet, Opus, Fable; cost grows about 2x per step from Sonnet up):
- Repetitive, easy to verify: `haiku` (or Qwen when it fits).
- Result already known (template, ordinary code, mechanical change): `sonnet`.
- Unknown starting point (analysis, hard logic, design): `opus`.
- Long work where a mistake is costly: `fable`, only after `opus` fell short.
When a result is not good enough, change **one variable at a time**, in this order: (1) prompt: missing info, add it and rerun; (2) effort: steps or checks skipped, raise it one level (only where the caller exposes it: Agent tool / session; `audit.sh` and `subagent.sh` pass no effort flag, so there go to step 3); (3) model: it tried but fell short, move up one model. Do not jump to a bigger model first. Risk (above) can still force opus / fable on its own.

## Hard limits (not negotiable)
- High-risk chunks are never approved by Qwen alone. Ergo never reviews them: `audit.sh` runs it only when the effective risk is `low` or `normal` (`.omega/RISK`, else `OMEGA_AUDIT_RISK` raised by `risk_classify.py`).
- Antigravity (`agy`) is an agent that may edit its workspace in headless mode and has a known hang (upstream issue #318): `audit.sh` runs it from an empty private folder, kills its process group at `OMEGA_AGY_TIMEOUT` (default 900 s), runs it only inside a git work tree, and discards its answer if the repository changed during the run. Limit: a child process that detaches itself from that group is not killed and could still write after the check. The empty folder is not a sandbox: agy runs with your user's rights and can write outside the repository ($HOME, `~/.gitconfig`, `~/.claude`); those changes are not detected. Its login cannot be checked in advance: sign in once with an interactive `agy`.
- Ergo is called directly on Bedrock's OpenAI-compatible endpoint with the Bedrock API key in `AWS_BEARER_TOKEN_BEDROCK` (no proxy, no extra tool). Key not set: skipped. Detection makes no network call; the key is sent only to `https://bedrock-runtime.<OMEGA_ERGO_REGION>.amazonaws.com` when Ergo reviews, and redirects are not followed.
- Providers switched off by the user (`/omega-providers`, `providers.json`, `OMEGA_DISABLED`) are skipped, whatever the order: route around them.
- One Qwen job at a time, across all sessions: parallel slots share one context pool and one GPU. `audit.sh` and `subagent.sh` enforce it with a machine-wide lock: a busy Qwen is skipped. They also treat LM Studio `generating` (any client, through `lms ps`) as busy. A job process that detached into its own session would keep the lock until it exits. If the wrapper itself is killed, a watchdog kills the job. For Ollama, which reports no busy state, any other open connection to port 11434 counts as busy (needs `lsof`). Magnitude (port 10100, `ANTHROPIC_BASE_URL` on that port) uses its own lock, `qwen.magnitude.lock`: it runs beside Draw Things and heavy jobs, one Magnitude job at a time. While Magnitude is the active local server (port 1234 silent, port 10100 answering), `heavy.sh` skips the memory check too; otherwise it still waits while memory is short.
- The same lock covers every heavy local job run through `~/.claude/omega/heavy.sh <timeout-seconds> <command...>` (image generation, TTS, VM boot, big builds): while one runs, Qwen is skipped, and `heavy.sh` waits for Qwen to finish. Short of memory (macOS pressure above normal, or less than `OMEGA_MIN_FREE_PCT` percent free, default 10) also counts as busy.
- Server off or no Qwen model: go remote, do not wait. Model downloaded but not loaded (idle unload): its context is unknown, so the scripts skip it. For a low-risk, non-blocking chunk, load it first (`lms load <model> --ttl 3600 -y`), then re-run detection to read the real loaded context. If something is blocking, go remote.
- If Qwen errors, times out or returns nothing usable, the scripts exclude it for the rest of the session and move on (audit: next provider in the order, so keep `claude` after `qwen`). If it hangs, do not wait for the timeout: kill the `claude --bare` process, which counts as a failure (so does interrupting the job). A skip (unavailable, over budget, busy) does not block it. `OMEGA_QWEN_RETRY=1` lifts the block: use it only when the cause is fixed.
- Claude and Qwen auditors have no tools, so everything they judge must be in the prompt (Codex can also read the repo, read-only). Quote in `PLAN.md` the project rules and guardrails that apply to the chunk.
- Any model's finding is real only after proof (failing test or code reading).

## Qwen context budget
**Never assume a context size or a chunk size. Before sizing or routing anything to Qwen, ask the server**, from the repo root, and size the chunks on the answer:

    python3 ~/.claude/omega/skills/fallback_manager.py   # -> qwen.context, qwen.max_prompt_bytes

- The server is the source of truth, not the model: a model does not reliably know how much context it was loaded with. The limit is the **loaded** context, not the model's maximum (LM Studio `/api/v0/models`, Ollama `/api/ps`), and it changes whenever the model is reloaded: ask again, do not reuse an earlier answer. `audit.sh` and `subagent.sh` also read it again at every run.
- `context` null (model not loaded): load it and ask again, or go remote.
- Sweet spot: the prompt stays under one third of the loaded context (about 3.5 bytes per token). The rest is for reasoning, output and the harness prompt. With an unknown context Qwen is skipped (not blocked): the harness prompt alone may not fit, and some servers silently truncate.
- `max_prompt_bytes` is the hard ceiling, not the target: fitting the context does not mean finishing in time. Size the chunk from measured speed: from the history of this machine in `~/.claude/omega/state/qwen.runs.log` (all repos: context, bytes, seconds, outcome), pick a size expected to finish well within `OMEGA_QWEN_TIMEOUT`. With no history, start with the smallest self-contained chunk, only when nothing is waiting, and grow from what you measure. A real review is far slower than a toy one: a chunk that is only a small fraction of the context can still run out of time, and a timeout blocks Qwen for the session. If in doubt, go remote.
- `max_prompt_bytes` covers the **whole** prompt (instructions + `PLAN.md` + diff). Aim below it, not at it.
- Reclaim budget before giving up on Qwen: split the diff by file or concern, keep `PLAN.md` to the invariants of that chunk, drop generated files and lockfiles from the diff. If a chunk still does not fit, send it to sonnet or above; never truncate it.
- `audit.sh` and `subagent.sh` enforce the budget: an oversized prompt skips Qwen automatically. Every audit and delegated task starts a fresh session, so context never accumulates between jobs. The scripts pass the real window to Claude Code (`CLAUDE_CODE_MAX_CONTEXT_TOKENS`, otherwise it assumes 200k), so a delegated task compacts in time, and cap each of its file reads to one eighth of it. Compaction works but loses detail and each one can take several minutes on Qwen, so a long task may hit the timeout unfinished: give it only narrow tasks.
- `OMEGA_QWEN_MAX_BYTES` overrides the budget when the context is known (an unknown context always skips Qwen).

## How to run
Always set the order explicitly (without it the default is `codex qwen claude`, or `qwen claude codex` without Codex):

    OMEGA_AUDIT_RISK=low OMEGA_AUDIT_ORDER="qwen claude codex" OMEGA_AUDIT_MODEL=sonnet ~/.claude/omega/audit.sh <it>   # local first
    OMEGA_AUDIT_ORDER="claude codex" OMEGA_AUDIT_MODEL=sonnet ~/.claude/omega/audit.sh <it>        # or opus, fable
    OMEGA_AUDIT_ORDER="codex" ~/.claude/omega/audit.sh <it>                                        # second opinion

- Ergo needs an effective risk of `low` or `normal` (`.omega/RISK`, else `OMEGA_AUDIT_RISK` raised by `risk_classify.py`) and `AWS_BEARER_TOKEN_BEDROCK`; `OMEGA_ERGO_REGION` (default `us-west-2`) and `OMEGA_ERGO_MODEL` (default `global.amazon.ergo-1.0`) are optional, `OMEGA_ERGO_TIMEOUT` caps the call (default 900 s).
- Codex is run with `--ignore-user-config`: its sign-in is used, `~/.codex/config.toml` (model, local provider, MCP servers) is not.
- Codex and Antigravity are optional. Missing, out of quota, failing or silent (`OMEGA_CODEX_TIMEOUT`, default 300 s with effort `OMEGA_CODEX_EFFORT`=`medium`; `OMEGA_AGY_TIMEOUT`, default 900 s), the audit goes on with the next provider, Claude last: never wait for them or ask the user because of them. So `OMEGA_AUDIT_ORDER="codex"` may answer with Claude: read `provider=` in the ledger before counting it as an independent second opinion.
- Antigravity: `OMEGA_AGY_MODEL` picks the model (`agy models` lists them), `OMEGA_AGY_TIMEOUT` caps the run.
- Qwen runs only when the effective risk is `low` (`.omega/RISK`, else `OMEGA_AUDIT_RISK=low` that `risk_classify.py` did not raise), your explicit statement that the chunk is not high risk. Without it the script skips Qwen, whatever the order (default order included).
- On macOS prefix long or local runs with `caffeinate -i`: machine sleep stretches a run by hours.
- `OMEGA_AUDIT_MODEL` applies to the `claude` provider, also when it is the fallback: set it to what the chunk deserves.
- `OMEGA_QWEN_TIMEOUT` (default 900 s) caps a Qwen run; lower it when something may start waiting on the result.
- Run audits in the background. Parallel runs need separate working folders, each with its own `.omega/`.
- Check `DECISIONS.log` / stderr for the provider actually running.
- Tell the user in one line which chunk went to which auditor and why, and log it in `DECISIONS.log`.
