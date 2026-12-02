# AuctionX sync client: for a PC that plays WoW but does not hold the price database.
# Every 15 seconds it checks this PC's AuctionX SavedVariables; when WoW has written a new
# copy (/reload, logout) it uploads it to the database PC, and it downloads the shared
# price history (AuctionX_History addon) whenever the database PC has a newer one.
# It only reads and copies local files; it never talks to WoW or the auction house.
#
#   powershell -ExecutionPolicy Bypass -File axsync-client.ps1 -Server <database PC's IPv4 address or name> [-Wow "<WoW _forever_ folder>"] [-Once]
param(
  [Parameter(Mandatory = $true)][string]$Server,
  [int]$Port = 8765,
  [string]$Wow,
  [switch]$Once
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

if (-not $Wow) {
  $Wow = @("D:\Games\World of Warcraft\_forever_", "C:\Program Files (x86)\World of Warcraft\_forever_") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Wow) { throw "WoW Forever folder not found; pass -Wow <path>" }
$state = Join-Path $env:LOCALAPPDATA "AuctionX"
New-Item -ItemType Directory -Force $state | Out-Null
$stateFile = Join-Path $state "sync-state.json"
$logFile = Join-Path $state "sync.log"
$script:base = $null

# The database PC's name can resolve to IPv6 or virtual-adapter addresses the server does not
# answer on: use the first IPv4 address that replies to /ping (or -Server given as an IP).
function Find-Server {
  $ips = @()
  try {
    $ips = [System.Net.Dns]::GetHostAddresses($Server) | Where-Object { $_.AddressFamily -eq "InterNetwork" } |
      ForEach-Object { $_.ToString() }
  } catch { }
  if ($Server -match '^\d+\.\d+\.\d+\.\d+$') { $ips = @($Server) }
  foreach ($ip in $ips) {
    try {
      $r = Invoke-WebRequest -UseBasicParsing "http://${ip}:$Port/ping" -TimeoutSec 3
      if ($r.Content -like "AuctionX sync*") { return "http://${ip}:$Port" }
    } catch { }
  }
  throw "no AuctionX sync server answered at $Server ($($ips -join ', '))"
}
$addon = Join-Path $Wow "Interface\AddOns\AuctionX_History"

function Log($msg) {
  $line = "{0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $msg
  Write-Host $line
  Add-Content -Path $logFile -Value $line
  if ((Get-Item $logFile).Length -gt 1MB) { Move-Item -Force $logFile "$logFile.old" }
}

$st = @{ pushed = @{}; history = "" }
if (Test-Path $stateFile) {
  $j = Get-Content $stateFile -Raw | ConvertFrom-Json
  foreach ($p in $j.pushed.PSObject.Properties) { $st.pushed[$p.Name] = [string]$p.Value }
  $st.history = [string]$j.history
}
function Save { $st | ConvertTo-Json | Set-Content $stateFile }

function Push {
  $files = Get-ChildItem (Join-Path $Wow "WTF\Account\*\SavedVariables\AuctionX.lua*") -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -in @("AuctionX.lua", "AuctionX.lua.bak") }
  foreach ($f in $files) {
    $stamp = [string]$f.LastWriteTimeUtc.Ticks
    if ($st.pushed[$f.FullName] -eq $stamp) { continue }
    if (((Get-Date).ToUniversalTime() - $f.LastWriteTimeUtc).TotalSeconds -lt 3) { continue } # WoW still writing
    $tmp = Join-Path $state "upload.lua"
    Copy-Item $f.FullName $tmp -Force
    Invoke-WebRequest -UseBasicParsing -Method Post -InFile $tmp -ContentType "application/octet-stream" `
      -Uri "$script:base/upload?pc=$env:COMPUTERNAME" -TimeoutSec 120 | Out-Null
    $st.pushed[$f.FullName] = $stamp
    Save
    Log "uploaded $($f.Name) ($([math]::Round($f.Length / 1MB, 1)) MB)"
  }
}

function Pull {
  $remote = (Invoke-WebRequest -UseBasicParsing "$script:base/history/stamp" -TimeoutSec 15).Content.Trim()
  if ($remote -eq "0" -or $remote -eq $st.history) { return }
  $tmp = Join-Path $state "AuctionX_History"
  New-Item -ItemType Directory -Force $tmp | Out-Null
  foreach ($n in @("AuctionX_History.toc", "History.lua")) {
    Invoke-WebRequest -UseBasicParsing "$script:base/history/$n" -OutFile (Join-Path $tmp $n) -TimeoutSec 120
  }
  New-Item -ItemType Directory -Force $addon | Out-Null
  foreach ($n in @("AuctionX_History.toc", "History.lua")) {
    Move-Item -Force (Join-Path $tmp $n) (Join-Path $addon $n)
  }
  $st.history = $remote
  Save
  Log "price history updated ($([math]::Round((Get-Item (Join-Path $addon 'History.lua')).Length / 1MB, 1)) MB)"
}

Log "AuctionX sync client: $Wow <-> ${Server}:$Port"
$down = $false
while ($true) {
  try {
    if (-not $script:base) { $script:base = Find-Server }
    Push
    Pull
    if ($down) { Log "database PC reachable again at $script:base" }
    $down = $false
  } catch {
    if (-not $down) { Log "database PC not reachable ($($_.Exception.Message)); will keep trying" }
    $down = $true
    $script:base = $null
  }
  if ($Once) { break }
  Start-Sleep -Seconds 15
}
