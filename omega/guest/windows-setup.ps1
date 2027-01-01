# OMEGA-LOOP Windows guest setup: OpenSSH server plus one public key. Run in PowerShell as administrator.
# setup.sh and /omega-vm put the key in place of the placeholder. Keep this file ASCII and without blank lines.
& {
  $ErrorActionPreference = 'Stop'
  $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
  if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw "Not elevated: open PowerShell as administrator and run this again." }
  $k = '__OMEGA_PUBKEY__'
  if ($k -notlike 'ssh-*') { throw "No public key in this script: get it from setup.sh or /omega-vm." }
  Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
  Start-Service sshd; Set-Service sshd -StartupType Automatic
  if (-not (Get-NetFirewallRule -Name OpenSSH-Server-In-TCP -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name OpenSSH-Server-In-TCP -DisplayName "OpenSSH Server" -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow }
  foreach ($f in "$env:ProgramData\ssh\administrators_authorized_keys", "$HOME\.ssh\authorized_keys") {
    New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
    if (-not (Select-String -Path $f -SimpleMatch $k -Quiet -ErrorAction SilentlyContinue)) {
      $old = if (Test-Path $f) { Get-Content $f -Raw }
      if ($old -and -not $old.EndsWith("`n")) { Add-Content $f "" }
      Add-Content $f $k } }
  icacls.exe "$env:ProgramData\ssh\administrators_authorized_keys" /inheritance:r /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F"
  if ($LASTEXITCODE) { throw "icacls failed: sshd would ignore administrators_authorized_keys." }
  Restart-Service sshd
  $u = (Get-CimInstance Win32_ComputerSystem).UserName
  if ($u -and $u -ne (whoami)) { Write-Warning "Elevated as another account than $u. Log in over SSH with the account printed below; $u works only if it is an administrator." }
  whoami; (Get-NetIPAddress -AddressFamily IPv4 | Where-Object PrefixOrigin -ne WellKnown).IPAddress
}
