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

## Factors to weigh
1. **Risk**: what does a missed flaw cost? Auth, crypto, TLS, certificates, signatures, parsing untrusted data, concurrency, data loss and migrations are high risk.
2. **Urgency**: is the verdict blocking (user waiting, commit pending, next step depends on it), or can other work continue / is the user away? Idle time makes Qwen free; blocking time makes it expensive.
3. **Size**: does the whole prompt fit Qwen's current budget (see below)?
4. **Tokens**: how much budget is left in this session or plan? When it is tight, move more low-risk work to Qwen and reserve opus / fable for high risk. When it is plentiful and time matters, prefer remote.
5. **Qwen right now**: is it loaded, idle, and has it behaved in this session? Estimate its duration from earlier `bytes=... secs=...` entries in `DECISIONS.log`.

Split a mixed diff by risk (`git diff -- <paths>`) so only the risky part pays for opus / fable, and independent low-risk chunks can go to Qwen while the rest runs remotely.

## Hard limits (not negotiable)
- High-risk chunks are never approved by Qwen alone.
- One Qwen job at a time, across all sessions: parallel slots share one context pool and one GPU. If `lms ps` shows it generating, wait only if nothing is blocking, otherwise go remote.
- Server off or no Qwen model: go remote, do not wait. Model downloaded but not loaded (idle unload): its context is unknown, so the budget is too small for a real audit. For a low-risk, non-blocking chunk, load it first (`lms load <model> --ttl 3600 -y`), then re-run detection to read the real loaded context. If something is blocking, go remote.
- If Qwen errors, hangs or times out, stop it, send the same chunk to sonnet, and skip Qwen for the rest of the session.
- Any model's finding is real only after proof (failing test or code reading).

## Qwen context budget
- The limit is the **loaded** context, not the model's maximum. It is read live at every run by `fallback_manager.py` (LM Studio `/api/v0/models`, Ollama `/api/ps`), shown as `qwen.context` and `qwen.max_prompt_bytes` in `PROVIDER_STATE.json`. Read it again before sizing chunks: it changes when the model is reloaded.
- Sweet spot: the prompt stays under one third of the loaded context (about 3.5 bytes per token). The rest is for reasoning, output and the harness prompt. Unknown context is treated as 4096 tokens (about 4.7 KB of prompt): some servers silently truncate.
- `max_prompt_bytes` is the hard ceiling, not the target. Practical size for an audit chunk: about 15 KB until a larger one has proven to finish within the timeout on this machine (`bytes=... secs=...` in `DECISIONS.log`). A 31 KB chunk once gave no verdict (that run also crossed a machine sleep).
- `max_prompt_bytes` covers the **whole** prompt (instructions + `PLAN.md` + diff). Aim below it, not at it.
- Reclaim budget before giving up on Qwen: split the diff by file or concern, keep `PLAN.md` to the invariants of that chunk, drop generated files and lockfiles from the diff. If a chunk still does not fit, send it to sonnet or above; never truncate it.
- `audit.sh` and `subagent.sh` enforce the budget: an oversized prompt skips Qwen automatically. Every audit and delegated task starts a fresh session, so context never accumulates between jobs. A delegated task that reads files grows its context while running: give Qwen only narrow ones.
- `OMEGA_QWEN_MAX_BYTES` overrides the budget.

## How to run
Always set the order explicitly (without it the default is `codex qwen claude`, or `qwen claude codex` without Codex):

    OMEGA_AUDIT_RISK=low OMEGA_AUDIT_ORDER="qwen claude codex" OMEGA_AUDIT_MODEL=sonnet ~/.claude/omega/audit.sh <it>   # local first
    OMEGA_AUDIT_ORDER="claude codex" OMEGA_AUDIT_MODEL=sonnet ~/.claude/omega/audit.sh <it>        # or opus, fable
    OMEGA_AUDIT_ORDER="codex" ~/.claude/omega/audit.sh <it>                                        # second opinion

- Qwen runs only with `OMEGA_AUDIT_RISK=low`, your explicit statement that the chunk is not high risk. Without it the script skips Qwen, whatever the order (default order included).
- On macOS prefix long or local runs with `caffeinate -i`: machine sleep stretches a run by hours.
- `OMEGA_AUDIT_MODEL` applies to the `claude` provider, also when it is the fallback: set it to what the chunk deserves.
- `OMEGA_QWEN_TIMEOUT` (default 900 s) caps a Qwen run; lower it when something may start waiting on the result.
- Run audits in the background. Parallel runs need separate working folders, each with its own `.omega/`.
- Check `DECISIONS.log` / stderr for the provider actually running.
- Tell the user in one line which chunk went to which auditor and why, and log it in `DECISIONS.log`.
