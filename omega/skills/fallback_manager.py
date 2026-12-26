#!/usr/bin/env python3
"""Detects available providers. Runs on every run: Codex enabled later is picked up automatically.
Writes .omega/PROVIDER_STATE.json in the cwd (current repo)."""
import subprocess, json, math, os, re, sys, shutil, datetime, urllib.request

def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=15)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None

PROVIDERS = ("codex", "qwen", "claude", "ergo", "antigravity")

def disabled():
    """Providers switched off by the user: providers.json (machine-wide) plus OMEGA_DISABLED (this run).
    An unreadable file disables nothing, like lib.sh."""
    p = os.environ.get("OMEGA_PROVIDERS_FILE") or os.path.expanduser("~/.claude/omega/providers.json")
    d = set()
    if os.path.exists(p):
        try:
            v = json.load(open(p)).get("disabled", [])
            assert isinstance(v, list) and all(isinstance(n, str) for n in v), '"disabled" is not a list of names'
            d = set(v)
        except Exception as e:
            print("[omega] WARNING: unreadable %s (%s): no provider disabled" % (p, e), file=sys.stderr)
    # same separators as lib.sh ([:space:] in the C locale)
    return d | set(filter(None, re.split(r"[ \t\n\r\v\f]+", os.environ.get("OMEGA_DISABLED", ""))))

def codex_budget(root=None, now=None):
    """Latest Codex rate_limits windows from its session files: (used_percent, resets_at epoch) per live window.
    Windows already reset are dropped; no data = []."""
    import glob
    root = root or os.path.expanduser("~/.codex/sessions")
    now = datetime.datetime.now().timestamp() if now is None else now
    try:
        files = sorted(glob.glob(root + "/**/*.jsonl", recursive=True), key=os.path.getmtime, reverse=True)[:5]
    except OSError:  # a session file rotated away meanwhile: no data
        return []
    for f in files:
        try:
            with open(f, "rb") as fh:  # the newest limits are at the end: read only the last 256 KiB
                size = fh.seek(0, 2)
                fh.seek(max(0, size - 262144))
                lines = fh.read().decode("utf-8", "replace").splitlines()
        except OSError:
            return []
        rec = None
        # newest first: a line that only quotes the text "rate_limits" (a message, a tool output) is not a record
        for line in reversed(lines[1:] if size > 262144 else lines):  # the first line may be cut
            if '"rate_limits"' not in line:
                continue
            try:
                p = json.loads(line).get("payload")
            except Exception:
                continue
            if isinstance(p, dict) and isinstance(p.get("rate_limits"), dict):
                rec = p["rate_limits"]
                break
        if rec is None:
            continue
        wins = [rec.get(k) for k in ("primary", "secondary")]
        ok = lambda v: isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)
        # a malformed value (Infinity, a huge epoch) counts as no data, never as a crash
        return [(w["used_percent"], w["resets_at"]) for w in wins
                if isinstance(w, dict) and ok(w.get("used_percent")) and ok(w.get("resets_at")) and now < w["resets_at"] < now + 400 * 86400]
    return []

def codex_ok():
    if not shutil.which("codex"):
        return False, "binary not found"
    if (r := run(["codex", "--version"])) is None or r.returncode != 0:
        return False, "--version failed"
    r = run(["codex", "login", "status"])
    if r is None or r.returncode != 0:
        return False, "not logged in (codex login)"
    # near its limit: skip Codex now instead of failing in the middle of an audit (OMEGA_CODEX_MAX_USED, default 90)
    top = os.environ.get("OMEGA_CODEX_MAX_USED", "")
    try:
        top = float(top)
    except ValueError:
        top = 90
    if not 0 < top <= 100:  # also rejects nan
        top = 90
    for used, reset in codex_budget():
        if used >= top:
            return False, "near its limit (%d%% used, resets %s)" % (used, datetime.datetime.fromtimestamp(reset).strftime("%d %H:%M"))
    return True, "ok"

# Both servers expose an Anthropic-compatible /v1/messages.
# Magnitude (github magnitudedev/magnitude) serves Anthropic at /inference/anthropic; its /v1/models is HTML, so the list is /inference/v1/models.
OLLAMA, LMSTUDIO, MAGNITUDE = "http://localhost:11434", "http://localhost:1234", "http://localhost:10100"

def get_json(url):
    try:
        with urllib.request.urlopen(url, timeout=2) as r:
            return json.load(r)
    except Exception:
        return None

def is_qwen(name):
    return "qwen" in name.lower() and "embed" not in name.lower()

def max_prompt_bytes(context):
    """Sweet spot: prompt under one third of the loaded context, about 3.5 bytes per token.
    Unknown context = 0, Qwen is skipped: the harness alone may not fit the window."""
    if not context:
        return 0
    override = os.environ.get("OMEGA_QWEN_MAX_BYTES", "")
    return int(override) if override.isdigit() else int(context / 3 * 3.5)

def qwen_entry(kind, url, model, context):
    return {"kind": kind, "url": url, "model": model, "context": context,
            "max_prompt_bytes": max_prompt_bytes(context)}

def lmstudio_pick(native, compat):
    """native = /api/v0/models (state + loaded context); compat = /v1/models, for versions without it.
    A loaded model wins. Otherwise one that gets loaded on demand: context unknown (None)."""
    models = [m for m in (native or compat or {}).get("data", []) if is_qwen(m["id"])]
    if not models:
        return None
    m = next((m for m in models if m.get("state") == "loaded"), models[0])
    ctx = m.get("loaded_context_length") if m.get("state") == "loaded" else None
    return qwen_entry("lmstudio", LMSTUDIO, m["id"], ctx)

def ollama_pick(tags, ps):
    """tags = installed models, ps = running ones. A running model wins; otherwise context unknown."""
    for m in (ps or {}).get("models", []):
        if is_qwen(m["name"]):
            return qwen_entry("ollama", OLLAMA, m["name"], m.get("context_length"))
    for m in (tags or {}).get("models", []):
        if is_qwen(m["name"]):
            return qwen_entry("ollama", OLLAMA, m["name"], None)
    return None

def magnitude_pick(listing):
    """listing = Magnitude's /inference/v1/models. First Qwen model, with its context when reported."""
    for m in (listing or {}).get("data", []):
        if is_qwen(m["id"]):
            return qwen_entry("magnitude", MAGNITUDE + "/inference/anthropic", m["id"], m.get("context_length"))
    return None

def qwen_local():
    """Local Qwen served by Ollama or LM Studio (one with a known loaded context first), or None.
    Magnitude (port 10100) is asked only when LM Studio does not answer at all, and takes its place in the list."""
    ollama = ollama_pick(get_json(OLLAMA + "/api/tags"), get_json(OLLAMA + "/api/ps"))
    native = get_json(LMSTUDIO + "/api/v0/models")
    compat = None if native is not None else get_json(LMSTUDIO + "/v1/models")
    lms = lmstudio_pick(native, compat)
    if native is None and compat is None:
        lms = magnitude_pick(get_json(MAGNITUDE + "/inference/v1/models"))
    found = [q for q in (ollama, lms) if q]
    return next((q for q in found if q["context"]), found[0] if found else None)

def agy_ok():
    """Antigravity CLI present. Its login cannot be checked without running a prompt: an expired one fails at audit time."""
    if not shutil.which("agy"):
        return False, "binary not found"
    if (r := run(["agy", "--version"])) is None or r.returncode != 0:
        return False, "--version failed"
    return True, "ok"

# Amazon Ergo straight from Bedrock's OpenAI-compatible endpoint with a Bedrock API key: no proxy, no SDK
ERGO_MODEL = "global.amazon.ergo-1.0"

def ergo_config():
    """Ergo is available when a Bedrock API key is set. No network call (the key is never sent at detection),
    and the key is never stored: audit.sh reads it from the environment at call time."""
    if not os.environ.get("AWS_BEARER_TOKEN_BEDROCK"):
        return None
    region = os.environ.get("OMEGA_ERGO_REGION") or "us-west-2"
    model = os.environ.get("OMEGA_ERGO_MODEL") or ERGO_MODEL
    # both reach a URL, a shell read and the ledger: plain characters only
    if not re.fullmatch(r"[a-z0-9-]+", region) or not re.fullmatch(r"[A-Za-z0-9._:/-]+", model):
        print("[omega] WARNING: invalid OMEGA_ERGO_REGION or OMEGA_ERGO_MODEL: ergo not available", file=sys.stderr)
        return None
    return {"url": "https://bedrock-runtime.%s.amazonaws.com/openai/v1" % region, "model": model}

def main_model():
    """Orchestrator model: OMEGA_MAIN_MODEL, else ~/.claude/settings.json 'model'."""
    m = os.environ.get("OMEGA_MAIN_MODEL")
    if not m:
        try:
            m = json.load(open(os.path.expanduser("~/.claude/settings.json"))).get("model", "")
        except Exception:
            m = ""
    return m.lower()

def delegate(main, qwen, prompt_bytes=0):
    """Model for non-orchestrator work: Qwen if the prompt fits, else Sonnet (Haiku if Sonnet already orchestrates)."""
    if qwen and qwen["max_prompt_bytes"] > 0 and prompt_bytes <= qwen["max_prompt_bytes"]:
        return "qwen"
    return "haiku" if "sonnet" in main else "sonnet"

def main():
    off = disabled()
    ok, why = (False, "disabled by the user") if "codex" in off else codex_ok()
    agy, agy_why = (False, "disabled by the user") if "antigravity" in off else agy_ok()
    qwen = None if "qwen" in off else qwen_local()
    mm = main_model()
    state = {
        "codex_available": ok,
        "codex_detail": why,
        # ChatGPT has no CLI: architect role always on the Claude persona (or codex if available)
        "chatgpt_available": False,
        "antigravity_available": agy,
        "antigravity_detail": agy_why,
        "ergo": None if "ergo" in off else ergo_config(),
        "disabled": sorted(off),
        "main_model": mm,
        "qwen": qwen,
        "delegate": delegate(mm, qwen, int(os.environ.get("OMEGA_PROMPT_BYTES") or 0)),
        "mode": "HYBRID_MULTI_MODEL" if ok else "CLAUDE_ISOLATED_FULL_STACK",
        "checked_at": datetime.datetime.now().isoformat(timespec="seconds"),
    }
    if os.environ.get("OMEGA_NOWRITE"):
        print(json.dumps(state)); return
    os.makedirs(".omega/ledger", exist_ok=True)
    os.makedirs(".omega/drafts", exist_ok=True)
    with open(".omega/PROVIDER_STATE.json", "w") as f:
        json.dump(state, f, indent=2)
    print(json.dumps(state, indent=2))

if __name__ == "__main__":
    main()
