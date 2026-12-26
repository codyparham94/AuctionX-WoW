-- Created for AuctionX on 2026-12-26 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Gear Flips page's finder (sidebar: Buy & Sell > Gear Flips). Gear with
-- only a few listed, cheap for what it usually goes for: buy it, relist it as the
-- cheapest (often the only) one. AuctionX's own code.
--
-- Checked against 8 days of a realm's scans and counted sales (2026-12-18..26):
--  - being the only one listed doesn't raise the price: the same gear goes for the same
--    with 1 listed as with 3 or more, and in 3 of 4 cases another shows up within a day
--  - so the profit is in the discount: relisted at its usual price, gear bought near its
--    7-day average sold within 3 days about 1 time in 5 and lost money after the cut and
--    deposits; bought at 65% of it or less, with 10+ sold a week and no falling price,
--    about 6 in 10 sold and it paid
-- S.IsBest is that second rule. The chance to sell (S.CHANCE) is from the same data.
local AX = select(2, ...)
---@type string, AuctionXTerminal
local FI = AX.Terminal
---@class AXT.GearFlips
local S = {}
FI.GearFlips = S

local H = FI.History
local DAY = H.DAY

S.SCAN_SLACK = 3600  -- listings from the latest scan (an item seen within an hour of it)
S.MAX_LISTED = 3     -- more listed than this isn't a thin market
S.NEAR = 1.05        -- "near" the 7-day average: up to 5% over it
S.MIN_DAYS = 4       -- days with a price in the last 7, or there's no average to go by
S.MIN_PROFIT = 1000  -- 10s: ignore crumbs
S.BEST_PRICE = 0.65  -- Best: at most this share of the usual price...
S.BEST_SOLD = 10     -- ...at least this many sold in 7 days...
S.FALLING = 0.85     -- ...and the last 3 days no lower than this share of the days before
S.MORE = 0.35        -- a dearer listing is bought too only when it adds this much of its cost
S.POSTS = 3          -- days an unsold one is relisted for (a deposit lost each)
-- sold in the last 7 days -> chance one sells within 3 days at its usual price
S.CHANCE = { { 0, 0.17 }, { 6, 0.19 }, { 10, 0.25 }, { 15, 0.35 }, { 30, 0.6 }, { 60, 0.7 } }

---One row of the page. Prices in copper.
---@class AXT.FlipRow
---@field id integer
---@field listed integer     how many are listed
---@field buy integer        how many to buy (the cheapest ones)
---@field price integer      the cheapest listing
---@field cost integer       all `buy` of them
---@field avg number         7-day average price
---@field usual number       the lower of the 7-day average and median
---@field pct number         price / avg, percent
---@field relist integer     price to relist each at
---@field profit number      on all of them, after the AH cut
---@field roi number         profit / cost, percent
---@field sold integer       sold in the last 7 days (estimate)
---@field chance number      0-1, one sells within 3 days
---@field score number       expected profit (S.Score): the ranking
---@field deposit number     one post's deposit for all of them
---@field falling boolean
---@field suffix boolean     random "of the ..." gear: its versions share one price history
---@field best boolean
---@field name string
---@field loading boolean?

---@param sold number
---@return number
function S.Chance(sold)
  local prev = S.CHANCE[1]
  if sold <= prev[1] then return prev[2] end
  for i = 2, #S.CHANCE do
    local c = S.CHANCE[i]
    if sold <= c[1] then return prev[2] + (c[2] - prev[2]) * (sold - prev[1]) / (c[1] - prev[1]) end
    prev = c
  end
  return prev[2]
end

-- How many of the cheapest to buy, and what to relist them at: the usual price, or just
-- under the cheapest one left if that's lower. levels: price, quantity pairs, cheapest
-- first. A dearer one is only bought out when that adds S.MORE of what it costs (one near
-- the usual price ties up gold just to clear the way). nil when nothing makes a profit.
---@param levels number[]
---@param usual number
---@param cut number
---@return integer? buy
---@return integer cost
---@return integer relist
---@return number profit
function S.Plan(levels, usual, cut)
  local bestN, bestCost, bestAt, bestProfit = nil, 0, 0, 0
  local n, cost = 0, 0
  for i = 1, #levels, 2 do
    n, cost = n + levels[i + 1], cost + levels[i] * levels[i + 1]
    local at = math.floor(usual)
    local left = levels[i + 2]
    if left and left - 1 < at then at = left - 1 end
    local profit = math.floor(at * (1 - cut)) * n - cost
    if profit > bestProfit and profit - bestProfit >= (cost - bestCost) * (bestN and S.MORE or 0) then bestN, bestCost, bestAt, bestProfit = n, cost, at, profit end
  end
  return bestN, bestCost, bestAt, bestProfit
end

-- Random-suffix gear ("... of the Bear") is one item ID with many versions: its average
-- price mixes them, so a cheap one may just be a poor version. Known from the versions
-- seen in scans, else a green whose base item has no stats but armor or damage.
local suffixCache = {}
function S.RandomSuffix(id, realm)
  if FI.Suffix and FI.Suffix:Variants(realm, id) then return true end
  if suffixCache[id] ~= nil then return suffixCache[id] end
  local base, link, quality = FI.GetItemInfo(id)
  if not link then return false end -- (not loaded yet: asked again next time)
  -- a name noted from a listing: "Thistlefur Gloves of the Prophet"
  local noted = AX.db and AX.db.items and AX.db.items[id] and AX.db.items[id].n
  local out = noted ~= nil and base ~= nil and #noted > #base and noted:sub(1, #base) == base
  if quality == 2 and not out then
    local get = (C_Item and C_Item.GetItemStats) or _G.GetItemStats
    local ok, stats = pcall(function() return get and get(link) end)
    if ok and type(stats) == "table" and next(stats) then
      out = true
      for k in pairs(stats) do
        if k ~= "RESISTANCE0_NAME" and k ~= "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then out = false end
      end
    end
  end
  suffixCache[id] = out
  return out
end

-- Expected profit: each one bought sells with `chance` once the ones before it did (they
-- sell one after another), and one that doesn't costs a deposit a day for S.POSTS days.
function S.Score(chance, profit, buy, deposit)
  local score, p = 0, 1
  for _ = 1, buy do
    p = p * chance
    score = score + (p * profit - (1 - p) * deposit * S.POSTS) / buy
  end
  return score
end

function S.IsBest(r)
  return r.score > 0 and r.cost / r.buy <= r.usual * S.BEST_PRICE and r.sold >= S.BEST_SOLD and not r.falling and not r.suffix
end

-- One item's row, or nil when it isn't thinly listed gear at or under its 7-day average
-- that would bring a profit.
---@param id integer
---@param ctx table  S:Context()
---@return AXT.FlipRow?
function S:Row(id, ctx)
  local it = ctx.realm.items[id]
  if not (it and it.min and it.min > 0 and it.seen and it.seen >= ctx.since) then return nil end
  local listed = it.qty or 0
  if listed < 1 or listed > S.MAX_LISTED then return nil end
  local _, _, _, _, _, classID = FI.GetItemInfoInstant(id)
  if classID ~= 2 and classID ~= 4 then return nil end
  local w = H.Week(it, ctx.now, 7)
  if not w or w.days < S.MIN_DAYS or it.min > w.avg * S.NEAR then return nil end
  local levels
  if it.d and it.d[1] and it.dt == it.seen then levels = it.d
  elseif listed == 1 then levels = { it.min, 1 }
  else return nil end -- (a guild scan: the other listings' prices aren't known)
  local usual = math.min(w.avg, w.median)
  local buy, cost, relist, profit = S.Plan(levels, usual, ctx.cut)
  if not buy or profit < S.MIN_PROFIT then return nil end
  local sold = math.floor(H.SoldListed(it, ctx.now, 7) + 0.5)
  local chance = S.Chance(sold)
  local vendor = AX.SellPrice and AX.SellPrice(id) or 0
  local deposit = vendor * (AX.DepositRate and AX.DepositRate() or 0) * buy
  local name, loading = FI:ItemName(id)
  local r = {
    id = id, listed = listed, buy = buy, price = levels[1], cost = cost, avg = w.avg, usual = usual,
    pct = levels[1] / w.avg * 100, relist = relist, profit = profit, roi = profit / cost * 100,
    sold = sold, chance = chance, deposit = deposit,
    score = S.Score(chance, profit, buy, deposit),
    falling = w.before ~= nil and w.recent < w.before * S.FALLING,
    suffix = S.RandomSuffix(id, ctx.realm), name = name, loading = loading,
  }
  r.best = S.IsBest(r)
  return r
end

---@param now integer?
function S:Context(now)
  local realm = FI:Realm()
  return { now = now or time(), realm = realm, cut = FI:CutRate(), since = (realm.lastScan or 0) - self.SCAN_SLACK }
end

local function byScore(a, b)
  if a.score ~= b.score then return a.score > b.score end
  return a.id < b.id
end

-- Every row of the latest scan, best first, all at once
---@param now integer?
---@return AXT.FlipRow[]
function S:Find(now)
  local ctx = self:Context(now)
  local rows = {}
  for id in pairs(ctx.realm.items or {}) do
    local r = self:Row(id, ctx)
    if r then rows[#rows + 1] = r end
  end
  table.sort(rows, byScore)
  return rows
end

-- The same a few milliseconds a frame, then done(rows): the first look after login
-- unpacks some 2,000 price histories, a visible hitch in one go. A new search replaces
-- one still running (its done is never called).
local BUDGET_MS = 6
local worker = CreateFrame("Frame")
worker:Hide()
S.worker = worker

---@param done fun(rows: AXT.FlipRow[])
function S:FindAsync(done)
  local ctx, ids = self:Context(), {}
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
  table.sort(job.rows, byScore)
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
