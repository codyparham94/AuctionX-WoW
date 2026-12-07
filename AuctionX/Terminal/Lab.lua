-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Strategy Lab, testing trading ideas on past prices.
-- Every item's history is boiled down to one price a day (the day's last market
-- price, on local days), then two kinds of strategy are replayed over it:
--   * Weekly flip: buy on one day of the week, sell on another (raid night!)
--   * Buy the dip: buy when it's N% under its 14-day median, sell when it's back
--     there, or after K days at whatever it fetches
-- Sales pay the 5% AH cut. Nothing here is saved: results are worked out when asked.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Lab
local LB = {}
FI.Lab = LB

local DAY = 86400
local CUT = 0.05 -- the AH's cut: set for the market at the start of each test (FI:CutRate)
LB.LOOKBACK = 60 * DAY   -- history used
LB.MIN_DAYS = 7          -- an item needs this many days of prices to be tested
LB.FILTER_DAYS = 14      -- an odd day is judged against the median of this many days before it
LB.MIN_TRADES = 3        -- a result needs this many trades to be shown (two can be luck)
LB.UNDERCUT = 0.03       -- every sale is taken 3% under the day's price: you get undercut
LB.MIN_WIN = 0.6         -- ...and to have made money on this share of them (one lucky week isn't a pattern)
LB.DAY_NAMES = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
LB.DAY_FULL = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }

-- seconds to add to a UTC time to get local time (for local days)
local function tzOffset(now)
  local u = date("!*t", now)
  u.isdst = date("*t", now).isdst
  return now - time(u)
end

-- day number -> 1..7, Monday first (day 0, Jan 1 1970, was a Thursday)
function LB.Weekday(dayN) return (dayN + 3) % 7 + 1 end

---One price a day for an item: { days = { day number, ... }, price = { [day] = copper },
---sold = { [day] = units } }, oldest first. Includes a price pack's prices when one is loaded.
---@return table? series
function LB:Series(itemID, now)
  now = now or time()
  local realm = FI:Realm()
  local raw = realm and realm.items[itemID]
  -- (two weeks more than the test, for the first days' "usual price" below)
  local it = FI.Pack:Walk(realm, itemID, raw, now - self.LOOKBACK - self.FILTER_DAYS * DAY)
  if not it or not it.h then return nil end
  CUT = FI:CutRate() -- (the Profile tab tests without a Run)
  local tz = tzOffset(now)
  local list = FI.History.CandleSeries(it, DAY, tz, nil, now)
  -- one deposit lost a trade: an auction undercut once expires and is posted again
  -- (0 until a post of yours has taught AuctionX the deposit rate)
  local s = { days = {}, price = {}, sold = {}, dep = FI.Auctions and FI.Auctions:DepositEach(itemID) or 0 }
  local from = now - self.LOOKBACK
  -- A day priced by one odd listing (3x or a third of the usual) would make a fake
  -- "pattern": those days are left out. "Usual" is the median of the two weeks before
  -- that day, never of days after it: a replay can't know what came later (a whole
  -- period's median let a crash next month decide which days count this month).
  -- Days left out still count toward later days' usual price, so a lasting move
  -- becomes the new normal after a while instead of being thrown out for good.
  local closes = {}
  for _, c in ipairs(list) do
    if c.c and c.c > 0 and not c.fill then -- (AuctionX: carried-over flat candles are not prices)
      local d = math.floor((c.t + tz) / DAY)
      if c.t >= from then
        local prior = {}
        for k = d - self.FILTER_DAYS, d - 1 do
          if closes[k] then prior[#prior + 1] = closes[k] end
        end
        local med
        if #prior > 0 then
          table.sort(prior)
          med = prior[math.floor((#prior + 1) / 2)]
        end
        if not med or (c.c <= med * 3 and c.c >= med / 3) then
          s.days[#s.days + 1] = d
          s.price[d] = c.c
          s.sold[d] = c.v
        end
      end
      closes[d] = c.c
    end
  end
  return s
end

-- How a list of trades did. Each trade: { buyDay, sellDay, buy, sell }. A sale counts
-- LB.UNDERCUT under its day's price, after the AH cut, less one deposit (s.dep).
local function summarize(trades, s)
  if #trades == 0 then return nil end
  local dep = s and s.dep or 0
  local n, wins, sumPct, sumProfit, best, worst = #trades, 0, 0, 0, -math.huge, math.huge
  for _, tr in ipairs(trades) do
    local profit = tr.sell * (1 - LB.UNDERCUT) * (1 - CUT) - tr.buy - dep
    local pct = profit / tr.buy * 100
    tr.profit, tr.pct = profit, pct
    if profit > 0 then wins = wins + 1 end
    sumPct, sumProfit = sumPct + pct, sumProfit + profit
    if pct > best then best = pct end
    if pct < worst then worst = pct end
  end
  return { trades = trades, n = n, wins = wins, pct = sumPct / n, profit = sumProfit / n, best = best, worst = worst }
end

---Buy every `buyDow`, sell on the next `sellDow` (1 = Monday ... 7 = Sunday).
function LB:WeeklyFlip(s, buyDow, sellDow)
  local hold = (sellDow - buyDow) % 7
  if hold == 0 then hold = 7 end
  local trades = {}
  for _, d in ipairs(s.days) do
    if LB.Weekday(d) == buyDow and s.price[d + hold] then
      trades[#trades + 1] = { buyDay = d, sellDay = d + hold, buy = s.price[d], sell = s.price[d + hold] }
    end
  end
  local r = summarize(trades, s)
  if r then r.buyDow, r.sellDow, r.hold = buyDow, sellDow, hold end
  return r
end

LB.MIN_EDGE = 3           -- % average return a result needs, after the cut
LB.MIN_LISTED = 0.75      -- share of days in its span an item must have a price on
LB.FIRM_TRADES = 5        -- fewer trades than this: shown as early
LB.SHARE = 0.1            -- of a day's estimated sales, what one player can sell at a time

---The weekly flip for an item. Days you pick are tested as they are. A day left as nil
---("best") is chosen walk-forward: for each week, from the pattern of the weeks before
---it only (at least 2 of them), then that week's trade is what counts. Picking the
---days on all the weeks and grading them on those same weeks made luck look like a
---pattern. Returns nil unless it won MIN_WIN of MIN_TRADES+ trades.
function LB:BestWeekly(s, buyDow, sellDow)
  if buyDow and sellDow then
    if buyDow == sellDow then return nil end
    local r = self:WeeklyFlip(s, buyDow, sellDow)
    if r and r.n >= self.MIN_TRADES and r.wins / r.n >= self.MIN_WIN then return r end
    return nil
  end
  if not s.days[1] then return nil end
  local firstWeek, lastWeek = math.floor((s.days[1] + 3) / 7), math.floor((s.days[#s.days] + 3) / 7)
  local trades, lastB, lastS = {}, nil, nil
  for w = firstWeek + 2, lastWeek do
    local monday = w * 7 - 3 -- day number of that week's Monday
    local pct, _, weeks = self:WeeklyPattern(s, monday)
    if weeks >= 2 then
      local lo, hi
      for k = 1, 7 do
        if pct[k] then
          if k ~= sellDow and (not lo or pct[k] < pct[lo]) then lo = k end
          if k ~= buyDow and (not hi or pct[k] > pct[hi]) then hi = k end
        end
      end
      local b, e = buyDow or lo, sellDow or hi
      if b and e and b ~= e then
        local hold = (e - b) % 7
        if hold == 0 then hold = 7 end
        local d = monday + b - 1
        if s.price[d] and s.price[d + hold] then
          trades[#trades + 1] = { buyDay = d, sellDay = d + hold, buy = s.price[d], sell = s.price[d + hold] }
          lastB, lastS = b, e
        end
      end
    end
  end
  local r = summarize(trades, s)
  if not r then return nil end
  r.buyDow, r.sellDow, r.walk = lastB, lastS, true
  if r.n >= self.MIN_TRADES and r.wins / r.n >= self.MIN_WIN then return r end
end

-- the median of the prices on the `n` days before day d (at least 5 of them)
local function priorMedian(s, d, n)
  local list = {}
  for k = d - n, d - 1 do
    if s.price[k] then list[#list + 1] = s.price[k] end
  end
  if #list < 5 then return nil end
  table.sort(list)
  local m = #list
  if m % 2 == 1 then return list[(m + 1) / 2] end
  return (list[m / 2] + list[m / 2 + 1]) / 2
end

---Buy when the day's price is `dip` (0.2 = 20%) under its 14-day median; sell once
---it's back at that median, or after `maxHold` days at that day's price.
function LB:Dip(s, dip, maxHold)
  local trades, holding = {}, nil
  local first, last = s.days[1], s.days[#s.days]
  if not first then return nil end
  for d = first, last do
    local p = s.price[d]
    if p then
      if holding then
        local held = d - holding.buyDay
        if p >= holding.target or held >= maxHold then
          -- listed at the target once it's reached (a spike above it isn't counted on)
          holding.sellDay, holding.sell = d, math.min(p, holding.target)
          trades[#trades + 1] = holding
          holding = nil
        end
      else
        local med = priorMedian(s, d, 14)
        if med and p <= med * (1 - dip) then
          holding = { buyDay = d, buy = p, target = med }
        end
      end
    end
  end
  -- still holding at the end: counted at the last price, won or lost (leaving it out
  -- hid the losing positions still waiting to recover)
  if holding then
    holding.sellDay, holding.sell, holding.open = last, s.price[last], true
    trades[#trades + 1] = holding
  end
  local r = summarize(trades, s)
  if r then r.dip, r.maxHold, r.open = dip, maxHold, holding end
  return r
end

---How each day of the week compares with its week's average, in %, over the weeks
---with prices on at least 4 days. Returns pct[1..7] (nil when never seen), n[1..7], weeks.
function LB:WeeklyPattern(s, before)
  local weeks = {}
  for _, d in ipairs(s.days) do
    if before and d >= before then break end
    local w = math.floor((d + 3) / 7)
    weeks[w] = weeks[w] or {}
    weeks[w][#weeks[w] + 1] = d
  end
  local sum, n, used = { 0, 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0, 0 }, 0
  for _, days in pairs(weeks) do
    if #days >= 4 then
      used = used + 1
      local mean = 0
      for _, d in ipairs(days) do mean = mean + s.price[d] end
      mean = mean / #days
      for _, d in ipairs(days) do
        local k = LB.Weekday(d)
        sum[k] = sum[k] + (s.price[d] / mean - 1) * 100
        n[k] = n[k] + 1
      end
    end
  end
  local pct = {}
  for k = 1, 7 do pct[k] = n[k] > 0 and sum[k] / n[k] or nil end
  return pct, n, used
end

-- ---------------------------------------------------------------------------
-- Baskets: which items a test runs over
-- ---------------------------------------------------------------------------
local CONSUMABLE = { [1] = "Potions", [2] = "Flasks & elixirs", [3] = "Flasks & elixirs", [5] = "Food & drink" }
LB.BASKETS = { "All", "Enchanting", "Herbs", "Ore & Bars", "Cloth", "Leather", "Trade Goods", "Flasks & elixirs",
  "Potions", "Food & drink", "Consumables", "Gear", "Recipes", "Your watchlist", "Your crafting materials" }

-- every reagent in recipes the guild's characters know on this market
local function craftMats(realm)
  local set = {}
  for _, profs in pairs(realm.recipes or {}) do
    for _, recipes in pairs(profs) do
      for _, rec in pairs(recipes) do
        if type(rec) == "table" and rec.r then
          for i = 1, #rec.r, 2 do set[rec.r[i]] = true end
        end
      end
    end
  end
  return set
end

function LB:InBasket(itemID, basket, extra)
  if basket == "All" then return true end
  if basket == "Your watchlist" then return extra and extra[itemID] end
  if basket == "Your crafting materials" then return extra and extra[itemID] end
  local cat = FI:Category(itemID)
  if cat == basket then return true end
  if cat == "Consumables" then
    local _, _, _, _, _, _, sub = FI.GetItemInfoInstant(itemID)
    return CONSUMABLE[sub] == basket
  end
  return false
end

-- ---------------------------------------------------------------------------
-- Running a test over a basket (in slices, so the game doesn't stall)
-- ---------------------------------------------------------------------------
-- opts: { basket, strategy = "weekly" | "dip", buyDow, sellDow, dip, maxHold, daily }
-- Each result row: { id, r (the result), soldPerDay, perWeek (profit a week, selling
-- at most one day's sales), price }
local worker = CreateFrame("Frame")
worker:Hide()
LB.results, LB.running = nil, nil

local function testItem(opts, id, now)
  local s = LB:Series(id, now)
  if not s or #s.days < LB.MIN_DAYS then return nil end
  -- seldom-listed items swing on single listings: only steadily listed ones
  if #s.days / (s.days[#s.days] - s.days[1] + 1) < LB.MIN_LISTED then return nil end
  local r
  if opts.strategy == "dip" then
    r = LB:Dip(s, opts.dip, opts.maxHold)
    if r and r.n < LB.MIN_TRADES then r = nil end
  else
    r = LB:BestWeekly(s, opts.buyDow, opts.sellDow)
  end
  -- only strategies that made money on average are worth ranking: in gold too (a cheap
  -- trade's big % can't hide a dear one's loss)
  if not r or r.pct < LB.MIN_EDGE or r.wins / r.n < LB.MIN_WIN or r.profit <= 0 then return nil end
  local it = FI:Item(id)
  local st = it and FI.History.Stats(it, now)
  local spd = st and st.soldPerDay
  if opts.daily and not (spd and spd >= 1) then return nil end
  -- a week's worth: a tenth of a day's estimated sales at a time (at least 1). Est. sold
  -- also counts listings cancelled or expired, and you're one seller of many.
  local units = math.max(1, math.floor((spd or 0) * LB.SHARE))
  local perTrade = r.profit * units
  local perWeek = opts.strategy == "dip" and perTrade * math.min(1, r.n / math.max(1, (s.days[#s.days] - s.days[1]) / 7)) or perTrade
  return { id = id, r = r, soldPerDay = spd, units = units, perWeek = perWeek, price = it and it.mkt, days = #s.days }
end

worker:SetScript("OnUpdate", function()
  local job = LB.running
  if not job then worker:Hide(); return end
  local stopAt = FI:WorkUntil(8)
  while true do
    -- the market shown changed: this test's prices and cut were the other market's
    if FI:Realm() ~= job.realm or FI:CutRate() ~= job.cut then
      LB.running = nil
      worker:Hide()
      return
    end
    job.i = job.i + 1
    local id = job.ids[job.i]
    if not id then
      LB.running = nil
      LB.results = job
      job.done = true
      worker:Hide()
      FI:Fire("FI_LAB_DONE")
      return
    end
    -- (an item without AuctionX Data's prices needs LB.MIN_DAYS points of its own:
    -- checked here, a slice at a time, as reading a saved history unpacks it)
    local it = job.own[id] and job.realm.items[id]
    if it and not (it.h and #it.h >= FI.History.STRIDE * LB.MIN_DAYS) then
      job.total = job.total - 1
    else
      local ok, row = pcall(testItem, job.opts, id, job.now)
      if ok and row then job.rows[#job.rows + 1] = row end
    end
    if debugprofilestop() > stopAt then return end
  end
end)

---Starts a test; FI_LAB_DONE fires when LB.results holds it.
function LB:Run(opts)
  local realm = FI:Realm()
  CUT = FI:CutRate()
  local now = time()
  local extra
  if opts.basket == "Your watchlist" then
    extra = {}
    for _, id in ipairs(FI.Alerts:List()) do extra[id] = true end
  elseif opts.basket == "Your crafting materials" then
    extra = craftMats(realm)
  end
  local ids = {}
  -- items a price pack has prices for are tested too, even ones you never scanned
  -- (their history comes from the pack; each still needs LB.MIN_DAYS days to count)
  local packed = FI.Pack:Items(realm) or {}
  for id in pairs(packed) do
    if type(id) == "number" and self:InBasket(id, opts.basket, extra) then ids[#ids + 1] = id end
  end
  local own = {}
  for id, it in pairs(realm.items) do
    if not packed[id] and FI.History.HasHistory(it) and self:InBasket(id, opts.basket, extra) then
      ids[#ids + 1] = id
      own[id] = true
    end
  end
  -- (and the market it's for: a switch drops the test, see the worker)
  self.running = { opts = opts, ids = ids, own = own, i = 0, rows = {}, now = now, total = #ids, realm = realm, cut = CUT }
  worker:Show()
end

---How much history there is to test on: days and the first day, over the market's items
local coverageCache
function LB:Coverage()
  local realm = FI:Realm()
  -- (walks every item: worked out again only after a scan or new data)
  local c = coverageCache
  local hour = math.floor(time() / 3600)
  if c and c.realm == realm and c.scan == realm.lastScan and c.hour == hour and c.pack == FI.Pack:Time(realm) then return c.days, c.first end
  local days, first = self:CoverageNow(realm)
  coverageCache = { realm = realm, scan = realm.lastScan, hour = hour, pack = FI.Pack:Time(realm), days = days, first = first }
  return days, first
end
-- The last time in a saved (packed) history, read without unpacking it: History.Pack
-- writes each point's time as the change from the one before (the first in full), in
-- base 36, so the last time is the sum of every STRIDE-th number. (Unpacking every
-- item to read one time stalled the game and left every history unpacked.)
local function lastPacked(s)
  local stride, i, t = FI.History.STRIDE, 0, nil
  for tok in s:gmatch("[^,]+") do
    if i % stride == 0 then
      local c, v = tok:byte(1), nil
      if c == 33 then v = tonumber(tok:sub(2)) or 0 -- ("!": written in full)
      elseif c == 45 then v = -(tonumber(tok:sub(2), 36) or 0)
      else v = tonumber(tok, 36) or 0 end
      t = (t or 0) + v
    end
    i = i + 1
  end
  return t
end

function LB:CoverageNow(realm)
  local first, last
  local H = FI.History
  for _, it in pairs(realm.items) do
    local h = rawget(it, "h")
    local f, t
    if type(h) == "table" then
      if h[1] then f, t = h[1], h[#h - H.STRIDE + 1] end
    elseif H.HasHistory(it) then
      f, t = H.FirstTime(it), lastPacked(rawget(it, "hs"))
    end
    if f then
      if not first or f < first then first = f end
      if not last or t > last then last = t end
    end
  end
  -- and the days the price pack covers
  local packT = FI.Pack:Time(realm)
  if packT then
    first, last = math.min(first or packT, packT), math.max(last or packT, packT)
    for day in pairs(FI.Pack:Days(realm)) do first = math.min(first, day * DAY) end
  end
  if not first then return 0 end
  first = math.max(first, time() - self.LOOKBACK)
  if last < first then return 0 end
  return math.floor(last / DAY) - math.floor(first / DAY) + 1, first
end
