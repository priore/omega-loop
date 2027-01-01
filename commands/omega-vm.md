---
description: Check or (re)configure the Windows VM that omega uses for Visual Studio builds (address changed, key refused, VM does not answer)
argument-hint: optional VM name
allowed-tools: Bash(bash ~/.claude/omega/vm.sh status), Bash(bash ~/.claude/omega/vm.sh list), Bash(test -f:*)
---

Arguments: $ARGUMENTS

Used by the user as `/omega-vm`, and by you when `vm.sh` ends with "no SSH answer from <VM>" (exit 70). Never ask for or store a password.

1. Diagnose. Run `bash ~/.claude/omega/vm.sh status` and `bash ~/.claude/omega/vm.sh list`. Read `~/.claude/omega/vm.conf` (VM on this Mac) and `~/.claude/omega/vm.remote.conf` (VM on the second Mac).
   For a VM on the second Mac, run the same commands there: first copy the script, as setup.sh does, with
   `bash ~/.claude/omega/remote.sh run 'mkdir -p omega-remote && cat > omega-remote/vm.sh.new.$$ && mv omega-remote/vm.sh.new.$$ omega-remote/vm.sh' < ~/.claude/omega/vm.sh`,
   then `bash ~/.claude/omega/remote.sh run 'bash omega-remote/vm.sh list' </dev/null`.
   If `list` shows several VMs and the arguments do not name one, ask the user which one.
2. Find the address: `bash ~/.claude/omega/vm.sh ip <type> <name> <cli>` (on the second Mac: `bash ~/.claude/omega/remote.sh run 'bash omega-remote/vm.sh ip <type> <name> <cli>' </dev/null`, each value quoted). It prints the addresses from the hypervisor and the DHCP leases, one per line. The VM must be running: if it is not, say so and ask the user to start it.
3. Write the config, only after the user confirms the address is the VM: `~/.claude/omega/vm.conf` (VM on this Mac) or `~/.claude/omega/vm.remote.conf` (VM on the second Mac), lines:
   ```
   type=<parallels|vmware|utm>
   name=<VM name>
   cli=<path of prlctl|vmrun|utmctl>
   ssh=-i <absolute path>/.ssh/omega_vm -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o HostKeyAlias=omega-vm-<name reduced to A-Za-z0-9_->-<first field of `printf %s "<name>" | cksum`> <user>@<ip>
   ```
   `ssh=` is not shell-expanded: use absolute paths, as seen from the Mac that hosts the VM. `HostKeyAlias` is what lets a changed address still pass the key check, so keep it.
4. Key. If `~/.ssh/omega_vm` is missing on the Mac that hosts the VM, ask first, then create it there: `ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/omega_vm` (no passphrase: whoever uses that account can enter the VM). Say so when asking.
5. Connect once with `accept-new`, only to an address the user confirmed is the VM, then verify: `ssh -n -o BatchMode=yes -o ConnectTimeout=8 <the ssh= arguments> hostname` (on the second Mac through `remote.sh run`). It must print the Windows host name. Then change `accept-new` to `StrictHostKeyChecking=yes` in the saved file: the key is pinned, no new one must ever be trusted.
6. If the key is refused ("Permission denied") or Windows has no SSH server yet, the guest must run `~/.claude/omega/guest/windows-setup.ps1` as administrator, with the **public** key put in (it ends by printing the user name, after the `\`, and the IP address). Build it in a fresh folder that holds nothing else:
   ```
   d=$(mktemp -d); k=$(tr -d "'" < ~/.ssh/omega_vm.pub); s=$(cat ~/.claude/omega/guest/windows-setup.ps1); printf '%s\n' "${s//__OMEGA_PUBKEY__/$k}" > "$d/k"; echo "$d"
   ```
   (VM on the second Mac: read the public key there, build the file here, and use the paste block.)
   - **One line instead of pasting**, only for a VM on this Mac on a shared or host-only network: find with `ifconfig` the host interface whose subnet contains the VM address. Go on only if it is `vmnet*`, or a `bridge*` whose members are `vmenet*`. Never `bridge0`, `en*` or any LAN or Wi-Fi address (a bridged VM): there give the paste block. After the user agrees, run in the background (`<addr>` is that interface's own address; another port if 8765 is taken):
     ```
     perl -e 'alarm 900; exec @ARGV' python3 -I -m http.server 8765 --bind <addr> --directory <d>
     ```
     The user types in an administrator PowerShell: `powershell -c "irm http://<addr>:8765/k | iex"`. It ends by itself after 15 minutes; stop it as soon as the script has run, then `rm -r <d>`.
   - **Paste block** otherwise: show the content of `<d>/k` to paste into PowerShell as administrator, then `rm -r <d>`.
7. If the host key verification fails for the alias ("REMOTE HOST IDENTIFICATION HAS CHANGED"), the saved key differs: do not delete the `omega-vm-<name>` entry from `known_hosts` without the user's explicit confirmation (it may be another machine on that address).

Then say what is now configured and whether `hostname` answered. Do nothing else.
