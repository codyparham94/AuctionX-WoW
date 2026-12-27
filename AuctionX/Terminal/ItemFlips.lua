-- Created for AuctionX on 2026-12-27 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Item Flips page's finder (sidebar: Buy & Sell > Item Flips). Stackable
-- items well under their usual price, bought in up to three parts as the price falls and
-- sold when it's back; and what you hold of them. AuctionX's own code.
--
-- Checked with tools/item_flip_backtest.py on 24 days of one realm's hourly price ladders
-- (2026-12-02..26, about 1,200 commodities), 3 days a flip:
--  - everything at 80% of usual or less, no other rule: -21% to -32%, mostly deposits and
--    units that didn't sell
--  - small deposits, not falling, 20+ sold a day, no pile of stock: +10 to +14% at 80%,
--    +29 to +38% at 70% (S.IsBest)
--  - when it fell further, three parts (each 10%+ under the last buy, 12 h+ later)
--    returned 56 to 72%, one lump 30 to 33%
-- The rules were picked on the same data: expect less.
local AX = select(2, ...)
---@type string, AuctionXTerminal
local FI = AX.Terminal
---@class AXT.ItemFlips
local S = {}
FI.ItemFlips = S

local H = FI.History
local DAY = H.DAY

S.SCAN_SLACK = 3600   -- listings from the latest scan (an item seen within an hour of it)
S.MIN_DAYS = 4        -- days with a price in the last 7, or there's no usual price
S.MIN_PROFIT = 1000   -- 10s: ignore crumbs
S.BEST_PRICE = 0.70   -- Best: buy up to this share of the usual price...
S.BEST_SOLD = 20      -- ...of what sells this many a day...
S.FALLING = 0.90      -- ...whose last 3 days are no lower than this share of the days before...
S.MAX_STOCK = 1.2     -- ...with no more listed than this many times its 7-day average...
S.DEPOSIT_DAYS = 3    -- ...and this many days of deposits (24 h posts)...
S.MAX_DEPOSIT = 0.10  -- ...at most this share of the usual price
S.ALL_PRICE = 0.85    -- All: buy up to this share
S.ALL_SOLD = 5        -- All: at least this many sold a day
S.DEPOSIT_RATE = 0.6  -- a 24 h deposit, as a share of the vendor price
S.NEXT_PRICE = 0.90   -- the next part: at most this share of what the last one cost...
S.NEXT_WAIT = 12 * 3600 -- ...and this long after it
S.SELL_PRICE = 0.95   -- time to sell: the price is back to this share of the usual one...
S.HOLD_DAYS = 5       -- ...or it's been held this long
S.PLAN_KEEP = 7 * DAY -- a flip shown here but not bought is forgotten after this

---One row of the Buy list. Prices in copper.
---@class AXT.ItemFlipRow
---@field id integer
---@field buy integer      how many to buy now (one part)
---@field cost number      all of them
---@field each number      cost / buy
---@field usual number     the lower of the 7-day average and median: what to sell at
---@field pct number       each / usual, percent
---@field upTo integer     don't pay more than this each
---@field profit number    on all of them at the usual price, after the AH cut
---@field perDay number    units sold a day
---@field falling boolean
---@field stock number?    listed now / listed on average
---@field deposit number   DEPOSIT_DAYS days of deposits, share of the usual price
---@field best boolean
---@field name string
---@field loading boolean?

---One row of the Holding list. Prices in copper.
---@class AXT.ItemHoldRow
---@field id integer
---@field held integer
---@field parts integer    how many parts are bought
---@field avg number       average cost each of what's held
---@field even number      break-even price each (after the AH cut)
---@field now number?      cheapest listing in the latest scan
---@field usual number     the usual price when it was first bought
---@field sellAt number
---@field profit number?   selling all of it at `now`
---@field action string    "Sell", "Buy more" or "Hold"
---@field more integer?    how many to buy when the action is "Buy more"
---@field moreAt integer?  at most this each
---@field name string

-- Buys the cheapest units at or under `limit`: at most `most` of them for at most `gold`.
-- levels: price, quantity pairs, cheapest first.
---@param levels number[]
---@return integer units
---@return number cost
function S.Take(levels, limit, most, gold)
  local n, cost = 0, 0
  for i = 1, #levels, 2 do
    local p, q = levels[i], levels[i + 1]
    if p > limit then break end
    local got = math.floor(math.min(q, most - n, (gold - cost) / p))
    if got <= 0 then break end
    n, cost = n + got, cost + got * p
    if got < q then break end
  end
  return n, cost
end

-- The last 7 days' price, each scan counting for the time until the next one (a day at
-- most), as the test had it from hourly prices. H.Week's average per day counted today's
-- few hours as a whole day, so any fresh dip looked like a falling price.
--   usual: the lower of the average and the median; recent, before: the median of the
--   last 3 days and of the days before them (nil without any); days: with a price
---@return { usual: number, recent: number?, before: number?, days: integer }?
function S.Week(it, now)
  local h, STRIDE = it.h, H.STRIDE
  if not h then return nil end
  local bad = H.BadFlags(h)
  local all, new, old, days, n = {}, {}, {}, {}, 0
  local sum, weight, nextT = 0, 0, now
  for i = #h - STRIDE + 1, 1, -STRIDE do
    local t, m = h[i], h[i + 1]
    if now - t > 7 * DAY then break end
    if m > 0 and t < now and t ~= it.seen and bad:byte((i - 1) / STRIDE + 1) ~= 49 then
      local e = { m, math.max(1, math.min(DAY, nextT - t)) }
      all[#all + 1] = e
      local part = now - t <= 3 * DAY and new or old
      part[#part + 1] = e
      sum, weight = sum + m * e[2], weight + e[2]
      local d = math.floor(t / DAY)
      if not days[d] then days[d], n = true, n + 1 end
      nextT = t
    end
  end
  if n == 0 then return nil end
  local function median(list)
    local total, run = 0, 0
    for _, e in ipairs(list) do total = total + e[2] end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    for _, e in ipairs(list) do
      run = run + e[2]
      if run >= total / 2 then return e[1] end
    end
  end
  return { usual = math.min(sum / weight, median(all)), recent = median(new), before = median(old), days = n }
end

-- Units sold a day: counted sales (AuctionX_History / AuctionX Data), else your scans' estimate
function S.PerDay(id, it, now)
  local sold = AX.Sold and AX.Sold(id, now)
  if sold and sold.perDay then return sold.perDay end
  return H.SoldListed(it, now, 7) / 7
end

-- Listed now against the average of the last 7 days' scans; nil without any
function S.Stock(it, now)
  local h, sum, n = it.h, 0, 0
  for i = #h - H.STRIDE + 1, 1, -H.STRIDE do
    if now - h[i] > 7 * DAY then break end
    if h[i] ~= it.seen and h[i + 2] > 0 then sum, n = sum + h[i + 2], n + 1 end
  end
  if n == 0 then return nil end
  return (it.qty or 0) / (sum / n)
end

function S.IsBest(r)
  return r.each <= r.usual * S.BEST_PRICE and r.perDay >= S.BEST_SOLD and not r.falling
    and r.deposit <= S.MAX_DEPOSIT and r.stock ~= nil and r.stock <= S.MAX_STOCK
end

-- Weapons and armor are the Gear Flips page's; the rest counts when it's sold by quantity
local function isItem(id)
  local _, _, _, _, _, classID = FI.GetItemInfoInstant(id)
  return classID ~= nil and classID ~= 2 and classID ~= 4 and FI.Ladder.IsCommodity(id)
end

-- One item's row, or nil when it isn't cheap enough to bring a profit
---@param id integer
---@param ctx table  S:Context()
---@return AXT.ItemFlipRow?
function S:Row(id, ctx)
  local it = ctx.realm.items[id]
  if not (it and it.min and it.min > 0 and it.seen and it.seen >= ctx.since) then return nil end
  local levels = it.d
  if not (levels and levels[1] and it.dt == it.seen) then return nil end
  if not isItem(id) then return nil end
  local w = S.Week(it, ctx.now)
  if not w or w.days < S.MIN_DAYS then return nil end
  local usual = w.usual
  if it.min > usual * S.ALL_PRICE then return nil end
  local perDay = S.PerDay(id, it, ctx.now)
  if perDay < S.ALL_SOLD then return nil end
  local most = math.max(1, math.floor(perDay))
  local limit = math.floor(usual * (it.min <= usual * S.BEST_PRICE and S.BEST_PRICE or S.ALL_PRICE))
  local buy, cost = S.Take(levels, limit, most, ctx.part)
  if buy < 1 then return nil end
  local profit = math.floor(usual * (1 - ctx.cut)) * buy - cost
  if profit < S.MIN_PROFIT then return nil end
  -- (no vendor price known yet: its deposit isn't either, so it can't be Best)
  local vendor = AX.SellPrice and AX.SellPrice(id)
  local name, loading = FI:ItemName(id)
  local r = {
    id = id, buy = buy, cost = cost, each = cost / buy, usual = usual, pct = cost / buy / usual * 100, upTo = limit,
    profit = profit, perDay = perDay, falling = w.before ~= nil and w.recent ~= nil and w.recent < w.before * S.FALLING,
    stock = S.Stock(it, ctx.now), deposit = vendor and vendor * S.DEPOSIT_RATE * S.DEPOSIT_DAYS / usual or math.huge,
    name = name, loading = loading or vendor == nil,
  }
  r.best = S.IsBest(r)
  return r
end

-- cap: the most gold (in copper) in one item; parts: how many buys it's split over
---@param cap number
---@param parts integer
---@param now integer?
function S:Context(cap, parts, now)
  local realm = FI:Realm()
  return { now = now or time(), realm = realm, cut = FI:CutRate(), since = (realm.lastScan or 0) - self.SCAN_SLACK,
    cap = cap, parts = parts, part = cap / parts }
end

local function byProfit(a, b)
  if a.profit ~= b.profit then return a.profit > b.profit end
  return a.id < b.id
end

-- Every row of the latest scan, most profit first, all at once
---@return AXT.ItemFlipRow[]
function S:Find(ctx)
  local rows = {}
  for id in pairs(ctx.realm.items or {}) do
    local r = self:Row(id, ctx)
    if r then rows[#rows + 1] = r end
  end
  table.sort(rows, byProfit)
  return rows
end

-- The same a few milliseconds a frame, then done(rows) (as on the Gear Flips page). A new
-- search replaces one still running (its done is never called).
local BUDGET_MS = 6
local worker = CreateFrame("Frame")
worker:Hide()

---@param done fun(rows: AXT.ItemFlipRow[])
function S:FindAsync(ctx, done)
  local ids = {}
  for id in pairs(ctx.realm.items or {}) do ids[#ids + 1] = id end
  self.job = { ctx = ctx, ids = ids, i = 0, rows = {}, done = done }
  worker:Show()
end

function S:Step()
  local job = self.job
  if not job then worker:Hide(); return end
  local stopAt = FI:WorkUntil(BUDGET_MS)
  while job.i < #job.ids do
    job.i = job.i + 1
    local r = self:Row(job.ids[job.i], job.ctx)
    if r then job.rows[#job.rows + 1] = r end
    if debugprofilestop() >= stopAt then return end
  end
  self.job = nil
  worker:Hide()
  table.sort(job.rows, byProfit)
  job.done(job.rows)
end
worker:SetScript("OnUpdate", function()
  local ok, err = pcall(S.Step, S)
  if ok then return end
  S.job = nil
  worker:Hide()
  local handler = geterrorhandler and geterrorhandler()
  if handler then handler(err) end
end)

-- ---------------------------------------------------------------------------
-- Holding: flips this page showed that you then bought
-- ---------------------------------------------------------------------------
-- realm.itemFlips[id] = { t (first shown), last (last shown while you had none), u (its
-- usual price then: kept while you hold it, as a falling price drags the average along) }
local function plans(realm)
  realm.itemFlips = realm.itemFlips or {}
  return realm.itemFlips
end

-- This character's AH purchases (and units mailed over by another of yours), by item name
local function purchases()
  local by = {}
  for _, e in ipairs(FI.Ledger:Data().entries) do
    if e.i and (e.k == "buy" or e.k == "got") then
      local list = by[e.i]
      if not list then list = {}; by[e.i] = list end
      local q = math.max(1, e.q or 1)
      list[#list + 1] = { t = e.t, q = q, cost = (e.k == "buy" and e.g or e.c) or 0 }
    end
  end
  for _, list in pairs(by) do table.sort(list, function(a, b) return a.t < b.t end) end
  return by
end

-- What was bought for a plan: the first buy within a day of the page showing it, and
-- everything after that. nil when nothing was.
local function boughtFor(plan, list)
  local b
  for _, e in ipairs(list or {}) do
    if e.t >= plan.t - 3600 and (b or e.t <= plan.last + DAY) then
      b = b or { first = e.t, units = 0, spent = 0 }
      b.units, b.spent, b.last, b.lastPrice = b.units + e.q, b.spent + e.cost, e.t, e.cost / e.q
    end
  end
  return b
end

-- How many of the newest `most` bought units are still yours, and what they cost
-- (the ledger sells the oldest first; crafted ones aren't a flip)
local function stillHeld(lots, most)
  local n, cost = 0, 0
  for i = #(lots or {}), 1, -1 do
    local lot = lots[i]
    if n >= most then break end
    if lot[1] > 0 and not lot[4] then
      local got = math.min(lot[1], most - n)
      n, cost = n + got, cost + got * lot[2]
    end
  end
  return n, cost
end

---@return AXT.ItemHoldRow[]
function S:Holding(ctx)
  local rows, saved = {}, plans(ctx.realm)
  if not next(saved) then return rows end
  local by, lots = purchases(), FI.Ledger:Summary(0).lots
  for id, plan in pairs(saved) do
    local name = FI:ItemName(id)
    local b = boughtFor(plan, by[name])
    local held, cost = 0, 0
    if b then held, cost = stillHeld(lots[name], b.units) end
    if b and held > 0 then rows[#rows + 1] = self:HoldRow(id, name, plan, b, held, cost / held, ctx) end
  end
  table.sort(rows, function(a, b) return a.name < b.name end)
  return rows
end

function S:HoldRow(id, name, plan, b, held, avg, ctx)
  local it = ctx.realm.items[id]
  local now = it and it.min and it.min > 0 and it.seen and it.seen >= ctx.since and it.min or nil
  local parts = math.max(1, math.min(ctx.parts, math.floor(b.spent / ctx.part + 0.5)))
  local r = {
    id = id, name = name, held = held, parts = parts, avg = avg, even = avg / (1 - ctx.cut), now = now,
    usual = plan.u, sellAt = plan.u, profit = now and held * (now * (1 - ctx.cut) - avg) or nil, action = "Hold",
  }
  if not now then return r end
  if now >= plan.u * S.SELL_PRICE or ctx.now - b.first >= S.HOLD_DAYS * DAY then
    r.action, r.sellAt = "Sell", now
  elseif parts < ctx.parts and now <= b.lastPrice * S.NEXT_PRICE and ctx.now - b.last >= S.NEXT_WAIT and it.d and it.dt == it.seen then
    local at = math.floor(b.lastPrice * S.NEXT_PRICE)
    local most = math.max(1, math.floor(S.PerDay(id, it, ctx.now)))
    local n = S.Take(it.d, at, most, math.min(ctx.part, ctx.cap - b.spent))
    if n > 0 then r.action, r.more, r.moreAt = "Buy more", n, at end
  end
  return r
end

-- Remembers the Best rows the page shows, so buying one puts it under Holding. One you
-- hold keeps its usual price; one you sold out of starts over.
function S:Note(rows, ctx)
  local saved, by, lots = plans(ctx.realm), nil, nil
  local function state(id)
    by, lots = by or purchases(), lots or FI.Ledger:Summary(0).lots
    local name = FI:ItemName(id)
    local b = boughtFor(saved[id], by[name])
    return b ~= nil, b ~= nil and stillHeld(lots[name], b.units) > 0
  end
  for id, plan in pairs(saved) do
    local bought, holding = state(id)
    if not holding and (bought or ctx.now - plan.last > S.PLAN_KEEP) then saved[id] = nil end
  end
  for _, r in ipairs(rows) do
    if r.best then
      local plan = saved[r.id]
      if not plan then
        saved[r.id] = { t = ctx.now, last = ctx.now, u = math.floor(r.usual) }
      elseif not select(2, state(r.id)) then
        plan.last, plan.u = ctx.now, math.floor(r.usual)
      end
    end
  end
end
