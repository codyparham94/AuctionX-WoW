# AuctionX: reference for Claude

Dense map of the codebase for an AI agent. Human-facing guide: `docs/USER_GUIDE.md`.
State as of **2.11.1**. Keep this file and the user guide in step with the code (see `CLAUDE.md`).

## 1. What it is

WoW: Forever addon (client interface `16001, 16002, 16100`, Lua 5.1, retail-style `C_AuctionHouse` API on a
classic-era game). Crafting profit finder: scans the AH, prices all 2,336 item-making recipes of 13 professions
(materials vs sale), ranks by profit. Also: buy cart, bag posting, price charts, Waylaid Crates, Craftsman's
Writs, skill-up planner, raid consumables, ledger, inventory, gold. Plus off-game tools: Python parser +
shared SQLite DB + sync server, Go desktop app.

Repo layout:
```
AuctionX/            the addon (only this folder ships in the release zip / CurseForge)
axparse.py           SavedVariables -> SQLite + latest.json + AuctionX_History addon; sync server
app/                 Go + WebView2 desktop window (read-only), web/app.js ports the addon maths
tools/               generators (gen_recipes.py, gen_sources.py, gen_items.py, gen_icon.py),
                     Wowhead Forever collector (forever_collect.js), sync installers (install-sync.ps1,
                     axsync-client.ps1), release updater (update.ps1)
tests/               test_addon.lua (mocked WoW API, run via lupa), test_parser.py
.github/workflows/   ci.yml (lint/format/test/app), release.yml (tag + zip + exe on .toc version bump)
docs/                this file, USER_GUIDE.md
```

## 2. Hard invariants (never break)

1. **Ban safety / no automation.** Every server request starts from a hardware click or key press. No
   unattended loops, no timers that send AH requests on their own. Allowed: pacing timers *inside* a scan
   the user clicked (watch scan), and Buy all's search-ahead between presses (paced 1.5 s, throttle-checked,
   stops on its own). Exception by the user's choice (2026-12-02): the terminal's automatic full scan on
   AH open and every 15 min while it is open (Terminal/Scanner.lua, `autoScan`, `/axt autoscan off`).
2. **One hardware event = one purchase/post step.** `C_AuctionHouse.StartCommoditiesPurchase` /
   `ConfirmCommoditiesPurchase` / `PlaceBid` / `PostCommodity` / `PostItem` / `ConfirmPost*` are only
   called from `AX.CartStep`, `AX.CartBuyAll` (button, key binding `AUCTIONX_BUYALL`, `/ax buy`) and
   `AX.PostStep`. Exception: Buy all may call `StartCommoditiesPurchase` right after its own search results
   (pcall; asks the price only, the confirm still needs a press).
3. **Pacing constants** (Scan.lua): full scan = `ReplicateItems`, one per 15 min per account, shared with
   AuctionMaster (`AX.LastReplicate` reads its stamp; BootyBay Broker support removed in 2.8.1). Watch scan: >= 2 s between
   searches, only when `IsThrottledMessageSystemReady()`, gap doubles on
   `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` up to 20 s, stop after 3 drops, max 150 items per click,
   6 s per-item timeout. Item name loads 10/s. Cart searches >= 1.5 s apart (`SEARCH_GAP`).
4. **Never replace Blizzard or other addons' frames.** Only add frames, overlay textures, `hooksecurefunc`,
   `HookScript`. Exception: `OwnedColumns.lua` swaps the AH Auctions tab table *layout* via
   `SetTableBuilderLayout` and falls back to Blizzard's layout on any error; it also wraps every Browse
   results layout the game sets (`hooksecurefunc(ItemList, "SetTableBuilderLayout")`, re-set once with a
   `wrapping` guard) to append the "7d %" column after Blizzard's own columns. The terminal
   (`Terminal/`) opens its own window docked beside the AH; it doesn't replace the AH frame.
5. **Prices are copper per item** everywhere (ladders, plan, cart, post). Use `%.0f` not `%d` when
   formatting big copper values (WoW's `%d` overflows past 2^31).
6. **Read-only tabs.** Tabs only compute and display; the only writes to the game are the cart and post steps.
7. **No personal data in shipped/public text** (user guide, addon strings, release notes): no PC names,
   IPs, account names. The sync scripts have no `-Server` default: `-Role Client` and `axsync-client.ps1`
   require `-Server <IPv4 or name>` (existing client tasks already pass it, so they keep working).
8. CI must pass: `luacheck` (new globals go in `.luacheckrc` `globals`/`read_globals`), `stylua --check .`
   (v2.6.0, `stylua.toml`), Lua + parser tests, `go vet/test` in `app/`. `AuctionX/Terminal/` is excluded
   from luacheck (`exclude_files`) and stylua (`.styluaignore`): it keeps its upstream style.
9. **License: GPL-2.0.** `AuctionX/Terminal/` is adapted from a GPL-2.0 addon, so AuctionX ships under
   GPL-2.0 (`LICENSE` at the repo root and in `AuctionX/`, which goes in the release zip). Every file in
   `Terminal/` starts with a "Modified for AuctionX on <date>" line (GPL 2a); keep it, and add to it when you
   change a file. The upstream files carry no copyright notices, so nothing else has to stay. Never name the
   upstream addon in code, docs, commits or PRs.

## 3. Load order and module map

`.toc` order matters (each file adds to the shared `AX` table from `local ADDON, AX = ...`):

| File | Role | Key exports |
|---|---|---|
| Core.lua | event bus, money/ladder helpers, saved data, pruning, plan parsing, backfill, 2.4.0 ladder repair, missing-deps popup | `AX.On`, `Print`, `Money`, `Ago`, `Encode/Decode/Stats/Summarize`, `PostPrice`, `BuyUpTo`, `HouseKey/House`, `CharKey/Char/MergeChars`, `NoteItem/SellPrice/ItemName`, `latest`, `RebuildLatest`, `StoreScan`, `Prune`, `ParsePlan/SetPlan/PlanFor`, `RepairLadders`, `ImportBackfill`, `Owned` |
| Backfill.lua | optional embedded history export (`AX.BACKFILL`, `_ID`, `_HOUSE`); empty by default | |
| Scan.lua | full scan, passive search capture, watch scan, own auctions | `LastReplicate`, `FullScanWait`, `status`, `StartFullScan`, `LoadNames`, `WatchItems`, `StartWatchScan`, `WatchNext`, `StopScans`, `IsWatchRunning` |
| Character.lua | snapshot: gold, skills, bags, bank, stats, gold log, known recipes | `Snapshot`, `ReadStats` |
| UI.lua | `AX.Refresh`, browse-list plan tints, tooltips, import box, `/ax` slash handler | `Refresh`, `Tint`, `ShowImport` |
| Recipes.lua | generated (gen_recipes.py): `AX.RECIPES[skillLine] = {name, recipes = {[spell] = {name, item, count, "id:qty,...", yellow, grey, learn}}}`, `AX.COOLDOWN[spell]=secs` | |
| Sources.lua | generated (gen_sources.py): `AX.SOURCES[spell] = {learn, orange, yellow, green, grey, how, cost, recipeItem, soldBy, {npcIds}, {costItem, count[, "currency"]}}`, `AX.VENDORS[npc] = {name, uiMapId, zone, x, y, allianceReact, hordeReact}`, `AX.CURRENCIES`, `AX.TRAINERS[skill][rank]`, `AX.DROPS[spell]` | |
| Round.lua | rounded rectangles from textures (Media/Round, Ring4..Ring12, Shadow; drawn by tools/gen_round.py) | `RoundRect`, `RoundRadius`, `RoundShadow`, `ROUND_TEX` |
| Crafts.lua | pricing engine + main window (Crafts/Favorites tabs, Deals), Gold tab, `TAB_ORDER`, merchant capture, profession-window button | `LearnSkill`, `VendorPrice`, `MarketSales`, `TSM`, `ScanUsual`, `Usual`, `GonePerDay`, `Current`, `UnitCost`, `PriceRecipe`, `KnownSets`, `ProfessionItems`, `Signal`, `RankProfession`, `Deals`, `StockUp`, `SortRows`, `RefreshCrafts`, `PricesChanged`, `ProfessionIcon`, `OpenTab`, `ToggleCrafts`, `PANELS`, `UI` (shared widgets) |
| Theme.lua | 10 color themes for the /ax window, window opacity, gear-button Settings menu (themes + opacity slider), `/ax theme`, `/ax opacity` | `THEMES`, `DEFAULT_THEME`, `FindTheme`, `ThemeKey`, `ApplyTheme`, `ToggleThemeMenu`, `RefreshThemeMenu`, `ThemeCommand`, `OPACITY_DEFAULT/MIN/MAX`, `WindowOpacity`, `SetOpacity`, `OpacityCommand` |
| Ledger.lua | mailbox reader, ledger summary, `HouseChars`, `IdByName` | `HouseChars`, `LedgerSummary`, `PruneLedger` |
| Panels.lua | Auctions, Ledger, Inventory, Vendor, Skill Up, Raid Items tabs; `PanelKit` table widget | `Holdings`, `ShoppingList`, `MyAuctions`, `Inventory`, `PriceHistory`, `VendorFlips`, `SkillPlan`, `PlanMaterials`, `RecipePrice`, `RecipeCostText`, `RecipeVendor`, `PinVendor`, `RaidRows`, `RaidRawRows`, `RaidView`, `PanelKit` |
| Crates.lua | Waylaid Crates tab, cheapest buy-vs-craft fill | `CRATES`, `CRATE_TIERS`, `CrateProducers`, `CheapestFill`, `CrateRows` |
| Writs.lua | Craftsman's Writs tab | `WRITS`, `WRIT_TIERS`, `WritList`, `WritRows` |
| Cart.lua | ticks, cart data, Buy next / Buy all state machine, Cart tab, key binding | `CartItems`, `CartAdd`, `CartMax`, `SetPick/IsPicked/PickCount/AddPicksToCart`, `CartAddTracked`, `CartPlanCommodity`, `CartPlanItem`, `CartStep`, `CartBuyAll`, `CartRows`, global `AuctionX_BuyAll` |
| Post.lua | bag post window docked right of the AH or in the terminal's Post from bags tab | `PostAt`, `BagPostPrice`, `BagItems`, `PostStep`, `TogglePost`, `PostDock` |
| Reagents.lua | AH/vendor price line under each reagent in the profession window | `ReagentPriceText` |
| RecipeInfo.lua | "?" recipe source box (vendors, trainers, AH, drops, Wowhead link) | `SpellForItem`, `RowSpell`, `RecipeInfoLines`, `ShowRecipeInfo` |
| Chart.lua | item-page price chart + stats box on AH ItemBuyFrame / CommoditiesBuyFrame; reads `AuctionX_History` | `CHART_RANGES`, `HistoryPoints`, `ChartSeries`, `ChartStats`, `ChartInfo`, `ChartRefresh`, `ToggleChart`, `chartPages`; wraps `AX.Refresh` |
| Candles.lua | pop-out candlestick window | `CANDLE_RANGES`, `CANDLE_SLOTS`, `TzOffset`, `CandleSlot`, `Candles`, `MovingAvg`, `CandleStats`, `PriceWall`, `ShowCandles`, `CandlesCommand`, `HideCandles`; wraps `AX.Refresh` |
| Window.lua | movable/resizable/scalable Blizzard AH frame, saved spot and size, logo, collapsible filters | `ClampAHScale`, `RescaleOffsets`, `AHWindowCommand`, `AHReflow`, `ToggleAHCategories` |
| AHSkin.lua | AH Browse page market cards, "Categories" heading, `/ax ah cards` (wraps `AHWindowCommand`) | `Thousands`, `LastFullScan`, `AHCardValues`, `ToggleAHCards` |
| OwnedColumns.lua/.xml | AH Auctions tab: Buyout, Market, Gap, Total columns (Bid removed); Browse results "7d %" column (cell kind `chg`: `minPrice` vs `ScanUsual(id, 7)` or `Usual(id)`, green below / red above, gray within 0.5%) | `LowestOther`, `OwnedFigures`, `GapText`, `InstallOwnedColumns`, `WeekChange`, `ChangeText`, `InstallBrowseColumn`, global `AuctionXOwnedCellMixin`, template `AuctionXOwnedCellTemplate` |
| Bindings.xml | `AUCTIONX_BUYALL` -> `AuctionX_BuyAll()` | |

`AX.SortRows` is stable (ties keep input order) so rows don't swap between refreshes; PanelKit `Fill` redoes
the row tooltip when a refresh changes the item under the mouse (`row.tipId`).

`AX.Refresh` chain: UI.lua defines it (tint + `RefreshCrafts`); Chart.lua and Candles.lua each wrap the
previous one. Anything that changes prices calls `AX.PricesChanged()` (marks Crafts dirty) then `AX.Refresh()`.

## 4. Data model

### Ladder strings
`"unit:qty[:own],unit:qty,..."` ascending unit price, copper per item; `own` = player's units in that tier
(only when > 0). Summary (old scans): `"S<min>:<qty>:<median>:<tiers>"`. Decoded tiers: `{price, qty, own}`.
`AX.Stats` -> min, total qty, unit-weighted median, tier count.

### SavedVariables `AuctionXDB` (account-wide, one file)
```
version = 1
houses[houseKey] = { scans = { {t, kind="full"|"watch"|"browse", items={[id]=ladder}, n?, by?, summary?}, ... },
                     cart = { [id] = {q, got, why?} } }
chars[name] = { house, class, level, gold, t, skills={[prof]={r,m,h?}}, bags={[id]=n}, bank, bankAt,
                mail, mailAt, auctions={{id,q,b,u,left,sold?}}, auctionsAt, recipes={[prof]={[key]={name,out,n,r,d}}},
                stats={[statName]=string}, statsAt }
items[id] = { n = name, q = quality, v = vendor sell price }
watch[id] = true                      -- manual watchlist (+ crates/writs "Watch" buttons)
plan = { t, raw, list = {{a="B"|"S"|"W", id, p, q}} }
vendor[id] = copper                   -- merchant capture (unlimited stock, plain gold, reagents only)
ledger = { list = {{t, k="sold"|"bought"|"expired"|"cancelled", name, id, q, g, ch}}, seen = {[key]=n} }
goldLog["YYYY-MM-DD"] = account total copper
lastReplicate = time of last full scan (ours or a captured one)
settings = { watchRecipes, crafts={qty,tracked,hidden,fav}, back, chart, chartRange, candles={range,ma,tsm,style,pos,size},
             postDuration (1|2|3), postHidden, ahWin={x,y,s,w,h}, ahLocked, ahCatsHidden, ahLogo, ahCards (false = market cards off), depsNoticed, backfillId, ladderFix,
             theme (THEMES key; nil = "goldsteel"), opacity (0.6-1 window opacity; nil = 0.97) }
```
- **House key** = `UnitFactionGroup .. "-" .. C_GameRules.GetCurrentGameModeRecordID()` (fallback realm
  name). Same key AuctionMaster uses. Characters key by **name only** (`AX.CharKey`, realm came back empty
  at times); `AX.MergeChars` folds old `Name-Realm` entries. Assumes one realm per game mode.
- `AX.latest[id] = {t, s, tiers?}`: newest ladder per item for the current house (rebuilt at login).
- **Pruning** (`AX.Prune`, at login/logout/AH close/each StoreScan): keep 30 days; < 24 h everything;
  24 h - 3 d one full scan per 6 h bucket (watch/browse merge per bucket); > 3 d one record per kind per
  day, summarized; at most 40 detailed full scans per house. The parser keeps everything in SQLite.
- Data reaches disk only on `/reload`, logout or exit.
- Ledger keeps 90 days. Ticks (`picks`) are not saved. Cart is saved per house.

### Other addon data read
`TSM_API.GetCustomPriceValue(key, "i:"..id)` (cached 60 s) with keys `dbmarket`, `dbminbuyout`,
`dbnumauctions`, `dbregionmarketavg`, `dbregionsoldperday`, `dbregionsalerate`, `dbhistorical`.
`AuctionMasterDB.global.scan.data.lastScan` (throttle only). BootyBay Broker is no longer read by the addon
(2.8.1, user does not run it); the desktop app (`app/data.go`) still reads its SavedVariables if present.
`_G.AuctionX_History` (generated addon, optional dep): `{v, t, houses={[house]={[id]="dt,min,qty,med;..." base36}}}`.

## 5. Pricing rules (Crafts.lua unless noted)

- `AX.Current(id)` -> tiers, src, t: our ladder if < 2 h old (`FRESH`); else TSM `dbminbuyout` as one tier
  `{min, dbnumauctions or math.huge}` (src "TSM"); else the stale ladder; else `{}`. Summary -> one tier.
- `AX.Usual(id)` = TSM `dbmarket` -> own 7-day median of lowest ask per scan (`ScanUsual`) -> TSM
  `dbregionmarketavg`. `hist.usual` is only built for ids passed to `BuildHistory` (current profession).
- `AX.GonePerDay(id)` = TSM `dbregionsoldperday` -> units gone between consecutive full scans <= 48 h apart.
- `AX.MarketSales(id, n)`: inferred public sales: units gone from tiers priced <= the next scan's top tier
  between two detailed scans <= 2 days apart. Cancels look like sales. Drives "Last sold" and the expanded
  craft's sales line.
- `AX.UnitCost(id, need)`: walk tiers cheapest first, stop at vendor price; vendor covers the rest.
  Returns total, top AH unit, units short, units from AH. Vendor price = `db.vendor` or `VENDOR_SEED`
  (threads 2320/2321/4291/8343/14341, 2678, 159).
- `AX.PriceRecipe(rec, crafts)`: cost = sum of UnitCost; sale unit = `PostPrice(ladder)` (1c under lowest
  tier, skipping a lowest <= 3-unit tier > 20% below the next) or TSM min - 1, or usual; if post >
  1.5 x usual -> spike, use usual. `sale = unit * units * 0.95`. Deposit = vendor sell x 0.6 x units (24 h);
  `depositCost = deposit x (1 - TSM dbregionsalerate or 0.5)`. `profit = sale - cost - depositCost`.
  `missing` = not enough listed/vendor to cover materials (sorted last, shows "no price").
- `AX.Signal`: Wait if missing, profit <= 0, spike, or cost > 1.2 x usualCost; Fair if `r.sold` (GonePerDay)
  < `SLOW` (0.1); Buy if cost <= 1.05 x usualCost (or no usual); else Fair. Mirrored in app/web/app.js `Signal`.
- `AX.LearnSkill(spell, rec)`: recipe item's required skill (`rec[7]`) -> `SOURCES[spell][1]` -> yellow
  (estimated, shown with `~`); capped at 300.
- `AX.Deals(skill, days)`: items used by >= 1 recipe of *this* profession (`used > 0`; its own products are
  in `ProfessionItems` too), not vendor-priced, whose lowest ask by someone else (tiers minus own units
  `tier[3]`) is <= 0.8 x `ScanUsual(days)` (or TSM dbmarket). `n`, `cost`, `listed` exclude own units.
- `AX.CheapestFill` (Crates.lua): min of buy (UnitCost) vs craft with a known (me/alt) recipe, recursive
  3 levels, cycle guard; cheaper unknown recipe returned as `learn`. Used by Crates, Writs, chart stats box.
- Skill Up (`AX.SkillPlan`, greedy per point): chance = 1 below yellow, linear to 0 at grey; score =
  cost/chance + acquire / remaining points; acquire = 0 known, trainer cost, vendor price (+ cost item at
  usual; currency-only or unknown-price vendor recipes excluded), drop recipe only if its item is listed on
  the AH. Thresholds from `SOURCES`, else guessed `learn = 2*yellow - grey`. Cooldown recipes get
  `floor(wait/cd)+1` crafts (none when "skip").
- Raid (`RAID` table in Panels.lua, 50 rows `{category, spell|nil, itemId}`): craft flip via PriceRecipe;
  timed flip Buy/Sell at -/+15% vs 7-day median (>= 3 points else Usual); buy/sell hour from `HourStats`.
  Raw view breaks crafted reagents down via `MakerOf` (not transmutes, depth 3), drops `VENDOR_GOODS` and
  vendor-priced items.
- Crates: `AX.CRATES[id] = {name, tier, green?, {{item, qty, unsure?}}}`; Favor per tier in
  `CRATE_TIERS` (white/green; Artisan unconfirmed). Per Favor = (crate ask + cheapest fill) / Favor.
- Writs: `AX.WRITS[id] = {itemName, tier, itemId, qty, customer|nil, unsure?}` (94 listed; ids
  264011-264160, tier by id). Writs seen in scans named "Craftsman's Writ: X" are auto-added by recipe
  name (`found`). `WRIT_TIERS = {name, rep, coinCopper, sealedWritId}`. Net = writ ask (0 if held) + fill -
  coin; ranked per 100 rep. Sealed Writs use the tier's average fill.
- Cart max price `AX.CartMax` = TSM dbmarket -> Usual. Market post price `AX.PostAt` = TSM dbmarket -> Usual,
  whole copper, min 1c (2.6.2; 2.6.0 rounded to silver, wrong). The post window asks `AX.BagPostPrice` =
  `AX.LowestOther` (lowest listing by someone else: fresh scan, TSM dbminbuyout, older scan), rounded to
  copper, else `AX.PostAt`.

## 6. Flows

### Scans (Scan.lua)
- **Full**: `AX.StartFullScan` (button, `/ax scan`): requires AH open, not reading, `FullScanWait()==0`;
  waits up to 30 s for `IsThrottledMessageSystemReady`, sets `db.lastReplicate`, calls `ReplicateItems`.
  `REPLICATE_ITEM_LIST_UPDATE` (ours *or another addon's*, once per throttle window) -> `ReadReplicate`
  reads in 4 ms slices, builds ladders, `StoreScan({kind="full"})`, `LoadNames`.
- **Passive**: `COMMODITY_SEARCH_RESULTS_UPDATED` / `ITEM_SEARCH_RESULTS_UPDATED` -> `Record` into the
  running watch record or an hourly `browse` record. Item results: `buyoutAmount` is already per unit
  (2.4.0 fix; older data repaired once by `RepairLadders`). Gear of all item levels shares one ladder.
- **Watch** (`AX.StartWatchScan(list)`): default list = `db.watch` + plan items + (if `watchRecipes`) reagents
  and products of every known recipe. "Scan profession" passes the profession's non-vendor items sorted
  stalest first. Commodity results request the rest of the ladder once (`RequestMoreCommoditySearchResults`).
- **Own auctions**: `OWNED_AUCTIONS_UPDATED` -> `char.auctions` (per-unit `u`).

### Character (Character.lua)
Snapshot 2 s after `PLAYER_ENTERING_WORLD`, `PLAYER_MONEY`, `BAG_UPDATE_DELAYED`, `SKILL_LINES_CHANGED`;
logout snapshot skips gold (reads 0). Bank on `BANKFRAME_OPENED/CLOSED`, `PLAYERBANKSLOTS_CHANGED`.
Statistics matched by words (gold, auction, vendor, ...). Recipes merged (never replaced) on
`TRADE_SKILL_SHOW/LIST_UPDATE/UPDATE` and `CRAFT_SHOW/UPDATE` (modern `C_TradeSkillUI` first, else classic
API; skips linked/guild/NPC windows). Mail contents on mailbox open (Ledger.lua).

### My auctions / holdings (Panels.lua)
`AX.MyAuctions`: `r.left = a.left - (now - auctionsAt)`; `r.gone` when it reaches 0 and not sold ("ended?",
no undercut/repost, left out of the boxes). `Holdings` (Inventory "On AH", Cart/shopping) skips such listings.
Sort: undercut desc, then live before ended, then name, character.

### Ledger (Ledger.lua)
`MAIL_SHOW`/`MAIL_INBOX_UPDATE` -> `ReadMail` (never takes/deletes mail): invoices seller/buyer
(`bid - consignment` for sales), subjects matched against `AUCTION_EXPIRED_MAIL_SUBJECT` /
`AUCTION_REMOVED_MAIL_SUBJECT`. Dedupe key `kind|name|qty|amount|arrival/600` with a count, so identical
mails each count once.
`AX.LedgerSummary`: sold and expired count **units** (`e.q`), cancelled counts mails, `sales` = sale mails;
`expirePct = expired / (sold + expired)` in units (2.7.x; before it mixed auctions and units). Same in app.js.

### Main window chrome (Crafts.lua)
`RefreshCrafts` shows Expand/Track/Profitable/Search only on Crafts and Favorites, Known only also on Skill Up;
the scan buttons and profession switcher always. The window is see-through on purpose (fill `WINBG` = theme
bg at `AX.WindowOpacity()`, 100% = solid; the old black underlay is gone), with `AX.RoundShadow`. Title bar and
bottom ribbon have no fill of their own (hairline `LINE` above the ribbon). Tabs sit on a rounded `TRACK`
frame (tabs one frame level above it); `Card(parent, y, h)` draws the rounded card behind the Crafts list and
Deals tables; `Primary(b)` = accent-filled main button with dark text (`AuctionXFontDark`): Full Scan and Add
to cart. Gold tab boxes compare with the newest `goldLog` day on or before
1 / 7 days back (note "vs <date>"); day box blank when that entry is the same as the week one.

### Ticks and cart (Cart.lua)
- Tick keys: Crafts rows `c:<spell>` (output, `r.units`) and `m:<spell>:<id>` (material qty); PanelKit
  tables with `t.pick` set (`raid`, `raw`, `skillup`, `crates`, `writs`) use `<pick>:<parent>:<id>` with
  qty `e.need or e.cartQty`. "Add to cart" (window ribbon) sums by item into the cart.
- `StockUp` (Crafts Stock up, Skill Up Shop all, Raid/Crates/Writs Shop open) also writes B/S plan
  entries and `CartAdd`s AH materials. `CartAddTracked` = old Shopping list (tracked crafts x qty minus
  all-character holdings, no vendor goods).
- **Buy next** (`AX.CartStep`) phases: idle -> `search` (SendSearchQuery, 8 s no-answer skip) -> `ready`
  (plan made from results) -> commodity: `price` (StartCommoditiesPurchase) -> `COMMODITY_PRICE_UPDATED`
  checks total <= planned and unit <= max else cancel -> `confirm` -> `buying` (ConfirmCommoditiesPurchase)
  -> `COMMODITY_PURCHASE_SUCCEEDED`; items: `ready` -> `buying` (PlaceBid(auctionID, buyout*qty)) ->
  `AUCTION_HOUSE_PURCHASE_COMPLETED`. Commodity plan buys cheapest units <= max (excluding own) up to
  left and gold; item plan takes the cheapest stack <= max that fits (not own). Steps stale after 15 s.
  Refuses while a watch scan runs. Skipped items (over market, none listed, no price) reset each round.
- **Buy all** (`AX.CartBuyAll`): sets `buy.auto`; `Prep` searches the next item (1.5 s gap, throttle
  ready), on commodity results immediately asks the price (pcall, 4 s fallback to `ready`); each press
  performs the pending ready/confirm step. Stops: cart done, AH closed, 3 failures in a row, watch scan.

### Post (Post.lua)
Window `AuctionXPost` parented/anchored right of `AuctionHouseFrame` (so it moves/scales with it). Lists
unbound, `IsSellItemValid` bag items grouped by id, sorted by value, each priced `AX.BagPostPrice` (lowest
current listing). `AX.PostDock(parent)` moves the window into the terminal's "Post from bags" tab
(`UI.tabs.post` in Terminal/UI/Main.lua, Refresh docks it, OnHide calls `PostDock(nil)` to put it back beside
the AH); `win.hosted` keeps it shown on AH open and its close x hidden. Rows stretch to the window width.
The terminal's "AuctionX" tab (`UI.tabs.ax`) does the same with the /ax window: `AX.CraftsDock(parent)`
(Crafts.lua) reparents `AuctionXCrafts` into the tab, scaled to fit (never above 1), not movable;
`CraftsDock(nil)` puts it back on UIParent (HIGH, centered, hidden). Both docks do nothing on `nil` unless
the window is hosted, so a standalone window is left alone. Tab hosts: `hostTab(dock, note)` in UI/Main.lua. Durations index 1/2/3 labelled from
`AUCTION_DURATION_*` (fallback 2h/8h/24h), saved `postDuration`. `PostStep`: first ticked item with a
price; commodity -> `PostCommodity(loc, dur, allUnits, unit)`; else `PostItem(loc, dur, oneStack, nil,
unit*qty)`. If the call returns true (client wants confirmation), next press calls `ConfirmPost*`.
Closing it sets `postHidden`. `win.opener` = "Post from bags" button on the AH title bar (TOPRIGHT -30,-1,
left of the close X, frame level ah+25 so it sits above the drag bar), always shown, calls `AX.TogglePost`.

### AH page chart (Chart.lua) and candles (Candles.lua)
Hooks `ItemBuyFrame` (`SetItemKey`) and `CommoditiesBuyFrame` (`SetItemIDAndPrice`). Shrinks Blizzard's
list to fit a box under it (item page: price chart + units chart + stats; commodity page: combined chart,
stats under the buy controls, never over the Buy button). Series = `AuctionX_History` points + own scans,
deduped by second. Ranges 24h/3d/7d/1mo/3mo/1y (`settings.chartRange`, default 7d). `/ax chart` toggles
`settings.chart`. Fills under the lowest-ask line, dashed TSM line, grid, last-price dot + value, legend in
the footer. "Pop Out Chart" (`page.pop`, UIPanelButtonTemplate, made in `Hook`, placed by `PlacePop`: centred
on the page, level with `frame.BackButton`; fallback above the frame) shows even with the chart off ->
candle window (dialog-box backdrop, tooltip-border panels): range dropdown 6 hours..1 year (default 1 week),
style dropdown Candles/Line/Area, MA 7/25 + TSM check boxes, `AX.Candles(pts, slot, tz, fillTo)` carries the
last close through empty slots (n = 0, grey, no volume bar), coin-icon labels (`GetCoinTextureString`),
`AX.PriceWall` in the depth ladder, wheel zoom up to 366 days, drag pan, double-click reset. Position/size
saved in `settings.candles.pos/size`; default anchors right of `AuctionXPost` or the AH; `/ax candles reset`.

### Themes (Theme.lua)
Palette tables live in Crafts.lua (`BG BAR LINE EDGE ACCENT TABBG HEAD` + accent-alpha `ACCENT_FILL` .3,
`ACCENT_BAR` .55, `ACCENT_HL` .12, `ACCENT_ROW` .08), exposed as `AX.UI.PALETTE` (keys bg, bar, line, edge,
accent, tab, head, accentFill, accentBar, accentHL, accentRow). `AX.ApplyTheme(key)` copies the theme's
values INTO those tables (never replace them: every widget holds references) and calls `AX.UI.Repaint()`,
which recolors everything registered by `Tex`/`Flat` with a palette table or by `Ink(fs, color)` (weak-keyed
`painted` map), then `RefreshCrafts` for state-dependent borders. `CreateWindow` calls
`ApplyTheme(nil, true)` first. Use palette tables (not literal colors) in new /ax-window widgets so they
follow the theme; AH-frame widgets (Chart, Candles, Post, OwnedColumns, Window) are not themed.
Derived palette keys `win` (bg at the window opacity) and `track` (tab at .55) are also filled by ApplyTheme;
`AX.SetOpacity(v)` clamps to 0.6-1, rounds to 1%, saves (nil at the 0.97 default) and re-applies the theme.

### Rounded look (Round.lua + Crafts.lua `Flat`)
No corner radius in the client, so `AX.RoundRect(frame, r, layer, noEdge)` builds one: 4 quarter-circle
corners (Media/Round.tga) + 3 strips for the fill at BACKGROUND -7, 4 quarter-ring corners (Media/Ring<r>.tga,
a 1px ring at radius r) + 4 1px lines for the edge at -6; tinted with SetVertexColor (alpha works, no overlap).
r is clamped to 4-12 (the rings shipped) and to half the frame's size, so size a frame before rounding it.
`U.Flat(frame, bg, edge, radius)` (default radius 6) uses it for every /ax-window widget and replaces the
frame's `SetBackdropColor` / `SetBackdropBorderColor` so old calls keep working; widgets whose parent chain
reaches `AuctionHouseFrame` (Post.lua) keep the square backdrop. Edge color rules (`RoundPaint`): theme `EDGE`
= faint white hairline (.09), `ACCENT` = bright accent edge ("on"; a `U.Button` also gets an accent-tinted
fill), anything else as given. `U.Button(parent, text, w, onClick, h, radius)`: radius h/2 = pill/circle
(title-bar buttons use 11). Hover shapes are fill-only RoundRects on the HIGHLIGHT layer (`RoundHover`).
The Settings button shows Media/Gear.tga (white glyph, vertex-tinted); a spell icon with `SetMask` rendered garbled in game (2.9.0), so no masks.
Regenerate the textures with `python tools/gen_round.py` (needs Pillow).

### AH window (Window.lua)
Drag bar over the title (frame level ah+20; anything clickable on the title bar must sit above it) +
whole-frame drag. The drag bar has no hover tooltip (removed in 2.8.1: it covered the window top); only the
grip has one. Gold grip hanging below the bottom-right corner: native `StartSizing("BOTTOMRIGHT")`,
bounds Blizzard's size (captured on first show = minimum) to 2x. Ctrl+wheel on the title bar scales 0.5-1.6.
Saved `settings.ahWin = {x, y, s, w?, h?}` (top-left in UIParent coords; w/h only when not Blizzard's
size), re-applied on show and after `UpdateUIPanelPositions`, but never while moving or sizing (that caused
the window to jump back and forth mid-drag). `SetUserPlaced(false)` so the client layout cache is not used.
`AX.AHReflow()` (debounced, on `OnSizeChanged` and filter toggle) sets `list.tableBuilderLayoutDirty = true`
and calls `UpdateTableBuilderLayout` (Blizzard only re-sizes columns to the ScrollBox width when that flag
is set; without it the columns kept their old width and left an empty strip on the right), then refreshes
the AH lists and calls
`AX.ChartRelayout()` (Chart.lua: re-runs Layout for shown pages).
AX tab (2.8.2): `ah.axTab` (global `AuctionXAHTab`, `PanelTabButtonTemplate` with fallbacks) on the bottom tab
row, click = `AX.ToggleCrafts()`. Not added to `ah.Tabs` (no Blizzard tab-selection taint); `PlaceAXTab`
anchors it right of the rightmost shown tab (`ah.Tabs` + `AuctionHouseFrameTab1..20`), on hook and 0.2 s
after every `AUCTION_HOUSE_SHOW` (other addons add tabs late).
Logo: our own texture `Media/Logo.tga` (128x128 coin) on a child frame over the NPC portrait;
`settings.ahLogo = false` hides it. Category filter collapse: button above `CategoriesList`; collapsed =
width 1, alpha 0, mouse off (`settings.ahCatsHidden`), so frames anchored to its right edge take the room.

### AH market cards (AHSkin.lua)
On `AUCTION_HOUSE_SHOW` (after Window.lua's hook): five cards (tooltip-border panels, bg 0,0,0,.55, gold
label, large value, grey note) in a frame anchored above `BrowseResultsFrame` (BOTTOMLEFT/RIGHT to its TOP +6);
while shown, every TOP* anchor of `BrowseResultsFrame` is moved down `CARD_H + GAP` (54 + 6) and restored
from the saved points when hidden (results OnShow/OnHide, `settings.ahCards`). Values from
`AX.AHCardValues()`: listings = newest `kind="full"` scan of this house (`n`, item count, age), tracked =
`#AX.latest`, mine = `AX.MyAuctions` live rows / undercut (`r.by`), gold = `GetMoney`, scan =
`FullScanWait`. OnUpdate redraws the countdown each second and the rest every 10 s (no AH requests). The
Full scan card's click calls `AX.StartFullScan` (hardware click). When `FullScanWait() <= 0` the card gets a
gold border and a pulsing gold `scan.glow` (alpha on OnUpdate), and plays one `PlaySound(SOUNDKIT.READY_CHECK)`
on the not-ready -> ready change while the cards show (`scan.ready` false -> true; not on first draw). It never
starts a scan by itself. "Categories" heading: font string on a
holder over `CategoriesList`, shown with the list and hidden when collapsed (`hooksecurefunc(AX,
"ToggleAHCategories")`).

### Terminal (`AuctionX/Terminal/`, `/axt`)
A trading terminal lifted 1:1 from a GPL-2.0 addon (see invariant 9): its own window (`AuctionXTerminalFrame`,
`UI/Main.lua`, 1200x654, min 1050x614). When the AH opens (`settings.dock`) it takes the game AH window's
top-left spot and `AX.TuckAH(true)` (Window.lua) moves the game window out of sight: alpha 0, unclamped,
anchored off the left edge of the screen; `Apply` keeps it there while `tucked`. It stays shown, so the AH
session, buying, posting and scans keep working. A tuck asked before `AuctionHouseFrame` exists (first AH open
of a session) is kept as pending and applied by `Apply` once `Hook` finds the frame. The game window never
shows at the AH: closing the docked terminal while tucked closes the AH (`C_AuctionHouse.CloseAuctionHouse`),
and `AUCTION_HOUSE_CLOSED` calls `AX.TuckAH(false)` (alpha 1, clamped, the saved points back or Blizzard's
`UpdateUIPanelPositions`, `Apply`). `AX.AHTucked()`; the Quick sell panel (UI/SellPresets.lua) stays hidden
while tucked. Title bar: Options, then **AX** (opens the AuctionX tab); **Refresh**
left of the close X (`UI.refreshButton`: `FI.AXHistory:Run()`, `FI.Auctions:Query()` at the AH, redraw the
tab). Sidebar: Market (AuctionX, Overview, Chart), Opportunities (Deals, Crafting, Loot, Lab), Portfolio (Auctions,
Post from bags, P&L, Ledger).
Header: scan status, market picker (home / neutral AH), scan button. Also tooltips, bag/bank value panels,
price alerts, the Chart tab's price ladder (Ladder.lua), quick buy (QuickBuy.lua, macro
`/click AXTBuy LeftButton 1`), one-press posting (`/axt sell`), Auctionator import, shipped price history
(`Seed/Data.lua`, global `AuctionXSeed`), dungeon loot tables (`Loot/Data.lua`).
- Namespace: `Terminal/Core.lua` makes `AX.Terminal`; every other file starts
  `local FI = select(2, ...).Terminal`. Own event dispatcher (`FI:On`, own events `FI_*`), own saved data
  `AuctionXTerminalDB` (toc `SavedVariables`), global `AuctionXTerminal`. It doesn't read `AuctionXDB`.
- Left out on purpose: guild sync (upstream Sync.lua), price-history sharing (Share.lua), the guild
  leaderboard (UI/Leaderboard.lua). Partner.lua stays because the Ledger tab sums trades with it, but its
  `Y` is a local stub: nothing is sent, `P.ready = false`, and the Ledger's link box is hidden
  (`showLink` returns early); only the "You" summary card shows and the who picker is hidden. Pack.lua stays (it defines `FI:Item`/`FI:Price`) but never loads the separate
  daily-price addons: `P:Load` returns "AuctionX uses your own scans and the shipped history".
- AuctionX's history (Terminal/AXHistory.lua, `FI.AXHistory`): merges `AuctionX_History` (house
  `AX.HouseKey()`, `AX.HistoryPoints`) and `AX.House().scans` (`AX.Stats`) into the terminal's home market
  with `History.Merge(..., { fine = true })` (points within 10 min skipped), 6 ms a frame. Runs 6 s after
  login/reload, on `FI_AH_CLOSED` and on Refresh; `FI.db.axHistoryT` / `axScanT` remember what came over.
- Full scans: automatic on AH open and every 15 min while the AH is open (Scanner.lua `auto` frame, every
  5 s checks `ahOpen`, `autoScan`, idle and `CooldownLeft() == 0`), the user's choice 2026-12-02;
  `/axt autoscan off` goes back to clicking. The header button scans on click too, `/axt scan` too. A
  scan started by AuctionX (cards, /ax scan) is read by the terminal and vice versa (both listen to
  `REPLICATE_ITEM_LIST_UPDATE`). No owned-auctions query on AH open, after a cancel or after a sale
  (Auctions.lua): the list is read when the game sends it, or on the Auctions page's Refresh click. Live
  listings for Market Depth load on a click of the "Market Depth" title (UI/Chart.lua), never on the 10 s
  redraw. Ladder buys stay two clicks (price, then confirm); quick buy and `/axt sell` do one step per press.
- Chat lines from the terminal start "AuctionX Terminal:" (`FI:Print`). `FI:FindItem` also matches names from
  `AuctionXDB.items[id].n` (items the game hasn't loaded yet).
- Portrait: the AX coin (`Media/Logo`) on the portrait's center; the minimap button uses it too.
- Tests: `tests/test_addon.lua` "terminal" block loads every `Terminal\` file listed in the toc, fires
  `ADDON_LOADED`/`PLAYER_LOGIN` and fails on any error from the files or their event handlers.

## 7. Slash commands (`/ax`, `/auctionx`) - UI.lua

The terminal has its own: `/axt` (Terminal/Core.lua, `/axt help` lists them) and `/axt2` (Crafting tab).

`` (or `crafts`, `c`) toggle window; `scan` full scan; `watchscan`; `post` toggle post window; `ah [reset |
scale <n> | lock | filters | logo | cards]`; `buy` Buy all step; `theme [name|number|list]`; `opacity [60-100]` (or `alpha`); `cart` open Cart tab; `chart` toggle page chart; `candles [link|id]`;
`import` plan box; `watch [add|del|remove <link|id> | clear | recipes]` (no arg lists). Unknown -> help line.

Plan string: `AX1;B:<id>:<maxUnit>:<qty>;S:<id>:<postUnit>:<qty>;W:<id>` (whitespace ignored). Tints browse
rows (B green, S blue, W yellow) and adds a tooltip line.

## 8. Tabs (`AX.PANELS` registry)

Each panel def: `{key, label, create(parent, top) -> frame, refresh(frame), onShow?}`; frame may set
`Scroll(delta)`. Order from `AX.TAB_ORDER` in Crafts.lua:
`crafts, raid, finds(label "Vendor"), crates, writs, skillup, favorites, auctions, ledger, gold, inventory, cart`.
Window width `W = 942`, tab 73 px + 3 gap: **the bar is full at 12; a 13th tab will not fit** (needs a
redesign, e.g. a second row or a "More" menu). Crafts and Favorites are drawn by Crafts.lua itself
(`win.body`); the rest use `AX.PanelKit` (`Panel, Title, Foot, Boxes, Table, Fill, Scrolls, Name, M, N, Pct`).
`Table` rows: left click -> `t.click(e, button)` hook or search AH; tick box if `t.pick`; "?" button if
`AX.RowSpell(e)`; child rows (`e.child`) indent and tint, `e.open` tints the parent.
Sorting everywhere: `AX.SortRows(list, s)` with header click cycling desc -> asc -> off (text columns
start A-Z); `missing` rows always last; nil values last.

## 9. Off-game tools

- **axparse.py** (stdlib only): `load_sv` (Lua table parser), `ingest` (never deletes; summary never
  overwrites detail; chars replaced only by newer `t`), SQLite schema `items, scans, scan_ladders,
  scan_stats (zlib blobs), daily, latest, tsm_snaps, tsm_log, chars, plan, vendor`; `export` ->
  `data/latest.json` (per house: items with ladders, gone_per_day, tsm; `crafts` ranking with the same
  maths); `write_history` -> `AuctionX_History` addon (every scan 7 d, daily to 60 d, weekly to 1 y);
  `snapshot_tsm` stores TSM AppData sections (full weekly, changed rows otherwise). `--watch` re-parses on
  file change; `--serve [port]` (8765) is the LAN sync server (private IPs only): `POST /upload?pc=`,
  `GET /ping`, `/history/stamp`, `/history/*.{toc,lua}`, `/client.ps1`, `/install-sync.ps1`.
  Hard-coded WoW paths `WOWS` (C: and D: installs).
  **Blizzard Game Data API** (`api_config` reads `data/blizzard_api.json` = {client_id, client_secret,
  region, ruleset, auction_house, house}, defaults `API_DEFAULTS` us/15/123/Alliance-18; Forever house ids in
  the comment above it). `main` runs `api_tick` at start and in the watch loop every `API_EVERY` (900 s; Blizzard refreshes ~hourly,
  `If-Modified-Since` -> 304 when unchanged): `api_snapshot` (OAuth client credentials ->
  `/data/wow/ruleset/{ruleset}/auctions/{house}` + `/commodities`, namespace `dynamic-forever-{region}`)
  -> `api_ladders` (per item id, all variants merged; unit_price or buyout/qty; bid-only rows dropped) ->
  `store_api` = detailed scan `kind='api'`, `source='Blizzard API'`, updates `latest`. `prune_api` deletes
  `kind='api'` scans, ladders, stats and `latest` rows older than `API_KEEP` (30 d, Blizzard's terms) and
  rebuilds their `daily` days. `history_points` folds 'api' scans in the per-scan week into one point per
  `HIST_SLOT` (6 h). `gone_per_day` still uses `kind='full'` only.
  `import_history(db, sv)` (run by `run` for each `history_files(sv_dir)` match next to an ingested
  `AuctionX.lua`, once per file change; read-only): another addon's market history, found by shape:
  SavedVariables whose head has `["realms"]` and `["indexVersion"]`, `realms[market].items[id].h` (stride 4:
  t, market price, qty, sold) + `AddOns/*/Data.lua` packs `{market, base, items="d,price,qty;..."}` (base 36,
  t = (base+d)*86400+43200) for the same markets. Market -> house by faction (`_import_house`, only if
  exactly one house). Stored as summary scans `kind='import'` (pack days: `kind='api'`, they are Blizzard data), `source='other addon'`, ladder
  `S<mkt>:<qty>:<mkt>:1`, never written to `latest` (`_store_scan(latest=False)`); an item-day already
  covered by a non-import scan is skipped. They feed `daily`, `history_points`/`AuctionX_History` and the
  7-day usual in `export`. Its "market price" = average of the cheapest 15 %, slightly above our min.
- **tools/install-sync.ps1** (`-Role Server|Client`, `-Server` required for Client, `-Remove`) registers the "AuctionX Sync" logon task;
  **axsync-client.ps1** (`-Server` mandatory, `-Wow`, `-Once`) uploads `AuctionX.lua` after each save, downloads History when newer, 15 s poll.
- **tools/update.ps1**: installs the latest GitHub release if newer (skips a junctioned dev install).
- **app/** (Go, WebView2): reads SavedVariables, Recipes/Sources.lua, TSM AppData, BootyBay Broker
  exports; `-serve :8765`, `-wow <path>`; rereads every 5 s. Ports the maths to `web/app.js` (its tab
  names are older: Restock, Shopping, History, Finds, Plan). **Only update it for data-format changes**,
  plus the `RAID` list copy. Not for addon UI changes.
- Generators: `gen_recipes.py` (wago.tools DB2, product `wowf`; delete `tools/db2cache` after a patch),
  `gen_sources.py` (needs `tools/forever_lists.json` + `forever_crawl.json` from `forever_collect.js` run in
  a browser on wowhead.com/forever), `gen_items.py` -> `app/web/items.json`, `gen_icon.py`.

## 10. Tests and CI

- `python tests/run_lua_tests.py` (needs `pip install lupa`): loads every addon file listed in the .toc
  into a mocked WoW API (`tests/test_addon.lua`: AH mock, timers, frames) and asserts maths + that every
  tab draws. Add a section per feature; tests reach internals via exported tables (`AX.crateOpen`,
  `AX.skillOpen`, `AX.raidOpen`, `AX.rawOpen`, `AX.writOpen`, `AX.cartBuy`, `AX.chartPages`, `AX.candleWin`).
- `python tests/test_parser.py`.
- `stylua --check .` and `luacheck .` locally if available.

## 11. Release flow

Feature branch -> PR into `integration` (protected, strict up-to-date, checks lint/format/test/app) ->
PR `integration` -> `main`. Bumping `## Version:` in `AuctionX/AuctionX.toc` and merging to main makes
`release.yml` tag `v<version>` and publish `AuctionX-<version>.zip` (the `AuctionX/` folder) and
`AuctionX.exe`. Docs-only changes don't bump the version. Several feature PRs: merge them into one branch
and open a single PR to integration (faster with strict protection).

## 12. Where to change what

| Want to change | Go to |
|---|---|
| Pacing / throttle numbers | Scan.lua top constants; Cart.lua `SEARCH_GAP`, `WAIT_*`, `MAX_FAILS`; Post.lua `POST_WAIT` |
| Profit maths (cut, deposit, spike, signal) | Crafts.lua top constants, `PriceRecipe`, `Signal`; mirror in axparse.py `craft_ranking` and app/web/app.js |
| Usual / current price sources | Crafts.lua `Usual`, `Current`, `TSM`, `FRESH` |
| Crafts columns | Crafts.lua `COLS` + `DrawRow` (cell indices are positional) |
| A new tab | new file registering `AX.PANELS`, add to `.toc`, add key to `TAB_ORDER` (bar is full: see section 8) |
| Raid list | Panels.lua `RAID` (and app/web/app.js copy) |
| Crate / writ data | Crates.lua `CRATES`, `CRATE_TIERS`; Writs.lua `WRITS`, `WRIT_TIERS` |
| Recipe or source data | regenerate with tools/gen_recipes.py / gen_sources.py, never hand-edit |
| Vendor seed prices | Crafts.lua `VENDOR_SEED` (+ axparse.py `VENDOR_SEED`) |
| Tooltip lines | UI.lua `AddTooltip` |
| Slash commands | UI.lua `SlashCmdList.AUCTIONX` (+ help string) |
| Post price / durations | Post.lua `AX.PostAt`, `DURATIONS` |
| Cart max price / buy rules | Cart.lua `CartMax`, `CartPlanCommodity`, `CartPlanItem` |
| Chart ranges / stats box lines | Chart.lua `CHART_RANGES`, `ChartInfo` |
| Auctions tab columns (Blizzard UI) | OwnedColumns.lua `Build` |
| History retention | Core.lua `KEEP`, `RECENT`, `DETAIL`, `BUCKET`, `MAX_DETAILED_FULL`; Ledger.lua `KEEP` |
| Saved settings | `AX.db.settings.<key>`; document new keys in section 4 |
| Window themes / colors | Theme.lua `AX.THEMES`; palette roles in Crafts.lua "palette" block |

## 13. Known gaps / quirks

- Cart/post API names come from the retail `C_AuctionHouse` API; behaviour on this client was assumed.
- Gear search results share one ladder per item id (item levels/suffixes mixed).
- Inferred sales count cancels of the cheapest listing as sales; summaries (> 3 days) are skipped.
- Crates turn-in text and Writs rep names assume Alliance in places; Artisan crate Favor unconfirmed;
  writ list incomplete (~56 missing), Silver Skeleton Key writ unsure.
- Backfill house hard-coded `Alliance-18`.
- Candle window only spans the last ~31 days even though the page chart can show 1 y of shared history.
- Addon text still says "Claude" in the import box title and a Core.lua comment.
- README predates the Writs tab in its tab list.
