<p align="center"><img src="docs/logo.png" alt="AuctionX logo" width="160"></p>

# AuctionX

WoW: Forever (interface 16001) crafting profit finder: it scans the auction house, prices every
profession recipe (materials vs sale) and ranks them by profit. A local parser hands the same data to Claude.
It buys (Cart) one step per click, never on its own; Post from bags' **Post all** posts the ticked items one every
2 seconds from one click. Every scan starts from a click.

Full feature guide: [docs/USER_GUIDE.md](docs/USER_GUIDE.md). Code reference for Claude: [docs/CLAUDE_REFERENCE.md](docs/CLAUDE_REFERENCE.md).

## Install

Easiest: install **AuctionX Forever** with the CurseForge app (every release is uploaded there automatically).
By hand:

1. Download `AuctionX-<version>.zip` from the
   [latest release](https://github.com/codyparham94/AuctionX-WoW/releases/latest) and unzip it into
   `World of Warcraft\_forever_\Interface\AddOns\`.
2. Optional, for the desktop window: download `AuctionX.exe` from the
   [latest release](https://github.com/codyparham94/AuctionX-WoW/releases/latest) (see `app/README.md`).

Recommended (optional): **AuctionX Data** from CurseForge (or `AuctionX_Data-<version>.zip` from the
[data-pack release](https://github.com/codyparham94/AuctionX-WoW/releases/tag/data-pack)), the last 30 days of
auction house prices for WoW Forever US, RP-PvP, Alliance, updated twice a day. AuctionX loads it when present.
The database PC publishes it with `tools\publish-data.ps1 -Install` (see the user guide, section 15).

Recommended (optional): the free **TradeSkillMaster** addon *and* the **TSM desktop app**
(https://tradeskillmaster.com/install). AuctionX prices from your own scans first; TSM fills in items you
haven't scanned and adds region sale rates. If TSM or its app's prices are missing, the addon shows a
one-time tip after login (`/ax prices` shows it again). AuctionX does not use BootyBay Broker (support removed in 2.8.1).

## AuctionX pages (`/ax`)

One window: the terminal. Its sidebar lists these pages next to the market pages; `/ax` (or the **AuctionX**
button on a profession window, which also selects that profession) opens it on the last one you used. Gold is shown in the bottom ribbon.

- `<` `>` at the top right pick the profession (all 13 with item-making recipes, 2,336 recipes from the
  game's own tables).
- Each craft row: `>` expands it to its materials (where each comes from and its usual price; click a
  material or a craft's name to open its chart), icon and name, a `-` `+` quantity (or click it and type) (materials are walked up the real listings, so
  more crafts cost more), Cost, Sells for (after the 5% cut), Profit, Profit %, Signal, `?`, a track box and `x`.
- Click any column header (in the craft list or Deals) to sort: highest first, click again for lowest
  first, a third time back to the default (best profit). Names sort A-Z first.
- **Sold/d**: units sold per day (from the shared price history or consecutive full scans, else TSM's region rate).
  **Level**: the skill at which the recipe turns yellow. The game data has no required skill, so this is the
  closest number; it is orange while your skill is below it, yellow until the recipe turns grey, then grey.
  **Learn**: the skill needed to learn the recipe (from the recipe item's data, capped at 300).
- Signal: **Buy** = profitable and materials at or under their usual cost; **Fair** = profitable, materials a
  bit high, or the product hardly sells; **Wait** = no profit, a spiked sale price, materials 20%+ over usual, or not enough listed.
- Profit = sale after the 5% cut - materials - expected deposit loss. The 24 h deposit is 60% of the item's
  vendor sell price per unit (2 h is 1/12 of that); it is refunded when the auction sells, so the cost is the
  deposit times the chance it doesn't sell (TSM region sale rate, else 50%).
- Sale price = the post price (1c under the lowest real tier), but over 1.5x the 7-day usual it is a spike
  (`!`) and the usual price is used instead.
- `?` says where the recipe comes from: whether you or an alt know it, the recipe item if one was seen in
  your scans (and its AH price), otherwise most likely a trainer. Click it for a Wowhead link to copy.
- The star adds a craft to the **Favorites** tab (all professions in one list). `x` hides a craft. **Clear** brings hidden
  crafts back and resets tracking and quantities (favorites stay).
- **Scan** searches this profession's reagents and products, stalest first (same pacing and 150-item cap
  as Watch Scan; click again for the rest). **Expand all**, **Track crafts** (show only ticked crafts),
  **Known only**, **Profitable** (only crafts with a real profit) and the search box filter the list.
  An expanded craft also shows the last 10 public sales of it, estimated from your scans (the game does not
  report other players' purchases): units gone from the cheapest tiers between two scans count as bought.
  Hover it for each sale's time; click it for price history. The **Last sold** column shows how long ago
  the latest of those sales was. The small **back**/**front** button by the close button sends the window
  behind other windows or brings it forward. **refresh** next to it rereads your bags, gold and skills and recomputes every tab.
- Pages, in four sidebar groups (click a heading to fold it; the list scrolls): **Timed Trades** (Market); **Cart**, **Raid Items**,
  **Gear Upgrades**, **Disenchanting**, **Vendor** (Buy & Sell); **Crafts**, **Favorites**, **Skill Up**, **Writs**, **Crates** (Crafting);
  **Gold**, **Inventory**, plus the terminal's **Net Worth**, **Gains** and **Bank** (Money).
- **Timed Trades**: items cheap at the quiet morning hours and dearer at the busy evening ones on most of the last
  7 days (hourly prices from the shared price database), with buy and sell prices, profit after the cut and lost
  deposits, days held and a suggested amount a day.
- **Gold** tab: gold across all your characters (from each one's last login), the change since yesterday and
  over 7 days (the addon logs the account total once a day), and the game's gold and auction statistics for
  the logged-in character, where this client provides them.
- **Stock up** adds buy entries for the ticked crafts' AH materials and sell entries for the products to the
  plan, and lists vendor materials in chat.
- **Price sources**: our own data first (your scans plus the shared `AuctionX_History` addon when present),
  TradeSkillMaster only where that has nothing. When TSM is installed (with its desktop app running),
  AuctionX reads it through `TSM_API`: the usual price is our own 7-day median, then TSM market value, then
  TSM region market; sold per day is ours, then TSM region sold per day; and TSM min buyout prices any item
  we have not searched in the last 2 hours (shown as `TSM` on material lines). A fresh search always wins,
  because it has the whole ladder. The parser reads the same TSM data from
  `TradeSkillMaster_AppHelper\AppData.lua` into `latest.json` (`tsm` per item) and uses it the same way.
- **Craft Deals** (its own page): reagents (your own listings left out) now 20%+ under their usual price over the last
  **1**, **3** or **7 days**, all professions in one list (median of the lowest ask per scan, TSM market
  value if never scanned), with the saving per unit, units at that price and their total cost, how many crafts use it,
  how many are listed and when seen. `T` marks a TSM min-buyout price (no ladder, so units show `?`). Tick rows to
  add them to the cart; click one for its chart.
- **Back / Forward** (`<` `>` under Options): through the pages and charted items you visited.
- Vendor prices: a few threads and spices are built in; any merchant window you open records its
  unlimited-stock reagent prices.
- **Other tabs**. On any table, left click opens the item's Chart page and right click opens the item's
  price history. Only the Cart's **Buy next** / **Buy all**, the Chart's **Buy**, Gear Upgrades' **Buy** and Post from bags' **Post all** buy or post.
  - **Ticks and Add to cart**: every craft and material row on Crafts, Favorites, Raid Items (both views), Skill Up,
    Crates and Writs has a tick box on its left (the item itself, with the row's quantity: crafts x yield for a
    craft, the needed count for a material). **Add to cart** (bottom right of the window) puts every ticked row in
    the Cart and clears the ticks.
  - **Gold**: every character's gold, change over 1 and 7 days, and the game's gold statistics.
  - **Cart** (was Shopping): items to buy with how many, bought so far, the max price (the usual price: our
    own 7-day median, else TSM market value), lowest now and the estimated cost. **Buy next** buys at or below the max until every quantity
    is filled; the client only allows a purchase inside a click, so it takes two or three clicks per item (look it
    up, get the server's price, then buy; a price rise cancels). Over-market items are bought too (up to 1.5x the
    lowest), with an orange "% over market" note on the step. **Buy all** (bottom right) checks every price first, asks once
    for the cart's total, and after Yes each press (or mouse wheel notch over the button) does the next purchase step at once
    (one per press is the game's rule). Bind a key under Key Bindings > AddOns >
    AuctionX, or macro `/ax buy`. It ends when everything is bought, the auction house closes, or you say No. **Add tracked** adds what the tracked crafts are short of (the old Shopping
    list); Stock up and Shop open also add their AH materials. Shift-click +1, Ctrl-Shift-click +10,
    Shift-right-click -1, right-click (or the row's **x**) removes. Kept per auction house.
- **Post from bags** (terminal page, or `/ax post`): every auctionable item in your bags at the lowest
  listing up now. Tick items (**All**/**None**), pick a duration, and **Post all** posts every ticked item at
  that price, one every 2 seconds: all of it for stackable goods, one stack for others.
  - **Auctions**: your listings (all characters, as of each one's last Auctions tab visit) against the
    cheapest listing of someone else in your latest search: undercut by, units ahead, time left and a
    suggested repost price.
  - **Ledger**: sales, purchases, expiries and cancels over 7, 30 or 90 days, read from auction house mail
    whenever you open a mailbox (sales after the 5% cut). Kept 90 days.
  - **Inventory**: every item across characters (bags, bank, mail, on the AH), valued at the usual price,
    with gold, items, auctions and net worth.
  - **Vendor**: listings below what a vendor pays for them.
  - **Disenchanting**: gear on the AH listed under its expected disenchant value (greens by default), ranked by
    expected profit, with the chance one disenchant beats the price and how fast the materials sell.
  - **Gear Upgrades** (warriors: Arms, Fury, Protection): the best AH upgrade per equipment slot for your level
    and spec, from the last scan: stat weights, a max price, % upgrade, the total for every slot, other options
    per slot; right-click to buy (search, then Buy on the live price).
  - **Crates**: Waylaid Crates listed on the AH, with the cheapest way to fill each one (buying vs crafting
    each part), ranked by gold per Merchant's Favor.
  - **Skill Up**: the cheapest way from your current skill to a target (75/150/225/300, default your cap),
    re-planned at current prices on every refresh. Each point goes to the recipe with the lowest expected
    cost (materials / chance to skill up, plus the recipe's price spread over the points it can still give).
    Trainer and vendor recipes are always available (vendor recipes show who sells them); drop recipes only
    when listed on the AH. Click a step to open its materials (count, price each, total, where to buy);
    a vendor recipe also shows its vendor, zone, coordinates and price, and clicking that line sets a map pin
    (and a TomTom arrow when TomTom is loaded). **Shop all** ticks the plan's crafts with their counts and adds
    every material you are short of (after what all characters hold) to the plan as buy entries, so they go
    in the Cart; buy each by hand, one purchase per item.
    Time-gated recipes (transmutes, Mooncloth; cooldowns from the game tables) are skipped by default;
    **Cooldowns: 1 day / 3 days / 1 week** lets the plan use as many as fit (one now, one per cooldown), and
    **Wait** shows how long a step takes. Learn levels, colours and sources come from `Sources.lua`, built by
    `python tools/gen_sources.py` from Wowhead Classic (with vendor locations from each vendor's page); WoW Forever-only recipes count once you know them.
  - **Raid Items**: 50 raid consumables (flasks, elixirs, potions, runes, food, scrolls, stones, class reagents; from Razmosis's
    raid prep list) as craft flips (craft cost, sale after the cut, profit) and timed flips: the lowest ask
    against its 7-day median (**Buy** 15%+ under, **Sell** 15%+ over) and the cheapest and dearest hour of day
    in your scans. Click a craft (`+`) for its materials and, for a vendor recipe, its vendor, zone and
    coordinates (click for a map pin). Pick **x1/x5/x10/x20** and **Shop open** adds the materials of every open
    craft you are short of to the plan and the Cart. The list is `RAID` in `Panels.lua`.
    **Raw materials** (button at the top of the tab) lists every raw material those crafts use: crafted in-between
    reagents (oils) are broken down, vendor goods are left out. Columns: how many raid recipes use it, now, usual
    (7-day median), vs usual, TSM market and whether the lowest ask is above or below it, buy/sell hours, sold per
    day and Buy/Sell/Hold. Click a material to list the raid crafts that use it.
- Run `python tools/gen_recipes.py` after a game patch to rebuild `Recipes.lua` (delete `tools\db2cache` first; it also applies the live recipe hotfixes).

## Scanning and other commands

The title bar shows when the next full scan is allowed and what the current scan is doing.

- **Full Scan** (Crafts window, or `/ax scan`): one `ReplicateItems` call. The server allows one per 15 minutes per account, shared with
  AuctionMaster, so the button reads its last-scan stamp and refuses while either is
  inside the window. A full scan another addon makes is captured for free.
- **Scan profession** (Crafts window) and `/ax watchscan` search items one by one. `/ax watchscan` searches each watchlist item for its full ladder. Watchlist = `/ax watch add <link|id>`
  + the import plan's items + reagents and products of known recipes (`/ax watch recipes` toggles that).
  Pacing: one search at least every 2 s, only when the client says its message system is ready; if the
  server drops a message the gap doubles (up to 20 s) and after 3 drops the scan stops. At most 150 items
  per click. Nothing ever repeats on a timer by itself: each scan needs a click and ends.
- Item names missing after a full scan load at 10 per second.
- Any search you do by hand is recorded too (hourly "browse" record).
- Also recorded: gold, skills, known recipes (open each profession window once), bag counts, bank counts
  (open the bank), your own auctions.
- Tooltips: lowest ask, units listed, age; on items you own, a post price (1c under the lowest real tier).
- `/ax import`: paste a plan string from Claude; plan items show in tooltips.

Data reaches disk on `/reload`, logout or exit (WoW only writes SavedVariables then).

History: everything from the last 24 h; one full scan per 6 h for days 2-3; one summary per day per kind
for days 4-30; at most 40 detailed full scans. The parser keeps everything it ever saw in SQLite, and the
shared price database (below) brings both PCs' history back into the item page chart (ranges up to 1y).

## Terminal (`/axt`)

A trading terminal that opens beside the auction house: market overview with movers, candle charts with
market depth with a Buy / Sell pane, deals, crafting, loot, a strategy lab, auctions, P&L and a ledger. Full scans
only run when you click **Full scan ready**. `/axt help` lists its commands.

## Plan string (what Claude writes)

```
AX1;B:<itemId>:<maxUnitCopper>:<qty>;S:<itemId>:<postUnitCopper>:<qty>;W:<itemId>
```
`B` buy up to qty at or below the price, `S` post qty at the price, `W` just watch. Example:
`AX1;B:2771:125:95;S:3576:140:20;W:2589`

Plans are advice only. Buy by hand in Blizzard's UI: one purchase per item (commodities buy the whole
quantity in one click), never a rapid series of small buys.

## Parser

```
python axparse.py            # once
python axparse.py --watch    # keep running, re-parse on every /reload
```
Reads `WTF\Account\*\SavedVariables\AuctionX.lua`, writes `data\auctionx.db` (SQLite: items, scans with
compressed ladders, daily, latest, tsm_snaps, chars, plan) and `data\latest.json` (newest ladder per item with min, qty, median, tiers,
`gone_per_day` from consecutive full scans, which counts cancels and expiries too, so it reads high), plus
`crafts`: per profession, every recipe priced with the same maths as the Crafts window, best profit first.

Ladders are `unit:qty[:own],...` in copper per item, ascending; `S<min>:<qty>:<median>:<tiers>` is a summary.
`axparse.ladder / stats / buy_up_to / gone_units / load_sv / load_recipes / craft_ranking` are importable (for a later MCP server).

## Shared price database (two PCs)

One PC (the database PC) holds `data\auctionx.db`; the other uploads its scans to it and gets
the combined history back. Nothing here talks to WoW or the auction house: it only copies files that WoW
already wrote.

- **Database PC**: `powershell -ExecutionPolicy Bypass -File tools\install-sync.ps1 -Role Server` adds a
  logon task that runs `pythonw axparse.py --watch --serve` (port 8765, home network only, log in
  `data\sync.log`). On every `/reload` or logout it stores the new scans, snapshots TSM's AppData.lua
  whenever the TSM app has refreshed it, rewrites `latest.json`, and writes the `AuctionX_History` addon
  into this PC's AddOns folder.
- **Other PC**: with the database PC on, run in PowerShell
  `iwr http://<database-PC-IPv4>:8765/install-sync.ps1 -OutFile $env:TEMP\ax.ps1; powershell -ExecutionPolicy Bypass -File $env:TEMP\ax.ps1 -Role Client -Server <database-PC-IPv4>`
  (the database PC's IPv4 address; its name can resolve to IPv6 first, which the server does not listen on).
  Its task (`%LOCALAPPDATA%\AuctionX\axsync-client.ps1`) uploads `AuctionX.lua` after each save and
  downloads `AuctionX_History` when it changes. If the database PC is off, it retries every 15 s.
- `-Remove` on either command deletes the task.

**Blizzard API snapshots (optional).** With a free API client from https://develop.battle.net/access/clients
saved as `data\blizzard_api.json` (`{"client_id": "...", "client_secret": "..."}`; `data\` is never
committed), the database PC also checks every 15 minutes for a new snapshot of the auction house (Blizzard publishes about one an hour) from Blizzard's Game Data API.
It is an ordinary web request, not a game request. Optional keys: `region` (`us`), `ruleset` (15 = Roleplay
PvP), `auction_house` (123 = its Alliance house), `house` (`Alliance-18`). Blizzard's terms allow keeping its
data 30 days, so these snapshots (and the days they made) are deleted after 30 days; your own scans stay.

`AuctionX_History` (generated, not in git): every scan of the last 7 days, one point per day to 60 days, one
per week to a year; History.lua stays a few MB. The chart picks it up on the next `/reload`.

Storage, all zlib-compressed, nothing ever deleted: each scan's full ladders and per-item stats (~110 KB per
full scan), one row per item per day (~110 KB a day), and TSM AppData (a full copy per section each week,
then only the rows that changed in each refresh). Roughly 1 MB a day, 30-45 MB a month, about 0.5 GB a year
at a few scans a day. `axparse.tsm_series(db, item_id, "min_buyout")` reads TSM history; `scan_ladders`,
`scan_stats`, `history_points` read scans. A database from before compression is converted on first start
(the old file is kept as `data\auctionx-v1-backup.db`).

## Updating

With WoW closed, run `tools\update.ps1` (it finds the AddOns folder on C: or D:, or pass `-AddOns <path>`):

```
powershell -ExecutionPolicy Bypass -File tools\update.ps1
```

It installs the latest release if it is newer than the installed TOC version and keeps the old copy as
`AddOns\AuctionX.bak`. A junctioned dev install is skipped (use `git pull`).

## Development

Feature branches open PRs into `integration`; `integration` opens PRs into `main`. Both branches require the
CI checks (luacheck, `stylua --check .`, Lua and parser tests, app `go test`) to pass. Bumping `## Version:` in
`AuctionX/AuctionX.toc` and merging to `main` publishes release `v<version>` with the addon zip and `AuctionX.exe`, and uploads the zip to CurseForge
(needs the `CF_API_KEY` Actions secret).

## Tests

```
python tests/test_parser.py
pip install lupa && python tests/run_lua_tests.py   # addon logic against a mocked game API
```

## License

GPL-2.0 (see `LICENSE`). The terminal in `AuctionX/Terminal/` is adapted from GPL-2.0 code; each of its
files notes that it was modified for AuctionX.
