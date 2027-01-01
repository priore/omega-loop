# Shared shell helpers (sourced by audit.sh and subagent.sh).
# without a slash the folder of this file is unknown: never source a mem.sh of the current one, run without it
case "${BASH_SOURCE[0]}" in */*) [ ! -f "${BASH_SOURCE[0]%/*}/mem.sh" ] || . "${BASH_SOURCE[0]%/*}/mem.sh" ;; esac
# State shared by every session on this machine: the Qwen lock and the per-session block markers.
STATE_DIR="${OMEGA_STATE_DIR:-$HOME/.claude/omega/state}"
SID="${CLAUDE_CODE_SESSION_ID:-nosession}"
BLOCK="$STATE_DIR/qwen.blocked.${SID//\//_}"
# Providers switched off by the user: providers.json (machine-wide, see providers.sh) plus OMEGA_DISABLED (this run)
PROVIDERS_FILE="${OMEGA_PROVIDERS_FILE:-$HOME/.claude/omega/providers.json}"
provider_disabled() {
  # any whitespace separates names, as in fallback_manager.disabled()
  case " $(printf '%s' "${OMEGA_DISABLED:-}" | LC_ALL=C tr '[:space:]' ' ') " in *" $1 "*) return 0 ;; esac
  [ -f "$PROVIDERS_FILE" ] || return 1
  python3 -I -c 'import json,sys
try:
    d=json.load(open(sys.argv[1])).get("disabled",[])
    assert isinstance(d,list) and all(isinstance(n,str) for n in d), "\"disabled\" is not a list of names"
except Exception as e: print("[omega] WARNING: unreadable %s (%s): no provider disabled" % (sys.argv[1], e), file=sys.stderr); sys.exit(1)
sys.exit(sys.argv[2] not in d)' "$PROVIDERS_FILE" "$1"
}

# capped_run <seconds> <command...>: runs the command in its own process group and SIGKILLs the whole group
# at the cap, at the end, if the wrapper is interrupted and if the calling script ($$, not a subshell) dies
# (a plain kill of audit.sh reaches neither its $(...) subshells nor this wrapper). Exit: the command's status, 124 on timeout, 130 if
# interrupted. Callers must send stdout to a file, not a pipe: a descendant that left the group could keep a pipe
# open past the cap.
# shortcut: a descendant that calls setsid/setpgrp leaves the group and survives the kill; upgrade to an OS
# sandbox (sandbox-exec / bwrap) if a provider is seen doing it.
capped_run() {
  local secs="$1"; shift
  [[ "$secs" =~ ^[1-9][0-9]{0,5}$ ]] || secs=900
  perl -MPOSIX -e '
    $t = shift; $owner = shift;
    # signals stay blocked until $p is known, so the handler can never miss the group it must kill
    $m = POSIX::SigSet->new(SIGINT, SIGTERM, SIGHUP); sigprocmask(SIG_BLOCK, $m);
    $SIG{$_} = sub { kill "KILL", -$p; exit 130 } for qw(INT TERM HUP);
    $p = fork // die;
    unless ($p) { setpgrp(0, 0); $SIG{$_} = "DEFAULT" for qw(INT TERM HUP); sigprocmask(SIG_UNBLOCK, $m); exec @ARGV; exit 127 }
    setpgrp($p, $p);
    $SIG{ALRM} = sub { kill "KILL", -$p; exit 124 }; alarm $t;
    sigprocmask(SIG_UNBLOCK, $m);
    until (waitpid($p, WNOHANG) == $p) {
      unless (kill 0, $owner) { kill "KILL", -$p; exit 130 }
      select(undef, undef, undef, 0.5);
    }
    $st = $?; kill "KILL", -$p;
    exit($st & 127 ? 1 : $st >> 8)' "$secs" "$$" "$@"
}
# qwen_run exit codes that are not Qwen failures
QWEN_BUSY=75
QWEN_SKIP=90
QWEN_PROBES=1  # 0 in heavy.sh: its jobs are not Qwen clients, so a busy local server does not concern them
QWEN_WAITING=0  # 1 in heavy.sh while it will retry a busy job

# true if Qwen failed earlier in this session. Without a session id the block expires after 4 hours.
qwen_blocked() {
  [ "${OMEGA_QWEN_RETRY:-0}" = 1 ] && rm -f "$BLOCK"
  [ -f "$BLOCK" ] || return 1
  [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] || [ -z "$(find "$BLOCK" -mmin +240)" ]
}
qwen_block() {
  if ! { mkdir -p "$STATE_DIR" && echo "$(date +%FT%T) $1" > "$BLOCK"; }; then
    echo "[omega] WARNING: cannot write $BLOCK, Qwen is NOT blocked: leave it out of the next runs" >&2
    return 1
  fi
  find "$STATE_DIR" -name 'qwen.blocked.*' -mtime +7 -exec rm -f {} + 2>/dev/null || true  # old sessions
}

# qwen_settings <url> <context> [file-read max]: claude --settings JSON for a local Qwen call. The env block of
# ~/.claude/settings.json overrides the process environment, so the local call passes its variables this way.
qwen_settings() {
  python3 -I -c 'import json,sys
d={"ANTHROPIC_BASE_URL":sys.argv[1],"ANTHROPIC_AUTH_TOKEN":"local","ANTHROPIC_API_KEY":"","CLAUDE_CODE_MAX_CONTEXT_TOKENS":sys.argv[2]}
if len(sys.argv)>3: d["CLAUDE_CODE_FILE_READ_MAX_OUTPUT_TOKENS"]=sys.argv[3]
print(json.dumps({"env":d}))' "$@"
}

# true when the machine is short of memory: macOS pressure above normal, or free memory under OMEGA_MIN_FREE_PCT
# percent (default 10, 0 disables the check). A probe that cannot be read does not block.
ram_short() {
  local min="${OMEGA_MIN_FREE_PCT:-10}" level free
  [[ "$min" =~ ^[0-9]{1,2}$ ]] || min=10
  ((10#$min)) || return 1
  level=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)
  free=$(sysctl -n kern.memorystatus_level 2>/dev/null)
  [ -n "$free" ] || free=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if (t && a != "") print int(a*100/t)}' /proc/meminfo 2>/dev/null)
  [[ "$level" =~ ^[0-9]+$ ]] && ((10#$level > 1)) && return 0
  [[ "$free" =~ ^[0-9]+$ ]] && ((10#$free < 10#$min))
}

# true if Draw Things is busy: a client is connected to its API port (idle clients count: safe side) or its CPU is
# above 5% over a 1s sample. Not running = not busy. Draw Things and Qwen never run together (except with Magnitude).
dt_busy() {
  local pid; pid=$(pgrep -x DrawThings | head -1); [ -n "$pid" ] || return 1
  if command -v lsof >/dev/null && [ -n "$(lsof -nP -t -iTCP:7860 -sTCP:ESTABLISHED 2>/dev/null)" ]; then return 0; fi
  top -l 2 -pid "$pid" -stats cpu 2>/dev/null | tail -1 | awk '{exit !($1+0 > 5)}'
}

# heavy.sh jobs (Draw Things and others): when memory is short because LM Studio keeps idle models loaded, unload them.
# One perl process takes the machine lock, checks `lms ps` and unloads while still holding it: a Qwen job (always under
# the lock) can never start between the check and the unload. A held lock, an unreadable `lms ps` or a model that is
# generating means: do not unload.
lms_free_ram() {
  command -v lms >/dev/null || return 1
  perl -e '
    use Fcntl qw(:flock);
    open($f, ">>", $ARGV[0]) or exit 1;
    flock($f, LOCK_EX|LOCK_NB) or exit 1;
    $SIG{ALRM} = sub { kill "KILL", $kid if $kid; exit 1 };  # a hung lms is killed, then the lock is released
    alarm 40;
    $kid = open($p, "-|") // exit 1;
    unless ($kid) { open(STDERR, ">", "/dev/null"); exec "lms", "ps", "--json"; exit 127 }
    { local $/; $ps = <$p> } close $p; exit 1 if $?;
    exit 1 unless $ps =~ /\S/ && $ps !~ /^\s*\[\s*\]\s*$/;
    open($j, "|-", "python3", "-I", "-c", "import json,sys\ntry: d=json.load(sys.stdin)\nexcept Exception: sys.exit(1)\nsys.exit(0 if isinstance(d,list) and d and not any(isinstance(m,dict) and m.get(\"status\")==\"generating\" for m in d) else 1)") or exit 1;
    print $j $ps; close $j; exit 1 if $?;
    print STDERR "[omega] unloading idle LM Studio models to free RAM\n";
    alarm 120;  # the unload is bounded too; the lock stays held until lms is dead or done
    $kid = fork // exit 1;
    unless ($kid) { exec "lms", "unload", "--all"; exit 127 }
    waitpid($kid, 0); exit($? == 0 ? 0 : 1)' "$STATE_DIR/qwen.lock" >/dev/null
}

# magnitude_active: true when Magnitude is the active local server: LM Studio on 1234 does not answer and Magnitude on 10100 does.
magnitude_active() {
  ! curl -sf -m 2 -o /dev/null http://localhost:1234/v1/models && curl -sf -m 2 -o /dev/null http://localhost:10100/inference/v1/models
}

# qwen_run <seconds> <command...>: one heavy local job (Qwen, or anything run through heavy.sh) at a time on this
# machine, with a hard wall-clock cap. Short of memory counts as busy: nothing is started, except under Magnitude
# (heavy.sh too: magnitude_active), which manages memory itself.
# Lock: kernel flock, inherited by the child, so it lasts exactly as long as the job and can never go stale.
# Cap: SIGKILL to the whole process group (the child may trap SIGALRM or spawn processes).
# Exit: the command's status, 124 on timeout, 130 if interrupted, QWEN_BUSY if another job holds the lock
# or memory is short.
# Magnitude (URL on :10100, QWEN_PROBES != 0) manages memory itself: its Qwen skips the memory and Draw Things
# checks, runs beside Godot, Draw Things and heavy.sh jobs, and takes its own lock (one Magnitude job at a time).
# From 48 GiB of RAM (see mem.sh), a job of a known kind (Qwen clients: qwen; others: OMEGA_NEEDS=qwen|dt|dotnet|godot): when the job fits the memory budget it
# takes qwen.lock shared plus qwen.kind.<kind>.lock, so different kinds run together and exclusive holders still
# exclude them. No kind, not fitting or unknown weights: the exclusive lock. An exclusive job that waits touches
# qwen.wait, and new shared jobs yield to it.
qwen_run() {
  local secs="$1"; shift
  # digits only and not zero, otherwise perl would expire the job at once
  if ! [[ "$secs" =~ ^[0-9]{1,6}$ ]] || ((10#$secs == 0)); then
    echo "[omega] invalid Qwen timeout '$secs', using 900" >&2; secs=900
  fi
  command -v "$1" >/dev/null || { echo "qwen skipped: command not found: $1"; return $QWEN_SKIP; }
  mkdir -p "$STATE_DIR" || return $QWEN_SKIP
  local magnitude=0 lock="$STATE_DIR/qwen.lock"
  if [ "$QWEN_PROBES" != 0 ] && [[ "${ANTHROPIC_BASE_URL:-}" == *:10100* ]]; then magnitude=1; lock="$STATE_DIR/qwen.magnitude.lock"; fi
  if ram_short && [ "$magnitude" = 0 ] && ! { [ "$QWEN_PROBES" = 0 ] && magnitude_active; }; then
    { [ "$QWEN_PROBES" = 0 ] && lms_free_ram && sleep 2 && ! ram_short; } ||
      { echo "qwen busy: the machine is short of memory"; return $QWEN_BUSY; }
  fi
  local server=""; [ "$QWEN_PROBES" = 0 ] || server="${ANTHROPIC_BASE_URL:-}"
  local share="" nofit="" needs="${OMEGA_NEEDS:-}"
  [ "$QWEN_PROBES" = 0 ] || needs=qwen  # a Qwen client is always of kind qwen
  if [ -n "$needs" ] && [ "$magnitude" = 0 ] && type mem_share >/dev/null 2>&1; then
    share=$(mem_share "$needs") || share=""
  fi
  # Draw Things runs outside the lock: Qwen never starts while it works (not with Magnitude, nor when both fit)
  if [ "$QWEN_PROBES" != 0 ] && [ "$magnitude" = 0 ] && dt_busy; then
    nofit="qwen busy: Draw Things is working"
    [ -n "$share" ] || { echo "$nofit"; return $QWEN_BUSY; }
  fi
  # the lock cannot see other LM Studio clients: ask the server too
  if [[ "$server" == *:1234* ]] && command -v lms >/dev/null; then
    local ps rc probe="${OMEGA_PROBE_TIMEOUT:-5}"
    [[ "$probe" =~ ^[1-9][0-9]{0,2}$ ]] || probe=5  # perl would treat anything else as no limit
    ps=$(perl -e 'alarm shift; exec @ARGV' "$probe" lms ps --json 2>/dev/null); rc=$?
    [ $rc != 142 ] || { echo "qwen skipped: lms ps did not answer"; return $QWEN_SKIP; }  # 142 = SIGALRM
    if printf '%s' "$ps" | grep -q '"status"[[:space:]]*:[[:space:]]*"generating"'; then
      echo "qwen busy: LM Studio is generating for another client"; return $QWEN_BUSY
    fi
  fi
  # Ollama reports no busy state: an open connection to it means another client (an idle one counts too: safe side)
  case "$server" in *:11434*)
    if command -v lsof >/dev/null && [ -n "$(lsof -nP -t -iTCP:11434 -sTCP:ESTABLISHED 2>/dev/null)" ]; then
      echo "qwen busy: another client is connected to Ollama"; return $QWEN_BUSY
    fi ;;
  esac
  local big=""  # from 48 GiB: "big", or "wait" for a caller that retries
  if type mem_budget >/dev/null 2>&1 && mem_budget >/dev/null; then big=big; [ "$QWEN_WAITING" = 0 ] || big=wait; fi
  perl -e "${MEM_ADMIT_PL:-}"'
    use Fcntl qw(:flock);
    use POSIX ();
    ($lock, $busy, $skip, $t, $share, $nofit, $big) = splice @ARGV, 0, 7;
    delete $ENV{OMEGA_NEEDS};  # a nested job must not inherit the kind of this one
    $^F = 1000;  # keep the lock descriptor open across exec
    unless (open($fh, ">>", $lock)) { print "qwen skipped: cannot open $lock: $!\n"; exit $skip }
    $fits = 0;
    ($dir = $lock) =~ s{/[^/]*$}{};
    if ($share ne "") {
      ($fits, $mine, $own, $adm) = mem_admit($dir, $share) or do { print "qwen skipped: cannot lock beside $lock\n"; exit $skip };
    }
    if ($fits < 0) { print "qwen busy: an exclusive job is waiting\n"; exit $busy }
    if ($fits) {
      # shortcut: other build daemons (and a Magnitude server started later, not budgeted) can outlive the job
      @ENV{"MSBUILDDISABLENODEREUSE", "UseSharedCompilation"} = (1, "false") if $share =~ /^dotnet /;
      unless (flock($fh, LOCK_SH | LOCK_NB) && flock($mine, LOCK_EX | LOCK_NB)) { print "qwen busy: another job holds the lock\n"; exit $busy }
      truncate($mine, 0); syswrite($mine, "$own\n");
    } else {
      close $adm if $adm;  # the exclusive attempts need no admission: do not hold up the others
      if ($nofit ne "") { print "$nofit\n"; exit $busy }
      # the admission of another job probes the Magnitude lock for an instant: do not call that busy
      $tries = $big && $lock =~ /magnitude/ ? 20 : 0;
      until (flock($fh, LOCK_EX | LOCK_NB)) {
        if ($tries-- <= 0) {
          if ($big eq "wait" && $lock !~ /magnitude/) { open($w, ">", "$dir/qwen.wait") && print($w getppid(), "\n") && close($w) }
          print "qwen busy: another job holds the lock\n"; exit $busy
        }
        select(undef, undef, undef, 0.1);
      }
    }
    close $adm if $adm;
    $SIG{$_} = sub { $got = 1 } for qw(TERM INT HUP);  # set before fork: no window without a handler
    # watchdog pipe: only this wrapper keeps the write end, so end-of-file means the wrapper is gone
    pipe($alive, $hold) or die "pipe: $!\n";
    $p = fork // die;
    unless ($p) {
      setpgrp(0, 0);
      $job = $$;
      # the job starts its own watchdog before running, so there is no unwatched moment;
      # double fork: the job never sees a child it did not create
      $mid = fork // POSIX::_exit($skip);
      unless ($mid) {
        POSIX::_exit(0) if fork // POSIX::_exit(1);
        setpgrp(0, 0);                                      # survive the kill of the job group
        close $_ for $hold, $fh, *STDIN, *STDOUT, *STDERR;  # hold neither the lock nor the output pipe
        # a byte means the wrapper already cleaned up (the group id may be reused: do not touch it);
        # end of file without it means the wrapper died
        kill "KILL", -$job unless sysread($alive, $x, 1);
        POSIX::_exit(0);
      }
      waitpid($mid, 0);
      POSIX::_exit($skip) if $?;                            # no watchdog, no job
      close $alive; close $hold;
      exec @ARGV; POSIX::_exit(127);
    }
    close $alive;
    setpgrp($p, $p);
    sub stop { kill "KILL", -$p; waitpid($p, 0); syswrite($hold, "x"); exit shift }
    $end = time + $t;
    while (waitpid($p, 1) == 0) { stop(130) if $got; stop(124) if time >= $end; select(undef, undef, undef, 0.2) }
    $st = $?;
    kill "KILL", -$p;  # leftovers of a finished job would keep the lock
    syswrite($hold, "x");  # tell the watchdog there is nothing left to do
    $rc = $st & 127 ? 1 : $st >> 8;
    # busy and skip are reserved: coming from the job they are plain failures
    exit($rc == $busy || $rc == $skip ? 1 : $rc)
  ' "$lock" "$QWEN_BUSY" "$QWEN_SKIP" "$secs" "$share" "$nofit" "$big" "$@"
}
