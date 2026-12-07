-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: arbitrage between your faction's auction house and the neutral one
-- (Booty Bay, Gadgetzan, Everlook). The two are separate markets: an item can sit
-- cheap in one while it sells for more in the other. Each row is a route: buy the
-- cheap listings in one market, carry them over, sell them in the other.
--
-- Per unit:
--   Nominal = what it sells for there - what it costs here
--   Actual  = what you receive there (after that AH's cut: 5% at your faction's, 15% at
--             the neutral one) - what it costs here. The deposit isn't taken off: it
--             comes back when the item sells (it's lost only on what expires unsold).
-- For the route:
--   Net     = the Actual of every unit worth buying (the cheap end of the listings, one
--             at a time, while each still pays), but only as many as the other market
--             buys in ARB.HORIZON days at its usual pace
--
-- The selling price is honest the same way Deals' is: the lowest of the other market's
-- usual (14-day) price, its last 3 days' and its last day's, and just under its cheapest
-- listing if someone's already listed below that. Prices nobody pays don't count:
--   - the other market must show buyers: units sold there (your scans) or listings
--     going (the quantity dropping between snapshots) in the last 3 days. One or two
--     listings sitting at a price for days is someone's asking price, not a market.
--   - where only one or two are listed there, or the spread is 5x or more, the price
--     is the lowest anyone listed it for there in the last 3 days, not their median:
--     a backtest on real prices found those were where nearly all the losses were
--     (a "usual" 700g that fell to 100g the moment one more seller showed up), and a
--     spread of 5x or more needs at least 5 listed there to be shown at all.
-- Spikes (a lone point far off its neighbours) are left out of every price, as everywhere.
--
-- Cross-faction routes (Horde > Alliance, or back) go through the neutral auction house:
-- your character lists the items there and an alt of the other faction buys them back.
-- That handoff has to be priced where nobody else would buy it (over what it sells for
-- anywhere they could take it, plus ARB.HANDOFF_PAD), or it gets sniped. So:
--   leakage = the neutral AH's 15% cut, taken on that handoff price, not on the floor
--   capital = what you pay for the items + the handoff price your alt must hold to buy
--             them back (the 85% comes back to your first character when the alt buys)
--   Actual  = what it sells for at the other faction's AH after its 5% cut, minus the
--             leakage, minus what it costs
-- The other faction's prices come from AuctionX Data (and an alt's own scans there). Both sides' prices come from scans (yours or a
-- guildmate's) or AuctionX Data: each row says how old each side is, and the screen
-- leaves out what's older than you choose.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Arbitrage
local ARB = {}
FI.Arbitrage = ARB

ARB.HORIZON = 3          -- days: Net counts only what the other market buys in this long
-- Horde <> Alliance routes are off: the only way to carry goods across factions is to
-- hand them to your own character of the other faction through the neutral AH, and
-- Blizzard treats swapping gold or goods across factions as an unsupported transaction
-- (prohibited in Classic since 2025). AuctionX won't point players at it. The code
-- stays for reference; nothing turns it on.
ARB.CROSS_FACTION = false
ARB.MIN_PROFIT = 100     -- 1s a unit: ignore crumbs
ARB.MAX_DEPTH = 2000     -- units looked at on the buying side

local H = FI.History
local MARKETS = { "home", "neutral" }
local DAY = 86400
ARB.THIN = 2        -- this many listed or fewer where you'd sell: a thin market
ARB.WIDE = 5        -- a spread this many times the buying price: too good to take on trust
ARB.LOW_DAYS = 3    -- ...then priced at the lowest listing there in this many days
ARB.WIDE_DEPTH = 5  -- and a spread that wide needs at least this many listed there to count
ARB.HANDOFF_PAD = 0.10 -- cross-faction: the handoff is listed this much over what anyone could get for it
ARB.CROSS_DEPTH = 3     -- cross-faction: at least this many listed where you sell (thinner lost money in the backtest)
ARB.PUMP = 1.25         -- a selling price at most this much over what it sold for before the last
                        -- day and a half: a jump since then is likely a buy-out and relist
ARB.SNIPE = 0.2         -- a buying price under this share of its own market's usual price is a
                        -- snipe (Deals' job, and gone within minutes), not an arbitrage
ARB.CROSS_MARGIN = 40   -- cross-faction: at least this margin (%), whatever the screen asks: after the
                        -- leakage, slimmer ones held only half to three quarters of the time

-- A drop of `drop` listings at point i that a later scan, within 3 hours, sees (nearly)
-- all back: a scan that missed listings, not buyers. The same rule as H.SoldAt's: back
-- means 90% of the drop on top of what point i saw, and only a scan can say so (a daily
-- or price pack point's quantity is from another time of day, or another source).
local REBOUND_WITHIN, REBOUND_SHARE = 3 * 3600, 0.9
local function rebounds(h, i, drop, now)
  local back = h[i + 2] + drop * REBOUND_SHARE
  local j = i + 4
  while h[j] and h[j] - h[i] <= REBOUND_WITHIN and h[j] <= now do
    if h[j + 3] ~= H.DAILY and h[j + 2] >= back then return true end
    j = j + 4
  end
  return false
end

-- Does anyone buy it there? true: sales (or listings going) in the last 3 days; false:
-- watched long enough and nothing went; nil: too little to tell. Sales are counted
-- as Deals counts them (H.SoldListed): a dip the next scan sees come back isn't a sale,
-- and neither is a sell-out (one seller pulling or letting run out all they had looks
-- the same). Listings going count only at points where sales can't be measured (daily
-- and price pack points): at a scan, what left and wasn't sold was taken down or ran
-- out, and counting it made a seller posting and pulling stock a market of buyers.
function ARB.Buyers(it, now)
  local h = it and it.h
  if not h then return nil end
  -- newest first, stopping at the window: a 90-day history is mostly older points
  local sold, gone, points, first = 0, 0, 0, nil
  for i = #h - 3, 1, -4 do
    local t = h[i]
    if now - t > 3 * DAY then break end
    if t <= now then
      points, first = points + 1, t -- (ends on the oldest point in the window)
      if h[i + 2] > 0 then sold = sold + H.SoldAt(h, i, now) end
      if i > 4 and h[i + 3] == H.DAILY then
        local q, prevQ, prevT = h[i + 2], h[i - 2], h[i - 4]
        if t - prevT <= 12 * 3600 and q < prevQ and h[i + 1] > 0 and not rebounds(h, i, prevQ - q, now) then
          gone = gone + (prevQ - q)
        end
      end
    end
  end
  local days = first and math.max(0.5, (now - first) / DAY) or nil
  if sold > 0 or gone > 0 then return true, (sold > 0 and sold or gone) / days end
  if points >= 4 and now - first >= 36 * 3600 then return false end
  return nil
end

-- Its typical price from two weeks ago to a day and a half ago (spikes left out): what
-- it went for before any recent jump. nil with under 3 such points.
function ARB.Before(it, now)
  local h = it and it.h
  if not h then return nil end
  local v = {}
  for i = #h - 3, 1, -4 do
    local t, m = h[i], h[i + 1]
    if now - t > 14 * DAY then break end
    if m > 0 and now - t >= 36 * 3600 and not H.Spike(h, i) then v[#v + 1] = m end
  end
  if #v < 3 then return nil end
  table.sort(v)
  return v[math.floor((#v + 1) / 2)]
end

-- The lowest anyone listed it for there on any of the last `days` days (spikes left out)
function ARB.RecentLow(it, now, days)
  local h = it and it.h
  if not h then return nil end
  local low
  for i = #h - 3, 1, -4 do
    local t, m = h[i], h[i + 1]
    if now - t > days * DAY then break end
    if m > 0 and t <= now and not H.Spike(h, i) then
      if not low or m < low then low = m end
    end
  end
  return low
end

-- One market's side of an item: its price, cheapest listing, listings (when known),
-- when it was seen and whether a guildmate's scan said so
local function side(id, which, realm, now)
  local own = realm.items[id]
  local view = FI:Item(id, realm)
  if not view then return nil end
  local price = view.mkt -- (what FI:Price gives, without looking the item up again)
  if not price or price <= 0 then return nil end
  local t = own and own.seen or nil
  local packT = view.packT
  local fromPack = packT and (not t or packT > t)
  if fromPack then t = packT end
  if not t then return nil end
  local listed
  if fromPack then listed = view.qty else listed = own and own.seen == t and own.qty or nil end
  -- AuctionX Data's later count says none listed, though its last price is older than
  -- your scan (the view then keeps your scan's price but says 0 listed)
  if view.qty == 0 then listed = 0 end
  local depth = own and not fromPack and own.d and own.dt == own.seen and own.d or nil
  return {
    which = which, realm = realm, view = view, price = price, t = t,
    min = (not fromPack and own and own.min) or price,
    listed = listed, depth = depth,
    shared = own and own.shared and not fromPack or nil, pack = fromPack or nil,
  }
end

-- What one sells for in that market: the lower of its usual and recent price, and
-- just under the cheapest listing there when that's lower still. nil: no usual price.
local function sellPrice(s, now, buy)
  local usual = H.FairValue(s.view, now)
  if not usual or usual <= 0 then return nil end
  local recent = H.RecentValue(s.view, now, 3)
  local p = usual
  if recent and recent > 0 and recent < p then p = recent end
  local d1 = H.RecentValue(s.view, now, 1)
  if d1 and d1 > 0 and d1 < p then p = d1 end
  -- thin there, or a spread too wide to trust: the lowest it was listed for lately
  if (s.listed or 0) <= ARB.THIN or p >= buy * ARB.WIDE then
    local low = ARB.RecentLow(s.view, now, ARB.LOW_DAYS)
    if low and low < p then p = low end
  end
  -- a sudden jump there (4g for days, then 21g since yesterday with a handful listed: a
  -- buy-out and relist, the commonest manipulation) isn't a price to plan a trip on:
  -- no more than ARB.PUMP times what it went for before the last day and a half
  local before = ARB.Before(s.view, now)
  if before and p > before * ARB.PUMP then p = math.floor(before * ARB.PUMP + 0.5) end
  -- someone's listed there under it now: you'd have to go under them
  if s.listed and s.listed > 0 and s.min and s.min <= p then p = s.min - 1 end
  return p, usual, recent
end

---Every route worth a look, both ways. maxAge: leave out sides seen longer ago than
---this (seconds, nil = any).
---@return table[] rows
-- The search is split in two so it can run over several frames (ARB:Run): Begin
-- gathers the items, Step looks at some of them, Find does it all at once.
function ARB:Begin(maxAge, now)
  now = now or time()
  local markets = {}
  for _, which in ipairs(MARKETS) do markets[which] = FI:Market(which) end
  -- every item either market knows (its own scans, and AuctionX Data's)
  local ids = {}
  for _, which in ipairs(MARKETS) do
    local realm = markets[which]
    for id in pairs(realm.items or {}) do ids[id] = true end
    local pack = FI.Pack and FI.Pack.Items and FI.Pack:Items(realm)
    if pack then for id in pairs(pack) do ids[id] = true end end
  end
  local other = ARB.CROSS_FACTION and FI.OtherMarket and FI:OtherMarket() or nil
  if other then
    for id in pairs(other.items or {}) do ids[id] = true end
    local pack = FI.Pack and FI.Pack.Items and FI.Pack:Items(other)
    if pack then for id in pairs(pack) do ids[id] = true end end
  end
  local list = {}
  for id in pairs(ids) do list[#list + 1] = id end
  return { ids = list, i = 0, rows = {}, now = now, maxAge = maxAge, markets = markets, other = other }
end

-- Looks at the job's next items until `stopAt` (debugprofilestop ms; nil: all of them).
-- Returns true when every item has been looked at.
function ARB:Step(job, stopAt)
  local now, maxAge, markets, other, rows = job.now, job.maxAge, job.markets, job.other, job.rows
  local function fresh(x) return x and (not maxAge or now - x.t <= maxAge) and x or nil end
  local did = false
  while job.i < #job.ids do
    -- the clock before each item (one item can take a few ms), at least one a frame
    if stopAt and did and debugprofilestop() > stopAt then return false end
    did = true
    job.i = job.i + 1
    local id = job.ids[job.i]
    -- prices of items with random suffixes mix every suffix: not comparable
    if not (FI.Suffix:Variants(markets.home, id) or FI.Suffix:Variants(markets.neutral, id)) then
      local a = fresh(side(id, "home", markets.home, now))
      local b = a and fresh(side(id, "neutral", markets.neutral, now))
      if a and b then
        local r1 = self:Route(id, a, b, now)
        if r1 then rows[#rows + 1] = r1 end
        local r2 = self:Route(id, b, a, now)
        if r2 then rows[#rows + 1] = r2 end
      end
      -- across factions, handed over at the neutral AH (b: what a sniper there could get)
      local c = a and other and fresh(side(id, "other", other, now))
      if c then
        local r3 = self:Route(id, a, c, now, b or side(id, "neutral", markets.neutral, now) or false)
        if r3 then rows[#rows + 1] = r3 end
        local r4 = self:Route(id, c, a, now, b or side(id, "neutral", markets.neutral, now) or false)
        if r4 then rows[#rows + 1] = r4 end
      end
    end
  end
  return true
end

---Every route worth a look, both ways, in one go (tests, commands). maxAge: leave out
---sides seen longer ago than this (seconds, nil = any).
---@return table[] rows
function ARB:Find(maxAge, now)
  local job = self:Begin(maxAge, now)
  self:Step(job)
  return job.rows
end

-- The same over several frames (~5 ms each), so opening the tab never hitches.
-- onDone(rows) runs when it's finished; a newer run replaces one still going.
local runner = CreateFrame("Frame")
runner:Hide()
function ARB:Run(maxAge, onDone)
  self.job = self:Begin(maxAge, time())
  self.job.onDone = onDone
  runner:Show()
end
function ARB:Running() return self.job ~= nil end
runner:SetScript("OnUpdate", function(self)
  local job = ARB.job
  if not job then self:Hide(); return end
  if ARB:Step(job, FI:WorkUntil(5)) then
    ARB.job = nil
    self:Hide()
    if job.onDone then job.onDone(job.rows) end
  end
end)

---One way: buy in `from`, sell in `to`. nil when it doesn't pay. via: across factions,
---the neutral AH's side of the item (false: no price there), to price the handoff.
function ARB:Route(id, from, to, now, via)
  local buy = from.min
  -- nothing listed there now (the latest scan, or AuctionX Data's latest count): there's
  -- nothing to buy, whatever it last sold for
  if from.listed == 0 then return nil end
  -- quick look first: most items cost about the same in both
  if not buy or buy <= 0 or (to.price * 1.02 <= buy and to.min <= buy) then return nil end
  -- a lone listing far under what the item usually costs where you'd buy it: a mistake
  -- or bait someone snaps up within minutes (Deals shows those), not a spread between
  -- two auction houses; counting it made 12s items "sell" for 49g
  local fromUsual = H.FairValue(from.view, now)
  if fromUsual and fromUsual > 0 and buy < fromUsual * ARB.SNIPE then return nil end
  -- nobody's buying there, or too little watched to tell: the price is just someone's
  -- asking price (unknown used to pass with 3+ listed, and the walk then priced the
  -- whole book as Capital with no Net)
  local buyers, pace = ARB.Buyers(to.view, now)
  if buyers ~= true then return nil end
  local sell, usual, recent = sellPrice(to, now, buy)
  if not sell or sell <= buy then return nil end
  -- 5x the price in the other market, where only a few are listed: someone's copy of a
  -- cheap item put up at what they wish it sold for (the backtest's big misses: gear
  -- at 7x in Booty Bay that sold for barely more than at home the next day)
  if sell >= buy * ARB.WIDE and (to.listed or 0) < ARB.WIDE_DEPTH then return nil end
  local cross = via ~= nil
  if cross and (to.listed or 0) < ARB.CROSS_DEPTH then return nil end
  local cut = FI:CutRate(cross and "home" or to.which) -- (a faction AH's cut: 5%)
  local dep = not cross and FI.Auctions:DepositEach(id, to.which) or nil
  local keep = sell * (1 - cut) -- (the deposit comes back when it sells)
  -- across factions: the handoff at the neutral AH, over anything a sniper could get
  local handoff, leak
  if cross then
    local top = sell
    for _, x in ipairs({ from.view and H.FairValue(from.view, now), via and via.price, via and via.view and H.FairValue(via.view, now) }) do
      if x and x > top then top = x end
    end
    handoff = math.floor(top * (1 + ARB.HANDOFF_PAD) + 0.5)
    leak = handoff * FI:CutRate("neutral")
    keep = keep - leak
  end
  local actual = keep - buy
  if actual < ARB.MIN_PROFIT then return nil end
  if cross and actual / buy * 100 < ARB.CROSS_MARGIN then return nil end
  -- how many the other market takes in HORIZON days (est. sold, or listings going there)
  local st = H.Stats(to.view, now)
  local spd = st and st.soldPerDay
  -- sales measured there and none sold: listings going are someone taking theirs down
  if spd and spd <= 0 then return nil end
  local fromGone = false
  if not spd and pace then spd, fromGone = pace, true end
  local cap = spd and spd > 0 and math.max(1, math.floor(spd * ARB.HORIZON)) or nil
  -- listings going there aren't all sales (some expire, some are taken down): without
  -- measured sales, no more than what's listed there now (a market that holds 30 isn't
  -- shown taking 800 in 3 days)
  if cap and fromGone then cap = math.max(1, math.min(cap, to.listed or 1)) end
  -- and 5x the price needs sales seen there, not just listings going: five listings at
  -- a price that never sells look the same as a market until someone has to sell into it
  if sell >= buy * ARB.WIDE and fromGone then return nil end
  if sell >= buy * ARB.WIDE and not (spd and spd > 0) then return nil end
  -- across factions, the buying side of a spread that wide must show sales too: the other
  -- faction's prices come from daily snapshots, where 1c listings of a 2g item sit for days
  if cross and sell >= buy * ARB.WIDE then
    local fst = H.Stats(from.view, now)
    if not (fst and fst.soldPerDay and fst.soldPerDay > 0) then return nil end
  end
  -- the units worth buying: the cheap end of the listings, while each still pays
  local units, cost, net, top = 0, 0, 0, buy
  local qtyKnown = from.depth ~= nil
  local levels = qtyKnown and {} or nil -- price, units taken: for Net at the screen's margin (ARB.AtMargin)
  if from.depth then
    local d = from.depth
    for i = 1, #d, 2 do
      local p, q = d[i], d[i + 1]
      if keep - p < ARB.MIN_PROFIT then break end
      local take = math.min(q, ARB.MAX_DEPTH - units)
      if cap then take = math.min(take, cap - units) end
      if take <= 0 then break end
      units, cost, net, top = units + take, cost + p * take, net + (keep - p) * take, p
      levels[#levels + 1] = p
      levels[#levels + 1] = take
      if units >= ARB.MAX_DEPTH or (cap and units >= cap) then break end
    end
  else
    -- only the cheapest price is known (a guildmate's scan, AuctionX Data): one unit
    units, cost, net = 1, buy, actual
  end
  if units <= 0 then return nil end
  return {
    id = id, from = from.which, to = to.which,
    buy = buy, sell = sell, usual = usual, recent = recent, toMin = to.listed and to.listed > 0 and to.min or nil,
    nominal = sell - buy, actual = actual, margin = actual / buy * 100,
    cut = cut, deposit = dep, cross = cross or nil, handoff = handoff, leak = leak,
    capitalEach = buy + (handoff or 0), viaPrice = via and via.price or nil,
    units = units, cost = cost, top = top, net = cap and net or nil, best = net,
    -- the gold you need: the deposit is paid up front too (it comes back when they sell)
    capital = cost + (handoff or 0) * units + (dep or 0) * units,
    qtyKnown = qtyKnown, listedFrom = from.listed, listedTo = to.listed,
    soldPerDay = spd, cap = cap, paceFromListings = fromGone or nil,
    levels = levels, keep = keep, extraEach = (handoff or 0) + (dep or 0),
    tFrom = from.t, tTo = to.t, age = now - math.min(from.t, to.t),
    sharedFrom = from.shared, sharedTo = to.shared, packFrom = from.pack, packTo = to.pack,
  }
end

---A route's units, cost, Net, dearest unit and Capital counting only the units that
---earn at least `minMargin` % each (the screen's Min margin), cheapest first. The walk
---above takes every unit that pays a silver: 50 units at 6% made a "20% margin" route's
---Net. A route whose quantity isn't known keeps its one unit.
function ARB.AtMargin(x, minMargin)
  local lv = x.levels
  if not lv then return x.units, x.cost, x.net, x.top, x.capital end
  local units, cost, net, top = 0, 0, 0, x.buy
  for i = 1, #lv, 2 do
    local p, q = lv[i], lv[i + 1]
    -- (the same sum as the row's margin, so the cheapest unit passes where the row does)
    if minMargin and (x.keep - p) / p * 100 < minMargin then break end
    units, cost, net, top = units + q, cost + p * q, net + (x.keep - p) * q, p
  end
  return units, cost, x.cap and net or nil, top, cost + x.extraEach * units
end
