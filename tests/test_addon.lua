-- Runs the addon against a mocked WoW API. Run: python tests/run_lua_tests.py
-- (needs `pip install lupa`). ADDON_DIR is set by the runner.

local now = 1795400000
function time(t)
  if t then
    return os.time(t)
  end
  return now
end
date = os.date
local function advance(s)
  now = now + s
end
function debugprofilestop()
  return 0
end
function GetTime()
  return now
end
function wipe(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end
function hooksecurefunc() end
function UnitFactionGroup()
  return "Alliance"
end
function UnitName()
  return "Tester"
end
function GetRealmName()
  return "Forever"
end
function UnitClass()
  return "Warrior", "WARRIOR"
end
function UnitLevel()
  return 30
end
function GetMoney()
  return 320000
end
C_GameRules = {
  GetCurrentGameModeRecordID = function()
    return 18
  end,
}
Enum = { AuctionHouseSortOrder = { Price = 0 }, AuctionStatus = { Sold = 1 }, BagIndex = { Backpack = 0, Bag_1 = 1, Bank = -1 } }
DEFAULT_CHAT_FRAME = {
  AddMessage = function(_, m)
    print("  chat: " .. m)
  end,
}
SlashCmdList = {}
UISpecialFrames = {}
tinsert = table.insert
GameTooltip = {
  HookScript = function() end,
  IsOwned = function(self, owner)
    return self.owner == owner
  end,
}

local timers = {}
-- timers run instantly, except long ones (timeouts), which only run on runTimers(true)
C_Timer = {
  After = function(delay, fn)
    timers[#timers + 1] = { delay, fn }
  end,
}
local function runTimers(all)
  for _ = 1, 1000 do
    local idx
    for i, t in ipairs(timers) do
      if all or t[1] < 5 then
        idx = i
        break
      end
    end
    if not idx then
      return
    end
    local t = table.remove(timers, idx)
    if not all then
      now = now + t[1]
    end
    t[2]()
  end
end

function CreateFont()
  return setmetatable({}, {
    __index = function()
      return function() end
    end,
  })
end

local frames = {}
local fire
local frameMeta
local function mock()
  return setmetatable({}, frameMeta)
end
frameMeta = {
  __index = function()
    return function()
      return mock()
    end
  end,
}
-- like the game: only frames made with BackdropTemplate have the backdrop methods
BackdropTemplateMixin = {
  SetBackdrop = function() end,
  SetBackdropColor = function() end,
  SetBackdropBorderColor = function() end,
  OnBackdropSizeChanged = function() end,
}
function Mixin(o, ...)
  for _, m in ipairs({ ... }) do
    for k, v in pairs(m) do
      o[k] = v
    end
  end
  return o
end
function CreateFrame(_, _, _, template)
  local f = setmetatable({ events = {}, scripts = {} }, frameMeta)
  if not (template and template:find("Backdrop")) then
    f.SetBackdrop, f.SetBackdropColor, f.SetBackdropBorderColor = false, false, false
  end
  f.IsShown = function()
    return MOCK_SHOWN or false
  end
  f.RegisterEvent = function(self, e)
    self.events[e] = true
  end
  f.GetFrameLevel = function()
    return 1
  end
  f.SetScript = function(self, k, fn)
    self.scripts[k] = fn
  end
  frames[#frames + 1] = f
  return f
end
fire = function(event, ...)
  for _, f in ipairs(frames) do
    if f.events[event] and f.scripts.OnEvent then
      f.scripts.OnEvent(f, event, ...)
    end
  end
end

-- auction house mock
local replicate, calls = {}, {}
local commodity = {}
C_AuctionHouse = {
  IsThrottledMessageSystemReady = function()
    return true
  end,
  ReplicateItems = function()
    calls.replicate = (calls.replicate or 0) + 1
  end,
  QueryOwnedAuctions = function()
    calls.owned = (calls.owned or 0) + 1
  end,
  GetNumReplicateItems = function()
    return #replicate
  end,
  GetReplicateItemInfo = function(i)
    local a = replicate[i + 1]
    return a.name, nil, a.count, 1, nil, nil, nil, nil, nil, a.buyout, nil, nil, nil, nil, nil, nil, a.id
  end,
  MakeItemKey = function(id)
    return { itemID = id }
  end,
  SendSearchQuery = function(key)
    calls.search = key.itemID
  end,
  GetNumCommoditySearchResults = function(id)
    return #(commodity[id] or {})
  end,
  GetCommoditySearchResultInfo = function(id, i)
    return commodity[id][i]
  end,
  HasFullCommoditySearchResults = function()
    return true
  end,
  GetOwnedAuctions = function()
    return {
      {
        itemKey = { itemID = 2771 },
        itemLink = "|Hitem:2771|h[Tin Ore]|h",
        quantity = 20,
        buyoutAmount = 118,
        timeLeftSeconds = 3600,
        status = 0,
      },
    }
  end,
}
C_Item = {
  GetItemNameByID = function(id)
    return id == 4479 and "Burning Charm" or nil
  end,
  RequestLoadItemDataByID = function(id)
    C_Timer.After(0, function()
      fire("ITEM_DATA_LOAD_RESULT", id, true)
    end)
  end,
  GetItemCount = function()
    return 0
  end,
}
C_Container = {
  GetContainerNumSlots = function(bag)
    return bag == 0 and 1 or 0
  end,
  GetContainerItemInfo = function()
    return { itemID = 2771, stackCount = 20, hyperlink = "|Hitem:2771|h[Tin Ore]|h" }
  end,
}

local AX = {}
for _, file in ipairs({
  "Core.lua",
  "Backfill.lua",
  "Scan.lua",
  "Character.lua",
  "UI.lua",
  "Recipes.lua",
  "Sources.lua",
  "Crafts.lua",
  "Ledger.lua",
  "Panels.lua",
  "Crates.lua",
  "Writs.lua",
  "Cart.lua",
  "Post.lua",
}) do
  local chunk = assert(loadfile(ADDON_DIR .. "/" .. file))
  chunk("AuctionX", AX)
end

local function eq(a, b, what)
  if a ~= b then
    error(("%s: expected %s, got %s"):format(what, tostring(b), tostring(a)), 2)
  end
end

fire("ADDON_LOADED", "AuctionX")
fire("PLAYER_ENTERING_WORLD")
runTimers()
eq(AX.HouseKey(), "Alliance-18", "house key")
eq(AuctionXDB.chars["Tester"].bags[2771], 20, "bag count")
eq(AuctionXDB.chars["Tester"].gold, 320000, "gold")
eq(AuctionXDB.goldLog[date("%Y-%m-%d")], 320000, "account gold logged for today")

-- Ladder maths on the handoff's Tin Ore ladder (2026-11-17, 962 units, 18 tiers)
local TIN_ORE = {
  { 119, 95 },
  { 120, 163 },
  { 124, 31 },
  { 125, 9 },
  { 133, 11 },
  { 134, 190 },
  { 142, 176 },
  { 143, 2 },
  { 144, 4 },
  { 155, 1 },
  { 160, 157 },
  { 170, 21 },
  { 189, 59 },
  { 198, 2 },
  { 199, 8 },
  { 207, 23 },
  { 208, 5 },
  { 500, 5 },
}
local tiers = {}
for _, t in ipairs(TIN_ORE) do
  tiers[t[1]] = t[2]
end
local s = AX.Encode(tiers)
local mn, qty, med, n = AX.Stats(s)
eq(mn, 119, "min")
eq(qty, 962, "qty")
eq(n, 18, "tiers")
eq(med, 134, "median")
local q, cost, nextAsk = AX.BuyUpTo(s, 125)
eq(q, 298, "buy-up-to qty")
eq(cost, 35834, "buy-up-to cost")
eq(nextAsk, 133, "next ask")
eq(AX.PostPrice(s), 118, "post price")
eq(AX.PostPrice("100:1,150:50"), 149, "skip tiny low tier")
eq(AX.Stats(AX.Summarize(s)), 119, "summary min")
eq(AX.Encode({ [5] = 3 }, { [5] = 2 }), "5:3:2", "own units")
eq(AX.Decode("5:3:2")[1][3], 2, "decode own")

-- Full scan by us, then the throttle (ours, and AuctionMaster's) blocks the next
fire("AUCTION_HOUSE_SHOW")
replicate = {
  { id = 2771, name = "Tin Ore", count = 20, buyout = 2380 }, -- 119 each
  { id = 2771, name = "Tin Ore", count = 5, buyout = 595 },
  { id = 2771, name = "Tin Ore", count = 10, buyout = 1200 },
  { id = 3576, name = "Tin Bar", count = 1, buyout = 115 },
  { id = 9999, name = "No buyout", count = 1, buyout = 0 },
  { id = 4479, count = 4, buyout = 2040 },
}
AX.StartFullScan()
runTimers()
eq(calls.replicate, 1, "replicate sent")
fire("REPLICATE_ITEM_LIST_UPDATE")
fire("REPLICATE_ITEM_LIST_UPDATE") -- repeat event is ignored
runTimers()
local house = AuctionXDB.houses["Alliance-18"]
eq(#house.scans, 1, "one full scan stored")
eq(house.scans[1].items[2771], "119:25,120:10", "replicate ladder")
eq(house.scans[1].items[9999], nil, "no-buyout auction skipped")
eq(AuctionXDB.items[3576].n, "Tin Bar", "name cached")
eq(house.scans[1].by, "AuctionX", "our own scan")
eq(AuctionXDB.items[4479].n, "Burning Charm", "missing name loaded")
runTimers(true) -- the answer timeout must not touch a scan that was answered
AX.StartFullScan()
eq(calls.replicate, 1, "throttled by our own stamp")
advance(16 * 60)
AuctionMasterDB = { global = { scan = { data = { lastScan = now - 60 } } } }
AX.StartFullScan()
eq(calls.replicate, 1, "throttled by AuctionMaster's stamp")
AuctionMasterDB = nil
-- 3.25.1: closed before the answer: not a scan, and no countdown
AX.StartFullScan()
eq(calls.replicate, 2, "asked")
fire("AUCTION_HOUSE_CLOSED")
eq(AX.FullScanWait(), 0, "closed before the answer: no countdown")
eq(#house.scans, 1, "and no scan stored")
fire("AUCTION_HOUSE_SHOW")
runTimers(true)
eq(AX.FullScanWait(), 0, "the closed visit's timeout changes nothing")
-- another addon's scan is captured for free
fire("REPLICATE_ITEM_LIST_UPDATE")
runTimers()
eq(#house.scans, 2, "captured other addon's scan")
eq(house.scans[2].by, "other addon", "marked as other addon")

-- passive commodity results go to the hourly browse record
commodity[2771] =
  { { unitPrice = 119, quantity = 95 }, { unitPrice = 119, quantity = 5, numOwnerItems = 5 }, { unitPrice = 120, quantity = 163 } }
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
eq(AX.latest[2771].s, "119:100:5,120:163", "browse ladder with own units")
eq(house.scans[#house.scans].kind, "browse", "browse record")

-- watch scan
AuctionXDB.watch[2771] = true
AuctionXDB.settings.watchRecipes = false
AX.StartWatchScan()
runTimers()
eq(calls.search, 2771, "watch search sent")
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
eq(AX.IsWatchRunning(), false, "watch finished")
eq(house.scans[#house.scans].kind, "watch", "watch record stored")

-- pacing: searches at least 2 s apart; a dropped message backs off and retries the item
AuctionXDB.watch[3576] = true
local sent = {}
C_AuctionHouse.SendSearchQuery = function(key)
  sent[#sent + 1] = { key.itemID, now }
end
AX.StartWatchScan()
runTimers()
eq(#sent, 1, "first search sent")
fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
runTimers()
eq(#sent, 2, "retried after drop")
eq(sent[2][1], sent[1][1], "same item retried")
assert(sent[2][2] - sent[1][2] >= 4, "backoff doubled the gap")
fire("COMMODITY_SEARCH_RESULTS_UPDATED", sent[2][1])
runTimers()
eq(#sent, 3, "next item")
assert(sent[3][2] - sent[2][2] >= 4, "gap kept after backoff")
fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
eq(AX.IsWatchRunning(), false, "stopped after repeated drops")
runTimers()

-- own auctions
fire("OWNED_AUCTIONS_UPDATED")
eq(AuctionXDB.chars["Tester"].auctions[1].q, 20, "own auction")

-- plan import
local ok = AX.SetPlan("AX1;B:2771:125:95;S:3576:140:20;W:2589")
eq(ok, true, "plan ok")
eq(AX.PlanFor(3576).p, 140, "plan sell price")
eq(AX.ParsePlan("hello"), nil, "bad plan rejected")
eq(AX.ParsePlan("AX1;X:1"), nil, "bad entry rejected")

-- pruning
house.scans = {}
local base = now
local function add(ageH, kind, items)
  table.insert(house.scans, { t = base - ageH * 3600, kind = kind, items = items })
end
add(1, "full", { [1] = "10:1" })
add(2, "full", { [1] = "11:1" }) -- < 1 day: both kept
add(30, "full", { [1] = "12:1" })
add(31, "full", { [1] = "13:1" }) -- same 6h bucket? maybe; at most one per bucket
add(24 * 5, "full", { [1] = "14:1,20:2" })
add(24 * 5 + 1, "full", { [1] = "15:1" }) -- same day as above: dropped
add(24 * 5, "watch", { [2] = "7:1" })
add(24 * 5 + 2, "watch", { [3] = "8:1" }) -- merged into the day's watch record
add(24 * 40, "full", { [1] = "16:1" }) -- beyond 30 days: dropped
AX.Prune(base)
local kinds, fulls = {}, 0
for _, sc in ipairs(house.scans) do
  kinds[#kinds + 1] = sc.kind
  if sc.kind == "full" then
    fulls = fulls + 1
  end
end
assert(fulls == 4 or fulls == 5, "full scans after prune: " .. fulls)
local oldFull, oldWatch
for _, sc in ipairs(house.scans) do
  if base - sc.t > 3 * 86400 then
    if sc.kind == "full" then
      oldFull = sc
    else
      oldWatch = sc
    end
  end
end
eq(oldFull.items[1], "S14:3:20:2", "old full scan summarized")
eq(oldWatch.items[3], "S8:1:8:1", "watch records of a day merged and summarized")

-- crafting: a made-up recipe, priced from scans
AX.RECIPES[999] = { name = "Testcraft", recipes = { [1] = { "Tin Widget", 500, 2, "2771:3,2320:1" } } }
house.scans = {
  { t = now - 3 * 86400, kind = "full", items = { [2771] = "100:50", [500] = "1000:10" } },
  { t = now - 2 * 86400, kind = "full", items = { [2771] = "110:50", [500] = "1000:6" } },
  { t = now - 3600, kind = "full", items = { [2771] = "90:2,120:40", [500] = "2000:1,2100:5" } },
}
AX.RebuildLatest()
local rows = AX.RankProfession(999, 2)
local r = rows[1]
-- mats: 6 ore = 2x90 + 4x120 = 660, 2 thread (vendor seed 10c) = 20
eq(r.cost, 680, "recipe cost")
eq(AX.Usual(500), 1000, "usual price")
eq(r.spike, true, "post 1999 vs usual 1000 is a spike")
eq(r.sale, 1000 * 4 * 0.95, "sale at usual, 4 made, after cut")
eq(r.profit, 3800 - 680, "profit")
-- deposit: 60% of vendor sell price per unit for 24 h, costs only if it doesn't sell
C_Item.GetItemInfo = function(id)
  if id == 500 then
    return "Tin Widget", nil, 1, 1, 1, "", "", 1, "", 0, 35
  end
end
local rd = AX.RankProfession(999, 2)[1]
eq(rd.deposit, 35 * 0.6 * 4, "deposit for 4 units")
-- a 50% sale rate: one listing in two expires, so a sale loses one deposit on average
eq(rd.profit, 3800 - 680 - 84, "one lost deposit per sale at a 50% sale rate")
eq(AX.LostDeposits(100, 0.25), 300, "25%: three lost deposits per sale")
eq(AX.LostDeposits(100, 0.01), 900, "floored at a 10% sale rate")
eq(AX.LostDeposits(100, 1), 0, "always sells: nothing lost")
-- shorter posts pay their share of the 24 h deposit
eq(AX.DepositRate(), 0.6, "24 h: 60% of the vendor price")
AX.db.settings.postDuration = 1
eq(AX.DepositRate(), 0.6 * 2 / 24, "2 h: a twelfth of it")
AX.db.settings.postDuration = 2
eq(AX.DepositRate(), 0.6 * 8 / 24, "8 h: a third")
AX.db.settings.postDuration = nil
-- your own listings can't be bought: costs walk past them
do
  local realCurrent = AX.Current
  AX.Current = function()
    return { { 10, 5, 3 }, { 20, 10, 0 } }
  end
  eq(AX.UnitCost(1, 4), 2 * 10 + 2 * 20, "2 of the 5 at 10c are others'")
  local bq, bc = AX.BuyUpTo("10:5:3,20:10", 15)
  eq(bq == 2 and bc, 20, "buy up to: only others' units")
  AX.Current = realCurrent
end
eq(AuctionXDB.items[500].v, 35, "sell price cached")
eq(r.signal, "Wait", "spiked sale says wait")
eq(AX.Signal({ profit = 10, cost = 100, usualCost = 100 }), "Buy", "buy signal")
eq(AX.Signal({ profit = 10, cost = 110, usualCost = 100 }), "Fair", "fair signal")
eq(AX.RankProfession(999, { [1] = 3 })[1].units, 6, "per-recipe qty")
eq(AX.GonePerDay(500), 10 / (3 * 86400 - 3600) * 86400, "10 units gone over the span")
AX.db.plan = nil
AX.StockUp({ r })
eq(AX.db.plan.raw, "AX1;B:2771:120:6;S:500:1000:4", "stock-up plan")
AX.StockUp({ r })
eq(AX.PlanFor(2771).q, 12, "second stock-up adds to the buy")
-- Shop all / Shop open (buyOnly): pressing twice sets the amounts again, no doubling
AX.db.plan = nil
local cartBefore = AX.CartItems()[2771] and AX.CartItems()[2771].q
AX.CartItems()[2771] = nil
AX.StockUp({ r }, true)
AX.StockUp({ r }, true)
eq(AX.PlanFor(2771).q, 6, "shop all twice: plan buy set, not doubled")
eq(AX.CartItems()[2771].q, 6, "shop all twice: cart set, not doubled")
AX.CartItems()[2771] = cartBefore and { q = cartBefore, got = 0 } or nil
AX.db.vendor = { [2771] = 100 }
eq(AX.RankProfession(999, 2)[1].cost, 2 * 90 + 4 * 100 + 20, "vendor caps the ladder")
AX.db.vendor = nil

for skill in pairs(AX.RECIPES) do
  AX.RankProfession(skill, 1, false)
  AX.Deals(skill)
end
eq(AX.RECIPES[165].recipes[2149][5], 40, "recipe yellow skill")
-- Learn column: the real skill to learn, capped at the 300 skill cap
local function learn(sp)
  return AX.LearnSkill(sp, AX.RECIPES[171].recipes[sp])
end
eq(learn(17635), 300, "Flask of the Titans learned at 300, not its yellow 315")
eq(learn(17580), 295, "Major Mana Potion learned at 295")
eq(learn(1293559), 300, "Flask of Natural Accuracy learned at 300, not 320")
eq(learn(24266), 300, "Wowhead's 315 is capped at 300")
local est, isEst = AX.LearnSkill(1, { "x", 1, 1, "", 320, 340, 0 })
eq(est, 300, "unknown: yellow, capped")
eq(isEst, true, "unknown is marked estimated")
-- an old summary still prices materials (not 0c)
AX.latest[2771] = { t = now - 5 * 86400, s = "S130:50:140:3" }
local total, _, short = AX.UnitCost(2771, 4)
eq(total, 520, "summary priced at its low")
eq(short, 0, "summary covers the need")
-- TSM: stale scan -> TSM min buyout; usual and sold/day from TSM
TSM_API = {
  GetCustomPriceValue = function(key, item)
    local t = { ["dbminbuyout"] = 150, ["dbmarket"] = 160, ["dbregionsoldperday"] = 7 }
    if item == "i:2771" then
      return t[key]
    end
  end,
}
local _, src = AX.Current(2771)
eq(src, "TSM", "stale scan falls back to TSM")
eq(AX.UnitCost(2771, 4), 600, "TSM min buyout prices the material")
-- our own data comes first; TSM only fills in where we have none
eq(AX.Usual(2771), 100, "our 7-day median beats TSM's market value")
eq(AX.GonePerDay(2771) ~= 7, true, "our own sold per day beats TSM's")
eq(AX.Usual(2772), nil, "no data at all: no usual price")
TSM_API.GetCustomPriceValue = function(key, item)
  local t = { ["dbminbuyout"] = 150, ["dbmarket"] = 160, ["dbregionsoldperday"] = 7 }
  if item == "i:2771" or item == "i:2772" then
    return t[key]
  end
end
AX.TSM("x", 1) -- a fresh TSM cache for the new values
advance(61)
eq(AX.Usual(2772), 160, "no history of our own: TSM market value")
eq(AX.GonePerDay(2772), 7, "no history of our own: TSM region sold per day")
eq(AX.PostAt(2771), 100, "post at our usual price, not TSM's")
eq(AX.PostAt(2772), 160, "post at TSM's market value when we have no history")
eq(AX.PriceSources().tsm, "ok", "TSM with prices")
eq(AX.TSMTip(), nil, "no tip when TSM has prices")
AX.latest[2771] = { t = now, s = "100:10" }
eq(AX.UnitCost(2771, 4), 400, "a fresh scan beats TSM")
TSM_API.GetCustomPriceValue = function() end
advance(61)
eq(AX.PriceSources().tsm, "nodata", "TSM addon without the desktop app's prices")
eq(AX.TSMTip(), "appNoticed", "tip: install the TSM desktop app")
TSM_API = nil
eq(AX.PriceSources().tsm, "off", "no TSM")
local tipFlag, tipText = AX.TSMTip()
eq(tipFlag, "depsNoticed", "tip: install TSM and its app")
eq(tipText:find("desktop app", 1, true) ~= nil, true, "the tip names the desktop app")
-- the shared price history (AuctionX_History) counts as our data: usual and sold per day
do
  local function b36(n)
    local d, out = "0123456789abcdefghijklmnopqrstuvwxyz", ""
    repeat
      local r = n % 36
      out = d:sub(r + 1, r + 1) .. out
      n = math.floor(n / 36)
    until n == 0
    return out
  end
  -- three points an hour apart: min 300, 330, 360; qty 20 -> 14 -> 10 (10 gone in 2 h)
  local t0 = now - 3 * 3600
  local pts = {
    b36(t0) .. ",8c,k,8c",
    b36(3600) .. "," .. b36(330) .. ",e," .. b36(330),
    b36(3600) .. ",a0,a,a0",
  }
  AuctionX_History = { t = 42, houses = { [AX.HouseKey()] = { [7778] = table.concat(pts, ";") } } }
  TSM_API = {
    GetCustomPriceValue = function(key)
      return ({ dbmarket = 999, dbregionsoldperday = 1 })[key]
    end,
  }
  advance(61)
  eq(AX.Usual(7778), 330, "history median beats TSM")
  eq(AX.GonePerDay(7778), 10 / 7200 * 86400, "sold per day from history quantity drops")
  eq(AX.PriceSources().history, true, "history addon seen")
  AuctionX_History, TSM_API = nil, nil
  advance(61)
  eq(AX.Usual(7778), nil, "history gone: nothing")
  -- the AuctionX Data pack (same format, global AuctionX_Data) stands in when there is no
  -- AuctionX_History; it's loaded on demand, once
  local loads = 0
  _G.C_AddOns = _G.C_AddOns or {}
  local oldLoad = C_AddOns.LoadAddOn
  C_AddOns.LoadAddOn = function(name)
    loads = loads + 1
    if name == "AuctionX_Data" then
      AuctionX_Data = { t = 43, houses = { [AX.HouseKey()] = { [7778] = table.concat(pts, ";") } } }
    end
    return true
  end
  AX.packTried = false
  advance(61)
  eq(AX.Usual(7778), 330, "pack median when there's no AuctionX_History")
  eq(loads, 1, "pack loaded on demand")
  AuctionX_History = { t = 44, houses = { [AX.HouseKey()] = {} } }
  eq(AX.HistoryData().t, 44, "AuctionX_History wins over the pack")
  AuctionX_History = nil
  AX.HistoryData()
  eq(loads, 1, "pack loaded once")
  AuctionX_Data, C_AddOns.LoadAddOn = nil, oldLoad
  advance(61)
end
-- units sold, counted from Blizzard API snapshots (AuctionX_History.sold): yesterday in local time,
-- last 24 h, a 7-day rate; partial or estimated days are estimates; no data -> per-day fallback
do
  local nowH = math.floor(now / 3600)
  local d = date("*t", now)
  local midH = math.floor(time({ year = d.year, month = d.month, day = d.day, hour = 0 }) / 3600)
  local s = nowH - 8 * 24
  local cov = string.rep("1", nowH - s + 1)
  local function b36(n)
    local dg, out = "0123456789abcdefghijklmnopqrstuvwxyz", ""
    repeat
      local r = n % 36
      out = dg:sub(r + 1, r + 1) .. out
      n = math.floor(n / 36)
    until n == 0
    return out
  end
  -- 40 units yesterday (two hours), 50 in the last hour, 14 three days ago
  local hrs = { { nowH - 72, 14 }, { midH - 20, 30 }, { midH - 2, 10 }, { nowH, 50 } }
  table.sort(hrs, function(a, b)
    return a[1] < b[1]
  end)
  local enc, prev = {}, s
  for _, e in ipairs(hrs) do
    enc[#enc + 1] = b36(e[1] - prev) .. "," .. b36(e[2])
    prev = e[1]
  end
  AuctionX_History = { t = 77, sold = { [AX.HouseKey()] = { s = s, c = cov, i = { [7790] = table.concat(enc, ";") } } } }
  local st = AX.Sold(7790)
  eq(st.yesterday, 40, "sold yesterday")
  eq(st.yHours, 24, "all of yesterday covered")
  eq(st.day >= 50, true, "last 24 h has the last hour's 50")
  eq(st.perDay, (14 + 40 + 50) / (24 * 7) * 24, "7-day rate over covered hours")
  eq(AX.GonePerDay(7790), st.perDay, "sold per day prefers counted sales")
  local y, exact = AX.SoldYesterday(7790)
  eq(y, 40, "column value")
  eq(exact, true, "counted from ids")
  eq(AX.Sold(7791).yesterday, 0, "covered but none sold = 0")
  -- Est. Sold Today (Chart): since local midnight, counted hours unscaled
  local td, tExact = AX.SoldToday(7790, now)
  eq(td, 50, "sold today: the last hour's 50, not yesterday's")
  eq(tExact, true, "every hour today counted")
  -- 4 hours of yesterday missing, 12 estimated: scaled up, not exact
  local c2 = {}
  for h = s, nowH do
    c2[#c2 + 1] = (h >= midH - 24 and h < midH - 20) and "0" or (h >= midH - 12 and h < midH) and "2" or "1"
  end
  AuctionX_History = { t = 78, sold = { [AX.HouseKey()] = { s = s, c = table.concat(c2), i = { [7790] = table.concat(enc, ";") } } } }
  y, exact = AX.SoldYesterday(7790)
  eq(exact, false, "estimated hours: not exact")
  eq(y, 40 * 24 / 20, "scaled from the 20 hours we have")
  AuctionX_History = nil
  eq(AX.SoldToday(7790), nil, "no sales data: no count today")
  AuctionX_History = nil
  eq(AX.Sold(7790), nil, "no sales data")
end
-- deals: cheap fresh ladder, and a TSM-only price
AX.latest[2771] = { t = now, s = "50:2,200:5" }
local d = AX.Deals(999)
eq(d[1].id, 2771, "cheap ore is a deal")
eq(d[1].n, 2, "deal units")
eq(d[1].cost, 100, "deal cost")
eq(d[1].used, 1, "used by one craft")
eq(AX.ScanUsual(2771, 1), 90, "1-day usual")
eq(AX.ScanUsual(2771, 7), 100, "7-day usual")
eq(AX.Deals(999, 1)[1].usual, 90, "deals use the chosen window")
-- your own units are not a deal; the profession's own product (Tin Widget 500) is not a reagent
AX.latest[2771] = { t = now, s = "50:2:2,60:3,200:5" }
AX.latest[500] = { t = now, s = "1:9" }
d = AX.Deals(999)
eq(#d, 1, "only the reagent, not the product")
eq(d[1].now, 60, "lowest price of someone else")
eq(d[1].n, 3, "own units left out of the deal")
eq(d[1].listed, 8, "own units left out of the listed count")
AX.latest[500] = nil
AX.latest[2771] = { t = now, s = "50:2,200:5" }
-- signal: a craft that doesn't sell is never Buy
eq(AX.Signal({ profit = 10, cost = 100, usualCost = 100, sold = 0 }), "Fair", "no sales: not a buy")
eq(AX.Signal({ profit = 10, cost = 100, usualCost = 100, sold = 2 }), "Buy", "sells: buy")
-- sorting keeps ties in their original order
local ties = { { name = "x", profit = 1 }, { name = "y", profit = 1 }, { name = "z", profit = 1 } }
local st = AX.SortRows(ties, { key = "profit", desc = true })
eq(st[1].name .. st[2].name .. st[3].name, "xyz", "stable sort")
-- sorting: desc, asc, off; nil last
local rowsS = { { name = "b", profit = 5 }, { name = "a", profit = 9 }, { name = "c" } }
eq(AX.SortRows(rowsS, { key = "profit", desc = true })[1].name, "a", "sort desc")
eq(AX.SortRows(rowsS, { key = "profit", desc = false })[1].name, "b", "sort asc")
eq(AX.SortRows(rowsS, { key = "profit", desc = false })[3].name, "c", "nil sorts last")
eq(AX.SortRows(rowsS, { key = "name", desc = false })[1].name, "a", "sort by name")
eq(AX.SortRows(rowsS, {})[1].name, "b", "no sort keeps order")
eq(
  AX.SortRows({ { name = "m", profit = 99, missing = true }, { name = "n", profit = 1 } }, { key = "profit", desc = true })[1].name,
  "n",
  "missing mats sort last"
)
-- window smoke test: build it and draw both modes
MOCK_SHOWN = true
AX.ToggleCrafts()
AX.RefreshCrafts()
AX.db.settings.crafts = { qty = {}, tracked = { [1] = true }, hidden = {} }
AX.RefreshCrafts()
fire("TRADE_SKILL_SHOW")
runTimers()
-- gold tab draws with stats and an alt
AuctionXDB.chars["Alt"] = { gold = 5000, level = 20, class = "MAGE", t = now - 7200 }
AX.Char().stats = { ["Gold looted"] = "21 4" }
AX.RefreshGold(AX.CreateGoldPanel(CreateFrame(), -110))
MOCK_SHOWN = false

-- ledger: auction mail read once, identical sales each count
AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
local inbox = {
  { subject = "Auction successful: Tin Ore", days = 29.5, invoice = { "seller", "Tin Ore", "Bob", 2000, 0, 50, 100, 0, 0, 0, 20 } },
  { subject = "Auction successful: Tin Ore", days = 29.5, invoice = { "seller", "Tin Ore", "Bob", 2000, 0, 50, 100, 0, 0, 0, 20 } },
  {
    subject = "Auction won: Tin Bar",
    days = 29,
    invoice = { "buyer", "Tin Bar", "Al", 300, 300, 0, 0, 0, 0, 0, 3 },
    items = { { "Tin Bar", 3576, 3 } },
  },
  { subject = "Auction expired: Tin Widget", days = 28, items = { { "Tin Widget", 500, 4 } } },
}
function GetInboxNumItems()
  return #inbox
end
function GetInboxHeaderInfo(i)
  local m = inbox[i]
  return nil, nil, "AH", m.subject, 0, 0, m.days, m.items and #m.items or 0
end
function GetInboxInvoiceInfo(i)
  local inv = inbox[i].invoice
  if inv then
    return unpack(inv)
  end
end
function GetInboxItem(i, j)
  local it = inbox[i].items and inbox[i].items[j]
  if it then
    return it[1], it[2], nil, it[3]
  end
end
fire("MAIL_SHOW")
runTimers()
eq(#AuctionXDB.ledger.list, 4, "two identical sales, a buy, an expiry")
fire("MAIL_INBOX_UPDATE")
runTimers()
eq(#AuctionXDB.ledger.list, 4, "reading the inbox again adds nothing")
eq(AX.Char().mail[3576], 3, "mail inventory")
do -- the arrival time moves by seconds between reads: over a slot's edge it's the same mail
  local l = AuctionXDB.ledger
  local realInbox, realSeen, realList = inbox, l.seen, l.list
  local function read(arrived)
    inbox = { { subject = "Auction expired: Tin Widget", days = 30 - (now - arrived) / 86400, items = { { "Tin Widget", 500, 4 } } } }
    fire("MAIL_INBOX_UPDATE")
    runTimers()
  end
  local edge = math.floor(now / 600) * 600 - 6000
  for _, first in ipairs({ edge - 3, edge + 3 }) do
    l.seen, l.list = {}, {}
    read(first)
    eq(#l.list, 1, "recorded")
    read(2 * edge - first)
    eq(#l.list, 1, "not recorded twice across the edge")
    read(edge + 300)
    eq(#l.list, first < edge and 2 or 1, "a mail well inside another slot is its own")
  end
  inbox, l.seen, l.list = realInbox, realSeen, realList
  fire("MAIL_INBOX_UPDATE")
  runTimers()
end
local lrows, lt = AX.LedgerSummary(7)
eq(lt.revenue, 2 * 1900, "revenue after the cut")
eq(lt.sold, 40, "units sold")
eq(lt.spent, 300, "spent")
eq(lt.net, 3500, "net")
eq(lt.expired, 4, "expired units (4 Tin Widgets)")
eq(math.floor(lt.expirePct * 1000 + 0.5), math.floor(4 / 44 * 1000 + 0.5), "expire % in units: 4 of 40 sold + 4 expired")
eq(lrows[1].id, 2771, "sale mapped to its item id")
eq(AX.LedgerSummary(7, now + 8 * 86400) ~= nil, true, "window")
eq(#select(1, AX.LedgerSummary(7, now + 8 * 86400)), 0, "old entries leave the 7-day window")

-- public sales inferred from scans: cheap units gone between two scans
house.scans[#house.scans + 1] = { t = now + 60, kind = "watch", items = { [777] = "10:5,12:3,20:4" } }
house.scans[#house.scans + 1] = { t = now + 120, kind = "watch", items = { [777] = "12:1,20:4" } }
local ms = AX.MarketSales(777, 10)
eq(ms.n, 2, "two tiers bought from")
eq(ms.units, 7, "5 at 10c + 2 at 12c")
eq(ms.low, 10, "low")
eq(ms.high, 12, "high")
eq(AX.MarketSales(778, 10), nil, "no scans, no sales")
house.scans[#house.scans + 1] = { t = now + 130, kind = "watch", items = { [779] = "170:61,180:29,200:5" } }
house.scans[#house.scans + 1] = { t = now + 140, kind = "watch", items = { [779] = "150:10,180:9,200:5" } }
eq(AX.MarketSales(779, 10).units, 81, "sales above a new cheaper listing still count")
eq(AX.MarketSales(777, 1).last, now + 120, "last sold (cached per n)")
eq(AX.MarketSales(777, 10).n, 2, "cache keeps n apart")
eq(ms.list[1].t, now + 120, "sale timestamp")
eq(ms.list[1].from, now + 60, "sold after the earlier scan")

-- my auctions: undercut by someone else's cheaper listing
C_AuctionHouse.GetItemKeyInfo = function()
  return { isCommodity = true }
end
fire("OWNED_AUCTIONS_UPDATED")
AX.latest[2771] = { t = now, s = "100:5,118:20:20,130:3" }
local ma = AX.MyAuctions()[1]
eq(ma.u, 118, "commodity unit price")
eq(ma.other, 100, "lowest other")
eq(ma.ahead, 5, "units ahead")
eq(ma.by, 18, "undercut by")
eq(ma.repost, 99, "repost suggestion")
-- a listing whose time ran out since the last look is "ended?", not counted as listed
local tester = AuctionXDB.chars["Tester"]
local keepAt = tester.auctionsAt
tester.auctionsAt = now - 3 * 86400
local ended = AX.MyAuctions()[1]
eq(ended.gone, true, "time ran out: ended")
eq(ended.by, nil, "ended listings are not undercut")
eq((AX.Holdings()[2771] or { ah = 0 }).ah, 0, "ended listings are not on the AH in Inventory")
tester.auctionsAt = keepAt

-- shopping: tracked craft x2 needs 6 ore (have 20) and 2 thread (vendor)
AX.db.settings.crafts = { qty = { [1] = 2 }, tracked = { [1] = true }, hidden = {} }
local shop, nCrafts, shopCost = AX.ShoppingList()
eq(nCrafts, 1, "one tracked craft")
local byId = {}
for _, e in ipairs(shop) do
  byId[e.id] = e
end
eq(byId[2771].short, 0, "enough ore in bags")
eq(byId[2320].short, 2, "thread short")
eq(byId[2320].cost, 20, "thread at vendor price")
eq(shopCost, 20, "shopping total")

-- inventory: bags + listed
local inv = AX.Inventory()
local invById = {}
for _, e in ipairs(inv) do
  invById[e.id] = e
end
eq(invById[2771].total, 40, "20 in bags + 20 listed")
eq(invById[500].mail, 4, "expired widgets in mail")

-- price history from the scans
local _, hs = AX.PriceHistory(2771, 7)
eq(hs.low, 90, "history low")
eq(hs.high, 110, "history high")

-- skill-up: cheap recipe while it is likely to skill up, then the dearer one
AX.RECIPES[998] =
  { name = "Plancraft", recipes = { [10] = { "Cheap", 500, 1, "2320:1", 10, 30 }, [11] = { "Dear", 500, 1, "2320:5", 40, 80 } } }
eq(#AX.SkillPlan(998, 1, 60), 0, "unknown recipes with no source are left out")
AX.SOURCES[10] = { 1, 1, 10, 20, 30, "trainer", 0 }
AX.SOURCES[11] = { 1, 1, 40, 60, 80, "vendor", 100, nil, "Bob" }
local plan, planCost, recipeCost = AX.SkillPlan(998, 1, 60)
eq(plan[1].name, "Cheap", "starts cheap")
eq(plan[#plan].name, "Dear", "ends on the dearer recipe")
eq(plan[#plan].to, 60, "plan reaches the cap")
eq(planCost > 0, true, "plan cost")
eq(recipeCost, 100, "vendor recipe bought once")
eq(plan[#plan].npc, "Bob", "vendor named")
-- a time-gated cheap recipe: left out by default, a few crafts with a time budget
AX.COOLDOWN[10] = 3600
local skip = AX.SkillPlan(998, 1, 60)
eq(skip[1].name, "Dear", "cooldown recipe skipped")
local gated = AX.SkillPlan(998, 1, 60, nil, 2 * 3600)
eq(gated[1].name, "Cheap", "cooldown recipe used with time")
eq(gated[1].crafts, 3, "one now plus one per hour")
AX.COOLDOWN[10] = nil
-- an item nobody prices still skills up; enchants (no item) count; an unlisted reagent is priced as its craft
AX.RECIPES[997] = {
  name = "Glowcraft",
  recipes = { [20] = { "Unsold Rod", 9001, 1, "2320:1", 10, 20 }, [21] = { "Dust to Motes", 9002, 2, "2320:1", 10, 20 } },
}
AX.SKILL_SPELLS = AX.SKILL_SPELLS or {}
AX.SKILL_SPELLS[997] = { [22] = { "Enchant Thing", "9002:1", 30, 60 } }
AX.SOURCES[20] = { 1, 1, 10, 15, 20, "trainer", 0 }
AX.SOURCES[21] = { 5, 5, 10, 15, 20, "trainer", 0 }
AX.SOURCES[22] = { 1, 1, 30, 45, 60, "trainer", 0 }
local glow = AX.SkillPlan(997, 1, 50)
eq(glow[1].name, "Unsold Rod", "a recipe whose item has no price still skills up")
eq(glow[#glow].name, "Enchant Thing", "an enchant (no item) is in the plan")
eq(glow[#glow].to, 50, "enchant carries the plan on")
local mote = glow[#glow].mats[1]
eq(mote.craft, "Dust to Motes", "unlisted reagent priced as its craft")
local glowMats = AX.PlanMaterials({ glow[#glow] })
eq(glowMats[1].id, 2320, "crafted reagent shopped as what makes it")
eq(AX.SkillPlan(997, 1, 50)[1].from, 1, "plan starts at the rank")
-- a recipe the profession teaches at once: the source lists its yellow level as "learned at", orange 0
AX.RECIPES[996] = { name = "Gizmos", recipes = { [30] = { "Blasting Powder", 9003, 1, "2320:1", 20, 40 } } }
AX.SOURCES[30] = { 20, 0, 20, 30, 40, "trainer", 0 }
local giz = AX.SkillPlan(996, 1, 30)
eq(giz[1] and giz[1].from, 1, "starter recipe plans from skill 1")
eq(giz[1] and giz[1].learn, 1, "starter recipe learned at 1")
-- orange beats a slightly cheaper yellow recipe; yellow steps plan for bad luck
AX.RECIPES[995] = {
  name = "Oddcraft",
  recipes = {
    [40] = { "Yellow Cheap", 9004, 1, "2320:3", 1, 30 },
    [41] = { "Orange Dear", 9005, 1, "2320:5", 20, 40 },
  },
}
AX.SOURCES[40] = { 1, 1, 1, 15, 30, "trainer", 0 }
AX.SOURCES[41] = { 1, 1, 20, 30, 40, "trainer", 0 }
local odd = AX.SkillPlan(995, 10, 15)
eq(odd[1].name, "Orange Dear", "orange preferred over a slightly cheaper yellow")
local yel = AX.SkillPlan(995, 25, 28)
eq(yel[1].name, "Orange Dear", "still the safer one at 25")
local only = AX.SkillPlan(995, 35, 38)
eq(only[1].crafts > only[1].mean, true, "yellow step plans more crafts than the average")
local mats = AX.PlanMaterials(plan)
eq(mats[1].id, 2320, "plan material")
eq(mats[1].need > 0, true, "plan material count")
AX.VENDORS = AX.VENDORS or {}
AX.VENDORS[1] = { "Grim", 1454, "Orgrimmar", 50, 50, -1, 1 }
AX.VENDORS[2] = { "Bob", 1453, "Stormwind City", 60, 70, 1, -1 }
eq(AX.RecipeVendor({ 1, 2 })[1], "Bob", "friendly vendor picked")

-- raid list: every item gets a row; a listed one shows its lowest ask
AX.latest[13510] = { t = now, s = "1000:2,1200:1" }
local raid = AX.RaidRows()
eq(#raid, 50, "raid items")
for _, e in ipairs(raid) do
  if e.id == 13510 then
    eq(e.now, 1000, "raid now price")
  end
end
for _, e in ipairs(raid) do
  AX.raidOpen[e.id] = true
end -- draw every craft expanded

-- raid raw materials: herbs counted once per raid craft, oils broken down, vendor goods left out
local raw = AX.RaidRawRows()
assert(#raw > 10, "raid raw materials")
local rawBy = {}
for _, m in ipairs(raw) do
  rawBy[m.id] = m
  AX.rawOpen[m.id] = true
end -- draw every material expanded
assert(rawBy[13463] and rawBy[13463].uses >= 5, "Dreamfoil used by several raid crafts")
eq(rawBy[13423], nil, "Stonescale Oil broken down")
assert(rawBy[13422], "Stonescale Eel listed")
for _, m in ipairs(raw) do
  eq(AX.VendorPrice(m.id), nil, "no vendor goods in raw materials")
  local n = 0
  for _ in pairs(m.used) do
    n = n + 1
  end
  eq(n, m.uses, "uses matches crafts")
end
AX.latest[13463] = { t = now, s = "500:20" }
for _, m in ipairs(AX.RaidRawRows()) do
  if m.id == 13463 then
    eq(m.now, 500, "raw now price")
  end
end

-- one character split by an empty realm name merges back, newer fields winning
local split = {
  ["Q-"] = { t = 20, bags = { [8838] = 15 } },
  ["Q-Realm"] = { t = 10, bags = { [1] = 1 }, recipes = { x = 1 } },
  ["Solo-Realm"] = { t = 5, gold = 7 },
}
AX.MergeChars(split)
eq(split.Q.bags[8838], 15, "newest bags kept")
eq(split.Q.recipes.x, 1, "older recipes kept")
eq(split["Q-"], nil, "split key removed")
eq(split.Solo.gold, 7, "single char renamed")
AX.Snapshot()

-- recipe tooltip uses the Wowhead sources: Flask of the Titans is sold by Pix Xizzix for 50x an item
eq(AX.SOURCES[17635][6], "vendor", "flask recipe from a vendor")
eq(AX.RecipeVendor(AX.SOURCES[17635][10])[1], "Pix Xizzix", "flask vendor")

-- Crates: cheapest fill of Apprentice Ingots, buying vs crafting with known smelting
do
  local saved = {}
  for _, id in ipairs({ 248703, 2840, 3576, 2841, 2770, 2771 }) do
    saved[id] = AX.latest[id]
  end
  AX.latest[248703] = { t = now, s = "1000:2,1500:1" }
  AX.latest[2840], AX.latest[2841] = nil, nil -- no Copper or Bronze Bars listed
  AX.latest[3576] = { t = now, s = "30:40" } -- Tin Bars 30 each
  AX.latest[2770] = { t = now, s = "5:100" } -- Copper Ore 5
  AX.latest[2771] = { t = now, s = "10:100" } -- Tin Ore 10
  local c = AX.Char()
  c.recipes = c.recipes or {}
  c.recipes.Mining = { [2657] = { name = "Smelt Copper" }, [3304] = { name = "Smelt Tin" }, [2659] = { name = "Smelt Bronze" } }
  local f = AX.CheapestFill(3576, 20)
  eq(f.how, "craft", "tin bars: smelting beats buying")
  eq(f.cost, 200, "20 tin ore")
  eq(f.buy.cost, 600, "buy price still shown")
  local row
  for _, e in ipairs(AX.CrateRows()) do
    if e.id == 248703 then
      row = e
    end
  end
  eq(row.now, 1000, "crate lowest ask")
  eq(row.listed, 3, "crates listed")
  eq(row.best.id, 2841, "bronze bars are the cheapest bundle")
  eq(row.fill, 75, "5 copper + 5 tin bars smelted from ore")
  eq(row.total, 1075, "crate + fill")
  eq(row.favor, 10, "green apprentice crate Favor")
  eq(row.perFavor, 107.5, "per Favor")
  c.recipes.Mining = nil
  eq(AX.CheapestFill(2840, 20).ok, false, "unlisted, no known recipe: no fill")
  eq(AX.CheapestFill(2840, 20).learn.cost, 100, "names the recipe to learn")
  c.recipes.Mining = { [2657] = { name = "Smelt Copper" } }
  AX.crateOpen[248703] = true
  MOCK_SHOWN = true
  AX.OpenTab("crates")
  MOCK_SHOWN = false
  AX.crateOpen[248703] = nil
  c.recipes.Mining = nil
  for _, id in ipairs({ 248703, 2840, 3576, 2841, 2770, 2771 }) do
    AX.latest[id] = saved[id]
  end
end
-- Writs: Elixir of Wisdom writ, buying the elixir vs brewing it; a held writ is free
do
  local ids = { 264012, 3383, 785, 2450, 3371, 262888 }
  local saved = {}
  for _, id in ipairs(ids) do
    saved[id] = AX.latest[id]
  end
  AX.latest[264012] = { t = now, s = "2000:2,2500:1" } -- writ 20s
  AX.latest[3383] = { t = now, s = "900:3" } -- Elixir of Wisdom 9s
  AX.latest[785] = { t = now, s = "100:10" } -- Mageroyal 1s
  AX.latest[2450] = { t = now, s = "150:10" } -- Briarthorn 1s50
  AX.latest[3371] = nil -- vials from a vendor or not at all
  AX.latest[262888] = { t = now, s = "5000:1" } -- sealed journeyman writ 50s
  local c = AX.Char()
  c.recipes = c.recipes or {}
  local row
  for _, e in ipairs(AX.WritRows()) do
    if e.id == 264012 then
      row = e
    end
  end
  eq(row.item, 3383, "writ asks for Elixir of Wisdom")
  eq(row.now, 2000, "writ lowest ask")
  eq(row.listed, 3, "writs listed")
  eq(row.fillInfo.how, "buy", "no alchemy known: buy the elixir")
  eq(row.fill, 900, "elixir price")
  eq(row.total, 2900, "writ + fill")
  eq(row.rep, 75, "journeyman rep")
  eq(row.net, 2900 - 3000, "coin pouch pays more")
  eq(row.customer, "Muggol Breezebeard", "turn-in customer")
  c.bags = c.bags or {}
  local savedBag = c.bags[264012]
  c.bags[264012] = 1
  for _, e in ipairs(AX.WritRows()) do
    if e.id == 264012 then
      row = e
    end
  end
  eq(row.writCost, 0, "held writ costs nothing")
  eq(row.total, 900, "held writ: only the fill")
  c.bags[264012] = savedBag
  local sealed
  for _, e in ipairs(AX.WritRows()) do
    if e.id == 262888 then
      sealed = e
    end
  end
  eq(sealed.sealed, true, "sealed writ row")
  eq(sealed.now, 5000, "sealed writ ask")
  -- a writ seen in a scan but not in the list is picked up by name
  AX.db.items[264160] = { n = "Craftsman's Writ: Elixir of Wisdom" }
  local found
  for _, e in ipairs(AX.WritRows()) do
    if e.id == 264160 then
      found = e
    end
  end
  eq(found and found.found, true, "unlisted writ found by name")
  eq(found.tier, 3, "id range gives artisan")
  AX.db.items[264160] = nil
  AX.writOpen[264012] = true
  MOCK_SHOWN = true
  AX.OpenTab("writs")
  MOCK_SHOWN = false
  AX.writOpen[264012] = nil
  for _, id in ipairs(ids) do
    AX.latest[id] = saved[id]
  end
end
eq(#AX.TAB_ORDER, 10, "tab order")
eq(AX.TAB_ORDER[4], "writs", "Writs after Crates")
eq(AX.TAB_ORDER[2], "raid", "Raid Items second")
eq(AX.TAB_ORDER[3], "crates", "Crates third")

-- every tab draws
MOCK_SHOWN = true
AX.ToggleCrafts()
AX.ToggleCrafts()
AX.OpenTab("crafts")
AX.skillOpen[10], AX.skillOpen[11] = true, true
plan[#plan].vendors, plan[#plan].how, plan[#plan].acquire = { 2 }, "vendor", 100
local realPlan = AX.SkillPlan
AX.SkillPlan = function()
  return plan, planCost, recipeCost
end -- draw the expanded steps
AX.OpenTab("skillup")
AX.SkillPlan = realPlan
for _, key in ipairs({ "cart", "inventory", "skillup", "raid", "gold", "crates", "writs", "crafts" }) do
  AX.OpenTab(key)
end
-- Favorites lists starred crafts of every profession; Craft Deals is always all
-- professions; both draw without the profession selector
local favA, favB = next(AX.RECIPES[171].recipes), next(AX.RECIPES[164].recipes)
AX.db.settings.crafts.fav = { [favA] = true, [favB] = true }
for _, key in ipairs({ "favorites", "deals", "crafts", "favorites" }) do
  AX.OpenTab(key)
end
AX.RaidView("raw")
AX.OpenTab("raid")
AX.RaidView("crafts")
assert(AX.ShowHistory == nil, "history tab removed")
MOCK_SHOWN = false

-- recipe "?" box: Forever sources, never a guessed trainer/vendor
assert(loadfile(ADDON_DIR .. "/RecipeInfo.lua"))("AuctionX", AX)
local function boxText(spell)
  local t = {}
  for _, l in ipairs(AX.RecipeInfoLines(spell)) do
    t[#t + 1] = l.text
  end
  return table.concat(t, " | ")
end
local ww = boxText(11447)
eq(AX.SOURCES[11447][6], "fishing", "water walking is fished")
eq(AX.SOURCES[11447][8], 288206, "forever recipe item")
assert(ww:find("Fishing") and not ww:find("Darnassus") and not ww:find("Vendors") and not ww:find("Trainer"), ww)
AX.RECIPES[171].recipes[999999] = { "Made Up Elixir", 1, 1, "", 10, 20 }
local unk = boxText(999999)
assert(unk:find("Source unknown") and not unk:find("Trainer") and not unk:find("Vendors"), unk)
AX.RECIPES[171].recipes[999999] = nil
local mf = boxText(1250784)
assert(mf:find("120 Merchant's Favor", 1, true) and mf:find("Nina Surefire", 1, true), mf)

assert(boxText(17635):find("Learned at Alchemy 300.", 1, true), boxText(17635))

-- 2.4.0: stored gear-style ladders divided by the grouped count are repaired; backfill import
do
  local scans = {
    { t = 100, kind = "full", items = { [15869] = "36899:24,36968:7" } },
    { t = 200, kind = "browse", items = { [15869] = "1537:24,5281:7,36969:1", [2771] = "119:100" } },
    { t = 300, kind = "browse", items = { [15869] = "S1537:24:1537:1" } },
  }
  eq(AX.RepairLadders(scans, 1000), 2, "two ladders repaired")
  eq(scans[2].items[15869], "36888:24,36967:7,36969:1", "tiers multiplied back")
  eq(scans[2].items[2771], "119:100", "no reference: untouched")
  eq(AX.Stats(scans[3].items[15869]), 36888, "summary repaired")
  eq(AX.RepairLadders(scans, 1000), 0, "repair is idempotent")
  local key = "Test-1"
  local n = AX.ImportBackfill("T 0 1000 full\nT 1 2000 watch\n15869 0:36000:50:37000,1:35000:40:36000\n2771 1:119:900:125\n", key)
  eq(n, 2, "two backfill scans")
  local hs = AuctionXDB.houses[key].scans
  eq(hs[1].items[15869], "S36000:50:37000:1", "backfill summary")
  eq(hs[2].items[2771], "S119:900:125:1", "backfill second scan")
  eq(AX.ImportBackfill("T 0 1000 full\n15869 0:1:1:1\n", key), 0, "backfill not imported twice")
  AuctionXDB.houses[key] = nil
end

-- gear-style search results: buyoutAmount is per unit, the count is how many share that price
C_AuctionHouse.GetNumItemSearchResults = function()
  return 2
end
C_AuctionHouse.GetItemSearchResultInfo = function(_, i)
  return i == 1 and { quantity = 24, buyoutAmount = 36899 } or { quantity = 1, buyoutAmount = 36969, containsOwnerItem = true }
end
fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 15869 })
eq(AX.latest[15869].s, "36899:24,36969:1:1", "item ladder per unit")

-- cart: ticks -> cart, buy plans at or below market, one step per click
do
  AX.SetPick("c:1", 2771, 5, true)
  AX.SetPick("m:1:2771", 2771, 3, true)
  AX.SetPick("m:1:2320", 2320, 2, true)
  eq(AX.PickCount(), 3, "three ticks")
  wipe(AX.CartItems())
  AX.AddPicksToCart()
  eq(AX.PickCount(), 0, "ticks cleared")
  eq(AX.CartItems()[2771].q, 8, "ticks of one item add up")
  local realTSM, realUsual = AX.TSM, AX.Usual
  AX.TSM = function(key, id)
    if key == "dbmarket" then
      return ({ [2771] = 120, [2320] = 10 })[id]
    end
  end
  AX.Usual = function(id) -- the cart pays up to the usual price
    return AX.TSM("dbmarket", id)
  end
  commodity[2771] = {
    { unitPrice = 100, quantity = 3, numOwnerItems = 1 },
    { unitPrice = 120, quantity = 10 },
    { unitPrice = 150, quantity = 50 },
  }
  local n, total = AX.CartPlanCommodity(2771, 120, 8, 1000000)
  eq(n, 8, "units at or below market")
  eq(total, 2 * 100 + 6 * 120, "own units skipped")
  n, total = AX.CartPlanCommodity(2771, 120, 8, 500)
  eq(n, 4, "gold caps the buy")
  n, total = AX.CartPlanCommodity(2771, 90, 8, 1000000)
  eq(n, nil, "over market: nothing")
  assert(total:find("over market"), total)
  C_AuctionHouse.GetNumItemSearchResults = function()
    return 3
  end
  C_AuctionHouse.GetItemSearchResultInfo = function(_, i)
    return ({
      { auctionID = 1, quantity = 20, buyoutAmount = 100 },
      { auctionID = 2, quantity = 5, buyoutAmount = 110 },
      { auctionID = 3, quantity = 1, buyoutAmount = 500 },
    })[i]
  end
  local plan = AX.CartPlanItem({ itemID = 9 }, 120, 8, 1000000)
  eq(plan.auctionID, 2, "stack that fits")
  eq(plan.total, 550, "stack total")
  local none, why = AX.CartPlanItem({ itemID = 9 }, 105, 8, 1000000)
  eq(none, nil, "only a bigger stack")
  assert(why:find("stacks of 20"), why)

  -- the click flow for a commodity: search, start, price, confirm, bought
  C_AuctionHouse.SendSearchQuery = function(key)
    calls.search = key.itemID
  end
  calls.search = nil
  AuctionHouseFrame = {
    IsShown = function()
      return true
    end,
  }
  local started, confirmed
  C_AuctionHouse.StartCommoditiesPurchase = function(id, q)
    started = { id, q }
  end
  C_AuctionHouse.ConfirmCommoditiesPurchase = function(id, q)
    confirmed = { id, q }
  end
  C_AuctionHouse.CancelCommoditiesPurchase = function() end
  AX.CartItems()[2320] = nil
  AX.CartStep()
  eq(calls.search, 2771, "first click searches")
  eq(AX.cartBuy.phase, "search", "waiting for results")
  AX.CartStep()
  eq(AX.cartBuy.phase, "search", "a click while waiting sends nothing")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  eq(AX.cartBuy.phase, "ready", "planned; the price ask waits for a click")
  eq(started, nil, "no price ask outside a click")
  AX.CartStep()
  eq(started[2], 8, "the click asks the price")
  fire("COMMODITY_PRICE_UPDATED", 120, 920)
  eq(AX.cartBuy.phase, "confirm", "price within plan")
  eq(confirmed, nil, "not confirmed without a click")
  AX.CartStep()
  eq(confirmed[2], 8, "second click confirms")
  fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(AX.CartItems()[2771].got, 8, "bought counted")
  eq(AX.cartBuy.phase, nil, "idle again")
  local rows = AX.CartRows()
  eq(rows[1].left, 0, "filled")
  -- the estimate costs every unit left, over market too, and units past the ladder
  do
    local realCurrent = AX.Current
    AX.Current = function()
      return { { 100, 3, 1 }, { 120, 2 }, { 300, 4 } }
    end
    AX.CartItems()[2771].q = 18 -- 10 left: 2 at 100, 2 at 120, 4 at 300 (over), 2 unlisted at 300
    local r, total = AX.CartRows()
    eq(r[1].cost, 2 * 100 + 2 * 120 + 6 * 300, "over market and unlisted units counted")
    eq(total, r[1].cost, "box total")
    eq(r[1].atMarket, 4, "units at market")
    eq(r[1].overMarket, 4, "units over market")
    assert(r[1].why:find("4 at market, 4 over"), r[1].why)
    AX.Current = realCurrent
    AX.CartItems()[2771].q = 8
  end
  -- a price rise cancels
  AX.CartItems()[2771].q = 10
  advance(5)
  AX.CartStep()
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  AX.CartStep()
  fire("COMMODITY_PRICE_UPDATED", 200, 400)
  eq(AX.cartBuy.phase, nil, "price rise cancelled")
  -- Buy all: one press checks every price (searches only), one Yes for the total,
  -- then each press does the next purchase step at once
  wipe(AX.CartItems())
  AX.CartAdd(2771, 4)
  AX.CartAdd(2320, 2)
  AX.CartAdd(9, 6) -- not a commodity: bought listing by listing
  commodity[2320] = { { unitPrice = 50, quantity = 10 } } -- over market (10): bought anyway, with a warning
  local realTSM2 = AX.TSM
  AX.TSM = function(key, id)
    if key == "dbmarket" then
      return ({ [2771] = 120, [2320] = 10, [9] = 600 })[id]
    end
  end
  local bids = {}
  C_AuctionHouse.PlaceBid = function(auctionID, price)
    bids[#bids + 1] = { auctionID, price }
  end
  local popup
  StaticPopupDialogs = {}
  StaticPopup_Show = function(which, text)
    popup = { which = which, text = text }
  end
  StaticPopup_Hide = function()
    popup = nil
  end
  started, confirmed = nil, nil
  advance(5)
  AX.CartBuyAll()
  eq(AX.cartRun.mode, "check", "first press checks prices")
  eq(calls.search, 9, "first item searched")
  eq(started, nil, "the check asks no price")
  fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 9 })
  runTimers()
  eq(calls.search, 2320, "next item searched once results are in")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2320)
  runTimers()
  eq(calls.search, 2771, "and the next")
  AX.CartBuyAll()
  eq(AX.cartRun.mode, "check", "a press while checking changes nothing")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  eq(AX.cartRun.mode, "ask", "every price checked: the prompt")
  eq(#AX.cartRun.list, 4, "two listings of item 9 (the stack of 20 doesn't fit), two commodities")
  eq(AX.cartRun.total, 5 * 110 + 500 + 2 * 50 + 2 * 100 + 2 * 120, "the prompt's total")
  eq(popup and popup.which, "AUCTIONX_CART_BUY", "prompt shown")
  assert(popup.text:find(AX.Money(AX.cartRun.total), 1, true), popup.text)
  eq(bids[1], nil, "nothing bought before Yes")
  AX.CartBuyAll()
  eq(AX.cartRun.mode, "ask", "a press right after the prompt is not a yes")
  advance(1)
  StaticPopupDialogs.AUCTIONX_CART_BUY.OnAccept()
  eq(AX.cartRun.mode, "buy", "Yes")
  eq(bids[1] and bids[1][1], 2, "Yes buys the first listing at once")
  AX.CartWheel()
  eq(bids[2] and bids[2][1], 3, "a wheel notch buys the next listing without waiting for the first")
  AX.CartWheel()
  eq(started and started[1], 2320, "next press asks a commodity's price")
  AX.CartWheel()
  eq(confirmed, nil, "a press while the price is on its way buys nothing")
  fire("COMMODITY_PRICE_UPDATED", 50, 100)
  assert(AX.cartBuy.msg:find("over market", 1, true), AX.cartBuy.msg)
  AX.CartBuyAll()
  eq(confirmed and confirmed[1] == 2320 and confirmed[2], 2, "the press confirms")
  fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)
  fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 3)
  eq(AX.CartItems()[9].got, 6, "both listings counted")
  fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(AX.CartItems()[2320].got, 2, "commodity counted")
  AX.CartBuyAll()
  eq(started[1] == 2771 and started[2], 4, "next commodity's price")
  fire("COMMODITY_PRICE_UPDATED", 130, 2 * 100 + 2 * 120 + 1)
  eq(AX.cartRun.mode, nil, "a price over the checked total is not bought; nothing left: done")
  assert(AX.cartBuy.msg:find("didn't go through", 1, true), AX.cartBuy.msg)
  eq(AX.CartItems()[2771].got, 0, "not bought")
  -- taken out of the cart, or the quantity lowered, after Yes: not bought, not counted
  do
    local realItem, cancelled = AX.CartItems()[2771], 0
    local realCancel = C_AuctionHouse.CancelCommoditiesPurchase
    C_AuctionHouse.CancelCommoditiesPurchase = function()
      cancelled = cancelled + 1
    end
    wipe(AX.CartItems())
    AX.CartAdd(9, 6)
    AX.CartAdd(2771, 4)
    advance(20)
    eq(AX.CartBusy(), false, "nothing going on")
    AX.CartBuyAll()
    eq(AX.CartBusy(), true, "busy while it checks")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 9 })
    runTimers()
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
    advance(1)
    bids = {}
    StaticPopupDialogs.AUCTIONX_CART_BUY.OnAccept()
    eq(#bids, 1, "first listing bought")
    AX.CartItems()[9].q = 1
    started, confirmed = nil, nil
    AX.CartWheel()
    eq(#bids, 1, "the second listing isn't wanted any more")
    eq(started and started[1], 2771, "the press goes on to the next item")
    fire("COMMODITY_PRICE_UPDATED", 110, 440)
    eq(AX.CartBusy(), true, "busy while a price waits")
    AX.CartItems()[2771] = nil
    AX.CartWheel()
    eq(confirmed, nil, "taken out of the cart: not confirmed")
    eq(cancelled > 0, true, "its price ask is let go")
    fire("AUCTION_HOUSE_PURCHASE_COMPLETED", bids[1][1])
    eq(AX.cartRun.mode, nil, "run over")
    assert(AX.cartBuy.msg:find("done: 1 purchase for", 1, true), AX.cartBuy.msg)
    eq(AX.cartBuy.msg:find("go through", 1, true), nil, "dropped ones aren't failures")
    C_AuctionHouse.CancelCommoditiesPurchase = realCancel
    wipe(AX.CartItems())
    AX.CartItems()[2771] = realItem
  end
  -- No on the prompt ends it
  advance(5)
  AX.CartBuyAll()
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  eq(AX.cartRun.mode, "ask", "asked again")
  StaticPopupDialogs.AUCTIONX_CART_BUY.OnCancel()
  eq(AX.cartRun.mode, nil, "No cancels")
  -- the wheel is never a yes
  advance(5)
  AX.CartBuyAll()
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  advance(1)
  AX.CartWheel()
  eq(AX.cartRun.mode, "ask", "wheel during the prompt does nothing")
  fire("AUCTION_HOUSE_CLOSED")
  eq(AX.cartRun.mode, nil, "closing the AH ends it")
  -- a dropped search: wait longer, ask again
  advance(5)
  AX.CartBuyAll()
  calls.search = nil
  fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
  runTimers()
  eq(calls.search, 2771, "searched again after a drop")
  eq(AX.cartRun.gap, 1, "gap doubled")
  fire("AUCTION_HOUSE_CLOSED")
  StaticPopupDialogs, StaticPopup_Show, StaticPopup_Hide = nil, nil, nil
  AX.TSM = realTSM2
  wipe(AX.CartItems())
  -- a commodity the client knows: priced straight away, no search
  Enum.ItemCommodityStatus = { Item = 1, Commodity = 2 }
  C_AuctionHouse.GetItemCommodityStatus = function()
    return 2
  end
  AX.CartAdd(2771, 3)
  calls.search, started = nil, nil
  advance(5)
  AX.CartStep()
  eq(calls.search, nil, "no search")
  eq(started[1] == 2771 and started[2], 3, "price asked for what is left")
  fire("COMMODITY_PRICE_UPDATED", 100, 300)
  eq(AX.cartBuy.phase, "confirm", "one press to buy")
  fire("AUCTION_HOUSE_CLOSED")
  C_AuctionHouse.GetItemCommodityStatus, Enum.ItemCommodityStatus = nil, nil
  wipe(AX.CartItems())
  AX.TSM, AX.Usual = realTSM, realUsual
  AuctionHouseFrame = nil
end

-- page data cache: reused until data changes or 15 s pass
do
  local calls = 0
  local function rows(a)
    calls = calls + 1
    return { a }, nil, 3
  end
  local r, none, three = AX.Cached("t", rows, 7)
  eq(r[1] == 7 and none == nil and three, 3, "results, nils kept")
  AX.Cached("t", rows, 7)
  eq(calls, 1, "second call from the cache")
  AX.DataChanged()
  AX.Cached("t", rows, 7)
  eq(calls, 2, "new data: worked out again")
  advance(16)
  AX.Cached("t", rows, 7)
  eq(calls, 3, "and after 15 s")
end

-- sold out: a complete search without listings, or a full scan without the item, ends the
-- old listings; TSM's older price doesn't stand in for them
do
  local realTSM, realUsual = AX.TSM, AX.Usual
  AX.TSM = function(key, id)
    return key == "dbminbuyout" and id == 880001 and 70 or nil
  end
  AX.Usual = function(id)
    return id == 880001 and 90 or nil
  end
  local house = AX.House()
  local realScans, realGone, realLatest = house.scans, house.gone, AX.latest
  house.scans, house.gone, AX.latest = {}, nil, {}
  commodity[880001] = { { unitPrice = 50, quantity = 5 } }
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 880001)
  eq(AX.Current(880001)[1][1], 50, "listed")
  local realFull = C_AuctionHouse.HasFullCommoditySearchResults
  commodity[880001] = {}
  C_AuctionHouse.HasFullCommoditySearchResults = function()
    return false
  end
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 880001)
  eq(#AX.Current(880001), 1, "an unfinished answer changes nothing")
  C_AuctionHouse.HasFullCommoditySearchResults = realFull
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 880001)
  eq(#AX.Current(880001), 0, "sold out")
  eq(AX.LowestOther(880001), nil, "no lowest listing, not TSM's either")
  eq(AX.BagPostPrice(880001), 90, "posts at the usual price")
  AX.RebuildLatest()
  eq(#AX.Current(880001), 0, "still sold out after a /reload")
  advance(2 * 3600 + 1)
  eq(select(2, AX.Current(880001)), "TSM", "2 hours later TSM's price counts again")
  commodity[880001] = { { unitPrice = 60, quantity = 5 } }
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 880001)
  AX.RebuildLatest()
  eq(AX.Current(880001)[1][1], 60, "listed again")
  commodity[880001] = nil
  -- full scans
  house.scans, house.gone, AX.latest = {}, nil, {}
  local function full(t, ids)
    local items = {}
    for _, id in ipairs(ids) do
      items[id] = "50:5"
    end
    AX.StoreScan({ t = t, kind = "full", items = items })
  end
  full(now - 1000, { 880001, 880002, 880003 })
  full(now - 500, { 880002, 880003 })
  eq(AX.latest[880001].gone, true, "not in the newest full scan: gone")
  eq(AX.latest[880002].gone, nil, "still listed")
  full(now - 100, {})
  eq(AX.latest[880002].gone, nil, "a cut-off scan says nothing")
  AX.RebuildLatest()
  eq(AX.latest[880002].gone, nil, "nor after a /reload")
  house.scans, house.gone, AX.latest = realScans, realGone, realLatest
  AX.TSM, AX.Usual = realTSM, realUsual
  AX.DataChanged()
end

-- post: market price in whole copper
do
  local realTSM, realUsual = AX.TSM, AX.Usual
  AX.Usual = function(id)
    return id == 2771 and 6961.4 or nil
  end
  eq(AX.PostAt(2771), 6961, "market in copper")
  AX.Usual = function()
    return 30
  end
  eq(AX.PostAt(2771), 30, "25c-ish items stay in copper")
  AX.Usual = realUsual
  local bag = AX.BagItems()
  eq(bag[1].id, 2771, "bag item listed")
  eq(bag[1].count, 20, "bag count")
  -- the post list fills when the AH opens; the page redraws through onChange
  MOCK_SHOWN = true
  AuctionHouseFrame = CreateFrame()
  local changed = 0
  AX.Post.onChange = function()
    changed = changed + 1
  end
  fire("AUCTION_HOUSE_SHOW")
  fire("BAG_UPDATE_DELAYED")
  eq(AX.Post.items[1].id, 2771, "post list filled")
  eq(changed >= 2, true, "post page told to redraw")
  AX.Post.onChange = nil
  eq(AX.Post.Duration(1), 1, "duration picked")
  eq(AX.db.settings.postDuration, 1, "duration saved")
  -- the terminal's AuctionX page hosts the /ax window
  local tab = CreateFrame()
  eq(AX.CraftsDock(tab), true, "/ax window in the terminal page")
  -- the page is resized: the window is laid out again for the new width
  local pw = 1300
  tab.GetWidth = function()
    return pw
  end
  tab.GetHeight = function()
    return 700
  end
  tab.IsVisible = function()
    return true
  end
  AX.CraftsRefit(tab)
  eq(AX.UI.W, 1300, "laid out for the wider page")
  pw = 1000
  AX.CraftsRefit(tab)
  eq(AX.UI.W, 1000, "and again for the narrower one")
  eq(AX.CraftsDock(nil), true, "/ax window hidden with the page")
  local realLowest = AX.LowestOther
  AX.LowestOther = function()
    return 41.6
  end
  eq(AX.BagPostPrice(2771), 42, "bag post at the lowest listing")
  AX.LowestOther = function() end
  AX.Usual = function()
    return 30
  end
  eq(AX.BagPostPrice(2771), 30, "no listing: market")
  AX.TSM, AX.Usual, AX.LowestOther = realTSM, realUsual, realLowest
  -- Post all: the click posts the first, the rest follow on a timer
  local P = AX.Post
  local realRebuild, realLoc = P.Rebuild, ItemLocation
  P.Rebuild = function() end
  ItemLocation = {
    CreateFromBagAndSlot = function(_, b, sl)
      return { b, sl }
    end,
  }
  local posts, lands = 0, true
  C_AuctionHouse.PostCommodity = function()
    posts = posts + 1
    if lands then
      C_Timer.After(1, function()
        fire("AUCTION_HOUSE_AUCTION_CREATED")
      end)
    end
  end
  local function fill()
    P.items = {
      { id = 1, count = 5, unit = 10, commodity = true, locs = { { bag = 0, slot = 1, count = 5 } } },
      { id = 2, count = 3, unit = 10, commodity = true, locs = { { bag = 0, slot = 2, count = 3 } } },
    }
    P.ticked[1], P.ticked[2] = true, true
  end
  fill()
  AX.PostClick()
  eq(posts, 1, "the click posts the first")
  eq(P.batch, true, "post all running")
  runTimers()
  eq(posts, 2, "the next follows on its own")
  eq(P.batch, false, "post all ends when nothing is ticked")
  -- a timed post that never lands: stop, and clicks post one each from then on
  fill()
  lands = false
  advance(10)
  AX.PostClick()
  runTimers()
  eq(posts, 4, "one by click, one timed")
  eq(P.batch, false, "stopped")
  eq(P.blocked, true, "per-click from now on")
  -- a deposit over your gold: nothing is posted, and it says why
  P.blocked = false
  fill()
  advance(10)
  C_AuctionHouse.CalculateCommodityDeposit = function()
    return GetMoney() + 1
  end
  AX.PostClick()
  eq(posts, 4, "not posted without the deposit")
  eq(P.msg:find("deposit", 1, true) ~= nil, true, "says the deposit is short")
  C_AuctionHouse.CalculateCommodityDeposit = nil
  -- the game refuses a post: not counted, still ticked
  AX.PostClick()
  eq(posts, 5, "posted")
  fire("UI_ERROR_MESSAGE", 1, "Not enough money")
  eq(P.msg:find("Not posted", 1, true) ~= nil, true, "the refusal shows")
  eq(P.ticked[1], true, "still ticked")
  eq(P.batch, false, "post all stops")
  -- click-only (the game blocked timers): each click posts the next item at once,
  -- without waiting for the last one to land, and the choice is saved
  advance(11)
  P.blocked = false
  fire("ADDON_ACTION_BLOCKED", "AuctionX")
  P.batch = true
  fire("ADDON_ACTION_BLOCKED", "AuctionX")
  eq(AX.db.settings.postClickOnly, true, "click-only saved")
  eq(P.ClickOnly(), true, "click-only")
  P.blocked = false
  eq(P.ClickOnly(), true, "still click-only from the saved setting")
  fill()
  lands = false
  local before = posts
  AX.PostClick()
  eq(P.batch, false, "no batch when click-only")
  AX.PostClick()
  eq(posts, before + 2, "two clicks, two posts, no wait")
  eq(P.Left(), 0, "both on their way")
  AX.PostClick()
  eq(posts, before + 2, "nothing more to post")
  eq(P.msg:find("waiting", 1, true) ~= nil, true, "says it is waiting for the AH")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  eq(P.ticked[1] == nil and P.ticked[2] == nil, true, "both unticked once up")
  -- items in two stacks: one click per stack, the second goes out without waiting
  local stacks = 0
  C_AuctionHouse.PostItem = function()
    stacks = stacks + 1
  end
  P.items = {
    { id = 3, count = 3, unit = 10, commodity = false, locs = { { bag = 0, slot = 3, count = 2 }, { bag = 0, slot = 4, count = 1 } } },
  }
  P.ticked[3] = true
  AX.PostClick()
  AX.PostNext()
  eq(stacks, 2, "each stack posted")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  eq(P.ticked[3], true, "ticked until the last stack is up")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  eq(P.ticked[3], nil, "unticked when the last is up")
  -- items that don't stack: all of them in one call (multisell), done when the last is up
  local margs
  C_AuctionHouse.PostItem = function(_, _, qty, _, buyout)
    stacks = stacks + 1
    margs = { qty, buyout }
  end
  P.items = {
    {
      id = 6,
      count = 3,
      unit = 50,
      commodity = false,
      locs = { { bag = 1, slot = 1, count = 1 }, { bag = 1, slot = 2, count = 1 }, { bag = 1, slot = 3, count = 1 } },
    },
    { id = 7, count = 1, unit = 10, commodity = true, locs = { { bag = 1, slot = 4, count = 1 } } },
  }
  P.ticked[6], P.ticked[7] = true, true
  stacks = 0
  AX.PostClick()
  eq(stacks, 1, "one call for all three")
  eq(margs[1] == 3 and margs[2] == 50, true, "quantity 3, buyout per auction")
  AX.PostClick()
  eq(stacks, 1, "the next press goes to the next item, not the same one again")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  eq(P.ticked[6], true, "not done after the first auction")
  fire("AUCTION_MULTISELL_UPDATE", 3, 3)
  eq(P.ticked[6], nil, "done when the multisell says all are up")
  eq(P.inflight[1] and P.inflight[1].id, 7, "the commodity is still on its way")
  fire("AUCTION_HOUSE_AUCTION_CREATED")
  eq(#P.inflight, 0, "and then it lands")
  -- the same item with two suffixes: one call only takes copies of the one in the slot
  do
    local available = 2
    C_AuctionHouse.GetAvailablePostCount = function()
      return available
    end
    local function three()
      return {
        {
          id = 6,
          count = 3,
          unit = 50,
          commodity = false,
          locs = { { bag = 1, slot = 1, count = 1 }, { bag = 1, slot = 2, count = 1 }, { bag = 1, slot = 3, count = 1 } },
        },
      }
    end
    P.items, P.ticked[6] = three(), true
    AX.PostClick()
    eq(margs[1], 2, "only as many as the game can take")
    fire("AUCTION_MULTISELL_UPDATE", 2, 2)
    eq(P.ticked[6], true, "still ticked: one is left")
    P.items[1].locs = { { bag = 1, slot = 3, count = 1 } }
    AX.PostClick()
    eq(margs[1], 1, "then the last one")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    eq(P.ticked[6], nil, "all up")
    P.items = three()
    eq(AX.PostCustom(6, 3, 100, 1), 2, "Custom sell too")
    wipe(P.inflight)
    -- Post all waits for the first part, then posts the rest
    P.blocked, AX.db.settings.postClickOnly = false, nil
    P.items, P.ticked[6], available = three(), true, 2
    wipe(timers)
    advance(10)
    AX.PostClick()
    eq(P.batch, true, "post all")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    local t = table.remove(timers)
    advance(t[1])
    t[2]()
    eq(P.batch, true, "still running while the first part goes up")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    P.items[1].locs, margs = { { bag = 1, slot = 3, count = 1 } }, nil
    lands = true
    t = table.remove(timers)
    advance(t[1])
    t[2]()
    eq(margs and margs[1], 1, "the rest follows")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    runTimers()
    eq(P.batch, false, "post all ends")
    C_AuctionHouse.GetAvailablePostCount = nil
    -- Stop, then Post all again at once: the stopped run's timer posts nothing
    lands = false
    fill()
    advance(10)
    AX.PostClick()
    AX.PostClick()
    eq(P.batch, false, "stopped")
    wipe(P.inflight)
    fill()
    P.items[3] = { id = 8, count = 1, unit = 10, commodity = true, locs = { { bag = 0, slot = 9, count = 1 } } }
    P.ticked[8] = true
    AX.PostClick()
    eq(#timers, 2, "the old timer and the new one")
    local at = posts
    timers[1][2]()
    eq(posts, at, "the old one does nothing")
    timers[2][2]()
    eq(posts, at + 1, "the new one posts")
    P.batch = false
    wipe(timers)
    wipe(P.inflight)
    wipe(P.ticked)
  end
  -- the same item with two suffixes is two entries, ticked and posted apart
  do
    local function entry(suffix, slot, unit)
      return {
        id = 6,
        key = "6:" .. suffix,
        suffix = suffix,
        name = "Gloves " .. suffix,
        count = 1,
        unit = unit,
        commodity = false,
        locs = { { bag = 1, slot = slot, count = 1 } },
      }
    end
    wipe(P.inflight)
    P.items = { entry(1, 1, 50), entry(2, 2, 90) }
    P.ticked["6:1"], P.ticked["6:2"] = true, true
    AX.PostStep()
    eq(margs[2], 50, "the first at its price")
    AX.PostStep()
    eq(margs[2], 90, "the second at its own, without waiting")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    eq(P.ticked["6:1"], nil, "the first is up")
    eq(P.ticked["6:2"], true, "the second still on its way")
    fire("AUCTION_HOUSE_AUCTION_CREATED")
    eq(P.ticked["6:2"], nil, "and up")
    eq(AX.PostCustom("6:2", 1, 70, 1), 1, "Sell posts the row clicked")
    eq(P.inflight[1].name, "Gloves 2", "by its full name")
    wipe(P.inflight)
    wipe(P.ticked)
  end
  -- Custom sell: your quantity and price; commodities in one post, items one stack per press
  local cargs
  C_AuctionHouse.PostCommodity = function(_, dur, qty, unit)
    posts = posts + 1
    cargs = { dur, qty, unit }
  end
  P.items = {
    { id = 4, count = 20, unit = 10, commodity = true, locs = { { bag = 0, slot = 5, count = 20 } } },
    { id = 5, count = 3, unit = 10, commodity = false, locs = { { bag = 0, slot = 6, count = 2 }, { bag = 0, slot = 7, count = 1 } } },
  }
  eq(AX.PostCustom(4, 7, 250, 3), 7, "custom commodity post")
  eq(cargs[1] == 3 and cargs[2] == 7 and cargs[3] == 250, true, "at the chosen duration, quantity and price")
  eq(AX.PostCustom(4, 5, 250, 3), 0, "not again while the first is on its way")
  local iargs
  C_AuctionHouse.PostItem = function(_, _, qty, _, buyout)
    iargs = { qty, buyout }
  end
  eq(AX.PostCustom(5, 3, 100, 1), 2, "first stack")
  eq(iargs[1] == 2 and iargs[2] == 200, true, "stack buyout = price x qty")
  eq(AX.PostCustom(5, 1, 100, 1), 1, "then the next stack")
  eq(AX.PostCustom(99, 1, 100, 1), 0, "not in the bags")
  eq(P.ticked[4], nil, "custom posts don't tick")
  C_AuctionHouse.PostItem = nil
  AX.db.settings.postClickOnly, AX.db.settings.postTimerMisses = nil, nil
  wipe(P.inflight)
  P.blocked, P.Rebuild, ItemLocation = false, realRebuild, realLoc
  wipe(P.ticked)
  C_AuctionHouse.PostCommodity = nil
  AuctionHouseFrame = nil
  MOCK_SHOWN = false
end
-- the game's AH window never shows: tucked out of sight while the AH is open
assert(loadfile(ADDON_DIR .. "/Window.lua"))("AuctionX", AX)
do
  MOCK_SHOWN = true
  local ah = CreateFrame()
  local st = {}
  ah.HookScript = function(self, k, fn)
    self.scripts[k] = fn
  end
  ah.SetAlpha = function(_, a)
    st.a = a
  end
  ah.GetNumPoints = function()
    return 0
  end
  -- the terminal asks to hide the game's window before the AH's code has loaded
  eq(AX.TuckAH(true), true, "tuck waits for the AH window")
  AuctionHouseFrame = ah
  fire("AUCTION_HOUSE_SHOW")
  runTimers()
  eq(st.a, 0, "game AH window hidden once it exists")
  eq(AX.AHTucked(), true, "tucked")
  fire("AUCTION_HOUSE_CLOSED")
  eq(st.a, 1, "game AH window back after the AH closes")
  eq(AX.AHTucked(), false, "untucked")
  AuctionHouseFrame = nil
  MOCK_SHOWN = false
end
-- profession windows: out of the panel manager (so they don't close the AH), draggable, spot saved
assert(loadfile(ADDON_DIR .. "/CraftWindow.lua"))("AuctionX", AX)
do
  local realUIParent = UIParent
  UIParent = UIParent or CreateFrame()
  local ts = CreateFrame()
  local attrs, hooks, pts = {}, {}, {}
  ts.GetName = function()
    return "TradeSkillFrame"
  end
  ts.SetAttribute = function(_, k, v)
    attrs[k] = v
  end
  ts.HookScript = function(_, k, fn)
    hooks[k] = fn
  end
  ts.SetPoint = function(_, ...)
    pts = { ... }
  end
  ts.GetPoint = function()
    return "TOPLEFT", nil, "BOTTOMLEFT", 300, 700
  end
  TradeSkillFrame = ts
  local before = #UISpecialFrames
  fire("ADDON_LOADED", "Blizzard_TradeSkillUI")
  eq(attrs["UIPanelLayout-defined"], true, "craft window: layout defined by us")
  eq(attrs["UIPanelLayout-enabled"], false, "craft window: out of the panel manager")
  eq(attrs["UIPanelLayout-area"], nil, "craft window: no panel slot")
  eq(#UISpecialFrames, before + 1, "craft window: Escape still closes it")
  eq(AX.FreeCraftWindow("TradeSkillFrame"), true, "craft window: freed once")
  eq(#UISpecialFrames, before + 1, "craft window: listed once")
  hooks.OnShow(ts)
  eq(pts[1], "TOPLEFT", "craft window: default left spot")
  hooks.OnDragStart(ts)
  hooks.OnDragStop(ts)
  local saved = AX.db.settings.craftWin.TradeSkillFrame
  eq(saved.point == "TOPLEFT" and saved.relPoint == "BOTTOMLEFT" and saved.x == 300 and saved.y == 700, true, "craft window: spot saved")
  pts = {}
  hooks.OnShow(ts)
  eq(pts[1] == "TOPLEFT" and pts[3] == "BOTTOMLEFT" and pts[4] == 300 and pts[5] == 700, true, "craft window: opens where you left it")
  AX.ResetCraftWindows()
  eq(AX.db.settings.craftWin, nil, "craft window: reset clears the spot")
  SlashCmdList.AUCTIONX("craftwin reset")
  TradeSkillFrame, UIParent = nil, realUIParent
  -- the profession book's rank bars (HIGH on a MEDIUM window) stay over the book page once the window is HIGH
  local pf, bar, card = CreateFrame(), CreateFrame(), CreateFrame()
  local strata, lvl = "MEDIUM", 3
  pf.GetFrameStrata = function()
    return strata
  end
  pf.SetFrameStrata = function(_, s)
    strata = s
  end
  pf.GetChildren = function()
    return card
  end
  card.GetChildren = function()
    return bar
  end
  card.GetFrameStrata = pf.GetFrameStrata
  card.GetFrameLevel = function()
    return 101
  end
  bar.GetChildren = function() end
  bar.GetFrameStrata = function()
    return "HIGH"
  end
  bar.GetParent = function()
    return card
  end
  bar.GetFrameLevel = function()
    return lvl
  end
  bar.SetFrameLevel = function(_, l)
    lvl = l
  end
  pf.GetName = function()
    return "ProfessionsFrame"
  end
  ProfessionsFrame = pf
  AX.FreeCraftWindow("ProfessionsFrame")
  eq(#AX.liftedKids.ProfessionsFrame, 1, "profession book: rank bar found")
  eq(lvl, 121, "profession book: rank bar lifted over its card")
  ProfessionsFrame = nil
end
-- The terminal (AuctionX/Terminal): every file loads, and login runs without errors
do
  local errors = {}
  geterrorhandler = function()
    return function(e)
      errors[#errors + 1] = tostring(e)
    end
  end
  local toc = assert(io.open(ADDON_DIR .. "/AuctionX.toc")):read("*a")
  local n = 0
  for line in toc:gmatch("[^\r\n]+") do
    local file = line:match("^Terminal\\(.+%.lua)$")
    if file then
      local chunk = assert(loadfile(ADDON_DIR .. "/Terminal/" .. (file:gsub("\\", "/"))))
      local ok, err = pcall(chunk, "AuctionX", AX)
      if not ok then
        errors[#errors + 1] = file .. ": " .. tostring(err)
      end
      n = n + 1
    end
  end
  eq(n > 40, true, "terminal files listed in the toc")
  AuctionXTerminalDB = { kept = 1 } -- the old saved variable moves into AuctionXDB.terminal
  fire("ADDON_LOADED", "AuctionX")
  eq(AuctionXDB.terminal.kept, 1, "terminal data moved into AuctionXDB")
  eq(AuctionXTerminalDB, nil, "old terminal saved variable cleared")
  eq(AX.Terminal.db, AuctionXDB.terminal, "terminal reads AuctionXDB.terminal")
  fire("PLAYER_LOGIN")
  runTimers()
  for _, e in ipairs(errors) do
    print("  terminal error: " .. e)
  end
  eq(#errors, 0, "terminal loads without errors")
  eq(type(AX.Terminal.UI), "table", "terminal UI module")
  eq(SLASH_AXTERMINAL1, "/axt", "terminal slash command")
  -- themes: eleven, Classic by default, a pick recolors the accent everywhere and is saved
  do
    local T = AX.Terminal
    eq(#T.THEMES, 11, "Classic plus ten themes")
    eq(T.Theme().key, "classic", "Classic by default")
    eq(T.FindTheme("3").key, "midnight", "theme by number")
    eq(T.FindTheme("Gold & Steel").key, "goldsteel", "theme by name")
    eq(T.FindTheme("nope"), nil, "unknown theme")
    -- text drawn in the accent follows the theme; text recolored since keeps its color
    local function fs(r, g, b)
      local o = setmetatable({ c = { r, g, b } }, {
        __index = function()
          return function() end
        end,
      })
      function o:GetTextColor()
        return self.c[1], self.c[2], self.c[3]
      end
      function o:SetTextColor(r2, g2, b2)
        self.c = { r2, g2, b2 }
      end
      return o
    end
    local parent = {
      CreateFontString = function()
        return fs(0, 0, 0)
      end,
    }
    local W = T.Widgets
    local heading = W.Text(parent, 12, T.colors.gold)
    local green = W.Text(parent, 12, T.colors.gold)
    green:SetTextColor(0.4, 0.78, 0.38)
    T.ApplyTheme("midnight", true)
    eq(T.settings.theme, "midnight", "theme saved")
    eq(T.colors.gold[3], 1, "accent is Midnight's blue")
    eq(AX.UI.PALETTE.accent[3], 1, "AuctionX pages' accent follows")
    eq(AX.UI.PALETTE.accentFill[4], 0.3, "accent fill keeps its alpha")
    eq(heading.c[3], 1, "accent text recolored")
    eq(green.c[1], 0.4, "recolored text left alone")
    eq(T.hex.gold, "ff8cd1ff", "accent hex for chat colors")
    T.ThemeCommand("classic")
    eq(T.settings.theme, nil, "Classic saves as nil")
    eq(T.colors.gold[1] == 1 and T.colors.gold[2] == 0.82 and T.colors.gold[3] == 0, true, "Classic is the game's gold")
    eq(heading.c[2], 0.82, "accent text back to gold")
    -- 2.x saved the /ax window's theme in AX.db.settings: carried over once
    AX.db.settings.theme = "ember"
    fire("ADDON_LOADED", "AuctionX")
    eq(T.settings.theme, "ember", "2.x theme carried over")
    T.ApplyTheme("classic", true)
    AX.db.settings.theme = nil
  end
  -- candles: hours with no scan carry the last close as grey filler candles
  local H = AX.Terminal.History
  local hh = {}
  for _, p in ipairs({ { 0, 500 }, { 3 * 3600, 600 } }) do
    hh[#hh + 1] = p[1]
    hh[#hh + 1] = p[2]
    for _ = 3, H.STRIDE do
      hh[#hh + 1] = 0
    end
  end
  local cs = H.CandleSeries({ h = hh }, 3600, 0)
  eq(#cs, 4, "two candles and two fillers")
  eq(cs[2].fill and cs[2].c, 500, "filler carries the last close")
  eq(cs[4].o, 500, "the next candle opens at the carried close")
  -- outliers: one stray 5-copper listing among scans at ~6s every 15 minutes
  hh = {}
  for k = 0, 23 do
    local price = (k == 12) and 5 or (k >= 18 and 2000 or 600 + k)
    for _, v in ipairs({ k * 900, price, 3000, 0 }) do
      hh[#hh + 1] = v
    end
  end
  local stray = 12 * H.STRIDE + 1
  eq(H.Outlier(hh, stray), true, "a 5c scan among 6s scans is an outlier")
  eq(H.Bad(hh, stray), true, "and left out of prices")
  eq(H.Outlier(hh, 11 * H.STRIDE + 1), false, "its neighbours are not")
  eq(H.Outlier(hh, 18 * H.STRIDE + 1), false, "a real jump (6s to 20s) is kept")
  eq(H.Outlier(hh, 23 * H.STRIDE + 1), false, "and stays kept")
  local fc = H.CandleSeries({ h = hh }, 6 * 3600, 0)
  eq(fc[1].lo, 600, "filtered candle's low skips the stray listing")
  local rc = H.CandleSeries({ h = hh }, 6 * 3600, 0, true)
  eq(rc[1].lo, 5, "Show raw keeps it")
  -- out of time order (a merged point dated later than the next scans) and a 22nd-century
  -- point: each slot still gets exactly one candle, and the bad point is dropped
  local base = time() - 10 * 3600
  hh = {}
  for _, p in ipairs({ { 0, 500 }, { 3 * 3600, 510 }, { 1800, 520 }, { 3600 + 5, 530 }, { 2 ^ 32, 999 } }) do
    for _, v in ipairs({ base + p[1], p[2], 10, 0 }) do
      hh[#hh + 1] = v
    end
  end
  local oit = { h = hh, seen = base + 2 ^ 32, mkt = 999 }
  local oc = H.CandleSeries(oit, 3600, 0)
  local slots = {}
  for k, c in ipairs(oc) do
    eq(slots[c.t], nil, "one candle per slot (" .. k .. ")")
    slots[c.t] = true
    if k > 1 then
      eq(c.t > oc[k - 1].t, true, "candles in time order")
    end
  end
  eq(#oit.h, 4 * H.STRIDE, "future point dropped")
  eq(oit.seen, base + 3 * 3600, "latest price taken from what's left")
  eq(oit.mkt, 510, "and its price")
  local _, again = H.Repair(oit.h, time())
  eq(again, false, "a repaired history needs nothing more")
  -- a scan recorded after a merged point that is later than it lands in order
  local rr = { items = { [7] = { h = { base, 500, 10, 0, time() + 600, 510, 10, 0 } } } }
  H.Record(rr, 7, time(), 520, 520, 10, 1)
  eq(rr.items[7].h[5], time(), "scan slotted in before the later point")
  eq(H.Merge({ items = {} }, 8, { { time() + 2 ^ 32, 500, 1 } }, { fine = true }), 0, "future points never merge")
  -- the axis fits the usual range, so a raw 5c wick can't flatten the chart
  local CV = AX.Terminal.ChartView
  local axis = {}
  for k = 0, 9 do
    axis[#axis + 1] = { t = k * 3600, o = 600, c = 610, hi = 620, lo = (k == 5) and 5 or 590 }
  end
  local fhi, flo = CV.FitRange(axis, 0, 10 * 3600, 3600, 620, 5)
  eq(flo, 590, "axis bottom ignores a stray 5c wick")
  eq(fhi, 620, "axis top unchanged")
  for k = 6, 9 do
    axis[k + 1].c, axis[k + 1].hi = 2000, 2000
  end
  fhi, flo = CV.FitRange(axis, 0, 10 * 3600, 3600, 2000, 5)
  eq(fhi, 2000, "a real move (4 of 10 closes) keeps the full range")
  -- market price: a stray cheap head isn't the price; a real cheap run before a wall is
  eq(H.MarketPrice({ 5, 1, 600, 3000 }, 3001), 600, "one 5c unit under 3,000 at 6s")
  eq(H.MarketPrice({ 100, 100, 5000, 10000 }, 10100), 100, "100 at 1s under a 50s wall")
  -- AuctionX history points: a summary's stray lowest is left out, ladders get the market price
  eq(AX.Terminal.AXHistory.PointPrice(5, 675), nil, "lowest 5c, median 6s75: left out")
  eq(AX.Terminal.AXHistory.PointPrice(590, 600), 590, "normal lowest kept")
  eq(AX.Terminal.AXHistory.PointPrice(5, 590, { { 590, 476 }, { 5, 1 }, { 585, 200 } }), 585, "ladder: market price, stray head dropped")
  -- AuctionX's history reaches the terminal: shared database points and saved scans
  local T = AX.Terminal
  AuctionX_History = { t = 1, houses = { [AX.HouseKey()] = { [7777] = "tos3i8,a0,5,a0;5k0,b4,3,b4" } } }
  T.db.axHistoryT, T.db.axScanT = nil, nil
  T.AXHistory:Run()
  T.AXHistory.worker.scripts.OnUpdate(T.AXHistory.worker)
  local it = T:Market("home").items[7777]
  eq(it and #it.h, 2 * T.History.STRIDE, "two history points merged")
  eq(it.h[2], 360, "first point's price")
  eq(it.shared, nil, "not marked as a guildmate's")
  eq(T.db.axHistoryT, 1, "history version remembered")
  T.AXHistory:Run()
  eq(T.AXHistory.running, false, "nothing new: no second pass")
  AuctionX_History = nil
  -- AuctionX's own full scans count as the market's scans (the header said "0 scans")
  do
    local AH = T.AXHistory
    local base = 1700000000
    local scans = {}
    for k = 1, 6 do
      scans[k] = { t = base + k * 86400, kind = "full", items = { [1] = "x", [2] = "y" } }
    end
    scans[7] = { t = base + 6 * 86400 + 120, kind = "watch", items = {} }
    local realm, db = { items = {}, lastScan = 0, scans = 0 }, {}
    eq(AH.CountFullScans(realm, scans, db), 6, "fresh install: all six stored full scans counted")
    eq(realm.scans, 6, "six scans")
    eq(realm.lastScan, base + 6 * 86400, "last scan = newest full scan")
    eq(realm.lastFull, base + 6 * 86400, "last full scan")
    eq(realm.fullItems, 2, "items in the last full scan")
    eq(AH.CountFullScans(realm, scans, db), 0, "nothing counted twice")
    scans[8] = { t = base + 6 * 86400 + 300, kind = "full", items = {} }
    eq(AH.CountFullScans(realm, scans, db), 0, "the same scan read twice (within 10 min): not counted")
    eq(AH.Counted(base + 6 * 86400 + 100, db), true, "the terminal's copy sees it was counted")
    eq(AH.Counted(base + 9 * 86400, db), false, "a later scan wasn't")
    local old, odb = { items = {}, lastScan = base, scans = 4 }, {}
    eq(AH.CountFullScans(old, scans, odb), 0, "existing install: stored scans already counted by the terminal")
    eq(old.scans, 4, "count unchanged")
    scans[9] = { t = base + 9 * 86400, kind = "full", items = {} }
    eq(AH.CountFullScans(old, scans, odb), 1, "a new core scan afterwards is counted")
  end
  -- Money: a loss reads as one, not as wrapped-around silver
  eq(AX.Money(-150), "-1s 50c", "negative silver")
  eq(AX.Money(-25), "-25c", "negative copper")
  eq(AX.Money(-1234567), "-123g 45s 67c", "negative gold")
  eq(AX.Money(10203), "1g 02s 03c", "positive unchanged")

  -- expiries aren't sales; a jump in price needs two scans
  eq(T.History.Expired(10, 0, 1800), 10, "under 30 min left, 30 min later: all expired")
  eq(T.History.Expired(0, 8, 1800), 0, "30 min to 2 h left, 30 min later: none yet")
  -- Chart Buy: n at the cheapest listings, others' only
  local lv = { { price = 10, qty = 5, own = 2 }, { price = 12, qty = 4, own = 0 }, { price = 20, qty = 50, own = 0 } }
  local q, cost, top = T.Ladder.ForQty(lv, 6)
  eq(q, 6, "six found")
  eq(cost, 3 * 10 + 3 * 12, "cheapest first, own skipped")
  eq(top, 12, "highest price paid")
  q = T.Ladder.ForQty(lv, 100)
  eq(q, 57, "only what is listed")
  -- 3.20.30: Max (what your gold buys) and limit orders
  eq(#T.Ladder.UnderLimit(lv, 12), 2, "limit 12: the 10 and 12 levels")
  eq(T.Ladder.UnderLimit(lv, nil), lv, "no limit: every level")
  eq(T.Ladder.MaxAffordable(lv, 3 * 10 + 4 * 12 + 2 * 20 + 5, nil), 9, "3 at 10, 4 at 12, 2 at 20 (5c left over)")
  eq(T.Ladder.MaxAffordable(lv, 100000, 12), 7, "limit 12: only the two cheap levels")
  eq(T.Ladder.MaxAffordable(lv, 25, nil), 2, "2 at 10 and not one at 12")
  eq(T.Ladder.MaxAffordable(lv, 0, nil), 0, "no gold")
  -- Chart Buy / ladder loads: a refresh only refreshes the AH's current search
  do
    local L, CA = T.Ladder, C_AuctionHouse
    local wasOpen, refreshed, started = T.ahOpen, 0, nil
    T.ahOpen = true
    CA.RefreshCommoditySearchResults = function()
      refreshed = refreshed + 1
    end
    CA.StartCommoditiesPurchase = function(id, n)
      started = { id, n }
    end
    CA.ConfirmCommoditiesPurchase = function() end
    CA.CancelCommoditiesPurchase = function() end
    wipe(L.live)
    wipe(L.sent)
    L.current = nil
    L.order = nil
    commodity[8831] = { { unitPrice = 3156, quantity = 56, numOwnerItems = 0 }, { unitPrice = 3200, quantity = 234, numOwnerItems = 0 } }
    calls.search = nil
    eq(L:Load(8831), true, "first load sent")
    eq(calls.search, 8831, "first load is a search")
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
    eq(L:Live(8831) ~= nil, true, "listings live")
    eq(L.current, 8831, "current search remembered")
    -- something else searched since (a scan, the cart): a refresh would get no answer
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
    calls.search = nil
    L:Load(8831)
    eq(calls.search, 8831, "another item searched since: a new search, not a refresh")
    eq(refreshed, 0, "no refresh sent")
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
    calls.search = nil
    L:Load(8831)
    eq(refreshed, 1, "still the current search: a refresh")
    -- that refresh is never answered: a click inside ANSWER sends nothing, after it a search
    L:Load(8831)
    eq(refreshed, 1, "nothing stacked on a request on its way")
    advance(L.ANSWER + 1)
    L:Load(8831)
    eq(calls.search, 8831, "unanswered refresh: the next load searches")
    -- listings gone stale: Buy still starts at once (the game's quote is the price)
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
    advance(L.LIVE + 1)
    eq(L:Live(8831), nil, "listings stale")
    local ok = L:Buy(8831, nil, 20)
    eq(ok, true, "Buy with a stale ladder starts the purchase")
    eq(started and started[2], 20, "asks the game to price 20")
    eq(L.order.est, 20 * 3156, "estimate from the last ladder")
    L:Cancel()
    -- more than the old ladder showed: the game decides
    started = nil
    eq(L:Buy(8831, nil, 500), true, "stale ladder short: still asks the game")
    eq(started and started[2], 500, "asks for 500")
    eq(L.order.est, nil, "no estimate")
    L:Cancel()
    -- live listings that are short: say so instead
    fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
    local ok2, why = L:Buy(8831, nil, 500)
    eq(ok2, false, "live and short: not started")
    eq(why ~= nil and why:find("Only 290") ~= nil, true, "says how many")
    -- 3.20.30 limit order: only what is listed at or under the limit, the quote checked
    started = nil
    local ok3, why3 = L:Buy(8831, nil, 500, 3000)
    eq(ok3, false, "limit under every listing: not started")
    eq(why3 ~= nil and why3:find("at or under") ~= nil, true, "says nothing at or under the limit")
    eq(L:Buy(8831, nil, 500, 3156), true, "limit at the cheapest: starts")
    eq(started and started[2] <= 290, true, "only what is at or under the limit")
    fire("COMMODITY_PRICE_UPDATED", 3200, 3200 * started[2])
    eq(L.order, nil, "a quote over the limit: cancelled, nothing bought")
    -- live listings go into the item's history: the cheap ones that sold are gone from
    -- the price and the depth (Refresh / Market Depth click on the Chart page)
    do
      local realm = T:Market("home")
      local itl = realm.items[8831]
      eq(itl ~= nil and itl.d ~= nil and itl.d[1], 3156, "live depth recorded")
      eq(itl.qty, 290, "listed now")
      advance(60)
      commodity[8831] = { { unitPrice = 6000, quantity = 200, numOwnerItems = 0 } }
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(itl.mkt, 6000, "a jump in live price shows at once (no second scan needed)")
      eq(itl.d[1], 6000, "sold-out level gone from the depth")
      eq(itl.qty, 200, "listed now after the sale")
      -- (from the order books: every unit at the old cheaper levels is gone, so all 290 sold;
      -- the 200 at 6000 are new listings)
      eq(itl.h[#itl.h], 290, "est. sold from the drop")
      local n = #itl.h
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(#itl.h, n, "same second: no second point")
      local wasFull = CA.HasFullCommoditySearchResults
      CA.HasFullCommoditySearchResults = function()
        return false
      end
      advance(60)
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(#itl.h, n, "partial results not recorded")
      CA.HasFullCommoditySearchResults = wasFull
      realm.items[8831] = nil
    end
    -- 3.23.0: the Chart keeps its item live (automatic loads every AUTO_EVERY s), asks for
    -- every page of listings, and an automatic load goes into history once a RECORD_EVERY
    do
      local realm = T:Market("home")
      wipe(L.sent)
      wipe(L.asked)
      wipe(L.recorded)
      L.order = nil
      T.Scanner.state = "idle"
      commodity[8831] = { { unitPrice = 5000, quantity = 10, numOwnerItems = 0 } }
      calls.search = nil
      eq(L:AutoLoad(8831), true, "an automatic load is sent")
      eq(L.auto[8831], true, "marked automatic")
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      local n = #realm.items[8831].h
      eq(L:AutoLoad(8831), false, "not again inside AUTO_EVERY")
      advance(L.AUTO_EVERY + 1)
      eq(L:AutoLoad(8831), true, "again after AUTO_EVERY")
      commodity[8831] = { { unitPrice = 4900, quantity = 12, numOwnerItems = 0 } }
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(#realm.items[8831].h, n, "automatic load inside RECORD_EVERY: not a new history point")
      eq(L:Live(8831).levels[1].price, 4900, "but the live ladder has it")
      advance(L.RECORD_EVERY)
      L:AutoLoad(8831)
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(#realm.items[8831].h, n + 4, "after RECORD_EVERY: recorded")
      -- not while a purchase waits, a full scan runs or the setting is off
      advance(L.AUTO_EVERY + 1)
      L.order = { id = 8831, state = "ready" }
      eq(L:AutoLoad(8831), false, "not during a purchase")
      L.order = nil
      T.Scanner.state = "waiting"
      eq(L:AutoLoad(8831), false, "not during a full scan")
      T.Scanner.state = "idle"
      T.settings.chartLive = false
      eq(L:AutoLoad(8831), false, "off with /axt chartlive off")
      T.settings.chartLive = nil
      do -- not while the Watch scan, the Cart or Quick Buy needs the AH
        local watching, cart, quick = AX.IsWatchRunning, AX.CartBusy, T.QuickBuy.Busy
        local yes = function()
          return true
        end
        AX.IsWatchRunning = yes
        eq(L:AutoLoad(8831), false, "not during a Watch scan")
        AX.IsWatchRunning, AX.CartBusy = watching, yes
        eq(L:AutoLoad(8831), false, "not during a Cart purchase")
        AX.CartBusy, T.QuickBuy.Busy = cart, yes
        eq(L:AutoLoad(8831), false, "not during a Quick Buy purchase")
        T.QuickBuy.Busy = quick
      end
      eq(L:AutoLoad(8831), true, "on by default")
      -- a partial page: the rest is asked for (same load), and the full set is recorded
      local more, full = 0, false
      local wasFull, wasMore = CA.HasFullCommoditySearchResults, CA.RequestMoreCommoditySearchResults
      CA.HasFullCommoditySearchResults = function()
        return full
      end
      CA.RequestMoreCommoditySearchResults = function()
        more = more + 1
      end
      L.auto[8831] = nil
      advance(60)
      n = #realm.items[8831].h
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(more, 1, "partial results: the next page asked for")
      eq(#realm.items[8831].h, n, "partial: not recorded yet")
      full = true
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(more, 1, "full: no more pages")
      eq(#realm.items[8831].h, n + 4, "full set recorded")
      full = false
      L.more[8831] = L.MORE_PAGES
      fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
      eq(more, 1, "MORE_PAGES at most per load")
      CA.HasFullCommoditySearchResults, CA.RequestMoreCommoditySearchResults = wasFull, wasMore
      realm.items[8831] = nil
      L.auto[8831] = nil
    end
    commodity[8831] = nil
    wipe(L.live)
    wipe(L.sent)
    L.current = nil
    T.ahOpen = wasOpen
  end
  -- 3.24.3: a full-scan request the server doesn't answer is sent again (one sent as the
  -- AH opens is dropped)
  do
    local S = T.Scanner
    local wasOpen = T.ahOpen
    local was = { T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate }
    local function resendTimer()
      for i = #timers, 1, -1 do
        if timers[i][1] == S.RESEND_EVERY then
          return table.remove(timers, i)
        end
      end
    end
    T.ahOpen = true
    S.state = "idle"
    wipe(timers)
    T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate = now - 3600, now - 3600, now - 3600
    calls.replicate = 0
    S:Start(false)
    eq(S.state, "waiting", "scan asked")
    eq(calls.replicate, 1, "one request")
    local t = resendTimer()
    advance(t[1])
    t[2]()
    eq(calls.replicate, 2, "no answer: asked again")
    eq(S.state, "waiting", "still waiting")
    t = resendTimer()
    advance(S.GIVE_UP)
    t[2]()
    eq(S.state, "idle", "an automatic scan gives up after GIVE_UP")
    S:Start(false)
    eq(calls.replicate, 2, "inside the 15 minutes: no automatic request")
    -- time counted on the last visit doesn't bring the first request forward
    S.auto.acc = 4.9
    S:Opened()
    eq(S.auto.acc, 0, "counted anew when the AH opens")
    S.state, S.readyWait = "starting", now
    S:Closed()
    eq(S.state == "idle" and S.readyWait == nil, true, "a scan waiting to start ends with the AH")
    S.state = "idle"
    wipe(timers)
    T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate = was[1], was[2], was[3]
    T.ahOpen = wasOpen
  end
  -- 3.25.1: closing the AH before the full scan arrives doesn't count as a scan
  do
    local S = T.Scanner
    local wasOpen, wasList = T.ahOpen, replicate
    local realm = T:Market("home")
    local was = { T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate, realm.lastScan, realm.scans }
    local function timer(s)
      for i = #timers, 1, -1 do
        if timers[i][1] == s then
          return table.remove(timers, i)[2]
        end
      end
    end
    local function open()
      T.ahOpen = true
      S:Opened()
    end
    local function close()
      T.ahOpen = false
      S:Closed()
    end
    local old = now - 3600
    wipe(timers)
    replicate = {}
    S.state = "idle"
    T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate = old, old, old
    calls.replicate = 0
    open()
    timer(S.OPEN_DELAY)()
    eq(calls.replicate, 1, "asked on open")
    local first = now
    advance(1)
    close()
    eq(S.state, "idle", "not waiting after the close")
    eq(S:CooldownLeft(), 0, "an unanswered request starts no countdown")
    eq(AX.FullScanWait(), 0, "nor in the Crafts window")
    eq(realm.lastScan, was[4], "no scan recorded")
    -- the next visit asks again, on its own timer only
    wipe(timers)
    open()
    local stale = timer(S.OPEN_DELAY)
    close()
    open()
    stale()
    eq(calls.replicate, 1, "the first visit's timer doesn't ask in the second")
    timer(S.OPEN_DELAY)()
    eq(calls.replicate, 2, "the next visit asks again")
    -- unanswered to the end: the countdown runs from the first request
    advance(S.GIVE_UP)
    timer(S.RESEND_EVERY)()
    eq(S.state, "idle", "gave up")
    eq(S:CooldownLeft(), first + S.COOLDOWN - now, "15 minutes from the first request")
    eq(AX.db.replicateUnanswered, nil, "forgotten once given up")
    -- answered, then closed with the list gone before it is read: not a scan either
    T.db.lastScanRequest, AX.db.lastReplicate = old, old
    S:Start(false)
    replicate = { { id = 2771, name = "Tin Ore", count = 20, buyout = 2380 } }
    fire("REPLICATE_ITEM_LIST_UPDATE")
    eq(S.state, "processing", "the answer is read")
    replicate = {}
    close()
    S.worker.scripts.OnUpdate(S.worker)
    eq(S.state, "idle", "reading stopped")
    eq(realm.lastScan, was[4], "an empty list isn't saved as a scan")
    eq(realm.scans, was[5], "or counted")
    eq(S:CooldownLeft(), S.COOLDOWN, "the answered request did use the 15 minutes")
    AX.db.replicateUnanswered = nil
    wipe(timers)
    replicate = wasList
    T.db.lastScanRequest, T.db.lastFullScan, AX.db.lastReplicate = was[1], was[2], was[3]
    T.ahOpen = wasOpen
  end
  -- Chart Buy on a non-commodity (a recipe): the game never quotes those, so the item is
  -- searched and each Buy click buys one listing, cheapest first, others' only
  do
    local L, CA = T.Ladder, C_AuctionHouse
    local wasOpen = T.ahOpen
    local saved = {
      CA.GetItemCommodityStatus,
      CA.GetNumItemSearchResults,
      CA.GetItemSearchResultInfo,
      CA.PlaceBid,
      CA.SendSearchQuery,
      CA.StartCommoditiesPurchase,
    }
    T.ahOpen = true
    L.order = nil
    wipe(L.live)
    wipe(L.sent)
    Enum.ItemCommodityStatus = { Item = 1, Commodity = 2 }
    CA.GetItemCommodityStatus = function(id)
      return id == 13517 and 1 or 2
    end
    local started, bids, searched = nil, {}, nil
    CA.StartCommoditiesPurchase = function(id, n)
      started = { id, n }
    end
    CA.SendSearchQuery = function(key)
      searched = key.itemID
    end
    local results = {
      { auctionID = 11, buyoutAmount = 499, quantity = 1 },
      { auctionID = 12, buyoutAmount = 499, quantity = 1 },
      { auctionID = 13, buyoutAmount = 450, quantity = 1, containsOwnerItem = true },
      { auctionID = 14, buyoutAmount = 840, quantity = 1 },
    }
    CA.GetNumItemSearchResults = function()
      return #results
    end
    CA.GetItemSearchResultInfo = function(_, i)
      return results[i]
    end
    CA.PlaceBid = function(id, amount)
      bids[#bids + 1] = { id, amount }
    end
    T.GetItemInfoInstant = T.GetItemInfoInstant or function() end
    eq(L.IsCommodity(13517), false, "a recipe is not a commodity")
    eq(L:Buy(13517, nil, 2), true, "Buy 2 of a recipe starts")
    eq(started, nil, "no commodity quote asked (it would always be unavailable)")
    eq(searched, 13517, "the item is searched instead")
    eq(L.order.state, "pricing", "waiting for the listings")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L.order.state, "ready", "listings planned")
    eq(#L.order.list, 2, "two listings, own one skipped")
    eq(L.order.quote.total, 998, "quote: both cheapest listings")
    eq(L:Live(13517) ~= nil and L:Live(13517).listed, 4, "item listings are live on the ladder")
    eq(L:Confirm(), true, "first Buy click")
    eq(#bids, 1, "one listing per click")
    eq(bids[1][1] == 11 and bids[1][2], 499, "cheapest listing at its buyout")
    eq(L:Confirm(), false, "no second bid while one is on its way")
    fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 11)
    eq(L.order and L.order.state, "ready", "the next listing waits for a click")
    eq(L.order.quote.total, 499, "quote: what is left")
    L:Confirm()
    eq(bids[2][1], 12, "second listing")
    fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 12)
    eq(L.order, nil, "order done")
    -- clicking a ladder level buys every listing up to that price
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L:Buy(13517, 2), true, "level click starts")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(#L.order.list, 2, "only listings at or under the level's price")
    -- a failed purchase lets the order go
    L:Confirm()
    fire("AUCTION_HOUSE_SHOW_ERROR")
    eq(L.order, nil, "failed: order cleared")
    -- all gone by the time the search answers
    eq(L:Buy(13517, nil, 1), true, "starts")
    results = {}
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L.order, nil, "nothing to buy: order cleared")
    -- a card (doesn't stack): the game groups its 7 same-priced listings into one row
    local realStack = L.StackSize
    L.StackSize = function()
      return 1
    end
    results = { { auctionID = 21, buyoutAmount = 69899, quantity = 7 } }
    bids = {}
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L:Buy(13517, nil, 2), true, "Buy 2 of a grouped row starts")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L.order and L.order.state, "ready", "a grouped row is planned, not 'gone'")
    eq(L.order.qty, 2, "two of its seven")
    eq(L.order.quote.total, 2 * 69899, "at the unit price")
    L:Confirm()
    eq(bids[1][1] == 21 and bids[1][2], 69899, "one listing per click, at its unit price")
    searched = nil
    results = { { auctionID = 22, buyoutAmount = 69899, quantity = 6 } }
    fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 21)
    eq(searched, 13517, "the row is looked up again for the next listing's id")
    eq(L.order and L.order.state, "pricing", "waiting for it")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L.order and L.order.qty, 1, "one left to buy")
    L:Confirm()
    eq(bids[2][1] == 22 and bids[2][2], 69899, "the second from the fresh row")
    fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 22)
    eq(L.order, nil, "both bought: done")
    -- an item that stacks: a stack bigger than wanted is offered whole, never split
    L.StackSize = function()
      return 20
    end
    results = { { auctionID = 31, buyoutAmount = 100, quantity = 5 } }
    bids = {}
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L:Buy(13517, nil, 2), true, "Buy 2 from a stack starts")
    fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 13517 })
    eq(L.order and L.order.qty, 5, "the whole stack of 5")
    eq(L.order.list[1].whole, true, "and the quote says so")
    L:Confirm()
    eq(bids[1][2], 500, "bought whole")
    L.order = nil
    L.StackSize = realStack
    -- gear: a plain search only matches the item without a random suffix, so "Gauntlets of
    -- the Whale" was missing; the by-item search lists every suffix
    do
      local realInstant, realSell, realReady = T.GetItemInfoInstant, CA.SendSellSearchQuery, CA.IsThrottledMessageSystemReady
      T.GetItemInfoInstant = function(id)
        return id, nil, nil, nil, nil, id == 990010 and 4 or 9
      end
      CA.IsThrottledMessageSystemReady = nil
      CA.GetItemCommodityStatus = function()
        return 1
      end
      local realKey = CA.MakeItemKey
      CA.MakeItemKey = function(id)
        return { itemID = id, itemLevel = 40, itemSuffix = 7, battlePetSpeciesID = 0 }
      end
      local sold
      CA.SendSellSearchQuery = function(key)
        sold = key
      end
      local whale = "|cff1eff00|Hitem:990010:0:0:0:0:0:1000:0|h[Gauntlets of the Whale]|h|r"
      searched = nil
      eq(L:Load(990010), true, "gear loads")
      eq(searched, nil, "not with the plain search")
      eq(sold and sold.itemID, 990010, "with the by-item search")
      eq(sold.itemLevel == 0 and sold.itemSuffix, 0, "item level and suffix cleared")
      results = { { auctionID = 41, buyoutAmount = 120000, quantity = 1, containsOwnerItem = true, itemLink = whale } }
      fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
      eq(L:Live(990010).listed, 1, "your suffixed listing shows")
      eq(L:Live(990010).levels[1].own, 1, "as yours")
      results = { { auctionID = 42, buyoutAmount = 90000, quantity = 1, itemLink = whale } }
      sold = nil
      wipe(L.live)
      eq(L:Buy(990010, nil, 1), true, "Buy starts")
      eq(sold and sold.itemID, 990010, "Buy searches every suffix too")
      fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
      eq(L.order.list[1].link, whale, "the order knows which suffix it buys")
      L:Cancel()
      L.StackSize = function()
        return 1
      end
      results = { { auctionID = 43, buyoutAmount = 90000, quantity = 3, itemLink = whale } }
      L:Buy(990010, nil, 1)
      fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
      eq(L.order.list[1].link, whale, "also out of a grouped row")
      L:Cancel()
      L.StackSize = realStack
      -- the Cart searches the same way, and says which suffix it buys
      do
        local realMax, realShown, realNum, realInfo = AX.CartMax, AuctionHouseFrame, CA.GetNumItemSearchResults, CA.GetItemSearchResultInfo
        AuctionHouseFrame, MOCK_SHOWN = AuctionHouseFrame or CreateFrame(), true
        AX.CartMax = function()
          return 100000
        end
        results = { { auctionID = 44, buyoutAmount = 90000, quantity = 1, itemLink = whale } }
        wipe(AX.CartItems())
        AX.CartAdd(990010, 1)
        CA.IsThrottledMessageSystemReady = function()
          return true
        end
        searched, sold = nil, nil
        AX.CartStep()
        eq(searched, nil, "Cart: not the plain search")
        eq(sold and sold.itemID, 990010, "Cart: every suffix")
        fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
        eq(AX.cartBuy.phase, "ready", "Cart: found")
        assert(AX.cartBuy.msg:find("Gauntlets of the Whale", 1, true), AX.cartBuy.msg)
        wipe(AX.CartItems())
        AX.CartStep()
        eq(AX.cartBuy.phase, nil, "Cart: idle again")
        AX.CartMax, AuctionHouseFrame, MOCK_SHOWN = realMax, realShown, false
        CA.GetNumItemSearchResults, CA.GetItemSearchResultInfo = realNum, realInfo
        CA.IsThrottledMessageSystemReady = nil
      end
      -- per suffix: the lowest by someone else, out of a whole search
      do
        local owl = "|cff1eff00|Hitem:990010:0:0:0:0:0:2000:0|h[Gauntlets of the Owl]|h|r"
        results = {
          { auctionID = 51, buyoutAmount = 70000, quantity = 1, itemLink = whale, containsOwnerItem = true },
          { auctionID = 52, buyoutAmount = 80000, quantity = 1, itemLink = whale },
          { auctionID = 53, buyoutAmount = 30000, quantity = 1, itemLink = owl },
        }
        AX.SearchItem(990010, {}, true)
        fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
        eq(AX.SuffixPrice(990010, 1000), 80000, "its own suffix's lowest, not yours, not the Owl's")
        eq(AX.SuffixPrice(990010, 2000), 30000, "the Owl's")
        local realm = T:Market(T.ahMarket or "home")
        realm.sfx = realm.sfx or {}
        realm.sfx[990010] = { [3000] = { n = "Gauntlets of the Bear", mkt = 55000, min = 20000, qty = 1, seen = now - 60 } }
        eq(AX.SuffixPrice(990010, 3000), 55000, "not listed in the newer search: what it last went for")
        realm.sfx[990010][3000].seen = now + 1
        eq(AX.SuffixPrice(990010, 3000), 20000, "a newer full scan has it: its lowest")
        realm.sfx[990010] = nil
        -- one row per suffix in the bags, each at its own price
        local realBag, realSlots, realStatus = C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, AX.LastBag
        local bag = { whale, owl, whale }
        AX.LastBag = function()
          return 0
        end
        C_Container.GetContainerNumSlots = function()
          return 3
        end
        C_Container.GetContainerItemInfo = function(_, slot)
          return { itemID = 990010, stackCount = 1, quality = 2, hyperlink = bag[slot] }
        end
        local list = AX.BagItems()
        eq(#list, 2, "two suffixes, two rows")
        eq(list[1].key == "990010:1000" and list[1].count == 2 and list[1].unit == 80000, true, "the Whale: two at 80000")
        eq(list[2].key == "990010:2000" and list[2].count == 1 and list[2].unit == 30000, true, "the Owl: one at 30000")
        eq(list[1].name, "Gauntlets of the Whale", "by its full name")
        C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, AX.LastBag = realBag, realSlots, realStatus
        -- none listed: only our own search for every suffix can say so
        results = {}
        advance(60)
        fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 990010, itemSuffix = 0 })
        eq(AX.latest[990010].gone, nil, "someone's search of one suffix says nothing about the rest")
        AX.SearchItem(990010, {}, true)
        fire("ITEM_SEARCH_RESULTS_UPDATED", sold)
        eq(AX.latest[990010].gone, true, "sold out")
      end
      searched, sold = nil, nil
      L:Load(13517)
      eq(searched, 13517, "a recipe keeps the plain search")
      eq(sold, nil, "only")
      T.GetItemInfoInstant, CA.SendSellSearchQuery, CA.IsThrottledMessageSystemReady = realInstant, realSell, realReady
      CA.MakeItemKey = realKey
      CA.GetItemCommodityStatus = function(id)
        return id == 13517 and 1 or 2
      end
    end
    -- commodities still go through the game's quote
    eq(L:Buy(8831, nil, 5), true, "commodity starts")
    eq(started and started[2], 5, "commodity quote asked")
    eq(L.order.item, nil, "commodity order")
    L:Cancel()
    CA.GetItemCommodityStatus, CA.GetNumItemSearchResults, CA.GetItemSearchResultInfo, CA.PlaceBid, CA.SendSearchQuery, CA.StartCommoditiesPurchase =
      saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
    Enum.ItemCommodityStatus = nil
    wipe(L.live)
    wipe(L.sent)
    L.order = nil
    T.ahOpen = wasOpen
  end
  -- search suggestions: names holding the text, those starting with it first
  AX.db.items[990001] = { n = "Big Zqxite" }
  AX.db.items[990002] = { n = "Zqxite Ore" }
  AX.db.items[990003] = { n = "Another Zqxite" }
  T.GetItemInfoInstant = T.GetItemInfoInstant or function() end
  local m = T:MatchItems("zqx", 2)
  eq(#m, 2, "capped")
  eq(m[1].name, "Zqxite Ore", "starts-with first")
  eq(m[2].name, "Another Zqxite", "then alphabetical")
  eq(#T:MatchItems("z", 5), 0, "one letter: none")
  AX.db.items[990001], AX.db.items[990002], AX.db.items[990003] = nil, nil, nil
  -- Back / Forward: pages and charted items, like a browser
  local UI = T.UI
  local realShow, shown = UI.Show, {}
  UI.Show = function(self, tab)
    self.current = tab
    shown[#shown + 1] = tab
    self:Note(tab)
  end
  UI.hist, UI.histI = {}, 0
  UI:Show("ax:crafts")
  T.ChartTab.itemID = 2771
  UI:Show("chart")
  UI:Show("chart") -- same page and item: no new step
  eq(#UI.hist, 2, "two steps")
  UI:Go(-1)
  eq(shown[#shown], "ax:crafts", "back to Crafts")
  eq(UI.histI, 1, "one step back")
  UI:Go(-1)
  eq(UI.histI, 1, "nothing before the first")
  UI:Go(1)
  eq(shown[#shown], "chart", "forward to the chart")
  eq(T.ChartTab.itemID, 2771, "of that item")
  UI:Go(-1)
  UI:Show("overview")
  eq(#UI.hist, 2, "a new page drops the forward steps")
  UI.Show = realShow
end
-- The whole terminal window builds in one go, every page with it (3.14.1: the Chart
-- page used a global AX that doesn't exist, which stopped every page after it building)
do
  local UI = AX.Terminal.UI
  local errs = {}
  local realHandler = geterrorhandler
  geterrorhandler = function()
    return function(e)
      errs[#errs + 1] = tostring(e)
    end
  end
  local VERBS = { "Set", "Get", "Is", "Has", "Can", "Create", "Register", "Unregister", "Enable", "Disable", "Show", "Hide", "Hook" }
  for _, v in ipairs({ "Clear", "Lock", "Unlock", "Start", "Stop", "Add", "Raise", "Lower", "Click", "Insert", "Scroll" }) do
    VERBS[#VERBS + 1] = v
  end
  for _, v in ipairs({ "Update", "Refresh", "Highlight", "Unhighlight" }) do
    VERBS[#VERBS + 1] = v
  end
  local function isMethod(k)
    for _, v in ipairs(VERBS) do
      if k:sub(1, #v) == v then
        return true
      end
    end
    return false
  end
  -- sizes and the like come back as numbers while the window lays itself out
  local realIndex = frameMeta.__index
  frameMeta.__index = function(_, k)
    if type(k) == "string" and (k:find("Width$") or k:find("Height$") or k:find("Scale$") or k:find("Level$")) then
      return function()
        return 100
      end
    end
    if k == "GetText" then
      return function()
        return ""
      end
    end
    -- child pieces of the game's templates (NineSlice, Text...) aren't there: methods only
    if type(k) == "string" and not isMethod(k) then
      return nil
    end
    return realIndex(_, k)
  end
  local hadParent = UIParent
  UIParent = UIParent or CreateFrame("Frame")
  local ok, err = pcall(UI.Build, UI)
  UIParent = hadParent
  frameMeta.__index = realIndex
  geterrorhandler = realHandler
  eq(ok, true, "terminal window builds: " .. tostring(err))
  for _, e in ipairs(errs) do
    print("  build error: " .. e)
  end
  eq(#errs, 0, "no page fails to build")
  for _, key in ipairs({
    "home",
    "browse",
    "overview",
    "chart",
    "loot",
    "pnl",
    "craft",
    "auctions",
    "ax",
    "post",
    "disenchanting",
    "flips",
    "itemflips",
    "ledger",
  }) do
    eq(type(UI.tabs[key]), "table", "page built: " .. key)
  end
  eq(UI.tabs.chart, AX.Terminal.ChartTab.frame, "the Chart page is its own frame")
  -- 3.23.0: Market Depth lists every level (it scrolls), and the header shows the live price
  do
    local T = AX.Terminal
    local CT, L = T.ChartTab, T.Ladder
    local wasOpen, wasID = T.ahOpen, CT.itemID
    T.ahOpen = true
    CT.itemID = 8831
    local levels = {}
    for i = 1, 30 do
      levels[i] = { price = 1000 + i, qty = i == 3 and 500 or 10, own = 0 }
    end
    L.live[8831] = { t = GetTime(), levels = levels, listed = 790 }
    CT.frame.depthList.GetHeight = function()
      return 240
    end
    CT.frame.depthList.Refresh = function() end -- (mock rows can't be drawn)
    local priceText
    local realPrice = CT.frame.price
    CT.frame.price = {
      SetText = function(_, t)
        priceText = t
      end,
    }
    CT:DrawDepth(T:Item(8831))
    eq(#CT.ladder, 30, "every live level on the ladder")
    eq(CT.frame.depthList.count, 30, "the depth list holds all 30")
    eq(CT.depthCum[30], 790, "running total over every level")
    eq(CT.depthWall, 3, "the wall")
    eq(priceText ~= nil and priceText:find("10g") == nil and priceText ~= "", true, "header shows the live cheapest")
    CT.frame.depthList:ScrollTo(100)
    eq(CT.frame.depthList.offset, 30 - CT.frame.depthList.visible, "scrolls to the last level")
    local row = { SetText = function() end }
    local texts = {}
    local function fs()
      return {
        SetText = function(_, t)
          texts[#texts + 1] = t
        end,
        SetTextColor = function() end,
      }
    end
    row.price, row.qty, row.cum = fs(), fs(), fs()
    row.bar = { SetWidth = function() end, SetColorTexture = function() end }
    row.mine = { SetShown = function() end }
    CT:FillDepthRow(row, 30)
    eq(row.index, 30, "row 30 fills (no cut-off at 10)")
    CT.frame.price = realPrice
    L.live[8831] = nil
    T.ahOpen, CT.itemID = wasOpen, wasID
  end
  -- the Chart's fallback: the item's own scans since midnight, as an estimate
  do
    local T = AX.Terminal
    local d0 = date("*t", now)
    local mid = time({ year = d0.year, month = d0.month, day = d0.day, hour = 0 })
    local it = { h = { mid - 3600, 100, 50, 5, mid + 60, 100, 40, 10 } }
    local est, ex = T.ChartTab.SoldToday(7790, it, mid + 120)
    eq(est, 10, "only today's scan counts")
    eq(ex, false, "an estimate")
  end
  -- the Chart's Buy/Sell pane is always there: Buy by default, Sell from Custom sell
  do
    local CT = AX.Terminal.ChartTab
    local realDraw = CT.DrawDepth
    CT.DrawDepth = function() end -- (the mock frames have no sizes)
    eq(CT.sell ~= nil, true, "Buy/Sell pane built")
    eq(CT.sell.st.mode, "Buy", "pane starts on Buy")
    -- Undercut: 1c under the cheapest listing that isn't yours
    local lvls = { { price = 12897, qty = 3, own = 3 }, { price = 12900, qty = 5, own = 1 } }
    eq(CT.UndercutPrice(lvls, 12897), 12899, "own listings skipped")
    eq(CT.UndercutPrice({ { price = 500, qty = 2, own = 2 } }, 500), nil, "all yours: nothing to undercut")
    eq(CT.UndercutPrice({}, 12800), 12799, "no depth: the lowest listing less 1c")
    eq(CT.UndercutPrice(nil, nil), nil, "nothing known")
    eq(CT.SoldText(2, false), "|cff9e998f2|r", "estimate: whole number, no tilde")
    eq(CT.SoldText(2.6, true), "3", "rounded")
    eq(CT.SoldText(nil), "-", "unknown")
    CT.itemID = 2771
    CT:PaneItem(2771)
    eq(CT.sell.st.id, 2771, "pane follows the item")
    CT:SetMode("Sell")
    eq(CT:Selling(), true, "Sell mode: depth clicks price the post")
    CT:SetMode("Buy")
    eq(CT:Selling(), false, "Buy mode: depth clicks buy")
    -- the summary: labels left, values right, notes under them
    local sum = CT.sell.buyF.sum
    local got = {}
    for k, fs in ipairs(sum.rows) do
      fs.l.SetText = function(_, t)
        got["l" .. k] = t
      end
      fs.r.SetText = function(_, t)
        got["r" .. k] = t
      end
    end
    sum.notes.SetText = function(_, t)
      got.n = t
    end
    sum:Set({ { "Total (2)", "9999g 99s 99c" }, { "Up to", "5g" } }, { "a note" })
    eq(got.l1 .. "|" .. got.r1, "Total (2)|9999g 99s 99c", "summary row 1: label | value")
    eq(got.l2 .. "|" .. got.r2, "Up to|5g", "summary row 2")
    eq(got.l3 .. "|" .. got.r3, "|", "unused rows cleared")
    eq(got.n, "a note", "summary notes")
    CT.itemID = nil
    CT.DrawDepth = realDraw
  end
  -- the item's Profile draws every panel (3.20.1: FI.LowestNow was missing and it stopped
  -- after "Market")
  do
    local CT = AX.Terminal.ChartTab
    local home = AX.Terminal:Market("home")
    local now = time()
    local h = {}
    for k = 1, 12 do
      h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = now - (13 - k) * 3600, 10000, 5, 0
    end
    home.items[990201] = { h = h, mkt = 10000, min = 9500, seen = now - 60, qty = 5 }
    eq(AX.Terminal.LowestNow(home.items[990201]), 9500, "lowest listing now")
    eq(AX.Terminal.LowestNow({ qty = 0 }), false, "none listed")
    local ok, err = pcall(CT.DrawProfile, CT, 990201)
    eq(ok, true, "Profile drew without an error: " .. tostring(err))
    home.items[990201] = nil
  end
  -- no terminal file may lean on a global AX: there isn't one in the game
  local toc = assert(io.open(ADDON_DIR .. "/AuctionX.toc")):read("*a")
  for line in toc:gmatch("[^\r\n]+") do
    local file = line:match("^Terminal\\(.+%.lua)$")
    if file then
      local src = assert(io.open(ADDON_DIR .. "/Terminal/" .. (file:gsub("\\", "/")))):read("*a")
      local uses = src:find("%f[%w_]AX%.") or src:find("%f[%w_]AX%[")
      local declares = src:find("local%s+AX%s*=") or src:find("local%s+[%w_]+%s*,%s*AX%s*=")
      eq(not uses or declares ~= nil, true, "Terminal/" .. file .. " declares its local AX")
    end
  end
end

-- Terminal updates (2026-12-04): order-book sales, bait warning, deal categories, value price
do
  local T = AX.Terminal
  local H = T.History
  -- 100 at 1g and 50 at 2g; next scan: 70 left at 1g, the 2g level gone (cancelled)
  eq(H.BoughtFromDepth({ 10000, 100, 20000, 50 }, 150, { 10000, 70 }, 70), 30, "only the cheap end counts as sold")
  -- all of it gone: everything counts
  eq(H.BoughtFromDepth({ 10000, 100 }, 100, nil, 0), 100, "sold out: all bought")
  eq(H.BoughtFromDepth(nil, 100, { 10000, 70 }, 70), nil, "no book: unknown")
  eq(type(T.Sell.Bait), "function", "bait check exists")
  eq(T.Sell.Bait(nil, 100), false, "no item: no bait")
  eq(type(T.ValuePrice), "function", "value price exists")
  eq(type(T.Ledger.Reconcile), "function", "P&L check exists")
  eq(T.UI.tabs.worth ~= nil, true, "Net Worth page built")
end

-- Disenchanting page (Terminal/DEShop.lua + Terminal/UI/Disenchanting.lua)
do
  local T = AX.Terminal
  local S, DE = T.DEShop, T.Disenchant
  eq(type(S), "table", "Disenchanting finder")
  eq(type(T.DisenchantingTab), "table", "Disenchanting page module")
  local realm = {
    lastScan = 100000,
    items = {
      [101] = { min = 5000, seen = 100000, dt = 100000, d = { 5000, 2, 9000, 1, 20000, 3 } }, -- cheap green
      [102] = { min = 100000, seen = 100000 }, -- dearer than its value
      [103] = { min = 100, seen = 10 }, -- not in the latest scan
      [104] = { min = 100, seen = 100000 }, -- not gear
    },
  }
  local saved = {
    Realm = T.Realm,
    CutRate = T.CutRate,
    Instant = T.GetItemInfoInstant,
    Info = T.GetItemInfo,
    Band = DE.Band,
    Value = DE.Value,
    Per = DE.ItemsPerDay,
    Oldest = DE.OldestPrice,
    TSM = T.TSM.Price,
  }
  T.Realm = function()
    return realm
  end
  T.CutRate = function()
    return 0.05
  end
  T.GetItemInfoInstant = function(id)
    return id, nil, nil, "INVTYPE_CHEST", nil, id == 104 and 7 or 4
  end
  T.GetItemInfo = function(id)
    return "Item " .. id, nil, 2, 25, 20
  end
  DE.Band = function()
    return { key = "2-20-a", quality = 2, level = 20, weapon = false }, true
  end
  DE.Value = function()
    -- dust priced by you, essence not (TSM fills it in), shard by you
    local parts = {
      { id = 10940, chance = 0.75, qty = 5, price = 1000 },
      { id = 10998, chance = 0.20, qty = 1.5 },
      { id = 10978, chance = 0.04, qty = 1, price = 50000 },
    }
    return 5750, false, parts
  end
  DE.ItemsPerDay = function()
    return 3, 10940, {}
  end
  DE.OldestPrice = function()
    return nil
  end
  T.TSM.Price = function(_, id)
    return id == 10998 and 4000 or nil
  end

  local v, parts = S.Value(101)
  eq(v, 0.75 * 5 * 1000 + 0.2 * 1.5 * 4000 + 0.04 * 50000, "value takes TSM for the unpriced essence")
  eq(parts[2].tsm, true, "essence marked as TSM-priced")
  -- one disenchant: 5 dust = 4750 after the cut (under 5000), essence 5700, shard 47500
  eq(math.abs(S.WinChance(parts, 5000, 0.05) - 0.24) < 1e-9, true, "win chance counts essence and shard only")

  local rows = S:Find(100000)
  eq(#rows, 1, "only the cheap green in the latest scan")
  local r = rows[1]
  local worth = 6950 * 0.95
  eq(r.id, 101, "row item")
  eq(r.price, 5000, "buy at the cheapest")
  eq(r.units, 2, "two listed under the value")
  eq(#r.levels, 2, "the listing under the value kept (price, quantity) for the margin filter")
  eq(math.abs(r.profit - (worth - 5000) * 2) < 1e-6, true, "expected profit on both")
  eq(r.pace, 3, "mats pace carried")
  eq(r.level, 20, "required level")

  -- a disenchant that failed for low skill blocks gear from that item level up
  T.db.deSkillBlock = { [30] = 58 }
  eq(S.Blocked(25, 58), false, "lower level: fine")
  eq(S.Blocked(32, 58), true, "that level up: blocked")
  eq(S.Blocked(32, 75), false, "skill went up: fine again")
  T.db.deSkillBlock = nil

  T.Realm, T.CutRate, T.GetItemInfoInstant, T.GetItemInfo = saved.Realm, saved.CutRate, saved.Instant, saved.Info
  DE.Band, DE.Value, DE.ItemsPerDay, DE.OldestPrice, T.TSM.Price = saved.Band, saved.Value, saved.Per, saved.Oldest, saved.TSM
end
-- Cancel button on the Auctions page (Terminal/Auctions.lua A:Cancel)
do
  local T = AX.Terminal
  local A = T.Auctions
  local wasOpen, wasMarket = T.ahOpen, T.ahMarket
  local sent = {}
  local savedCancel, savedCan = C_AuctionHouse.CancelAuction, C_AuctionHouse.CanCancelAuction
  C_AuctionHouse.CancelAuction = function(aid)
    sent[#sent + 1] = aid
  end
  C_AuctionHouse.CanCancelAuction = function(aid)
    return aid ~= 99
  end
  local e = { id = 2771, n = "Tin Ore", q = 20, buy = 2360, aid = 42, m = "home" }
  T.ahOpen = false
  local ok, why = A:Cancel(e)
  eq(ok, false, "no cancel away from the AH")
  eq(why:find("Open the Auction House") ~= nil, true, "says to open the AH")
  eq(#sent, 0, "nothing sent away from the AH")
  T.ahOpen, T.ahMarket = true, "neutral"
  eq((A:Cancel(e)), false, "no cancel at the other AH")
  T.ahMarket = "home"
  eq((A:Cancel({ sold = true, aid = 1 })), false, "no cancel of a sold auction")
  eq((A:Cancel({ aid = 99, m = "home" })), false, "game says it can't be cancelled")
  eq((A:Cancel(e)), true, "cancel sent")
  eq(sent[1], 42, "cancelled by its auction number")
  eq(A.Cancelling(e), true, "row shows it's going through")
  eq(#sent, 1, "one click, one cancel")
  C_AuctionHouse.CancelAuction, C_AuctionHouse.CanCancelAuction = savedCancel, savedCan
  T.ahOpen, T.ahMarket = wasOpen, wasMarket
end
-- Auctions page auto refresh (UI/Auctions.lua T:AutoRefresh): one owned-list query every
-- 15 s, only while the page is visible at the AH and the setting is on
do
  local T = AX.Terminal
  local P, A = T.AuctionsTab, T.Auctions
  local wasOpen, wasFrame, wasQ, wasBusy = T.ahOpen, P.frame, A.queryT, A.cancelBusy
  local savedQuery = C_AuctionHouse.QueryOwnedAuctions
  local savedOwner = GetOwnerAuctionItems
  GetOwnerAuctionItems = nil
  local queries = 0
  C_AuctionHouse.QueryOwnedAuctions = function()
    queries = queries + 1
  end
  local visible = true
  P.frame = {
    IsVisible = function()
      return visible
    end,
  }
  A.queryT, A.cancelBusy = nil, nil
  T.ahOpen = false
  eq(P:AutoRefresh(100), false, "no query away from the AH")
  T.ahOpen = true
  eq(P:AutoRefresh(100), true, "first query when the page shows at the AH")
  A.queryT = 100
  eq(P:AutoRefresh(110), false, "not again inside 15 s")
  eq(P:AutoRefresh(115), true, "again after 15 s")
  A.queryT = 115
  visible = false
  eq(P:AutoRefresh(200), false, "page hidden: stops")
  visible = true
  A.cancelBusy = true
  eq(P:AutoRefresh(200), false, "waits while a cancel is going through")
  A.cancelBusy = nil
  T.settings.autoRefreshAuctions = false
  eq(P:AutoRefresh(200), false, "off with /axt autorefresh off")
  T.settings.autoRefreshAuctions = nil
  eq(queries, 2, "two queries sent")
  C_AuctionHouse.QueryOwnedAuctions, GetOwnerAuctionItems = savedQuery, savedOwner
  T.ahOpen, P.frame, A.queryT, A.cancelBusy = wasOpen, wasFrame, wasQ, wasBusy
end
-- Light away from the AH (3.18.0): frame timers only at the AH, no bag post list out in
-- the world, the usual price kept per item, Net Worth's log without per-item tables
do
  local T = AX.Terminal
  -- a frame given to OnlyAtAH runs only while the AH is open
  local shown
  local f = {
    SetShown = function(_, v)
      shown = v
    end,
    Show = function()
      shown = true
    end,
    Hide = function()
      shown = false
    end,
  }
  local wasOpen = T.ahOpen
  T.ahOpen = false
  T:OnlyAtAH(f)
  eq(shown, false, "AH timer hidden away from the AH")
  T:Fire("FI_AH_OPEN")
  eq(shown, true, "AH timer runs at the AH")
  T:Fire("FI_AH_CLOSED")
  eq(shown, false, "AH timer stops when the AH closes")
  -- bag changes away from the AH only mark the post list stale
  local P = AX.Post
  local savedAH, savedShown, savedChange = AuctionHouseFrame, MOCK_SHOWN, P.onChange
  AuctionHouseFrame, MOCK_SHOWN, P.onChange = nil, false, nil
  P.Rebuild()
  local before = P.items
  fire("BAG_UPDATE_DELAYED")
  eq(P.stale, true, "post list stale after a bag change in the world")
  eq(P.items, before, "post list not rebuilt in the world")
  P.watching = true
  fire("BAG_UPDATE_DELAYED")
  eq(P.stale, nil, "rebuilt while the Post from bags page shows")
  eq(P.items ~= before, true, "new post list")
  P.watching = false
  AuctionHouseFrame, MOCK_SHOWN, P.onChange = savedAH, savedShown, savedChange
  T.ahOpen = wasOpen
  -- the usual price is worked out once per item until its history grows or the hour turns
  local H = T.History
  local realm = T:Market("home")
  local id = 990001
  local t0 = time()
  local h = {}
  for k = 1, 12 do
    local tp = t0 - (13 - k) * 3600
    h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = tp, 10000, 5, 0
  end
  realm.items[id] = { h = h, mkt = 40000, seen = t0 - 60, qty = 5 }
  local calls, real = 0, H.RecentValue
  H.RecentValue = function(...)
    calls = calls + 1
    return real(...)
  end
  local v1 = T:ValuePrice(id, realm)
  local v2 = T:ValuePrice(id, realm)
  eq(v1, 10000, "worth is the usual price under a far higher market")
  eq(v2, v1, "same worth from the kept value")
  eq(calls, 1, "usual price worked out once")
  h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = t0 - 30, 20000, 5, 0
  T:ValuePrice(id, realm)
  eq(calls, 2, "worked out again once the history grows")
  H.RecentValue = real
  realm.items[id] = nil
  -- Net Worth's log totals the same without building the per-item table
  local Pf = T.Portfolio
  for _, who in ipairs(Pf:Characters()) do
    local full, lean = Pf:Character(who, "home"), Pf:Character(who, "home", true)
    eq(lean.total, full.total, "lean total matches for " .. who)
    eq(next(lean.held), nil, "lean: no held table")
  end
end
-- Net Worth fixes (3.18.1): taking an AH mail settles it (no gold counted twice), gold
-- isn't saved as 0 at logout
do
  local T = AX.Terminal
  local A, Pf = T.Auctions, T.Portfolio
  local d = A:Data()
  local saved = d.incoming
  d.incoming = {}
  local sale = A:AddIncoming({ id = 2771, n = "Tin Ore", q = 20, buy = 2000, m = "home" }, time())
  A:AddIncoming({ id = 2771, n = "Tin Ore", q = 5, buy = 600, m = "home" }, time())
  A:AddIncoming({ id = 3576, n = "Tin Bar", q = 1, buy = 100, m = "home" }, nil, true)
  local who = UnitName("player")
  local before = Pf:Character(who, "home").mailGold
  eq(sale.net, 1900, "sale mail: price less the cut")
  -- the gold of the 6s sale taken from the mailbox before it was "due"
  local mail = { inv = "seller", name = "Tin Ore", bid = 600 }
  eq(A:MailTaken(mail), true, "sale mail taken")
  eq(#d.incoming, 2, "that sale is no longer on the way")
  eq(d.incoming[1], sale, "the sale with the same amount went, not the first of the item")
  eq(A:MailTaken(mail), false, "the same mail clicked twice settles one entry")
  eq(Pf:Character(who, "home").mailGold, before - 570, "Net Worth's mail drops by that sale")
  eq(A:MailTaken({ subject = "Auction expired: Tin Bar", item = "Tin Bar" }), true, "returned item taken")
  eq(A:MailTaken({ subject = "Hello", item = "Tin Ore" }), false, "a player's mail settles nothing")
  eq(A:MailTaken({ inv = "buyer", name = "Tin Ore", bid = 2000 }), false, "a purchase settles no sale")
  eq(#d.incoming, 1, "one sale left on the way")
  d.incoming = saved
  -- logout: GetMoney reads 0 then; the gold saved while playing stays
  local home = T:Market("home")
  home.wealth = home.wealth or {}
  home.wealth[who] = home.wealth[who] or {}
  local w = home.wealth[who]
  w.gold = 320000
  local realMoney = GetMoney
  GetMoney = function()
    return 0
  end
  fire("PLAYER_LOGOUT")
  eq(w.gold, 320000, "gold kept at logout")
  GetMoney = realMoney
  -- the bank: something taken out just before walking off is gone from the saved copy
  local L = T.Ledger
  local bank = { [1] = { itemID = 13512, stackCount = 4 }, [2] = { itemID = 3575, stackCount = 60 } }
  local realSlots, realInfo = C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo
  C_Container.GetContainerNumSlots = function(bag)
    return bag == -1 and 2 or 0
  end
  C_Container.GetContainerItemInfo = function(bag, slot)
    return bag == -1 and bank[slot] or nil
  end
  L.bankOpen = true
  L:SnapshotBank()
  eq(home.bank[who].items[13512], 4, "bank copied while open")
  bank[1] = nil -- taken out...
  fire("PLAYERBANKSLOTS_CHANGED")
  fire("BANKFRAME_CLOSED") -- ...and the bank closed before the copy's half second
  eq(home.bank[who].items[13512], nil, "what was taken out isn't left in the bank")
  eq(home.bank[who].items[3575], 60, "the rest stays")
  C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = realSlots, realInfo
end

-- 3.20.28: bag items the client hasn't loaded yet stay listed; Sell / Undercut prices;
-- a right-click on a bag item at the AH opens its chart
do
  local T = AX.Terminal
  local realValid = C_AuctionHouse.IsSellItemValid
  local realCached, realLoad = C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID
  local asked = {}
  local realLoc = ItemLocation
  ItemLocation = {
    CreateFromBagAndSlot = function()
      return {}
    end,
  }
  C_AuctionHouse.IsSellItemValid = function()
    return false
  end
  C_Item.IsItemDataCachedByID = function()
    return false
  end
  C_Item.RequestLoadItemDataByID = function(id)
    asked[#asked + 1] = id
  end
  AX.Post.loading = {}
  local items = AX.BagItems()
  eq(#items, 1, "not loaded yet: still listed")
  eq(asked[1], 2771, "its data asked for")
  AX.BagItems()
  eq(#asked, 1, "asked once")
  C_Item.IsItemDataCachedByID = function()
    return true
  end
  eq(#AX.BagItems(), 0, "loaded and not sellable: left out")
  -- damaged gear: refused by the game, so the pages say why
  do
    local realDur = C_Container.GetContainerItemDurability
    local CT, P = T.ChartTab, AX.Post
    local cur = 27
    local realChange = P.onChange
    P.onChange = nil -- (the mock frames have no sizes)
    C_Container.GetContainerItemDurability = function()
      return cur, 35
    end
    P.Rebuild()
    eq(#P.items, 0, "damaged: not in the list")
    eq((P.damaged[2771] or 0) > 0, true, "damaged: counted")
    eq(T.PostTab.DamagedText(P.damaged):find(AX.ItemName(2771), 1, true) ~= nil, true, "Post from bags names it")
    local realID, realMode, realText = CT.itemID, CT.sell.st.mode, CT.sell.have.SetText
    local said
    CT.sell.have.SetText = function(_, t)
      said = t
    end
    CT.itemID = 2771
    CT:PaneItem(2771)
    CT.sell.st.mode = "Sell"
    CT:SellUpdate()
    eq(said, "damaged", "Sell pane says damaged")
    cur = 35
    P.Rebuild()
    CT:SellUpdate()
    eq(next(P.damaged), nil, "full durability: refused for another reason")
    eq(said, "none in bags", "Sell pane back to none in bags")
    eq(T.PostTab.DamagedText(P.damaged), "", "nothing to repair")
    CT.sell.have.SetText, CT.itemID, CT.sell.st.mode = realText, realID, realMode
    C_Container.GetContainerItemDurability, P.onChange = realDur, realChange
  end
  C_AuctionHouse.IsSellItemValid, C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID = realValid, realCached, realLoad
  ItemLocation = realLoc
  AX.Post.loading = {}
  -- junk (poor quality) is left out
  local realInfo = C_Container.GetContainerItemInfo
  C_Container.GetContainerItemInfo = function()
    return { itemID = 3300, stackCount = 1, quality = 0 }
  end
  eq(#AX.BagItems(), 0, "junk isn't listed")
  C_Container.GetContainerItemInfo = realInfo
  eq(AX.LastBag() >= 4, true, "bags 0-4 at least")
  local PT = T.PostTab
  eq(PT.RowPrice({ unit = 499 }, false), 499, "Sell at the lowest listing")
  eq(PT.RowPrice({ unit = 499 }, true), 498, "Undercut 1c under it")
  eq(PT.RowPrice({ unit = 1 }, true), 1, "never under 1c")
  eq(PT.RowPrice({}, false), nil, "no price, no post")
  local CT = T.ChartTab
  local realOpen, opened = CT.OpenSell, nil
  CT.OpenSell = function(_, id)
    opened = id
  end
  local wasOpen = T.ahOpen
  T.ahOpen = false
  CT.BagRightClick(0, 1)
  eq(opened, nil, "AH closed: nothing")
  T.ahOpen = true
  CT.BagRightClick(0, 1)
  eq(opened, 2771, "AH open: the item's chart")
  -- 3.20.29: the right button coming up over a bag button (the hook alone never fired)
  opened = nil
  CT.BagRightClick(0, 1)
  eq(opened, nil, "the same click seen twice opens once")
  local realTime, realFocus, realFoci = GetTime, GetMouseFocus, GetMouseFoci
  local clock = realTime() + 10
  GetTime = function()
    return clock
  end
  GetMouseFoci = nil
  local btn = {
    GetID = function()
      return 1
    end,
    GetBagID = function()
      return 0
    end,
  }
  GetMouseFocus = function()
    return btn
  end
  fire("GLOBAL_MOUSE_UP", "LeftButton")
  eq(opened, nil, "left button: nothing")
  fire("GLOBAL_MOUSE_UP", "RightButton")
  eq(opened, 2771, "right button over a bag button: the item's chart")
  opened, clock = nil, clock + 10
  btn.GetBagID = nil
  btn.GetParent = function()
    return {
      GetID = function()
        return 0
      end,
    }
  end
  fire("GLOBAL_MOUSE_UP", "RightButton")
  eq(opened, 2771, "a bag addon's button (bag number on the parent)")
  GetTime, GetMouseFocus, GetMouseFoci = realTime, realFocus, realFoci
  T.ahOpen, CT.OpenSell = wasOpen, realOpen
end

-- Gains page (Terminal/UI/Gains.lua): every flip and craft, mats and product kept apart
do
  local T = AX.Terminal
  eq(type(T.GainsTab), "table", "Gains page module")
  eq(T.UI.tabs.gains ~= nil, true, "Gains page built")
  local L = T.Ledger
  local markets = T:Market("home")
  local realRealm = T.Realm -- (an earlier test leaves it stubbed out)
  T.Realm = function()
    return markets
  end
  markets.ledger = markets.ledger or {}
  local saved = markets.ledger.Tester
  local t0 = time() - 600
  markets.ledger.Tester = {
    seen = {},
    entries = {
      { t = t0, k = "buy", i = "Thorium Bar", q = 3, g = 30000, f = 0, v = 2 },
      { t = t0 + 1, k = "buy", i = "Arcane Crystal", q = 1, g = 50000, f = 0, v = 2 },
      { t = t0 + 2, k = "buy", i = "Mithril Bar", q = 2, g = 10000, f = 0, v = 2 },
      { t = t0 + 3, k = "craft", i = "Arcanite Bar", q = 1, r = { { "Thorium Bar", 1, 10000 }, { "Arcane Crystal", 1, 50000 } }, v = 2 },
    },
  }
  local positions = L:Positions(0, "Tester")
  local craft
  for _, g in ipairs(positions) do
    if g.crafted then
      craft = g
    end
  end
  eq(craft ~= nil, true, "the craft is a position")
  eq(table.concat(craft.inList, ","), "Arcane Crystal,Thorium Bar", "full list of what went in")
  eq(table.concat(craft.outList, ","), "Arcanite Bar", "what it made (leftover mats are not a product)")
  eq(craft.name, "Arcane Crystal + Thorium Bar > Arcanite Bar", "short name unchanged")
  local g = T.Portfolio:Gains({ "Tester" })
  local p
  for _, x in ipairs(g.positions) do
    if x.crafted then
      p = x
    end
  end
  eq(p ~= nil and #p.mats, 2, "Gains passes the materials on")
  eq(p.product[1], "Arcanite Bar", "and the product")
  -- the Gains page: every position, sold ones too
  local entries = markets.ledger.Tester.entries
  entries[#entries + 1] = { t = t0 + 4, k = "sale", i = "Arcanite Bar", q = 1, g = 200000, f = 10000, v = 2 }
  local rows = T.GainsTab.Data(0)
  local craftRow, flipRow
  for _, d in ipairs(rows) do
    if d.who == "Tester" and d.crafted then
      craftRow = d
    end
    if d.who == "Tester" and not d.crafted then
      flipRow = d
    end
  end
  eq(craftRow ~= nil, true, "the sold craft is on the Gains page")
  eq(craftRow.proceeds, 190000, "sold for, after the AH cut")
  eq(craftRow.realized, 130000, "made on the bar: 190000 less 60000 of materials")
  eq(craftRow.productText, "Arcanite Bar", "what it made")
  eq(craftRow.matsText, "from Arcane Crystal, Thorium Bar", "from what")
  eq(flipRow ~= nil and flipRow.state, "open", "the unsold buy is open")
  eq(flipRow.productText, "Mithril Bar", "a buy holds what it bought")
  eq(T.Ledger.SentOnly({ status = "closed", sentCost = 5, proceeds = 0, soldCost = 0 }), true, "mailed off whole")
  markets.ledger.Tester = saved
  T.Realm = realRealm
end

-- Bank page (Terminal/UI/Bank.lua): every character's bank, valued like Net Worth
do
  local T = AX.Terminal
  local B = T.BankTab
  eq(type(B), "table", "Bank page module")
  eq(T.UI.tabs.bank ~= nil and T.UI.tabs.bank == B.frame, true, "Bank page built without errors")
  local side = T.UI.sidebar
  eq(side.buttons.bank ~= nil, true, "Bank in the sidebar")
  local home = T:Market("home")
  local savedBank, savedMarket = home.bank, T.market
  T.market = "home"
  local now = time()
  local h = {}
  for k = 1, 12 do
    local tp = now - (13 - k) * 3600
    h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = tp, 10000, 5, 0
  end
  home.items[990101] = { h = h, mkt = 10000, min = 9000, seen = now - 60, qty = 5 }
  home.bank = {
    Tester = { t = now - 100, items = { [990101] = 4, [990102] = 2 }, bound = 1 },
    Alt = { t = now - 200, items = { [990101] = 1 } },
  }
  local d = B:Data("*", "home")
  eq(d.seen, 2, "both banks seen")
  eq(d.units, 7, "units across banks")
  eq(d.unpriced, 1, "item with no price counted as unpriced")
  local worth = T.Portfolio.Worth(990101, 4, "home")
  eq(math.abs(d.groups[1].worth - worth) < 1e-6, true, "valued with Net Worth's function")
  eq(d.groups[1].who, "Tester", "richest bank first")
  eq(math.abs(d.worth - T.Portfolio.Worth(990101, 5, "home")) < 1e-6, true, "total of both banks")
  local one = B:Data("Alt", "home")
  eq(#one.groups, 1, "one character")
  eq(one.units, 1, "only that bank")
  -- 3.20.2: the 7-day change compares usual prices (daily medians), not one point a week
  -- ago; Days to sell waits its turn behind what's listed
  local it = home.items[990101]
  local h2 = {}
  for k = 3, 1, -1 do
    local tp = now - 8 * 86400 - k * 3600
    h2[#h2 + 1], h2[#h2 + 2], h2[#h2 + 3], h2[#h2 + 4] = tp, 5000, 5, 0
  end
  for _, v in ipairs(h) do
    h2[#h2 + 1] = v
  end
  it.h = h2
  eq(B.UsualAt(it, now), 10000, "usual price now")
  eq(B.UsualAt(it, now - 7 * 86400, B.WEEK_SPAN), 5000, "usual price a week ago")
  eq(B.UsualAt(it, now - 30 * 86400), nil, "no history: no price")
  local realSold = B.SoldPerDay
  B.SoldPerDay = function()
    return 3
  end
  local d2 = B:Data("Tester", "home")
  B.SoldPerDay = realSold
  local lab
  for _, r in ipairs(d2.groups[1].rows) do
    if r.id == 990101 then
      lab = r
    end
  end
  eq(math.floor(lab.c7 + 0.5), 100, "doubled since a week ago")
  eq(lab.days, (5 + 4) / 3, "listed + yours over sold a day")
  local w = T.Portfolio.Worth(990101, 4, "home")
  -- a week of sales (21) less the 5 listed ahead leaves 16 >= 4: all of it
  eq(math.abs(d2.week - w) < 1e-6, true, "sells within a week")
  eq(math.abs(d2.change - (w - w / 2)) < 1e-6, true, "change in 7 days from the usual prices")
  local rows = B:Rows(d, true)
  eq(rows[1].group ~= nil, true, "a heading row per character")
  home.bank, T.market = savedBank, savedMarket
  home.items[990101] = nil
end
-- Terminal upstream merge (2026-12-07): new pages, packed history, market price, quick buy
do
  local T = AX.Terminal
  local UI = T.UI
  for _, k in ipairs({ "browse", "darkmoon", "income" }) do
    eq(UI.sidebar.buttons[k] ~= nil, true, k .. " in the sidebar")
  end
  eq(UI.tabs.browse ~= nil and UI.tabs.browse == T.BrowseTab.frame, true, "Browse page built")
  eq(UI.tabs.arbitrage, nil, "Arbitrage page removed (2026-12-18)")
  eq(UI.sidebar.buttons.arbitrage, nil, "and its sidebar entry")
  eq(UI.tabs.darkmoon ~= nil and UI.tabs.darkmoon == T.DarkmoonTab.frame, true, "Darkmoon page built")
  eq(UI.tabs.income ~= nil and UI.tabs.income == T.IncomeTab.frame, true, "Income page built")
  eq(T.Tr("Deals"), "Deals", "English text passes through")

  -- packed history: a round trip keeps every number
  local H = T.History
  local h = { 1700000000, 12345, 20, 0, 1700000900, 12000, 18, 2, 1700001800, 0, 0, 0 }
  local back = H.Unpack(H.Pack(h))
  eq(#back, #h, "packed history keeps its length")
  for i = 1, #h do
    eq(back[i], h[i], "packed history point " .. i)
  end
  eq(H.FirstTime({ hs = H.Pack(h) }), 1700000000, "first time read without unpacking")

  -- market price: a stray cheap head is still dropped, and bait under the usual price too
  eq(H.MarketPrice({ 5, 1, 600, 3000 }, 3001), 600, "one cheap unit under a deep market is left out")
  eq(
    H.MarketPrice({ 100, 5, 1000, 100 }, 105, function()
      return 1000
    end),
    1000,
    "bait under the usual price is left out"
  )
  eq(H.MarketPrice({ 100, 5, 1000, 100 }, 105), 100, "without a usual price the cheap listings stand")

  -- quick buy never buys and confirms from one press
  eq(T.QuickBuy:Mode(), "popup", "quick buy stays in popup mode")
  T.QuickBuy:SetMode("direct")
  eq(T.QuickBuy:Mode(), "popup", "direct mode is refused")
end
-- Terminal upstream merge (2026-12-12): Chart buys / listings bar, Darkmoon prizes, classic
-- disenchant tables, the Looter overlay
do
  local T = AX.Terminal
  local H = T.History
  local G = 10000
  -- stylua: ignore
  local it = {
    h = {
      0, 100 * G, 100, 0, -- before the window: 100 listed at 100g
      3600, 100 * G, 90, 10, -- 10 bought (at 100g)
      18000, 110 * G, 120, 0, -- 30 newly listed at 110g
      21600, 110 * G, 60, 60, -- a scan that missed half: not bought...
      23400, 110 * G, 118, 0, -- ...they're back: not new listings either
      25200, 120 * G, 118, H.DAILY, -- an imported daily point: neither
      27000, 120 * G, 125, 0, -- 7 newly listed at 120g
    },
  }
  local bU, bG, lU, lG = H.Flow(it, 1, 30000)
  eq(bU, 10, "flow: units bought")
  eq(bG, 10 * 100 * G, "flow: gold bought")
  eq(lU, 37, "flow: units newly listed")
  eq(lG, 30 * 110 * G + 7 * 120 * G, "flow: gold newly listed")
  eq(H.Flow(nil, 0, 10), 0, "flow: no history")
  eq(T.ChartTab.frame.flow ~= nil, true, "Chart has the buys / listings bar")

  local DM = T.Darkmoon
  eq(#DM.PRIZES, 10, "ten Darkmoon ticket prizes")
  eq(#DM:Prizes(), 10, "every prize gets a row")

  local data = T.DisenchantData
  eq(data ~= nil and data.loot ~= nil, true, "classic disenchant tables loaded")
  for _, kinds in pairs(data.rules) do
    for _, ranges in pairs(kinds) do
      for _, r in ipairs(ranges) do
        eq(data.loot[r[2]] ~= nil, true, "a disenchant rule points at a table that exists")
      end
    end
  end

  local LT = T.Looter
  local was, ui = T.settings.looter, T.LooterUI
  T.LooterUI = nil -- the overlay's frames need a real client
  LT:Command("on")
  eq(LT:Enabled(), true, "looter on")
  LT:Command("off")
  eq(LT:Enabled(), false, "looter off")
  T.settings.looter, T.LooterUI = was, ui
end
-- Disenchanting page (3.23.1): items loading never search everything again (that asked
-- the game about every unloaded item again and looped); each is valued once and added;
-- a failed or unrelated load does nothing; nothing redraws under the cursor
do
  local T = AX.Terminal
  local DT, S = T.DisenchantingTab, T.DEShop
  local frame, refresh, cache, list = DT.frame, DT.Refresh, DT.cache, DT.list
  local savedRow, savedFind = S.Row, S.Find
  local refreshed, finds = 0, 0
  DT.frame = {
    IsShown = function()
      return true
    end,
  }
  DT.Refresh = function()
    refreshed = refreshed + 1
  end
  S.Find = function()
    finds = finds + 1
    return {}, 0, {}
  end
  S.Row = function(_, id)
    if id == 555 then
      return { id = 555, profit = 1 }, true
    end
    return nil, false
  end
  local c = { key = "k", at = 0, rows = {}, pending = 3, pendingIDs = { [555] = true, [556] = true, [557] = true }, loaded = {} }
  DT.cache = c
  T:Fire("GET_ITEM_INFO_RECEIVED", 557, false)
  eq(DT.gaveUp[557], true, "a failed load is given up on")
  eq(next(c.loaded), nil, "and isn't added")
  T:Fire("GET_ITEM_INFO_RECEIVED", 777, true)
  eq(c.loaded[777], nil, "an item the page isn't waiting for does nothing")
  T:Fire("GET_ITEM_INFO_RECEIVED", 555, true)
  T:Fire("GET_ITEM_INFO_RECEIVED", 556, true)
  T:Fire("GET_ITEM_INFO_RECEIVED", 555, true)
  eq(DT.cache, c, "a waited-for item doesn't throw the search away")
  eq(c.pending, 0, "nothing left to wait for")
  DT:AddLoaded()
  eq(#c.rows, 1, "the loaded item is valued on its own and added once")
  eq(DT.gaveUp[556], true, "one that still doesn't load is given up on")
  eq(finds, 0, "no new search from items loading")
  DT.Refresh = refresh
  -- the cursor over the list: an unasked redraw waits
  local over = true
  DT.list = {
    IsMouseOver = function()
      return over
    end,
  }
  DT.deferred = false
  DT:Refresh()
  eq(DT.deferred, true, "redraw held while the cursor is over the list")
  DT:Refresh()
  eq(DT.deferred, true, "held once (one wait, not one per event)")
  DT.deferred = false
  S.Row, S.Find = savedRow, savedFind
  DT.frame, DT.Refresh, DT.cache, DT.list = frame, refresh, cache, list
  DT.gaveUp[555], DT.gaveUp[556], DT.gaveUp[557] = nil, nil, nil
end
-- Disenchanting units and total profit follow the min margin (3.23.1)
do
  local S = AX.Terminal.DEShop
  local levels = { 1000, 2, 1300, 1, 1500, 4 }
  local u, p = S.Units(levels, 1600, 0)
  eq(u, 7, "every listing under the value")
  eq(p, 600 * 2 + 300 + 100 * 4, "profit on all of them")
  u, p = S.Units(levels, 1600, 0.25)
  eq(u, 2, "only the listings 25%+ under the value")
  eq(p, 1200, "profit on those")
end
-- Home page (2026-12-20): the default page, static so opening the window is instant
do
  local T = AX.Terminal
  local UI = T.UI
  eq(UI.GROUPS[1][2][1][1], "home", "Home is the first sidebar entry")
  eq(UI.tabs.home ~= nil and UI.tabs.home == T.HomeTab.frame, true, "Home page built")
  local browsed = 0
  local realRefresh = T.BrowseTab.Refresh
  T.BrowseTab.Refresh = function()
    browsed = browsed + 1
  end
  local savedCurrent = UI.current
  UI.current = "browse"
  UI:Show()
  eq(UI.current, "home", "opening the window without a page lands on Home")
  eq(browsed, 0, "Browse doesn't load on open")
  UI:Show("browse")
  eq(UI.current, "browse", "a named page still opens")
  local savedShown = MOCK_SHOWN
  MOCK_SHOWN = true
  UI:Show()
  eq(UI.current, "browse", "an open window keeps its page")
  MOCK_SHOWN = savedShown
  T.HomeTab.buttons.chart.scripts.OnClick()
  eq(UI.current, "chart", "Home's buttons open their page")
  T.BrowseTab.Refresh = realRefresh
  UI.current = savedCurrent
end
-- Disenchanting Refresh (3.23.2): one browse search; live prices rework rows, sold-out
-- rows drop and stay dropped for this scan
do
  local T = AX.Terminal
  local DT, S = T.DisenchantingTab, T.DEShop
  local function row(id, price, levels)
    return {
      id = id,
      worth = 2000,
      price = price,
      levels = levels,
      parts = { { id = 10940, chance = 1, qty = 1, price = 3000 } },
    }
  end
  local r = row(1, 1000, { 1000, 2, 1200, 3, 1500, 1 })
  eq(S.ApplyLive(r, 1200, 3, 0.05), true, "still pays at the live price")
  eq(r.price, 1200, "cheapest is the live price")
  eq(r.units, 3, "the cheaper listings were bought; no more units than listed")
  eq(r.profit, 800 * 3, "profit on what's left")
  local r2 = row(2, 1000, { 1000, 1 })
  eq(S.ApplyLive(r2, 1100, 2, 0.05), true, "a new cheapest price")
  eq(r2.levels[1], 1100, "live price leads the ladder")
  eq(r2.units, 1, "units known from the ladder only")
  eq(S.ApplyLive(row(3, 1000, { 1000, 1 }), nil, 0, 0.05), false, "sold out")
  eq(S.ApplyLive(row(4, 1000, { 1000, 1 }), 1995, 1, 0.05), false, "no longer pays")

  local cache, seen, liveAt = DT.cache, DT.seen, DT.liveAt
  DT.seen = {}
  DT.cache = { rows = { row(11, 1000, { 1000, 1 }), row(12, 1000, { 1000, 1 }), row(13, 1000, { 1000, 1 }) } }
  local listed, gone = DT:TakeLive({ [11] = true, [12] = true }, { [11] = { min = 1100, qty = 1 } }, true)
  eq(listed, 1, "one still listed")
  eq(gone, 1, "one sold out")
  eq(#DT.cache.rows, 2, "sold-out row dropped, unasked row kept")
  eq(DT:Seen(12) ~= nil, true, "kept for this scan")
  DT.cache.rows[#DT.cache.rows + 1] = row(12, 1000, { 1000, 1 })
  DT:ApplySeen()
  eq(#DT.cache.rows, 2, "a fresh search doesn't bring the sold-out row back")
  -- an answer without any asked-for item drops nothing (may not match these searches)
  DT.seen = {}
  DT.cache = { rows = { row(21, 1000, { 1000, 1 }) } }
  listed, gone = DT:TakeLive({ [21] = true }, { [999] = { min = 5, qty = 1 } }, true)
  eq(gone, 0, "nothing dropped on an answer that has none of them")
  eq(#DT.cache.rows, 1, "row kept")
  DT.cache, DT.seen, DT.liveAt = cache, seen, liveAt
end
-- Disenchant tables (3.24.2): shields and held-in-off-hand items are armor; epics at 50
-- and under give 3 shards; at a Salvager, +0.5 dust/essence until your own measure it
do
  local T = AX.Terminal
  local DE = T.Disenchant
  eq(DE:ClassicTable(15930, 2, 4, "INVTYPE_HOLDABLE", 56), 10, "off-hand scepter: armor table")
  eq(DE:ClassicTable(15931, 2, 4, "INVTYPE_SHIELD", 53), 9, "shield: armor table")
  eq(DE:ClassicTable(15932, 2, 2, "INVTYPE_WEAPON", 56), 30, "weapon: weapon table")
  local savedInstant, savedInfo = T.GetItemInfoInstant, T.GetItemInfo
  local savedYields, savedSalv, savedLearned = T.db.deYields, T.settings.deSalvager, T.db.deLearned
  local savedExtra = T.db.deSalvagerExtra
  T.db.deYields, T.db.deLearned, T.db.deSalvagerExtra = nil, nil, nil
  T.GetItemInfoInstant = function(id)
    return id, nil, nil, "INVTYPE_CHEST", nil, 4
  end
  T.GetItemInfo = function(id)
    if id == 300002 then
      return "Epic", nil, 4, 45, 40
    end
    return "Green", nil, 2, 55, 50
  end
  DE:ForgetCache()
  local r = DE:ComputeResults(300002)
  eq(r[1][3], 3, "low epic: 3 shards")
  T.settings.deSalvager = true
  r = DE:ComputeResults(300001)
  eq(r[1][3], 4, "Salvager: dust +0.5 (ceiling +1) before it's measured")
  eq(r[2][3], 2, "Salvager: essence +0.5")
  eq(r[3][3], 1, "Salvager: shard unchanged")
  T.settings.deSalvager = false
  -- green weapons of required level 21-25 (item level 26-30): Greater Magic Essence
  T.GetItemInfoInstant = function(id)
    return id, nil, nil, "INVTYPE_RANGED", nil, 2
  end
  T.GetItemInfo = function()
    return "Bow", nil, 2, 27, 22
  end
  local function main(res)
    for _, x in ipairs(res) do
      if x[2] >= 0.7 then
        return x[1], x[2], x[3]
      end
    end
  end
  r = DE:ComputeResults(300003)
  eq(main(r), 10939, "Forever weapon ilvl 27: Greater Magic Essence (by item level now)")
  r = DE:ComputeResults(8183)
  eq(main(r), 10939, "classic weapon ilvl 27: Greater Magic Essence, not Greater Astral")
  -- (3.25.0) green weapons of item level 61+: 2-3 Greater Eternal Essence
  T.GetItemInfo = function()
    return "Blade", nil, 2, 63, 58
  end
  DE:ForgetCache()
  local id, _, q = main(DE:ComputeResults(300004))
  eq(id, 16203, "ilvl 63 weapon: Greater Eternal Essence")
  eq(q, 2.5, "ilvl 63 weapon: 2-3 of it")
  -- (3.25.0) your own disenchants: a few can't swing a row
  T.GetItemInfo = function()
    return "Blade", nil, 2, 58, 53
  end
  DE:ForgetCache()
  local key = DE:Band(300005).key
  eq(key, "t30", "ilvl 58 weapon: table 30")
  T.db.deYields = { t30 = { n = 3, out = { [16204] = { h = 3, q = 4, qh = 3, qq = 4 } } } }
  DE:ForgetCache()
  local chance
  for _, x in ipairs(DE:ComputeResults(300005)) do
    if x[1] == 16203 then
      chance = x[2]
    end
  end
  eq(chance and chance > 0.65, true, "three dusts in a row: essence still about 70%")
  -- plainly contradicted (8+ of yours, never the table's main result): yours alone
  T.db.deYields = { t30 = { n = 10, out = { [16204] = { h = 10, q = 15, qh = 10, qq = 15 } } } }
  DE:ForgetCache()
  r = DE:ComputeResults(300005)
  eq(#r, 1, "contradicted: only what you got")
  eq(r[1][1], 16204, "contradicted: dust")
  eq(r[1][2], 1, "contradicted: every time")
  -- amounts: only disenchants away from a Salvager count (old records have no qh)
  T.db.deYields = { t30 = { n = 2, out = { [16203] = { h = 2, q = 6 } } } }
  DE:ForgetCache()
  _, _, q = main(DE:ComputeResults(300005))
  eq(q, 1.5, "old records: the table's amount")
  -- a disenchant at a Salvager: which material counts, its amount goes to the Salvager's extra
  T.db.deYields, T.db.deSalvagerExtra = nil, nil
  DE:Record("t30", { [16203] = 3 }, { [16203] = 1.5, [16204] = 1.5, [14344] = 1 })
  DE:Record("t30", { [14344] = 1 }, { [16203] = 1.5, [16204] = 1.5, [14344] = 1 })
  eq(T.db.deYields.t30.n, 2, "Salvager disenchants count for the odds")
  eq(T.db.deYields.t30.out[16203].qh, nil, "...not for the amounts")
  eq(T.db.deSalvagerExtra.n, 1, "the essence measured the extra; the shard didn't")
  eq(T.db.deSalvagerExtra.x, 1.5, "1.5 over a normal one")
  local extra, n = DE:SalvagerExtra()
  eq(n, 1, "one measured")
  eq(math.abs(extra - (0.5 * DE.SALVAGER_PRIOR + 1.5) / (DE.SALVAGER_PRIOR + 1)) < 1e-9, true, "blended with players' +0.5")
  DE:Record("t30", { [16203] = 2 })
  eq(T.db.deYields.t30.out[16203].qh, 1, "a normal disenchant sets amounts")
  T.db.deSalvagerExtra = nil
  T.GetItemInfoInstant, T.GetItemInfo = savedInstant, savedInfo
  T.db.deYields, T.settings.deSalvager, T.db.deLearned = savedYields, savedSalv, savedLearned
  T.db.deSalvagerExtra = savedExtra
  DE:ForgetCache()
end
-- Disenchant fallback (3.24.4): the gear that left the bags names the disenchanted item
do
  local DE = AX.Terminal.Disenchant
  eq(DE.Gone({ [1] = 2, [2] = 1 }, { [1] = 1, [2] = 1 }), 1, "one bow fewer: that's it")
  eq(DE.Gone({ [1] = 1, [2] = 1 }, { [1] = 1, [2] = 1 }), nil, "nothing left: unknown")
  eq(DE.Gone({ [1] = 1, [2] = 1 }, {}), nil, "two gone: unknown")
end
-- Salvager aura (3.24.4): any aura with "salvag" in its name, any case
do
  local DE = AX.Terminal.Disenchant
  local saved, savedBuff, until_ = C_UnitAuras, UnitBuff, AX.Terminal.db.salvagerUntil
  AX.Terminal.db.salvagerUntil = nil
  local names = { "Well Fed", "Boosted Disenchanting" }
  C_UnitAuras = {
    GetAuraDataByIndex = function(_, i)
      return names[i] and { name = names[i] } or nil
    end,
  }
  eq(DE:AtSalvager(), true, "Boosted Disenchanting counts")
  names = { "Arcane Salvaging" }
  eq(DE:AtSalvager(), true, "a salvag... aura counts")
  names = { "Well Fed" }
  eq(DE:AtSalvager(), false, "no Salvager aura")
  C_UnitAuras, UnitBuff, AX.Terminal.db.salvagerUntil = saved, savedBuff, until_
end
-- Browse page (2026-12-18): the default page; categories, favorites, search, sort
do
  local T = AX.Terminal
  local B = T.BrowseTab
  eq(T.UI.current ~= nil, true, "window has a current page")
  do -- one PostItem call for several of an item that doesn't stack: that many auctions of one
    local A, realInfo, added = T.Auctions, T.GetItemInfo, nil
    local realAdd = A.AddPosted
    A.AddPosted = function(_, ...)
      added = { ... }
    end
    T.GetItemInfo = function(id)
      return "Tester item", nil, 2, 1, 1, "", "", id == 990201 and 1 or 20
    end
    A:AddItemPost(990201, 3, 500, 0, 31, "Tester item", 2)
    eq(added[2] == 1 and added[3] == 500 and added[5] == 10 and added[6] == 3, true, "3 auctions of 1 at 500, a third of the deposit each")
    A:AddItemPost(990204, 3, 1500, 0, 30, "Tester item", 2)
    eq(added[2] == 3 and added[3] == 1500 and added[5] == 30 and added[6] == 1, true, "a stack of 3 is one auction")
    A.AddPosted, T.GetItemInfo = realAdd, realInfo
  end
  do -- the chart's wheel: closer never zooms out (15 min and 1 h presets are under the 3 h limit)
    local V = { PW = 100, span = 3600, endT = now }
    V.Item, V.Cursor, V.MaxSpan, V.Draw =
      function()
        return {}
      end, function()
        return 50
      end, function()
        return 86400
      end, function() end
    T.ChartView.Zoom(V, 1)
    eq(V.customSpan, 3600, "1 h stays 1 h")
    V.span = 86400 / 2
    T.ChartView.Zoom(V, 1)
    eq(V.customSpan, 86400 / 2 * 0.85, "a longer range zooms in")
  end
  local home = T:Realm()
  local savedInstant, savedInfo = T.GetItemInfoInstant, T.GetItemInfo
  local kinds = {
    [990201] = { 4, 1, "INVTYPE_CHEST", "Zz Cloth Vest", 12 },
    [990202] = { 4, 1, "INVTYPE_ROBE", "Zz Cloth Robe", 20 },
    [990203] = { 4, 2, "INVTYPE_HAND", "Zz Leather Gloves", 8 },
    [990204] = { 7, 5, "", "Zz Linen Cloth", 0 },
    [990206] = { 4, 1, "INVTYPE_FEET", "Zz Cloth Boots", 30 },
  }
  T.GetItemInfoInstant = function(id)
    local k = kinds[id]
    if not k then
      return savedInstant(id)
    end
    return id, nil, nil, k[3], 134400, k[1], k[2]
  end
  T.GetItemInfo = function(id)
    local k = kinds[id]
    if not k then
      return savedInfo(id)
    end
    return k[4], "|Hitem:" .. id .. "|h[" .. k[4] .. "]|h", 1, 10, k[5]
  end
  local saved = {}
  for id in pairs(kinds) do
    saved[id] = home.items[id]
  end
  home.items[990201] = { min = 500, mkt = 700, qty = 3 }
  home.items[990202] = { min = 900, mkt = 800, qty = 1 }
  home.items[990203] = { min = 300, qty = 2 }
  home.items[990204] = { min = 20, qty = 200 }
  home.items[990205] = { mkt = 50, qty = 0 } -- not listed: not shown
  home.items[990206] = { min = 5000, qty = 1 }
  local lastScan = home.lastScan
  home.lastScan = (lastScan or 0) + 1
  B.cache = nil
  local function ids(rows)
    local out = {}
    for _, d in ipairs(rows) do
      if kinds[d.id] then
        out[#out + 1] = d.id
      end
    end
    return table.concat(out, ",")
  end
  B.search = "zz "
  B.category = nil
  B.sortState.sort, B.sortState.dir = "price", 1
  eq(ids(B:Filter()), "990204,990203,990201,990202,990206", "every listed item, cheapest first")
  B.category = "4"
  eq(ids(B:Filter()), "990203,990201,990202,990206", "Armor")
  B.category = "4:1"
  eq(ids(B:Filter()), "990201,990202,990206", "Armor > Cloth")
  B.category = "4:1:INVTYPE_CHEST"
  eq(ids(B:Filter()), "990201,990202", "Cloth > Chest takes robes too")
  B.category = nil
  B.sortState.sort, B.sortState.dir = "level", 1
  eq(ids(B:Filter()), "990204,990203,990201,990202,990206", "by level")
  B.search = "gloves"
  eq(ids(B:Filter()), "990203", "search by name")
  B.search = ""
  -- the category list: Armor opens to its kinds, Cloth to its slots
  B.open = { ["4"] = true, ["4:1"] = true }
  local labels = {}
  for _, n in ipairs(B:Nodes()) do
    labels[n.key or "all"] = n.depth
  end
  eq(labels.all, 0, "All items on top")
  eq(labels.fav, 0, "Favorites")
  eq(labels["4:1"], 1, "Armor > Cloth")
  eq(labels["4:1:INVTYPE_CHEST"], 2, "Cloth > Chest")
  eq(labels["4:2:INVTYPE_HAND"], nil, "a kind with one slot isn't split")
  B.open = {}
  -- favorites: the star, no chat line
  local chatLines, realAdd = 0, DEFAULT_CHAT_FRAME.AddMessage
  DEFAULT_CHAT_FRAME.AddMessage = function()
    chatLines = chatLines + 1
  end
  local wasWatch = home.watch[990203]
  B:ToggleFavorite(990203)
  eq(T.Alerts:IsWatched(990203), true, "starred")
  DEFAULT_CHAT_FRAME.AddMessage = realAdd
  eq(chatLines, 0, "quietly")
  B.category = "fav"
  B.search = "zz "
  eq(ids(B:Filter()), "990203", "favorites only")
  B:ToggleFavorite(990203)
  eq(T.Alerts:IsWatched(990203), false, "unstarred")
  home.watch[990203] = wasWatch
  B.category, B.search = nil, ""
  for id in pairs(kinds) do
    home.items[id] = saved[id]
  end
  home.items[990205] = nil
  home.lastScan = lastScan
  B.cache = nil
  T.GetItemInfoInstant, T.GetItemInfo = savedInstant, savedInfo
end
print("all addon tests passed")

-- Gear Flips (Terminal/GearFlips.lua + Terminal/UI/GearFlips.lua)
do
  local T = AX.Terminal
  local S, F, H = T.GearFlips, T.GearFlipsTab, T.History
  local DAY = 86400
  local now = 1000 * DAY + 43200

  -- the plan: relist at the usual price, or just under what's left
  local n, cost, at, profit = S.Plan({ 1000, 1 }, 10000, 0.05)
  eq(n .. "/" .. cost .. "/" .. at .. "/" .. profit, "1/1000/10000/8500", "one listed: relist at the usual price")
  n, cost, at, profit = S.Plan({ 1000, 1, 1200, 1, 50000, 1 }, 10000, 0.05)
  eq(n .. "/" .. cost .. "/" .. at .. "/" .. profit, "2/2200/10000/16800", "buys both cheap ones, not the dear one")
  n, cost, at = S.Plan({ 1000, 1, 9000, 1 }, 10000, 0.05)
  eq(n .. "/" .. cost .. "/" .. at, "1/1000/8999", "undercuts the one it leaves")
  eq(S.Plan({ 9800, 1 }, 10000, 0.05), nil, "the cut eats a small gap")

  eq(S.Chance(0), 0.17, "chance: nothing sold")
  eq(math.abs(S.Chance(12.5) - 0.30) < 1e-9, true, "chance between two points")
  eq(S.Chance(500), 0.7, "chance is capped")
  eq(math.abs(S.Score(0.5, 1000, 1, 100) - 350) < 1e-9, true, "score: half the profit less half of 3 deposits")
  eq(S.Score(0.5, 2000, 2, 0), 750, "score: the second one sells after the first")

  -- a history: one scan a day at noon for 7 days, `sold` a day, then the latest scan
  local function item(days, last, qty, sold, depth)
    local h = {}
    for d = 1, #days do
      for _, v in ipairs({ now - (#days + 1 - d) * DAY, days[d], 5, sold }) do
        h[#h + 1] = v
      end
    end
    for _, v in ipairs({ now, last, qty, 0 }) do
      h[#h + 1] = v
    end
    return { h = h, mkt = last, min = last, qty = qty, cnt = qty, seen = now, dt = now, d = depth or { last, qty } }
  end
  local flat = { 10000, 10000, 10000, 10000, 10000, 10000 }
  local w = H.Week(item({ 10000, 10000, 10000, 8000, 7000, 6000 }, 1, 1, 0), now)
  eq(w.days .. "/" .. w.avg .. "/" .. w.median .. "/" .. w.recent .. "/" .. w.before, "6/8500/9000/7000/10000", "the week at a glance")

  local realm = {
    lastScan = now,
    items = {
      [201] = item(flat, 5000, 1, 3), -- a flip
      [202] = item(flat, 9000, 1, 3), -- near its average: no real discount
      [203] = item(flat, 5000, 1, 0), -- nobody buys it
      [204] = item({ 10000, 10000, 10000, 8000, 8000, 8000 }, 4000, 1, 3), -- falling
      [205] = item(flat, 5000, 4, 3), -- too many listed
      [206] = item(flat, 11000, 1, 3), -- over its average
      [207] = item({ 10000, 10000 }, 5000, 1, 3), -- too few days
      [208] = item(flat, 5000, 1, 3), -- not gear
      [209] = item(flat, 5000, 1, 3), -- random suffix
      [210] = item(flat, 5000, 3, 3, { 5000, 1, 5500, 1, 9000, 1 }), -- three listed, two worth buying
    },
  }
  realm.items[211] = item(flat, 5000, 1, 3) -- not in the latest scan
  realm.items[211].seen = now - 2 * DAY
  local saved =
    { Realm = T.Realm, Instant = T.GetItemInfoInstant, Info = T.GetItemInfo, Name = T.ItemName, Sell = AX.SellPrice, Item = C_Item }
  T.Realm = function()
    return realm
  end
  T.GetItemInfoInstant = function(id)
    return id, nil, nil, "INVTYPE_CHEST", nil, id == 208 and 7 or 4
  end
  T.GetItemInfo = function(id)
    return "Item " .. id, "item:" .. id, 2
  end
  T.ItemName = function(_, id)
    return "Item " .. id
  end
  AX.SellPrice = function()
    return 0
  end
  C_Item = {
    GetItemStats = function(link)
      return link == "item:209" and { RESISTANCE0_NAME = 30 } or { RESISTANCE0_NAME = 30, ITEM_MOD_STAMINA_SHORT = 5 }
    end,
  }
  local by = {}
  for _, r in ipairs(S:Find(now)) do
    by[r.id] = r
  end
  eq(by[201].best, true, "cheap, sells, steady: a best flip")
  eq(by[201].relist .. "/" .. by[201].profit .. "/" .. by[201].sold, "10000/4500/18", "its plan and sales")
  eq(by[202] == nil, true, "near its average: 5s left is under the least profit worth it")
  eq(by[203].best, false, "no sales: only under All")
  eq(by[204].falling, true, "a falling price is seen")
  eq(by[204].best, false, "and isn't a best flip")
  for _, id in ipairs({ 205, 206, 207, 208, 211 }) do
    eq(by[id], nil, "not a flip: " .. id)
  end
  eq(by[209].suffix, true, "a green with only armor has a random suffix")
  eq(by[209].best, false, "random-suffix gear isn't a best flip")
  eq(by[210].buy .. "/" .. by[210].cost .. "/" .. by[210].relist, "2/10500/8999", "buys the two cheap ones of three")

  -- sliced: the same rows
  local got
  S:FindAsync(function(rows)
    got = rows
  end)
  S.job.ctx.now = now
  for _ = 1, 100 do
    if got then
      break
    end
    S:Step()
  end
  eq(got and #got, #S:Find(now), "sliced search finds the same rows")

  -- the filters
  local all = S:Find(now)
  F.view, F.listed, F.cost, F.search = "Best", "1", "Any", ""
  eq(#F:Filter(all, 0), 1, "Best with 1 listed")
  F.listed = "Up to 3"
  eq(#F:Filter(all, 0), 2, "Best with up to 3")
  F.cost = "I can afford"
  eq(#F:Filter(all, 6000), 1, "only what your gold buys")
  F.view = "All"
  eq(#F:Filter(all, 1e9), #all, "All shows every row")
  F.search = "item 203"
  eq(#F:Filter(all, 1e9), 1, "search")
  F.view, F.search = "Best", ""
  T.Realm, T.GetItemInfoInstant, T.GetItemInfo, T.ItemName, AX.SellPrice, C_Item =
    saved.Realm, saved.Instant, saved.Info, saved.Name, saved.Sell, saved.Item
end

-- Sidebar grouped by task (2026-12-07): Market, Buy & Sell, Crafting, Money; no page lost
do
  local UI = AX.Terminal.UI
  local heads, n = {}, 0
  for i, group in ipairs(UI.GROUPS) do
    heads[i] = group[1]
    n = n + #group[2]
    for _, entry in ipairs(group[2]) do
      eq(UI.sidebar.buttons[entry[1]] ~= nil, true, entry[2] .. " has a sidebar button")
    end
  end
  eq(table.concat(heads, ","), "Market,Buy & Sell,Crafting,Money", "sidebar groups")
  eq(n, 28, "all 28 pages still listed")
  eq(UI.GROUPS[1][2][2][1], "browse", "Browse follows Home in Market")
  eq(UI.GROUPS[2][2][1][1], "post", "Post from bags heads Buy & Sell")
  eq(UI.GROUPS[4][2][1][1], "worth", "Net Worth heads Money")

  -- 3.20.9: headings fold their group (saved), picking a page in a folded group opens it
  local side = UI.sidebar
  local full = side.used
  side:Fold("Money", true)
  eq(AX.Terminal.db.sidebarFolded.Money, true, "Money folded and saved")
  eq(side.used, full - 8 * AX.Terminal.Widgets.NAV_STEP, "a folded group takes only its heading")
  side:Select("worth")
  eq(AX.Terminal.db.sidebarFolded.Money, nil, "picking Net Worth opens Money again")
  eq(side.used, full, "and the list is back to its full height")
  side:ScrollTo(-50)
  eq(side.offset, 0, "the list never scrolls above its top")
end

-- 3.23.0: H.BadFlags (memoized, quick outlier check, kept across appends) answers exactly
-- what H.Spike or H.Outlier says of every point
do
  local H = AX.Terminal.History
  local seed = 7
  local function rnd(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed % n
  end
  local function naive(h)
    local out = {}
    for i = 1, #h - 3, 4 do
      out[#out + 1] = (H.Spike(h, i) or H.Outlier(h, i)) and "1" or "0"
    end
    return table.concat(out)
  end
  for round = 1, 40 do
    local h, t, base = {}, 1700000000, 100 + rnd(5000)
    local function add()
      t = t + 600 + rnd(4 * 3600) + (rnd(10) == 0 and 3 * 86400 or 0)
      local p = base
      local r = rnd(20)
      if r == 0 then
        p = base * (4 + rnd(6))
      elseif r == 1 then
        p = math.floor(base / (4 + rnd(6))) + 1
      elseif r == 2 then
        p = 0
      elseif r == 3 then
        p = base * 3
      else
        p = base + rnd(base) - math.floor(base / 2)
      end
      h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = t, p, rnd(8), 0
    end
    for _ = 1, 10 + rnd(60) do
      add()
    end
    eq(H.BadFlags(h), naive(h), "bad flags, round " .. round)
    -- added to (as a scan does): only the tail is worked out again, same answers
    for _ = 1, 1 + rnd(4) do
      add()
    end
    eq(H.BadFlags(h), naive(h), "bad flags after appending, round " .. round)
    for i = 1, #h - 3, 4 do
      eq(H.Bad(h, i), H.Spike(h, i) or H.Outlier(h, i), "H.Bad point " .. i)
    end
    -- changed in place: H.Changed makes it start over
    h[2] = h[2] * 50
    H.Changed(h)
    eq(H.BadFlags(h), naive(h), "bad flags after a change, round " .. round)
  end
end
print("bad flags tests passed")

-- 3.23.0: the quicker base-36 writer and the 4-at-a-time reader give back what was saved
do
  local H = AX.Terminal.History
  local DIG = "0123456789abcdefghijklmnopqrstuvwxyz"
  local function slow(v)
    if v ~= math.floor(v) or v >= 2 ^ 52 or v <= -2 ^ 52 then
      return "!" .. ("%.17g"):format(v)
    end
    if v == 0 then
      return "0"
    end
    local neg, out = v < 0, ""
    if neg then
      v = -v
    end
    while v > 0 do
      local d = v % 36
      out = DIG:sub(d + 1, d + 1) .. out
      v = (v - d) / 36
    end
    return neg and ("-" .. out) or out
  end
  for _, v in ipairs({
    0,
    1,
    35,
    36,
    37,
    1295,
    1296,
    1297,
    46655,
    46656,
    1679615,
    1679616,
    1797158087,
    99999999999,
    -1,
    -36,
    -1296,
    -99999,
    2.5,
    -0.25,
    2 ^ 53,
  }) do
    eq(H.B36(v), slow(v), "b36 of " .. v)
  end
  local seed = 3
  local function rnd(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed % n
  end
  for round = 1, 30 do
    local h, t = {}, 1790000000
    for _ = 1, rnd(50) + 1 do
      t = t + rnd(20000)
      local sold = rnd(6) == 0 and -1 or rnd(30)
      local price = rnd(15) == 0 and 2.5 or rnd(3000000)
      h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = t, price, rnd(5000), sold
    end
    if round == 5 then
      h[5] = h[1] - 100
    end -- (out of order: a negative gap)
    local back = H.Unpack(H.Pack(h))
    eq(#back, #h, "unpacked length, round " .. round)
    for i = 1, #h do
      eq(back[i], h[i], "round " .. round .. " number " .. i)
    end
  end
end
print("pack tests passed")
do
  local H = AX.Terminal.History
  local h = { 1790000000, 120, 30, 2, 1790003600, 0, 0, 0, 1790007200, 99999, 1, 5 }
  local s = H.Pack(h)
  eq(s:find("[!%-]"), nil, "plain string")
  local back = H.Unpack(s)
  for i = 1, #h do
    eq(back[i], h[i], "plain unpack " .. i)
  end
  eq(#H.Unpack("zz,1,2,3"), 4, "one point")
end

-- Item Flips (Terminal/ItemFlips.lua + Terminal/UI/ItemFlips.lua)
do
  local T = AX.Terminal
  local S, F = T.ItemFlips, T.ItemFlipsTab
  local DAY = 86400
  local now = 1000 * DAY + 43200

  local n, cost = S.Take({ 100, 5, 120, 10, 200, 50 }, 150, 100, 1e6)
  eq(n .. "/" .. cost, "15/1700", "takes everything under the limit")
  n, cost = S.Take({ 100, 5, 120, 10 }, 150, 8, 1e6)
  eq(n .. "/" .. cost, "8/860", "no more than asked for")
  n, cost = S.Take({ 100, 5, 120, 10 }, 150, 100, 800)
  eq(n .. "/" .. cost, "7/740", "no more than the gold allows")
  eq((S.Take({ 200, 5 }, 150, 100, 1e6)), 0, "nothing under the limit")

  -- 7 daily scans, then the latest one
  local function item(days, depth, qty, listed)
    local h = {}
    for d = 1, #days do
      for _, v in ipairs({ now - (#days + 1 - d) * DAY, days[d], listed or 100, 0 }) do
        h[#h + 1] = v
      end
    end
    for _, v in ipairs({ now, depth[1], qty or 100, 0 }) do
      h[#h + 1] = v
    end
    return { h = h, mkt = depth[1], min = depth[1], qty = qty or 100, seen = now, dt = now, d = depth }
  end
  local flat = { 1000, 1000, 1000, 1000, 1000, 1000 }
  local realm = {
    lastScan = now,
    items = {
      [301] = item(flat, { 600, 20, 690, 10, 900, 70 }), -- a flip
      [302] = item(flat, { 800, 60, 1000, 40 }), -- a small discount
      [303] = item(flat, { 950, 100 }), -- near its price
      [304] = item(flat, { 600, 100 }), -- hardly sells
      [305] = item({ 1000, 1000, 1000, 800, 800, 800 }, { 500, 100 }), -- falling
      [306] = item(flat, { 600, 500 }, 500), -- a pile of stock
      [307] = item(flat, { 600, 100 }), -- high deposit
      [308] = item(flat, { 600, 100 }), -- gear
      [309] = item(flat, { 600, 100 }), -- not a commodity
      [310] = item(flat, { 600, 100 }), -- vendor price not known yet
      [311] = item({ 1000, 1000 }, { 600, 100 }), -- too few days
    },
  }
  local entries, lots = {}, {}
  local saved = {
    Realm = T.Realm,
    Instant = T.GetItemInfoInstant,
    Name = T.ItemName,
    Sell = AX.SellPrice,
    Sold = AX.Sold,
    Commodity = T.Ladder.IsCommodity,
    Data = T.Ledger.Data,
    Summary = T.Ledger.Summary,
  }
  T.Realm = function()
    return realm
  end
  T.GetItemInfoInstant = function(id)
    return id, nil, nil, nil, nil, id == 308 and 4 or 0
  end
  T.ItemName = function(_, id)
    return "Item " .. id
  end
  AX.SellPrice = function(id)
    if id == 310 then
      return nil
    end
    return id == 307 and 100 or 10
  end
  AX.Sold = function(id)
    return { perDay = id == 304 and 2 or 40 }
  end
  T.Ladder.IsCommodity = function(id)
    return id ~= 309
  end
  T.Ledger.Data = function()
    return { entries = entries }
  end
  T.Ledger.Summary = function()
    return { lots = lots }
  end

  local ctx = S:Context(100000, 3, now)
  local by = {}
  for _, r in ipairs(S:Find(ctx)) do
    by[r.id] = r
  end
  eq(by[301].best, true, "cheap, sells, steady, normal stock: a best flip")
  eq(by[301].buy .. "/" .. by[301].cost .. "/" .. by[301].upTo .. "/" .. by[301].profit, "30/18900/700/9600", "one part's plan")
  eq(by[302].best, false, "a small discount is only under All")
  for _, id in ipairs({ 303, 304, 308, 309, 311 }) do
    eq(by[id], nil, "not an item flip: " .. id)
  end
  for _, id in ipairs({ 305, 306, 307, 310 }) do
    eq(by[id] ~= nil and by[id].best, false, "only under All: " .. id)
  end
  eq(by[310].loading, true, "no vendor price yet: looked at again")
  eq(S:Row(301, S:Context(30000, 3, now)).buy, 16, "a part is a third of the most per item")
  eq(S:Row(301, S:Context(30000, 1, now)).buy, 30, "one part: all of it")

  local got
  S:FindAsync(ctx, function(rows)
    got = rows
  end)
  for _ = 1, 100 do
    if got then
      break
    end
    S:Step()
  end
  eq(got and #got, #S:Find(ctx), "sliced search finds the same rows")

  -- holding: only what was bought after the page showed it
  S:Note(S:Find(ctx), ctx)
  eq(realm.itemFlips[301].u, 1000, "a best flip is remembered with its usual price")
  eq(realm.itemFlips[302], nil, "others aren't")
  entries[1] = { k = "buy", i = "Item 301", q = 50, g = 45000, t = now - 5 * DAY }
  lots["Item 301"] = { { 50, 900 } }
  eq(#S:Holding(ctx), 0, "bought before the page showed it: not a flip")
  entries[2] = { k = "buy", i = "Item 301", q = 50, g = 30000, t = now + 600 }
  lots["Item 301"][2] = { 50, 600 }
  local h = S:Holding(ctx)[1]
  eq(h.held .. "/" .. h.avg .. "/" .. h.parts, "50/600/1", "the newest units at their own cost")
  eq(h.action, "Hold", "the price hasn't moved")
  eq(math.floor(h.even + 0.5), 632, "break-even covers the cut")

  -- the price falls: buy more, but not right away
  local function at(t, depth)
    realm.items[301] = item(flat, depth)
    realm.items[301].seen, realm.items[301].dt, realm.lastScan = t, t, t
    return S:Holding(S:Context(100000, 3, t))[1]
  end
  eq(at(now + 3600, { 500, 100 }).action, "Hold", "too soon for the next part")
  h = at(now + DAY, { 500, 20, 540, 10, 580, 70 })
  eq(h.action .. "/" .. h.more .. "/" .. h.moreAt, "Buy more/30/540", "the next part, 10% under the last")
  eq(at(now + DAY, { 560, 100 }).action, "Hold", "not 10% lower")
  h = at(now + DAY, { 960, 100 })
  eq(h.action .. "/" .. h.sellAt, "Sell/960", "the price is back")
  eq(h.profit, 50 * (960 * 0.95 - 600), "what selling now makes")
  eq(at(now + 6 * DAY, { 580, 100 }).action, "Sell", "held long enough")
  entries[3] = { k = "buy", i = "Item 301", q = 130, g = 70000, t = now + 700 }
  lots["Item 301"][3] = { 130, 7000 / 13 }
  eq(at(now + DAY, { 400, 100 }).action, "Hold", "all three parts bought")

  -- a held flip keeps its usual price; a sold one is forgotten
  local later = S:Context(100000, 3, now + DAY)
  S:Note({ { id = 301, best = true, usual = 700 } }, later)
  eq(realm.itemFlips[301].u, 1000, "held: the usual price stays")
  lots["Item 301"] = {}
  S:Note({}, later)
  eq(realm.itemFlips[301], nil, "sold out: forgotten")
  realm.itemFlips[302] = { t = now, last = now, u = 1 }
  S:Note({}, S:Context(100000, 3, now + 8 * DAY))
  eq(realm.itemFlips[302], nil, "never bought: forgotten after a week")

  -- the filters
  F.view, F.search = "Best", ""
  local all = { { id = 1, best = true, name = "A" }, { id = 2, best = false, name = "B" }, { id = 3, best = true, name = "C" } }
  eq(#F:Filter(all, {}), 2, "Best")
  eq(#F:Filter(all, { { id = 1 } }), 1, "what you hold isn't in the Buy list")
  F.view = "All"
  eq(#F:Filter(all, {}), 3, "All")
  F.search = "b"
  eq(#F:Filter(all, {}), 1, "search")
  F.view, F.search = "Best", ""

  -- the page puts what you hold in its own list, out of the Buy list
  entries, lots = { { k = "buy", i = "Item 301", q = 5, g = 3000, t = now + 600 } }, { ["Item 301"] = { { 5, 600 } } }
  realm.lastScan = now
  realm.items[301] = item(flat, { 600, 100 })
  realm.items[312] = item(flat, { 600, 100 })
  realm.itemFlips[301] = { t = now, last = now, u = 1000 }
  local realTime, filled = time, {}
  time = function()
    return now
  end
  for _, l in ipairs({ "list", "holdList" }) do
    F[l].SetCount = function(_, count)
      filled[l] = count
    end
    F[l].IsMouseOver = function()
      return false
    end
  end
  F.frame.IsShown = function()
    return true
  end
  F.cache, F.finding = nil, nil
  F:Refresh(true)
  for _ = 1, 100 do
    if F.cache then
      break
    end
    S:Step()
  end
  time = realTime
  eq(filled.list .. "/" .. filled.holdList, "1/1", "one to buy, one held")
  eq(F.rows[1].id .. "/" .. F.held[1].id, "312/301", "the right ones")
  T.Realm, T.GetItemInfoInstant, T.ItemName, AX.SellPrice, AX.Sold, T.Ladder.IsCommodity, T.Ledger.Data, T.Ledger.Summary =
    saved.Realm, saved.Instant, saved.Name, saved.Sell, saved.Sold, saved.Commodity, saved.Data, saved.Summary
end
