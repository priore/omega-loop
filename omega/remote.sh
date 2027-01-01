#!/usr/bin/env bash
# remote.sh probe | tools | jobs | status [name] | result <name> | stop <name> | run <command...> | start <name> [command...]
# Runs non-urgent work on a second Mac reachable over SSH (for example a reverse tunnel), one job at a time. Config:
# one line of ssh arguments (default $O/remote.conf, or OMEGA_REMOTE_CONF), e.g. "-p 2222 user@127.0.0.1"; missing or
# empty = unconfigured. Commands run in the remote home; every remote script is one `bash -c <quoted>` argument.
# probe: `closed`, `busy load=L/N` or `free load=L/N` (busy = local lock held or remote busy); always exit 0.
# run: foreground, stdin passed through. start: background job, files in remote ~/omega-remote/jobs/<name>.{pid,log,exit};
#   the command comes from the arguments or from <git toplevel or cwd>/.omega/REMOTE ("name: command" lines; the file is
#   ignored when .omega is a symlink, .omega/.git exists or the file is tracked by git). jobs: names found there.
# A start job stays `running` (and keeps the remote busy) until every process left in its group has ended.
# status [name]: `<name> running|exit=N|dead` per job. result <name>: `exit=N` plus the last 30 log lines, exits N.
# Busy also means load above OMEGA_REMOTE_MAX_LOAD (default 1.5) per CPU; an unreadable load is not overloaded.
# stop <name>: TERM then KILL to the job's whole process group, writes exit=143, keeps the log; never waits for the busy
#   check or the local lock; unknown or ended job: says so, exit 0.
# tools: gate file (OMEGA_REMOTE_TOOLS or $O/remote.tools, lines name=on|off; names dotnet godot xcodebuild drawthings
#   qwen; everything allowed except qwen unless qwen=on). run/start refuse a command naming an off tool.
# Exit codes: 69 closed or unconfigured, 75 busy (or job still running for result), 77 tool off, 2 bad usage. A remote
# command's own 69/75/77 becomes 1. run/start hold a local lock so two sessions cannot both pass the remote busy check.
# Limits: the lock only coordinates sessions of this Mac; remote busy = dotnet build/test, headless Godot, xcodebuild or
# an unfinished start job.
set -u
O="$(cd "$(dirname "$0")" && pwd)"
conf="${OMEGA_REMOTE_CONF:-$O/remote.conf}"
tools_file="${OMEGA_REMOTE_TOOLS:-$O/remote.tools}"
lock="$O/state/remote.lock"
TOOLS="dotnet godot xcodebuild drawthings qwen"
args=()
line=
[ -r "$conf" ] && IFS= read -r line < "$conf"  # no trailing newline makes read fail but still fills line
[ -z "${line%$'\r'}" ] || read -r -a args <<< "${line%$'\r'}"
usage() { echo "usage: remote.sh probe | tools | jobs | status [name] | result <name> | stop <name> | run <command...> | start <name> [command...]" >&2; exit 2; }
ssh_() { ssh -o BatchMode=yes -o ConnectTimeout="${OMEGA_REMOTE_CONNECT:-8}" -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "$@"; }
q() { printf "'"; printf %s "$1" | sed "s/'/'\\\\''/g"; printf "'"; }
valid_name() { local LC_ALL=C; case "$1" in ''|*[!A-Za-z0-9_-]*) return 1;; esac; }
need_conf() { [ ${#args[@]} -gt 0 ] || { echo "[remote] not configured" >&2; exit 69; }; }
rsh() { ssh_ -n "${args[@]}" "bash -c $(q "$1")"; }  # only after need_conf

# no lingering build servers: they stay in the job's process group and would keep a finished .NET job "running"
PRE='export PATH="$HOME/.dotnet:$PATH" DOTNET_ROOT="$HOME/.dotnet" DOTNET_CLI_USE_MSBUILD_SERVER=0 MSBUILDDISABLENODEREUSE=1 UseSharedCompilation=false; '  # same environment for run and start
# a job is alive while its lockf holds <name>.lock: a pid reused after a reboot or kill cannot fake it
IFS= read -r -d '' ALIVE <<'EOF'
alive() { [ -e "$1.lock" ] || return 1; /usr/bin/lockf -k -s -t 0 "$1.lock" true 2>/dev/null; [ $? = 75 ]; }  # 75 = held
EOF
IFS= read -r -d '' BUSY <<'EOF'
busy=0
pgrep -f '[d]otnet (build|test)|[G]odot.*--headless|[x]codebuild' >/dev/null && busy=1
for f in "$HOME"/omega-remote/jobs/*.pid; do
  if [ -e "$f" ] && [ ! -e "${f%.pid}.exit" ] && alive "${f%.pid}"; then busy=1; fi
done
l=$(sysctl -n vm.loadavg 2>/dev/null | awk '{print $2}')
n=$(sysctl -n hw.ncpu 2>/dev/null | tr -d '[:space:]')
echo "$busy ${l:-?} ${n:-?}"
EOF
IFS= read -r -d '' STATUS <<'EOF'
d="$HOME/omega-remote/jobs"
one() {
  if [ -e "$d/$1.exit" ]; then echo "$1 exit=$(cat "$d/$1.exit")"
  elif [ -e "$d/$1.pid" ] && alive "$d/$1"; then echo "$1 running"
  elif [ -e "$d/$1.exit" ]; then echo "$1 exit=$(cat "$d/$1.exit")"  # finished between the two checks
  else echo "$1 dead"; fi
}
if [ -n "$N" ]; then
  if [ -e "$d/$N.exit" ] || [ -e "$d/$N.pid" ]; then one "$N"; else echo unknown; fi
else
  for f in "$d"/*.pid; do [ -e "$f" ] || continue; n=${f##*/}; one "${n%.pid}"; done
fi
exit 0
EOF
IFS= read -r -d '' RESULT <<'EOF'
d="$HOME/omega-remote/jobs"
done_() { echo "exit=$(cat "$d/$N.exit")"; tail -n 30 "$d/$N.log" 2>/dev/null; }
if [ -e "$d/$N.exit" ]; then done_
elif [ -e "$d/$N.pid" ]; then
  if alive "$d/$N"; then echo running
  elif [ -e "$d/$N.exit" ]; then done_  # finished between the two checks
  else echo dead; fi
else echo unknown; fi
exit 0
EOF
IFS= read -r -d '' STOP <<'EOF'
d="$HOME/omega-remote/jobs"
if [ ! -e "$d/$N.pid" ] && [ ! -e "$d/$N.exit" ]; then echo unknown; exit 0; fi
if [ -e "$d/$N.exit" ] || ! alive "$d/$N"; then echo ended; exit 0; fi
p=$(cat "$d/$N.pid" 2>/dev/null)
g=$(/bin/ps -o pgid= -p "$p" 2>/dev/null | tr -d ' ')
mine=$(/bin/ps -o pgid= -p $$ | tr -d ' ')
case "$g" in ''|*[!0-9]*|0|1) echo nogroup; exit 0;; esac
[ "$g" != "$mine" ] || { echo nogroup; exit 0; }
# signal only the job itself: a reused pid does not carry the job path on its command line
case "$(/bin/ps -ww -o command= -p "$p" 2>/dev/null) " in *" $d/$N "*) ;; *) echo ended; exit 0;; esac
alive "$d/$N" || { echo ended; exit 0; }  # the job lock must still be held at the moment of the signal
kill -TERM -- "-$g" 2>/dev/null
for _ in 1 2 3 4 5 6 7 8; do /usr/bin/pgrep -g "$g" >/dev/null || break; sleep 0.5; done
if /usr/bin/pgrep -g "$g" >/dev/null; then
  kill -KILL -- "-$g" 2>/dev/null
  for _ in 1 2 3 4 5 6; do /usr/bin/pgrep -g "$g" >/dev/null || break; sleep 0.5; done
fi
/usr/bin/pgrep -g "$g" >/dev/null && { echo survived; exit 0; }
echo 143 > "$d/$N.exit.tmp" && /bin/mv "$d/$N.exit.tmp" "$d/$N.exit" && echo stopped || echo nowrite
exit 0
EOF

# sets RB (0 free, 1 busy), RL (load), RN (cpus); returns 1 when closed
RB=; RL=; RN=
remote_info() {
  local out
  out=$(rsh "$ALIVE$BUSY" 2>/dev/null) || return 1
  read -r RB RL RN _ <<< "$out"
  # remote text reaches the session context: numbers only
  [[ $RL =~ ^[0-9]+([.,][0-9]+)?$ ]] || RL='?'
  [[ $RN =~ ^[0-9]+$ ]] || RN='?'
  case "$RB" in 0|1) ;; *) return 1;; esac
  # overloaded = load above OMEGA_REMOTE_MAX_LOAD (default 1.5) per CPU; an unreadable load is not overloaded
  local max=${OMEGA_REMOTE_MAX_LOAD:-1.5}
  [[ $max =~ ^[0-9]+([.,][0-9]+)?$ ]] || max=1.5
  if [ "$RB" = 0 ] && [[ $RL != '?' && $RN =~ ^[0-9]+$ ]]; then
    LC_ALL=C awk -v l="${RL/,/.}" -v n="$RN" -v m="${max/,/.}" 'BEGIN { exit !(l > m * n) }' && RB=1
  fi
  return 0
}

# prints on|off for tool $1
tool_state() {
  local d=on line k v
  [ "$1" = qwen ] && d=off
  if [ -r "$tools_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do  # the last line may lack a newline
      line=${line//[[:space:]]/}
      case "$line" in ''|'#'*) continue;; *=*) ;; *) continue;; esac
      k=${line%%=*}; v=${line#*=}
      if [ "$k" = "$1" ]; then case "$v" in on|off) d=$v;; esac; fi
    done < "$tools_file"
  fi
  echo "$d"
}
# prints the first switched-off tool the command $1 names; returns 1 when none
cmd_tool() {
  local t pat
  for t in $TOOLS; do
    case $t in
      dotnet) pat='dotnet';;
      godot) pat='godot';;
      xcodebuild) pat='xcodebuild';;
      drawthings) pat='draw[\\ _-]*things';;
      qwen) pat='(qwen[0-9.]*|lms|ollama)';;
    esac
    if printf '%s\n' "$1" | grep -Eiq "(^|[^[:alnum:]])($pat)(\$|[^[:alnum:]])"; then
      if [ "$(tool_state "$t")" = off ]; then echo "$t"; return 0; fi
    fi
  done
  return 1
}

# prints the path of the project jobs file; returns 1 when absent or untrusted (a cloned repo must not choose commands)
jobs_file() {
  local top f d out why="" repo=1
  if ! top=$(git rev-parse --show-toplevel 2>/dev/null); then
    top=$PWD; repo=0; d=$PWD
    while [ -n "$d" ]; do  # a repository git cannot read must not count as "no repository"
      [ ! -e "$d/.git" ] && [ ! -L "$d/.git" ] || { echo "[remote] .omega/REMOTE ignored: git check failed" >&2; return 1; }
      d=${d%/*}
    done
  fi
  f="$top/.omega/REMOTE"
  [ -e "$f" ] || [ -L "$f" ] || return 1
  if [ -L "$top/.omega" ] || [ -L "$f" ]; then why="symlink"
  elif [ -e "$top/.omega/.git" ] || [ -L "$top/.omega/.git" ]; then why=".omega/.git exists"
  elif [ ! -f "$f" ]; then return 1
  elif [ $repo = 1 ]; then
    if ! out=$(env -u GIT_LITERAL_PATHSPECS git -C "$top" ls-files -- ':(icase).omega/remote' 2>/dev/null); then why="git check failed"
    elif [ -n "$out" ]; then why="tracked by git"; fi
  fi
  [ -z "$why" ] || { echo "[remote] .omega/REMOTE ignored: $why" >&2; return 1; }
  echo "$f"
}
# prints "name<TAB>command" per valid line of the jobs file
job_entries() {
  local jf line l n c
  jf=$(jobs_file) || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    l=${line#"${line%%[![:space:]]*}"}
    case "$l" in ''|'#'*) continue;; esac
    n=${l%%:*}; c=${l#*:}
    [ "$n" != "$l" ] || continue
    valid_name "$n" || continue
    c=${c#"${c%%[![:space:]]*}"}
    [ -n "$c" ] || continue
    printf '%s\t%s\n' "$n" "$c"
  done < "$jf"
}
job_cmd() {
  local n c
  while IFS=$'\t' read -r n c; do
    if [ "$n" = "$1" ]; then printf '%s\n' "$c"; return 0; fi
  done < <(job_entries)
  return 1
}

case "${1:-}" in
  probe)
    [ $# = 1 ] || usage
    [ ${#args[@]} -gt 0 ] || { echo closed; exit 0; }
    remote_info || { echo closed; exit 0; }
    busy=$RB
    mkdir -p "$O/state"
    /usr/bin/lockf -k -s -t 0 "$lock" true 2>/dev/null || busy=1
    if [ "$busy" = 1 ]; then echo "busy load=$RL/$RN"; else echo "free load=$RL/$RN"; fi
    exit 0 ;;
  tools)
    [ $# = 1 ] || usage
    on=""; off=""
    for t in $TOOLS; do
      if [ "$(tool_state "$t")" = on ]; then on="$on${on:+, }$t"; else off="$off${off:+, }$t"; fi
    done
    echo "on: ${on:-none}; off: ${off:-none}"
    exit 0 ;;
  jobs)
    [ $# = 1 ] || usage
    names=$(job_entries | cut -f1 | tr '\n' ' ')
    names=${names% }
    [ -z "$names" ] || printf '%s\n' "$names"
    exit 0 ;;
  status)
    [ $# -le 2 ] || usage
    name=${2:-}
    [ -z "$name" ] || valid_name "$name" || usage
    need_conf
    out=$(rsh "N=$(q "$name")"$'\n'"$ALIVE$STATUS" 2>/dev/null) || { echo "[remote] closed" >&2; exit 69; }
    [ "$out" != unknown ] || { echo "[remote] unknown job $name" >&2; exit 1; }
    [ -z "$out" ] || printf '%s\n' "$out"
    exit 0 ;;
  result)
    [ $# = 2 ] || usage
    name=$2
    valid_name "$name" || usage
    need_conf
    out=$(rsh "N=$(q "$name")"$'\n'"$ALIVE$RESULT" 2>/dev/null) || { echo "[remote] closed" >&2; exit 69; }
    first=${out%%$'\n'*}
    case "$first" in
      unknown) echo "[remote] unknown job $name" >&2; exit 1 ;;
      running) echo "[remote] $name is still running" >&2; exit 75 ;;
      dead) echo "[remote] $name died without an exit code" >&2; exit 1 ;;
      exit=*)
        n=${first#exit=}
        case "$n" in ''|*[!0-9]*) n=1;; esac
        printf '%s\n' "$out"
        case "$n" in 69|75|77) n=1;; esac
        exit "$n" ;;
      *) echo "[remote] unexpected answer" >&2; exit 1 ;;
    esac ;;
  stop)
    [ $# = 2 ] || usage
    name=$2
    valid_name "$name" || usage
    need_conf
    # no busy check and no local lock: stopping must work on an overloaded remote and while a run holds the lock
    out=$(rsh "N=$(q "$name")"$'\n'"$ALIVE$STOP" 2>/dev/null) || { echo "[remote] closed" >&2; exit 69; }
    case "$out" in
      stopped) echo "[remote] stopped $name" ;;
      ended) echo "[remote] $name already ended" ;;
      unknown) echo "[remote] unknown job $name" ;;
      *) echo "[remote] could not stop $name ($out)" >&2; exit 1 ;;
    esac
    exit 0 ;;
  run|start)
    mode=$1; shift
    name=""
    if [ "$mode" = start ]; then
      [ $# -ge 1 ] || usage
      name=$1; shift
      valid_name "$name" || usage
      if [ $# -ge 1 ]; then cmd="$*"
      else cmd=$(job_cmd "$name") || { echo "[remote] no job $name in .omega/REMOTE" >&2; exit 2; }
      fi
    else
      [ $# -ge 1 ] || usage
      cmd="$*"
    fi
    [ -n "$cmd" ] || usage
    need_conf
    if off=$(cmd_tool "$cmd"); then echo "[remote] tool $off is off" >&2; exit 77; fi
    # the marker holds the pid of the run that took the lock (our grandparent, through lockf): an inherited one does not match
    if [ -z "${OMEGA_REMOTE_LOCKED:-}" ] || [ "$OMEGA_REMOTE_LOCKED" != "$(ps -o ppid= -p $PPID | tr -d ' ')" ]; then
      if [ "$mode" = start ]; then set -- start "$name" "$cmd"; else set -- run "$cmd"; fi
      mkdir -p "$O/state"
      OMEGA_REMOTE_LOCKED=$$ /usr/bin/lockf -k -s -t 0 "$lock" "$BASH" "$O/${0##*/}" "$@"; rc=$?
      [ $rc = 75 ] && echo "[remote] busy" >&2
      exit $rc
    fi
    remote_info || { echo "[remote] closed" >&2; exit 69; }
    [ "$RB" = 0 ] || exit 75
    if [ "$mode" = run ]; then
      ssh_ "${args[@]}" "bash -c $(q "$PRE"'cd "$HOME" || exit 1; '"$cmd")"; rc=$?
      case $rc in
        255) echo "[remote] connection lost" >&2; rc=69 ;;  # ssh's own status
        69|75|77) rc=1 ;;
      esac
      exit $rc
    fi
    inner='echo $$ > "$0.pid.tmp" && mv "$0.pid.tmp" "$0.pid" && { bash -c "$1"; rc=$?; g=$(/bin/ps -o pgid= -p $$); while /usr/bin/pgrep -g ${g// /} >/dev/null; do sleep 1; done; echo $rc > "$0.exit.tmp" && mv "$0.exit.tmp" "$0.exit"; }'
    # never unlink the lock (a holder of the old inode would no longer count): wait for it, 3 = still held; .pid appears under the lock
    script='mkdir -p "$HOME/omega-remote/jobs" && cd "$HOME" || exit 1; jp="$HOME/omega-remote/jobs/'$name'"
/usr/bin/lockf -k -t 5 "$jp.lock" true; [ $? != 75 ] || exit 3
rm -f "$jp.exit" "$jp.pid" "$jp.exit.tmp" "$jp.pid.tmp" || exit 1
set -m  # own process group, so a launch that times out can be killed whole
nohup /usr/bin/lockf -k -t 0 "$jp.lock" bash -c '"$(q "$inner")"' "$jp" '"$(q "$PRE$cmd")"' > "$jp.log" 2>&1 </dev/null &
p=$!
for _ in $(seq 200); do [ -e "$jp.pid" ] && exit 0; sleep 0.1; done
kill -KILL -- "-$p" 2>/dev/null
exit 1'
    rsh "$script"; rc=$?
    if [ $rc != 0 ]; then
      echo "[remote] start failed" >&2
      case $rc in 3) rc=75;; 255) rc=69;; 69|75|77) rc=1;; esac
      exit $rc
    fi
    echo "[remote] started $name"
    exit 0 ;;
  *) usage ;;
esac
