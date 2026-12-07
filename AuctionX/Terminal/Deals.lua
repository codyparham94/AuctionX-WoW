-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: deal finder
-- Looks at the latest scan for listings priced well under what the item is worth:
--   Rare       - a seldom-listed item well under its usual (60-day) price and its usual lows
--   Flip       - under its market value (14-day, recent days weighted); relist near it
--   Vendor     - under what an NPC vendor pays for it; buy and vendor, no waiting
--   Disenchant - gear under its estimated disenchant value
-- A deal must leave a margin (5%+ by default) after the AH's 5% cut where you'd
-- resell on the AH. Total profit counts the units under the deal price (from depth).
-- Flips and rare finds count only as many as the AH buys in SELL_DAYS at the item's est.
-- sales a day (every unit when no sales have been measured yet: `noSales` says so).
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
DL.SELL_DAYS = 3             -- flips and rare finds: count only what the AH buys in 3 days
-- Risk flags on Deals and Resets rows (DL:Risks): every threshold is here
DL.RISK = {
  SLOW = 1,        -- est. sales a day under this: low volume
  FEW_LISTED = 3,  -- fewer listed in all than this: one seller can set the price (the Overview's "thin")
  FEW_DAYS = 6,    -- fewer separate days of prices than this: thin history (a rare find's "Rare?")
  FALLING = -15,   -- its price changed this much (%) or worse in 7 days
  SWING = 25,      -- its price moves this much (%) or more from one day to the next: volatile
  SWING_DAYS = 4,  -- ...judged on at least this many days of prices
  JUMP = 100,      -- its price rose this much (%) or more in 7 days: an unusual price
  WINDOW = 14,     -- days looked at for swings and lone odd prices
  ABOVE = 2,       -- its 14-day price is this many times its 60-day one, or more: an unusual price
  STALE = 6 * 3600, -- a reset from a scan older than this (what History.Stats calls stale)
}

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
---@field cap integer?       most units counted: Disenchant, what its materials' sales cover in DE_SELL_DAYS; Flip and Rare, what the AH buys in SELL_DAYS
---@field noSales boolean?   Flip and Rare: no sales measured yet, so nothing limits the units
---@field basis "fair"|"recent"|"day"|"prev"|"suffix"|"usual"|nil Flip and Rare: the price the relist price starts from: its 14-day market value, its last 3 days' price (lower), its last day's (lower still), the scan before this one (lower), a suffix's own 14-day price, a rare find's 60-day price (a suffix flip, `suffix` set: "suffix", or that suffix's last 3 days' price or yesterday's, "recent" or "prev", when lower)
---@field shareOf integer?   suffix flip: the suffixes listed lately; its units are capped at this share of the item's sales
---@field fair14 number?     Flip: its 14-day market value before anything lowered it
---@field base number?       Flip and Rare: the price `basis` gives
---@field prevT integer?     basis "prev": when that scan was
---@field wall number?       Flip and Rare: the cheapest listing left after you buy, when the relist price goes just under it
---@field histDays integer?  Flip: separate days of prices in the last 60
---@field usual60 number?    Flip: its 60-day median price
---@field pace number?       Disenchant: items' worth of materials the AH takes a day (nil = unknown)
---@field slowest integer?   Disenchant: the material that sets that pace
---@field mats AXT.DEMatSales[]? Disenchant: each material and how fast it sells
---@field sdEach number?     Disenchant: spread of one item's value after the cut (std. deviation)
---@field risks AXT.Risk[]?   Flip and Rare: its risk flags (DL:Risks), worst first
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
  -- (kept per market: Booty Bay's price of an item isn't Orgrimmar's)
  local market = FI.market or "home"
  local c = fairCache[id]
  if c and c.m == market and now - c.t < FAIR_TTL then return c.v, c.lt, c.r, c.rn, c.day end
  -- (with a price pack: its days count as well as yours)
  local full = FI:Item(id) or it
  -- LongTerm works out the 14-day market value too: the same call, not done twice
  local lt = FI.History.LongTerm(full, now)
  local v = lt and lt.market or nil
  local r, rn = FI.History.RecentValue(full, now, 3)
  -- and the last day's, for items falling by the hour (a new market finding its level)
  -- (day: it's the last day's price, so it's labelled as such)
  local d1 = FI.History.RecentValue(full, now, 1)
  local day = d1 and r and d1 < r or nil
  if day then r = d1 end
  fairCache[id] = { t = now, m = market, v = v, lt = lt, r = r, rn = rn, day = day }
  return v, lt, r, rn, day
end
-- New prices merged in (an import, a guildmate's history, the price pack loaded or
-- dropped): values worked out before them are out of date
FI:On("FI_DATA_MERGED", function() fairCache = {} end)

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
  if days >= DL.RISK.FEW_DAYS then return "Solid" end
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

-- A flip or rare find's relist price, under every listing you'd leave unbought. You buy
-- the levels under cutoffOf(what you keep at that price), at most `cap` units; anything
-- cheaper than the relist price that's left would sell before yours, so the relist goes
-- just under it. That lowers what you keep and so the cutoff, which can leave more
-- behind: again, until it stops falling (it only ever falls, so this ends). keep: the
-- share of a sale you keep after the AH cut. Returns the relist price and that listing.
-- cutShort: a scan keeps only the cheapest 10 prices, and more were listed above them.
-- What's above is unseen, so when every kept price would be bought, the next listing
-- is taken as just above the dearest one kept: relisting at full value would assume an
-- empty book there. (Relisted at that price, the dearest kept one is no longer bought,
-- so it ends up as the wall: such a deal pays only on what's well under it.)
local function settle(levels, relist, wall, cutoffOf, cap, keep, cutShort)
  while true do
    local cutoff, units, left = cutoffOf(relist * keep), 0, nil
    for i = 1, #levels, 2 do
      local p, q = levels[i], levels[i + 1]
      -- (a level the cap stops in has units left at that price too)
      if p >= cutoff or (cap and units + q > cap) then left = p; break end
      units = units + q
    end
    if not left and cutShort and levels[1] then left = levels[#levels - 1] + 1 end
    if not left or left - 1 >= relist then return relist, wall end
    relist, wall = left - 1, left
  end
end

-- Units in a depth list (flat price, quantity pairs)
local function stored(levels)
  local n = 0
  for i = 2, #levels, 2 do n = n + levels[i] end
  return n
end

-- One item: its best deal at the loosest margin (DL.FLOOR), or nil
---@param id integer
---@param it AXT.Item
---@param now integer
---@return AXT.Deal?
-- An item's stats, worked out once for both evaluate and finish (the same item and
-- time give the same stats; evaluate starts each item afresh)
local statsIt, statsNow, statsOf
local function stats(it, now)
  if statsIt ~= it or statsNow ~= now then
    statsIt, statsNow, statsOf = it, now, FI.History.Stats(it, now)
  end
  return statsOf
end

-- Disenchant material prices, worked out once per search (nil outside one)
local deMemo

local function evaluate(id, it, now)
  statsIt = nil
  local levels, qtyKnown = listings(it)
  local cheapest = levels[1]
  -- the item can change between queuing and evaluating (a new scan landed)
  if not cheapest or not it.seen or now - it.seen > DL.maxAge then return nil end
  -- more listed than the kept prices hold: the scan's book was cut off (see settle)
  local cutShort = qtyKnown and stored(levels) < (it.qty or 0)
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
  local fair, lt, recent, recentDays, lastDay = fairValue(id, it, now)
  -- never resell above what it went for in the last few days: a falling item is worth
  -- its recent price, not its 14-day one (rising items keep the lower 14-day value)
  -- ("day": the last day's price was lower still, and is the one used)
  local recentBasis = lastDay and "day" or "recent"
  local fair14, basis, prevScanT = fair, "fair", nil
  if fair and recent and recent < fair then fair = recent; basis = recentBasis end
  -- nor above the scan before this one: an item sliding all day (43g this morning, 17g
  -- at the last scan, 8g now) is worth 17g at most, not its morning price
  -- (a lone odd price at that scan, History.Spike, isn't its price: the one before it is)
  local h = it.h
  for i = #h - 3, 1, -STRIDE_OF_HISTORY do
    if h[i] < it.seen and h[i + 1] > 0 and not FI.History.Spike(h, i) then
      if fair and now - h[i] <= 12 * 3600 and h[i + 1] < fair then
        fair = h[i + 1]; basis = "prev"; prevScanT = h[i]
      end
      break
    end
  end
  -- gear with random suffixes: its price mixes every suffix, so flips and rare finds
  -- are judged per suffix further down, each against that suffix's own price
  local variants = FI.Suffix:Variants(FI:Realm(), id)
  -- Flips and rare finds: at most what the AH buys in SELL_DAYS at its est. sales a day
  -- (at least 1). No limit while no sales have been measured: `unknown` says so.
  local salesCap, salesKnown, salesAsked
  local function sales()
    if not salesAsked then
      salesAsked = true
      local spd = stats(it, now).soldPerDay
      salesKnown = spd ~= nil
      salesCap = spd and math.max(1, math.floor(spd * DL.SELL_DAYS + 1e-6)) or nil
    end
    return salesCap, not salesKnown
  end

  -- A flip needs buyers: an item whose history spans 3+ days with nothing sold in the
  -- last week has a "usual price" nobody pays. That's the price a seller can set by
  -- just keeping listings up, then list a few "cheaper" as bait: not a deal.
  -- (Sales are only measured between scans under 12 hours apart: it takes at least 6
  -- such gaps on 3 different days in the last week before "none sold" is believed, so
  -- someone who scans once a day still sees their deals.)
  -- (only worked out when it decides something, once: newest first, back to a week
  -- ago, and the history is in time order, so the point before each is the previous one)
  -- Sales are History.SoldAt's (a scan that missed listings and the next one that saw
  -- them back is no sale), and only drops while some stayed listed count: the whole lot
  -- gone at once is more often a seller cancelling or letting them expire, and a seller
  -- posting and cancelling all week mustn't pass for buyers.
  local buyers
  local function hasBuyers()
    if buyers ~= nil then return buyers end
    local h, sold7, gaps, nDays, lastDay = it.h, 0, 0, 0, nil
    local S = STRIDE_OF_HISTORY
    for i = #h - S + 1, 1, -S do
      local t = h[i]
      if now - t > 7 * 86400 then break end
      if (h[i + 2] or 0) > 0 then sold7 = sold7 + FI.History.SoldAt(h, i) end
      local prevT = h[i - S]
      -- (an imported or price pack point, sold < 0, measured no sales: no watched gap)
      if prevT and t - prevT <= 12 * 3600 and (h[i + 3] or 0) >= 0 and (h[i - S + 3] or 0) >= 0 then
        gaps = gaps + 1
        local d = math.floor(t / 86400)
        if d ~= lastDay then nDays, lastDay = nDays + 1, d end
      end
    end
    buyers = not (sold7 <= 0 and gaps >= 6 and nDays >= 3)
    return buyers
  end

  -- Rare find?
  -- (an item listed on most of the days the AH was scanned, or on 2 of the last 3, with
  -- usually only a few up, is "rare" too: but then one seller keeping a few up all week
  -- sets its usual price, so it needs buyers like a flip does)
  local rarePct, rareMin, rareDays = DL:RareSettings()
  local realmDays = DL.realmDays or 0
  if not variants and lt and lt.historical and lt.days >= rareDays and lt.historical >= rareMin
    and isRare(FI:Item(id) or it, lt, realmDays)
    and cheapest <= lt.historical * (1 - rarePct) and cheapest < lt.typicalLow
    -- seen on 2+ of the last 3 days, it's not rare right now: judged by that price
    and not (recent and (recentDays or 0) >= 2 and cheapest > recent * (1 - rarePct))
    and ((realmDays > 0 and lt.days / realmDays <= 0.5 and (recentDays or 0) < 2) or hasBuyers()) then
    local relist, rbasis, wall = lt.historical, "usual", nil
    if recent and (recentDays or 0) >= 2 and recent < relist then relist, rbasis = recent, recentBasis end
    local base = relist
    -- bought only under the cheapest it typically goes for (and a 5% margin)
    local function cutoffOf(w) return math.min(lt.typicalLow, cutoffFor(w, DL.FLOOR)) end
    local cap, unknown = sales()
    if qtyKnown then relist, wall = settle(levels, relist, nil, cutoffOf, cap, 1 - CUT, cutShort) end
    local worth = relist * (1 - CUT)
    local cutoff = cutoffOf(worth)
    local units, profit = judge(levels, worth, cutoff, cap)
    if units > 0 and profit >= MIN_PROFIT then
      best = {
        kind = "Rare", worth = worth, ref = lt.historical, units = units, profit = profit, relist = relist,
        cap = cap, noSales = unknown or nil, keep = 1 - CUT,
        basis = rbasis, base = base, wall = wall,
        typicalLow = lt.typicalLow, days = lt.days, confidence = confidence(lt.days),
        trendDown = lt.market and lt.market < lt.historical * 0.85 or false,
        under = (lt.historical - cheapest) / lt.historical * 100,
      }
    end
  end

  if fair and not best and not variants and hasBuyers() then
    -- Realistic relist price: fair value, unless other sellers are already listed
    -- below it (after the cheap ones you'd buy out). Then you'd have to undercut them.
    local relist, wall = fair, nil
    local cap, unknown = sales()
    if qtyKnown then
      relist, wall = settle(levels, fair, nil, function(w) return cutoffFor(w, DL.FLOOR) end, cap, 1 - CUT, cutShort)
    end
    consider("Flip", relist * (1 - CUT), fair, cap)                -- relist: the AH takes its cut
    if best and best.kind == "Flip" then
      best.relist, best.noSales, best.keep = relist, unknown or nil, 1 - CUT
      best.basis, best.fair14, best.base, best.prevT, best.wall = basis, fair14, fair, prevScanT, wall
      best.histDays, best.usual60 = lt and lt.days, lt and lt.historical
    end
  end
  if variants and hasBuyers() then
    -- each suffix listed in this scan, against its own usual price (14-day median), with
    -- the same guards as a flip: the item needs buyers (every suffix's sales together:
    -- one suffix's alone are seldom measured), and a suffix whose price fell lately is
    -- worth that, not its 14-day price
    local today = math.floor(now / 86400)
    -- the sales are every suffix's together: each suffix listed lately gets its share
    local active = 0
    for _, v in pairs(variants) do
      local vh = v.h
      if vh and vh[#vh - 1] and vh[#vh - 1] >= today - FI.Suffix.VALUE_DAYS then active = active + 1 end
    end
    for suffix, v in pairs(variants) do
      local vl = v.d
      local vfair = vl and vl[1] and v.seen and now - v.seen <= DL.maxAge and FI.Suffix:Value(v, now)
      if vfair then
        local fair, vbasis, prices = vfair, "suffix", {}
        -- its last 3 days' price (the median of them), and yesterday's, not counting today's
        local vh, yesterday = v.h, nil
        for i = 1, #vh, 2 do
          local day, p = vh[i], vh[i + 1]
          if day < today and day >= today - 3 and p > 0 then
            prices[#prices + 1] = p
            if day == today - 1 then yesterday = p end
          end
        end
        if prices[1] then
          table.sort(prices)
          local r = prices[math.floor((#prices + 1) / 2)]
          if r < fair then fair, vbasis = r, "recent" end
        end
        if yesterday and yesterday < fair then fair, vbasis = yesterday, "prev" end
        local cap, unknown = sales()
        if cap and active > 1 then cap = math.max(1, math.floor(cap / active)) end
        local vShort = stored(vl) < (v.qty or 0)
        local relist, wall = settle(vl, fair, nil, function(w) return cutoffFor(w, DL.FLOOR) end, cap, 1 - CUT, vShort)
        local worth = relist * (1 - CUT)
        local cutoff = cutoffFor(worth, DL.FLOOR)
        if vl[1] < cutoff then
          local units, profit = judge(vl, worth, cutoff, cap)
          if profit >= MIN_PROFIT and (not best or profit > best.profit) then
            best = { kind = "Flip", worth = worth, ref = fair, units = units, profit = profit, relist = relist,
              cap = cap, noSales = unknown or nil, basis = vbasis, base = fair, fair14 = vfair, wall = wall, keep = 1 - CUT,
              suffix = suffix, suffixName = v.n, vPrice = vl[1], vLevels = vl, vSeen = v.seen,
              vShort = vShort, vQty = v.qty, shareOf = active > 1 and active or nil }
          end
        end
      end
    end
  end
  -- (a vendor or disenchanting can pay more than a rare find's relist: the most wins)
  local vendor = vendorPrice(id)
  if vendor then consider("Vendor", vendor, vendor) end             -- NPC pays in full
  local DE = FI.Disenchant
  if DE:Results(id) then
    -- mats sold on the AH, priced in the last day; count only as many units as the
    -- mats' sales cover in DE_SELL_DAYS (buying more would flood their market)
    local de, complete, parts = DE:Value(id, DL.DE_PRICE_AGE, deMemo)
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
  local seen, total = it.seen, it.qty
  if best.suffix and kindBefore == "Flip" then
    -- one suffix's listings, not the whole item's, seen when that suffix was
    cheapest, levels, qtyKnown, cutShort = best.vPrice, best.vLevels, true, best.vShort
    seen, total = best.vSeen or seen, best.vQty
  else
    best.suffix, best.suffixName = nil, nil
  end
  best.vPrice, best.vLevels, best.vSeen, best.vShort, best.vQty = nil, nil, nil, nil, nil
  best.price = cheapest
  best.discount = (best.ref - cheapest) / best.ref * 100
  best.perItem = best.worth - cheapest                    -- on the cheapest one
  best.margin = best.perItem / cheapest * 100
  best.qtyKnown = qtyKnown
  best.levels = levels
  best.seen = seen
  if qtyKnown then
    -- everything listed, not just the cheapest 10 prices kept
    best.totalListed = math.max(stored(levels), total or 0)
    best.cutShort = cutShort or nil
  end
  return best
end

-- Units and profit of a deal at a stricter margin (e.g. 0.20); nil if it no longer
-- qualifies. Third value: units listed under that price before any cap. A flip or rare
-- find buys fewer at a stricter margin, and what it leaves can undercut its relist
-- price: then the fourth value is { relist, wall, worth } at that margin.
---@param d AXT.Deal
---@param minMargin number
---@return integer? units
---@return number? profit
---@return integer? listed
---@return table? relisted
function DL:At(d, minMargin)
  if d.kind == "Disenchant" then minMargin = math.max(minMargin, DL.DE_MIN_MARGIN) end
  local worth, relist, wall = d.worth, d.relist, d.wall
  local cutoffOf
  if relist and d.keep then
    -- (a rare find also buys only under the cheapest it typically goes for)
    local low = d.kind == "Rare" and d.typicalLow or nil
    cutoffOf = function(w)
      local c = cutoffFor(w, minMargin)
      return low and math.min(low, c) or c
    end
    if d.qtyKnown then relist, wall = settle(d.levels, relist, wall, cutoffOf, d.cap, d.keep, d.cutShort) end
    if relist ~= d.relist then worth = relist * d.keep end
  end
  local cutoff = cutoffOf and cutoffOf(worth) or cutoffFor(worth, minMargin)
  if d.price >= cutoff then return nil end
  local units, profit = judge(d.levels, worth, cutoff, d.cap)
  if profit < MIN_PROFIT then return nil end
  local listed = d.cap and judge(d.levels, worth, cutoff) or units
  if relist ~= d.relist then return units, profit, listed, { relist, wall, worth } end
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

-- ---------------------------------------------------------------------------
-- Risk flags: cautions on a row, each with the numbers behind it. They're read from
-- the item's own price history and sales, with the guards used everywhere else: a lone
-- odd price is History.Spike, "few listed" is the Overview's thin market, "few days" is
-- a rare find's "Rare?". A flag is a reason to look closer, never proof of anything.
-- ---------------------------------------------------------------------------
---@class AXT.Risk
---@field key "odd"|"falling"|"volatile"|"slow"|"new"|"stale"
---@field label string
---@field why string

---@param it AXT.Item
---@param now integer
---@param o { soldPerDay: number?, c7: number?, days: integer?, listed: integer?, rare: boolean?, fair14: number?, usual60: number?, scanned: integer? }
---@return AXT.Risk[]  worst first; empty when there's nothing to flag
function DL:Risks(it, now, o)
  local R, out = DL.RISK, {}
  local function flag(key, label, why) out[#out + 1] = { key = key, label = label, why = why } end
  local h = it and it.h or {}
  local byDay, order, days60, nDays, spikes = {}, {}, {}, 0, 0
  for i = 1, #h, STRIDE_OF_HISTORY do
    local t, m = h[i], h[i + 1]
    local age = now - t
    if m > 0 and t ~= it.seen and age <= 60 * 86400 then
      local spike = FI.History.Spike(h, i)
      local day = math.floor(t / 86400)
      if not spike and not days60[day] then days60[day] = true; nDays = nDays + 1 end
      if age <= R.WINDOW * 86400 then
        if spike then
          spikes = spikes + 1
        else
          local e = byDay[day]
          if not e then e = { sum = 0, n = 0 }; byDay[day] = e; order[#order + 1] = e end
          e.sum, e.n = e.sum + m, e.n + 1
        end
      end
    end
  end
  -- an unusual price: lone listings far off the scans around them, or a sudden jump
  local odd = {}
  if spikes > 0 then
    odd[#odd + 1] = ("%d scan%s in the last %d days had a lone price 4x off the scans around it"):format(spikes, spikes == 1 and "" or "s", R.WINDOW)
  end
  if o.c7 and o.c7 >= R.JUMP then odd[#odd + 1] = ("its price is up %d%% in 7 days"):format(math.floor(o.c7 + 0.5)) end
  if o.fair14 and o.usual60 and o.usual60 > 0 and o.fair14 >= o.usual60 * R.ABOVE then
    odd[#odd + 1] = ("its 14-day price is %.1fx its 60-day one"):format(o.fair14 / o.usual60)
  end
  if odd[1] then
    flag("odd", "Unusual price", table.concat(odd, ", and ") .. ". One or two listings can set a price like that: look at its chart before you buy.")
  end
  if o.c7 and o.c7 <= R.FALLING then
    flag("falling", "Falling", ("its price fell %d%% in 7 days: this may be a falling price, not a bargain."):format(math.floor(-o.c7 + 0.5)))
  end
  -- volatile: how far its daily price typically moves from one day to the next
  if #order >= R.SWING_DAYS then
    local moves, lo, hi = {}, math.huge, 0
    for i, e in ipairs(order) do
      local v = e.sum / e.n
      lo, hi = math.min(lo, v), math.max(hi, v)
      if i > 1 then
        local before = order[i - 1].sum / order[i - 1].n
        moves[#moves + 1] = math.abs(v / before - 1) * 100
      end
    end
    table.sort(moves)
    local typical = moves[math.floor((#moves + 1) / 2)]
    if typical >= R.SWING then
      flag("volatile", "Volatile", ("its price moves about %d%% from one day to the next (%s to %s in the last %d days): the price you relist at may not hold."):format(
        math.floor(typical + 0.5), FI.Coins(math.floor(lo + 0.5)), FI.Coins(math.floor(hi + 0.5)), R.WINDOW))
    end
  end
  -- low volume (a rare find is seldom sold and seldom listed by nature: for it, only
  -- none sold at all is flagged)
  local slow = {}
  local spd = o.soldPerDay
  if spd and spd <= 0 then slow[#slow + 1] = "none seen selling in the last 7 days"
  elseif spd and spd < R.SLOW and not o.rare then slow[#slow + 1] = ("it sells about %.1f a day"):format(spd) end
  if o.listed and o.listed < R.FEW_LISTED and not o.rare then
    slow[#slow + 1] = ("only %d listed in all, so one seller can set the price"):format(o.listed)
  end
  if slow[1] then flag("slow", "Low volume", table.concat(slow, ", and ") .. ". It may take a while to sell.") end
  local days = o.days or nDays
  if days < R.FEW_DAYS then
    flag("new", "Thin history", ("only %d day%s of prices in the last 60: its usual price may be off."):format(days, days == 1 and "" or "s"))
  end
  if o.scanned and now - o.scanned > R.STALE then
    flag("stale", "Old scan", ("these listings are from a scan %s: they may be gone or repriced. Scan again before you buy."):format(FI.Ago(o.scanned)))
  end
  return out
end

-- (a suffix's daily prices carry no quantity: given one over History.Spike's "3 or
-- fewer listed", so none of them is taken for a lone odd price)
local SUFFIX_QTY = 99

local function finish(d, now, realm)
  d.cat = DL:Category(d.id)
  realm = realm or FI:Realm()
  -- sales are measured by your own (and guild) scans, as the units counted were; prices
  -- are read from what the value was worked out from: with a price pack, its days too.
  -- (Read from your scans alone, a flip valued on three weeks of the pack's prices could
  -- never be "Falling", "Volatile" or "Unusual": your two days didn't show it.)
  local it = realm.items[d.id]
  local full = FI:Item(d.id, realm) or it
  if d.kind == "Disenchant" then
    -- what matters is selling the materials: items' worth of them sold a day
    d.soldPerDay = d.pace
  else
    d.soldPerDay = it and stats(it, now).soldPerDay
  end
  -- which way it's heading: its price over 7 days, and its sales (Deals tab columns)
  if it then
    d.c7 = stats(full, now).c7
    d.volTrend = FI.History.VolumeTrend(it, now)
  end
  local v = d.suffix and FI.Suffix:Variants(realm, d.id)
  v = v and v[d.suffix]
  if v and v.h then
    -- a suffix flip is priced by that suffix: its flags and 7-day change are read from
    -- that suffix's own days, not every suffix's prices mixed together
    local today, h, back = math.floor(now / 86400), {}, nil
    for i = 1, #v.h, 2 do
      local day, p = v.h[i], v.h[i + 1]
      if day < today then
        h[#h + 1], h[#h + 2], h[#h + 3], h[#h + 4] = day * 86400 + 43200, p, SUFFIX_QTY, 0
        if p > 0 and day <= today - 7 and day >= today - 14 then back = p end
      end
    end
    d.c7 = back and v.mkt and v.mkt > 0 and (v.mkt - back) / back * 100 or nil
    d.histDays = nil
    d.risks = DL:Risks({ h = h }, now, { soldPerDay = d.soldPerDay, c7 = d.c7, listed = d.totalListed })
    for i = 1, #h, 4 do if h[i + 1] > 0 and now - h[i] <= 60 * 86400 then d.histDays = (d.histDays or 0) + 1 end end
  elseif it and (d.kind == "Flip" or d.kind == "Rare") then
    d.risks = DL:Risks(full, now, { soldPerDay = d.soldPerDay, c7 = d.c7, days = d.histDays or d.days, listed = d.totalListed, rare = d.kind == "Rare",
      fair14 = d.fair14, usual60 = d.usual60 })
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
    local units, profit, listed, re = self:At(d, minMargin)
    if units then
      local c = setmetatable({ units = units, profit = profit, listed = listed }, { __index = d })
      if re then
        -- relisted lower at this margin: what you keep and the margin follow
        c.relist, c.wall, c.worth = re[1], re[2], re[3]
        c.perItem = re[3] - d.price
        c.margin = c.perItem / d.price * 100
      end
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
  deMemo = {}
  for _, id in ipairs(candidates(realm, now, self.maxAge)) do
    local d = evaluate(id, realm.items[id], now)
    if d then finish(d, now); raw[#raw + 1] = d end
  end
  deMemo = nil
  self.last = { realm = realm, scan = realm.lastScan, raw = raw, at = now }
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
  -- a quiet search replacing a search of the same scan that was going to show a pop-up
  -- (the Deals tab opening mid-search, say) keeps the pop-up
  local old = self.job
  if not onDone and old and old.realm == realm and old.scan == realm.lastScan then onDone = old.onDone end
  self.job = { realm = realm, ids = candidates(realm, now, self.maxAge), i = 0, raw = {}, now = now, scan = realm.lastScan, onDone = onDone, de = {} }
  runner:Show()
end
function DL:Running() return self.job ~= nil end

runner:SetScript("OnUpdate", function(self)
  local job = DL.job
  if not job then self:Hide(); return end
  -- the market changed mid-search: these are the other market's items, at its prices
  -- and cut. Drop it; the market change starts a search of its own.
  if job.realm ~= FI:Realm() then DL.job = nil; self:Hide(); return end
  local items = job.realm.items
  local last = math.min(#job.ids, job.i + PER_FRAME)
  local stopAt = FI:WorkUntil(6)
  deMemo = job.de
  for n = job.i + 1, last do
    -- at most ~6 ms of work per frame (less when other background work ran this frame),
    -- but always one item, so a busy frame can't stall the search
    if n > job.i + 1 and debugprofilestop() > stopAt then last = n - 1; break end
    local id = job.ids[n]
    local it = items[id]
    local d = it and evaluate(id, it, job.now)
    -- (finished here, inside the time limit: all at the end was one long frame)
    if d then finish(d, job.now, job.realm); job.raw[#job.raw + 1] = d end
  end
  deMemo = nil
  job.i = last
  if job.i >= #job.ids then
    DL.last = { realm = job.realm, scan = job.scan, raw = job.raw, at = job.now }
    DL.job = nil
    self:Hide()
    if job.onDone then job.onDone(job.raw) end
    FI:Fire("FI_DEALS_READY")
  end
end)

-- Cached deals for the latest scan (nil while none have been found yet)
function DL:Latest()
  local realm = FI:Realm()
  if self.last and self.last.realm == realm and self.last.scan == realm.lastScan then return self.last.raw end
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
  -- (two switches, each its own: rare finds still pop up with deal pop-ups off)
  -- AuctionX: both off unless turned on (/axt deals alert on, /axt rare on)
  local dealsOn, rareOn = FI.settings.dealAlerts == true, FI.settings.rareAlerts == true
  if not dealsOn and not rareOn then return end
  local threshold = FI.settings.dealAlertGold or 50000 -- 5g
  -- what was already shown is kept per market: a scan at Booty Bay and then one at home
  -- must not pop up the home deals again as "new"
  local mk = FI.market or "home"
  if DL.alertedFor ~= mk then
    DL.alertedBy = DL.alertedBy or {}
    DL.alertedBy[DL.alertedFor or "home"] = { DL.alerted, DL.rareAlerted }
    local b = DL.alertedBy[mk]
    DL.alerted, DL.rareAlerted, DL.alertedFor = b and b[1], b and b[2], mk
  end
  local deals = dealsOn and DL:Filter(raw, DL.alertMargin) or {}
  local seen = DL.alerted or {}
  local fresh, total = 0, 0
  local top ---@type AXT.Deal?
  local now = {}
  for _, d in ipairs(deals) do
    -- (rare finds have their own pop-up: counted here too, one popped up twice)
    if not (rareOn and d.kind == "Rare") then
      -- (each suffix of an item is its own deal)
      local key = d.suffix and (d.id .. ":" .. d.suffix) or d.id
      now[key] = true
      if not seen[key] then
        fresh = fresh + 1
        total = total + d.profit
        if not top or d.profit > top.profit then top = d end
      end
    end
  end
  -- Rare finds: one pop-up for the best new one, whatever the total
  if rareOn then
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
        -- what it makes first; how far under its usual price is not the margin
        ("%s, relist at %s: +%s each (%d%% margin). Usually %s (seen %d days). Click to view."):format(
          FI.Coins(bestRare.price), FI.Coins(bestRare.relist), FI.Coins(bestRare.perItem), math.floor(bestRare.margin),
          FI.Coins(bestRare.ref), bestRare.days),
        function() FI.DealsTab.kind = "Rare"; reveal(bestRare); FI.UI:Show("deals") end)
      -- One pop-up at a time: the other new deals aren't marked as shown, so they
      -- still get their pop-up after the next scan instead of being lost.
      return
    end
  end
  if not dealsOn then return end
  DL.alerted = now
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
local function searchAfterScan()
  local loud = ownScan
  ownScan = false
  DL:Run(loud and alert or nil)
end
FI:On("FI_SCAN_DONE", function(_, _, from)
  if from == nil or FI.settings.guildDealAlerts then
    ownScan = true
  else
    -- a guildmate's scan with no pop-up to come: the search would only update a window
    -- nobody is looking at. Opening the Deals tab searches the newest scan instead.
    local tab = FI.DealsTab
    if not (tab and tab.frame and tab.frame:IsVisible()) then return end
  end
  FI:Debounce("deals", 2, searchAfterScan)
end)

-- Looking at the other market: its deals (quietly)
-- (the search waiting after a scan shares this timer, and a second call while one waits
-- is dropped: so the waiting search is made quiet here, or a scan of the market you
-- just left would pop up deals for this one)
FI:On("FI_MARKET_CHANGED", function()
  ownScan = false
  FI:Debounce("deals", 0.2, searchAfterScan)
end)

-- Found out an item can't be disenchanted (or can): search again. Without alerts, unless
-- this takes the place of the search waiting after your own scan (the same timer).
FI:On("FI_DISENCHANT_LEARNED", function()
  FI:Debounce("deals", 1, searchAfterScan)
end)
