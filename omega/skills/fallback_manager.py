#!/usr/bin/env python3
"""Detects available providers. Runs on every run: Codex enabled later is picked up automatically.
Writes .omega/PROVIDER_STATE.json in the cwd (current repo)."""
import subprocess, json, os, shutil, datetime, urllib.request

def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=15)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None

def codex_ok():
    if not shutil.which("codex"):
        return False, "binary not found"
    if (r := run(["codex", "--version"])) is None or r.returncode != 0:
        return False, "--version failed"
    r = run(["codex", "login", "status"])
    if r is None or r.returncode != 0:
        return False, "not logged in (codex login)"
    return True, "ok"

# Both servers expose an Anthropic-compatible /v1/messages.
OLLAMA, LMSTUDIO = "http://localhost:11434", "http://localhost:1234"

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

def qwen_local():
    """Local Qwen served by Ollama or LM Studio (one with a known loaded context first), or None."""
    ollama = ollama_pick(get_json(OLLAMA + "/api/tags"), get_json(OLLAMA + "/api/ps"))
    native = get_json(LMSTUDIO + "/api/v0/models")
    lms = lmstudio_pick(native, None if native is not None else get_json(LMSTUDIO + "/v1/models"))
    found = [q for q in (ollama, lms) if q]
    return next((q for q in found if q["context"]), found[0] if found else None)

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
    ok, why = codex_ok()
    qwen, mm = qwen_local(), main_model()
    state = {
        "codex_available": ok,
        "codex_detail": why,
        # ChatGPT has no CLI: architect role always on the Claude persona (or codex if available)
        "chatgpt_available": False,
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
