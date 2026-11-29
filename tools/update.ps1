# Updates Interface\AddOns\AuctionX to the latest GitHub release when it is newer.
# Run it before starting WoW (WoW must be closed):
#   powershell -ExecutionPolicy Bypass -File update.ps1 [-AddOns "D:\Games\World of Warcraft\_forever_\Interface\AddOns"]
param([string]$AddOns)
$ErrorActionPreference = "Stop"

if (-not $AddOns) {
  $AddOns = @(
    "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    "D:\Games\World of Warcraft\_forever_\Interface\AddOns"
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $AddOns) { throw "WoW Forever AddOns folder not found; pass -AddOns <path>" }
$dest = Join-Path $AddOns "AuctionX"

if ((Test-Path $dest) -and (Get-Item $dest).LinkType) {
  Write-Host "$dest is a link to a source checkout; update it with git pull instead."
  exit 0
}

$rel = Invoke-RestMethod "https://api.github.com/repos/codyparham94/AuctionX-WoW/releases/latest"
$latest = [version]($rel.tag_name.TrimStart("v"))
$installed = [version]"0.0"
$toc = Join-Path $dest "AuctionX.toc"
if (Test-Path $toc) {
  $m = Select-String -Path $toc -Pattern "^## Version:\s*(\S+)"
  if ($m) { $installed = [version]$m.Matches[0].Groups[1].Value }
}
if ($installed -ge $latest) { Write-Host "AuctionX $installed is up to date."; exit 0 }

$asset = $rel.assets | Where-Object { $_.name -like "AuctionX-*.zip" } | Select-Object -First 1
if (-not $asset) { throw "Release $($rel.tag_name) has no AuctionX-*.zip" }
$tmp = Join-Path $env:TEMP "AuctionX-update"
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $tmp | Out-Null
$zip = Join-Path $tmp $asset.name
Invoke-WebRequest $asset.browser_download_url -OutFile $zip
Expand-Archive $zip $tmp
if (-not (Test-Path (Join-Path $tmp "AuctionX\AuctionX.toc"))) { throw "Unexpected zip layout" }

# Keep the old copy until the new one is in place.
if (Test-Path $dest) {
  $bak = "$dest.bak"
  Remove-Item $bak -Recurse -Force -ErrorAction SilentlyContinue
  Move-Item $dest $bak
}
Move-Item (Join-Path $tmp "AuctionX") $dest
Write-Host "AuctionX updated $installed -> $latest (previous copy in AuctionX.bak)."
