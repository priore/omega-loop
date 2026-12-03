#!/usr/bin/env bash
# providers.sh list | disable <name...> | enable <name...> — switch audit/delegate providers off or on for this machine.
# Names: codex qwen claude ergo antigravity. Stored in ~/.claude/omega/providers.json (kept by install.sh).
# For a single run use OMEGA_DISABLED="ergo antigravity" instead.
set -eu
F="${OMEGA_PROVIDERS_FILE:-$HOME/.claude/omega/providers.json}"  # same default as lib.sh and fallback_manager.py
python3 -I - "$F" "$@" <<'PY'
import fcntl, json, os, sys
f, args = sys.argv[1], sys.argv[2:]
names = ("codex", "qwen", "claude", "ergo", "antigravity")
os.makedirs(os.path.dirname(os.path.abspath(f)), exist_ok=True)
lock = open(f + ".lock", "a")
fcntl.flock(lock, fcntl.LOCK_EX)  # concurrent disable/enable must not lose an update
try:
    d = json.load(open(f)).get("disabled", []) if os.path.exists(f) else []
    if not (isinstance(d, list) and all(isinstance(n, str) for n in d)):
        raise ValueError('"disabled" is not a list of names')
    off = set(d)
except Exception as e:
    sys.exit("unreadable %s (%s): fix or delete it" % (f, e))
cmd = args[0] if args else "list"
if cmd not in ("list", "disable", "enable") or (cmd != "list" and not args[1:]):
    sys.exit("usage: providers.sh list | disable <name...> | enable <name...>  (names: %s)" % " ".join(names))
bad = [n for n in args[1:] if n not in names]
if bad:
    sys.exit("unknown provider: %s (names: %s)" % (" ".join(bad), " ".join(names)))
if cmd != "list":
    off = off | set(args[1:]) if cmd == "disable" else off - set(args[1:])
    tmp = f + ".new.%d" % os.getpid()
    with open(tmp, "w") as out:
        json.dump({"disabled": sorted(off)}, out, indent=2)
        out.flush(); os.fsync(out.fileno())
    os.replace(tmp, f)  # never a half-written file for a concurrent audit
for n in names:
    print("%-12s %s" % (n, "disabled" if n in off else "enabled"))
if "claude" in off:
    print("note: with claude disabled, audits use only the other providers in the order; delegated tasks still use Claude")
if env := os.environ.get("OMEGA_DISABLED"):
    print("this shell also disables, for this run only: " + env)
PY
