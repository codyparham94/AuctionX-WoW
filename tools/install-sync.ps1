# Sets up the shared AuctionX price database sync as a task that starts when you log in to Windows.
#
# On the PC that holds the database, from the AuctionX source folder:
#   powershell -ExecutionPolicy Bypass -File tools\install-sync.ps1 -Role Server
# It runs "pythonw axparse.py --watch --serve" (database in data\auctionx.db, log in data\sync.log).
#
# On each other PC, with the server running, in PowerShell:
#   iwr http://<database PC's IPv4 address>:8765/install-sync.ps1 -OutFile $env:TEMP\ax.ps1; powershell -ExecutionPolicy Bypass -File $env:TEMP\ax.ps1 -Role Client -Server <database PC's IPv4 address>
# (use the IP: the PC name can resolve to IPv6 addresses first, which the server does not listen on)
# It copies axsync-client.ps1 to %LOCALAPPDATA%\AuctionX and runs it hidden.
#
# -Remove deletes the task again. Neither side talks to WoW or the auction house.
param(
  [Parameter(Mandatory = $true)][ValidateSet("Server", "Client")][string]$Role,
  [string]$Server,
  [int]$Port = 8765,
  [string]$Wow,
  [switch]$Remove
)
$ErrorActionPreference = "Stop"
$task = "AuctionX Sync"

if ($Remove) {
  Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
  Write-Host "Removed the '$task' task."
  exit 0
}

if ($Role -eq "Server") {
  $repo = Split-Path -Parent $PSScriptRoot
  $parser = Join-Path $repo "axparse.py"
  if (-not (Test-Path $parser)) { throw "axparse.py not found next to tools\ ($repo)" }
  $python = $null
  $py = Get-Command py -ErrorAction SilentlyContinue
  if ($py) { $python = (& py -3 -c "import sys; print(sys.executable)").Trim() }
  if (-not $python) { $python = (Get-Command python -ErrorAction Stop).Source }
  $pythonw = Join-Path (Split-Path $python) "pythonw.exe"
  if (-not (Test-Path $pythonw)) { $pythonw = $python }
  $data = Join-Path $repo "data"
  New-Item -ItemType Directory -Force $data | Out-Null
  $argLine = "`"$parser`" --watch --serve $Port --log `"$(Join-Path $data 'sync.log')`""
  $action = New-ScheduledTaskAction -Execute $pythonw -Argument $argLine -WorkingDirectory $repo
  try {
    if (-not (Get-NetFirewallRule -DisplayName "AuctionX Sync" -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -DisplayName "AuctionX Sync" -Direction Inbound -Protocol TCP -LocalPort $Port `
        -Profile Private -Action Allow | Out-Null
      Write-Host "Firewall: allowed port $Port on private (home) networks."
    }
  } catch {
    Write-Host "Firewall rule not added (needs an administrator PowerShell). If Windows asks whether to allow Python on private networks, click Allow."
  }
} else {
  if (-not $Server) { throw "Pass -Server <database PC's IPv4 address or name>" }
  $dir = Join-Path $env:LOCALAPPDATA "AuctionX"
  New-Item -ItemType Directory -Force $dir | Out-Null
  $client = Join-Path $dir "axsync-client.ps1"
  $local = Join-Path $PSScriptRoot "axsync-client.ps1"
  if (Test-Path $local) {
    Copy-Item $local $client -Force
  } else {
    # IPv4 only: the server's name may also resolve to addresses it does not answer on
    $ips = @([System.Net.Dns]::GetHostAddresses($Server) | Where-Object { $_.AddressFamily -eq "InterNetwork" } |
        ForEach-Object { $_.ToString() })
    foreach ($ip in $ips) {
      try {
        Invoke-WebRequest -UseBasicParsing "http://${ip}:$Port/client.ps1" -OutFile $client -TimeoutSec 5
        break
      } catch { }
    }
    if (-not (Test-Path $client)) { throw "Could not download the client from $Server ($($ips -join ', '))" }
  }
  $argLine = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$client`" -Server $Server -Port $Port"
  if ($Wow) { $argLine += " -Wow `"$Wow`"" }
  $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $argLine
}

$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings `
  -Description "AuctionX shared price database sync ($Role)" -Force | Out-Null
Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName $task
Write-Host "Installed and started the '$task' task ($Role). It starts again every time you log in."
