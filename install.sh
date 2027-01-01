#!/usr/bin/env bash
# Installs OMEGA-LOOP at user level (~/.claude). Safe to re-run: updates without touching your settings.
set -eu
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/.claude"
command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }
command -v claude  >/dev/null || echo "Warning: 'claude' not found in PATH (Claude Code is required)."

mkdir -p "$DEST/omega" "$DEST/skills/omega-loop" "$DEST/commands"
# does not overwrite projects.json (the user's local settings)
[ -f "$DEST/omega/projects.json" ] && KEEP=$(cat "$DEST/omega/projects.json") || KEEP=""
# replace files by rename, never in place: bash reads a running script incrementally, and another
# session may be in the middle of an audit
put() { cp "$1" "$2.new.$$" && mv -f "$2.new.$$" "$2"; }
# the source tree's own machine-local files never replace the installed ones
(cd "$SRC/omega" && find . -type f ! -path '*/__pycache__/*' ! -path './state/*' ! -path './remote.conf' ! -path './vm.conf' ! -path './vm.remote.conf' ! -path './remote.tools' ! -path './remote.local.md') | while IFS= read -r f; do
  mkdir -p "$DEST/omega/$(dirname "$f")"
  put "$SRC/omega/$f" "$DEST/omega/$f"
done
rm -f "$DEST/omega/projects.example.json"
rm -rf "$DEST/omega/skills/__pycache__"
if [ -n "$KEEP" ]; then printf '%s\n' "$KEEP" > "$DEST/omega/projects.json"; else echo '{}' > "$DEST/omega/projects.json"; fi
put "$SRC/skill/SKILL.md" "$DEST/skills/omega-loop/SKILL.md"
put "$SRC/commands/omega-providers.md" "$DEST/commands/omega-providers.md"  # /omega-providers; providers.json itself is never touched
put "$SRC/commands/omega-risk.md" "$DEST/commands/omega-risk.md"  # /omega-risk
put "$SRC/commands/omega-vm.md" "$DEST/commands/omega-vm.md"  # /omega-vm
put "$SRC/commands/omega-remote.md" "$DEST/commands/omega-remote.md"  # /omega-remote
chmod +x "$DEST"/omega/*.sh "$DEST"/omega/skills/*.sh "$DEST"/omega/skills/*.py

# SessionStart hook in settings.json (with backup, idempotent)
python3 -I - <<'PY'
import json, os, shutil
p = os.path.expanduser("~/.claude/settings.json")
s = json.load(open(p)) if os.path.exists(p) else {}
before = json.dumps(s, sort_keys=True)
cmd = "bash $HOME/.claude/omega/session_start.sh"
# model routing is resolved at runtime (session_start.sh); drop the fixed 1.1.0 routing if present
if s.get("model") == "opusplan": del s["model"]
if s.get("env", {}).get("CLAUDE_CODE_SUBAGENT_MODEL") == "haiku": del s["env"]["CLAUDE_CODE_SUBAGENT_MODEL"]
lst = s.setdefault("hooks", {}).setdefault("SessionStart", [])
if not any(h.get("command") == cmd for e in lst for h in e.get("hooks", [])):
    lst.append({"hooks": [{"type": "command", "command": cmd}]})
if json.dumps(s, sort_keys=True) != before:  # a re-run with nothing to change keeps the original backup
    if os.path.exists(p): shutil.copy(p, p + ".omega.bak")
    json.dump(s, open(p, "w"), indent=2)
PY

# keep .omega/ out of git in all your repos
G=$(git config --global core.excludesfile || true)
if [ -z "$G" ]; then G="$HOME/.gitignore_global"; git config --global core.excludesfile "$G"; fi
G="${G/#\~/$HOME}"
touch "$G"; grep -qx '.omega/' "$G" || echo '.omega/' >> "$G"

echo "OMEGA-LOOP v$(cat "$SRC/VERSION") installed. Open a NEW Claude Code chat and type: /omega-loop <what you want to do>"
command -v codex >/dev/null && echo "Codex detected: hybrid mode active." || echo "Codex not detected: running Claude-only (it will be picked up automatically if you install it)."
command -v agy >/dev/null && echo "Antigravity CLI detected: available as the 'antigravity' auditor (sign in once with an interactive 'agy')."
echo "Switch providers on or off with /omega-providers (or ~/.claude/omega/providers.sh)."
# guided setup of dependencies and Windows VM: only with a person at the terminal
if [ -t 0 ] && [ -t 1 ]; then
  printf 'Run the guided setup now (dependencies, Windows VM)? [y/N] '; read -r a || a=
  case "$a" in y|Y|yes) bash "$SRC/setup.sh" || echo "Setup not finished: run ./setup.sh again.";; esac
else
  echo "Guided setup (dependencies, Windows VM): ./setup.sh"
fi
