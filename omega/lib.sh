# Shared shell helpers (sourced by audit.sh and subagent.sh).
# hard wall-clock cap: SIGKILL from a parent, because the child may trap or ignore SIGALRM
capped() { perl -e '$t=shift; $p=fork//die; exec @ARGV unless $p; $end=time+$t; while(waitpid($p,1)==0){ if(time>=$end){kill "KILL",$p; waitpid($p,0); exit 124} sleep 1 } exit($?&127 ? 1 : $?>>8)' "$@"; }
