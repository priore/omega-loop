#!/usr/bin/env python3
"""risk_classify.py <diff>: prints "high <reason>" or "normal". Never "low": it only raises the declared risk.
Always exits 0; any error prints "normal". Looks at changed paths and ADDED lines only."""
import re, sys
PATH = r"(?i)(^|/)(auth|crypto|security|migrations?)[^/]*|(^|/)(login|oauth|jwt|tls|ssl)[^/]*"
LINE = [
    ("auth/credentials", r"(?i)password|passwd|secret|api[_-]?key|token|oauth|bearer|authenticat|authoriz|(?<![a-z])jwt(?![a-z])"),
    ("crypto/TLS/certificates", r"(?i)crypto|encrypt|decrypt|hmac|certificate|x509|ServerCertificateValidation|verify\s*=\s*false|(?<![a-z])(?:sha1|md5|aes|rsa|tls|ssl)(?![a-z])"),
    ("dynamic SQL", r"(?i)\b(select|insert|update|delete)\b[^\n]{0,300}(\"\s*\+|\+\s*\"|%s|\{[^\n{}]{0,200}\}|f\")|\b(executeQuery|ExecuteSqlRaw|rawQuery)\s*\("),
    ("deserialization", r"(?i)\b(pickle\.loads?|yaml\.load|unserialize|eval|exec)\s*\(|BinaryFormatter|ObjectInputStream|TypeNameHandling"),
    ("concurrency", r"(?i)(?<![a-z])r?lock(?![a-z])|mutex|semaphore|interlocked|synchronized|DispatchQueue|Task\.Run"),
    ("migration/destructive", r"(?i)\bdrop\s+(table|column|database)\b|\btruncate\s+table\b|\brm\s+(-\w+\s+)*-\w*r\w*\b|\bmigrat\w+|\bDeleteAll\b"),
]
# keywords match as substrings (db_password, clientSecret, access_token, tokens): over-flagging, e.g. `tokenizer`, is the accepted trade-off
DOCS = (".md", ".txt", ".rst")  # as in lint_lazy: documentation never raises the risk
def path_high(p): p = p.split("\t")[0].strip('"'); return not p.lower().endswith(DOCS) and re.search(PATH, p) is not None
def content_high(t):
    for why, rx in LINE:
        if re.search(rx, t): return why
try:
    # hunk line counts are tracked (as in lint_lazy.walk): inside a hunk every line is content, never a header.
    # Only fixed category words are printed: diff text must never reach the ledger.
    old = new = 0; prev = ""; r = None; doc = False
    with open(sys.argv[1], encoding="utf-8", errors="replace", newline="") as f: text = f.read()
    for l in text.split("\n"):
        l = l[:-1] if l.endswith("\r") else l  # strict \n split: an embedded \r must not desync the hunk counts
        if old > 0 or new > 0:
            if l.startswith("+"): new -= 1; r = None if doc else content_high(l[1:2001])  # capped: bounded regex work per line
            elif l.startswith("-"): old -= 1
            elif not l.startswith("\\"): old -= 1; new -= 1
        elif l.startswith("+++ ") and prev.startswith("--- "):
            p = l[4:]; doc = p.split("\t")[0].strip('"').lower().endswith(DOCS); r = "changed path" if path_high(prev[4:] if p.startswith("/dev/null") else p) else None
        elif l.startswith(("diff --git ", "Binary files ")):  # both sides of the line, text before the paths is stripped
            rest = re.sub(r"^(diff --git|Binary files) ", "", l)
            # git quotes only paths with special characters (never plain spaces): quoted tokens are taken whole
            q = re.findall(r'"(?:[^"\\]|\\.)*"', rest)
            parts = q + re.split(r" (?=[ab]/)|(?<=\S) and (?=[ab]/)| differ$", re.sub(r'"(?:[^"\\]|\\.)*"', "", rest).strip())
            r = "changed path" if any(path_high(x) for x in parts) else None
        elif l.startswith(("rename from ", "rename to ")):
            r = "changed path" if path_high(l.split(" ", 2)[-1]) else None
        elif l.startswith("@@"):
            m = re.match(r"@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@", l)
            if m: old = int(m.group(1) or 1); new = int(m.group(2) or 1)
        prev = l
        if r: print("high " + r); sys.exit(0)
    print("normal")
except Exception:
    print("normal")
