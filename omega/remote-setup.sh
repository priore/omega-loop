#!/usr/bin/env bash
# Run on the SECOND Mac, by its user. Opens a persistent reverse tunnel to the main Mac (LaunchAgent com.omega.tunnel).
#   remote-setup.sh <main-host.local> <main-user> <main-host-public-key> <main-client-public-key> [port=2222]
#   remote-setup.sh remove
# /omega-remote on the main Mac prints the exact command. No sudo, no passwords; every change is listed and asked first.
# OMEGA_HOST_KEY replaces /etc/ssh/ssh_host_ed25519_key.pub (tests).
set -u
export LC_ALL=C
umask 077
label=com.omega.tunnel
mark=omega-remote-main
ssh_dir="$HOME/.ssh"
auth="$ssh_dir/authorized_keys"
key="$ssh_dir/omega_tunnel"
known="$ssh_dir/omega_tunnel_known_hosts"
agents="$HOME/Library/LaunchAgents"
plist="$agents/$label.plist"
domain="gui/$(id -u)"
die() { echo "remote-setup: $*" >&2; exit 1; }
usage() { echo "usage: remote-setup.sh <main-host.local> <main-user> <main-host-public-key> <main-client-public-key> [port=2222] | remove" >&2; exit 2; }
ask() { local a; printf '%s [y/N] ' "$1"; read -r a || a=; echo; case "$a" in y|Y|yes) return 0;; esac; return 1; }

# drop <grep -v arguments>: filters authorized_keys in place, so its mode, owner and a symlink stay as they are
drop() {
  local t="$auth.new.$$"
  grep -v "$@" "$auth" > "$t"; [ $? -le 1 ] || { rm -f "$t"; die "cannot rewrite $auth"; }
  cat "$t" > "$auth" || die "cannot rewrite $auth (the new content is in $t)"
  rm -f "$t"
}

if [ "${1:-}" = remove ] && [ $# = 1 ]; then
  ask "Stop the tunnel and delete $plist, $key(.pub), $known and the lines marked $mark in $auth?" || die "nothing changed"
  launchctl bootout "$domain/$label" >/dev/null 2>&1
  rm -f "$plist" "$key" "$key.pub" "$known"
  if [ -f "$auth" ] && grep -q " $mark\$" "$auth"; then
    drop " $mark\$"
  fi
  echo "Removed. On the main Mac delete the tunnel key line in ~/.ssh/authorized_keys and ~/.claude/omega/remote.conf."
  exit 0
fi

# every value ends up in ssh arguments, a key file or the plist: accept only the expected characters
[ $# = 4 ] || [ $# = 5 ] || usage
host=$1 user=$2 port=${5:-2222}
re_host='^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$'
re_user='^[A-Za-z0-9._][A-Za-z0-9._-]*$'
re_key='^ssh-ed25519 [A-Za-z0-9+/]+={0,2}( [A-Za-z0-9._@-]+)?$'
[[ $host =~ $re_host ]] || die "invalid main host name"
[[ $user =~ $re_user ]] || die "invalid main user name"
[[ $3 =~ $re_key ]] || die "invalid main host public key (expected one ssh-ed25519 line)"
[[ $4 =~ $re_key ]] || die "invalid main client public key (expected one ssh-ed25519 line)"
[[ $port =~ ^[1-9][0-9]{3,4}$ ]] && [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || die "invalid port (1024-65535)"
read -r _ host_b64 _ <<< "$3"
read -r _ client_b64 _ <<< "$4"

# before any write: an existing reverse tunnel (agent or running process, autossh included) is never doubled
# shortcut: a -R hidden in a script or ssh config is seen only while its process shows it
re_r='(^|[ ">])-[46AaCfNnqTv]*R([ "<0-9[]|$)|RemoteForward'
stop() { echo "A reverse SSH tunnel already exists: $1"; echo "Left as it is, nothing changed. Use that tunnel, or stop and remove it yourself, then run this again."; exit 1; }
# our own tunnel (recognised by its key) is not "another one"
running=$(ps -axww -o command= 2>/dev/null | grep -E '^([^ ]*/)?(auto)?ssh ' | grep -E -- "$re_r" | grep -vF -- "-i $key " | head -n 1)
[ -z "$running" ] || stop "running process: $running"
for f in "$agents"/*.plist; do
  [ -e "$f" ] && [ "$f" != "$plist" ] || continue
  txt=$(plutil -p "$f" 2>/dev/null) || txt=$(cat "$f" 2>/dev/null)
  ! { printf '%s\n' "$txt" | grep -q 'ssh' && printf '%s\n' "$txt" | grep -Eq -- "$re_r"; } || stop "$f"
done

nc -z 127.0.0.1 22 >/dev/null 2>&1 ||
  die "Remote Login is off on this Mac. Turn it on in System Settings > General > Sharing > Remote Login (only your user), then run this again."

cat <<TXT
This will, on this Mac:
  - let the main Mac log in to this account: add its public key to $auth (usable only through the tunnel)
  - create the tunnel key $key if missing (no passphrase)
  - save the main Mac's host key in $known
  - write and start $plist: it keeps port $port of the main Mac ($user@$host) connected to this Mac's SSH
On a company-managed Mac a persistent tunnel may break the company policy.
TXT
ask "Continue?" || die "nothing changed"

mkdir -p "$ssh_dir" "$agents" || die "cannot create folders"
# the same key already there without the restriction (added by hand): restrict it only if the user says so
if grep -F -- "$client_b64" "$auth" 2>/dev/null | grep -v '^#' | grep -qvF 'from="127.0.0.1,::1"'; then
  if ask "The main Mac's key is already in $auth and also works without the tunnel. Replace that line with a tunnel-only one?"; then
    drop -F -- "$client_b64"
  else echo "Left unrestricted."; fi
fi
if ! grep -qF -- "$client_b64" "$auth" 2>/dev/null; then
  [ ! -s "$auth" ] || [ -z "$(tail -c 1 "$auth")" ] || echo >> "$auth"  # never glue to an unterminated last line
  printf 'from="127.0.0.1,::1" ssh-ed25519 %s %s\n' "$client_b64" "$mark" >> "$auth" || die "cannot write $auth"
fi
[ -f "$key" ] || ssh-keygen -q -t ed25519 -N "" -C omega-tunnel -f "$key" </dev/null || die "cannot create $key"
printf 'omega-main ssh-ed25519 %s\n' "$host_b64" > "$known" || die "cannot write $known"

x() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
new=$(
  cat <<TXT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
TXT
  for a in /usr/bin/ssh -F /dev/null -N -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o "UserKnownHostsFile=\"$known\"" -o GlobalKnownHostsFile=/dev/null -o HostKeyAlias=omega-main -o ExitOnForwardFailure=yes \
    -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -R "127.0.0.1:$port:127.0.0.1:22" "$user@$host"; do
    printf '<string>%s</string>\n' "$(x "$a")"
  done
  cat <<TXT
</array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ThrottleInterval</key><integer>30</integer>
</dict></plist>
TXT
)
# unchanged and already loaded: leave the running tunnel alone
if [ "$new" != "$(cat "$plist" 2>/dev/null)" ] || ! launchctl print "$domain/$label" >/dev/null 2>&1; then
  printf '%s\n' "$new" > "$plist" || die "cannot write $plist"
  launchctl bootout "$domain/$label" >/dev/null 2>&1
  n=0
  until launchctl bootstrap "$domain" "$plist"; do  # bootout is asynchronous: the first try can fail
    n=$((n+1)); [ $n -lt 5 ] || die "launchctl could not start the tunnel: run this from Terminal in the desktop session of this Mac"
    sleep 1
  done
fi

host_key=$(cat "${OMEGA_HOST_KEY:-/etc/ssh/ssh_host_ed25519_key.pub}") || die "cannot read this Mac's SSH host key"
echo
echo "Done. Give these three lines to /omega-remote on the main Mac (public keys only):"
echo "user: $(id -un)"
echo "tunnel-key: $(cat "$key.pub")"
echo "host-key: $host_key"
