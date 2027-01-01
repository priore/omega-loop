#!/usr/bin/env bash
# vm.sh run [-i] <timeout-seconds> <command> | status | list | ip <type> <name> <cli>
# Runs a command in a Windows VM (Parallels, VMware Fusion or UTM) over SSH, only when needed: the VM is started for
# the command and suspended afterwards. Use it only when the work cannot be done on the Mac (a Visual Studio build).
# The command is ONE string for the guest shell (quote paths inside it). stdin reaches the guest only with -i.
# Config (lines key=value, `#` comments, never sourced; no keys or passwords): $O/vm.conf (VM on this Mac, or
# OMEGA_VM_CONF) and $O/vm.remote.conf (VM on the second Mac, or OMEGA_VM_REMOTE_CONF; ssh= as seen from that Mac).
#   type=parallels|vmware|utm  name=<VM name; for vmware the .vmx path>  ssh=<ssh arguments to reach the guest>
#   cli=<optional path of prlctl|vmrun|utmctl>
# Unless it fits the memory budget (48 GiB up, see take_locks), a VM never runs with Qwen or Draw Things on its host: the second Mac first (free start, locks
# with -t 0), else this Mac (waits up to 900 s for the locks qwen.lock and qwen.magnitude.lock), for as long as the VM
# is up. Draw Things is never quit. The lock is per host: a VM on the second Mac does not block this Mac.
# A VM that was already running is used and left running; one the user paused is not touched (75). Exit: the command's status (its own 69, 70, 75, 76, 77
# become 1), 124 on timeout, 69 not configured (or the connection to the second Mac dropped), 70 VM did not start or answer, 75 busy, 2 bad usage.
# The guest address may change (DHCP). When the configured ssh= has `-o HostKeyAlias=<alias>` and the configured address
# does not answer, the session tries the addresses `vm.sh ip` finds (hypervisor, then DHCP leases) with
# `-o HostName=<ip> -o StrictHostKeyChecking=yes`: only a host whose key is already saved under the alias is accepted.
# `ip` prints those candidates, one per line (OMEGA_VM_LEASES: lease files to read instead of the default ones).
# `__session` is internal: it runs on the host of the VM, takes the locks, and this file is copied to the second Mac.
# Limit: stdin of a tty is not passed to the guest.
set -u
O="$(cd "$(dirname "$0")" && pwd)"
PATH="$PATH:/usr/local/bin:/opt/homebrew/bin:$HOME/.magnitude/bin:$HOME/.lmstudio/bin"
usage() { echo "usage: vm.sh run [-i] <timeout-seconds> <command> | status | list | ip <type> <name> <cli>" >&2; exit 2; }
# the session's own `busy`: remote.sh rewrites a job's 75 to 1, so run maps this one back to 75
BUSY=76
say() { echo "[vm] $*" >&2; }
# A hung CLI must not keep the locks, a slow one (a big model loading) must not be killed. After CW seconds a command
# with a PING (shell test that its service is alive) keeps running while PING succeeds, up to CMAX seconds; three failed
# pings, or no PING, kill it (exit 124). It gets its own process group, so a child holding the output dies with it.
CW="${OMEGA_VM_CMD_WAIT:-300}"; [[ "$CW" =~ ^[1-9][0-9]{0,4}$ ]] || CW=300
CMAX="${OMEGA_VM_CMD_MAX:-3600}"; [[ "$CMAX" =~ ^[1-9][0-9]{0,4}$ ]] || CMAX=3600
# [x] keeps a pgrep -f ping from matching the watchdog's own command line, which carries the pattern
VM_PING="pgrep -f '[p]rl_vm_app|[v]mware-vmx|[Q]EMULauncher'"
PING=
LMS_PAT='LM Studio\.app/Contents/MacOS|(^|/)llmster( |$)'
MAG_PING='curl -s -m 5 http://localhost:10100/inference/v1/models'
lim() {
  perl -e '
    use POSIX ":sys_wait_h";
    my ($t, $max, $ping) = splice @ARGV, 0, 3; my $p = fork; defined $p or exit 125;
    if (!$p) { setpgrp; exec @ARGV; exit 127 }
    for my $s (qw(INT TERM HUP)) { $SIG{$s} = sub { kill $s, -$p } unless ($SIG{$s} || "") eq "IGNORE" }
    my $start = time; my $next = $start + $t; my $step = $t < 30 ? $t : 30; my $fails = 0;
    until (waitpid($p, WNOHANG) == $p) {
      select(undef, undef, undef, 0.1);
      next if time < $next;
      $next = time + $step;
      if ($ping ne "" && time - $start < $max) {
        $fails = system("/bin/sh", "-c", "($ping) >/dev/null 2>&1") == 0 ? 0 : $fails + 1;
        next if $fails < 3;
      }
      kill "KILL", -$p; exit 124;
    }
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$CW" "$CMAX" "${PING:-}" "$@"
}
# utmc <utmctl> <args>: utmctl needs the logged-in graphical session, so over SSH it runs there as a one-shot launchd job.
# utmctl exits 0 even on errors: callers judge the output or the VM state.
utmc() {
  [ -n "${SSH_CONNECTION:-}" ] || { lim "$@"; return; }
  local d label end rc
  d=$(mktemp -d "${TMPDIR:-/tmp}/omega-utm.XXXXXX") || return 1
  label="omega.utm.${d##*.}"
  { declare -f lim; printf 'CW=%q CMAX=%q PING=%q\nlim ' "$CW" "$CMAX" "${PING:-}"; printf '%q ' "$@"; printf '>%q 2>%q\necho $? >%q\n' "$d/out" "$d/err" "$d/rc"; } > "$d/run"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array><string>/bin/bash</string><string>%s</string></array><key>RunAtLoad</key><true/></dict></plist>\n' "$label" "$d/run" > "$d/job.plist"
  lim launchctl bootstrap "gui/$(id -u)" "$d/job.plist" >&2 || { lim launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1; say "cannot reach the graphical session (is the user logged in?)"; rm -rf "$d"; return 1; }
  end=$((SECONDS + (${#PING} ? CMAX : CW) + 5))
  until [ -s "$d/rc" ] || [ $SECONDS -ge $end ]; do sleep 1; done
  lim launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1
  cat "$d/out" 2>/dev/null; cat "$d/err" >&2 2>/dev/null
  rc=$(cat "$d/rc" 2>/dev/null); rm -rf "$d"
  return "${rc:-1}"
}

# read_conf <file>: sets C_type C_name C_ssh C_cli; returns 1 unless type, name and ssh are all valid
C_type=; C_name=; C_ssh=; C_cli=
read_conf() {
  C_type=; C_name=; C_ssh=; C_cli=
  [ -r "$1" ] || return 1
  local line k v
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case "$line" in ''|'#'*) continue;; *=*) ;; *) continue;; esac
    k=${line%%=*}; v=${line#*=}
    case "$k" in type) C_type=$v;; name) C_name=$v;; ssh) C_ssh=$v;; cli) C_cli=$v;; esac
  done < "$1"
  case "$C_type" in parallels|vmware|utm) ;; *) return 1;; esac
  [ -n "$C_name" ] && [ -n "$C_ssh" ] || return 1
  if [ -z "$C_cli" ]; then
    case "$C_type" in parallels) C_cli=prlctl;; vmware) C_cli=vmrun;; utm) C_cli=/Applications/UTM.app/Contents/MacOS/utmctl;; esac
  fi
}

# Parallels: `list` works in every edition, `status`, `start` and `suspend` only in Pro and Business
# pv_info <cli> <name> <field>: one field of `prlctl list -i`; fails when the VM cannot be read
pv_info() {
  local v; v=$(lim "$1" list -a -i "$2" 2>/dev/null) || return 1  # a failed or killed prlctl may still have printed
  v=$(printf '%s\n' "$v" | sed -n "s/^$3: //p" | head -1)
  [ -n "$v" ] && printf '%s\n' "$v"
}

# vm_running <type> <cli> <name>: 0 running, 1 not running, 2 the status command failed
vm_running() {
  local out
  case "$1" in
    parallels) out=$(pv_info "$2" "$3" State) || return 2; [ "$out" = running ] ;;
    vmware) out=$(lim "$2" list 2>/dev/null) || return 2; printf '%s\n' "$out" | grep -Fxq -- "$3" ;;
    utm) out=$(utmc "$2" status "$3") && [ -n "$out" ] || return 2; [ "$out" = started ] ;;
  esac
}
# vm_paused <type> <cli> <name>
vm_paused() {
  case "$1" in
    parallels) [ "$(pv_info "$2" "$3" State)" = paused ] ;;
    utm) [ "$(utmc "$2" status "$3")" = paused ] ;;
    *) return 1 ;;
  esac
}
# shortcut: RAM release of `utmctl suspend --save-state` is not verified, settle on the second Mac before relying on it
vm_suspend() {
  case "$1" in
    parallels) PING=$VM_PING lim "$2" suspend "$3" >&2 || guest_shutdown parallels "$2" "$3" ;;
    vmware) PING=$VM_PING lim "$2" suspend "$3" >&2 ;;
    utm) PING=$VM_PING utmc "$2" suspend "$3" --save-state >&2
      vm_released utm "$2" "$3" && return
      # some VMs cannot save state (utmctl still exits 0) and stay paused, holding RAM: resume and shut Windows down
      PING=$VM_PING utmc "$2" start "$3" >&2
      guest_shutdown utm "$2" "$3" ;;
  esac
}
# guest_off <type> <cli> <name>: powered off (a Parallels "suspended" does not count after a shutdown request)
guest_off() {
  if [ "$1" = parallels ]; then [ "$(pv_info "$2" "$3" State)" = stopped ]; else vm_released "$1" "$2" "$3"; fi
}
# guest_shutdown <type> <cli> <name>: Parallels Standard (and a UTM VM that cannot save state) cannot be suspended, so Windows is shut down over SSH
# (ssh arguments in the session's `sa`). Never forced: a program with unsaved work keeps the VM up, and the caller warns.
guest_shutdown() {
  local w="${OMEGA_VM_STOP_WAIT:-180}"; [[ "$w" =~ ^[0-9]{1,5}$ ]] || w=180
  local end=$((SECONDS + 10#$w))
  say "cannot suspend $3 from the command line, shutting Windows down"
  lim ssh -n -o BatchMode=yes -o ConnectTimeout=10 "${sa[@]}" 'shutdown /s /t 0' >&2 || say "shutdown not confirmed, waiting for $3 to stop"  # Windows may drop the line
  until guest_off "$1" "$2" "$3"; do
    [ $SECONDS -lt $end ] || return 1
    sleep 3
  done
}
# vm_start_parallels <cli> <name>: the CLI (Pro), else opening the VM in the app, which starts or resumes it
vm_start_parallels() {
  local now home verb=start
  now=$(pv_info "$1" "$2" State) || return 1
  [ "$now" != paused ] || verb=resume
  PING=$VM_PING lim "$1" "$verb" "$2" >&2 && return 0
  home=$(pv_info "$1" "$2" Home) || return 1
  home=${home%/}; home=${home%/config.pvs}
  say "opening $2 in the Parallels app"
  lim open "$home" >&2
}
# quit_parallels <cli>: closes the app once every VM is stopped or suspended; an unreadable list leaves it open
quit_parallels() {
  local out
  out=$(lim "$1" list -a -o status 2>/dev/null) || return 0
  [ -z "$(printf '%s\n' "$out" | sed 1d | grep -Ev '^(stopped|suspended) *$')" ] || return 0
  lim osascript -e 'quit app "Parallels Desktop"' >&2 || { say "could not quit the Parallels app"; return 0; }
  # prlctl fails while the app is closing: keep the turn until it is gone, at most 60 s
  local end=$((SECONDS + 60))
  while pgrep -x prl_client_app >/dev/null && [ $SECONDS -lt $end ]; do sleep 1; done
}
# vm_released <type> <cli> <name>: true only when the VM is positively out of RAM (paused is not)
vm_released() {
  local out
  case "$1" in
    parallels) out=$(pv_info "$2" "$3" State) || return 1; case "$out" in suspended|stopped) return 0;; esac; return 1 ;;
    vmware) out=$(lim "$2" list 2>/dev/null) || return 1; ! printf '%s\n' "$out" | grep -Fxq -- "$3" ;;
    utm) out=$(utmc "$2" status "$3") || return 1; [ "$out" = stopped ] ;;
  esac
}
# true only when the VM is positively released after the suspend, whatever the suspend command answered
vm_suspend_checked() {
  vm_suspend "$1" "$2" "$3"
  vm_released "$1" "$2" "$3"
}

# take_locks <dir> <wait-seconds> <type> <cli> <name>: flocks qwen.lock and qwen.magnitude.lock (the files heavy.sh and Qwen lock) on fds 8
# and 9 of this shell, so they last until it exits. Not through a lockf wrapper: SIGTERM/SIGHUP to the process group
# kills it and frees the lock while the VM is still being suspended. A flock belongs to the open file description, which
# the shell shares with perl through fds 8 and 9: it stays held after perl exits. Children that may leave a daemon get 8>&- 9>&-.
# On a function or case command that redirection is undone afterwards: bash keeps a close-on-exec copy of the fd, so the
# shell holds the lock all along (test_routing.py asserts it during a slow suspend).
# From 48 GiB, when the VM fits beside what is resident and running (mem.sh), fd 8 is qwen.lock shared and fd 9 is
# qwen.kind.vm.lock, holding the VM weight, so jobs that fit run beside it; sets keep=1. Else the two exclusive locks.
take_locks() {
  mkdir -p "$1" || return 1
  local end=$((SECONDS + $2)) share left=$2 big=0
  # shortcut: if the server of Magnitude starts after the VM, its model was not reserved
  while [ -f "$O/mem.sh" ] && . "$O/mem.sh" && mem_budget >/dev/null; do
    big=1
    exec 8>>"$1/qwen.lock" 9>>"$1/qwen.kind.vm.lock" || return 1  # reopening drops what a failed try had locked
    share=$(mem_share vm "$3" "$4" "$5" 8>&- 9>&-) || break  # under 48 GiB or unknown weights
    perl -e "$MEM_ADMIT_PL"'
      open(my $l, ">&=", 8) && open(my $v, "+>>&=", 9) or exit 1;
      my ($fits, undef, $own, $adm) = mem_admit($ARGV[0], $ARGV[1], $v) or exit 1;
      exit 75 if $fits < 0;
      exit 3 unless $fits;
      flock($l, LOCK_SH | LOCK_NB) && flock($v, LOCK_EX | LOCK_NB) or exit 75;
      truncate($v, 0); syswrite($v, "$own\n");' "$1" "$share"
    case $? in
      0) keep=1; return 0 ;;
      75) ;;
      *) exec 8>>"$1/qwen.lock" 9>>"$1/qwen.magnitude.lock" || return 1  # not fitting, or the admission failed
         # fd 9 gets 2 s: the admission of another job probes the Magnitude lock for an instant
         perl -MFcntl=:flock -e 'for (8, 9) { open(my $h, ">&=", $_) or exit 1; push @keep, $h; my $n = $_ == 9 ? 20 : 0;
             until (flock($h, LOCK_EX | LOCK_NB)) { exit 75 if $n-- <= 0; select(undef, undef, undef, 0.1) } }'
         case $? in 0) return 0 ;; 75) ;; *) return 1 ;; esac
         [ $SECONDS -ge $end ] || echo $$ > "$1/qwen.wait" ;;  # new shared jobs yield to us
    esac
    exec 8>&- 9>&-  # hold nothing while sleeping
    left=$((end - SECONDS))
    ((left > 0)) || return 75
    sleep $((left < 5 ? left : 5))
  done
  left=$((end - SECONDS)); ((left > 0)) || left=0
  exec 8>>"$1/qwen.lock" 9>>"$1/qwen.magnitude.lock" || return 1
  perl -MFcntl=:flock -e '
    $end = time + shift; ($big, $dir) = splice @ARGV, 0, 2;
    for (8, 9) {
      open(my $h, ">&=", $_) or exit 1; push @keep, $h;
      $n = $big && $_ == 9 ? 4 : 0;
      until (flock($h, LOCK_EX | LOCK_NB)) {
        exit 75 if time >= $end && $n-- <= 0;
        if ($big && time < $end) { open($w, ">", "$dir/qwen.wait") && print($w getppid(), "\n") && close($w) }
        select(undef, undef, undef, 0.5);
      }
    }' "$left" "$big" "$1"
}

# proc_up <pgrep args>: true when a process matches, false when none does; a failed pgrep ends the session
proc_up() {
  pgrep "$@" >/dev/null
  case $? in 0) return 0;; 1) return 1;; *) say "pgrep failed"; exit $BUSY;; esac
}

session() {
  [ $# = 9 ] || usage
  marker=$1; local lockdir=$2 wait=$3; type=$4; name=$5; cli=$6  # global: the EXIT trap reads them
  local sshs=$7 secs=$8 cmd=$9
  [[ "$secs" =~ ^[1-9][0-9]{0,5}$ ]] || usage
  sa=(); read -r -a sa <<< "$sshs"  # global: the cleanup may shut the guest down over it
  [ ${#sa[@]} -gt 0 ] || usage
  started=0; mag_ids=(); keep=0
  exec 3<&0 < /dev/null  # only the guest command reads the caller's stdin
  cleanup() {
    trap - EXIT
    trap '' INT TERM HUP PIPE  # a second signal or a dropped connection must not abort the suspend
    if [ "$started" = 1 ]; then
      if vm_suspend_checked "$type" "$cli" "$name" 8>&- 9>&-; then
        rm -f "$marker"
        [ "$type" != parallels ] || quit_parallels "$cli" 8>&- 9>&-
      else say "WARNING: could not suspend $name, it may still be running and using RAM"; mag_ids=(); fi  # no reload beside it
    elif [ ${#mag_ids[@]} -gt 0 ] && ! vm_released "$type" "$cli" "$name" 8>&- 9>&-; then
      say "$name is still up, the Magnitude models stay unloaded"; mag_ids=()  # a VM of the user's, never beside a model
    fi
    local id
    # the ${x[@]+...} form: bash 3.2 with set -u fails on an empty array
    for id in ${mag_ids[@]+"${mag_ids[@]}"}; do (trap - INT TERM HUP PIPE; PING=$MAG_PING lim magnitude models load "$id") >&2 8>&- 9>&-; done
  }
  trap cleanup EXIT
  trap 'exit 130' INT TERM HUP PIPE  # PIPE: a dropped remote connection still ends through cleanup
  take_locks "$lockdir" "$wait" "$type" "$cli" "$name"
  case $? in 0) ;; 75) say "busy: another heavy job holds the lock"; exit $BUSY;; *) say "cannot lock in $lockdir"; exit 70;; esac

  vm_running "$type" "$cli" "$name" 8>&- 9>&-; local st=$?
  [ $st != 2 ] || { say "cannot read the state of $name"; exit 70; }

  # paused without our marker: the user did it, and resuming would end with a suspend or a shutdown of their session.
  # Checked before the models are unloaded, so nothing changes; and again after, in case it was paused meanwhile
  user_paused() {
    [ $st = 1 ] && [ "$(cat "$marker" 2>/dev/null)" != "$type $name" ] && vm_paused "$type" "$cli" "$name" 8>&- 9>&-
  }
  ! user_paused || { say "$name is paused: resume or shut it down first"; exit $BUSY; }

  # Draw Things is never quit: busy means a connected client or CPU above 5%
  if [ $keep = 0 ] && proc_up -x DrawThings; then
    if command -v lsof >/dev/null && [ -n "$(lsof -nP -t -iTCP:7860 -sTCP:ESTABLISHED 2>/dev/null)" ]; then
      say "Draw Things is working"; exit $BUSY
    fi
    local pid
    for pid in $(pgrep -x DrawThings); do
      if top -l 2 -pid "$pid" -stats cpu 2>/dev/null | tail -1 | awk '{exit !($1+0 > 5)}'; then
        say "Draw Things is working"; exit $BUSY
      fi
    done
  fi

  # idle local models go away before the VM starts, unless they fit beside it (keep, see take_locks). Only running services are touched, and any failed
  # discovery, parse, stop or unload aborts before the VM starts (the cleanup loads the Magnitude models back)
  if [ $keep = 0 ] && proc_up -f "$LMS_PAT"; then
    command -v lms >/dev/null || { say "LM Studio is running but lms is missing, cannot unload it"; exit $BUSY; }
    local ps; ps=$(lim lms ps --json 2>/dev/null 8>&- 9>&-) || { say "cannot read the LM Studio state"; exit $BUSY; }
    local n; n=$(printf '%s' "$ps" | python3 -I -c 'import json,sys
t=sys.stdin.read().strip()
d=json.loads(t) if t else []
if not (isinstance(d, list) and all(isinstance(m, dict) for m in d)): sys.exit(1)
if any(m.get("status") == "generating" for m in d): sys.exit(3)
print(len(d))')
    case $? in 0) ;; 3) say "LM Studio is generating"; exit $BUSY;; *) say "cannot parse the LM Studio state"; exit $BUSY;; esac
    [ "$n" = 0 ] || PING="pgrep -f '[L]M Studio\.app/Contents/MacOS|(^|/)[l]lmster( |$)'" lim lms unload --all >&2 8>&- 9>&- || { say "cannot unload LM Studio"; exit $BUSY; }
  fi
  if [ $keep = 0 ] && { proc_up -x ollama || proc_up -x Ollama; }; then
    command -v ollama >/dev/null || { say "Ollama is running but ollama is missing, cannot unload it"; exit $BUSY; }
    if command -v lsof >/dev/null && [ -n "$(lsof -nP -t -iTCP:11434 -sTCP:ESTABLISHED 2>/dev/null)" ]; then
      say "Ollama is working"; exit $BUSY
    fi
    local ops m; ops=$(lim ollama ps 2>/dev/null 8>&- 9>&-) || { say "cannot read the Ollama state"; exit $BUSY; }
    case "$ops" in NAME*) ;; *) say "unexpected Ollama output"; exit $BUSY;; esac
    for m in $(printf '%s\n' "$ops" | awk 'NR>1{print $1}'); do
      PING="curl -s -m 5 http://localhost:11434/api/version" lim ollama stop "$m" >&2 8>&- 9>&- || { say "cannot stop Ollama model $m"; exit $BUSY; }
    done
  fi
  if [ $keep = 0 ] && curl -sf -m 2 -o /dev/null http://localhost:10100/inference/v1/models; then
    command -v magnitude >/dev/null || { say "Magnitude is running but magnitude is missing, cannot unload it"; exit $BUSY; }
    local mlist mready id
    mlist=$(lim magnitude models list --json 2>/dev/null 8>&- 9>&-) || { say "cannot list Magnitude models"; exit $BUSY; }
    mready=$(printf '%s' "$mlist" | python3 -I -c 'import json,sys
d=json.load(sys.stdin)
for m in (d["models"] if isinstance(d, dict) else d):  # an unexpected shape fails here and aborts
    r = (m.get("acquisitionState") or {}).get("residencyState") or {}
    if r.get("_tag") == "Ready": print(m["modelId"])') || { say "cannot parse the Magnitude model list"; exit $BUSY; }
    local ready=()
    while IFS= read -r id; do [ -z "$id" ] || ready+=("$id"); done <<< "$mready"
    for id in ${ready[@]+"${ready[@]}"}; do
      PING=$MAG_PING lim magnitude models stop "$id" >&2 8>&- 9>&- || { say "cannot stop Magnitude model $id"; exit $BUSY; }
      mag_ids+=("$id")  # only a model really stopped is loaded back
    done
  fi

  # read again: the user may have started it while the models were being unloaded
  vm_running "$type" "$cli" "$name" 8>&- 9>&-; st=$?
  [ $st != 2 ] || { say "cannot read the state of $name"; exit 70; }
  # a VM running without our marker belongs to the user; a marker is a plain flag, written only under the locks
  # the marker names its VM, so a leftover never claims another one after a config change
  [ ! -e "$marker" ] || [ "$(cat "$marker" 2>/dev/null)" = "$type $name" ] || rm -f "$marker"
  ! user_paused || { say "$name is paused: resume or shut it down first"; exit $BUSY; }
  if [ $st = 1 ] || [ -e "$marker" ]; then
    started=1
    mkdir -p "$(dirname "$marker")" && printf '%s\n' "$type $name" > "$marker" || { say "cannot write $marker"; exit 70; }
  fi
  if [ $st = 1 ]; then
    case "$type" in
      parallels) vm_start_parallels "$cli" "$name" ;;
      utm) PING=$VM_PING utmc "$cli" start "$name" >&2 ;;
      vmware) PING=$VM_PING lim "$cli" start "$name" nogui >&2 ;;
    esac 8>&- 9>&- || { say "cannot start $name"; exit 70; }
  fi

  local bw="${OMEGA_VM_BOOT_WAIT:-300}"; [[ "$bw" =~ ^[0-9]{1,5}$ ]] || bw=300
  local end=$((SECONDS + 10#$bw)) w hka=0 cip found last=0 stop cl n i off=0
  local after="${OMEGA_VM_SCAN_AFTER:-30}"; [[ "$after" =~ ^[0-9]{1,5}$ ]] || after=30
  local scan_at=$((SECONDS + 10#$after))
  for w in "${sa[@]}"; do case "$(printf '%s' "$w" | tr 'A-Z' 'a-z')" in *hostkeyalias=*) hka=1;; esac; done
  # the alias may also come from ~/.ssh/config
  [ $hka = 1 ] || ! lim ssh -G "${sa[@]}" 2>/dev/null 8>&- 9>&- </dev/null | grep -qi '^hostkeyalias ' || hka=1
  until (CW=30; lim ssh -n -o BatchMode=yes -o ConnectTimeout=5 "${sa[@]}" exit) >/dev/null 2>&1 8>&- 9>&-; do
    [ $last = 0 ] || { say "no SSH answer from $name after ${bw}s (run /omega-vm to check or reconfigure the VM)"; exit 70; }
    found=0
    # the address may have changed: only a host already saved under the alias passes. A normal boot is not slowed
    # down: first scan after a while (or at the deadline), then at most every 30 s, 30 s each
    if [ $hka = 1 ] && { [ $SECONDS -ge $scan_at ] || [ $SECONDS -ge $end ]; }; then
      cl=($(candidates "$type" "$name" "$cli")); n=${#cl[@]}; i=0
      stop=$((SECONDS + 30))  # the probes only: a slow hypervisor query must not use up their time
      # each scan goes on where the previous one stopped, so a long list of stale leases is covered entirely
      while [ $i -lt $n ] && [ $SECONDS -lt $stop ]; do
        cip=${cl[$(((off + i) % n))]}; i=$((i + 1))
        # these options come first: ssh keeps the first value of an option
        if (CW=30; lim ssh -n -o BatchMode=yes -o ConnectTimeout=3 -o "HostName=$cip" -o StrictHostKeyChecking=yes "${sa[@]}" exit) >/dev/null 2>&1 8>&- 9>&-; then
          sa=(-o "HostName=$cip" -o StrictHostKeyChecking=yes "${sa[@]}"); found=1; break
        fi
      done
      off=$((off + i))
      scan_at=$((SECONDS + 30))
    fi
    [ $found = 0 ] || break
    # past the deadline the configured address gets one last try
    if [ $SECONDS -ge $end ]; then last=1; else sleep 5; fi
  done

  perl -e 'alarm shift; exec @ARGV' "$secs" ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 "${sa[@]}" "$cmd" <&3 8>&- 9>&-
  local rc=$?
  case $rc in 142) rc=124;; 69|70|75|$BUSY|77) rc=1;; esac
  exit $rc
}

# run on this Mac
tmp=
run() {
  local fwd=0; [ "${1:-}" != -i ] || { fwd=1; shift; }
  [ $# = 2 ] || usage  # one string: a split command would lose its quoting
  local secs=$1 cmd=$2
  [[ "$secs" =~ ^[1-9][0-9]{0,5}$ ]] || usage
  local lok=0 rok=0
  read_conf "${OMEGA_VM_CONF:-$O/vm.conf}" && { lok=1; L_type=$C_type; L_name=$C_name; L_cli=$C_cli; L_ssh=$C_ssh; }
  read_conf "${OMEGA_VM_REMOTE_CONF:-$O/vm.remote.conf}" && { rok=1; R_type=$C_type; R_name=$C_name; R_cli=$C_cli; R_ssh=$C_ssh; }
  [ $lok = 1 ] || [ $rok = 1 ] || { say "not configured"; exit 69; }
  local state="${OMEGA_STATE_DIR:-$HOME/.claude/omega/state}" inp=/dev/null  # where lib.sh keeps the Qwen locks
  local marker="$state/vm.started"
  trap '[ -z "$tmp" ] || rm -f "$tmp"' EXIT
  trap 'exit 130' INT TERM HUP
  [ $fwd = 0 ] || [ ! -t 0 ] || { say "-i needs a pipe or a file on stdin"; exit 2; }
  if [ $fwd = 1 ]; then  # buffered: the remote attempt and the local fallback both need it
    tmp=$(mktemp "${TMPDIR:-/tmp}/omega-vm.XXXXXX") || exit 1
    cat > "$tmp"; inp=$tmp
  fi
  local rc=75
  if [ $rok = 1 ] && [ -f "$O/remote.sh" ]; then
    case "$("$BASH" "$O/remote.sh" probe 2>/dev/null </dev/null)" in
      free*)
        # optional on the other side (without it vm.sh always unloads), so a failed copy is not an error
        # a copy that fails must not leave an older mem.sh there; if even that cannot be removed, the VM runs here
        local memok=1
        { [ -f "$O/mem.sh" ] && "$BASH" "$O/remote.sh" run 'mkdir -p omega-remote && cat > omega-remote/mem.sh.new.$$ && mv omega-remote/mem.sh.new.$$ omega-remote/mem.sh' < "$O/mem.sh"; } ||
          "$BASH" "$O/remote.sh" run 'rm -f omega-remote/mem.sh' </dev/null || memok=0
        # copied under a temp name then moved: a session already running the old file keeps its inode
        if [ $memok = 0 ]; then :
        elif "$BASH" "$O/remote.sh" run 'mkdir -p omega-remote && cat > omega-remote/vm.sh.new.$$ && mv omega-remote/vm.sh.new.$$ omega-remote/vm.sh' < "$0"; then
          # the same two locks as the local run, taken by the remote session, no wait
          "$BASH" "$O/remote.sh" run 'bash omega-remote/vm.sh __session omega-remote/vm.started "${OMEGA_STATE_DIR:-$HOME/.claude/omega/state}" 0 '"$(printf '%q ' "$R_type" "$R_name" "$R_cli" "$R_ssh" "$secs" "$cmd")" < "$inp"
          rc=$?
          [ $rc != $BUSY ] || rc=75
          case $rc in 70|75|77) ;; *) exit $rc;; esac  # 69 too: the connection dropped, the command may have run
        else rc=$?; fi ;;
    esac
  fi
  [ $lok = 1 ] || exit $rc
  "$BASH" "$O/vm.sh" __session "$marker" "$state" 900 "$L_type" "$L_name" "$L_cli" "$L_ssh" "$secs" "$cmd" < "$inp"
  rc=$?
  [ $rc != $BUSY ] || rc=75
  exit $rc
}

status() {
  read_conf "${OMEGA_VM_CONF:-$O/vm.conf}" && {
    local s; vm_running "$C_type" "$C_cli" "$C_name"
    case $? in 0) s=running;; 1) s=stopped;; *) s=unknown;; esac
    echo "local $C_type $C_name ssh-configured $s"
  }
  read_conf "${OMEGA_VM_REMOTE_CONF:-$O/vm.remote.conf}" && echo "remote $C_type $C_name ssh-configured"
  exit 0
}

# list: one `type<TAB>name<TAB>cli` line per VM found on this host (used by setup.sh)
list() {
  local c apps="${OMEGA_VM_APPS:-/Applications}" n
  if c=$(command -v prlctl); then lim "$c" list -a -o name 2>/dev/null | sed -e 1d -e 's/ *$//' | while IFS= read -r n; do [ -z "$n" ] || printf 'parallels\t%s\t%s\n' "$n" "$c"; done; fi
  c="$apps/VMware Fusion.app/Contents/Public/vmrun"
  [ ! -x "$c" ] || for n in "$HOME/Virtual Machines.localized"/*/*.vmx; do [ ! -f "$n" ] || printf 'vmware\t%s\t%s\n' "$n" "$c"; done
  for c in "$apps"/*UTM*.app/Contents/MacOS/utmctl; do
    [ -x "$c" ] || continue
    utmc "$c" list | sed -nE 's/^[0-9A-Fa-f-]{36}[[:space:]]+[a-z]+[[:space:]]+//p' | while IFS= read -r n; do printf 'utm\t%s\t%s\n' "$n" "$c"; done
  done
}

# candidates <type> <name> <cli>: IPv4 addresses the guest may have, one per line, without duplicates: the hypervisor
# first, then the DHCP leases. Only strict dotted quads; loopback, link-local and 0.0.0.0 are dropped.
candidates() {
  local f files
  {
    case "$1" in
      utm) (CW=30; utmc "$3" ip-address "$2") 2>/dev/null 8>&- 9>&- ;;
      vmware) (CW=30; lim "$3" getGuestIPAddress "$2") 2>/dev/null 8>&- 9>&- ;;
      parallels) (CW=30; lim "$3" list -a -o ip "$2") 2>/dev/null 8>&- 9>&- ;;
    esac
    if [ -n "${OMEGA_VM_LEASES+x}" ]; then files=$OMEGA_VM_LEASES  # shortcut: paths with spaces are not supported here
    else files="/var/db/dhcpd_leases /var/db/vmware/vmnet-dhcpd-vmnet*.leases"; fi
    # only the leased address: a lease file also lists routers, DNS servers and netmasks
    for f in $files; do
      sed -nE -e 's/^[[:space:]]*ip_address=([^[:space:]]+).*/\1/p' -e 's/^[[:space:]]*lease[[:space:]]+([^[:space:]]+)[[:space:]]*[{].*/\1/p' "$f" 2>/dev/null
    done
  } | tr -s ' \t\r={};,"' '\n' | awk '
    $0 !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { next }
    { n = split($0, o, "."); for (i = 1; i <= 4; i++) if (o[i] !~ /^(0|[1-9][0-9]*)$/ || length(o[i]) > 3 || o[i] + 0 > 255) next }
    /^127\./ || /^169\.254\./ || $0 == "0.0.0.0" { next }
    !seen[$0]++ { print }'
}

case "${1:-}" in
  list) [ $# = 1 ] || usage; list; exit 0 ;;
  ip) [ $# = 4 ] || usage; candidates "$2" "$3" "$4"; exit 0 ;;
  run) shift; run "$@" ;;
  status) [ $# = 1 ] || usage; status ;;
  __session) shift; session "$@" ;;
  *) usage ;;
esac
