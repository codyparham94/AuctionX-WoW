# Publishes the AuctionX Data pack: the last 30 days of the shared price database as a small addon
# (AuctionX_Data) that other players install from CurseForge next to AuctionX.
#
# On the PC that holds the database (runs the sync server), from the AuctionX source folder:
#   powershell -ExecutionPolicy Bypass -File tools\publish-data.ps1 -Install
# registers the "AuctionX Data publish" task: twice a day (6 AM and 6 PM) it runs this script, which
#   1. writes the pack (python axparse.py --pack, read-only on data\auctionx.db),
#   2. uploads AuctionX_Data-<version>.zip to the rolling "data-pack" GitHub pre-release
#      (older zips there are deleted), and
#   3. starts the "Data pack" workflow, which uploads the zip to the AuctionX Data CurseForge project.
# Needs the GitHub CLI (gh) signed in. Run it without -Install to publish once now; -Remove deletes the task.
# Log: data\publish.log. Never talks to WoW or the auction house.
param(
  [switch]$Install,
  [switch]$Remove
)
$ErrorActionPreference = "Stop"
$task = "AuctionX Data publish"
$repo = Split-Path -Parent $PSScriptRoot
$data = Join-Path $repo "data"
$logFile = Join-Path $data "publish.log"
$gh_repo = "codyparham94/AuctionX-WoW"
$tag = "data-pack"

if ($Remove) {
  Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
  Write-Host "Removed the '$task' task."
  exit 0
}

if ($Install) {
  $self = Join-Path $PSScriptRoot "publish-data.ps1"
  $action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$self`"" -WorkingDirectory $repo
  $triggers = @((New-ScheduledTaskTrigger -Daily -At 6am), (New-ScheduledTaskTrigger -Daily -At 6pm))
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
  Register-ScheduledTask -TaskName $task -Action $action -Trigger $triggers -Settings $settings -Force | Out-Null
  Write-Host "Registered '$task': publishes the AuctionX Data pack at 6 AM and 6 PM (log: $logFile)."
  exit 0
}

function Write-Log($msg) {
  $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg"
  Write-Host $line
  Add-Content -Path $logFile -Value $line -Encoding utf8
}

try {
  $python = $null
  if (Get-Command py -ErrorAction SilentlyContinue) { $python = (& py -3 -c "import sys; print(sys.executable)").Trim() }
  if (-not $python) { $python = (Get-Command python -ErrorAction Stop).Source }
  $gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
  if (-not $gh) { $gh = Join-Path $env:ProgramFiles "GitHub CLI\gh.exe" }

  $out = Join-Path $env:TEMP "AuctionX_Data_publish"
  if (Test-Path $out) { Remove-Item -Recurse -Force $out }
  New-Item -ItemType Directory -Force $out | Out-Null
  $msg = & $python (Join-Path $repo "axparse.py") --db (Join-Path $data "auctionx.db") --pack $out
  if ($LASTEXITCODE -ne 0) { throw "axparse --pack failed" }
  $zip = Get-ChildItem $out -Filter "AuctionX_Data-*.zip" | Select-Object -First 1
  $ver = $zip.BaseName.Substring("AuctionX_Data-".Length)
  Write-Log "$msg ($([math]::Round($zip.Length / 1MB, 2)) MB zipped)"

  $tags = & $gh release list -R $gh_repo --limit 200 --json tagName --jq ".[].tagName"
  if ($LASTEXITCODE -ne 0) { throw "could not list releases (is gh signed in?)" }
  if ($tags -notcontains $tag) {
    & $gh release create $tag -R $gh_repo --prerelease --latest=false --title "AuctionX Data (price history pack)" `
      --notes "The AuctionX Data pack: the last 30 days of auction house prices for WoW Forever US, RP-PvP, Alliance. Updated twice a day. Unzip into Interface\AddOns next to AuctionX, or install AuctionX Data from CurseForge."
    if ($LASTEXITCODE -ne 0) { throw "could not create the $tag release" }
  }
  $old = & $gh release view $tag -R $gh_repo --json assets --jq ".assets[].name"
  foreach ($name in $old) {
    if ($name -like "AuctionX_Data-*.zip" -and $name -ne $zip.Name) {
      & $gh release delete-asset $tag $name -R $gh_repo -y | Out-Null
    }
  }
  & $gh release upload $tag $zip.FullName -R $gh_repo --clobber
  if ($LASTEXITCODE -ne 0) { throw "upload to the $tag release failed" }
  & $gh workflow run data-pack.yml -R $gh_repo -f "version=$ver"
  if ($LASTEXITCODE -ne 0) { throw "could not start the Data pack workflow" }
  Write-Log "published AuctionX_Data $ver (GitHub $tag release; CurseForge upload started)"
} catch {
  Write-Log "publish failed: $_"
  exit 1
}
