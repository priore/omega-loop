---
description: List, disable or enable OMEGA-LOOP providers (codex, qwen, claude, ergo, antigravity)
argument-hint: list | disable <name...> | enable <name...>
allowed-tools: Bash(bash ~/.claude/omega/providers.sh:*)
---

Arguments: $ARGUMENTS

Check them first: allowed words are only `list`, `disable`, `enable`, `codex`, `qwen`, `claude`, `ergo`, `antigravity`.
If any word is something else (or contains quotes, `;`, `|`, `$`, backticks, `&`, `<`, `>`), run nothing and say which word is invalid.
Otherwise run `bash ~/.claude/omega/providers.sh <word> <word>...` with each word as a separate argument
(no arguments means `list`) and show its output as is.
The change applies to every session on this machine from the next audit or delegated task. Do nothing else.
