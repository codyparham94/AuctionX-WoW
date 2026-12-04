-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: deal finder
-- Looks at the latest scan for listings priced well under what the item is worth:
--   Rare       - a seldom-listed item well under its usual (60-day) price and its usual lows
--   Flip       - under its market value (14-day, recent days weighted); relist near it
--   Vendor     - under what an NPC vendor pays for it; buy and vendor, no waiting
--   Disenchant - gear under its estimated disenchant value
-- A deal must leave a margin (5%+ by default) after the AH's 5% cut where you'd
-- resell on the AH. Total profit counts every unit under the deal price (from depth).
-- Disenchant deals are estimates, so they ask for more: a 10%+ margin, materials
-- priced in the last day, and only as many units as the materials' market can take.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local STRIDE_OF_HISTORY = 4
-- margin = what you pocket per item after any AH cut, divided by what you pay
---@class AXT.Deals
local DL = { minMargin = 0.05, alertMargin = 0.10, maxAge = 3600 }
FI.Deals = DL
local CUT = 0.05 -- the AH's cut: set for the market at the start of each search (FI:CutRate)
DL.DE_MIN_MARGIN = 0.10      -- disenchant deals: at least this margin, whatever the screen asks
DL.DE_PRICE_AGE = 24 * 3600  -- materials priced in the last day only
DL.DE_SELL_DAYS = 2          -- count only as many as the materials' AH sales cover in 2 days

---One deal: an item listed under what it's worth. Prices in copper.
---@class AXT.Deal
---@field id integer
---@field kind "Rare"|"Flip"|"Vendor"|"Disenchant"
---@field price integer      the cheapest listing
---@field worth number       what you get for one after any AH cut
---@field ref number         headline value: market value, vendor price, disenchant value or usual price
---@field units integer      units listed under the deal price (Disenchant: at most `cap`)
---@field profit number      total on all of those units
---@field listed integer?    Disenchant: units listed under the deal price before the cap
---@field perItem number     profit on the cheapest one
---@field margin number      perItem / price, in percent
---@field discount number    percent under `ref`
---@field qtyKnown boolean   false for guild scans: only the lowest price is known
---@field levels number[]    the depth it was judged on: flat price, quantity pairs
---@field seen integer
---@field suffix integer?     a random suffix: the deal is on that suffix only, judged by its own price
---@field suffixName string?  its full name ("Bloodwoven Wraps of the Owl")
---@field name string?       set when the search finishes
---@field soldPerDay number?
---@field c7 number?        its price change over 7 days, %
---@field volTrend number?  sales over the last 3 days against the week before (1 = steady)
---@field relist number?     Flip and Rare: the price to relist at
---@field typicalLow number? Rare
---@field days integer?      Rare
---@field confidence "Solid"|"Thin"|nil
---@field trendDown boolean? Rare: the whole item is falling
---@field under number?      Rare: percent under the usual price
---@field cap integer?       Disenchant: most units whose materials sell within DE_SELL_DAYS
---@field pace number?       Disenchant: items' worth of materials the AH takes a day (nil = unknown)
---@field slowest integer?   Disenchant: the material that sets that pace
---@field mats AXT.DEMatSales[]? Disenchant: each material and how fast it sells
---@field sdEach number?     Disenchant: spread of one item's value after the cut (std. deviation)
---@field cat string         its category for the Deals tab's filter (DL:Category)

local MIN_PROFIT = 100 -- 1s: ignore crumbs

DL.FLOOR = 0.05 -- deals are found once at the loosest margin; screens filter tighter
local PER_FRAME = 250

-- Caches. Vendor prices never change; market values (14-day averages) move slowly, so
-- they're refreshed every 3 hours instead of on every scan.
local vendorCache, fairCache = {}, {}
local FAIR_TTL = 3 * 3600

local function vendorPrice(id)
  local c = vendorCache[id]
  if c ~= nil then return c or nil end
  local name, _, _, _, _, _, _, _, _, _, sell = FI.GetItemInfo(id)
  if name then vendorCache[id] = (sell and sell > 0) and sell or false end
  return sell and sell > 0 and sell or nil
end

-- recent: the last 3 days' price (not counting this scan), and how many days it's from.
-- A 14-day value lags a falling market: an item that lost 70% this week still had a
-- "usual" price three times what it sells for now, and showed up as a huge flip.
local function fairValue(id, it, now)
  local c = fairCache[id]
  if c and now - c.t < FAIR_TTL then return c.v, c.lt, c.r, c.rn end
  -- (with a price pack: its days count as well as yours)
  local full = FI:Item(id) or it
  local v = FI.History.FairValue(full, now)
  local lt = FI.History.LongTerm(full, now)
  local r, rn = FI.History.RecentValue(full, now, 3)
  -- and the last day's, for items falling by the hour (a new market finding its level)
  local d1 = FI.History.RecentValue(full, now, 1)
  if d1 and r and d1 < r then r = d1 end
  fairCache[id] = { t = now, v = v, lt = lt, r = r, rn = rn }
  return v, lt, r, rn
end

-- ---------------------------------------------------------------------------
-- Rare finds: items that are seldom listed, worth something, and showing up
-- well under their usual price AND under the cheapest they normally go for.
-- ---------------------------------------------------------------------------
function DL:RareSettings()
  local st = FI.settings
  return st.rarePct or 0.20, st.rareMinGold or 50000, st.rareMinDays or 3
end

-- How many days in the last 60 anything was scanned (yours, guild, imported or the pack's)
local function scanDays60(realm, now)
  local today = math.floor(now / 86400)
  local days, n = FI.Pack:Days(realm), 0
  for d in pairs(realm.scanDays or {}) do days[d] = true end
  for d in pairs(days) do if today - d <= 60 then n = n + 1 end end
  return n
end

-- Is this item "rare"? Listed on at most half the days the AH was scanned, or
-- usually only a couple listed at a time.
local function isRare(it, lt, realmDays)
  if realmDays >= 5 and lt.days / realmDays <= 0.5 then return true end
  local h, n, total = it.h, 0, 0
  for i = 1, #h, STRIDE_OF_HISTORY do
    if h[i + 1] > 0 then n = n + 1; total = total + (h[i + 2] or 0) end
  end
  return n > 0 and total / n <= 3
end

-- Confidence from how many separate days back the "usual price"
local function confidence(days)
  if days >= 6 then return "Solid" end
  return "Thin"
end

-- Listings to judge: the scan's depth when it's current, else just the lowest price
-- (guild scans carry the lowest price but not depth). qtyKnown says which.
local function listings(it)
  if it.d and it.d[1] and it.dt and it.dt == it.seen then return it.d, true end
  return { it.min, 1 }, false
end

-- Units and profit for listings under `cutoff`, reselling at `worth` each
-- (at most `cap` units when given)
local function judge(levels, worth, cutoff, cap)
  local units, profit = 0, 0
  for i = 1, #levels, 2 do
    local p, q = levels[i], levels[i + 1]
    if p >= cutoff then break end -- levels are cheapest first
    if cap then q = math.min(q, cap - units) end
    if q <= 0 then break end
    units = units + q
    profit = profit + (worth - p) * q
  end
  return units, profit
end

-- Buy below this to make at least `margin` on each item you resell at `worth`
local function cutoffFor(worth, margin) return worth / (1 + margin) end

-- One item: its best deal at the loosest margin (DL.FLOOR), or nil
---@param id integer
---@param it AXT.Item
---@param now integer
---@return AXT.Deal?
local function evaluate(id, it, now)
  local levels, qtyKnown = listings(it)
  local cheapest = levels[1]
  -- the item can change between queuing and evaluating (a new scan landed)
  if not cheapest or not it.seen or now - it.seen > DL.maxAge then return nil end
  local best
  -- worth: what you get per item (after the AH cut when you resell on the AH)
  -- ref: the headline value (fair value, vendor price, disenchant value)
  local function consider(kind, worth, ref, cap)
    if not worth or worth <= 0 then return end
    local cutoff = cutoffFor(worth, kind == "Disenchant" and DL.DE_MIN_MARGIN or DL.FLOOR)
    if cheapest >= cutoff then return end
    local units, profit = judge(levels, worth, cutoff, cap)
    if profit >= MIN_PROFIT and (not best or profit > best.profit) then
      best = { kind = kind, worth = worth, ref = ref, units = units, profit = profit, cap = cap }
    end
  end
  local fair, lt, recent, recentDays = fairValue(id, it, now)
  -- never resell above what it went for in the last few days: a falling item is worth
  -- its recent price, not its 14-day one (rising items keep the lower 14-day value)
  if fair and recent and recent < fair then fair = recent end
  -- nor above the scan before this one: an item sliding all day (43g this morning, 17g
  -- at the last scan, 8g now) is worth 17g at most, not its morning price
  local h = it.h
  for i = #h - 3, 1, -STRIDE_OF_HISTORY do
    if h[i] < it.seen and h[i + 1] > 0 then
      if fair and now - h[i] <= 12 * 3600 and h[i + 1] < fair then fair = h[i + 1] end
      break
    end
  end
  -- gear with random suffixes: its price mixes every suffix, so flips and rare finds
  -- are judged per suffix further down, each against that suffix's own price
  local variants = FI.Suffix:Variants(FI:Realm(), id)

  -- Rare find?
  local rarePct, rareMin, rareDays = DL:RareSettings()
  if not variants and lt and lt.historical and lt.days >= rareDays and lt.historical >= rareMin
    and isRare(it, lt, DL.realmDays or 0)
    and cheapest <= lt.historical * (1 - rarePct) and cheapest < lt.typicalLow
    -- seen on 2+ of the last 3 days, it's not rare right now: judged by that price
    and not (recent and (recentDays or 0) >= 2 and cheapest > recent * (1 - rarePct)) then
    local relist = lt.historical
    if recent and (recentDays or 0) >= 2 then relist = math.min(relist, recent) end
    if qtyKnown then
      for i = 1, #levels, 2 do
        if levels[i] >= lt.typicalLow then relist = math.min(relist, levels[i] - 1); break end
      end
    end
    local worth = relist * (1 - CUT)
    local cutoff = math.min(lt.typicalLow, cutoffFor(worth, DL.FLOOR))
    local units, profit = judge(levels, worth, cutoff)
    if units > 0 and profit > 0 then
      best = {
        kind = "Rare", worth = worth, ref = lt.historical, units = units, profit = profit, relist = relist,
        typicalLow = lt.typicalLow, days = lt.days, confidence = confidence(lt.days),
        trendDown = lt.market and lt.market < lt.historical * 0.85 or false,
        under = (lt.historical - cheapest) / lt.historical * 100,
      }
    end
  end

  -- A flip needs buyers: an item whose history spans 3+ days with nothing sold in the
  -- last week has a "usual price" nobody pays. That's the price a seller can set by
  -- just keeping listings up, then list a few "cheaper" as bait: not a deal.
  -- (Sales are only measured between scans under 12 hours apart: it takes at least 6
  -- such gaps on 3 different days in the last week before "none sold" is believed, so
  -- someone who scans once a day still sees their deals.)
  local buyers = true
  do
    local h, sold7, gaps, days, prevT = it.h, 0, 0, {}, nil
    for i = 1, #h, STRIDE_OF_HISTORY do
      local t = h[i]
      if now - t <= 7 * 86400 then
        sold7 = sold7 + math.max(0, h[i + 3] or 0)
        if prevT and t - prevT <= 12 * 3600 then
          gaps = gaps + 1
          days[math.floor(t / 86400)] = true
        end
      end
      prevT = t
    end
    local nDays = 0
    for _ in pairs(days) do nDays = nDays + 1 end
    if sold7 <= 0 and gaps >= 6 and nDays >= 3 then buyers = false end
  end

  if fair and not best and not variants and buyers then
    -- Realistic relist price: fair value, unless other sellers are already listed
    -- below it (after the cheap ones you'd buy out). Then you'd have to undercut them.
    local relist = fair
    if qtyKnown then
      local dealLine = fair * (1 - CUT) / (1 + DL.FLOOR)
      for i = 1, #levels, 2 do
        if levels[i] >= dealLine then
          relist = math.min(fair, levels[i] - 1)
          break
        end
      end
    end
    consider("Flip", relist * (1 - CUT), fair)                     -- relist: the AH takes its cut
    if best and best.kind == "Flip" then best.relist = relist end
  end
  if variants then
    -- each suffix listed in this scan, against its own usual price (14-day median)
    for suffix, v in pairs(variants) do
      local vl = v.d
      local vfair = vl and vl[1] and v.seen and now - v.seen <= DL.maxAge and FI.Suffix:Value(v, now)
      if vfair then
        local relist = vfair
        local dealLine = vfair * (1 - CUT) / (1 + DL.FLOOR)
        for i = 1, #vl, 2 do
          if vl[i] >= dealLine then relist = math.min(vfair, vl[i] - 1); break end
        end
        local worth = relist * (1 - CUT)
        local cutoff = cutoffFor(worth, DL.FLOOR)
        if vl[1] < cutoff then
          local units, profit = judge(vl, worth, cutoff)
          if profit >= MIN_PROFIT and (not best or profit > best.profit) then
            best = { kind = "Flip", worth = worth, ref = vfair, units = units, profit = profit, relist = relist,
              suffix = suffix, suffixName = v.n, vPrice = vl[1], vLevels = vl, vSeen = v.seen }
          end
        end
      end
    end
  end
  local vendor = not (best and best.kind == "Rare") and vendorPrice(id)
  if vendor then consider("Vendor", vendor, vendor) end             -- NPC pays in full
  local DE = FI.Disenchant
  if not (best and best.kind == "Rare") and DE:Results(id) then
    -- mats sold on the AH, priced in the last day; count only as many units as the
    -- mats' sales cover in DE_SELL_DAYS (buying more would flood their market)
    local de, complete, parts = DE:Value(id, DL.DE_PRICE_AGE)
    if de and complete and parts and cheapest < cutoffFor(de * (1 - CUT), DL.DE_MIN_MARGIN) then
      local pace, slowest, mats = DE:ItemsPerDay(parts, de, now)
      local cap = pace and math.max(1, math.floor(pace * DL.DE_SELL_DAYS + 1e-6)) -- 19.999... is 20
      consider("Disenchant", de * (1 - CUT), de, cap)
      if best and best.kind == "Disenchant" then
        best.pace, best.slowest, best.mats = pace, slowest, mats
        best.sdEach = DE:Spread(parts) * (1 - CUT)
      end
    end
  end
  if not best then return nil end
  best.id = id
  local kindBefore = best.kind
  if best.suffix and kindBefore == "Flip" then
    -- one suffix's listings, not the whole item's
    cheapest, levels, qtyKnown = best.vPrice, best.vLevels, true
  else
    best.suffix, best.suffixName = nil, nil
  end
  best.vPrice, best.vLevels, best.vSeen = nil, nil, nil
  best.price = cheapest
  best.discount = (best.ref - cheapest) / best.ref * 100
  best.perItem = best.worth - cheapest                    -- on the cheapest one
  best.margin = best.perItem / cheapest * 100
  best.qtyKnown = qtyKnown
  best.levels = levels
  best.seen = it.seen
  return best
end

-- Units and profit of a deal at a stricter margin (e.g. 0.20); nil if it no longer
-- qualifies. Third value: units listed under that price before any cap.
---@param d AXT.Deal
---@param minMargin number
---@return integer? units
---@return number? profit
---@return integer? listed
function DL:At(d, minMargin)
  if d.kind == "Rare" then return d.units, d.profit, d.units end -- judged by its own rule
  if d.kind == "Disenchant" then minMargin = math.max(minMargin, DL.DE_MIN_MARGIN) end
  local cutoff = cutoffFor(d.worth, minMargin)
  if d.price >= cutoff then return nil end
  local units, profit = judge(d.levels, d.worth, cutoff, d.cap)
  if profit < MIN_PROFIT then return nil end
  local listed = d.cap and judge(d.levels, d.worth, cutoff) or units
  return units, profit, listed
end

-- ---------------------------------------------------------------------------
-- Categories, for the Deals tab's Category filter. They come from the game's own
-- item classes (GetItemInfoInstant knows them without asking the server), named in
-- the game's language. Trade goods are split by what they are, since that's what
-- people shop for: herbs, cooking meat, cloth, ore and so on. Each category has a key
-- that doesn't depend on the language ("7:9" for herbs, "0" for consumables), so the
-- one you picked is kept between sessions and survives a change of game language.
-- ---------------------------------------------------------------------------
local TRADE_GOODS = 7
-- the trade goods kinds that get their own category, in the order the list shows them
-- (English names in case the game has none); the rest stay under "Trade Goods"
local TRADE_SPLIT = {
  { 9, "Herb" }, { 8, "Cooking" }, { 5, "Cloth" }, { 6, "Leather" }, { 7, "Metal & Stone" },
  { 10, "Elemental" }, { 12, "Enchanting" }, { 1, "Parts" }, { 2, "Explosives" }, { 3, "Devices" },
}
local CLASS_NAMES = {
  [0] = "Consumable", [1] = "Container", [2] = "Weapon", [3] = "Gem", [4] = "Armor", [5] = "Reagent",
  [6] = "Projectile", [7] = "Trade Goods", [9] = "Recipe", [11] = "Quiver", [12] = "Quest", [13] = "Key",
  [15] = "Miscellaneous",
}
-- after the trade goods kinds: the rest of trade goods, then the other classes in this order
local CLASS_ORDER = { 7, 0, 9, 5, 3, 4, 2, 6, 11, 1, 15, 12, 13 }

local catOrder = {}
for i, s in ipairs(TRADE_SPLIT) do catOrder[TRADE_GOODS .. ":" .. s[1]] = i end
for i, classID in ipairs(CLASS_ORDER) do catOrder[tostring(classID)] = 20 + i end
local splitName = {}
for _, s in ipairs(TRADE_SPLIT) do splitName[s[1]] = s[2] end

local GetClassInfo = (C_Item and C_Item.GetItemClassInfo) or GetItemClassInfo
local GetSubClassInfo = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo
local catCache, catNames = {}, {}

-- An item's category key. Disenchant deals are filed under the item's own class
-- (Armor, Weapon), not under their materials: the row is the piece of gear you buy,
-- and it's what you'd search the AH for. So "Enchanting" lists the dust and essences
-- themselves, not gear to disenchant (pick Type: Disenchant for those).
---@param id integer
---@return string
function DL:Category(id)
  local k = catCache[id]
  if k then return k end
  local _, _, _, _, _, classID, subID = FI.GetItemInfoInstant(id)
  if not classID then return "other" end -- not known to this client (not cached: it may be later)
  if classID == TRADE_GOODS and splitName[subID] then k = TRADE_GOODS .. ":" .. subID else k = tostring(classID) end
  catCache[id] = k
  return k
end

-- A category's name in the game's language (English when the game has none)
---@param key string
---@return string
function DL:CategoryName(key)
  local n = catNames[key]
  if n then return n end
  local classID, subID = key:match("^(%d+):(%d+)$")
  if classID then
    classID, subID = tonumber(classID), tonumber(subID)
    n = GetSubClassInfo and (GetSubClassInfo(classID, subID)) -- (its 2nd value: is it armor)
    if not n or n == "" then n = splitName[subID] or "Trade Goods" end
  elseif tonumber(key) then
    classID = tonumber(key)
    n = GetClassInfo and (GetClassInfo(classID))
    if not n or n == "" then n = CLASS_NAMES[classID] or "Other" end
  else
    n = "Other"
  end
  catNames[key] = n
  return n
end

-- Where a category goes in the list: trade goods kinds first, then the classes
function DL:CategoryOrder(key)
  return catOrder[key] or (tonumber(key) and 100 + tonumber(key)) or 999
end

local function finish(d, now)
  d.cat = DL:Category(d.id)
  if d.kind == "Disenchant" then
    -- what matters is selling the materials: items' worth of them sold a day
    d.soldPerDay = d.pace
  else
    local it = FI:Realm().items[d.id]
    d.soldPerDay = it and FI.History.Stats(it, now).soldPerDay
  end
  -- which way it's heading: its price over 7 days, and its sales (Deals tab columns)
  local it = FI:Realm().items[d.id]
  if it then
    d.c7 = FI.History.Stats(it, now).c7
    d.volTrend = FI.History.VolumeTrend(it, now)
  end
  d.name, d.loading = FI:ItemName(d.id)
  if d.suffixName then d.name = d.suffixName end
end

local function candidates(realm, now, maxAge)
  local ids = {}
  for id, it in pairs(realm.items) do
    if it.min and it.seen and now - it.seen <= maxAge then ids[#ids + 1] = id end
  end
  return ids
end

-- Applies a minimum margin to a raw list (units and total profit recomputed)
function DL:Filter(list, minMargin)
  local out = {}
  for _, d in ipairs(list) do
    local units, profit, listed = self:At(d, minMargin)
    if units then
      local c = setmetatable({ units = units, profit = profit, listed = listed }, { __index = d })
      out[#out + 1] = c
    end
  end
  return out
end

-- All deals right now at self.minMargin, in one go (commands, tests)
function DL:Find(now)
  now = now or time()
  local realm = FI:Realm()
  CUT = FI:CutRate()
  self.realmDays = scanDays60(realm, now)
  local raw = {}
  for _, id in ipairs(candidates(realm, now, self.maxAge)) do
    local d = evaluate(id, realm.items[id], now)
    if d then finish(d, now); raw[#raw + 1] = d end
  end
  self.last = { scan = realm.lastScan, raw = raw, at = now }
  return self:Filter(raw, self.minMargin)
end

-- The same search spread over many frames, so a big AH never freezes the game.
-- onDone(raw) runs when it's finished. A newer run replaces one still going.
local runner = CreateFrame("Frame")
runner:Hide()
function DL:Run(onDone)
  local realm = FI:Realm()
  local now = time()
  CUT = FI:CutRate()
  self.realmDays = scanDays60(realm, now)
  self.job = { ids = candidates(realm, now, self.maxAge), i = 0, raw = {}, now = now, scan = realm.lastScan, onDone = onDone }
  runner:Show()
end
function DL:Running() return self.job ~= nil end

runner:SetScript("OnUpdate", function(self)
  local job = DL.job
  if not job then self:Hide(); return end
  local items = FI:Realm().items
  local last = math.min(#job.ids, job.i + PER_FRAME)
  local stopAt = FI:WorkUntil(6)
  for n = job.i + 1, last do
    -- at most ~6 ms of work per frame (less when other background work ran this frame)
    if n > job.i + 10 and debugprofilestop() > stopAt then last = n - 1; break end
    local id = job.ids[n]
    local it = items[id]
    local d = it and evaluate(id, it, job.now)
    -- (finished here, inside the time limit: all at the end was one long frame)
    if d then finish(d, job.now); job.raw[#job.raw + 1] = d end
  end
  job.i = last
  if job.i >= #job.ids then
    DL.last = { scan = job.scan, raw = job.raw, at = job.now }
    DL.job = nil
    self:Hide()
    if job.onDone then job.onDone(job.raw) end
    FI:Fire("FI_DEALS_READY")
  end
end)

-- Cached deals for the latest scan (nil while none have been found yet)
function DL:Latest()
  local realm = FI:Realm()
  if self.last and self.last.scan == realm.lastScan then return self.last.raw end
end

-- ---------------------------------------------------------------------------
-- Deal alerts: after a live scan, a pop-up when new deals add up to enough gold
-- ---------------------------------------------------------------------------
-- Clicking a pop-up opens the Deals tab: a Category filter that would hide the deal
-- it names is cleared, so the deal is there to see
local function reveal(d)
  local cat = FI.settings.dealCategory
  if cat and cat ~= d.cat then FI.settings.dealCategory = nil end
end

local function alert(raw)
  if FI.settings.dealAlerts ~= true then return end -- AuctionX: off unless turned on (/axt deals alert on)
  local threshold = FI.settings.dealAlertGold or 50000 -- 5g
  local deals = DL:Filter(raw, DL.alertMargin)
  local seen = DL.alerted or {}
  local fresh, total = 0, 0
  local top ---@type AXT.Deal?
  local now = {}
  for _, d in ipairs(deals) do
    now[d.id] = true
    if not seen[d.id] then
      fresh = fresh + 1
      total = total + d.profit
      if not top or d.profit > top.profit then top = d end
    end
  end
  DL.alerted = now
  -- Rare finds: one pop-up for the best new one, whatever the total
  if FI.settings.rareAlerts == true then -- AuctionX: off unless turned on (/axt rare on)
    local rareSeen = DL.rareAlerted or {}
    local bestRare
    local nowRare = {}
    for _, d in ipairs(raw) do
      if d.kind == "Rare" then
        nowRare[d.id] = true
        if not rareSeen[d.id] and (not bestRare or d.profit > bestRare.profit) then bestRare = d end
      end
    end
    DL.rareAlerted = nowRare
    if bestRare then
      FI.Alerts:Toast(bestRare.id,
        ("Rare find: %s"):format(bestRare.name),
        ("%s, %d%% under its usual %s (seen %d days). Click to view."):format(FI.Coins(bestRare.price), math.floor(bestRare.under), FI.Coins(bestRare.ref), bestRare.days),
        function() FI.DealsTab.kind = "Rare"; reveal(bestRare); FI.UI:Show("deals") end)
      return
    end
  end
  if top and fresh > 0 and total >= threshold then
    FI.Alerts:Toast(top.id,
      ("%d new deal%s worth %s"):format(fresh, fresh == 1 and "" or "s", FI.Coins(total)),
      ("Best: %s, +%s each (%d%% margin). Click to view."):format(top.name, FI.Coins(top.perItem), math.floor(top.margin)),
      function() reveal(top); FI.UI:Show("deals") end)
  end
end

-- After a scan (yours or a guildmate's), wait for things to settle, then search once.
-- Several guild scans arriving together cause one search, not several.
-- Pop-ups only come from your own scans: a guildmate's scan updates the Deals tab
-- quietly (/axt deals guildalerts on brings their pop-ups back).
local ownScan = false
FI:On("FI_SCAN_DONE", function(_, _, from)
  if from == nil or FI.settings.guildDealAlerts then ownScan = true end
  FI:Debounce("deals", 2, function()
    local loud = ownScan
    ownScan = false
    DL:Run(loud and alert or nil)
  end)
end)

-- Looking at the other market: its deals (quietly)
FI:On("FI_MARKET_CHANGED", function()
  FI:Debounce("deals", 0.2, function() DL:Run() end)
end)

-- Found out an item can't be disenchanted (or can): search again without alerts
FI:On("FI_DISENCHANT_LEARNED", function()
  FI:Debounce("deals", 1, function() DL:Run() end)
end)
