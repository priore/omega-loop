#!/usr/bin/env bash
# rules_for.sh [file...] — prints the language rules that apply to the given paths (args, or one per line on stdin).
# Sources: the bundled pack (rules/ next to this script) and the user's ~/.claude/rules/*.md; a user file replaces a
# pack file of the same name (csharp.md, swift.md, javascript.md), the other pack files still apply. Each rule file has `paths: ["glob", ...]` in its frontmatter. Output is capped at
# OMEGA_RULES_MAX bytes (default 6000); nothing matching = no output.
O="$(cd "$(dirname "$0")" && pwd)"
if [ $# -gt 0 ]; then printf '%s\n' "$@"; else cat; fi |
  python3 -I -c '
import os,re,sys
pack,user=sys.argv[1],os.path.expanduser("~/.claude/rules")
try: cap=int(sys.argv[2])
except ValueError: cap=6000
if cap<1: cap=6000
files=[l.rstrip("\n") for l in sys.stdin if l.strip()]
def rx(g):
    out=""; i=0
    while i<len(g):
        if g.startswith("**/",i): out+="(?:.*/)?"; i+=3
        elif g.startswith("**",i): out+=".*"; i+=2
        elif g[i]=="*": out+="[^/]*"; i+=1
        else: out+=re.escape(g[i]); i+=1
    return re.compile(out)
rules={}
for d in (pack,user):  # user entries replace pack entries of the same name
    if os.path.isdir(d):
        for n in sorted(os.listdir(d)):
            if n.endswith(".md") and os.path.isfile(os.path.join(d,n)): rules[n]=os.path.join(d,n)
out=[]
for n in sorted(rules):
    try: t=open(rules[n],encoding="utf-8",errors="replace").read()
    except OSError: continue
    m=re.match(r"---\n(.*?)\n---\n(.*)",t,re.S)
    if not m: continue
    pm=re.search(r"^paths:\s*\[(.*)\]\s*$",m.group(1),re.M)
    if not pm: continue
    pats=[rx(p) for p in re.findall(r"\"([^\"]+)\"",pm.group(1))]
    if any(p.fullmatch(f) for p in pats for f in files): out.append(m.group(2).strip())
s="\n\n".join(out)
if len(s.encode())>cap: s=s.encode()[:cap].decode("utf-8","ignore")+"\n[rules truncated]"
if s: print(s)
' "$O/rules" "${OMEGA_RULES_MAX:-6000}"
