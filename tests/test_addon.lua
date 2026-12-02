-- Runs the addon against a mocked WoW API. Run: python tests/run_lua_tests.py
-- (needs `pip install lupa`). ADDON_DIR is set by the runner.

local now = 1795400000
function time()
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
function CreateFrame()
  local f = setmetatable({ events = {}, scripts = {} }, frameMeta)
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
  "Round.lua",
  "Crafts.lua",
  "Theme.lua",
  "Ledger.lua",
  "Panels.lua",
  "Crates.lua",
  "Writs.lua",
  "Cart.lua",
  "Post.lua",
  "OwnedColumns.lua",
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
eq(rd.profit, 3800 - 680 - 84 * 0.5, "half the deposit expected lost")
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
eq(AX.Usual(2771), 160, "TSM market value is the usual price")
eq(AX.GonePerDay(2771), 7, "TSM region sold per day")
AX.latest[2771] = { t = now, s = "100:10" }
eq(AX.UnitCost(2771, 4), 400, "a fresh scan beats TSM")
TSM_API = nil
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
local skull = AuctionXDB.chars["Tester"]
local keepAt = skull.auctionsAt
skull.auctionsAt = now - 3 * 86400
local ended = AX.MyAuctions()[1]
eq(ended.gone, true, "time ran out: ended")
eq(ended.by, nil, "ended listings are not undercut")
eq((AX.Holdings()[2771] or { ah = 0 }).ah, 0, "ended listings are not on the AH in Inventory")
skull.auctionsAt = keepAt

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

-- vendor flips: widgets listed under the 35c a vendor pays
AX.latest[500] = { t = now, s = "20:3,40:5" }
local flip = AX.VendorFlips()[1]
eq(flip.id, 500, "flip item")
eq(flip.n, 3, "flip units")
eq(flip.profit, 3 * 35 - 60, "flip profit")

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
eq(#AX.TAB_ORDER, 12, "tab order")
eq(AX.TAB_ORDER[5], "writs", "Writs after Crates")
eq(AX.TAB_ORDER[2], "raid", "Raid Items second")
eq(AX.TAB_ORDER[3], "finds", "Vendor third")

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
for _, key in ipairs({ "cart", "auctions", "ledger", "inventory", "finds", "skillup", "raid", "gold", "crates", "writs", "crafts" }) do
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

-- item page chart: series, stats, info box, and drawing on mocked AH pages
assert(loadfile(ADDON_DIR .. "/Chart.lua"))("AuctionX", AX)
do
  local DAY = 86400
  local hs = AX.House()
  local saved = hs.scans
  hs.scans = {
    { t = now - 40 * DAY, kind = "full", items = { [4479] = "500:1" } }, -- outside 1mo
    { t = now - 5 * DAY, kind = "full", items = { [4479] = "S300:10:320:2" } }, -- summary
    { t = now - 2 * DAY, kind = "watch", items = { [4479] = "260:4,300:6" } },
    { t = now - 2 * DAY, kind = "browse", items = { [4479] = "999:1" } }, -- same second: once
    { t = now - 3600, kind = "browse", items = { [4479] = "250:3,280:1" } },
  }
  local pts = AX.ChartSeries(4479, 30 * DAY, now)
  eq(#pts, 3, "chart points in 1mo")
  eq(pts[1][2], 300, "summary min")
  eq(pts[1][4], 320, "summary median")
  eq(pts[2][3], 10, "qty")
  eq(#AX.ChartSeries(4479, DAY, now), 1, "chart points in 24h")
  -- shared history (AuctionX_History addon): base-36 gaps, merged with saved scans, same second once
  local function b36(n)
    local d, out = "0123456789abcdefghijklmnopqrstuvwxyz", ""
    repeat
      local r = n % 36
      out = d:sub(r + 1, r + 1) .. out
      n = math.floor(n / 36)
    until n == 0
    return out
  end
  local t1, t2 = math.floor(now - 200 * DAY), math.floor(now - 2 * DAY)
  _G.AuctionX_History = {
    v = 1,
    t = 1,
    houses = {
      ["Alliance-18"] = {
        [4479] = ("%s,%s,%s,%s;%s,%s,%s,%s"):format(b36(t1), b36(700), b36(5), b36(710), b36(t2 - t1), b36(1), b36(1), b36(1)),
      },
    },
  }
  hs.scans[3].t, hs.scans[4].t = t2, t2 -- whole seconds, as WoW saves them
  local hp = AX.HistoryPoints(4479)
  eq(#hp, 2, "history points")
  eq(hp[1][1], t1, "history time")
  eq(hp[1][2], 700, "history min")
  eq(hp[1][4], 710, "history median")
  eq(#AX.ChartSeries(4479, 30 * DAY, now), 3, "history point of a saved scan's second counts once")
  local year = AX.ChartSeries(4479, 365 * DAY, now)
  eq(#year, 5, "1y range adds old history")
  eq(year[1][2], 700, "oldest point from history")
  eq(AX.HistoryPoints(9999), nil, "no history for item")
  _G.AuctionX_History = nil
  eq(AX.HistoryPoints(4479), nil, "no history addon")
  local st = AX.ChartStats(pts)
  eq(st.low, 250, "range low")
  eq(st.high, 300, "range high")
  assert(math.abs(st.change - (250 / 300 - 1)) < 1e-9, "change first->last")
  eq(AX.ChartStats({}).n, 0, "empty stats")
  AX.latest[4479] = { t = now - 3600, s = "250:3,280:1" }
  local info = {}
  for _, l in ipairs(AX.ChartInfo(4479, pts, st)) do
    info[l[1]] = l[2]
  end
  eq(info["Lowest now"], "2s 50c", "info lowest now")
  assert(info["Listed now"]:find("^4"), info["Listed now"])
  eq(info["Range low"], "2s 50c", "info low")
  eq(info["Range high"], "3s 00c", "info high")

  -- pages: frames with real geometry
  local function geo(f, l, b, w, h)
    f.GetLeft = function()
      return l
    end
    f.GetBottom = function()
      return b
    end
    f.GetRect = function()
      return l, b, w, h
    end
    f.GetWidth = function()
      return w
    end
    f.GetHeight = function()
      return h
    end
    f.GetNumPoints = function()
      return 1
    end
    f.GetPoint = function()
      return "TOPLEFT", nil, "TOPLEFT", 0, 0
    end
    f.IsShown = function()
      return true
    end
    f.HookScript = function(self, k, fn)
      self.scripts[k] = fn
    end
    f.GetFrameLevel = function()
      return 1
    end
    return f
  end
  local realCreate = CreateFrame
  local made = {}
  CreateFrame = function(...)
    local f = realCreate(...)
    geo(f, 0, 0, 300, 150)
    f.SetPoint = function(self, ...)
      self.pt = { ... }
    end
    f.SetSize = function(self, w, h)
      self.size = { w, h }
    end
    made[#made + 1] = f
    return f
  end
  local item = geo(realCreate(), 200, 0, 740, 510)
  item.ItemList = geo(realCreate(), 200, 40, 700, 330)
  item.GetItemKey = function()
    return { itemID = 4479 }
  end
  local comm = geo(realCreate(), 200, 0, 740, 510)
  comm.ItemList = geo(realCreate(), 640, 40, 260, 400)
  comm.GetItemID = function()
    return 4479
  end
  -- the Buy button sits at y 150-172 on the left, inside the 40-205 box band
  comm.BuyDisplay = { BuyButton = geo(realCreate(), 400, 150, 120, 22) }
  AuctionHouseFrame = { ItemBuyFrame = item, CommoditiesBuyFrame = comm }
  GameTooltip.SetOwner = function() end
  fire("AUCTION_HOUSE_SHOW")
  item.scripts.OnShow(item)
  comm.scripts.OnShow(comm)
  runTimers()
  assert(#made > 0, "chart frames built")
  eq(AX.chartPages[item].id, 4479, "item page drawn")
  eq(AX.chartPages[comm].id, 4479, "commodity page drawn")
  eq(#AX.chartPages[item].charts, 2, "item page: price + qty charts")
  eq(#AX.chartPages[comm].charts, 1, "commodity page: one combined chart")
  assert(AX.chartPages[item].pop and AX.chartPages[comm].pop, "Pop Out Chart buttons made")
  local cs = AX.chartPages[comm].stats
  assert(cs.pt[5] + cs.size[2] <= 150, "commodity stats stay under the Buy button")
  assert(cs.size[2] >= 60, "commodity stats keep their room")
  AX.db.settings.chartRange = 1
  AX.ChartRefresh(true)
  AX.ToggleChart()
  AX.ToggleChart()
  eq(AX.db.settings.chart, true, "chart toggled back on")
  CreateFrame = realCreate
  AuctionHouseFrame = nil
  hs.scans = saved
  AX.RebuildLatest()
end

-- 2.7.0: candlestick window
assert(loadfile(ADDON_DIR .. "/Candles.lua"))("AuctionX", AX)
do
  local H = 3600
  local pts = { { 0, 100, 5, 100 }, { 600, 120, 4, 120 }, { 1200, 90, 6, 90 }, { H + 10, 110, 3, 110 }, { 3 * H, 80, 2, 80 } }
  local cs = AX.Candles(pts, H, 0)
  eq(#cs, 3, "three hourly candles")
  eq(cs[1].o, 100, "first candle opens at first scan")
  eq(cs[1].h, 120, "high")
  eq(cs[1].l, 90, "low")
  eq(cs[1].c, 90, "close = last scan")
  eq(cs[1].n, 3, "scans in candle")
  eq(cs[1].q, 6, "units at close")
  eq(cs[2].o, 90, "next opens at previous close")
  eq(cs[2].l, 90, "low includes the open")
  eq(cs[2].h, 110, "high")
  eq(cs[3].t, 3 * H, "gap hour skipped")
  eq(cs[3].o, 110, "opens at last close across a gap")
  eq(#AX.Candles({}, H, 0), 0, "no points, no candles")
  local ma = AX.MovingAvg({ { c = 1 }, { c = 2 }, { c = 3 }, { c = 4 } }, 3)
  eq(ma[2], nil, "no average before n candles")
  eq(ma[3], 2, "ma 3")
  eq(ma[4], 3, "ma 3 rolls")
  local filled = AX.Candles(pts, H, 0, 5 * H + 10)
  eq(#filled, 6, "hours 0-5, gaps filled")
  eq(filled[3].n, 0, "hour 2 has no scan")
  eq(filled[3].c, 110, "carries the last close")
  eq(filled[4].o, 110, "next real candle opens at the carried close")
  eq(filled[6].c, 80, "carried to the end")
  eq(AX.PriceWall({ { 100, 5 }, { 110, 60 }, { 120, 4 } }), 2, "a wall")
  eq(AX.PriceWall({ { 100, 5 }, { 110, 6 }, { 120, 4 } }), nil, "no wall")
  local st = AX.CandleStats(cs, 0, 2 * H)
  eq(st.high, 120, "stats high")
  eq(st.low, 90, "stats low")
  eq(st.n, 4, "stats scans")
  assert(math.abs(st.change - 0.1) < 1e-9, "change open->close")
  eq(AX.CandleSlot(7 * 86400, 600), 3 * H, "1 week over 600px: 3-hour candles")
  eq(AX.CandleSlot(86400, 600), 1800, "24h: half-hour candles")
  eq(AX.CandleSlot(30 * 86400, 100), 3 * 86400, "1mo on a tiny plot: 3-day candles")

  -- the window: built and drawn with real geometry
  local DAY = 86400
  local hs = AX.House()
  local saved = hs.scans
  hs.scans = {
    { t = now - 5 * DAY, kind = "full", items = { [4479] = "S300:10:320:2" } },
    { t = now - 2 * DAY, kind = "watch", items = { [4479] = "260:4,300:6" } },
    { t = now - 3600, kind = "browse", items = { [4479] = "250:3,280:1" } },
  }
  AX.latest[4479] = { t = now - 3600, s = "250:3,280:1" }
  local realCreate = CreateFrame
  CreateFrame = function(...)
    local f = realCreate(...)
    f.GetWidth = function()
      return 500
    end
    f.GetHeight = function()
      return 300
    end
    f.IsShown = function()
      return true
    end
    f.GetFrameLevel = function()
      return 1
    end
    return f
  end
  AX.ShowCandles(4479)
  local w = AX.candleWin
  assert(w, "candle window built")
  eq(w.id, 4479, "candle window item")
  local real = 0
  for _, c in ipairs(w.vis) do
    real = real + (c.n > 0 and 1 or 0)
  end
  eq(real, 3, "three scanned candles in the default week")
  assert(#w.vis > 3, "gaps between scans filled with flat candles")
  local lastReal
  for _, c in ipairs(w.vis) do
    if c.n > 0 then
      lastReal = c
    end
  end
  eq(lastReal.c, 250, "last close")
  eq(lastReal.o, 260, "last opens at previous close")
  eq(w.vis[#w.vis].c, 250, "last price carried to now")
  assert(w.bodies.n >= #w.vis, "candle bodies drawn")
  eq(w.vols.n, 3, "volume bars only for scanned candles")
  AX.db.settings.candles.style = "Area"
  AX.ShowCandles(4479)
  assert(w.area.n > 0, "area fill drawn")
  AX.db.settings.candles.style = "Line"
  AX.ShowCandles(4479)
  assert(w.lines.n >= 1, "line drawn")
  AX.db.settings.candles.range = 1
  AX.db.settings.candles.style = "Candles"
  AX.ShowCandles(4480)
  eq(#w.vis, 0, "no scans of another item")
  AX.CandlesCommand(4479)
  eq(w.id, 4479, "/ax candles <id>")
  AX.CandlesCommand(nil, "reset")
  eq(AX.db.settings.candles.pos, nil, "window position reset")
  AX.Refresh()
  CreateFrame = realCreate
  hs.scans = saved
  AX.RebuildLatest()
end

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
  local realTSM = AX.TSM
  AX.TSM = function(key, id)
    if key == "dbmarket" then
      return ({ [2771] = 120, [2320] = 10 })[id]
    end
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
  eq(AX.cartBuy.phase, "ready", "planned")
  eq(started, nil, "nothing bought without a click")
  AX.CartStep()
  eq(started[2], 8, "second click starts the purchase")
  fire("COMMODITY_PRICE_UPDATED", 120, 920)
  eq(AX.cartBuy.phase, "confirm", "price within plan")
  eq(confirmed, nil, "not confirmed without a click")
  AX.CartStep()
  eq(confirmed[2], 8, "third click confirms")
  fire("COMMODITY_PURCHASE_SUCCEEDED")
  eq(AX.CartItems()[2771].got, 8, "bought counted")
  eq(AX.cartBuy.phase, nil, "idle again")
  local rows = AX.CartRows()
  eq(rows[1].left, 0, "filled")
  -- a price rise cancels
  AX.CartItems()[2771].q = 10
  advance(5)
  AX.CartStep()
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  AX.CartStep()
  fire("COMMODITY_PRICE_UPDATED", 200, 400)
  eq(AX.cartBuy.phase, nil, "price rise cancelled")
  -- Buy all: one press searches ahead, starts the price; the next press confirms; it moves on by itself
  wipe(AX.CartItems())
  AX.CartAdd(2771, 4)
  AX.CartAdd(2320, 2)
  commodity[2320] = { { unitPrice = 50, quantity = 10 } } -- over market (10): skipped
  started, confirmed = nil, nil
  advance(5)
  AX.CartBuyAll()
  eq(calls.search, 2320, "buy all searches the first item")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2320)
  runTimers()
  eq(calls.search, 2771, "over market skipped, next searched after the gap")
  fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2771)
  eq(started[2], 4, "price asked without a press")
  eq(confirmed, nil, "never confirmed without a press")
  fire("COMMODITY_PRICE_UPDATED", 100, 2 * 100 + 2 * 120)
  eq(AX.cartBuy.phase, "confirm", "lined up for the next press")
  AX.CartBuyAll()
  eq(confirmed[2], 4, "the press confirms")
  fire("COMMODITY_PURCHASE_SUCCEEDED")
  runTimers()
  eq(AX.CartItems()[2771].got, 4, "bought")
  eq(AX.cartBuy.auto, false, "buy all ends when nothing is left")
  wipe(AX.CartItems())
  AX.TSM = realTSM
  AuctionHouseFrame = nil
end

-- post: market price in whole copper
do
  local realTSM = AX.TSM
  AX.TSM = function(key, id)
    return key == "dbmarket" and id == 2771 and 6961 or nil
  end
  eq(AX.PostAt(2771), 6961, "market in copper")
  AX.TSM = function(key)
    return key == "dbmarket" and 30 or nil
  end
  eq(AX.PostAt(2771), 30, "25c-ish items stay in copper")
  AX.TSM = realTSM
  local bag = AX.BagItems()
  eq(bag[1].id, 2771, "bag item listed")
  eq(bag[1].count, 20, "bag count")
  -- the window docks to the auction house and draws
  MOCK_SHOWN = true
  AuctionHouseFrame = CreateFrame()
  fire("AUCTION_HOUSE_SHOW")
  fire("BAG_UPDATE_DELAYED")
  -- the terminal's Post from bags tab hosts the window, then gives it back
  local tab = CreateFrame()
  eq(AX.PostDock(tab), true, "post window in the terminal tab")
  eq(AX.PostDock(nil), true, "post window back at the AH")
  eq(AX.CraftsDock(tab), true, "/ax window in the terminal tab")
  eq(AX.CraftsDock(nil), true, "/ax window on its own again")
  local realLowest = AX.LowestOther
  AX.LowestOther = function()
    return 41.6
  end
  eq(AX.BagPostPrice(2771), 42, "bag post at the lowest listing")
  AX.LowestOther = function() end
  AX.TSM = function(key)
    return key == "dbmarket" and 30 or nil
  end
  eq(AX.BagPostPrice(2771), 30, "no listing: market")
  AX.TSM, AX.LowestOther = realTSM, realLowest
  AX.TogglePost()
  eq(AX.db.settings.postHidden, true, "post window hidden")
  AX.db.settings.postHidden = nil
  AuctionHouseFrame = nil
  MOCK_SHOWN = false
end
-- AH window: move and scale, saved across sessions
assert(loadfile(ADDON_DIR .. "/Window.lua"))("AuctionX", AX)
do
  eq(AX.ClampAHScale(0.1), 0.5, "scale min")
  eq(AX.ClampAHScale(9), 1.6, "scale max")
  eq(AX.ClampAHScale(0.874), 0.87, "scale rounded")
  local x, y = AX.RescaleOffsets(100, 600, 1, 0.5)
  eq(x, 200, "rescale x")
  eq(y, 1200, "rescale y")
  MOCK_SHOWN = true
  local ah = CreateFrame()
  local st = { scale = 1, l = 10, t = 700 }
  ah.GetScale = function()
    return st.scale
  end
  ah.SetScale = function(_, v)
    st.scale = v
  end
  ah.GetLeft = function()
    return st.l
  end
  ah.GetTop = function()
    return st.t
  end
  ah.SetPoint = function(_, _, _, _, px, py)
    st.l, st.t = px, py
  end
  ah.HookScript = function(self, k, fn)
    self.scripts[k] = fn
  end
  ah.GetFrameLevel = function()
    return 1
  end
  st.w, st.h = 800, 540
  ah.GetSize = function()
    return st.w, st.h
  end
  ah.SetSize = function(_, w, h)
    st.w, st.h = w, h
  end
  ah.SetAlpha = function(_, a)
    st.a = a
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
  AX.db.settings.ahWin = { x = 300, y = 650, s = 0.8 }
  fire("AUCTION_HOUSE_SHOW")
  runTimers()
  eq(st.scale, 0.8, "saved scale applied")
  eq(st.l, 300, "saved x applied")
  -- drag to a new spot
  ah.scripts.OnDragStart()
  st.l, st.t = 420, 500
  ah.scripts.OnDragStop()
  eq(AX.db.settings.ahWin.x, 420, "moved x saved")
  -- a re-show mid-drag must not snap the window back to the saved spot
  ah.scripts.OnDragStart()
  st.l, st.t = 600, 400
  ah.scripts.OnShow()
  runTimers()
  eq(st.l, 600, "no snap back while dragging")
  ah.scripts.OnDragStop()
  eq(AX.db.settings.ahWin.x, 600, "drag end saved")
  eq(AX.db.settings.ahWin.s, 0.8, "scale kept")
  AX.AHWindowCommand("scale 1.2")
  eq(AX.db.settings.ahWin.s, 1.2, "scale command")
  eq(st.l, 400, "top-left kept on rescale")
  AX.AHWindowCommand("lock")
  eq(AX.db.settings.ahLocked, true, "locked")
  ah.scripts.OnDragStart()
  ah.scripts.OnShow()
  runTimers()
  eq(st.l, 400, "not moving while locked")
  AX.AHWindowCommand("lock")
  AX.AHWindowCommand("reset")
  eq(AX.db.settings.ahWin, nil, "reset")
  eq(st.scale, 1, "reset scale")
  -- real resize: a bigger saved size is applied, Blizzard's size is the minimum
  AX.db.settings.ahWin = { x = 10, y = 700, s = 1, w = 1000, h = 700 }
  ah.scripts.OnShow()
  runTimers()
  eq(st.w, 1000, "saved width applied")
  eq(st.h, 700, "saved height applied")
  AX.db.settings.ahWin = { x = 10, y = 700, s = 1, w = 300, h = 200 }
  ah.scripts.OnShow()
  runTimers()
  eq(st.w, 800, "never smaller than Blizzard's size")
  AX.AHWindowCommand("reset")
  eq(st.w, 800, "reset size")
  -- "AX" tab on the bottom tab row opens the /ax window
  local toggled = 0
  local realToggle = AX.ToggleCrafts
  AX.ToggleCrafts = function()
    toggled = toggled + 1
  end
  eq(type(ah.axTab), "table", "AX tab made")
  ah.axTab.scripts.OnClick()
  eq(toggled, 1, "AX tab opens the AuctionX window")
  AX.ToggleCrafts = realToggle
  -- filter list toggle is saved, and the browse table re-fits its columns to the new width
  local relaid = {}
  ah.BrowseResultsFrame = {
    ItemList = {
      tableBuilder = {},
      IsShown = function()
        return true
      end,
      UpdateTableBuilderLayout = function(self)
        relaid[#relaid + 1] = self.tableBuilderLayoutDirty
        self.tableBuilderLayoutDirty = false
      end,
    },
  }
  ah.CategoriesList = CreateFrame()
  ah.axCatsBtn = false
  AX.AHWindowCommand("filters")
  runTimers()
  eq(relaid[1], true, "table layout redone on filter collapse")
  eq(AX.db.settings.ahCatsHidden, true, "categories hidden")
  AX.AHWindowCommand("filters")
  eq(AX.db.settings.ahCatsHidden, nil, "categories shown")
  AuctionHouseFrame = nil
  MOCK_SHOWN = false
end
-- Auctions tab columns: market, gap from lowest, total
do
  local realTSM = AX.TSM
  AX.TSM = function(key, id)
    if id ~= 2454 then
      return nil
    end
    return key == "dbmarket" and 450 or key == "dbminbuyout" and 400 or nil
  end
  -- commodity: buyout is per unit (31 x 4s29c = 1g32s99c)
  local r = AX.OwnedFigures({ itemKey = { itemID = 2454 }, quantity = 31, buyoutAmount = 429 }, true)
  eq(r.unit, 429, "commodity unit")
  eq(r.total, 13299, "commodity total")
  eq(r.market, 450, "market from TSM")
  eq(r.lowest, 400, "lowest from TSM")
  eq(AX.GapText(r.gap), "|cffff6666+7.2%|r", "above lowest")
  -- item: buyout is for the whole auction
  r = AX.OwnedFigures({ itemKey = { itemID = 2454 }, quantity = 2, buyoutAmount = 760 }, false)
  eq(r.unit, 380, "item unit")
  eq(r.total, 760, "item total")
  eq(AX.GapText(r.gap), "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t" .. " |cff66ff66-5.0%|r", "below lowest: check")
  eq(AX.GapText(0), "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t", "lowest: check")
  eq(AX.GapText((429 - 428) / 428 * 100), "|cffff6666+0.2%|r", "1c above is not 0%")
  eq(AX.GapText(25.4), "|cffff6666+25%|r", "big gaps whole")
  eq(r.lowest, 400, "lowest column value")
  -- column widths: drag a left edge left to widen, clamped, saved, reset
  eq(AX.OwnedColWidth("market"), 90, "default width")
  eq(AX.ResizeOwnedCol("market", -25), 115, "dragged left 25px")
  eq(AX.OwnedColWidth("market"), 115, "width saved")
  eq(AX.ResizeOwnedCol("gap", 500), 30, "minimum width")
  AX.ResetOwnedCols()
  eq(AX.OwnedColWidth("market"), 90, "reset")
  eq(AX.GapText(nil), "|cff555555-|r", "no lowest")
  -- Browse results "7d %": lowest now against the usual price (TSM market 450 here)
  eq(AX.ChangeText(2454, 400), "|cff66ff66-11%|r", "below usual: green")
  eq(AX.ChangeText(2454, 500), "|cffff6666+11%|r", "above usual: red")
  eq(AX.ChangeText(2454, 451), "|cffcccccc+0%|r", "about usual: gray")
  eq(AX.ChangeText(999999, 400), "|cff555555-|r", "no usual price")
  eq(AX.ChangeText(2454, nil), "|cff555555-|r", "no price")
  eq(AX.InstallBrowseColumn ~= nil, true, "browse column installer")
  -- a fresh search beats TSM and skips your own units
  AX.latest[2454] = { t = time(), s = AX.Encode({ [300] = 5, [350] = 10 }, { [300] = 5 }) }
  eq((AX.LowestOther(2454)), 350, "lowest other from search")
  AX.latest[2454].t = time() - 3 * 3600
  eq((AX.LowestOther(2454)), 400, "stale search: TSM")
  AX.latest[2454] = nil
  -- the cell fills its text from the row
  local text
  local cell = setmetatable(
    { Text = {
      SetText = function(_, v)
        text = v
      end,
      SetFontObject = function() end,
    } },
    { __index = AuctionXOwnedCellMixin }
  )
  cell:Init(nil, "total")
  cell:Populate({ itemKey = { itemID = 2454 }, quantity = 31, buyoutAmount = 429 })
  eq(text, AX.Money(13299), "total cell text")
  AX.TSM = realTSM
end
-- AH market cards (AHSkin.lua)
assert(loadfile(ADDON_DIR .. "/AHSkin.lua"))("AuctionX", AX)
do
  eq(AX.Thousands(55309), "55,309", "thousands")
  eq(AX.Thousands(1234567), "1,234,567", "millions")
  eq(AX.Thousands(12), "12", "small number")
  table.insert(AX.House().scans, { t = time() - 60, kind = "full", n = 55309, items = { [2771] = "x", [2772] = "y" } })
  local n, items = AX.LastFullScan()
  eq(n, 55309, "last full scan auctions")
  eq(items, 2, "last full scan items")
  local v = AX.AHCardValues()
  eq(v.listings[1], "55,309", "listings card")
  for _, key in ipairs({ "listings", "tracked", "mine", "gold", "scan" }) do
    assert(type(v[key][1]) == "string" and type(v[key][2]) == "string", "card " .. key)
  end
  eq(AX.ToggleAHCards(), false, "cards off")
  eq(AX.db.settings.ahCards, false, "cards off saved")
  AX.AHWindowCommand("cards")
  eq(AX.db.settings.ahCards, nil, "cards back on")
  table.remove(AX.House().scans)
end
-- themes: ten palettes, saved account-wide, palette tables filled in place
do
  eq(#AX.THEMES, 10, "ten themes")
  local seen = {}
  for _, t in ipairs(AX.THEMES) do
    assert(not seen[t.key], "duplicate theme " .. t.key)
    seen[t.key] = true
    for _, k in ipairs({ "bg", "bar", "edge", "line", "tab", "accent", "head" }) do
      eq(#t[k], 4, t.key .. " " .. k)
    end
  end
  local P = AX.UI.PALETTE
  eq(AX.ThemeKey(), "goldsteel", "default theme")
  eq(P.accent, AX.UI.ACCENT, "palette shares the accent table")
  -- a painted texture follows the theme
  local painted
  local tex = setmetatable({
    SetColorTexture = function(_, r, g, b, a)
      painted = { r, g, b, a }
    end,
  }, frameMeta)
  local parent = setmetatable({
    CreateTexture = function()
      return tex
    end,
  }, frameMeta)
  AX.UI.Tex(parent, P.edge)
  AX.ApplyTheme("midnight")
  eq(AX.db.settings.theme, "midnight", "theme saved")
  eq(P.accent[3], 1, "midnight accent blue")
  eq(P.accentFill[4], 0.3, "derived alpha kept")
  eq(painted[3], AX.FindTheme("midnight").edge[3], "texture repainted")
  eq(AX.FindTheme("3").key, "emerald", "find by number")
  eq(AX.FindTheme("Gold & Steel").key, "goldsteel", "find by name")
  AX.ThemeCommand("nope")
  eq(AX.ThemeKey(), "midnight", "unknown theme keeps current")
  AX.ThemeCommand("1")
  eq(AX.db.settings.theme, nil, "default theme clears the setting")
  eq(P.accent[2], 0.78, "back to gold")
  AX.db.settings.theme = "bogus"
  eq(AX.ThemeKey(), "goldsteel", "unknown saved theme falls back")
  AX.db.settings.theme = nil
end
-- rounded look and window opacity
do
  eq(AX.RoundRadius(6), 6, "radius kept")
  eq(AX.RoundRadius(30), 12, "radius capped at the biggest ring")
  eq(AX.RoundRadius(2), 4, "radius at least the smallest ring")
  eq(AX.RoundRadius(12, 100, 18), 9, "radius at most half the height")
  local P = AX.UI.PALETTE
  eq(AX.WindowOpacity(), AX.OPACITY_DEFAULT, "default opacity")
  eq(P.win[4], AX.OPACITY_DEFAULT, "window fill uses the opacity")
  eq(AX.SetOpacity(0.7), 0.7, "opacity set")
  eq(AX.db.settings.opacity, 0.7, "opacity saved")
  eq(P.win[4], 0.7, "window fill follows")
  eq(P.win[1], P.bg[1], "window fill is the theme background")
  eq(AX.SetOpacity(0.2), 0.6, "clamped to 60%")
  eq(AX.SetOpacity(0.934), 0.93, "rounded to 1%")
  AX.OpacityCommand("100")
  eq(AX.WindowOpacity(), 1, "/ax opacity 100 = solid")
  AX.OpacityCommand("97")
  eq(AX.db.settings.opacity, nil, "default opacity clears the setting")
  -- a rounded frame keeps the backdrop color API: the edge color means "on"
  local fills, edges = {}, {}
  local f = setmetatable({}, frameMeta)
  local rr = setmetatable({
    SetFill = function(_, r, g, b, a)
      fills[#fills + 1] = { r, g, b, a }
    end,
    SetEdge = function(_, r, g, b, a)
      edges[#edges + 1] = { r, g, b, a }
    end,
  }, { __index = function() end })
  local realRound = AX.RoundRect
  AX.RoundRect = function()
    return rr
  end
  local A = AX.UI.ACCENT
  AX.UI.Flat(f, P.bar, AX.UI.EDGE, 6)
  AX.RoundRect = realRound
  eq(edges[#edges][4], 0.09, "theme edge drawn as a faint hairline")
  rr.toggle = true
  f:SetBackdropBorderColor(A[1], A[2], A[3], 1)
  eq(edges[#edges][1], A[1], "accent edge = on")
  eq(fills[#fills][4], 0.2, "toggle on gets an accent tint")
  f:SetBackdropBorderColor(unpack(AX.UI.EDGE))
  eq(fills[#fills][1], P.bar[1], "off again: normal fill")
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
  fire("ADDON_LOADED", "AuctionX")
  fire("PLAYER_LOGIN")
  runTimers()
  for _, e in ipairs(errors) do
    print("  terminal error: " .. e)
  end
  eq(#errors, 0, "terminal loads without errors")
  eq(type(AX.Terminal.UI), "table", "terminal UI module")
  eq(SLASH_AXTERMINAL1, "/axt", "terminal slash command")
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
end
print("all addon tests passed")
