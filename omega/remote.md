# Remote Mac rules

A second Mac may be reachable over an SSH tunnel. Use it through `~/.claude/omega/remote.sh` only.

- Keep the remote busy with non-urgent parallel work. What the next step waits for stays local.
- Allowed: build and test, headless probes, CPU batch jobs, unsigned builds.
- Not allowed: local LLMs (unless the qwen tool is switched on), sudo, git commit or push from the remote, secrets or signing material.
- The local Mac is the only committer.
- Commands: `remote.sh run <command>` (foreground), `remote.sh start <name> [command]` (background), `remote.sh status [name]`, `remote.sh result <name>`.
- Long remote work goes through `start`. If a job takes more than twice the expected time on this Mac: read `remote.sh result <name>` (progress), `remote.sh stop <name>`, finish the rest on this Mac or another free one, passing what is done and what is left. Then give the remote a lighter job.
- Report the exit code and the last 30 lines of output. Never accept "passed" without the exit code.
- Tell the user what runs on the remote.
- Project rules take precedence over these.
- If the remote is closed, work locally and tell the user.
- Reuse the existing tunnel. Never create a second one.
