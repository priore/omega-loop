#!/usr/bin/env bash
# Removes OMEGA-LOOP from ~/.claude (hook included). Does not touch your repos or the .omega/ folders.
set -eu
python3 -I - <<'PY'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
if os.path.exists(p):
    s = json.load(open(p)); cmd = "bash $HOME/.claude/omega/session_start.sh"
    lst = s.get("hooks", {}).get("SessionStart", [])
    for e in lst: e["hooks"] = [h for h in e.get("hooks", []) if h.get("command") != cmd]
    if lst:
        s["hooks"]["SessionStart"] = [e for e in lst if e["hooks"]]
        if not s["hooks"]["SessionStart"]: del s["hooks"]["SessionStart"]
        json.dump(s, open(p, "w"), indent=2)
PY
rm -rf "$HOME/.claude/omega" "$HOME/.claude/skills/omega-loop"
rm -f "$HOME/.claude/commands/omega-providers.md" "$HOME/.claude/commands/omega-risk.md" "$HOME/.claude/commands/omega-vm.md" "$HOME/.claude/commands/omega-remote.md"
echo "OMEGA-LOOP removed."
