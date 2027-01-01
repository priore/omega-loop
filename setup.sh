#!/usr/bin/env bash
# Guided setup: checks the dependencies and configures a Windows VM. Run after install.sh, as often as you like.
# Every installation and every file it writes is asked first (default: no). No passwords are asked or stored.
# The only manual step is one PowerShell block to paste into Windows: without OpenSSH the Mac cannot get in.
set -u
DEST="${OMEGA_SETUP_DIR:-$HOME/.claude/omega}"
APPS="${OMEGA_SETUP_APPS:-/Applications}"
say() { printf '%s\n' "$*"; }
ask() { local a; printf '%s [y/N] ' "$1"; read -r a || a=; say ""; case "$a" in y|Y|yes) return 0;; esac; return 1; }
prompt() { printf '%s: ' "$1"; read -r REPLY || REPLY=; say ""; }
have() { command -v "$1" >/dev/null 2>&1; }

deps() {
  say "== Dependencies =="
  local c missing=() pk=()
  for c in python3 git perl curl ssh ssh-keygen claude; do have "$c" || missing+=("$c"); done
  if [ ${#missing[@]} = 0 ]; then say "Required: all present."
  else
    say "Required and missing: ${missing[*]}"
    for c in "${missing[@]}"; do case "$c" in python3) pk+=(python);; git|curl|perl) pk+=("$c");; ssh|ssh-keygen) pk+=(openssh);; claude) pk+=(claude-code);; esac; done
    if ! have brew; then say "Install Homebrew (https://brew.sh), then run setup.sh again."
    elif ask "Install them with Homebrew (brew install ${pk[*]})?"; then brew install "${pk[@]}" || say "Installation failed."; fi
  fi
  if ! have codex; then
    if have npm; then ! ask "Optional: install the Codex CLI (second reviewer)?" || npm install -g @openai/codex || say "Installation failed."
    else say "Optional: Codex CLI needs npm (https://github.com/openai/codex)."; fi
  fi
  if [ ! -d "$APPS/LM Studio.app" ] && ! have ollama; then
    if have brew; then ! ask "Optional: install LM Studio (local Qwen)?" || brew install --cask lm-studio || say "Installation failed."
    else say "Optional: LM Studio (https://lmstudio.ai)."; fi
  fi
  [ -d "$APPS/Draw Things.app" ] || say "Optional: Draw Things (images) from the Mac App Store: https://drawthings.ai"
}

# on <command>: runs it on the Mac that hosts the VM, stdin passed through
on() { if [ "$HOST" = remote ]; then bash "$DEST/remote.sh" run "$1"; else bash -c "$1"; fi; }

# the guest block has one source, shared with /omega-vm; only the public key is put in
ps_block() {
  local t k
  t=$(cat "$DEST/guest/windows-setup.ps1") || return 1
  k=$(printf '%s' "$1" | tr -d "'")
  printf '%s\n' "${t//__OMEGA_PUBKEY__/$k}"
}

vm() {
  say "== Windows VM =="
  ask "Configure a Windows VM (only needed for Visual Studio C#/C++ builds)?" || return 0
  HOST=local
  if [ -s "$DEST/remote.conf" ]; then ! ask "Is the VM on the second Mac?" || HOST=remote; fi
  local conf="$DEST/vm.conf" list
  if [ "$HOST" = remote ]; then
    conf="$DEST/vm.remote.conf"
    list=$(on 'mkdir -p omega-remote && cat > omega-remote/vm.sh.new.$$ && mv omega-remote/vm.sh.new.$$ omega-remote/vm.sh && bash omega-remote/vm.sh list' < "$DEST/vm.sh") ||
      { say "The second Mac is closed or busy. Try again later."; return 1; }
  else list=$(bash "$DEST/vm.sh" list); fi
  [ -n "$list" ] || { say "No VM found (Parallels, VMware Fusion or UTM). Create one, then run setup.sh again."; return 1; }
  local n=0 type name cli
  while IFS=$'\t' read -r type name cli; do n=$((n+1)); say "  $n) $name ($type)"; done <<< "$list"
  prompt "Number of the VM"
  [[ "$REPLY" =~ ^[1-9][0-9]?$ ]] && [ "$REPLY" -le $n ] || { say "No VM chosen."; return 1; }
  IFS=$'\t' read -r type name cli <<< "$(printf '%s\n' "$list" | sed -n "${REPLY}p")"
  [ ! -e "$conf" ] || ask "$conf already exists. Replace it?" || return 0

  ask "Create the SSH key ~/.ssh/omega_vm on that Mac, if missing? (no passphrase: whoever can use your account there can enter the VM)" || return 0
  local out pub
  out=$(on 'umask 077; mkdir -p "$HOME/.ssh" && { [ -f "$HOME/.ssh/omega_vm" ] || ssh-keygen -q -t ed25519 -N "" -f "$HOME/.ssh/omega_vm" </dev/null >&2; } && cat "$HOME/.ssh/omega_vm.pub"' </dev/null) ||
    { say "Cannot create the key."; return 1; }
  pub=$(printf '%s\n' "$out" | sed -n 1p)
  say ""
  say "Start Windows, open PowerShell as administrator and paste this block:"
  say ""
  ps_block "$pub" || { say "Windows script missing: run install.sh again."; return 1; }
  say ""
  say "It ends by printing the user name (after the \\) and the IP address."
  local ip user dip=
  # offered as default only when it is the single known address: a stale lease could belong to another host
  if [ "$HOST" = remote ]; then dip=$(on 'bash omega-remote/vm.sh ip '"$(printf '%q ' "$type" "$name" "$cli")" </dev/null 2>/dev/null) || dip=
  else dip=$(bash "$DEST/vm.sh" ip "$type" "$name" "$cli" </dev/null 2>/dev/null) || dip=; fi
  [[ "$dip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || dip=
  prompt "IP address of Windows${dip:+ [$dip] (Enter only if Windows printed the same)}"; ip=$REPLY
  [ -n "$ip" ] || ip=$dip
  prompt "Windows user name"; user=$REPLY
  [[ "$ip" =~ ^[A-Za-z0-9.-]+$ && "$user" =~ ^[A-Za-z0-9._][A-Za-z0-9._-]*$ ]] || { say "Invalid address or user name (no spaces)."; return 1; }
  # the alias ties the saved host key to the VM, not to its address, so a new address still passes the key check
  local alias="omega-vm-$(printf '%s' "$name" | tr -cd 'A-Za-z0-9_-')-$(printf '%s' "$name" | cksum | cut -d' ' -f1)"  # never empty or shared
  local args="-i ~/.ssh/omega_vm -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o HostKeyAlias=$alias $user@$ip" err
  # accept-new saves the host key even when the login then fails: remember whether the alias was already known
  local known=0  # ssh-keygen -F: 0 known, 1 not known, anything else (connection dropped) leaves known_hosts alone
  # without the file ssh-keygen exits 255, so test it first
  on "[ -f ~/.ssh/known_hosts ] && ssh-keygen -F $alias >/dev/null 2>&1" </dev/null || known=$?
  say "Testing the connection..."
  if err=$(on "ssh -n -o BatchMode=yes -o ConnectTimeout=8 $(printf '%q ' $args) hostname 2>&1" </dev/null); then
    say "Connected: $err"
    args=${args/StrictHostKeyChecking=accept-new/StrictHostKeyChecking=yes}  # key saved: never trust a new one again
  else
    case "$err" in
      *"Permission denied"*) say "Windows refused the key: paste the whole block again, and check the user name.";;
      *"timed out"*|*refused*|*"No route"*) say "No answer: is Windows on, is the IP right, did the block end without errors?";;
      *) say "Connection failed: $err";;
    esac
    # a host that refused us (a stale lease) must not stay saved as this VM
    [ $known != 1 ] || on "ssh-keygen -R $alias >/dev/null 2>&1" </dev/null || :
    [ $known -le 1 ] || say "If Windows was not the host at that address, run: ssh-keygen -R $alias"
    ask "Save the configuration anyway?" || return 1
  fi
  ask "Write $conf?" || return 0
  printf 'type=%s\nname=%s\ncli=%s\nssh=%s\n' "$type" "$name" "$cli" "$args" > "$conf" && say "Saved. Sessions opened from now on use the VM when they need it."
}

deps
vm
