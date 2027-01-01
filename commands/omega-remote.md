---
description: Set up (or check) the second Mac that omega uses for parallel work, over a reverse SSH tunnel
argument-hint: optional port (default 2222)
allowed-tools: Bash(scutil --get LocalHostName), Bash(id -un), Bash(cat /etc/ssh/ssh_host_ed25519_key.pub), Bash(cat ~/.ssh/omega_remote.pub), Bash(bash ~/.claude/omega/remote.sh probe), Bash(test -f:*)
---

Arguments: $ARGUMENTS

Run on the **main Mac**. Never ask for or store a password. Private keys never leave their machine: only `.pub` contents are shown or copied. Ask before every file you create or change. The port is the argument if it is a number from 1024 to 65535, else 2222.

1. Check first: `test -f ~/.claude/omega/remote.conf`. If it exists, run `bash ~/.claude/omega/remote.sh probe` before anything else; if it answers `free` or `busy`, say the tunnel already exists, **change nothing** and stop.
2. Warn before going on: this keeps a persistent tunnel between the two Macs. On a company-managed Mac that may break its policy; check first.
3. Ask the user to turn on Remote Login on **both** Macs (System Settings > General > Sharing > Remote Login, only for their user).
4. If `~/.ssh/omega_remote` is missing, ask, then create it: `ssh-keygen -q -t ed25519 -N "" -C omega-remote -f ~/.ssh/omega_remote` (no passphrase: whoever uses this account can enter the second Mac). Say so when asking.
5. Build the command for the second Mac as **one line**, with the values of `scutil --get LocalHostName` (add `.local`), `id -un`, `cat /etc/ssh/ssh_host_ed25519_key.pub` and `cat ~/.ssh/omega_remote.pub` (of each key only the first two fields):
   ```
   bash remote-setup.sh <host>.local <user> 'ssh-ed25519 <host key>' 'ssh-ed25519 <omega_remote key>' <port>
   ```
   Tell the user how to get the script there: `git clone` of the omega-loop repository (then the script is `omega/remote-setup.sh`), or AirDrop of `~/.claude/omega/remote-setup.sh`. Never serve it over unauthenticated HTTP on the LAN. It prints `user:`, `tunnel-key:` and `host-key:`; ask the user to paste those three lines back.
6. Check the returned values: user matches `^[A-Za-z0-9._][A-Za-z0-9._-]*$`, each key is a single `ssh-ed25519 <base64>` line (use only those two fields). Stop if not. Then, asking before writing:
   - Add one line to `~/.ssh/authorized_keys` (create it with mode 600 if missing, keep the other lines, do not add it twice), which lets that key open the tunnel port and nothing else:
     ```
     restrict,port-forwarding,permitlisten="127.0.0.1:<port>",permitopen="127.0.0.1:1",command="/usr/bin/false" ssh-ed25519 <tunnel key> omega-tunnel
     ```
   - Write `~/.ssh/omega_remote_known_hosts` with the single line `omega-remote ssh-ed25519 <host key>`.
   - Write `~/.claude/omega/remote.conf`, one line, absolute paths (it is not shell-expanded and is split on spaces):
     ```
     -i <home>/.ssh/omega_remote -o IdentitiesOnly=yes -o UserKnownHostsFile=<home>/.ssh/omega_remote_known_hosts -o StrictHostKeyChecking=yes -o HostKeyAlias=omega-remote -p <port> <remote user>@127.0.0.1
     ```
     Never replace an existing `remote.conf` without showing it and asking.
7. Verify: `bash ~/.claude/omega/remote.sh probe`. `free` or `busy` means it works. On `closed`: is the second Mac awake, Remote Login on both, the tunnel values right? On the second Mac `launchctl print gui/$(id -u)/com.omega.tunnel` shows its state. Never relax `StrictHostKeyChecking`.

To undo: on the second Mac `bash remote-setup.sh remove`; here, with the user's confirmation, delete the `omega-tunnel` line and `remote.conf`.

Then say what is now configured and what `probe` answered. Do nothing else.
