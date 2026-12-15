#!/usr/bin/env python3
"""lint_lazy.py [--files] [diff-file] — warnings for lazy patterns on the ADDED lines of a unified diff (stdin if no
file), one `path:line: message` each. With --files it prints the changed paths instead. Advisory only: always exit 0.
A `+++` line is a file header only outside a hunk (hunk line counts are tracked), so an added line cannot fake one."""
import re, sys
CATCH = (r"catch\s*(\([^)]*\))?\s*\{\s*\}", "empty catch block")
BY_EXT = {
    (".cs", ".csx"): [CATCH,
        (r"#pragma\s+warning\s+disable|SuppressMessage", "compiler warning suppressed"),
        (r"\[Ignore\]|\bSkip\s*=|#if\s+false", "disabled test or code"),
        (r"<NoWarn>|TreatWarningsAsErrors>\s*false", "warnings silenced in csproj")],
    (".js", ".mjs", ".ts", ".tsx", ".jsx"): [CATCH,
        (r"\b(?:it|test|describe)\.skip\(|\bxit\(|\bxdescribe\(", "disabled test"),
        (r"@ts-ignore|eslint-disable", "check silenced")],
    (".swift",): [CATCH,
        (r"XCTSkip|swiftlint:disable", "disabled test or lint")],
    (".py",): [(r"except[^:\n]*:\s*pass\b", "swallowed exception (single-line form only)")],
}
ANY = [(r"--no-verify", "git hook bypass")]
DOCS = (".md", ".txt", ".rst")
def clean(p): return re.sub(r"[\x00-\x1f\x7f]", "?", re.sub(r"^b/", "", p.strip('"')))[:200]
def walk(text):
    """yields (path, new line number, added text) per added line; (path, 0, None) per file header."""
    path = None; line = 0; old = new = 0; prev = ""
    for l in text.splitlines():
        if old > 0 or new > 0:  # inside a hunk: every line is content
            if l.startswith("+"): new -= 1; line += 1; yield path, line, l[1:]
            elif l.startswith("-"): old -= 1
            elif l.startswith("\\"): pass
            else: old -= 1; new -= 1; line += 1
        elif l.startswith("+++ ") and prev.startswith("--- "):
            p = l[4:].split("\t")[0]
            path = None if p == "/dev/null" else clean(p)
            if path: yield path, 0, None
        elif l.startswith("@@"):
            m = re.match(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", l)
            if m: old = int(m.group(1) or 1); new = int(m.group(3) or 1); line = int(m.group(2)) - 1
        prev = l
def main():
    a = [x for x in sys.argv[1:] if x != "--files"]
    text = open(a[0], encoding="utf-8", errors="replace").read() if a else sys.stdin.read()
    for path, line, add in walk(text):
        if "--files" in sys.argv:
            if add is None: print(path)
        elif add is not None and path and not path.endswith(DOCS + ("omega/skills/lint_lazy.py",)):
            for rx, msg in ANY + [r for exts, rs in BY_EXT.items() if path.endswith(exts) for r in rs]:
                if re.search(rx, add): print(f"{path}:{line}: {msg}")
try: main()
except Exception as e: print(f"lint_lazy: skipped ({type(e).__name__})", file=sys.stderr)
