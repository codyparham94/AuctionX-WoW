#!/usr/bin/env bash
# Upload a zip to CurseForge. Called by .github/workflows/release.yml (AuctionX) and
# .github/workflows/data-pack.yml (the AuctionX Data pack).
# Usage: curseforge_upload.sh <zip> <version> [toc] [display name]
#   toc: the .toc whose "## Interface" picks the game versions (default AuctionX/AuctionX.toc)
#   env: CF_API_KEY, CF_PROJECT_ID, GH_TOKEN; NOTES = changelog (default: the v<version> GitHub release notes)
set -euo pipefail
zip=$1
ver=$2
toc=${3:-AuctionX/AuctionX.toc}
title=${4:-AuctionX $ver}
api=https://wow.curseforge.com/api
forever_type=88568 # "WoW Forever" game version type on CurseForge

if [ -z "${CF_API_KEY:-}" ]; then
  echo "CF_API_KEY not set: skipping CurseForge upload"
  exit 0
fi

interfaces=$(sed -n 's/^## Interface: *//p' "$toc" | tr -d '\r' | tr ',' ' ')
names=$(for i in $interfaces; do
  i=$(printf '%06d' "$i") # 16001 -> 016001 -> 1.60.1
  echo "$((10#${i:0:2})).$((10#${i:2:2})).$((10#${i:4:2}))"
done | jq -R . | jq -sc .)

versions=$(curl -sSf -H "X-Api-Token: $CF_API_KEY" "$api/game/versions")
ids=$(jq -c --argjson t "$forever_type" --argjson n "$names" \
  '[.[] | select(.gameVersionTypeID == $t and (.name as $x | $n | index($x))) | .id]' <<<"$versions")
if [ "$ids" = "[]" ]; then
  ids=$(jq -c --argjson t "$forever_type" '[.[] | select(.gameVersionTypeID == $t)] | max_by(.id) | [.id]' <<<"$versions")
fi
echo "Interfaces: $interfaces -> CurseForge names $names -> game version ids $ids"

notes=${NOTES:-}
[ -n "$notes" ] || notes=$(gh release view "v$ver" --json body --jq .body 2>/dev/null || true)
[ -n "$notes" ] || notes="$title"
meta=$(jq -nc --arg c "$notes" --arg d "$title" --argjson g "$ids" \
  '{changelog: $c, changelogType: "markdown", displayName: $d, gameVersions: $g, releaseType: "release"}')

curl -sSf -H "X-Api-Token: $CF_API_KEY" \
  --form-string "metadata=$meta" -F "file=@$zip" \
  "$api/projects/$CF_PROJECT_ID/upload-file"
echo
echo "Uploaded $zip to CurseForge project $CF_PROJECT_ID"
