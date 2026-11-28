#!/usr/bin/env python3
"""Self-check for the Qwen context budget: python3 omega/skills/test_routing.py"""
import os
import json, shutil, subprocess, tempfile
from fallback_manager import delegate, lmstudio_pick, max_prompt_bytes, ollama_pick

os.environ.pop("OMEGA_QWEN_MAX_BYTES", None)
assert max_prompt_bytes(78336) == 91392
assert max_prompt_bytes(None) == max_prompt_bytes(4096)
loaded = {"data": [{"id": "qwen-a", "state": "not-loaded"},
                   {"id": "qwen-b", "state": "loaded", "loaded_context_length": 30000}]}
q = lmstudio_pick(loaded, None)
assert q["model"] == "qwen-b" and q["context"] == 30000
assert lmstudio_pick({"data": [{"id": "qwen-a", "state": "not-loaded"}]}, None)["context"] is None
assert lmstudio_pick({"data": []}, None) is None
assert lmstudio_pick({"data": [{"id": "qwen-embedding", "state": "loaded"}]}, None) is None
tags = {"models": [{"name": "qwen-x"}, {"name": "qwen-y"}]}
assert ollama_pick(tags, {"models": [{"name": "qwen-y", "context_length": 8000}]})["context"] == 8000
assert ollama_pick(tags, None)["context"] is None
assert lmstudio_pick(None, {"data": [{"id": "qwen-c"}]})["context"] is None
assert delegate("opus", q, q["max_prompt_bytes"]) == "qwen"
assert delegate("opus", q, q["max_prompt_bytes"] + 1) == "sonnet"
assert delegate("claude-sonnet", q, 10**6) == "haiku"
# audit.sh guards, with a stub detector so that no model is ever called
omega = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with tempfile.TemporaryDirectory() as t:
    shutil.copytree(omega, t + "/o")
    stub = {"mode": "HYBRID_MULTI_MODEL", "qwen": {"url": "http://127.0.0.1:1", "model": "q", "max_prompt_bytes": 100}}
    open(t + "/o/skills/fallback_manager.py", "w").write(
        "import os\ns=%r\nif not os.environ.get('OMEGA_NOWRITE'): open('.omega/PROVIDER_STATE.json','w').write(s)\nprint(s)\n" % json.dumps(stub))
    os.makedirs(t + "/.omega/drafts"); os.makedirs(t + "/.omega/ledger")
    open(t + "/.omega/drafts/latest.diff", "w").write("x" * 500)
    def audit(**env):
        r = subprocess.run([t + "/o/audit.sh", "1"], cwd=t, capture_output=True, text=True, env={**{k: v for k, v in os.environ.items() if not k.startswith("OMEGA_")}, **env})
        assert r.returncode == 2 and '"REJECTED"' in r.stdout, r
        return r.stderr
    assert "unknown provider 'bogus'" in audit(OMEGA_AUDIT_ORDER="bogus")
    assert "qwen excluded" in audit(OMEGA_AUDIT_ORDER="qwen")
    assert "qwen excluded" in open(t + "/.omega/ledger/DECISIONS.log").read()
    audit(OMEGA_AUDIT_ORDER="qwen", OMEGA_AUDIT_RISK="low")
    assert "over budget" in open(t + "/.omega/ledger/DECISIONS.log").read()

# capped: SIGKILL even if the child ignores SIGALRM
r = subprocess.run(["bash", "-c", '. "$0/lib.sh"; capped 1 perl -e \'$SIG{ALRM}="IGNORE"; sleep 30\'', omega], timeout=15)
assert r.returncode == 124
print("ok")
