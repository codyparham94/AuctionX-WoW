# AuctionX: reference for Claude

Dense map of the codebase for an AI agent. Human-facing guide: `docs/USER_GUIDE.md`.
State as of **3.27.0**. Keep this file and the user guide in step with the code (see `CLAUDE.md`).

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
.github/workflows/   ci.yml (lint/format/test/app), release.yml (tag + zip + exe + CurseForge upload on .toc version bump)
docs/                this file, USER_GUIDE.md
```

## 2. Hard invariants (never break)

1. **Ban safety / no automation.** Every server request starts from a hardware click or key press. No
   unattended loops, no timers that send AH requests on their own. Allowed: pacing timers *inside* a scan
   the user clicked (watch scan), and Buy all's price check after its first press (searches only, paced
   0.5 s and throttle-checked, gap doubling on drops, stops on its own). Exception by the user's choice (2026-12-02): the terminal's automatic full scan on
   AH open and every 15 min while it is open (Terminal/Scanner.lua, `autoScan`, `/axt autoscan off`), re-sent every
   20 s while unanswered (3.24.3).
   Second exception by the user's choice (2026-12-07): the Buy & Sell > Auctions page asks for your own
   auctions (`FI.Auctions:Query()`, one owned-list query) when it shows and every 15 s while it stays visible
   at the AH (UI/Auctions.lua `T:AutoRefresh`, `autoRefreshAuctions`, `/axt autorefresh off`).
   Third exception by the user's choice (2026-12-18, "as live as we can get it"): the Chart page reloads its
   item's listings (one `L:Load(id, true)`, a commodity refresh or one item search) every `Ladder.AUTO_EVERY` (5) s
   while it is shown at the AH (`L:AutoLoad` from the depth column's OnUpdate; not while `L.order` is set, a full
   scan runs (`FI.Scanner.state ~= "idle"`), a Watch scan runs, `AX.CartBusy()` or `FI.QuickBuy:Busy()` (3.24.8), a request is unanswered or the AH throttles; `chartLive`,
   `/axt chartlive off`), plus up to `MORE_PAGES` (20) "more results" requests per load so every listing shows.
2. **One hardware event = one purchase/post step.** `C_AuctionHouse.StartCommoditiesPurchase` /
   `ConfirmCommoditiesPurchase` / `PlaceBid` / `PostCommodity` / `PostItem` / `ConfirmPost*` are only
   called from `AX.CartStep`, `AX.CartBuyAll` (button, key binding `AUCTIONX_BUYALL`, `/ax buy`) and
   `AX.PostStep` (Gear Upgrades' `AX.Upgrades.Confirm` went with that page in 3.23.0). Buy all (3.20.6) calls each of them only
   from a press (`Fire`, via `AX.CartBuyAll`, `AX.CartWheel` or the prompt's Yes), one call per press. On this client
   `StartCommoditiesPurchase` outside a press gets no price (seen in a player's recording: the old search-ahead's
   automatic price ask always timed out), so Cart never calls it from a timer or event any more.
3. **Pacing constants** (Scan.lua): full scan = `ReplicateItems`, one per 15 min per account, shared with
   AuctionMaster (`AX.LastReplicate` reads its stamp; BootyBay Broker support removed in 2.8.1). Watch scan: >= 2 s between
   searches, only when `IsThrottledMessageSystemReady()`, gap doubles on
   `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` up to 20 s, stop after 3 drops, max 150 items per click,
   6 s per-item timeout. Item name loads 10/s. Buy next searches >= 1 s apart (`SEARCH_GAP`); Buy all's price
   check >= 0.5 s apart (`CHECK_GAP`), only when `IsThrottledMessageSystemReady()`, doubling up to 8 s
   (`CHECK_GAP_MAX`) on `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED`, stop after 3 drops (`MAX_FAILS`).
4. **Never replace Blizzard or other addons' frames.** Only add frames, overlay textures, `hooksecurefunc`,
   `HookScript`. The terminal
   (`Terminal/`) opens its own window docked beside the AH; it doesn't replace the AH frame.
5. **Prices are copper per item** everywhere (ladders, plan, cart, post). Use `%.0f` not `%d` when
   formatting big copper values (WoW's `%d` overflows past 2^31).
6. **Read-only tabs.** Tabs only compute and display; the only writes to the game are the cart and post steps.
7. **No personal data in shipped/public text** (user guide, addon strings, release notes): no PC names,
   IPs, account names. The sync scripts have no `-Server` default: `-Role Client` and `axsync-client.ps1`
   require `-Server <IPv4 or name>` (existing client tasks already pass it, so they keep working).
8. CI must pass: `luacheck` (new globals go in `.luacheckrc` `globals`/`read_globals`), `stylua --check .`
   (v2.6.0, `stylua.toml`), Lua + parser tests, `go vet/test` in `app/`. `AuctionX/Terminal/` is excluded
   from luacheck (`exclude_files`) and stylua (`.styluaignore`): it keeps its upstream style. Since luacheck
   doesn't see it, a Terminal file that uses `AX.` must declare `local AX = select(2, ...)` itself (there is
   no global `AX` in the game; 3.12.0's Chart.lua missed this and broke the window until 3.14.1). The Lua
   tests check every Terminal file for this and build the whole window (`UI:Build`) with every page.
9. **License: GPL-2.0.** `AuctionX/Terminal/` is adapted from a GPL-2.0 addon, so AuctionX ships under
   GPL-2.0 (`LICENSE` at the repo root and in `AuctionX/`, which goes in the release zip). Every file in
   `Terminal/` starts with a "Modified for AuctionX on <date>" line (GPL 2a); keep it, and add to it when you
   change a file. The upstream files carry no copyright notices, so nothing else has to stay. Never name the
   upstream addon in code, docs, commits or PRs.

### Performance away from the AH (3.18.0)
Out in the world AuctionX should cost next to nothing. Rules: no always-shown frame with an `OnUpdate`
(a shown frame's OnUpdate runs every game frame even if it returns at once): AH-only tickers go through
`FI:OnlyAtAH(frame)` (Terminal/Core.lua: shown on `FI_AH_OPEN`, hidden on `FI_AH_CLOSED`; used by QuickBuy.lua's
two tickers, UI/QuickBuy.lua's status tick, Scanner.lua's `auto`), slice workers `Show()` when they have a job and
`Hide()` when done, and UI/AuctionPopups.lua's Alt-drag `watch` hides itself when no AH shows and no move is on.
Event handlers that fire while questing (`BAG_UPDATE_DELAYED`, `PLAYER_MONEY`, loot, casts, tooltips) must be
cheap or debounced, and must not walk price history per item without a cache. History walks in `dailyValues` /
`FairValue` go newest first and stop at the window (relies on `it.h` time order). Measure with
`python tools/perf_bench.py <SavedVariables/AuctionX.lua> [realm]` (offline: stub API + real saved data; reports
memory, idle cost, 5 simulated minutes of questing, tooltip hovers and the costliest handlers). 3.17.1 -> 3.18.0 on
the maintainer's data: questing CPU ~260 -> ~14 ms a minute, worst frame ~28 -> ~1 ms (Net Worth's log re-priced
every owned item 5 s after each loot), garbage ~9.2 MB -> ~0.4 MB a minute, always-on OnUpdates 5 -> 0, item tooltip
refresh 0.15 -> 0.02 ms (PR 167 also dropped the terminal tooltip block). Memory (~66 MB) is almost all saved price history and was not changed.
Also 3.18.0: UI/Overview.lua row `OnEnter` returns when the row has no `itemID` yet (the game logged
"bad argument #1 ... C_TooltipInfo.GetItemByID" from `SetItemByID(nil)` while the list filled).

### Performance at the AH, big loads (3.23.0)
Measured with `tools/perf_bench.py` (it now also opens the AH, reads a full scan built from the saved market's
depth, opens every page twice and a few charts, closes the AH and times the logout pack; `--sample=login|open|ah|scan|page:<key>`
prints a sampling profile of that part). What changed and the rules it relies on:
- `H.BadFlags(h)` (Terminal/History.lua): every point's `H.Bad` once per history, a string of "0"/"1" (point k = byte k),
  kept in a weak table with `#h`, `h[1]` and the newest point. `dailyValues` / `FairValue` read it; `H.Bad(h, i)` without
  `asOf` reads it when current, else checks just that point (Stats asks only a few). After an append (`H.Record`,
  `H.RecordShared` call `appended(h)`, which keeps it) only points within 2 days of the new ones are worked out again
  (Spike and Outlier look no further). Anything else that changes a history **in place** must call `changed(h)` inside
  History.lua or `H.Changed(h)` outside (Pack.lua's `fill` does, for its reused scratch table); replacing `it.h` with a
  new table needs nothing. `outlierFast` skips the median sort when every neighbour is within 3x of the point (then it
  can't be an outlier); `tests/test_addon.lua` checks BadFlags against `H.Spike or H.Outlier` point by point.
- History pack/unpack: `b36` writes two digits per step (`PAIR` table); `H.Unpack` reads 4 numbers per `gmatch` step when
  the string has no "-" or "!" (else the old token path). The weighted `sum(h)` of every number at unpack and logout is
  gone: an unchanged history is saved as its original string when its length and newest point match (`sig`), relying on
  the changed/appended calls above.
- Core.lua `AX.Prune`: only summary scans merged into during this prune are re-summarized (it walked every item of
  every summary after each scan, ~70 ms). Scan.lua's full-scan reader encodes ladders in `SLICE_MS` slices, then
  `StoreScan` on the next frame.
- Crafts.lua `AX.Deals`: recipe-use counts per profession built once (`usedCache`), not a pattern search per item per
  recipe (Craft Deals with every profession took ~1 s to open).
- AXHistory.lua `collect`: skips a full scan within `I.SAME_SCAN` of `realm.lastFull` (the terminal read the same scan;
  Merge would skip every point) - closing the AH after a scan went ~150 ms -> ~4 ms.
- Widgets.lua: `W.SortRows` lower-cases names once per row; `W.List`'s scroll bar has an `OnUpdate` only while its thumb
  is dragged.
Synthetic market (7,400 items, ~145 points each, 97k auctions), 3.22.5 -> 3.23.0 with the Deals/Lab engines left out:
full scan CPU ~1.1 s -> ~0.5 s and its longest frame ~110 ms -> ~30 ms, Overview build ~3.8 s -> ~1.5 s (sliced), Craft
Deals open ~1.1 s -> ~0.09 s, AH close ~150 -> ~4 ms, logout ~1.3 s -> ~0.7 s.

## 3. Load order and module map

`.toc` order matters (each file adds to the shared `AX` table from `local ADDON, AX = ...`):

| File | Role | Key exports |
|---|---|---|
| Core.lua | event bus, money/ladder helpers, saved data, pruning, plan parsing, backfill, 2.4.0 ladder repair, missing-deps popup | `AX.On`, `Print`, `Money`, `Ago`, `Encode/Decode/Stats/Summarize`, `PostPrice`, `BuyUpTo`, `HouseKey/House`, `CharKey/Char/MergeChars`, `NoteItem/SellPrice/ItemName`, `latest`, `RebuildLatest`, `StoreScan`, `Prune`, `ParsePlan/SetPlan/PlanFor`, `RepairLadders`, `ImportBackfill`, `Owned` |
| Backfill.lua | optional embedded history export (`AX.BACKFILL`, `_ID`, `_HOUSE`); empty by default | |
| Scan.lua | full scan, passive search capture, watch scan, own auctions | `LastReplicate`, `FullScanWait`, `status`, `StartFullScan`, `LoadNames`, `WatchItems`, `StartWatchScan`, `WatchNext`, `StopScans`, `IsWatchRunning` |
| Character.lua | snapshot: gold, skills, bags, bank, stats, gold log, known recipes | `Snapshot`, `ReadStats` |
| UI.lua | `AX.Refresh`, tooltips, import box, `/ax` slash handler | `Refresh`, `ShowImport` |
| Recipes.lua | generated (gen_recipes.py): `AX.RECIPES[skillLine] = {name, recipes = {[spell] = {name, item, count, "id:qty,...", yellow, grey, learn}}}`, `AX.SKILL_SPELLS[skillLine] = {[spell] = {name, "id:qty,...", yellow, grey}}` (recipes that make no item, e.g. enchants; Skill Up only), `AX.COOLDOWN[spell]=secs` | |
| Sources.lua | generated (gen_sources.py): `AX.SOURCES[spell] = {learn, orange, yellow, green, grey, how, cost, recipeItem, soldBy, {npcIds}, {costItem, count[, "currency"]}}`, `AX.VENDORS[npc] = {name, uiMapId, zone, x, y, allianceReact, hordeReact}`, `AX.CURRENCIES`, `AX.TRAINERS[skill][rank]`, `AX.DROPS[spell]` | |
| Crafts.lua | pricing engine + main window (Crafts/Favorites tabs, Deals), Gold tab, `TAB_ORDER`, merchant capture, profession-window button | `LearnSkill`, `VendorPrice`, `MarketSales`, `TSM`, `ScanUsual`, `Usual`, `GonePerDay`, `Current`, `UnitCost`, `PriceRecipe`, `KnownSets`, `ProfessionItems`, `Signal`, `RankProfession`, `Deals`, `StockUp`, `SortRows`, `RefreshCrafts`, `PricesChanged`, `ProfessionIcon`, `SelectTab`, `OpenTab`, `ToggleCrafts`, `CraftsDock`, `PANELS`, `UI` (shared widgets) |
| Ledger.lua | mailbox reader, ledger summary, `HouseChars`, `IdByName` | `HouseChars`, `LedgerSummary`, `PruneLedger` |
| Panels.lua | Inventory, Skill Up, Raid Items tabs (Vendor removed in 3.23.0); `PanelKit` table widget | `Holdings`, `ShoppingList`, `MyAuctions`, `Inventory`, `PriceHistory`, `SkillPlan`, `PlanMaterials`, `RecipePrice`, `RecipeCostText`, `RecipeVendor`, `PinVendor`, `RaidRows`, `RaidRawRows`, `RaidView`, `PanelKit` |
| Crates.lua | Waylaid Crates tab, cheapest buy-vs-craft fill | `CRATES`, `CRATE_TIERS`, `CrateProducers`, `CheapestFill`, `CrateRows` |
| Writs.lua | Craftsman's Writs tab | `WRITS`, `WRIT_TIERS`, `WritList`, `WritRows` |
| Cart.lua | ticks, cart data, Buy next / Buy all state machine, Cart tab, key binding | `CartItems`, `CartAdd`, `CartMax`, `SetPick/IsPicked/PickCount/AddPicksToCart`, `CartAddTracked`, `CartPlanCommodity`, `CartPlanItem`, `CartPlanItems`, `CartStep`, `CartBuyAll`, `CartYes`, `CartWheel`, `CartRows`, state `cartBuy` (Buy next), `cartRun` (Buy all), global `AuctionX_BuyAll` |
| Post.lua | bag post list and the one-click post step behind the terminal's Post from bags page (Terminal/UI/PostBags.lua) | `PostAt`, `BagPostPrice`, `BagItems`, `PostClick`, `PostStep`, `TogglePost`, `Post` (`items`, `ticked`, `msg`, `batch`, `blocked`, `pending`, `Rebuild`, `Next`, `Duration`, `DurationLabel`, `Confirming`, `onChange`) |
| Reagents.lua | AH/vendor price line under each reagent in the profession window | `ReagentPriceText` |
| RecipeInfo.lua | "?" recipe source box (vendors, trainers, AH, drops, Wowhead link) | `SpellForItem`, `RowSpell`, `RecipeInfoLines`, `ShowRecipeInfo` |
| Window.lua | keeps the game's AH window open but out of sight while the terminal shows (alpha 0, off screen) | `TuckAH`, `AHTucked` |
| CraftWindow.lua | game profession windows (`TradeSkillFrame`, `CraftFrame`, `ProfessionsFrame`) out of the UI panel manager so they stay open with the AH; draggable, spot saved | `FreeCraftWindow`, `ResetCraftWindows`, `CRAFT_WINDOWS` |
| Bindings.xml | `AUCTIONX_BUYALL` -> `AuctionX_BuyAll()` | |

`AX.SortRows` is stable (ties keep input order) so rows don't swap between refreshes; PanelKit `Fill` redoes
the row tooltip when a refresh changes the item under the mouse (`row.tipId`).

`AX.Refresh` (UI.lua) calls `RefreshCrafts`. Anything that changes prices calls `AX.PricesChanged()` (marks Crafts dirty) then `AX.Refresh()`.

## 4. Data model

### Ladder strings
`"unit:qty[:own],unit:qty,..."` ascending unit price, copper per item; `own` = player's units in that tier
(only when > 0). Summary (old scans): `"S<min>:<qty>:<median>:<tiers>"`. Decoded tiers: `{price, qty, own}`.
`AX.Stats` -> min, total qty, unit-weighted median, tier count.

### SavedVariables `AuctionXDB` (account-wide, one file)
```
version = 1
terminal = the terminal's saved data (Terminal/Core.lua `FI.db`: settings, realms and their price history,
           ledger...); moved in from the old `AuctionXTerminalDB` once at ADDON_LOADED (3.0.0), which is then
           set to nil. `AuctionXTerminalDB` stays in the toc's SavedVariables only for that move.
houses[houseKey] = { scans = { {t, kind="full"|"watch"|"browse", items={[id]=ladder}, n?, by?, summary?}, ... },
                     cart = { [id] = {q, got, why?} },
                     gone? = { [id] = time a search found none listed (2 h) } }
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
settings = { watchRecipes, crafts={qty,tracked,hidden,fav}, back, postDuration (1|2|3), depsNoticed, appNoticed, backfillId, ladderFix,
             upgrades = (Gear Upgrades, removed 3.23.0; left in old saved files, unused) }
```
- **House key** = `UnitFactionGroup .. "-" .. C_GameRules.GetCurrentGameModeRecordID()` (fallback realm
  name). Same key AuctionMaster uses. Characters key by **name only** (`AX.CharKey`, realm came back empty
  at times); `AX.MergeChars` folds old `Name-Realm` entries. Assumes one realm per game mode.
- `AX.latest[id] = {t, s, tiers?, gone?}`: newest ladder per item for the current house (rebuilt at login).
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
Read it only through `AX.HistoryData()` (Core.lua): `_G.AuctionX_History` when present, else the AuctionX Data
pack `_G.AuctionX_Data` (same format, plus `realm`, `days`; addon `AuctionX_Data`, `## LoadOnDemand: 1`,
`## Dependencies: AuctionX`, loaded once with `C_AddOns.LoadAddOn` from the ADDON_LOADED handler; `AX.packTried`).
Callers: Core `AX.HistoryPoints`/`AX.Sold`, Crafts `Sync`/`AX.PriceSources`, Timed `FromHistory`/`T.Rows`,
Terminal/AXHistory `collect`. Own scans still come first in each; TSM stays the fallback.
`_G.AuctionX_History` (generated addon, optional dep): `{v, t, timed={[house]={s, a, i}}, houses={[house]={[id]="dt,min,qty,med;..." base36}}}`.
`timed` (3.13.0, Timed Trades): `s` = first UTC hour index (t // 3600) of the last 7 days, `a` = listings
(auction count) per hour from `s` on, base 36, comma separated, empty = no count; `i[id]` = "hourGap,price,qty;..."
(base 36, gap from `s` then from the previous point), price = the hour's average market price (cheapest 15%).
`sold` (units bought): `[house] = {s, c, i}`: `s` = first UTC hour (last `SALES_DAYS` 8 days), `c` =
one char per hour from `s`: `0` no data, `1` counted from auction ids, `2` estimated from tier drops (expiries
count there); `i[id]` = "hourGap,units;..." base 36; a gap's units go to the UTC hour of its midpoint
(`(t - dt // 2) // 3600`, not the snapshot's own hour, which shifted every count an hour late). Read by `AX.Sold` (Core.lua).

## 5. Pricing rules (Crafts.lua unless noted)

- `AX.Current(id)` -> tiers, src, t: our ladder if < 2 h old (`FRESH`); else TSM `dbminbuyout` as one tier
  `{min, dbnumauctions or math.huge}` (src "TSM"); else the stale ladder; else `{}`. Summary -> one tier.
- **Source order (3.6.0): our data first, TSM only where we have none.** "Our data" = `house.scans` plus
  `AuctionX_History` points (`AX.HistoryPoints`; the owner's sync server, Blizzard API every 15 min; players
  from CurseForge don't have it). TSM is optional; nothing may require it.
- `hist` cache (Crafts.lua) is per item, filled lazily, reset by `Sync()` when the scan count/last t or
  `AuctionX_History.t` changes. `Mins(id)`: lowest ask per own scan in `HIST_DAYS` (7) + history points not
  within `SAME_SCAN` (600 s bucket +-1) of an own scan of that item (the parser ships our scans too).
  `BuildHistory` is now just `Sync`.
- `AX.ScanUsual(id, days)` = median of `Mins(id)` in `days` (<= 7). `AX.Usual(id)` = `ScanUsual(id, 7)` ->
  TSM `dbmarket` -> TSM `dbregionmarketavg`.
- `AX.Sold(id, now)` (Core.lua) -> `{yesterday, yHours, yEst, day, dHours, perDay}` from
  `AuctionX_History.sold`, or nil without it. Yesterday = the previous local calendar day (`date`/`time`), day =
  last 24 h, perDay = last 7 days' units / covered hours x 24 (nil under 12 covered hours). Uncovered hours
  aren't zeros. Cached per `h.t` + hour. Cancels count as sales (the API can't tell them apart).
- `AX.SoldYesterday(id)` -> units, exact: exact when >= 20 of yesterday's 24 h are counted and none estimated (missing hours scaled in);
  else yesterday scaled from >= 6 covered hours; else `GonePerDay`. Crafts table column "Sold yday"
  (`r.soldY`, `r.soldYExact`; estimates grey, no `~` since the user asked, 2026-12-06); expanded craft's sales line adds `SoldLine` (yesterday,
  last 24 h, 7-day rate).
- `AX.GonePerDay(id)` = `AX.Sold(id).perDay` -> history qty drops between points <= 48 h apart
  (`GoneFromHistory`; net drop, so reposts hide sales and expiries count) -> units gone
  between consecutive own full scans <= 48 h apart (`GoneFromScans`) -> TSM `dbregionsoldperday`.
- Sale rate for lost deposits stays TSM `dbregionsalerate` -> 0.5 (we have no own estimate).
- `AX.PriceSources()` -> `{tsm = "off"|"nodata"|"ok", history, historyT}`; "nodata" = `TSM_API` present but
  no `dbmarket`/`dbminbuyout` for any of `TSM_PROBE` (common cloth/ore/herbs: TSM desktop app not running).
  `AX.TSMTip(src)` -> settings flag (`depsNoticed` no TSM, `appNoticed` no app data) + text, or nil.
  `AX.ShowTSMTip(force)` (Core.lua): `C_Timer.After(10)` from PLAYER_ENTERING_WORLD; StaticPopup
  `AUCTIONX_DEPS` with an edit box holding `AX.TSM_URL` (copyable), flag set OnHide, also prints to chat.
  `/ax prices` (alias `tsm`) prints the order and forces the tip when TSM isn't "ok".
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
  < `SLOW` (0.1); Buy if cost <= 1.05 x usualCost (or no usual); else Fair. Mirrored in app/web/app.js `Signal`
  (app.js `UnitCost`/`BuyUpTo`/`Deals` also skip own units, and its lost deposits use the addon's (1 - p) / p
  with `MIN_SALE_RATE`).
- `AX.LearnSkill(spell, rec)`: recipe item's required skill (`rec[7]`) -> `SOURCES[spell][1]` -> yellow
  (estimated, shown with `~`); capped at 300.
- Craft Deals page (Panels.lua `CreateDeals`/`RefreshDeals`, panel key "deals", sidebar `ax:deals`): `DealList`
  merges `AX.Deals(sk, days)` over every `AX.RECIPES` skill (always all since 3.11.0; the "This profession" /
  "All professions" toggle and `deals.all` are gone), one row per item, `prof` = its professions joined in name
  order; adds `save`, `name`, `cartQty = n`; cached 5 s per days. Columns `DEALS` (sortable, ticks with pick "deals").
  The Crafts body no longer has a deals card: its list is `Fit(20, ROW_H)` rows.
- Back / Forward (Terminal/UI/Main.lua): `UI.hist` of `{ tab, item }` (item = Chart's itemID), `UI:Note(tab)` at
  the end of `UI:Show` and from `ChartTab:SetItem` while on the chart; `UI:Go(step)` replays one with
  `navigating` set; buttons `backBtn`/`fwdBtn` centred under Options, `UI:DrawNav` enables them.
- `AX.Deals(skill, days)`: items used by >= 1 recipe of *this* profession (`used > 0`; its own products are
  in `ProfessionItems` too), not vendor-priced, whose lowest ask by someone else (tiers minus own units
  `tier[3]`) is <= 0.8 x `ScanUsual(days)` (or TSM dbmarket). `n`, `cost`, `listed` exclude own units.
- `AX.CheapestFill` (Crates.lua): min of buy (UnitCost) vs craft with a known (me/alt) recipe, recursive
  3 levels, cycle guard; cheaper unknown recipe returned as `learn`. Used by Crates, Writs, chart stats box.
- Skill Up (`AX.SkillPlan`, greedy per point): chance p = 1 below yellow (orange), else (grey - skill) /
  (grey - yellow); score (3.22.5, risk-averse) = cost * (1 + RISK*sqrt(1-p))/p + acquire / remaining points
  (`RISK` = 1: a 50% point counts 3.4 tries, so orange wins unless yellow is clearly cheaper). Each step sums
  mean 1/p and variance (1-p)/p^2 over its points; `crafts` = mean + sqrt(var) (kept: `e.mean`, `e.var`), step
  `cost` = each * crafts, plan materials = sum of step costs. Cooldown budget `left` uses the mean. acquire = 0 known, trainer cost, vendor price (+ cost item at
  usual; currency-only or unknown-price vendor recipes excluded), drop recipe only if its item is listed on
  the AH. Thresholds from `SOURCES`, else guessed `learn = 2*yellow - grey`. Cooldown recipes get
  `floor(wait/cd)+1` crafts (none when "skip"). `Thresholds` learn = 1 for a recipe you know (`r.known ==
  "me"`) and for a free trainer recipe with orange 0 and no recipe item (3.22.4): those are taught with the
  profession, but the Forever source lists their yellow level as "learned at" (e.g. Rough Blasting Powder 20).
  Candidates come from `AX.SkillRecipes(skill, knownOnly)` (3.22.2), not `RankProfession`: every recipe in
  `RECIPES[skill]` plus the no-item ones in `SKILL_SPELLS[skill]` (enchants), priced on materials only (the
  product needs no price). `SkillMats` prices each reagent with `UnitCost`; one nobody lists that a recipe of
  the same profession makes (`makers[item]`, lowest learn level) is priced as that craft (cost / count, 2
  levels deep; mat gets `src = "craft"`, `craft`, `from`, `count`, `via`), and the step can't start before
  that maker's learn level (`c.start = max(learn, needs)`). Unpriced or zero-cost recipes are left out.
  `PlanMaterials` shops a crafted reagent as its own reagents.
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
- Cart max price `AX.CartMax` = `AX.Usual` (own first). Market post price `AX.PostAt` = `AX.Usual`,
  whole copper, min 1c (2.6.2; 2.6.0 rounded to silver, wrong). Post from bags asks `AX.BagPostPrice` =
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
`AUCTION_REMOVED_MAIL_SUBJECT`. Dedupe key `kind|name|qty|amount|arrival/600` (within `SLOT_EDGE` 30 s of a slot's edge the
neighbouring slot's key is reused if it is known) with a count, so identical
mails each count once.
`AX.LedgerSummary`: sold and expired count **units** (`e.q`), cancelled counts mails, `sales` = sale mails;
`expirePct = expired / (sold + expired)` in units (2.7.x; before it mixed auctions and units). Same in app.js.

### Main window chrome (Crafts.lua)
`RefreshCrafts` shows Expand/Track/Profitable/Search only on Crafts and Favorites, Known only also on Skill Up;
the profession selector (icons, `< name >`; `win.profIcons`, `win.prof/profPrev/profNext`) and Scan profession
only on pages not in `NO_PROF` (3.11.0: just Crafts and Skill Up). `Layout()` (run by `RefreshCrafts`) on a
`NO_PROF` page hides them, moves Full Scan/Stop (`win.fullBtn/stopBtn`) and the search box up `LIFT` (34) into
the selector's row (search box left of Refresh), and shifts the crafts body up `LIFT` on Favorites. `NO_PROF`
panels are anchored `LIFT` higher (TOPLEFT 0,LIFT / BOTTOMRIGHT) and built with `GAIN = LIFT`, so `Fit` gives
them the freed rows (`Fit`: `short = FIT - GAIN`; short <= 0 adds `floor(-short/rowH)` rows). Favorites has
`win.favRows` rows (`ListRows()`), Crafts `LIST_ROWS`; `win.card` and the footer are resized per page.
Favorites ranks every profession's starred crafts (`RankFavorites`, rows carry `r.skill`; `state.rankedFor` =
"fav" or the skill, reranked when it changes). The window (`AuctionXCrafts`) only ever shows inside the
terminal's AuctionX page (`AX.CraftsDock(page)`: built inside the page at scale 1, top-centred; `nil`
hides it). `W` = the page's width when first built (min `BASE_W` 942; also `AX.UI.W`); columns are laid out
for 942 and stretched by `COLK` (`AX.UI.COLK`), and laid out again when the page is resized
(`WatchSize` hooks the page's OnSizeChanged/OnShow, 0.3 s settle, then `Refit`: a new window for the new
width and height, same tab; `win.builtW/H` = the size it was built for; the old frames stay hidden). Terminal sizes: cells use `W.Font(13)`, headers `W.Font(12)` (`TermFont`), rows `ROW_H` 28 (deals 26,
panels' `ROW` 26), no title text (profession icons sit there). Built for `DESIGN_H = 776`; `Fit(n, rowH)` (also `AX.UI.Fit`, used by every panel's table) drops
rows by however much the page is shorter when the window is first built (min 4; an unlaid page counts as
550, the smallest). Sized `W` x `DESIGN_H` right after it is made, so a build error leaves it visible; the
terminal's "ax" page runs `CraftsDock` and `AX.SelectTab` in `pcall` and prints the error on the page.
It has no frame of its own (`WINBG` clear, no close/back/settings buttons, not movable) and its tab bar is
hidden: the terminal sidebar picks pages through `AX.SelectTab(key)`. `AX.OpenTab(key)` and `AX.ToggleCrafts()`
go through the terminal (`UI:Show("ax:" .. key)`, `UI:ToggleAX()`) once it is loaded. Look: the
terminal's (palette in Crafts.lua = terminal colors, gold accent; `Flat` = square 1px backdrop, mixing `BackdropTemplateMixin` into plain frames; `Button` =
the game's red `UIPanelButtonTemplate` where the client has it, where `SetBackdropBorderColor(ACCENT)` locks
its highlight as the "on" state; flat fallback in tests). `Card(parent, y, h)` draws the card behind the Crafts
list and Deals tables; `Primary(b)` = main button (red button as is; accent fill in the flat fallback): Full
Scan and Add to cart. Gold tab boxes compare with the newest `goldLog` day on or before
1 / 7 days back (note "vs <date>"); day box blank when that entry is the same as the week one.

### Ticks and cart (Cart.lua)
- Tick keys: Crafts rows `c:<spell>` (output, `r.units`) and `m:<spell>:<id>` (material qty); PanelKit
  tables with `t.pick` set (`raid`, `raw`, `skillup`, `crates`, `writs`) use `<pick>:<parent>:<id>` with
  qty `e.need or e.cartQty`. "Add to cart" (window ribbon) sums by item into the cart.
- `AX.CartRows` est. cost (3.22.3): every unit left, walking `AX.Current` cheapest first with no max cap (own units
  skipped), units past the ladder priced at the last tier (else max); `r.atMarket` / `r.overMarket` / `r.listed`;
  Status "~N at market, M over" / "only ~N listed". Box "Est. cost to fill" = sum.
- Cart tab rows: last column (40) holds an `x` button per row (removes `AX.CartItems()[id]`), left of the table's "?".
- `StockUp` (Crafts Stock up, Skill Up Shop all, Raid/Crates/Writs Shop open) also writes B/S plan
  entries and `CartAdd`s AH materials. With `buyOnly` (every Shop all / Shop open; their mats are already
  short-after-holdings) it sets instead (3.22.4): plan B q = this call's total, `AX.CartSet(id, q)` (cart q =
  got + q), so a second press doesn't double. Crafts' Stock up still adds. `CartAddTracked` = old Shopping list (tracked crafts x qty minus
  all-character holdings, no vendor goods).
- **Buy next** (`AX.CartStep`) phases: idle -> commodity the client knows (`GetItemCommodityStatus`): `AskPrice`
  = `price` straight away (StartCommoditiesPurchase for everything left, `plan.direct`, no search); else
  `search` (`AX.SearchItem`, 8 s no-answer skip) -> plan from results (`PlanFrom`) -> `ready` -> press ->
  commodity: `price` (StartCommoditiesPurchase; since 3.20.6 never without a press) -> `COMMODITY_PRICE_UPDATED` -> `confirm` -> press -> `buying` (ConfirmCommoditiesPurchase) ->
  `COMMODITY_PURCHASE_SUCCEEDED`; items: `ready` -> press -> `buying` (PlaceBid(auctionID, buyout*qty)) ->
  `AUCTION_HOUSE_PURCHASE_COMPLETED`. Price check: direct asks fall back to a search (once per item,
  `buy.directFor`) when the total is over your gold or the unit > `OVER_DIRECT` (3) x market, or no price
  in `WAIT_PRICE`; planned ones cancel when total > planned or unit > `plan.cap`. Commodity plan buys cheapest
  units <= max (excluding own) up to left and gold; item plan takes the cheapest stack <= max that fits.
  Steps stale after 15 s. Refuses while a watch scan runs. Skipped items (none listed, no price, no gold)
  reset each round.
- **Over market** (no popup since 3.2.2): when the cheapest listing is over the max, the plan is made again
  with cap = lowest x `OVER_CAP` (1.5) and `plan.over` = how far over; `Over(p)` adds "(N% over market)" to
  the step's message; the press that buys it is the go-ahead.
- **Buy all** (3.20.6, state `AX.cartRun`, `run.mode`): press 1 (`AX.CartBuyAll`, idle) -> `check`
  (`StartCheck`: every cart item with something left, sorted by id, one `AX.SearchItem` each via `CheckNext`,
  `CHECK_GAP` / throttle / drops as in section 2; 8 s no-answer = skipped). Each item's results are planned
  with `PlanFrom(..., run.money, true)` against the gold not yet planned: commodity = one entry
  {q, total, cap, over}; other items = `AX.CartPlanItems` (every listing <= max that fits what is left,
  cheapest first; an item with stack size 1 counts a grouped row as one listing). Over market as below.
  All checked -> `ask`: StaticPopup `AUCTIONX_CART_BUY` ("Buy the cart for <total>?", Yes/No) and the button
  reads "Yes: buy all for <total>". Yes = popup OnAccept or a Buy all press >= `YES_DELAY` (0.5 s) after the
  prompt (`AX.CartYes`); the wheel is never a yes; No/Escape ends the run. `buy`: every press (`Fire`) does
  one step at once: a commodity quote in (`run.cur.state == "confirm"`) -> ConfirmCommoditiesPurchase; else
  the first entry not started: item -> PlaceBid(auctionID, unit*q) (doesn't wait for earlier bids to land);
  commodity -> StartCommoditiesPurchase, only when no other commodity is on its way (`run.cur`). A press with
  nothing to send says "Waiting for the server...". Quote check: total > the checked total or unit > cap ->
  cancel, entry failed "price went up". Entries: state nil -> price -> confirm -> buying -> done / failed, or
  dropped (3.24.8, `Unwanted(e)`: the cart no longer needs all of it; neither bought nor failed) (`why` shows in Status, `RunStatus`). Answers older than `WAIT_MAX` fail; a quote older than that is asked
  again by the press. Done when nothing is pending (`Progress` prints bought / didn't go through / still to
  buy). A press `RUN_IDLE` (120 s) after the last one checks again. Ends: AH closed, Clear cart, No. Mouse
  wheel over Buy all = `AX.CartWheel` (only in `buy`). Buy next refuses while a run is on.

### Post (Post.lua + Terminal/UI/PostBags.lua)
No window of its own: `AX.Post.items` = unbound, `IsSellItemValid` bag items grouped by id, sorted by value,
each priced `AX.BagPostPrice` (lowest current listing), rebuilt on AH open, `BAG_UPDATE_DELAYED` and
`AUCTION_HOUSE_AUCTION_CREATED`. Since 3.18.0 `BAG_UPDATE_DELAYED` rebuilds only at the AH (`FI.ahOpen` or
`AuctionHouseFrame` shown) or while the Post from bags page shows (`P.watching`, set in its OnShow/OnHide);
elsewhere it sets `P.stale`, and readers rebuild when stale (`P.Rebuild` clears it; Chart.lua `bagEntry`); `AX.Post.ticked[id]`; `AX.Post.onChange` redraws the page. The terminal page
(`FI.PostTab`, sidebar "Post from bags") is a sortable table (check, item, Qty, Lowest listing, vs usual =
price / `AX.Usual` - 1, Total), All / None, duration pills, a gold **Post** button calling `AX.PostClick`
(label "Post all (n)", "Stop" while it runs, "Confirm post", or "Post <item> (n left)" when click-only), and
the message line `AX.Post.msg`. The button also takes the mouse wheel (`OnMouseWheel` -> `AX.PostNext`, one post
per notch, never a batch); key binding `AUCTIONX_POSTNEXT` (Bindings.xml, `AuctionX_PostNext`) does the same.
**In flight** (3.8.0): `P.inflight` = posts sent and not yet answered, oldest first `{ id, key = "bag:slot"
(nil for commodities), qty, unit, dur, at, untick }`. `P.Next()` returns `(entry, loc)` for the first ticked,
priced item with a stack not in flight (commodity: id not in flight), so every press posts the next item at
once; there is no wait between presses any more. Entries older than `POST_LOST` (10 s) are dropped (item can be
posted again). `P.Left()` = ticked items with something still to send. `Created` pops the oldest entry
(FIFO), unticks it when `untick` (commodity, or its last stack); `Refused` pops the oldest if it is younger than
`POST_WAIT`. A confirm request (`res == true`) parks the post in `P.confirm` (`P.Confirming()`); the next press
calls its `fn` and moves it into flight.
**Post all** (`PostClick`, only when not `P.ClickOnly()`): sets `P.batch`, posts the first item in the click,
then `BatchNext` posts the next every `POST_GAP` (2 s) via `PostStep(true)`. Stops when nothing is ticked, the
AH closes, a post needs a confirm, Post is clicked again, or a timed post is blocked: `ADDON_ACTION_BLOCKED`/
`FORBIDDEN` for AuctionX, a pcall error, or no `AUCTION_HOUSE_AUCTION_CREATED` within `POST_WAIT` (`P.pending`).
Blocked sets `P.blocked` (session) and counts `settings.postTimerMisses`; a BLOCKED/FORBIDDEN event or a second
miss saves `settings.postClickOnly = true`, so later sessions skip the timer try. `P.ClickOnly()` = either.
Deposit: `AX.PostDeposit(e, dur)` = `CalculateCommodityDeposit` / `CalculateItemDeposit` (nil if missing);
`PostStep` refuses when it is over `GetMoney()`; the page shows a Deposit column and the ticked total vs gold.
A post counts only on `AUCTION_HOUSE_AUCTION_CREATED` (`Created`: untick, chat line, message "n left"); a
`UI_ERROR_MESSAGE` / `AUCTION_HOUSE_SHOW_ERROR` within `POST_WAIT` of the oldest post in flight (`Refused`)
marks it not posted (stays ticked) and stops Post all. `BAG_UPDATE_DELAYED` only rebuilds the list;
`AUCTION_HOUSE_SHOW` clears flight, confirm and batch. `/ax post` (`AX.TogglePost`) and the title bar **Sell**
button open that page. Durations index 1/2/3 labelled from `AUCTION_DURATION_*` (fallback 2h/8h/24h), saved
`postDuration`. `PostStep`: commodity -> `PostCommodity(loc, dur, allUnits, unit)`; non-stacking items in
several slots (`Singles(e)`: not commodity, 2+ locs, every count 1) -> one **multisell** `PostItem(loc, dur,
n, nil, unit)` (buyout per auction; the game creates n auctions; 3.10.0; n = `MultiCount`, at most
`GetAvailablePostCount(loc)`: copies with another suffix go in the next post, `f.part`, 3.24.8); else `PostItem(loc, dur, oneStack,
nil, unit*qty)`. A multisell flight entry has `left` (auctions still to come): `Created` counts it down until
the first `AUCTION_MULTISELL_UPDATE(created, total)`, which then sets it absolutely (`ms`); `Finish()` pops at
0. `AUCTION_MULTISELL_FAILURE` -> `Refused`. `Prune` gives a multisell 2 s per auction left. Installed AH
addons post the same way (one call per hardware event; the "many at once" comes from a single call's
quantity), none chains posts on a timer.
**Sell / Undercut** (3.20.28, replaced the row's Custom sell button): each Post from bags row has **Sell** and
**Undercut** (`SELL_W` 150 column at the right) calling `PostTab:SellRow(e, undercut)` = `AX.PostCustom(e.id,
e.count, PostTab.RowPrice(e, undercut), Duration())` (`RowPrice`: `e.unit`, or `max(1, e.unit - 1)`); enabled with a
price at the AH. **Custom sell** (3.9.0, Chart page since 3.12.0) is now a right-click on a bag item while the AH is
open, caught three ways (3.20.29: the UseContainerItem hook alone never fired at the AH): `GLOBAL_MOUSE_UP`
RightButton over a bag button (`ChartTab.BagSlotUnderMouse`: `GetBagID`, else the parent's `GetID`, like
Disenchant.lua), `hooksecurefunc(AuctionHouseFrame, "SetPostItem")` (hooked on the first `FI_AH_OPEN`,
`loc:GetBagAndSlot()`) and `hooksecurefunc(C_Container, "UseContainerItem")`, each -> `ChartTab.BagRightClick(bag,
slot, how)` (`FI.ahOpen`, not bound; one open per item per second; `/axt log` UI BAG_RIGHTCLICK) ->
`FI.ChartTab:OpenSell(id)`: `FI.UI:ShowItem(id)`, `T:PaneItem(id)`, `T:SetMode("Sell")`
(a hook: the game's own right-click still runs). `AX.BagItems` (3.20.28) walks bags 0..`AX.LastBag()` (reagent bag
included; junk, `info.quality == 0`, left out since 3.20.29) and keeps an item `IsSellItemValid` refuses while `C_Item.IsItemDataCachedByID` is false (asks
`RequestLoadItemDataByID` once, `P.loading`; `ITEM_DATA_LOAD_RESULT` rebuilds, 0.3 s debounce); AUCTION_HOUSE_SHOW
rebuilds again 1 s later. The Chart's **Buy / Sell pane** (3.20.0; `T.sell`, Chart.lua `T:BuildPane`) is always shown
at the bottom of the right column (`PANE_H` 300 / `PANE_W` 228 since 3.20.22, under Market Depth). Layout (3.20.21): one
label column (x 12), controls from `X` 72 to the right edge, a row every 30 px (`row(i)`); Sell rows: Quantity + Max,
Each (box spans the control column so 9999g 99s 99c fits), Lowest | Undercut (half width each), Duration (three pills
filling the column); then `summary(box, y)`: a rule, `SUM_ROWS` 6 lines of `SUM_LINE` 17 px, each a label
FontString (left) and a value FontString (right-justified, no wrap; one pair per row since 3.20.22, so long coin
strings aren't cut), and `sum.notes` (muted state only: None listed, Only N listed, Auction House closed, quantity / price errors; no how-to hints since 3.20.23, the user's ask) full width under the used rows, filled by
`sum:Set(rows, notes)` (rows = {label, value}; Total (n), Each (avg), Up to, vs usual (usual) / Total (n), Deposit,
vs usual (usual), Lowest);
Post / Buy full width at the bottom (`wideButton`). Replaced the price alerts box and the
pop-over Sell panel and the header's `[qty] total Buy` / Sell buttons). State lives in the plain table
`T.sell.st` {mode "Buy"/"Sell", id, e = `bagEntry`, left, dur} (not saved); `T:PaneItem(id)` follows the shown
item (SetItem/Refresh when `st.id ~= itemID`: sell qty/price from bags, buy fields cleared). A `W.Choice` Buy |
Sell switch at the top (`T:SetMode`, redraws depth so its tooltips match). The wall line under Market Depth has no "Click a price to..." hint since 3.20.23. Market Depth shows `tab.depthN` levels
(3-10) that fit above the pane (`fitDepth` on the side's OnSizeChanged), the wall text under the last one.
Buy side (`st.mode == "Buy"`, `pane.buyF`): Quantity + **Max**, **Limit** (3.20.30, the user's ask; the old "Most
each" cap went in 3.20.2): `buy.limit` (`FI.ParseMoney`, empty = market) makes it a limit order; Max (`T:BuyMax`)
fills `L.MaxAffordable(levels, GetMoney(), limit)` (cheapest first, others' only, at or under the limit, what your
gold buys). `T:BuyUpdate` (typing, mode switch, every `DrawDepth`) shows `L.ForQty(L.UnderLimit(levels, limit), n)`
total / average / top, "only N (at or under limit)", "more than your gold", % vs `AX.Usual`; `T:BuyQty` (Buy / Enter)
-> `FI.Ladder:Buy(id, nil, n, limit)`. `L:Buy` with a limit plans on the levels at or under it (live and none: refused;
fewer than n: buys those), item orders get `upTo = limit` (planItem stops above it, kept on the re-search between
grouped rows), commodity orders keep `o.limit` and `COMMODITY_PRICE_UPDATED` with a unit price over it cancels
(`L:Cancel`, nothing bought).
Sell side (`pane.sellF`): quantity (+ Max), price each (`FI.ParseMoney`, + Lowest, + **Undercut** (3.20.4, under
Lowest) = `T.UndercutPrice(T.ladder, e.unit)`: 1c under the cheapest depth level with others' listings (`qty >
own`), nil when every level is yours, `e.unit - 1` without depth), duration pills (`st.dur`);
info: total, deposit (`AX.PostDeposit(e, dur, qty)`), % vs `AX.Usual`, lowest listing. `T:Selling()` = Sell mode
for the shown item: a left-click on a depth level then sets the price to `FI.Ladder.PostPrice(levels, i)`
(right-click still posts from the ladder); in Buy mode a left-click buys up to the level.
Chart stats row (Chart.lua `buildCenter`, `tab.stats`): High, Low (both over the chart's visible window, set in
`T:OnChartDrawn`), Listed Now, **Est. Sold Today** (3.20.3; was "Est. Sold" = the visible window's candle volume,
which the user read as today) = `T.SoldToday(id, it, now)`: `AX.SoldToday(id, now)` (Core.lua; `AX.Sold` window
`t` = local midnight to now: `today`, `tHours`, `tElapsed`, `tEst`; exact when every hour so far but one is
counted from auction ids, unscaled; else scaled to `tElapsed`), falling back to `H.SoldSince(it, midnight, now)`
(the item's scans, same count as `H.SoldListed`) as an estimate; and (3.20.2) **Sold Yesterday** =
`AX.SoldYesterday(id)`. Both via `soldText` (whole number when exact, grey `~` when estimated, `-` unknown), set
in `T:Refresh`, independent of the chart's range; cards share the width (`#stats`). Post calls `AX.PostCustom(id, qty, unit, dur)` -> shared `Send(e, l, qty, unit, dur, timed, custom,
multi)`: commodity = one `PostCommodity` of qty; `Singles` = one multisell of `min(qty, n)`; other items = the
next stack not in flight, `min(stack, qty)`, one per click (`st.left` counts down). Custom posts never untick.
The panel redraws on `AX.Post.onSellChange`; it hides when the Chart shows another item.

### Colors (Crafts.lua palette)
Fixed palette in Crafts.lua (`BG BAR LINE EDGE ACCENT TABBG HEAD` + accent-alpha `ACCENT_FILL` .3,
`ACCENT_BAR` .55, `ACCENT_HL` .12, `ACCENT_ROW` .08, `WINBG` clear, `TRACK`), the terminal's colors, exposed as
`AX.UI.PALETTE`. The opacity setting and the gear menu were removed in 2.12.0; `AX.UI.Repaint` recolors
palette-painted objects (used by themes, below).

### Themes (Terminal/UI/Theme.lua)
`FI.THEMES`: 11 entries `{ key, name, accent, frame?, button?, bg? }` (3.20.16: every theme but Classic uses 3+ distinct hues; Classic must stay untouched): Classic (default, no tints: the game's own look),
Gold & Steel, Midnight, Emerald, Crimson, Arcane, Tidal, Ember, Slate, Sandstone, Rose. Saved in
`FI.settings.theme` (AuctionXDB.terminal.settings; nil = Classic); 2.x's `AX.db.settings.theme` is carried over
once at ADDON_LOADED. `FI.ApplyTheme(key, save)` writes the accent into `FI.colors.gold` (in place: every
module's `C.gold` follows), `FI.hex.gold` and the accent entries of `AX.UI.PALETTE`; with `save` it also calls
`W.Recolor(old, new)` (text/textures/edges made by `W.Text`/`W.Tex`/`W.Line`/`W.Box` in `C.gold`, kept in a
weak table in Widgets.lua; text recolored since is left alone), `AX.UI.Repaint`, `FI.PaintArt` and refreshes
the shown page. `FI.PaintArt(frame)` walks the window: `NineSlice` regions get desaturated + `frame`; `Left/Middle/Right(+Active,
Disabled, Highlight)` and `Background` textures of buttons/dropdowns/tabs, nav buttons' `b.art` get
desaturated + `button` vertex color; `Bg` textures and the sidebar's `artBg` get `bg`. Runs after every
`UI:Show` (pages built later get tinted). Picked in Options (dropdown), `/ax theme [name|number]`,
`/axt theme`. Chat `|cffffd100` strings stay gold on purpose (item/alt notes).

### Game AH window (Window.lua)
Never shown: while the terminal shows, `AX.TuckAH(true)` saves its points and moves it off the left edge at
alpha 0 (re-applied on its OnShow and after `UpdateUIPanelPositions`); if `AuctionHouseFrame` isn't loaded yet
the tuck is pending until `AUCTION_HOUSE_SHOW`. `AUCTION_HOUSE_CLOSED` puts it back. The chart, candles, AH
window move/size, market cards and Auctions/Browse columns were removed in 3.0.0 (dead behind the terminal);
`AX.HistoryPoints` now lives in Core.lua and `AX.LowestOther` in Post.lua.

### Profession windows beside the AH (CraftWindow.lua, 3.17.0)
The game's panel manager puts `TradeSkillFrame`/`CraftFrame` in the "left" slot and `AuctionHouseFrame` in
"doublewide", so opening a profession closed the AH (and with it the docked terminal) and opening the AH closed
the profession. `AX.FreeCraftWindow(name)` (on `ADDON_LOADED` of any `Blizzard_*` addon, which comes inside
LoadAddOn before the first show, plus `PLAYER_LOGIN`, `TRADE_SKILL_SHOW`, `CRAFT_SHOW`) sets the frame's own
`UIPanelLayout-defined`=true, `-enabled`=false, `-area`/`-pushable`/`-whileDead`=nil, so `GetUIPanelWindowInfo`
returns nil and Show/HideUIPanel just Show/Hide it. `UIPanelWindows` itself is not touched. Also: added to
`UISpecialFrames` (Escape), movable + clamped, strata HIGH + toplevel (same as the terminal, so a click raises
either), drag with left button on any empty part (OnDragStart/Stop hooks; `SetUserPlaced(false)`). Spot saved in
`settings.craftWin[frameName] = {point, relPoint, x, y}` and applied on every OnShow; with no saved spot it opens at
the right edge of the screen (`TOPRIGHT`, -20, `TOP_OFFSET`) when `AuctionXTerminalFrame` is shown, else the game's
left-panel spot. `/ax craftwin reset` (`AX.ResetCraftWindows`) clears the spots. Not confirmed in game yet: if the
client's panel manager ignores frame attributes, the fallback is a nil entry in `UIPanelWindows` (taint risk).
3.22.4: before the strata change `AboveKids` (depth 8) lists descendants whose strata is above the window's own
(the Forever profession book's rank bars, `StatusBar` `frameStrata="HIGH"` on MEDIUM `ProfessionsFrame`, whose
`BookPage` is `frameLevel="100"`). Once the window is HIGH they shared its strata at a low level and drew under the
book cards. `Lift` sets each to parent level + 20 when it is not already 10 above, at free time, OnShow and
OnMouseDown (toplevel raise). Kept in `AX.liftedKids[frameName]`.

### Terminal (`AuctionX/Terminal/`, `/axt`)
A trading terminal lifted 1:1 from a GPL-2.0 addon (see invariant 9): its own window (`AuctionXTerminalFrame`,
`UI/Main.lua`, 1200x654, min 1102x614: the body is then `W` = 942 wide). `UI:Build` builds each page
through `page(key, module)`, which `pcall`s `module:Build(body)`: a page that fails is reported (error frame +
chat "The <key> page failed to build") and replaced by a page showing the error, so the other pages and the
sidebar keep working. `UI:Show` also `pcall`s the page's `Refresh`. When the AH opens (`settings.dock`) it takes the game AH window's
top-left spot and `AX.TuckAH(true)` (Window.lua) moves the game window out of sight: alpha 0, unclamped,
anchored off the left edge of the screen; `Apply` keeps it there while `tucked`. It stays shown, so the AH
session, buying, posting and scans keep working. A tuck asked before `AuctionHouseFrame` exists (first AH open
of a session) is kept as pending and applied by `Apply` once `Hook` finds the frame. The game window never
shows at the AH: closing the docked terminal while tucked closes the AH (`C_AuctionHouse.CloseAuctionHouse`),
and `AUCTION_HOUSE_CLOSED` calls `AX.TuckAH(false)` (alpha 1, clamped, the saved points back or Blizzard's
`UpdateUIPanelPositions`, `Apply`). `AX.AHTucked()`; the Quick sell panel (UI/SellPresets.lua) stays hidden
while tucked. One sidebar (`UI.GROUPS`, `W.Sidebar(parent, groups, onPick, folded)` in Widgets.lua; since 3.20.9 buttons
`NAV_H` 20 px high with 13 px labels (`W.SIZE.cell`), `W.NAV_STEP` 21 a step, `NAV_HEAD` 20 per heading, 4 between
groups. The list no longer shrinks to fit the window (the old `W.SIDEBAR_FIT` squeeze, down to 14 px buttons, is
gone): it sits in a ScrollFrame (`g.scroll`, child `g.list`) above the version text and scrolls with the mouse
wheel (3 steps a notch, `g:ScrollTo(y)`, `g.offset`; a thin gold bar `g.bar` at the right shows the position when
it overflows). Each heading is a button with a +/- box: click folds or opens the group (`g:Fold(name, shut)`,
`g:Layout()`), saved in `FI.db.sidebarFolded[heading] = true`. `g:Select(key)` opens a folded group holding the
key (`g.groupOf`) and scrolls the button into view. `g.used` = the list's full height) lists the terminal's pages and AuctionX's ("ax:<key>"). Grouped by task
since 3.20.9 (2026-12-07, user's ask; the old groups were Market / Crafting / Shopping / Portfolio), most used first in each.
Four groups:
Market = Home (`home`, the default page since 3.24.0), Browse (`browse`), Overview, Chart, Loot, Darkmoon;
Buy & Sell = Post from bags (`post`), Auctions, Cart (`ax:cart`), Raid Items (`ax:raid`),
Disenchanting (terminal page `disenchanting`), Gear Flips (`flips`), Item Flips (`itemflips`);
Crafting = Crafts, Craft Deals (`ax:deals`), Craft profit (terminal `craft`), Favorites, Skill Up, Writs, Crates;
Money = Net Worth (terminal page `worth`, `FI.PortfolioTab`), Gains (`gains`, `FI.GainsTab`), Gold (`ax:gold`), Bank (`bank`,
`FI.BankTab`), Inventory (`ax:inventory`), P&L, Ledger, Income. A test pins the headings, the count (28) and folding. Removed in 3.23.0 (user's ask 2026-12-18): Deals (+ its Resets view, the post-scan deals search and the deal/rare-find pop-ups: Terminal/Deals.lua, Resets.lua, UI/Deals.lua, UI/Resets.lua; `/axt deals`, `/axt rare`; Core.lua clears their settings and `realm.resets`), Timed Trades (Timed.lua), Lab page (UI/Lab.lua; Lab.lua stays for the item Profile's weekday block; `/axt lab` gone), Gear Upgrades (Upgrades.lua, UI/Upgrades.lua), Vendor (Panels.lua `ax:finds`, `AX.VendorFlips`), Arbitrage. `FI:FindOnAH(id, price)` (UI/FindOnAH.lua) replaces `FI.DealsTab:FindOnAH` for Disenchanting, Darkmoon, Loot and the Looter. `UI:Show(tab)`: "ax:<key>"
shows page `UI.tabs.ax` (docks the /ax window, then `AX.SelectTab(key)`) and sets `UI.lastAX`; `UI:Page(tab)`
maps a tab to its page frame; `UI:ToggleAX()` = `/ax`. The Auction House / AuctionX top tabs were removed in
3.0.1. The /ax window's own Auctions and Ledger are left out (the terminal's pages cover them). Title bar: Options;
**Refresh** left of the close X (`UI.refreshButton`: on the Chart page at the AH first `FI.Ladder:Load(ChartTab.itemID)`
(3.15.0; prints "busy" when throttled), then `FI.AXHistory:Run()`, `FI.Auctions:Query()` at the AH, redraw the page); **Sell** left of Refresh (`UI.sellButton`, 3.8.0) = `UI:Show("post")`; **Live Auctions** left of Sell (`UI.liveButton`, 3.20.28) = `UI:Show("auctions")`; the update note sits left of them (-250). Auction House sidebar: Market (Overview, Chart), Opportunities (Deals, Crafting, Loot, Lab),
Portfolio (Post from bags, Auctions, P&L, Ledger).
Header: scan status, market picker (home / neutral AH), scan button. Item tooltips: the terminal adds NOTHING (its
"AuctionX ... scanned N ago" block, Terminal/Tooltip.lua with `settings.tooltip`/`tooltipLines`, the Options
"Item Tooltip" section and `/axt tooltip`, was removed 2026-12-06 at the user's request; don't bring it back). The
only AuctionX tooltip line is UI.lua's "AuctionX: low X, N listed". Buy & Sell > Auctions row hover shows only the
item's own tooltip (its Auction house / AH cut / Deposit lines went too). Also bag/bank value panels, the
Chart tab's price ladder (Ladder.lua), quick buy (QuickBuy.lua, macro
`/click AXTBuy LeftButton 1`), one-press posting (`/axt sell`), shipped price history
(`Seed/Data.lua`, global `AuctionXSeed`), dungeon loot tables (`Loot/Data.lua`).
- Namespace: `Terminal/Core.lua` makes `AX.Terminal`; every other file starts
  `local FI = select(2, ...).Terminal`. Own event dispatcher (`FI:On`, own events `FI_*`), own saved data
  `AuctionXDB.terminal` (one store with AuctionX's since 3.0.0), global `AuctionXTerminal`. AuctionX's price
  history reaches it through Terminal/AXHistory.lua (copied into the terminal's own per-realm history).
- Left out on purpose: guild sync (upstream Sync.lua), price-history sharing (Share.lua), the guild
  leaderboard (UI/Leaderboard.lua). Partner.lua stays because the Ledger tab sums trades with it, but its
  `Y` is a local stub: nothing is sent, `P.ready = false`, and the Ledger's link box is hidden
  (`showLink` returns early); only the "You" summary card shows and the who picker is hidden. Pack.lua stays (it defines `FI:Item`/`FI:Price`) but never loads the separate
  daily-price addons: `P:Load` returns "AuctionX uses your own scans and the shipped history".
- AuctionX's history (Terminal/AXHistory.lua, `FI.AXHistory`): merges `AuctionX_History` (house
  `AX.HouseKey()`, `AX.HistoryPoints`) and `AX.House().scans` (`AX.Stats`) into the terminal's home market
  with `History.Merge(..., { fine = true })` (points within 10 min skipped), 6 ms a frame. Runs 6 s after
  login/reload, on `FI_AH_CLOSED` and on Refresh; `FI.db.axHistoryT` / `axScanT` remember what came over.
  Each point's price is `AXHistory.PointPrice(min, median, ladder)`: a full ladder gets `H.MarketPrice`
  (like the terminal's own scans); a summary or `AuctionX_History` point keeps its min unless min x `I.STRAY`
  (3) < median, then the point is dropped (a lone 5c listing of a ~6s cloth made candles hit 0, 3.7.0).
  `I.CountFullScans(realm, AX.House().scans, FI.db)` (3.20.25, from `I:Run`): AuctionX's own full scans
  (`kind` "full") count into the home market's `scans`, `lastScan`, `lastFull`, `fullItems`, `scanDays`, so the
  header isn't "Scanned never · 0 scans" on an install that only scanned through the core. Counted (or seen)
  scan times in `FI.db.axCountedT`; a scan within `I.SAME_SCAN` (600 s) of `realm.lastScan` or of one already
  counted is the same scan read twice and isn't counted; the first run counts the stored scans only when the
  market has 0 scans (older installs already counted them via the terminal). `I.Counted(t, db)`: Scanner.lua's
  finish skips `realm.scans + 1` when the core's copy of that scan was already counted.
- Outlier filtering (3.7.0, Terminal/History.lua): `H.Bad(h, i)` = `H.Spike` (thin scans, 4x) or `H.Outlier`
  (any qty: > `OUTLIER_X` (3)x or < 1/3 of the median of up to `OUTLIER_N` (6) priced neighbours each side
  within 2 days, as many from each side when both have 2+, needs 3). Read-time only: `it.h` is never changed.
  Answers are memoized per history (`H.BadFlags`, 3.23.0; see section 2).
  Used by `CandleSeries(it, slot, tz, raw)` (cache key `slot` or `slot.."r"`; `raw` keeps everything),
  `Stats` change windows and `dailyValues` (market value, usual price, typical low, recent value).
- Time order (Terminal/History.lua): everything that walks `it.h` assumes it is in time order. `H.Repair(h, now)`
  drops points more than `H.FUTURE` (3600 s) past now and sorts (stable) when out of order; `H.RepairItem(it)`
  also re-takes `seen`/`mkt`/`qty` from the last priced point when the latest one was a future point.
  Called by `CandleSeries` (on a cache miss), `Merge` (before walking, and it never accepts future points),
  `Record` (when a merged point is later than the scan) and once per `H.REPAIR_VERSION` at login
  (`H.RepairAll`, `FI.db.histRepair`). Out of order, `CandleSeries` opened a second candle for a slot it had
  already passed, so two candles drew on one spot (Arcanite Bar, Dec 3). Cause: `AuctionX_History` carried
  22nd-century points (format 2 packs read as days, see `_history_points`) and 6-hour API points at the
  slot's middle, later than the scans recorded next.
  `H.MarketPrice` drops a cheap head under `MARKET_HEAD` (2%) of the wanted units before a 1.5x jump.
  ChartView: **Show raw** toggle (`view.showRaw`, not saved) draws raw candles; MAs always use the filtered
  series (`self.series` = filtered, `self.maCount`); `V.FitRange` fits the y-axis to values within
  `FIT_X` (3)x of the window's median close unless more than `FIT_SHARE` (15%) of closes are outside
  (a real move); the plot clips what's past the edge.
- Full scans: automatic on AH open and every 15 min while the AH is open (Scanner.lua `auto` frame, every
  5 s checks `ahOpen`, `autoScan`, idle and `CooldownLeft() == 0`), the user's choice 2026-12-02;
  `CooldownLeft` also counts `AX.LastReplicate()` (the core's / other addons' request: inside the 15 min the
  server drops a request without an answer) and a terminal request sets `AX.db.lastReplicate`; `S:Start` waits
  (state "starting", 1 s retries, up to 30 s) while `C_AuctionHouse.IsThrottledMessageSystemReady()` is false
  (a request right after the AH opens went unanswered), 3.20.25. 3.24.3: auto start `OPEN_DELAY` 4 s after AH open;
  no answer -> re-sent every `RESEND_EVERY` 20 s up to `GIVE_UP` 180 s. SCAN lines in `/axt log`: REQUEST(_WAIT/_BUSY), RESEND,
  LIST (not while processing), EMPTY, READING, DONE, STOP, LOST, NO_ANSWER, CLOSED, STATE.
  3.25.1: a request counts only once answered. Both scanners stamp through `AX.ReplicateSent()` (Scan.lua); the AH
  closing first calls `AX.ReplicateClosed()`, which puts `lastReplicate` (and `S:Closed` `lastScanRequest`) back and
  keeps the send time in `AX.db.replicateUnanswered`, so the next visit asks again. If that goes unanswered too
  (the server's own 15 min may run since the first request), `AX.ReplicateGaveUp()` counts the wait from that
  first request. An answer (`REPLICATE_ITEM_LIST_UPDATE` with items) clears both.
  `/axt autoscan off` goes back to clicking. The header button scans on click too, `/axt scan` too. A
  scan started by AuctionX (cards, /ax scan) is read by the terminal and vice versa (both listen to
  `REPLICATE_ITEM_LIST_UPDATE`). No owned-auctions query on AH open, after a cancel or after a sale
  (Auctions.lua): the list is read when the game sends it, on the Auctions page's Refresh click, or by the
  page's auto refresh (2026-12-07, UI/Auctions.lua): `T:AutoRefresh(now)` runs from the page frame's OnShow and
  OnUpdate (OnUpdate only fires while the page is shown, so hiding the page, picking another page or closing
  the window stops it) and calls `A:Query()` only when `T:AutoOn()` (setting `FI.settings.autoRefreshAuctions ~=
  false` (default true, `/axt autorefresh on|off`), `FI.ahOpen`, page `IsVisible`), no `A.cancelBusy`, and
  `A.queryT` (set by every `A:Query`, manual Refresh included) is at least `T.AUTO_EVERY` (15) s old. The
  footer adds "Refreshes every 15 s while this page is open." while it is on. Sale
  chat line (3.17.1, kept short on request): `A:OnSold` / `soldLine` give "Sold <link> <price>" (stack: price
  each; confirmed: "xN <total>"); no "part or all"/"probably the cheapest" wording, no hint text. Cancel
  (3.17.0): each row of UI/Auctions.lua has a Cancel button (`r.cancel`, right end; columns shifted by `SHIFT`)
  -> `A:Cancel(e)` in Auctions.lua: one click = one cancel, only with `FI.ahOpen` and `e.m == FI.ahMarket`;
  `C_AuctionHouse.CancelAuction(e.aid)` (after `CanCancelAuction`), else the classic owner-list line with the
  same item/size/buyout via `CancelAuction(i)` (one at a time, `cancelBusy` cleared by the next owned-list
  update; owner list not loaded -> `A:Query()` and ask for another click). `e.cancelAt` -> `A.Cancelling(e)`
  shows "..." for 10 s; `AUCTION_CANCELED` -> `A:OnCanceled` drops the row. Live
  listings for Market Depth load on a click of the "Market Depth" title (UI/Chart.lua) or of the title-bar
  Refresh on the Chart page (3.15.0), and since 3.23.0 by themselves every `AUTO_EVERY` (5) s while the Chart
  page shows at the AH (see invariant 1, third exception). Ladder buys stay two clicks (price, then confirm); quick buy and `/axt sell` do one step per press.
- Chart Buy pane (UI/Chart.lua, see Custom sell above): `T:BuyUpdate` = `FI.Ladder.ForQty(levels, n)`
  (cheapest first, own excluded; no `~` on last-seen listings since 3.20.24); `T:BuyQty` (Buy click / Enter) calls
  `FI.Ladder:Buy(id, nil, n)` straight away (no reload first). `L:Buy`
  plans on `L:BuyLevels(id)`: live listings if current (`LIVE` 120 s), else the last ones seen this AH visit,
  else the scan depth; the game's `COMMODITY_PRICE_UPDATED` quote is the price either way. It refuses "only N
  listed" only on live listings; on an older ladder that is short it asks for n anyway with `est = nil`. A
  left-click on a ladder row buys the same way; a right-click (post) still needs live listings and loads them.
  Non-commodities (3.16.1; `L.IsCommodity`: `GetItemCommodityStatus`, else stack size > 1): the game never
  quotes them (`COMMODITY_PRICE_UNAVAILABLE` every time, which looped "those listings are gone"), so `L:Buy`
  calls `L:BuyItem`: one search (`AX.SearchItem`, Scan.lua) from the click, `ITEM_SEARCH_RESULTS_UPDATED/ADDED` -> `L:ReadItems`
  (also makes item listings live on the ladder) -> `planItem` picks others' auctions cheapest first (up to the
  level's price or n) into `o.list`; each Confirm click `PlaceBid`s one auction (`unit * q`), the next waits
  for another click (`AUCTION_HOUSE_PURCHASE_COMPLETED`); `AUCTION_HOUSE_SHOW_ERROR` clears and reloads.
  Grouped rows (3.20.2): the game groups same-priced listings of an item that doesn't stack (`L.StackSize(id) ==
  1`, e.g. cards) into one result with quantity N (`buyoutAmount` per unit). `planItem` takes such a row as
  `{ each = true, q = min(N, left) }`: Confirm bids `unit` for one (`o.buyingQ`), and after it completes, if more
  of that row is wanted, the order is re-searched (`L:BuyItem(id, want, upTo)`, the next listing has another
  id) and the next Buy click waits on the fresh quote. Before 3.20.2 such a row never fit `want` and every Buy
  printed "those listings are gone". An item that stacks keeps whole-auction buys; when only stacks bigger than
  wanted are left, the cheapest is offered whole (`whole = true`, the quote box says "Only sold as a stack of N").
  The quote/confirm box (`tab.orderBox`) is a solid dialog on UIParent (FULLSCREEN_DIALOG, centre of the
  screen, alpha 1); hiding the chart tab hides it and cancels an unconfirmed order.
- `L:Load(id)` (Ladder.lua): `RefreshCommoditySearchResults` only when `L.current == id` (the AH's last
  commodity results; `ITEM_SEARCH_RESULTS_UPDATED` clears it) and no request is outstanding; otherwise
  `AX.SearchItem` (`SendSearchQuery`, or `SendSellSearchQuery` for gear). A refresh after another search (scan, cart, quick buy) gets no answer, which left 3.7.0's
  Buy on "Loading live listings" for good. `L.sent[id]`: unanswered request; a load inside `ANSWER` (3 s)
  sends nothing, after it a new search. Returns `false, "busy"` while the AH throttles. `DrawDepth` redraws
  when live listings expire (`FI:Debounce("ladderLive")`) so the "Live" tag never outlasts them.
- Live Chart (3.23.0, Ladder.lua + UI/Chart.lua): `L:AutoLoad(id)` (see invariant 1) sends `L:Load(id, true)`
  (`L.auto[id] = true`; a click's load clears it). Results: `askMore(id, key)` (`L.AskMore`) sends
  `RequestMoreCommoditySearchResults(id)` / `RequestMoreItemSearchResults(key)` while `HasFull*` is false
  (`L.more[id]` <= `MORE_PAGES` per load); the partial ladder still shows. A full set is `L.Record`ed when the
  load was a click or `L.recorded[id]` is >= `RECORD_EVERY` (60) s old, so live refreshes add one history point a
  minute. `FI_LADDER` fires `(id, recorded)`; the Chart runs a full `T:Refresh()` when recorded, else only
  `T:DrawDepth` (depth, header). Header: `T:DrawLiveHeader(it)` (from `DrawDepth`): with current live listings
  (`T.LiveLevels(id)`), the price = the cheapest live level, Listed Now = live `listed`, green "Live" tag
  (`tab.liveTag`) right of the change; else `it.mkt`. Market Depth is a `W.List` (`tab.depthList`, `DEPTH_MAX` 48
  rows, 24 px, scrolls) over every level of `T.ladder`, filled by `T:FillDepthRow(r, i)` from `T.depthCum`
  (running totals), `T.depthTop` (bar scale) and `T.depthWall` (biggest of the first 10 levels); the wall line
  sits under the list, above the Buy/Sell pane. (Before: 3 to 10 fixed rows, `fitDepth`.) Scan depth (`it.d`)
  is still 10 levels (`H.Depth(flat, 10)`), so only live listings show the whole book.
- Live listings into history (3.15.0): `COMMODITY_SEARCH_RESULTS_UPDATED` (Ladder.lua) calls `L.Record(id, levels,
  listed, rows)`, which `H.Record`s them on `FI:Market(FI.ahMarket or "home")` like a one-item scan (market price,
  min, qty, rows as listings, `H.Depth(flat, 10)`, est. sold from the qty drop) with `exact = true` (10th arg:
  skips `confirmRise`, a live price jump shows at once). Skipped when `HasFullCommoditySearchResults` is false,
  on an empty read, or when the item's last point is not older than `time()`. Then `FI_LADDER` with the item id
  makes the Chart run a full `T:Refresh()` (price, candles, stats, depth); other `FI_LADDER` reasons (order
  states) redraw only the depth. Fixes 3.14.2: listings that sold stayed in the price and depth until the next
  full scan, and Refresh never asked the AH.
- Crafts Qty: `-`/`+` (`step`) or the EditBox `qedit` over the number (numeric, 1..200; Enter/focus loss sets
  `Prefs().qty[spell]`, Esc keeps it).
- Item clicks on AuctionX pages: `SearchAH(id)` (Crafts.lua, also `AX.UI.SearchAH`, used by every panel row,
  material rows, deal rows and RecipeInfo) opens the terminal's Chart on the item (`ChartTab:SetItem`,
  `UI:Show("chart")`); a recipe row opens its product's chart when the click is in the name column, else it
  expands.
- Terminal Auctions page: no Bid column; "Lowest" shows ReadyCheck-Ready when the auction's unit price <= the
  live ladder's lowest (else the scan's `mkt`) (`atLowest`). A row click (your auctions, mail on the way) = `FI.UI:ShowItem(id)`; shift-click links it.
- Deal and rare-find pop-ups went with the Deals page (3.23.0). Per-item price alerts were removed in 3.20.0 (Alerts.lua `SetAlert`/
  `Check`, the Chart's Price Alerts box, ChartView right-click/drag alert lines, `/axt alert`, Profile "Alert
  below/above", setting `chatAlerts`); Core.lua ADDON_LOADED clears `chatAlerts` and every `watch[id]`
  `below/above/belowFired/aboveFired`. Alerts.lua keeps the watchlist, `A:Toast`/`Flash` (deal and rare
  pop-ups) and `/axt post`. Don't bring price alerts back.
- Page data cache (Core.lua): `AX.Cached(key, fn, ...)` keeps a panel's rows until `AX.DataChanged()` (StoreScan,
  RebuildLatest, BAG_UPDATE_DELAYED) or 15 s; used by Inventory, Vendor, Raid (both), Crates, Writs and
  Craft Deals (`AX.Deals` per skill/days; `DealList` copies the rows before adding fields).
- Newer terminal logic (3.3.0, from the upstream's later versions): `H.Record(..., soon)` takes the scan's units
  about to run out (Scanner reads each auction's time-left band: `S.soon[id] = { <30 min, 30 min-2 h }`), and
  `H.Expired` takes those out of "sold" at the next scan; `confirmRise` makes a market price >25% (`H.RISE_CHECK`)
  above the last show in two scans in a row before it counts. `RS.Expected` = Resets' est. profit over
  `RS.HORIZON` (7) days (sales a day, AH cut, lost relist deposits; `best` = if every unit sells). Lab:
  `MIN_TRADES` 3, `FIRM_TRADES` 5, each sale `UNDERCUT` 3% under the day's price and less one deposit.
  ChartView: a **Draw** toggle draws trend lines saved per item in `realm.draw[id]` = `{ t1, p1, t2, p2, ray }`.
  Crafting, P&L and tooltip labels name the market's AH cut (`FI:CutText`). Not taken: guild sync, sharing,
  leaderboard, partner links, data packs, slash-command additions, and the upstream's own auction re-reads.
- Upstream sync 2026-12-04, 3.15.0 (Terminal/ files 3-way merged from the upstream's later versions, its casino,
  collectible cards, alternate skin, history sharing/shared-file import and data-pack site feed left out):
  - Deals.lua: `fairValue` also returns `recent` (`H.RecentValue(it, now, 3)`, lowered to the last day's) and how
    many days; a flip's `fair` is capped at `recent` and at the previous scan's price (within 12 h); rare finds
    seen on 2+ of the last 3 days are judged by `recent`. `buyers`: no flip when 0 sold in 7 days over >= 6 scan
    gaps (<= 12 h) on >= 3 days. Categories: `DL:Category(id)` (key "7:<subclass>" for split trade goods, else the
    class id), `CategoryName`, `CategoryOrder`; each deal gets `d.cat` in `finish`; Deals page dropdown
    `D.catChoice`, saved in `settings.dealCategory`, applied last (`D:SetCategories(counts, picked)`).
  - History.lua: `H.BoughtFromDepth(prevD, prevQ, newD, qty)`: sold = units gone from levels at or under the new
    cheapest price (nil without both books); `H.Record` uses it when `it.dt == prevT`. `it.goneAt` = the scan that
    found none listed. `H.RecentValue` also returns the day count.
  - Pack.lua: `FI:ValuePrice(id, realm)` = min(`FI:Price`, `RecentValue(3)` or `FairValue`): used by Net Worth,
    Ledger bag/bank totals (the item-tooltip `usual` line went with the tooltip block, 2026-12-06). The usual
    price is kept per item (weak `usualCache[it]`, 3.18.0) until `#it.h`, its newest point or the hour changes.
  - Portfolio.lua (`FI.Portfolio`) + UI/Portfolio.lua (`FI.PortfolioTab`, views Characters / Holdings, net worth
    line, unrealized gains from `L:Summary(0, who).open`). `P:Character(who, which, lean)` / `P:All(which, lean)`:
    `lean` skips the per-item `held` table; `P:Record` (debounced 5 s after money/bag changes) uses it.
    `P:Gains(whos, held)` positions carry `mats` / `product` (full sorted name lists = `L:Positions`' `g.inList` /
    `g.outList`; `g.name` is the short "A + B > C" form built from them), `held`, `crafted`, `opened`.
    Gold is saved on login + `PLAYER_MONEY` only, never at `PLAYER_LOGOUT` (GetMoney reads 0 then; 3.20.0).
    Mail = `a.incoming` (sale `net` = gross - cut + deposit; expired items at `ValuePrice`), cleared by `MAIL_SHOW`
    once `due`, and by `A:MailTaken` when that mail is taken (below).
    Bank copy (`L:SnapshotBank`, `realm.bank[who]`): changes while open set `L.bankDirty` and debounce 0.5 s;
    `BANKFRAME_CLOSED` copies a pending change at once (3.20.0: items taken out right before closing stayed in
    the copy and Net Worth counted them in bank and bags).
  - UI/Gains.lua (`FI.GainsTab`, sidebar Money > Gains; reworked 2026-12-08 into a ledger of every flip and craft):
    `T.Data(since)` = `L:Positions(since, who)` for every character in `FI:Market("home").ledger`, open and closed,
    minus `L.SentOnly(g)` (mailed off whole: the receiver carries it, so no double count); `T.Row(g, who)` makes a
    row: `state` sold / part / open / used (`L.UsedOnly`) / lost (written off), `cost`, `proceeds`, `worth`
    (`openValue`, open only), `realized` (`g.realized`), `unrealized` (`g.unrealized`, open only), `profit` = sum,
    `pct` = profit / cost. Never compute P&L here: everything comes off the position. Columns Date, Status,
    Made / bought (+ "from <mats>" line), Character, Cost, Sold for, Held worth, Profit, %; filters Show All /
    Crafts / Flips (`settings.gainsKind`), Status All / Sold / Open (`gainsStatus`), period = `FI.PnLTab.PERIODS`
    (`gainsPeriod`, default All time), search; summary + tooltip totals (realized, unrealized, wins/losses, best,
    worst). Product id via `L:PriceByName(product[1])`, cached on the row. `L.UsedOnly` / `L.SentOnly` live in
    Ledger.lua (UI/Positions.lua uses them too). Redraws on `FI_LEDGER_CHANGED`, scans, market change. `L:Data(who)` and `L:Summary(since, who)` take a character.
  - Ledger.lua: disenchants logged on `UNIT_SPELLCAST_SUCCEEDED` from the item `UNIT_SPELLCAST_START` locked
    (`L.deCast`, `L.deCredit`); `L:Reconcile()` writes off ("gone" entries, `s.goneCostOf`) what the P&L holds
    beyond bags + gear + bank + `d.mailbox` (`L:SnapshotMail`) + auctions + incoming, after MAIL_CLOSED /
    BANKFRAME_CLOSED / login; `L:RepairDisenchants()` turns old enchanter "use" of gear into "gone" once.
    `/axt pnl check`. P&L kind "Gone".
  - Auctions.lua: `A:MailTaken(mail)` (3.20.0): hooks on `TakeInboxMoney`/`TakeInboxItem`/`AutoLootMailItem`
    read the mail as last seen on `MAIL_INBOX_UPDATE` (`inboxSeen`); a seller invoice drops the `incoming` sale of
    that item (same gross first), an "Auction expired: X" mail (`A.ExpiredMailName`) drops the expired entry; each
    mail settles one entry (`mail.done`). Before, gold taken before `due` stayed counted twice on Net Worth.
  - Auctions.lua: modern list matched by auction id + line first (stacks sold in parts), `A.DropDoubledMail`,
    `e.due`; a read that isn't complete is never saved (`A:Read` retries 3x); deposit rate cached per market
    (`depositRate`, cleared on `FI_AUCTIONS_CHANGED`); chat watched with `hooksecurefunc` (no AddMessage
    replacement), `FI.Readable(msg)` skips secret chat values in instances.
  - Disenchant.lua: target from the mouse on `GLOBAL_MOUSE_DOWN` and the locked item on cast start (no bag-use hooks).
    A "not high enough" error (`SPELL_FAILED_LOW_CASTLEVEL`) right after picking a disenchant target calls
    `D:LearnSkillBlock(id)`: `FI.db.deSkillBlock[itemLevel] = your Enchanting skill then` (fires `FI_DISENCHANT_LEARNED`).
  - Scanner.lua: `S.requestMarket`; a full scan's answer is read only at that AH; `lastScanRequest` set only when
    the request was accepted. Lab.lua: each day judged against the `FILTER_DAYS` before it (no look-ahead), skips
    `c.fill` candles.
  - Sell.lua: `S.Bait(id, price)` (under `BAIT_RATIO` 0.7 of `FairValue` with the market down there too):
    `/axt sell` asks for a second press; Post from bags (UI/PostBags.lua) flags the row "(bait?)", tooltip, and
    **All** skips it.
  - ChartView: `slotForData` widens candles to the usual gap between prices; price zoom `yZoom`/`yCenter`
    (`V:ZoomPrice`, `V:ResetPrice`, Ctrl-wheel on the plot, wheel/drag/double-click on `view.axis`).
  - CraftOverview movers show only rows that fit (`rowsThatFit`). Options: no Price History section (the
    Auctionator import was removed in 3.20.19). Main.lua keeps AuctionX's own docking (the upstream's saved AH spot isn't used).
- Money math (3.3.1): craft deposit = vendor sell price x `AX.DepositRate()` (60% for the longest duration,
  shorter ones their share, from Post from bags' duration) x units; lost deposits = `AX.LostDeposits(dep, rate)`
  = dep x (1 - p) / p, p = TSM region sale rate (default 0.5, floored 0.1). `AX.UnitCost`, `AX.BuyUpTo` and Cart
  est. cost skip your own units (tier[3]); axparse.py matches (its deposit stays the 24 h one).
- Gold in the title bar right of Options, level with it (UI/Main.lua `UI.goldText`, on its own frame at the
  button's level): `GetCoinTextureString(GetMoney())`, on `PLAYER_MONEY` and when shown; `fitGold` hides it on
  `OnSizeChanged` when it wouldn't fit left of the centred title.
- Search suggestions: `W.Suggest(editBox, match, onPick, rows)` (UI/Widgets.lua) drops a solid list under the box on
  user typing only (each row has a 22 px star: `FI.Alerts:Watch`/`Unwatch`, lit when watched; a star click refocuses the box so
  the list stays open); `FI:MatchItems(text, max)` (Core.lua) = names holding the text (2+ letters), starts-with
  first, from a cached sorted name index (`NameIndex`: saved names only, no GetItemInfo, rebuilt after
  120 s; `FI:ResetNameIndex`); `W.Suggest` looks up 0.15 s after typing pauses. Used by the Chart watchlist box (click = watch + chart) and the header's `UI.findBox` ("Search items", left
  of the scan status; click or Enter = `UI:ShowItem`). Hook it after the box's `SetScript`s.
- Chat lines from the terminal start "AuctionX Terminal:" (`FI:Print`). `FI:FindItem` also matches names from
  `AuctionXDB.items[id].n` (items the game hasn't loaded yet).
- Portrait: the AX logo (`Media/Logo`, 128x128 RGBA TGA built by `tools/gen_logo.py`: polished gold "AX" in Palatino Linotype Bold with bevel, dark mid band, extrusion, glint on the A and a soft black glow, no coin or ring; 3.20.13: its background (`FI.LOGO_BGS`, `Media/LogoBG*`: charcoal with gold dust by default; 3.20.15: clicking the logo cycles gold-to-black, midnight blue, deep red, purple via a Button over the coin, saved in `FI.settings.logoBg`, nil = first) goes on the frame's own portrait texture (3.20.18: the letters sit on their own frame above the portrait's container, else the shown portrait covers them; 3.20.20: anchored at the portrait's CENTER offset -2, +1.5, because the portrait sits right of and below the ring) via `SetPortraitToTexture` (or SetTexture), so the game's round portrait fills the ring exactly; only when `FI.PortraitTexture() == FI.LOGO`, a custom portrait keeps the portrait hidden; the script also writes `docs/logo.png` (1024px, letters on that background as a disc, README header)) on the portrait's center, 56x56; the minimap button uses it too. `FI.PortraitTexture()` (Terminal/Core.lua) returns
  `_G.AuctionX_Portrait` instead when set: a separate local addon `AuctionX_Custom` (OptionalDeps, never in the
  repo or the zip) sets it to its own 128x128 TGA, for a picture that can't ship.
- Tests: `tests/test_addon.lua` "terminal" block loads every `Terminal\` file listed in the toc, fires
  `ADDON_LOADED`/`PLAYER_LOGIN` and fails on any error from the files or their event handlers.

### Terminal upstream sync to 0.69.0 (2026-12-07)
The terminal was 3-way merged again (base = upstream v0.60.1, the last sync, PR #147; new = v0.69.0) after
renaming upstream identifiers (`GT.` -> `AXT.`, the upstream name -> AuctionX/AuctionXTerminal, its buy button
-> `AXTBuy`, its slash command -> `/axt`). Never write the upstream addon's name anywhere.
- Added files: `Locale.lua` (stub: `FI.Tr(s)` returns `s`, `FI:Language()` "enUS"; upstream wraps all shown
  text in `FI.Tr`), `Log.lua` + `UI/Log.lua` (`FI:Log`, `/axt log`, ring buffer `db.diagLog`), `Gold.lua`
  (`FI.Gold`, gold per character for the whole account, `/axt gold`, minimap tooltip, Net Worth's fallback gold
  for alts), `Darkmoon.lua` + `UI/Darkmoon.lua` (page `darkmoon`, `FI.DarkmoonTab`), `Books.lua` +
  `UI/Income.lua` (page `income`, `FI.Books`/`FI.IncomeTab`: Income/Trades/Players/Week, trade watchlist,
  target-frame dealings panel, `/axt income|report|player`), `UI/Heatmap.lua` (`FI.Heatmap`, Overview's
  Table | Heat map). Sidebar: Darkmoon after Loot in Market (the Arbitrage page that came with it was removed in 3.23.0 at the user's ask; `FI:OtherMarket` and Pack.lua's "other" pack stay, unused), Income after Ledger in
  Money (30 entries; the sidebar scrolls and folds since 3.20.9).
- Packed history (History.lua): `it.hs` = `H.Pack(h)` (base 36, time as the gap from the previous point,
  "-" sign, "!" full number). `H.WatchPacked()` (Core ADDON_LOADED) sets a metatable so `it.h` unpacks on first
  read; `H.PackAll()` at PLAYER_LOGOUT (registered at PLAYER_LOGIN so it runs last). Use `it.h` (never
  `rawget(it, "h")`) or `H.FirstTime(it)` / `H.HasHistory(it)`. `changed(h)` marks a history changed so it is
  packed again. Only `AuctionXDB.terminal` is packed; the parser never reads it.
- `H.MarketPrice(pairs, total, usual)`: after a 1.5x jump, a head under `MARKET_HEAD` (2%) is dropped (ours);
  a bigger head under 15% is dropped as bait when it averages > 1.5x under `usual()` (3-day price) and the
  listing above the jump is <= 1.5x it (upstream). `H.Bad(h, i, asOf)`; `CandleSeries(it, slot, tz, raw, asOf)`
  (Lab passes `asOf` 5th). `H.Record` merges a point older than the newest via `H.Merge`, takes the previous
  scan from `it.seen`, and keeps ours `exact` (Ladder live reads skip `confirmRise`).
- Kept ours on purpose: Ladder.lua whole (upstream added automatic live loads every 30 s, gear ladders with
  follow-up searches and page requests; ours has its own automatic loads since 3.23.0, see invariant 1),
  Chart's Market Depth (the Buy box shows the average each), Widgets.lua (upstream skins; ours has
  Theme.lua; `W.List` ignores the 6th `onDemand` arg), Seed.lua (upstream moved the seed into its own addon),
  the eager page building in `UI:Build` (`UI:Tab(name)` just returns `UI.tabs[name]`), the Options button
  (no Settings page), the Auctions page rows (no hover lines), no requery after a cancel.
- QuickBuy.lua is upstream's, but `Q:Mode()` always returns "popup" and `/axt quickbuy mode direct` is refused:
  upstream's direct mode starts a commodity purchase and confirms it from `COMMODITY_PRICE_UPDATED` in one
  press (invariant 2). Gear (`kind == "item"`): one press = one `PlaceBid` of the cheapest buyout <= cap.
  `A:Query` waits (1 s retries, up to 30) while `Q:Busy()`.
- Deals alerts stay off unless turned on: `dealsOn = settings.dealAlerts == true`, `rareOn = rareAlerts == true`.
- Bank close (Ledger.lua): ours still copies a pending change on BANKFRAME_CLOSED, and now also sets
  `bank.changed`, so the P&L check (`L:Check`) writes nothing off by that copy until the next bank visit.
- Suffix.lua: names are `names[itemID][suffix]`; ours keeps the item string as `names[itemID]["l" .. suffix]`
  -> `v.l` (Gear Upgrades).
- Not ported (and why): casino, slots, roulette, blackjack, goblin cards (not AH); guild sync, guild
  leaderboard, price-history sharing and the data-pack feed (guild/feed); languages and skins (English only, one
  look); the Settings page (AuctionX keeps its Options button; most of its switches are for parts not ported);
  Looking for Group filters (not AH); Waylaid Crates tab and crate auto turn-in (AuctionX has its own Crates
  page); the Quick search panel (it lives beside, and searches through, the game's AH window, which AuctionX
  keeps out of sight); the item tooltip block (removed 2026-12-06 at the user's request).
- **Never port: the Auctionator import** (upstream `Import.lua`, the Options "Price History" section with
  "Import Auctionator's history at login" and "Import from Auctionator now", `/axt import`,
  `settings.importAuctionator`, `db.lastImport`, `realm.importSeen`, the 8 s login hook). Removed 2026-12-07
  (3.20.19) at the user's request: they don't use Auctionator. On every upstream sync, drop the file and these
  hooks again. Price points it already added stay (source "Auctionator"; labels in Chart/Craft still read them).
  Not the same thing: Terminal/AXHistory.lua ("Added N price points ... from AuctionX's history"), which stays.

### Terminal upstream sync to 0.70.1 (2026-12-12)
Base = upstream v0.69.1, new = v0.70.1, same renames (and "AuctionXLooter" -> "AuctionX Looter"). Next base: v0.70.1.
- Chart: `H.Flow(it, from, to)` -> bought units, bought gold, newly listed units, listed gold in the window
  (skips imported daily points and points after a gap over 12 h; a dip that comes back isn't a sale or a
  listing). UI/Chart.lua `FLOW_H` box `tab.flow` under the stats (`setFlow`, `T:LayoutFlow`); `FitChart` takes
  `FLOW_H + 10` off the chart. Ours stats row keeps Sold Today / Sold Yesterday.
- Darkmoon: `DM.PRIZES` (10), `DM:Prizes()`, `DM:CheapestTickets(n, rows)` (exact knapsack: once-a-visit
  turn-ins 0/1, repeatable ones any count); UI dropdown "Tickets" (`D.tickets` turnins|prizes).
- Disenchant: `Disenchant/Tables.lua` (`FI.DisenchantData`: `loot`, `rules[quality][w|a]`, `items`,
  `maxClassicID` 25818; generated from the cMaNGOS classic-db, GPL). `D:ClassicTable` picks the table by item
  level for every item (WoW Forever's own too since 3.25.0; `items[id]` first), `w` only for item class 2 (weapons):
  shields and held-in-off-hand items use `a` (3.24.2; they were `w`, priced at 75% essence, and bought at a loss).
  Band key `"t<table>"`. `GREEN`/`SHARD_BY_LEVEL` (by required level) only when an item has no item level.
  `FOREVER_SWAP` (table 24 weapons: Greater Magic, not Greater Astral) and `FOREVER_QTY` (tables 11/31: 2-3
  Greater Eternal) correct classic rows Forever changed. With `settings.deSalvager` on, dust/essence amounts get
  `+D:SalvagerExtra()` (players' 0.5 counted as `SALVAGER_PRIOR` 20 of your own, blended with
  `db.deSalvagerExtra`); shards and Nexus don't.
  `D.IsMaterial(id)`; `FI_DISENCHANTED` fires with the item id (or nil).
- Looter: `Looter.lua` (`FI.Looter`, `db.looter[charKey]` session, settings `looter*`) + `UI/Looter.lua`
  (`FI.LooterUI`, overlay at `settings.looterPos`, Sell Greys on MerchantFrame, 12 per click; vendor only, no
  AH calls). `/axt looter` in Core.lua. No Settings page: the overlay's Opts button prints the commands.
  Books.lua fires `FI_TRADE_COMPLETE` for it. Tests stub `T.LooterUI` (the mock frames can't lay it out).
- Not ported: casino / slots jackpot / `/axt casino` anywhere, Goblin Market admins, Settings page rows.
- 3.23.0: new Browse page (Market > Browse, the default page; see the Browse section). Removed pages: Arbitrage, Deals (with Resets, the post-scan deals search and pop-ups), Timed Trades, Lab, Gear Upgrades, Vendor.
- 3.23.0: Chart page live: header price and Listed Now from the live listings, automatic reload every 5 s at
  the AH (`/axt chartlive`), every listing (more-results pages) in a scrolling Market Depth; sales counts no
  longer take cancels for sales (axparse `sold_between` cheapest-first + repost rule, old rows re-estimated).
- 3.23.0: faster at the AH on big auction houses: memoized outlier flags, faster history pack/unpack, sliced
  scan encoding, cached Craft Deals reagent use, AH close skips the full-scan re-read (see "Performance at the
  AH, big loads").
- 3.22.5: Skill Up undercounted crafts and leaned on yellow recipes: it priced each point at the bare mean
  1/p. Now picks with a one-sd risk margin and plans mean + 1 sd crafts per step.
- 3.22.4: Skill Up was empty at low skill (starter recipes read as learned at their yellow level), and the
  Professions book lost its rank bars under the freed window (see CraftWindow). Shop all buttons set the Cart and plan amounts instead of adding (see StockUp).
- 3.22.3: the Cart's est. cost stopped at the market cap, so units over market (which Buy all buys anyway, at up
  to 1.5x lowest) and units past a short or TSM-only ladder cost nothing, so it quoted far under the spend. Now it
  costs every unit left (see Ticks and cart).
- 3.22.2: Skill Up planned only with recipes whose product had a price and whose reagents were listed, so
  low Enchanting showed an empty plan. Now enchants (`SKILL_SPELLS`) count and crafted reagents are priced as
  their craft (see the Skill Up bullet in the pricing section).
- 3.24.7: random-suffix gear ("... of the Whale") showed "Nothing listed right now." on the Chart: `SendSearchQuery`
  with `MakeItemKey(id)` matches only the key without a suffix. Ladder.lua `sendSearch` (now `AX.SearchItem`)
  sends `SendSellSearchQuery` (key with itemLevel and itemSuffix 0: every suffix) for weapons and
  armor (`FI.Suffix.CanHave`) that aren't commodities. Auctions in a buy plan carry `link`, and the confirm box
  names the listing's suffix. The Watch scan and Cart follow in 3.24.8.
- 3.27.0: Item Flips page (`itemflips`). See its section.
- 3.26.0: Gear Flips page (`flips`). See its section.
- 3.25.1: closing the AH before the full scan arrived still started the 15 min countdown, so the next visits didn't
  scan (seen in a player's log: request, closed 1 s later, four visits without a scan). See the Full scans bullet.
  Also: the open timer (`OPEN_DELAY`) of a visit already closed no longer asks in the next one (`S.visit`), and a
  list that disappears as the AH closes mid-read (`lostList`) isn't saved as a finished scan.
- 3.25.0 (second disenchant audit, 2026-12-25; the user: "still very inaccurate"):
  - Salvager disenchants were counted twice: before 3.24.5 the buff wasn't recognised, so disenchants at a Salvager
    went into the normal rows with their boosted amounts, and the option then added `SALVAGER_EXTRA` on top. Now
    `D:Record(key, got, base)` counts which material came for every disenchant (`h`, `q`) but amounts only away from
    a Salvager (`qh`, `qq`); blend reads amounts from `qh`/`qq` only, so old records keep the table's amounts. At a
    Salvager (`base` = a normal disenchant's amounts from `startRecord`), each dust/essence's amount over `base`
    goes to `db.deSalvagerExtra {n, x}`. `|S` rows, `row.e`, `SALVAGER_MIN` and `D:SalvagerBoost` are gone (the
    measured boost multiplied every amount, shards too).
  - `PRIOR, QTY_PRIOR` 6/5 -> 30/20: three dusts in a row from a weapon used to drop its essence chance to 50%.
    `DE_CONTRADICT` (8): when the table's main result (50%+) never came in 8+ of your own, the table counts 0 for
    that row (how Forever's Greater Magic from ilvl 26-30 weapons showed up; that swap stays fixed in `FOREVER_SWAP`).
  - Forever's own items (IDs past `maxClassicID`) use the classic rules by item level, like the server; required
    level only as a fallback. Their learned rows move from `2-<lvl>-w/a` keys to `t<table>`.
  - Green gear of item level 61+: Greater Eternal Essence 2-3 (`FOREVER_QTY`), was 2 (Forever tables listed as observed).
  - `/axt salvager` and the Options toggle's tooltip show `D:SalvagerExtra()` and how many of yours are in it.
- 3.24.9: sold-out items and prices per suffix (the audit's open points).
  - `AX.latest[id]` can be `{ t, s = "", gone = true }`: none listed. Set by a complete empty search (`Record(..., none)`
    -> `AX.SoldOut`; commodities: `HasFullCommoditySearchResults`; items: `Whole(itemKey)`, for gear only our own
    `AX.SearchItem` within 30 s) and by a full scan without the item (`GoneSince`, skipped when the scan has under half
    of the previous one's items). Searches are saved in `house.gone[id] = time` (2 h) because scans keep the old ladder;
    any new listing clears it. While fresh (2 h) `AX.Current` returns `{}`, `AX.LowestOther` nil (TSM's older price
    doesn't stand in): crafts show the reagent as missing, Post from bags uses the usual price. The terminal's history
    is not touched by an empty search (only by full scans, `H.RecordGone`).
  - Suffixed gear in `AX.Post.items` is one entry per suffix: `key` "id:suffix" (else the id), `suffix`, `link`, `name`,
    `usual`. `P.ticked`, `inflight[].item` and `AX.PostCustom` go by `key`. `AX.SuffixPrice(id, suffix)`: lowest by someone
    else in the last whole search (`AX.suffixLive`) or the last full scan (`realm.sfx`), whichever is newer, within 2 h;
    else the suffix's usual (`Suffix:Value`, else its last `mkt`); else `BagPostPrice(id)`. The Chart's Sell pane shows
    one suffix at a time (`st.key`).
- 3.24.8 (full code audit), what was wrong:
  - Cart and Watch scan missed random-suffix gear like the Chart did. All three now use `AX.SearchItem` (Scan.lua).
    Cart plans carry `link`; `PlanName` names a suffixed listing in the steps and in the Buy all prompt.
  - Buy all still bought items taken out of the cart, or lowered, after Yes (`Unwanted`, state "dropped").
  - Post: one multisell asked for every copy of an item id even with different suffixes (`MultiCount`); Stop then
    Post all inside `POST_GAP` ran two timer chains (`P.run`, `BatchIn`).
  - Ledger: a mail whose arrival sat on a 10-minute edge could be recorded twice (`SLOT_EDGE`).
  - Auctions: a multisell was noted as one auction of n at one auction's price (`A:AddItemPost`).
  - Scanner: `auto.acc` kept its value between AH visits, so the automatic scan could ask before `OPEN_DELAY`; state
    "starting" outlived a closed AH (`S:Opened`, `S:Closed`).
  - Browse's star button couldn't turn favorites-only off; the Chart's wheel jumped a 15 min / 1 h range out to 3 h;
    Craft Deals set sort fields the table doesn't have.
  - axparse.py `sold_lua`: the first gap of the window could be written as hour -1, which the addon read as +1, moving
    that item's later hours by two. `run(keep_going)`: an unreadable SavedVariables file no longer stops the server;
    it is read again up to `MAX_READS` times, 5 s apart.
- 3.24.6: damaged gear (`C_Container.GetContainerItemDurability` cur < max) is refused by `IsSellItemValid`, and the
  Sell pane said "none in bags". `AX.BagItems` now returns a second value, `{ [itemID] = count }` of those, kept in
  `AX.Post.damaged`; the Sell pane shows "damaged" / "Repair it to sell it.", Post from bags' message line
  `PostTab.DamagedText` ("Repair to sell: names") when `P.msg` is empty. Chart.lua
  `bagEntry` rebuilds on `not P.built or P.stale` (an empty list made the open Sell pane rebuild itself forever).
- 3.24.5: the Salvager's aura is "Boosted Disenchanting" (standing near one); `D:AtSalvager()` matches it (and
  "salvag"). `SALVAGER_EXTRA` back to 0.5: players' ~1000-disenchant logs say it raises the top of each dust and
  essence range by 1 (1-2 -> 1-3, even), +0.5 on average; shards/Nexus unchanged. Used only with the option on.
- 3.24.4 (2026-12-21 audit from a player's real disenchants and two other Forever DE addons' logs):
  - Green WEAPONS of item level 26-30 give Greater MAGIC Essence on Forever, not Greater Astral (24 of 24
    disenchants; ~1/11 the price). `FOREVER_SWAP[24]` swaps it in the classic table; Forever greens of required
    level 21-25 (weapon) use `ESS.gmagic` too. These weapons were listed at ~2k profit each and lost ~2.3k each.
  - `PRIOR, QTY_PRIOR` 20/10 -> 6/5: your own disenchants outweigh the table after 6.
  - Recording: when a disenchant's item isn't seen (another addon's DE queue: 21 of 24 were missed), the gear
    counts at `UNIT_SPELLCAST_START` vs 0.5 s after success name it (`D.GearCounts`, `D.Gone`).
  - `D:AtSalvager()` matches any aura with "salvag" (any case). `SALVAGER_EXTRA` 0.5 -> 0: 23 essence drops at a
    Salvager averaged the normal 1.5; nothing is assumed until your own Salvager disenchants measure it.
  - Row `vendor` (sell price); tooltip "A vendor pays" (green when it's at least the DE value).
- 3.24.7: the header Reload button (3.24.3) is removed, with `S:Reload`, `S.force` and `FORCE_GIVE_UP`: the user
  found it useless (the server sends nothing new inside its 15 minutes anyway). Don't bring it back unless asked.
- 3.24.3: the first full scan after the AH opened went unanswered (the static Home page opens instantly, so the
  1 s auto start sent it before the AH took requests) and still started the 15 min timer, so prices stayed old.
  Now the auto start waits `S.OPEN_DELAY` (4) s and an unanswered replicate request is re-sent every
  `S.RESEND_EVERY` (20) s (`watchAnswer`) until `S.GIVE_UP` (180) s. New header **Reload** button (UI/Main.lua
  `UI.reloadButton`, `S:Reload()`): `S:Start(true, true)` ignores `CooldownLeft`, `S.force` keeps re-sending until
  `S.FORCE_GIVE_UP` (16 min); pressed while waiting it re-sends at once. The user's ask (2026-12-21, "disregard
  all cautions"). LIST log lines are skipped while processing (they flooded the 600-line log).
- 3.24.2: shields and held-in-off-hand gear disenchant as armor (75% dust), not weapons (75% essence): rows of
  off-hand scepters, orbs and shields all showed 5g / 77% Win and lost gold. Low Forever epics 3 shards; Salvager
  +0.5 dust/essence default. Cross-checked against another Forever disenchant calculator's tables (same
  brackets, chances and 5% cut).
- 3.24.2: Disenchanting page Refresh button (the user's ask: deals sell out fast). See the Disenchanting section.
- 3.23.1: the Disenchanting page still redrew and re-sorted itself over and over, so rows moved under the cursor
  and couldn't be clicked: each loaded item threw the whole search away, and the new search asked the game about
  every unloaded gear item again, whose answers threw it away again. Now loads never search again: a loaded
  `pendingIDs` item goes in `cache.loaded`, `T:AddLoaded()` values it alone (`DEShop:Row`) and appends it; one that
  fails or still won't load goes in `T.gaveUp` (not waited for again). Name loads redraw via `FI_ITEM_LOADED`
  (`T.nameWait`) without a search. Unasked redraws wait while the cursor is over the list (`T.deferred`,
  `whenFree`). Units/Total Profit now count only listings that still clear the Min margin (`S.Units`).
- 3.24.1: the Chart header icon (Chart.lua `buildCenter`, `tab.iconHit`, a Button over `tab.icon`) shows the
  game's item tooltip (`GameTooltip:SetItemByID(T.itemID)`, no AuctionX lines) on hover; shift-click links it.
- 3.24.0: new Home page (Market > Home, `home`), static, now the page the window opens on; opening the hidden window
  without naming a page always lands on it (see the Home section). Browse is no longer the default.
- 3.22.1: the Disenchanting page refreshed itself every second forever (rows kept re-sorting): its
  `GET_ITEM_INFO_RECEIVED` handler refreshed while any item was pending, and an item the game can't load
  answers every request with `success = false`, so each refresh asked again. Now `DEShop:Find` returns
  `pendingIDs` (3rd value) and the page refreshes only for a waited-for id that loaded (rows whose name is
  still loading are waited for too). Upgrades ignores `success = false`. `W.SortRows` and `Find` break ties
  by name, then id, so equal rows keep their order.

### Home (Terminal/UI/Home.lua, page `home`, `FI.HomeTab`, 3.24.0)
The page the terminal opens on (user's ask 2026-12-20: Browse as the default made every open slow, since it lists
every item). Static on purpose: logo (`FI.LOGO` on `LogoBG`), "AuctionX", `v<FI.version>`, and quick buttons
`T.LINKS` (Browse, Chart, Post from bags, Auctions, Crafts, Net Worth; three per row) that call `FI.UI:Show(page)`.
No data reads, `f.Refresh` is a no-op. `UI:Build` sets `UI.current = "home"`; `UI:Show(nil)` while the window is
hidden goes to `home` (so /axt, the minimap button and the AH opening never reload a heavy page left open last
time); `UI:Show(tab)` and `UI:Show()` on an open window behave as before. Keep it free of data work.

### Browse (Terminal/UI/Browse.lua, page `browse`, `FI.BrowseTab`, 3.23.0)
The default page from 3.23.0 until 3.24.0 (now Home; `/axt overview` still opens the Overview). Modelled on the game's own Browse Auctions window (user's ask 2026-12-18): category list
on the left, search box and a favorites star on top, a table of every item listed in the latest scan of the shown
market (`realm.items` with `qty > 0` and `min`). Columns: star, icon + Name, Level (required level from
`GetItemInfo`, blank until the item loads), Available (`qty`), Market (`mkt`), Price (`min`, green when under 80%
of Market). Sortable (`W.SortHeaders`, default Level ascending). Row click = `FI.UI:ShowItem(id)` (the Chart);
shift-click links. Read-only: it sends no AH request.
- `T:Data()` builds `{ all = rows, tree }` once per `realm.lastScan` + `FI.market` (cleared on `FI_SCAN_DONE`,
  `FI_DATA_MERGED`, `FI_MARKET_CHANGED`); `T:Filter()` applies category, favorites and search and sorts.
  Class/subclass/slot come from `GetItemInfoInstant` and are cached per id (`kinds`); level/quality per id
  once loaded (`levels`).
- Categories: keys `"c"`, `"c:s"`, `"c:s:INVTYPE_X"` (`T.Matches`), `nil` = All items, `"fav"` = Favorites.
  Classes in `T.CLASS_ORDER` (Weapons, Armor, Containers, Consumables, Trade Goods, Projectile, Quiver,
  Recipes, Reagent, Miscellaneous, Quest, Keys), subclasses by id, and under Armor kinds the slots (only when a
  kind has 2+; robes count as Chest). Open headings in `T.open` (not saved).
- Favorites = the terminal watchlist (`realm.watch`, `FI.Alerts`); the star calls `Watch/Unwatch(id, true)`
  (`quiet`: no chat line). So a star here shows on the Chart page's watchlist.

### Bank (Terminal/UI/Bank.lua, page `bank`, 2026-12-07)
AuctionX's own code. Sidebar Money > Bank, after Gold. Every character's bank, grouped by character.
- Data: the bank copies Ledger.lua saves on each bank open (`FI:Market("home").bank[who] = { t, items = {[id]=n},
  bound }`); characters from `FI.Portfolio:Characters()` (ones never seen at a bank get an empty group).
- `T:Data(who, which)` (`who` "*" = all, `which` = market key, default `FI.market`) -> `{ groups = { {who, t, bound,
  units, worth, rows} }, worth, units, stacks, unpriced, change, week, slow, slowUnits, seen, total }`. Row: `id, name,
  who, qty, each` (`FI:ValuePrice`, before the cut), `market` (`FI:Price`), `min, listed, c7, c24, sold`
  (`History.Stats`: `min`, `qty`, `c24`; `sold` = `T.SoldPerDay(id, st)` = `soldPerDay`, else `AX.GonePerDay`),
  `c7` = `T.UsualAt(it, now)` vs `T.UsualAt(it, now - 7d, T.WEEK_SPAN` 4`)` (median of daily average market prices over
  the span up to that time, `History.Bad` points left out; 3.20.1 used `Stats.c7`, one point vs one point, which swung
  100%+ on thin history), `days` = (listed + qty) / sold (yours sells behind what's listed now; 3.20.1 had qty / sold,
  "<1" on everything), `worth` = `FI.Portfolio.Worth(id, qty, which)`: the same valuation as Net Worth (never value bank
  items another way). Groups: richest first, unseen last.
- Cards: Bank value (sum of worth), Change in 7 days (sum of worth - worth / (1 + c7/100)), Sells within a week (worth x
  clamp((`WEEK` 7 x sold - listed) / qty, 0, 1)), Slow or not selling (worth where days > `SLOW_DAYS` 30 or no sales
  known). Heading rows' "bank seen ..." note sits right after the name, inside the name column (it ran over Qty in 3.20.1).
- `T:Rows(data, all)`: with all characters, a heading row per character (`row.group`; click = that character only),
  its items under it sorted by the picked column (`T.state`, default Total high first). Columns Qty, Value each,
  Market, 7 days, Sold/day, Days to sell (green <= 7, red > 30), Total. Item click = Chart, shift = link; tooltip has
  lowest listing, listed, 24 h / 7 d change and who else banks it. Redraws on `FI_BANK_CHANGED`, `FI_ITEM_LOADED`,
  `FI_SCAN_DONE`, `FI_DATA_MERGED`, `FI_MARKET_CHANGED` while shown. Nothing is computed while the page is hidden.

### Gear Flips (Terminal/GearFlips.lua + Terminal/UI/GearFlips.lua, page `flips`, 3.26.0)
AuctionX's own code. Thinly listed gear under its usual price, to buy and relist.
- `FI.GearFlips:Row(id, ctx)`: class 2/4, `1 <= qty <= MAX_LISTED` (3), in the latest scan, `H.Week(it, now, 7)` with
  `>= MIN_DAYS` (4) days, `min <= avg x NEAR` (1.05). `usual` = min(avg, median). More than 1 listed needs the scan's
  depth (`it.dt == it.seen`). `S.Plan(levels, usual, cut)` picks how many of the cheapest to buy: relist at `usual` or
  1c under the next one left; a dearer level only when it adds `MORE` (35%) of its cost. Profit under `MIN_PROFIT` (10s) = no row.
- `sold` = `H.SoldListed(it, now, 7)` (drops to none listed don't count: a cancel looks the same). `S.Chance(sold)`
  interpolates `S.CHANCE`; `S.Score` = expected profit less `POSTS` (3) deposits for unsold ones, the ranking (`score`).
- `S.IsBest`: score > 0, cost each `<= usual x BEST_PRICE` (0.65), `sold >= BEST_SOLD` (10), not `falling` (last 3 days'
  median under `FALLING` 0.85 of the days before), not `suffix` (`S.RandomSuffix`: known variants, a noted name longer than
  the base name, or a green whose `GetItemStats` has only armor/DPS).
- Why these numbers (8 days of one realm's scans + counted sales, 2026-12): price with 1 listed = price with 3+ (median
  ratio 1.00); another listing within 24 h in 77%; near the 7-day average with 1 listed 22% sold in 3 days at a loss after
  cut and deposits; the Best rule 61% (57 cases, tuned on the same data: recheck with more).
- Page (`FI.GearFlipsTab`): Show Best/All, Listed 1/Up to 3, Cost I can afford/Any (`settings.flip_view`, `flip_listed`,
  `flip_cost`). `T:Data()` caches per (lastScan, market); `S:FindAsync(done)` works it out in 6 ms slices (first look
  after login unpacks ~2,000 histories). No AH requests. Click = Chart, right-click = `FI:FindOnAH`, shift = link.
- `H.Week(it, now, days)` (History.lua): `{ avg, median, recent, before, days }` of the daily values.

### Item Flips (Terminal/ItemFlips.lua + Terminal/UI/ItemFlips.lua, page `itemflips`, 3.27.0)
AuctionX's own code. Commodities (not class 2/4, `FI.Ladder.IsCommodity`) well under their usual price, bought in up to
3 parts and sold when the price is back; plus what you hold of them. No AH requests.
- `S:Context(cap, parts, now)`: cap = most copper in one item, `part = cap / parts`. `S:Row(id, ctx)` needs the latest scan's
  depth, `S.Week` with `>= MIN_DAYS` (4) days and `ALL_SOLD` (5) sold a day. `S.Take(levels, limit, most, gold)` = the cheapest
  units at or under `upTo` = usual x `BEST_PRICE` (0.70), or x `ALL_PRICE` (0.85) when none is that cheap, at most a day's sales and one part's
  gold. Profit at the usual price under `MIN_PROFIT` (10s) = no row. Depth keeps the scan's lowest levels only, so `buy` can be low.
- `S.Week(it, now)`: `{ usual, recent, before, days }`, each scan weighted by the time until the next (max a day). Not `H.Week`:
  its per-day averages count a few hours of today as a day, so every fresh dip looked like a falling price.
- `S.PerDay` = `AX.Sold(id).perDay`, else `H.SoldListed / 7`. `S.Stock` = listed now / mean listed of the last 7 days' scans.
- `S.IsBest`: each <= 70% of usual, 20+ sold a day, last 3 days' median >= 0.9 x the days before, stock <= 1.2, 3 days of 24 h
  deposits (0.6 x vendor price) <= 10% of usual. Vendor price not loaded: deposit = inf, `loading`, redone when the item loads.
- Holding: `S:Note(rows, ctx)` (after each search) saves Best rows in `realm.itemFlips[id] = { t, last, u }` (first shown, last shown
  while none held, usual price; `u` is frozen while held). `S:Holding(ctx)`: this character's ledger `buy`/`got` entries from the first
  one within a day of being shown, held = the newest ledger lots up to that many (crafted lots skipped). Forgotten when sold out or 7 days
  unbought. Purchases only count once their mail is read.
- `S:HoldRow` action: Sell when the lowest price >= 0.95 x `u`, or 5 days after the first buy (sell at the lowest price); Buy more when
  parts are left, the price is 10%+ under the last buy and 12 h passed; else Hold. parts = round(spent / part).
- Why these numbers: `tools/item_flip_backtest.py <checkout with data/auctionx.db> <out folder>` (read-only; 24 days of hourly ladders, 2026-12,
  two halves, 3-day hold): no filter at 80% -32% / -21%; the Best rule at 80% +14% / +10%, at 70% +38% / +29%; when the price fell further,
  3 parts 56% / 72% against one lump 30% / 33% (5 days). Rules picked on the same data and unsold units valued near market: recheck with more.
- Page (`FI.ItemFlipsTab`): Show, Max per item, Buy in = `settings.itemflip_view`, `itemflip_gold` (gold), `itemflip_parts`.

### Disenchanting (Terminal/DEShop.lua + Terminal/UI/Disenchanting.lua, page `disenchanting`, 3.16.0)
AuctionX's own code. Sidebar Buy & Sell > Disenchanting (24th sidebar entry). Gear in the latest scan listed under
its expected disenchant value, best expected profit first.
- `FI.DEShop:Find(now, skip)` -> rows, pending, pendingIDs: `S:Row(id, ctx)` (ctx = `S:Context(now)`: realm, cut,
  `since`, skill) for every `realm.items[id]`; a row needs `min > 0` and `seen >= realm.lastScan - SCAN_SLACK` (3600),
  class 2/4, `FI.Disenchant:Band(id)` (not loaded = `known` false -> pending unless in `skip`). `S.Value(id)` =
  `FI.Disenchant:Value(id, MAT_AGE` 7 days`)` parts, a part with no own price takes `FI.TSM:Price(id)` (`part.tsm`);
  value = sum chance x qty x price. `worth = value x (1 - FI:CutRate())`; listings = `it.d` when `it.dt == it.seen`
  (else `{min, 1}`, `qtyKnown` false); `levels` = price, qty pairs with `worth - p >= MIN_PROFIT` (10c).
  `S.Units(levels, worth, minMargin)` = units and profit over the levels with `(worth - p) / p >= minMargin` (the
  page passes its Min margin). Row fields: `quality, level` (required), `ilvl, price, value, worth, perItem, margin`
  (%), `units, profit, levels, win, parts, pace/mats` (`DE:ItemsPerDay`), `oldest`, `blocked`. Suffix-agnostic.
- `S.WinChance(parts, price, cut)`: sum of chances of results whose `qty x price x (1 - cut) > price` (one disenchant).
- `S.EnchantingSkill()`: rank from `GetProfessions`/`GetProfessionInfo`, else the skill lines (name of spell 7411 or
  "Enchanting"); nil = no Enchanting. WoW Forever needs no Enchanting skill level to disenchant (wow-professions
  Forever guide), so nothing is filtered by skill; `S.Blocked(ilvl, skill)` = some `deSkillBlock[level]` with
  `ilvl >= level` and `skill <= ` the skill then (Lvl shown red, tooltip note).
- Page (`FI.DisenchantingTab`): Quality dropdown (Greens default / Greens + Blues / All, `settings.deQuality`), Min
  margin (Any / 10% default / 25% / 50%, `settings.deMargin`), your Enchanting line, search; columns Item, Lvl, Buy at,
  DE Value (after cut), Profit Each, Win, Margin, Units (orange when > 2 days of the mats' sales), Total Profit,
  Mats/Day. Click = `FI:FindOnAH`, right-click = Chart page (buy from its ladder), shift = link. Tooltip:
  each result (chance x amount, price, TSM/converted), win chance, pace, required/item level, stale-price warning.
  `T:Data(reopen)` caches Find per (lastScan, market, learned count); searches again on a key change, or when
  reopened/filtered 60 s after the last search. `T:Refresh(force, reopen)`: forced by OnShow, filters, sort, search;
  unforced redraws (`FI_SCAN_DONE`, `FI_DATA_MERGED`, `FI_MARKET_CHANGED`, `FI_DISENCHANT_LEARNED`,
  `SKILL_LINES_CHANGED`, loads) wait while `T.list:IsMouseOver()`. `GET_ITEM_INFO_RECEIVED` for a `pendingIDs` id ->
  `cache.loaded` (or `T.gaveUp` on `success = false`) and a 2 s debounced redraw that runs `T:AddLoaded()`; never a
  new Find. `FI_ITEM_LOADED` for a `T.nameWait` id redraws names.
- Refresh button (3.24.2, `T:CheckLive()`): one click = ONE `C_AuctionHouse.SearchForItemKeys(keys, price sort)` for
  the top `T.LIVE_MAX` (100) shown rows (`MakeItemKey(id)`); button shows "Checking..." and is disabled until
  `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` (or `LIVE_WAIT` 10 s / AH closed). `T.ReadBrowse()` -> id -> {min, qty}
  from `GetBrowseResults()` (+ `HasFullBrowseResults`). `T:TakeLive(ids, found, full)` stores `T.seen[id]`
  (per lastScan + market; an asked id missing from a full answer that has any asked id = sold out) and runs
  `DEShop.ApplyLive(row, min, qty, cut)`: drops ladder levels under the live min, puts min first, caps units at
  qty, recomputes price/perItem/margin/units/profit/win; false (row dropped) when sold out or under
  `MIN_PROFIT`. `T:ApplySeen()` re-applies `T.seen` after every new Find and to items added by `AddLoaded`, so
  sold rows don't come back until the next scan. Away from the AH it only searches the saved data again. Footer
  adds "refreshed <ago>". No history is written (a browse answer has no depth).
- Deals' "Disenchant" type stays as it was (stricter: 10% margin, mats priced in the last day, capped by mat sales).

## 7. Slash commands (`/ax`, `/auctionx`) - UI.lua

The terminal has its own: `/axt` (Terminal/Core.lua, `/axt help` lists them) and `/axt2` (Crafting tab).

`` (or `crafts`, `c`) terminal on the last AuctionX page (or close it); `scan` full scan; `watchscan`; `post` Post from bags
page; `buy` Buy all step; `cart` open Cart page;
`import` plan box; `watch [add|del|remove <link|id> | clear | recipes]` (no arg lists); `prices` (or `tsm`)
price-source status + TSM tip. Unknown -> help line.

Plan string: `AX1;B:<id>:<maxUnit>:<qty>;S:<id>:<postUnit>:<qty>;W:<id>` (whitespace ignored). Adds a tooltip
line.

## 8. Tabs (`AX.PANELS` registry)

Each panel def: `{key, label, create(parent, top) -> frame, refresh(frame), onShow?}`; frame may set
`Scroll(delta)`. Order from `AX.TAB_ORDER` in Crafts.lua:
`crafts, raid, crates, writs, skillup, favorites, gold, inventory, cart, deals` (`deals` = Craft Deals; Vendor and
Timed Trades removed in 3.23.0). Pages without the profession selector are listed in Crafts.lua `NO_PROF`.

## 9. Off-game tools

- **axparse.py** (stdlib only): `load_sv` (Lua table parser), `ingest` (never deletes; summary never
  overwrites detail; chars replaced only by newer `t`), SQLite schema `items, scans, scan_ladders,
  scan_stats (zlib blobs), daily, latest, tsm_snaps, tsm_log, chars, plan, vendor, hourly`;
  `hourly` (3.13.0): one row per house per UTC hour: average `scans.auctions` and a zlib blob
  `{item: "price qty"}` (price = `market_price(ladder)`, port of H.MarketPrice, averaged over the hour's
  detailed `api`/`full` scans), rebuilt by `_rebuild_hourly` from `_store_scan`, backfilled at `connect`
  when empty, kept `TIMED_KEEP` (8 d, pruned in `prune_api`). `timed_points` sends the last `TIMED_DAYS` (7)
  of items with >= 12 hours, >= 5 units on average and an hour-of-day swing >= 12%, the top 1000 by swing x
  units; `timed_lua` writes them as `AuctionX_History.timed`; `export` ->
  `data/latest.json` (per house: items with ladders, gone_per_day, tsm; `crafts` ranking with the same
  maths and source order: own usual/gone first, TSM only where missing); `write_history` -> `AuctionX_History` addon (every scan 7 d, daily to 60 d, weekly to 1 y);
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
  `store_api` = detailed scan `kind='api'`, `source='Blizzard API'`, updates `latest`.
  **Sales:** `api_auctions(rows)` -> `{auction id: "item,qty,time_left,unit,commodity"}` (3.23.0 added unit
  price and commodity = has `unit_price`); `record_sales` compares it with the house's previous snapshot
  (`api_last` table) when <= `SALES_GAP` (6 h) apart and that snapshot has prices: `sold_between` = qty drop of
  an auction still listed + the whole qty of one gone, unless the gap reaches its band's minimum time left
  (`TIME_LEFT_MIN`: SHORT 0, MEDIUM 30 min, LONG 2 h, VERY_LONG 12 h -> may have expired, not counted), and
  (3.23.0, commodities) unless a cheaper auction from the earlier snapshot is still listed (cheapest first:
  it was cancelled; with none left, only the cheapest gone price counts) or a new auction of the same qty at the
  same or a lower price replaces it (repost) -> one `sales` row (house, t, dt, exact=1, blob {item: units}).
  Before 3.23.0 every cancel counted (Major Healing Potion ~2,100/day on one realm vs TSM's ~600/day for the
  whole region). `connect` with `PRAGMA user_version` < 1 deletes all `sales` rows once (then sets 1);
  `backfill_sales` (each `run`) fills API scan pairs of the last `SALES_DAYS` with no row from tier drops
  (`bought_units`: drops at tiers <= the cheapest earlier tier still listed, all gone -> cheapest tier only;
  exact=0) and prunes rows past `API_KEEP`.
  `sold_lua` -> `AuctionX_History.sold`. `prune_api` deletes
  `kind='api'` scans, ladders, stats and `latest` rows older than `API_KEEP` (30 d, Blizzard's terms) and
  rebuilds their `daily` days. `history_points` folds 'api' scans in the per-scan week into one point per
  `HIST_SLOT` (6 h), at the slot's middle but never after its newest snapshot. `prune_api` also runs
  `prune_future`: scans dated over `FUTURE_SLACK` (3600 s) past now are deleted (and `history_points` skips
  them). `gone_per_day` still uses `kind='full'` only.
  `import_history(db, sv)` (run by `run` for each `history_files(sv_dir)` match next to an ingested
  `AuctionX.lua`, once per file change; read-only): another addon's market history, found by shape:
  SavedVariables whose head has `["realms"]` and `["indexVersion"]`, `realms[market].items[id].h` (stride 4:
  t, market price, qty, sold) + `AddOns/*/Data.lua` packs `{market, base, items="d,price,qty;..."}` (base 36,
  t = min(pack.t, (base+d)*slot + slot/2), slot = `pack.slot` or 86400: format 2 packs count base and d in
  6-hour slots; reading them as days put points in the 22nd century) for the same markets. Market -> house by faction (`_import_house`, only if
  exactly one house). Stored as summary scans `kind='import'` (pack days: `kind='api'`, they are Blizzard data), `source='other addon'`, ladder
  `S<mkt>:<qty>:<mkt>:1`, never written to `latest` (`_store_scan(latest=False)`); an item-day already
  covered by a non-import scan is skipped. They feed `daily`, `history_points`/`AuctionX_History` and the
  7-day usual in `export`. Its "market price" = average of the cheapest 15 %, slightly above our min.
- **AuctionX Data pack** (3.20.26): `pack_lua`/`write_pack(db, folder)` (`--pack FOLDER`, read-only db,
  then exit) -> `FOLDER/AuctionX_Data/{AuctionX_Data.toc, Data.lua}` + `AuctionX_Data-<ver>.zip`, ver =
  `pack_version` = UTC `YYYY.MM.DD.HHMM`. Same text as `history_lua(name=PACK_ADDON, houses=PACK_HOUSES)`
  (`Alliance-18` only), `history_points(recent=PACK_RECENT 7 d, daily=PACK_DAYS 30 d, weekly=0, slot_all=True)`:
  every scan kind in `HIST_SLOT` (6 h) points at the slot START (no scan times leak, never after a later scan),
  then daily points; `timed`/`sold` filtered to the house. `PACK_MAX` 5 MB: drops recent days until it fits
  (~5 MB / 1.5 MB zipped, 7.3k items, Dec 2026). No chars/gold/PCs. **tools/publish-data.ps1** (`-Install`
  registers task "AuctionX Data publish" 6 AM + 6 PM on the database PC, `-Remove`; log `data/publish.log`):
  `--pack` into %TEMP%, uploads the zip to the rolling GitHub pre-release `data-pack` (`--latest=false`, older
  zips deleted; `tools/update.ps1` uses /releases/latest so it never sees it), then `gh workflow run
  data-pack.yml -f version=<ver>`: `.github/workflows/data-pack.yml` downloads the zip and runs
  `curseforge_upload.sh <zip> <ver> <pack toc> "AuctionX Data <ver>"` to project `vars.CF_DATA_PROJECT_ID`
  (skipped while unset). `curseforge_upload.sh` args 3/4 (toc, display name) and env `NOTES` are optional.
- **tools/install-sync.ps1** (`-Role Server|Client`, `-Server` required for Client, `-Remove`) registers the "AuctionX Sync" logon task;
  **axsync-client.ps1** (`-Server` mandatory, `-Wow`, `-Once`) uploads `AuctionX.lua` after each save, downloads History when newer, 15 s poll.
- **tools/update.ps1**: installs the latest GitHub release if newer (skips a junctioned dev install).
- **app/** (Go, WebView2): reads SavedVariables, Recipes/Sources.lua, TSM AppData, BootyBay Broker
  exports; `-serve :8765`, `-wow <path>`; rereads every 5 s. Ports the maths to `web/app.js` (its tab
  names are older: Restock, Shopping, History, Finds, Plan). **Only update it for data-format changes**,
  plus the `RAID` list copy. Not for addon UI changes.
- Generators: `gen_recipes.py` (wago.tools DB2, product `wowf`; delete `tools/db2cache` after a patch or a
  hotfix push). The DB2 CSV is the shipped build only, so `hotfixed("SpellReagents")` also pulls that build's
  SpellReagents hotfixes from the wago.tools hotfixes listing (Inertia `data-page` JSON, cached as
  `db2cache/SpellReagents.hotfixes.json`), keeps region 91 / enUS and applies them in push order (status 1
  replace, 2 delete). Only SpellReagents gets hotfixes (other tables would take thousands of pages).
  3.21.0 picked up the Forever crafting-cost hotfixes (190 recipes, mostly BS/LW/Tailoring/Enchanting).
  Enchants that create no item are not in `AX.RECIPES`; they go in `AX.SKILL_SPELLS` (only Skill Up reads
  it). 3.22.2 added that block by hand-splicing the generator's output, so the existing recipe lines kept
  their 3.21.0 data; a full regeneration also refreshes those.
  `gen_sources.py` (needs `tools/forever_lists.json` + `forever_crawl.json` from `forever_collect.js` run in
  a browser on wowhead.com/forever), `gen_items.py` -> `app/web/items.json`, `gen_icon.py`.

## 10. Tests and CI

- `python tests/run_lua_tests.py` (needs `pip install lupa`): loads every addon file listed in the .toc
  into a mocked WoW API (`tests/test_addon.lua`: AH mock, timers, frames) and asserts maths + that every
  tab draws. Add a section per feature; tests reach internals via exported tables (`AX.crateOpen`,
  `AX.skillOpen`, `AX.raidOpen`, `AX.rawOpen`, `AX.writOpen`, `AX.cartBuy`, `AX.chartPages`, `AX.candleWin`).
- `python tests/test_parser.py`.
- `python tools/perf_bench.py <path to SavedVariables/AuctionX.lua> [realm] [--sample=...]`: cost away from the AH and at
  it (see section 2, "Performance away from the AH" and "Performance at the AH, big loads"). Never commit the
  SavedVariables file.
- `stylua --check .` and `luacheck .` locally if available.

## 11. Release flow

Feature branch -> PR into `integration` (protected, strict up-to-date, checks lint/format/test/app) ->
PR `integration` -> `main`. Bumping `## Version:` in `AuctionX/AuctionX.toc` and merging to main makes
`release.yml` tag `v<version>` and publish `AuctionX-<version>.zip` (the `AuctionX/` folder) and
`AuctionX.exe`, then `tools/curseforge_upload.sh` uploads the same zip to CurseForge project 1846332
("AuctionX Forever") with the `CF_API_KEY` Actions secret (skipped when the secret is missing). Game versions:
every "WoW Forever" CurseForge version (type id 88568) whose name matches an `## Interface:` number
(16001 -> 1.60.1), else the newest Forever version; changelog = the GitHub release notes. CurseForge's own
"Automatic Packaging" must stay off, or each release is uploaded twice. Docs-only changes don't bump the version. Several feature PRs: merge them into one branch
and open a single PR to integration (faster with strict protection).

## 12. Where to change what

| Want to change | Go to |
|---|---|
| Pacing / throttle numbers | Scan.lua top constants; Cart.lua `SEARCH_GAP`, `WAIT_*`, `MAX_FAILS`; Post.lua `POST_WAIT`, `POST_GAP`, `POST_LOST` |
| Profit maths (cut, deposit, spike, signal) | Crafts.lua top constants, `PriceRecipe`, `Signal`; mirror in axparse.py `craft_ranking` and app/web/app.js |
| Usual / current price sources | Crafts.lua `Usual`, `GonePerDay`, `Mins`, `Sync`, `Current`, `TSM`, `FRESH` |
| TSM install tip | Core.lua `AX.TSMTip`, `AX.ShowTSMTip`, `AX.TSM_URL`; Crafts.lua `AX.PriceSources`, `TSM_PROBE` |
| Crafts columns | Crafts.lua `COLS` + `DrawRow` (cell indices are positional) |
| A new tab | new file registering `AX.PANELS`, add to `.toc`, add key to `TAB_ORDER` and `UI.GROUPS` (Terminal/UI/Main.lua), `NO_PROF` if no profession selector; the sidebar scrolls, so no height check |
| Raid list | Panels.lua `RAID` (and app/web/app.js copy) |
| Crate / writ data | Crates.lua `CRATES`, `CRATE_TIERS`; Writs.lua `WRITS`, `WRIT_TIERS` |
| Recipe or source data | regenerate with tools/gen_recipes.py / gen_sources.py, never hand-edit |
| Vendor seed prices | Crafts.lua `VENDOR_SEED` (+ axparse.py `VENDOR_SEED`) |
| Tooltip lines | UI.lua `AddTooltip` |
| Slash commands | UI.lua `SlashCmdList.AUCTIONX` (+ help string) |
| Post price / durations | Post.lua `AX.PostAt`, `DURATIONS` |
| Cart max price / buy rules | Cart.lua `CartMax`, `CartPlanCommodity`, `CartPlanItem` |
| History retention | Core.lua `KEEP`, `RECENT`, `DETAIL`, `BUCKET`, `MAX_DETAILED_FULL`; Ledger.lua `KEEP` |
| Saved settings | `AX.db.settings.<key>`; document new keys in section 4 |
| Item Flips rules / columns | Terminal/ItemFlips.lua (constants at the top, `S.IsBest`, `S:HoldRow`), Terminal/UI/ItemFlips.lua (`BUY_COLS`, `HOLD_COLS`) |
| Gear Flips rules / columns | Terminal/GearFlips.lua (constants at the top, `S.CHANCE`, `S.IsBest`), Terminal/UI/GearFlips.lua (`COLS`, `VIEWS`) |
| Disenchanting page filters / columns / win chance | Terminal/DEShop.lua (`MAT_AGE`, `SCAN_SLACK`, `MIN_PROFIT`, `WinChance`), Terminal/UI/Disenchanting.lua (`COLS`, `QUALITIES`, `MARGINS`); DE odds in Terminal/Disenchant/Tables.lua (every item, by item level), Terminal/Disenchant.lua `FOREVER_SWAP`/`FOREVER_QTY` (Forever's changes), `PRIOR`/`QTY_PRIOR`/`DE_CONTRADICT` (own disenchants), `SALVAGER_EXTRA`/`SALVAGER_PRIOR`; `GREEN`/`SHARD_BY_LEVEL` only without an item level |
| Window colors | Crafts.lua "palette" block (terminal colors) |

## 13. Known gaps / quirks

- Disenchanting page: odds are the Forever table's averages (refined by your own disenchants); "no skill needed on
  Forever" is from one guide, so a "not high enough" error is learned instead of assumed.

- Addon text still says "Claude" in the import box title and a Core.lua comment.
- README predates the Writs tab in its tab list.
