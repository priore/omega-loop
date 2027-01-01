#!/usr/bin/env bash
# heavy.sh <run-timeout-seconds> <command...> — runs a heavy local job (image generation, TTS, VM boot, big build)
# under the machine-wide lock shared with local Qwen, so sessions of different projects never load the machine
# together. Waits while another job holds the lock or memory is short (not when Magnitude is the active local server:
# it manages memory itself), up to OMEGA_HEAVY_WAIT seconds (default 900).
# From 48 GiB of RAM, OMEGA_NEEDS=qwen|dt|dotnet|godot lets jobs of different kinds run together (see lib.sh).
# Exit: the command's status (its own 75 or 90 becomes 1: qwen_run reserves them), 124 on run timeout, 130 if
# interrupted, 75 if the wait expired, 90 if the lock cannot be used, 127 if the command is not found, 2 on bad usage. stdin is passed through; fd 3 is
# used internally, so the command does not get the caller's fd 3.
# A process the command detaches into its own session (a daemon, a VM helper) keeps the lock until it exits: do not
# wrap commands that leave one running. The memory check runs just before the lock is taken, not during the job.
# Other apps using LM Studio or Ollama directly are not seen. A job's own 124 or 130 looks like a run timeout or an
# interruption.
# Processes left in the command's process group are killed when it ends. Do not nest: the inner call would wait on the outer.
# shortcut: waiters poll with no queue order; add tickets if a session is seen starving.
set -u
O="$(cd "$(dirname "$0")" && pwd)"
. "$O/lib.sh"
QWEN_PROBES=0
if [ $# -lt 2 ] || ! [[ "$1" =~ ^[1-9][0-9]{0,5}$ ]]; then echo "usage: heavy.sh <run-timeout-seconds> <command...>" >&2; exit 2; fi
secs=$1; shift
type -P "$1" >/dev/null ||  # executables only: sh runs it, not this shell
  { echo "[heavy] command not found: $1" >&2; exit 127; }
wait_max="${OMEGA_HEAVY_WAIT:-900}"
[[ "$wait_max" =~ ^[0-9]{1,6}$ ]] || wait_max=900
LOG=$(mktemp "${TMPDIR:-/tmp}/omega-heavy.XXXXXX") || exit 1
trap 'rm -f "$LOG"' EXIT
exec 3>&1  # the job writes here; the messages of qwen_run go to $LOG
end=$((SECONDS + 10#$wait_max)); said=
while :; do
  QWEN_WAITING=$((SECONDS < end))
  qwen_run "$secs" sh -c 'exec "$@" >&3 3>&-' heavy "$@" >"$LOG"; rc=$?
  [ $rc = $QWEN_BUSY ] && [ $SECONDS -lt $end ] || break
  [ -n "$said" ] || { echo "[heavy] waiting up to ${wait_max}s: $(sed 's/^qwen //' "$LOG")" >&2; said=1; }
  sleep 2
done
sed 's/^qwen /[heavy] /' "$LOG" >&2
exit $rc
