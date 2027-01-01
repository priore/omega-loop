#!/usr/bin/env python3
"""Self-check for the memory budget (mem.sh, lib.sh, vm.sh): python3 omega/skills/test_mem.py
Fake sysctl and tools in a temp PATH, temp state dir: no model is loaded and no real lock file is touched."""
import fcntl, json, os, shutil, subprocess, tempfile, time

omega = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GiB = 1 << 30
with tempfile.TemporaryDirectory() as t:
    for d in ("bin", "state", "dt", "o"):
        os.makedirs(t + "/" + d)
    for f in ("heavy.sh", "lib.sh", "mem.sh", "vm.sh"):
        shutil.copy(omega + "/" + f, t + "/o/" + f)
    fakes = {
        "sysctl": 'case "$2" in hw.memsize) echo "$FAKE_RAM";; esac',
        "pgrep": 'case "$*" in "-x DrawThings") [ -n "$FAKE_DT" ] && echo 1 || exit 1;; *M\\ Studio*) [ -n "$FAKE_LMS" ];; *) exit 1;; esac',
        "curl": 'case "$*" in *7860*) [ -n "$FAKE_DT" ] && cat "$FAKE_T/dt.json";; *10100*) [ -n "$FAKE_MAG" ];; *) exit 7;; esac',
        "magnitude": 'if [ "$2" = list ]; then cat "$FAKE_T/mag.json"; else echo "$2 $3" >> "$FAKE_T/calls"; fi',
        "lms": 'case "$1" in ps) echo "$FAKE_LMS";; *) echo "$1" >> "$FAKE_T/calls";; esac',
        "lsof": 'exit 1', "top": 'echo "$FAKE_CPU"',
        "ssh": 'for a; do l=$a; done; [ "$l" != slow ] || { touch "$FAKE_T/up"; while [ ! -e "$FAKE_T/go" ]; do sleep 0.1; done; }',
        "prlctl": 'case "$1 $3" in "list -i") printf "State: stopped\\n  memory size=8192Mb auto=on\\n";; *) echo STATUS; echo stopped;; esac',
        "open": 'exit 0', "osascript": 'exit 0',
    }
    for n, body in fakes.items():
        open(t + "/bin/" + n, "w").write("#!/bin/sh\n" + body + "\n")
        os.chmod(t + "/bin/" + n, 0o755)
    # sparse files: Draw Things weight = (4 + 4 + 0) GiB x 1.2 = 9830 MiB
    for f, size in (("flux_2_klein_4b_q8p.ckpt", 4 * GiB), ("qwen_3_4b_q8p.ckpt", 0),
                    ("qwen_3_4b_q8p.ckpt-tensordata", 4 * GiB), ("flux_2_vae_f16.ckpt", 0)):
        with open(t + "/dt/" + f, "w") as h:
            h.truncate(size)
    json.dump({"model": "flux_2_klein_4b_q8p.ckpt", "loras": []}, open(t + "/dt.json", "w"))
    def mag(tag, gib=24):
        json.dump({"models": [{"modelId": "local:qwen", "storageBytes": 30 * GiB,
                               "servingState": {"assessment": {"memory": {"totalRequiredBytes": gib * GiB}}},
                               "acquisitionState": {"residencyState": {"_tag": tag}}}]}, open(t + "/mag.json", "w"))
    mag("Stopped")
    base = {k: v for k, v in os.environ.items() if not k.startswith(("OMEGA_", "ANTHROPIC_"))}
    base.update(PATH=t + "/bin:" + os.environ["PATH"], HOME=t, FAKE_T=t, FAKE_RAM=str(64 * GiB), FAKE_DT="1", FAKE_MAG="1",
                FAKE_LMS="", FAKE_CPU="0.0", OMEGA_STATE_DIR=t + "/state", OMEGA_DT_MODELS=t + "/dt", OMEGA_HEAVY_WAIT="0",
                OMEGA_PROVIDERS_FILE=t + "/none", OMEGA_MIN_FREE_PCT="0")

    def env(ram=64, **e):
        return {**base, "FAKE_RAM": str(ram * GiB) if ram else "junk", **e}
    def sh(code, **e):
        return subprocess.run(["bash", "-c", '. "$0/o/mem.sh"; ' + code, t], env=env(**e), capture_output=True, text=True, timeout=60)

    # budget: nothing under 48 GiB or when unreadable
    assert [sh("mem_budget", ram=r).stdout.strip() for r in (32, 47, 48, 64, 0)] == ["", "", str(36 * 1024), str(48 * 1024), ""]
    assert sh("mem_dt").stdout.strip() == "9830"
    assert sh("mem_share dt").stdout.strip() == "dt 9830 49152 24576 qwen=0 other=0 dt=9830 vm=0"
    mag("Ready")
    assert "qwen=24576" in sh("mem_share dotnet").stdout  # resident and idle still counts
    mag("Stopped")
    assert sh("mem_share dt", FAKE_DT="").returncode != 0  # no current model: unknown
    assert sh("mem_share qwen", FAKE_MAG="").returncode != 0
    assert sh("mem_share dotnet", FAKE_LMS="junk").returncode != 0  # unreadable resident weight
    assert sh("mem_share bogus").returncode != 0

    def heavy(kind, cmd="true", **e):
        return subprocess.run(["bash", t + "/o/heavy.sh", "30", "sh", "-c", cmd], env=env(**e, **({"OMEGA_NEEDS": kind} if kind else {})),
                              capture_output=True, text=True, timeout=60)
    def hold(kind, **e):  # a running job, until release()
        for f in ("up", "go"):
            if os.path.exists(t + "/" + f):
                os.remove(t + "/" + f)
        p = subprocess.Popen(["bash", t + "/o/heavy.sh", "30", "sh", "-c", 'touch "$FAKE_T/up"; while [ ! -e "$FAKE_T/go" ]; do sleep 0.1; done'],
                             env=env(**e, **({"OMEGA_NEEDS": kind} if kind else {})), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        end = time.time() + 30
        while not os.path.exists(t + "/up"):
            assert p.poll() is None and time.time() < end
            time.sleep(0.05)
        return p
    def release(p):
        open(t + "/go", "w").close()
        assert p.wait(30) == 0

    for ram, together in ((32, False), (48, True), (64, True)):
        p = hold("dt", ram=ram)
        assert (heavy("dotnet", ram=ram).returncode == 0) is together, ram
        assert heavy("dt", ram=ram).returncode == 75  # same kind stays serialized
        assert heavy(None, ram=ram).returncode == 75  # exclusive jobs are kept out by shared holders
        release(p)
    p = hold(None)  # and shared jobs by an exclusive holder
    assert heavy("dotnet").returncode == 75
    release(p)
    p = hold("dt", ram=0)  # unreadable hw.memsize: exclusive
    assert heavy("dotnet").returncode == 75
    release(p)
    mag("Ready", 30)  # 48 GiB: 30 resident + 9.6 dt = 39.6 > 36
    p = hold("dt", ram=48)
    assert heavy("dotnet", ram=48).returncode == 75
    release(p)
    mag("Stopped")
    p = hold("dt", ram=48)  # the weight of a running job counts: 9.6 + 24 + ... > 36 only for a bigger Qwen
    assert heavy("qwen", ram=48).returncode == 0
    mag("Stopped", 30)
    assert heavy("qwen", ram=48).returncode == 75
    release(p)
    mag("Stopped")
    assert heavy("dt", 'test -z "${OMEGA_NEEDS:-}"').returncode == 0
    assert heavy("dt", "exit 75").returncode == 1  # exit codes unchanged
    # a Magnitude Qwen job (own lock) counts before its model is loaded
    mag("Stopped", 40)
    with open(t + "/state/qwen.magnitude.lock", "a") as h:
        fcntl.flock(h, fcntl.LOCK_EX)
        p = hold("dt", ram=48)  # does not fit: exclusive on qwen.lock, as today
        assert heavy("dotnet", ram=48).returncode == 75
        release(p)
    mag("Stopped")

    def qwen(**e):  # a Qwen client (QWEN_PROBES=1) while Draw Things works
        return subprocess.run(["bash", "-c", '. "$0/o/lib.sh"; qwen_run 30 true', t], env=env(**{"FAKE_CPU": "50.0", **e}),
                              capture_output=True, text=True, timeout=60)
    assert qwen().returncode == 0  # a Qwen client declares itself
    p = hold("dt")
    assert qwen(FAKE_CPU="0.0").returncode == 0 and qwen(ram=32, FAKE_CPU="0.0").returncode == 75
    release(p)
    r = qwen(ram=32); assert r.returncode == 75 and "Draw Things" in r.stdout, r
    mag("Stopped", 45)
    r = qwen(); assert r.returncode == 75 and "Draw Things" in r.stdout, r

    # vm.sh: models stay loaded only when VM (8+1 GiB) and residents fit; without mem.sh it unloads as before
    open(t + "/vm.conf", "w").write("type=parallels\nname=Win\nssh=u@guest\n")
    def vm(ram):
        if os.path.exists(t + "/calls"):
            os.remove(t + "/calls")
        r = subprocess.run(["bash", t + "/o/vm.sh", "run", "20", "x"], capture_output=True, text=True, timeout=60,
                           env=env(ram, FAKE_DT="", OMEGA_VM_CONF=t + "/vm.conf", OMEGA_VM_REMOTE_CONF=t + "/none", SSH_CONNECTION=""))
        assert r.returncode == 0, r
        return open(t + "/calls").read() if os.path.exists(t + "/calls") else ""
    unloaded = "stop local:qwen\nload local:qwen\n"
    mag("Ready", 24)
    assert [vm(32), vm(48), vm(64), vm(0)] == [unloaded, "", "", unloaded]
    mag("Ready", 30)  # 48: 30 + 9 > 36
    assert vm(48) == unloaded and vm(64) == ""

    def vm_up(ram, **e):  # a VM session whose guest command runs until release()
        for f in ("up", "go", "calls"):
            if os.path.exists(t + "/" + f):
                os.remove(t + "/" + f)
        e = {"FAKE_DT": "", "OMEGA_VM_CONF": t + "/vm.conf", "OMEGA_VM_REMOTE_CONF": t + "/none", "SSH_CONNECTION": "", **e}
        p = subprocess.Popen(["bash", t + "/o/vm.sh", "run", "60", "slow"], env=env(ram, **e), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        end = time.time() + 30
        while not os.path.exists(t + "/up"):
            assert p.poll() is None and time.time() < end
            time.sleep(0.05)
        return p
    mag("Stopped", 24)
    for ram, together in ((32, False), (48, True), (64, True)):
        p = vm_up(ram)
        assert (heavy("dotnet", ram=ram).returncode == 0) is together, ram
        assert (heavy("godot", ram=ram).returncode == 0) is together, ram
        assert (heavy("dt", ram=ram).returncode == 0) is together, ram
        assert (qwen(ram=ram, FAKE_CPU="0.0", FAKE_DT="").returncode == 0) is together, ram
        assert heavy(None, ram=ram).returncode == 75
        release(p)
    mag("Ready", 30)  # 64: 30 + 9 (VM, counted while up) + 9.6 (dt) > 48, dotnet still fits
    p = vm_up(64)
    assert heavy("dt").returncode == 75 and heavy("dotnet", FAKE_DT="").returncode == 0
    assert not os.path.exists(t + "/calls")  # nothing unloaded
    release(p)
    p = vm_up(48)  # 30 + 9 > 36: exclusive, models unloaded
    assert heavy("dotnet", ram=48).returncode == 75
    release(p)
    mag("Stopped", 24)
    p = hold("dt")  # a running job that fits does not delay the VM
    q = vm_up(64)
    release(q)
    release(p)
    # Draw Things working: refused under 48 GiB, allowed when it fits
    for ram, rc in ((32, 75), (64, 0)):
        r = subprocess.run(["bash", t + "/o/vm.sh", "run", "20", "x"], capture_output=True, text=True, timeout=60,
                           env=env(ram, FAKE_CPU="50.0", OMEGA_VM_CONF=t + "/vm.conf", OMEGA_VM_REMOTE_CONF=t + "/none", SSH_CONNECTION=""))
        assert r.returncode == rc, (ram, r)
    # Qwen weight without Magnitude: the largest LM Studio Qwen GGUF x1.3, shards added, not for Ollama
    g = t + "/.lmstudio/models/pub/Qwen"
    os.makedirs(g)
    for f, gib in (("qwen-a-00001-of-00002.gguf", 5), ("qwen-a-00002-of-00002.gguf", 5), ("qwen-b.gguf", 8), ("mmproj-qwen.gguf", 40)):
        with open(g + "/" + f, "w") as h:
            h.truncate(gib * GiB)
    assert sh("mem_qwen 0", FAKE_MAG="").stdout.strip() == str(13 * 1024)
    assert sh("mem_qwen 0", FAKE_MAG="", ANTHROPIC_BASE_URL="http://localhost:11434").returncode != 0
    shutil.rmtree(t + "/.lmstudio")
    # lib.sh sourced by a bare name does not pick up a mem.sh of the current folder
    r = subprocess.run(["bash", "-c", 'cd "$0/o" && . lib.sh && ! type mem_share >/dev/null 2>&1', t], env=env()); assert r.returncode == 0
    mag("Stopped", 24)

    def probe(code):  # holds the Magnitude lock shared for an instant, as an admission does
        h = open(t + "/state/qwen.magnitude.lock", "a")
        fcntl.flock(h, fcntl.LOCK_SH)
        p = subprocess.Popen(code, env=env(FAKE_DT="", ANTHROPIC_BASE_URL="http://localhost:10100/x", OMEGA_VM_CONF=t + "/vm.conf"),
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        time.sleep(0.7)
        h.close()
        out = p.communicate(timeout=60)
        assert p.returncode == 0, (code, out)
    probe(["bash", "-c", '. "$0/o/lib.sh"; qwen_run 30 true', t])
    mag("Ready", 45)  # does not fit: vm.sh takes the exclusive locks, with no wait
    probe(["bash", t + "/o/vm.sh", "__session", t + "/state/vm.started", t + "/state", "0", "parallels", "Win", "prlctl", "u@guest", "20", "x"])
    mag("Stopped", 24)

    # a busy admission lock: exclusive, not a hang
    with open(t + "/state/qwen.mem.lock", "a") as h:
        fcntl.flock(h, fcntl.LOCK_EX)
        p = hold("dotnet")
        fcntl.flock(h, fcntl.LOCK_UN)
        assert heavy("godot").returncode == 75
        release(p)

    # a waiting exclusive job is not starved: new shared jobs yield to it
    p = hold("dt")
    w = subprocess.Popen(["bash", t + "/o/heavy.sh", "30", "true"], env=env(OMEGA_HEAVY_WAIT="60"), stderr=subprocess.DEVNULL)
    end = time.time() + 30
    while not os.path.exists(t + "/state/qwen.wait"):
        assert time.time() < end
        time.sleep(0.1)
    r = heavy("dotnet"); assert r.returncode == 75 and "waiting" in r.stderr, r
    release(p)
    assert w.wait(30) == 0
    os.utime(t + "/state/qwen.wait", (1, 1))  # an old marker is ignored
    assert heavy("dotnet").returncode == 0
    # shared dotnet jobs leave no build server behind
    assert heavy("dotnet", 'test "$MSBUILDDISABLENODEREUSE,$UseSharedCompilation" = 1,false').returncode == 0
    assert heavy(None, 'test -z "${MSBUILDDISABLENODEREUSE:-}"').returncode == 0

    # a waiter that did not fit, and marked itself, gets in on its next try once free (same shell)
    def same_shell(code, **e):
        return subprocess.run(["bash", "-c", '. "$0/o/lib.sh"; QWEN_PROBES=0; ' + code, t], env=env(**e), capture_output=True, text=True, timeout=60)
    os.utime(t + "/state/qwen.wait", (1, 1))
    p = hold("dt")
    r = same_shell('QWEN_WAITING=1; OMEGA_NEEDS=bogus qwen_run 5 true; [ $? = 75 ] || exit 9; touch "$FAKE_T/go"\n'
                   'while ! OMEGA_NEEDS=dotnet qwen_run 5 true; do sleep 0.2; [ $SECONDS -lt 10 ] || exit 8; done')
    assert r.returncode == 0 and "waiting" not in r.stdout, r
    assert p.wait(30) == 0
    assert heavy("dotnet").returncode == 75  # another shell still yields to that fresh marker
    # a Magnitude job that fails on its lock does not mark
    os.utime(t + "/state/qwen.wait", (1, 1))
    with open(t + "/state/qwen.magnitude.lock", "a") as h:
        fcntl.flock(h, fcntl.LOCK_EX)
        r = same_shell('QWEN_PROBES=1; QWEN_WAITING=1; qwen_run 5 true', ANTHROPIC_BASE_URL="http://localhost:10100/x")
        assert r.returncode == 75 and os.stat(t + "/state/qwen.wait").st_mtime == 1, r

    # non-Qwen resident models count on top of the Qwen weight (resident or estimated)
    mag("Stopped", 24)
    lms = json.dumps([{"modelKey": "llama-3", "sizeBytes": 10 * GiB}])  # x1.3 = 13 GiB
    assert "qwen=0 other=13312 " in sh("mem_share qwen", FAKE_LMS=lms, FAKE_DT="").stdout
    for e, rc in (({"FAKE_LMS": ""}, 0), ({"FAKE_LMS": lms}, 75)):  # 48: 24 + 13 > 36
        p = hold("godot", ram=48, FAKE_DT="")
        assert heavy("qwen", ram=48, FAKE_DT="", **e).returncode == rc
        release(p)
    p = vm_up(48, FAKE_LMS=lms)  # 9 + 24 + 13 > 36: exclusive
    assert heavy("godot", ram=48, FAKE_DT="").returncode == 75
    release(p)

    # prlctl list -i as this Mac prints it (Parallels 26.5.0)
    real = "Hardware:\n  cpu cpus=4 auto=on VT-x accl=high mode=64 type=arm\n  memory size=8192Mb auto=on\n  video adapter-type=parallels size=0Mb\n  memory_quota auto=yes\n"
    open(t + "/real.txt", "w").write(real)
    r = sh('p() { cat "$FAKE_T/real.txt"; }; mem_lim() { "$@"; }; mem_vm parallels p W'); assert r.stdout.strip() == "9216", r
    # a UTM VM name is never expanded as a pattern
    u = t + "/Library/Containers/c/Data/Documents/Win.utm"
    os.makedirs(u)
    open(u + "/config.plist", "w").write('<?xml version="1.0"?><plist version="1.0"><dict><key>System</key><dict><key>MemorySize</key><integer>4096</integer></dict></dict></plist>')
    assert sh("mem_vm utm x Win").stdout.strip() == "5120"
    assert sh("mem_vm utm x 'W*'").returncode != 0

    # vm.sh waiting for the exclusive locks leaves the admission lock free
    mag("Ready", 45)
    p = hold("dt")
    v = subprocess.Popen(["bash", t + "/o/vm.sh", "__session", t + "/state/vm.started", t + "/state", "30", "parallels", "Win", "prlctl", "u@guest", "20", "x"],
                         env=env(FAKE_DT="", OMEGA_VM_CONF=t + "/vm.conf"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(3)
    with open(t + "/state/qwen.mem.lock", "a") as h:
        for _ in range(20):
            try:
                fcntl.flock(h, fcntl.LOCK_EX | fcntl.LOCK_NB); break
            except OSError:
                time.sleep(0.1)
        else:
            raise AssertionError("admission lock held")
    assert v.poll() is None
    release(p)
    assert v.wait(60) == 0
    # an exclusive fallback that cannot open a lock is an error (70), not busy (75)
    os.remove(t + "/state/qwen.magnitude.lock")
    os.mkdir(t + "/state/qwen.magnitude.lock")
    r = subprocess.run(["bash", t + "/o/vm.sh", "__session", t + "/state/vm.started", t + "/state", "5", "parallels", "Win", "prlctl", "u@guest", "20", "x"],
                       env=env(FAKE_DT="", OMEGA_VM_CONF=t + "/vm.conf"), capture_output=True, text=True, timeout=60)
    assert r.returncode == 70, r
    os.rmdir(t + "/state/qwen.magnitude.lock")

    mag("Ready", 30)
    os.remove(t + "/o/mem.sh")
    assert vm(64) == unloaded
    assert heavy("dt").returncode == 0  # lib.sh without mem.sh
print("ok")
