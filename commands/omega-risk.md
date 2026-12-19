---
description: Set the audit risk of the current project (low, normal, high) or return to automatic
argument-hint: low | normal | high | auto
allowed-tools: Bash(git rev-parse --show-toplevel), Bash(cd:*), Bash(test -L .omega), Bash(mkdir -p .omega), Bash(printf 'low\n' > .omega/RISK), Bash(printf 'normal\n' > .omega/RISK), Bash(printf 'high\n' > .omega/RISK), Bash(rm -f .omega/RISK)
---

Arguments: $ARGUMENTS

Check them first: the only allowed value is exactly one of `low`, `normal`, `high`, `auto`.
If it is anything else (more words, quotes, `;`, `|`, `$`, backticks, `&`, `<`, `>`), run nothing and say the value is invalid.
First run `git rev-parse --show-toplevel` and work from that folder (`cd` there); if it fails, run nothing and say this is not a git repository.
For every value, first run `test -L .omega`; if it succeeds `.omega` is a symlink, so run nothing more and say so. Then, for `low`, `normal` or `high`, run `mkdir -p .omega`, then `rm -f .omega/RISK` (a planted symlink is removed, never followed), then `printf '<value>\n' > .omega/RISK` with the literal value.
For `auto` run `rm -f .omega/RISK`.
Then say what is now in effect. `.omega/RISK` overrides `OMEGA_AUDIT_RISK` and the automatic classifier for every audit in this project;
with `auto` the declared risk is raised to `high` only when the classifier finds a risky change. Do nothing else.
