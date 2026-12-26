-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-06, 2026-12-07, 2026-12-18, 2026-12-26 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: price history, statistics and the AuctionX Index level
---@type string, AuctionXTerminal
local ADDON = ...
local FI = select(2, ...).Terminal
---@class AXT.History
local H = {}
FI.History = H

---One item's price data on one realm (AXT.Realm.items[itemID]). Prices in copper.
---@class AXT.Item
---@field h number[]       history, STRIDE numbers per scan: time, market price (0 = none listed), quantity listed, est. sold
---@field mkt integer?     market price the last time it was listed
---@field min integer?     lowest unit price in the latest scan (nil when not listed)
---@field qty integer?     units listed in the latest scan
---@field cnt integer?     auctions in the latest scan
---@field d number[]?      market depth: flat price, quantity pairs, cheapest first
---@field dt integer?      when `d` was taken; only trusted when it equals `seen`
---@field seen integer?    last time it was listed
---@field goneAt integer?  the scan after that which found none listed (Pack.lua: pack counts older than it don't count)
---@field adds integer?    points added since the history was last compacted
---@field n string?        cached name
---@field imported integer? newest point from Auctionator or seed
---@field shared boolean?  the latest price came from a guildmate's scan
---@field src string?      where an `imported` price came from
---@field packT integer?   (views only, see Pack.lua) the price is the pack's, from this time

---@class AXT.LongTerm
---@field historical number  60-day median of daily prices ("usual price")
---@field typicalLow number  10th-percentile daily low ("cheapest typical")
---@field days integer       separate days it was seen
---@field market number?     14-day market value

-- Each item keeps a flat history array, 4 numbers per scan:
--   time, market price (copper, 0 = nothing listed), quantity listed, est. sold since previous scan
H.STRIDE = 4
local STRIDE = H.STRIDE
-- A daily import provides a price and quantity, but cannot measure sales. (So does a
-- price pack's point in a view, Pack.lua.) Time between such points isn't watched time.
local DAILY = -1
H.DAILY = DAILY
local DAY = 86400
H.DAY = DAY
-- Histories unpacked from their saved string this session, with that string (see
-- "Saved compactly" below). A history changed in place no longer is that string: it's
-- forgotten at once, so the old string isn't kept in memory until logout for nothing.
local unpacked = setmetatable({}, { __mode = "k" })
-- (AuctionX 3.23.0) each history's H.Bad answers, worked out once (see H.BadFlags)
local badMemo = setmetatable({}, { __mode = "k" })
local function changed(h) unpacked[h] = nil; badMemo[h] = nil end
-- (added to at the end: H.BadFlags keeps what the new points can't have changed)
local function appended(h) unpacked[h] = nil end

-- Units that left the AH at point i of a history (i: the index of its time): the drop
-- recorded there, unless the next scan, within 3 hours, has (nearly) all of them back.
-- Such a dip is a scan that missed listings (cut short, or a guildmate's that didn't
-- see everything), not sales: counted, they made "sold" two to four times too high.
-- "Back" means 90% of the units that left, on top of what the dip saw: 100 -> 50 -> 100
-- is a dip, but 100 -> 95 -> 95 is 5 sold. (It used to be 90% of the stock before the
-- drop, which took every sale under a tenth of the stock for a dip when another scan
-- followed within 3 hours: deep, steady markets showed next to nothing sold.)
-- Listings that were about to run out at the previous scan are taken as expired, not
-- sold (H.Record). What's left still counts cancelled listings, and expiries a scan
-- couldn't see coming, as sold: it's still an upper bound.
local REBOUND_WITHIN, REBOUND_SHARE = 3 * 3600, 0.9
function H.SoldAt(h, i, asOf)
  local s = h[i + 3]
  if not s or s <= 0 then return 0 end
  -- the quantity before the dip is the one at the dip plus the drop itself (points
  -- merged in later, like the shared history's daily ones, may sit between the two scans)
  local back = h[i + 2] + s * REBOUND_SHARE
  local j = i + STRIDE
  while h[j] and h[j] - h[i] <= REBOUND_WITHIN and (not asOf or h[j] <= asOf) do
    -- (only a scan can say the listings came back: a daily or price pack point's
    -- quantity is from another time of day, or another source)
    if h[j + 3] ~= DAILY and h[j + 2] >= back then return 0 end
    j = j + STRIDE
  end
  return s
end

-- Watched time ending at point i: the gap since the scan before it, when both are scans
-- (not daily or price pack points, which can't see sales) no more than 12 hours apart.
-- Points from elsewhere sitting between two scans don't break the watch. nil: not watched.
local WATCH_GAP = 12 * 3600
local function watchedGap(h, i)
  if h[i + 3] == DAILY then return nil end
  local t, j = h[i], i - STRIDE
  while j >= 1 and t - h[j] <= WATCH_GAP do
    if h[j + 3] ~= DAILY then return t - h[j] end
    j = j - STRIDE
  end
  return nil
end

-- A troll price: a scan that saw 3 or fewer listed whose price is 4x above (or a quarter
-- of) the scans on both sides of it (within 2 days). One leftover 200g listing of a 50s
-- item used to become "the market price" for that scan, spike the chart and drag the
-- 14-day market value up, turning ordinary listings into fake deals (1 item in 6 had
-- one). History readers skip these prices; what's listed now is never skipped.
local SPIKE, SPIKE_QTY, SPIKE_NEAR = 4, 3, 2 * DAY
function H.Spike(h, i, asOf)
  local m, q = h[i + 1], h[i + 2]
  if m <= 0 or q > SPIKE_QTY then return false end
  local before, after
  local j = i - STRIDE
  while j >= 1 and h[i] - h[j] <= SPIKE_NEAR do
    if h[j + 1] > 0 then before = h[j + 1]; break end
    j = j - STRIDE
  end
  j = i + STRIDE
  while h[j] and h[j] - h[i] <= SPIKE_NEAR and (not asOf or h[j] <= asOf) do
    if h[j + 1] > 0 then after = h[j + 1]; break end
    j = j + STRIDE
  end
  if not before and not after then return false end
  local hi = math.max(before or after, after or before)
  local lo = math.min(before or after, after or before)
  return m > hi * SPIKE or m * SPIKE < lo
end

-- A price far off its neighbours, whatever the quantity: more than OUTLIER_X times (or
-- under 1/OUTLIER_X of) the median of up to OUTLIER_N priced points on each side, within
-- OUTLIER_NEAR. A single 5-copper listing of a ~6-silver cloth, bought within minutes,
-- became that scan's price and dropped its candles to 0 (Spike only judges thin scans).
-- A real move survives: once the new price has held for a few scans it is the median.
-- Needs 3 neighbours; the saved history itself is never changed (the chart's Show raw).
H.OUTLIER_X, H.OUTLIER_N = 3, 6
local OUTLIER_NEAR = 2 * DAY
-- (reused, no table or closure per call: this runs for every point of thousands of items)
local near, before, after = {}, {}, {}
-- insertion sort of v into near[1..n]; returns the new count
local function addNear(n, v)
  local k = n
  while k >= 1 and near[k] > v do
    near[k + 1] = near[k]
    k = k - 1
  end
  near[k + 1] = v
  return n + 1
end
function H.Outlier(h, i)
  local m = h[i + 1]
  if not m or m <= 0 then return false end
  local X, N = H.OUTLIER_X, H.OUTLIER_N
  -- nearest priced points before (nb) and after (na)
  local nb, na = 0, 0
  local j = i - STRIDE
  while j >= 1 and nb < N and h[i] - h[j] <= OUTLIER_NEAR do
    if h[j + 1] > 0 then nb = nb + 1; before[nb] = h[j + 1] end
    j = j - STRIDE
  end
  j = i + STRIDE
  while h[j] and na < N and h[j] - h[i] <= OUTLIER_NEAR do
    if h[j + 1] > 0 then na = na + 1; after[na] = h[j + 1] end
    j = j + STRIDE
  end
  -- as many from each side when both have 2 or more: at a real jump, a long run of old
  -- prices on one side would otherwise outvote the new ones
  if nb >= 2 and na >= 2 then nb, na = math.min(nb, na), math.min(nb, na) end
  local n = 0
  for k = 1, nb do n = addNear(n, before[k]) end
  for k = 1, na do n = addNear(n, after[k]) end
  if n < 3 then return false end
  local med = (near[math.floor((n + 1) / 2)] + near[math.floor(n / 2) + 1]) / 2
  return m > med * X or m * X < med
end

-- Is point i an outlier (H.Outlier, same rule), quicker: most points sit within 3x of
-- every neighbour it is judged against, and then the median can't make it one, so the
-- neighbours are only sorted when a point is near or past the line.
local function outlierFast(h, i)
  local m = h[i + 1]
  if m <= 0 then return false end
  local N, t = H.OUTLIER_N, h[i]
  local nb, na = 0, 0
  local j = i - STRIDE
  while j >= 1 and nb < N and t - h[j] <= OUTLIER_NEAR do
    local v = h[j + 1]
    if v > 0 then nb = nb + 1; before[nb] = v end
    j = j - STRIDE
  end
  j = i + STRIDE
  while h[j] and na < N and h[j] - t <= OUTLIER_NEAR do
    local v = h[j + 1]
    if v > 0 then na = na + 1; after[na] = v end
    j = j + STRIDE
  end
  if nb >= 2 and na >= 2 then nb, na = math.min(nb, na), math.min(nb, na) end
  if nb + na < 3 then return false end
  local X = H.OUTLIER_X
  -- (a neighbour under m / X or over m * X: the median has to be worked out)
  local clear = true
  for k = 1, nb do
    local v = before[k]
    if v * X < m or v > m * X then clear = false; break end
  end
  if clear then
    for k = 1, na do
      local v = after[k]
      if v * X < m or v > m * X then clear = false; break end
    end
  end
  if clear then return false end
  return H.Outlier(h, i)
end

-- Left out of prices read from the history (candles, moving averages, market value,
-- changes): a troll price or an outlier.
function H.Bad(h, i, asOf)
  if not asOf then
    -- (worked out already: the answer kept. Otherwise just this point: a reader asking
    -- of a few points, like Stats, would pay for every point of the history.)
    local m = badMemo[h]
    local n = #h
    if m and m.n == n and m.t1 == h[1] and m.tl == h[n - 3] and m.ml == h[n - 2] then
      return m.s:byte((i - 1) / STRIDE + 1) == 49 -- ("1")
    end
  end
  return H.Spike(h, i, asOf) or outlierFast(h, i)
end

-- (AuctionX 3.23.0) Every point's H.Bad, worked out once per history and kept until the
-- history changes: one string, a "1" for a bad point and a "0" for a good one, point k
-- at byte k. Market value, recent and long-term prices each walked the history asking
-- H.Bad of every point (its neighbours sorted each time): the deals search after a big
-- scan asked it of every point of every item five or six times over, most of the work
-- of every scan. Kept with the length, first time and newest point it was made from: a
-- history added to, thinned or rebuilt in place (H.Changed) is worked out again.
local badScratch = {}
function H.BadFlags(h)
  local n = #h
  local m = badMemo[h]
  if m and m.n == n and m.t1 == h[1] and m.tl == h[n - 3] and m.ml == h[n - 2] then return m.s end
  -- Added to since (H.Record, H.RecordShared): only points within 2 days of the new
  -- ones can have changed (Spike and Outlier look no further), the rest are kept.
  local keep = 0
  if m and m.n < n and m.n > 0 and m.t1 == h[1] and m.tl == h[m.n - 3] and m.ml == h[m.n - 2] then
    local from = h[m.n + 1] - math.max(OUTLIER_NEAR, SPIKE_NEAR)
    local k = 0
    for i = 1, m.n - STRIDE + 1, STRIDE do
      if h[i] >= from then break end
      k = k + 1
    end
    keep = k
  end
  local k = keep
  for i = keep * STRIDE + 1, n - STRIDE + 1, STRIDE do
    k = k + 1
    badScratch[k] = (H.Spike(h, i) or outlierFast(h, i)) and "1" or "0"
  end
  local s
  if keep > 0 then
    s = m.s:sub(1, keep) .. table.concat(badScratch, "", keep + 1, k)
  else
    s = table.concat(badScratch, "", 1, k)
  end
  if m then
    m.n, m.t1, m.tl, m.ml, m.s = n, h[1], h[n - 3], h[n - 2], s
  else
    badMemo[h] = { n = n, t1 = h[1], tl = h[n - 3], ml = h[n - 2], s = s }
  end
  return s
end

---A history changed in place (not added to): its saved string and H.Bad answers are
---stale. (Histories H.Record, H.Merge and replaceDaily change already say so.)
function H.Changed(h) changed(h) end

-- Are sales rising or falling? Est. sold per watched hour over the last 3 days against
-- the 7 days before them (1 = steady, 2 = twice as many). nil without scans in both.
function H.VolumeTrend(it, now)
  local h = it and it.h
  if not h then return nil end
  local soldA, watchA, soldB, watchB = 0, 0, 0, 0
  local split, from = now - 3 * DAY, now - 10 * DAY
  for i = #h - STRIDE + 1, STRIDE + 1, -STRIDE do
    local t = h[i]
    if t < from then break end
    local gap = watchedGap(h, i)
    if gap then
      if t >= split then soldA, watchA = soldA + H.SoldAt(h, i), watchA + gap
      else soldB, watchB = soldB + H.SoldAt(h, i), watchB + gap end
    end
  end
  if watchA < 6 * 3600 or watchB < 12 * 3600 or soldB <= 0 then return nil end
  return (soldA / watchA) / (soldB / watchB)
end

-- Est. sold over the last `days` (7 by default) at scans that still saw some listed.
-- A drop to none listed can be one seller cancelling, or letting everything run out:
-- the AH can't tell that from a buy-out. Sales seen while others stayed listed can't be
-- faked that way, so this says whether anyone really buys (Deals' "has buyers").
function H.SoldListed(it, now, days)
  return H.SoldSince(it, now - (days or 7) * DAY, now)
end

-- AuctionX: estimated units sold between from and now (the same count as SoldListed)
function H.SoldSince(it, from, now)
  local h = it and it.h
  if not h then return 0 end
  local total = 0
  for i = #h - STRIDE + 1, 1, -STRIDE do
    if h[i] < from then break end
    if h[i] <= now and h[i + 2] > 0 then total = total + H.SoldAt(h, i) end
  end
  return total
end

-- Buys and new listings between two times, for the chart's flow bar: units bought (as
-- Est. sold counts them) and units newly listed, each with their gold. A buy is valued
-- at the price before it (what the buyer paid), a new listing at its scan's price; a
-- troll price is never used, the last real one is. New listings are what a scan has on
-- top of what was left: an expiry at the same scan hides as many, so they're a floor.
-- Only scans count (a daily or AuctionX Data point can't see either), and a listing
-- rise after more than 12 hours unwatched isn't taken for one.
-- Returns boughtUnits, boughtGold, listedUnits, listedGold (gold in copper).
function H.Flow(it, from, to)
  local h = it and it.h
  local bU, bG, lU, lG = 0, 0, 0, 0
  if not h or #h < STRIDE then return bU, bG, lU, lG end
  -- the first point in the window, and the last scan before it (for its stock and price)
  local i0 = #h - STRIDE + 1
  while i0 >= 1 and h[i0] >= from do i0 = i0 - STRIDE end
  local prev, price
  for j = i0, math.max(1, i0 - 40 * STRIDE), -STRIDE do
    if h[j + 3] ~= DAILY then
      if not prev then prev = j end
      if h[j + 1] > 0 and not H.Spike(h, j) then price = h[j + 1]; break end
    end
  end
  local base = prev and h[prev + 2]
  if prev and (h[prev + 3] or 0) > 0 and H.SoldAt(h, prev) == 0 then base = base + h[prev + 3] end
  for i = i0 + STRIDE, #h, STRIDE do
    local t, m, q, raw = h[i], h[i + 1], h[i + 2], h[i + 3] or 0
    if t > to then break end
    if raw ~= DAILY then
      local own = m > 0 and not H.Spike(h, i) and m or nil
      local sold = H.SoldAt(h, i)
      local paid = price or own
      if sold > 0 and paid then bU, bG = bU + sold, bG + sold * paid end
      if base and prev and t - h[prev] <= WATCH_GAP then
        local new = q - (base - math.max(0, raw))
        local at = own or price
        if new > 0 and at then lU, lG = lU + new, lG + new * at end
      end
      -- (a dip that wasn't sales: the listings it missed are still there)
      base = q + ((raw > 0 and sold == 0) and raw or 0)
      prev = i
      if own then price = own end
    end
  end
  return bU, bG, lU, lG
end

-- Market price: average unit price of the cheapest 15% of units listed (at least 1).
-- Steadier than the single lowest listing, which one troll posting can swing.
-- `pairs` is a sorted flat array: unitPrice, count, unitPrice, count...
---@param pairsArr number[]  unit price, count pairs, cheapest first
---@param totalQty integer
---@return integer copper
-- It stops at a jump: a listing priced over 1.5x the one before it isn't counted, nor
-- anything above it. Otherwise a wall (10,000 posted at 50g over 100 at 1g) became most
-- of "the cheapest 15%" and moved the market price to ~47g without a single sale.
-- A cheap head under 2% of the units it wants before such a jump is a stray listing (one
-- cloth at 5 copper under 3,000 at 6 silver), not the price: it's dropped and the count
-- starts again from the jump.
H.MARKET_JUMP, H.MARKET_HEAD = 1.5, 0.02
function H.MarketPrice(pairsArr, totalQty, usual)
-- Past that head, unless what's under the jump is bait: a few units posted far under the item's usual
-- price (to be sniped, or to drag the price down), with the market going on at its usual
-- price above them. Then those few are left out and the price is worked out from the
-- listings above the jump. Bait: fewer units than the cheapest 15%, averaging more than
-- 1.5x under the usual price, and the listings over the jump no more than 1.5x over it.
-- `usual` (optional): a function giving the item's usual price (its last 3 days), asked
-- only when a jump comes before the 15%: working it out for every item would slow scans.
  local want = math.max(1, math.ceil(totalQty * 0.15))
  local got, sum = 0, 0
  local typical
  for i = 1, #pairsArr, 2 do
    if got > 0 and pairsArr[i] > pairsArr[i - 2] * H.MARKET_JUMP then
      if got >= want * H.MARKET_HEAD then
        if got >= want or not usual then break end
        if typical == nil then typical = usual() or false end
        local above = pairsArr[i]
        if not (typical and sum / got * H.MARKET_JUMP < typical and above <= typical * H.MARKET_JUMP) then break end
      end
      got, sum = 0, 0 -- a stray head or bait: start again from the listings over the jump
    end
    local take = math.min(pairsArr[i + 1], want - got)
    sum = sum + pairsArr[i] * take
    got = got + take
    if got >= want then break end
  end
  if got == 0 then return 0 end
  return math.floor(sum / got + 0.5)
end

-- Groups listings into price levels, cheapest first, up to `max` levels: flat price, qty, ...
function H.Depth(pairsArr, max)
  local out = {}
  for i = 1, #pairsArr, 2 do
    local p, q = pairsArr[i], pairsArr[i + 1]
    local n = #out
    if n >= 2 and out[n - 1] == p then
      out[n] = out[n] + q
    elseif n / 2 < max then
      out[n + 1] = p
      out[n + 2] = q
    else
      break
    end
  end
  return out
end

-- Thins old history so saved data stays small:
-- every scan for 2 days, one point per 6 hours up to 14 days, one per day up to 90 days.
-- Merged points keep the latest price and quantity and add up est. sold.
-- What's added up is what H.SoldAt makes of each point in the history as it was, before
-- merging: once a bucket is one point, the next is hours away and a dip that came back
-- within minutes would no longer look like one (summed raw, a guildmate's partial scans
-- turned "nothing sold" into hundreds a day two days later). A point that found none
-- listed, or a troll price (H.Spike), doesn't replace the bucket's price and quantity:
-- a price kept with a quantity of 0 looked like a thin market, and one leftover 23:55
-- listing became a whole day's price.
function H.Compact(h, now, stride, sumField)
  stride = stride or STRIDE
  local out = {}
  local lastBucket, lastIdx
  local history = stride == STRIDE and sumField == 4 -- (an item's history, not the index)
  for i = 1, #h, stride do
    local t = h[i]
    local age = now - t
    if age <= 90 * DAY then
      -- buckets are numbers (days negative, 6-hour slots positive): building a
      -- string per point made garbage on every compaction
      local bucket
      if age > 14 * DAY then bucket = -1 - math.floor(t / DAY)
      elseif age > 2 * DAY then bucket = math.floor(t / 21600) end
      local current = sumField and h[i + sumField - 1]
      if history and bucket and current ~= DAILY then current = H.SoldAt(h, i) end
      if bucket and bucket == lastBucket then
        local prevSum = sumField and out[lastIdx + sumField - 1] or 0
        -- (the bucket's price and quantity stay when this one has no price, or a troll's)
        local keep = history and out[lastIdx + 1] > 0
          and (h[i + 1] <= 0 or H.Spike(h, i))
        for k = 0, stride - 1 do
          if not (keep and (k == 1 or k == 2)) then out[lastIdx + k] = h[i + k] end
        end
        if sumField then
          if current ~= DAILY or prevSum ~= DAILY then
            out[lastIdx + sumField - 1] = math.max(0, prevSum) + math.max(0, current)
          end
        end
      else
        lastIdx = #out + 1
        for k = 0, stride - 1 do out[lastIdx + k] = h[i + k] end
        if sumField then out[lastIdx + sumField - 1] = current end
        lastBucket = bucket
      end
    end
  end
  return out
end

-- Counts a new point and thins the history every 24 or so. Every item gets a point
-- per scan, so a plain "every 24th" made thousands of items compact on the same
-- scan; restarting the count at a different place per item spreads them out.
local function countAdd(it, itemID, now)
  it.adds = (it.adds or 0) + 1
  if it.adds >= 24 then
    it.h = H.Compact(it.h, now, STRIDE, 4)
    it.adds = itemID % 12
  end
end

local function scanSales(t, qty, prevT, prevQ)
  if prevT and t > prevT and t - prevT <= 12 * 3600 then return math.max(0, prevQ - qty) end
  return 0
end

-- A daily observation is provisional until a scan arrives on the same day.
-- Older saves used zero for its sales and kept the import time on the item.
local function replaceDaily(it, t)
  local h = it.h
  local n = #h
  local last = h[n - 3]
  if not last then return end
  -- An import stamps a day's price at noon of the player's own day, which east of UTC
  -- can be the next UTC day: a daily point up to a day ahead of this scan is today's
  -- too. Left in, it sat in the scan's future and the scan couldn't update the item.
  -- (an import saved before daily points were marked has 0 sales instead: on a quarter
  -- hour, later than anything a scan of yours saw)
  local ahead = last > t and last - t < DAY
    and (h[n] == DAILY or (h[n] == 0 and last % 900 == 0 and (not it.seen or it.seen < last)))
  if not ahead and math.floor(last / DAY) ~= math.floor(t / DAY) then return end
  -- (a point later than this scan, on a quarter hour, with no sales: an imported noon
  -- price, whether or not the import knew how many were listed)
  local oldImport = (not it.seen or it.seen < last) and
    ((h[n - 1] > 0 and (it.imported == last or (it.src and it.imported and it.imported <= last))) or
     (last > t and last % 900 == 0 and h[n] == 0))
  if h[n] == DAILY or oldImport then
    for i = n, n - 3, -1 do h[i] = nil end
    changed(h)
    if it.imported and (it.imported == last or math.floor(it.imported / DAY) == math.floor(t / DAY)) then it.imported = nil end
  end
end

-- Adds one scan's result for an item. qty 0 means it wasn't listed this scan.
---@param realm AXT.Realm
---@param itemID integer
---@param now integer
---@param mkt integer
---@param minPrice integer?
---@param qty integer
---@param listings integer
-- Units from an earlier scan that most likely expired by now: soon is { units with under
-- 30 minutes left, units with 30 minutes to 2 hours left }, gap how long ago that was.
-- Time left spread evenly within each band.
function H.Expired(short, medium, gap)
  local s = (short or 0) * math.min(1, gap / 1800)
  local m = (medium or 0) * math.max(0, math.min(1, (gap - 1800) / 5400))
  return math.floor(s + m + 0.5)
end

-- A market price over 25% above the last one must show in two scans in a row (ours or a
-- guildmate's) before it counts. A wall priced just under the 1.5x jump still lifts the
-- cheapest 15%; posted for one scan and pulled, it no longer moves the price. The first
-- scan keeps the old price, the second takes the lower of the two. Drops count at once.
H.RISE_CHECK = 1.25
local function confirmRise(it, mkt, t, prevT)
  local was = it.mkt
  if mkt <= 0 or not was or was <= 0 or not it.seen or t - it.seen > 12 * 3600 or mkt <= was * H.RISE_CHECK then
    it.raw, it.rawT = nil, nil
    return mkt
  end
  if it.raw and it.rawT == prevT and it.raw > was * H.RISE_CHECK then
    local first = it.raw
    it.raw, it.rawT = nil, nil
    return math.min(mkt, first)
  end
  it.raw, it.rawT = mkt, t
  return was
end

-- Units that most likely SOLD between two full scans, from the order books (price,
-- qty, ... cheapest first). Buyers buy the cheapest first, so a purchase takes units
-- off the bottom of the book. Units gone from levels priced ABOVE what's now the
-- cheapest listing weren't bought (a buyer would have taken the cheaper ones): they
-- were cancelled or expired. Counting those as sales let a seller fake volume by
-- posting and cancelling stock above the market, so they no longer count.
-- nil when the books can't say (no depth from both scans).
-- When all of it is gone, no cheaper listing stayed to say otherwise. A whole book gone
-- at once is more often listings cancelled or run out than bought, so only the
-- cheapest price level counts as bought: buyers would have taken that first. (It used
-- to be all of it, and a seller posting and pulling a few price levels made sales out
-- of nothing. One price level gone is still counted as bought; see H.SoldListed.)
function H.BoughtFromDepth(prevD, prevQ, newD, qty)
  if type(prevD) ~= "table" or not prevD[1] then return nil end
  if qty == 0 then return math.min(prevQ, prevD[2] or prevQ) end
  if type(newD) ~= "table" or not newD[1] then return nil end
  local floor = newD[1]
  local now = {}
  for i = 1, #newD, 2 do now[newD[i]] = (now[newD[i]] or 0) + newD[i + 1] end
  local bought, covered, top = 0, 0, 0
  for i = 1, #prevD, 2 do
    local p, q = prevD[i], prevD[i + 1]
    covered, top = covered + q, p
    local gone = q - (now[p] or 0)
    if gone > 0 and p <= floor then bought = bought + gone end
  end
  -- units beyond the 10 levels we keep: bought only if the whole book we saw is gone
  -- (the cheapest listing now is above all of it)
  if floor > top and prevQ > covered then
    bought = bought + math.max(0, math.min(prevQ - covered, prevQ - qty - bought))
  end
  return math.min(bought, prevQ)
end

-- A point this far past "now" has a wrong time (the shared history once dated Blizzard data
-- packs in the 22nd century, and every scan recorded after one landed out of order)
H.FUTURE = 3600
-- Puts a history back in time order and drops points dated in the future. Returns the
-- history (the same table when nothing was wrong) and whether it changed. Candles,
-- merges and price lookups all walk the history assuming time order: out of order, one
-- time slot got two candles drawn on top of each other.
function H.Repair(h, now)
  now = now or time()
  local limit, sorted, future = now + H.FUTURE, true, false
  for i = 1, #h, STRIDE do
    if h[i] > limit then future = true end
    if i > STRIDE and h[i] < h[i - STRIDE] then sorted = false end
  end
  if sorted and not future then return h, false end
  local pts = {}
  for i = 1, #h, STRIDE do
    if h[i] <= limit then pts[#pts + 1] = { h[i], h[i + 1], h[i + 2], h[i + 3], #pts } end
  end
  table.sort(pts, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a[5] < b[5] -- (stable)
  end)
  local out = {}
  for _, p in ipairs(pts) do
    out[#out + 1], out[#out + 2], out[#out + 3], out[#out + 4] = p[1], p[2], p[3], p[4]
  end
  return out, true
end

-- Repairs an item's history (H.Repair) and, when its latest price was one of the
-- future points, takes the latest price from what's left. Returns true when it changed.
function H.RepairItem(it, now)
  if not it.h then return false end
  now = now or time()
  local h, changed = H.Repair(it.h, now)
  if not changed then return false end
  it.h = h
  local limit = now + H.FUTURE
  if (it.seen or 0) > limit or (it.imported or 0) > limit or (it.packT or 0) > limit then
    it.seen, it.imported, it.packT, it.mkt, it.qty, it.min, it.d, it.dt = nil, nil, nil, nil, 0, nil, nil, nil
    for i = #h - STRIDE + 1, 1, -STRIDE do
      if h[i + 1] > 0 then
        it.seen, it.mkt, it.qty = h[i], h[i + 1], h[i + 2]
        break
      end
    end
  end
  return true
end

-- Every item of every market, once per H.REPAIR_VERSION (run at login)
H.REPAIR_VERSION = 1
function H.RepairAll(db, now)
  if (db.histRepair or 0) >= H.REPAIR_VERSION then return 0 end
  local n = 0
  for _, realm in pairs(db.realms or {}) do
    for _, it in pairs(type(realm) == "table" and realm.items or {}) do
      if type(it) == "table" and H.RepairItem(it, now) then n = n + 1 end
    end
  end
  db.histRepair = H.REPAIR_VERSION
  return n
end

---@param depth number[]?
---@param soon number[]? units about to run out, from Scanner.lua
---@param exact boolean? the item's live listings, read just now (Ladder.lua): a jump in price
---  is what's listed, so it isn't held back for a second scan to confirm it
---@return AXT.Item
function H.Record(realm, itemID, now, mkt, minPrice, qty, listings, depth, soon, exact)
  local it = realm.items[itemID]
  if not it then
    it = { h = {} }
    realm.items[itemID] = it
  end
  replaceDaily(it, now)
  local h = it.h
  local n = #h
  if n > 0 and h[n - 3] > now then
    -- A newer scan arrived while the local scan was finishing.
    H.Merge(realm, itemID, {{now, mkt, qty}}, {fine = true})
    return it
  end
  if qty > 0 and not exact then mkt = confirmRise(it, mkt, now, h[n - 3]) end
  if exact then it.raw, it.rawT = nil, nil end
  local prevT, prevQ = it.seen, it.qty or 0
  local sold = scanSales(now, qty, prevT, prevQ)
  if prevT and now > prevT and now - prevT <= 12 * 3600 then
    -- The last real scan's book can distinguish purchases from listings pulled
    -- above the cheapest price, even if a daily import came between the scans.
    if it.dt == prevT then sold = H.BoughtFromDepth(it.d, prevQ, depth, qty) or sold end
    if sold > 0 and it.xt == prevT then sold = math.max(0, sold - H.Expired(it.xs, it.xm, now - prevT)) end
  end
  it.xs, it.xm = soon and soon[1] or nil, soon and soon[2] or nil
  it.xt = soon and now or nil
  h[n + 1] = now
  h[n + 2] = mkt
  h[n + 3] = qty
  h[n + 4] = sold
  appended(h)

  if qty > 0 then
    it.mkt = mkt
    it.min = minPrice
    it.seen = now
    it.src, it.shared = nil, nil
  else
    it.min = nil
  end
  it.qty = qty
  -- seen is the last scan that saw it listed; goneAt the scan that found none since
  it.goneAt = qty == 0 and now or nil
  it.cnt = listings
  it.d = depth
  it.dt = depth and now or nil -- depth is only trusted from the scan that made it

  countAdd(it, itemID, now)
  return it
end

-- When your own data last knew how many were listed: the last scan that saw some, or
-- one since that saw none (older saves: a "none listed" point after it in the history)
function H.StockTime(it)
  if not it then return 0 end
  local seen = it.seen or 0
  if (it.qty or 0) == 0 then
    if it.goneAt then return math.max(seen, it.goneAt) end
    local h = it.h or {}
    for i = #h - 3, 1, -4 do
      if h[i] <= seen then break end
      if h[i + 1] == 0 and h[i + 2] == 0 then return h[i] end
    end
  end
  return seen
end

-- An item that isn't listed any more at time t, though we have it as listed. Returns true
-- when that was news. What's newer than t stays.
function H.RecordGone(realm, itemID, t)
  local it = realm.items[itemID]
  if not it or (it.qty or 0) == 0 or not it.seen or it.seen >= t then return false end
  local h = it.h
  replaceDaily(it, t)
  if #h > 0 and h[#h - STRIDE + 1] >= t then return false end
  H.Record(realm, itemID, t, 0, nil, 0, 0, nil)
  return true
end

-- Price at or before time `t` (the last point with something listed)
-- Index of the last point at or before t (history is in time order): a binary
-- search, so looking up old prices stays fast however long the history gets.
local function lastAtOrBefore(h, t)
  local n = #h / STRIDE
  if n < 1 or h[1] > t then return nil end
  local lo, hi = 1, n
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if h[(mid - 1) * STRIDE + 1] <= t then lo = mid else hi = mid - 1 end
  end
  return (lo - 1) * STRIDE + 1
end

-- the last price (> 0) at or before t, and not older than `oldest` if given. A troll
-- price (H.Spike) is skipped, as every other history reader does: one 20g listing of a
-- 1g herb made a recipe a week ago look 19g worse than it was.
local function priceAt(h, t, oldest)
  local i = lastAtOrBefore(h, t)
  while i and i >= 1 do
    if oldest and h[i] < oldest then return nil end
    if h[i + 1] > 0 and not H.Spike(h, i) then return h[i + 1] end
    i = i - STRIDE
  end
  return nil
end

-- Market price of an item as it was at time t (nil if no data that old). With
-- maxAge, the point must be no older than t - maxAge (no stale stand-ins).
---@param it AXT.Item
---@param t integer
---@param maxAge integer?
---@return integer?
function H.PriceAt(it, t, maxAge)
  if not it then return nil end
  return priceAt(it.h or {}, t, maxAge and (t - maxAge) or nil)
end

local function change(from, to)
  if not from or not to or from <= 0 or to <= 0 then return nil end
  return (to - from) / from * 100
end

H.WINDOWS = { c15 = 900, c1 = 3600, c6 = 6 * 3600, c12 = 12 * 3600, c24 = DAY, c7 = 7 * DAY }
-- the same windows, shortest first, for the single pass in Stats
local WIN_LIST = {}
for key, w in pairs(H.WINDOWS) do WIN_LIST[#WIN_LIST + 1] = { key, w } end
table.sort(WIN_LIST, function(a, b) return a[2] < b[2] end)
local LONGEST = WIN_LIST[#WIN_LIST][2]

-- Everything the tooltip, overview and chart header need for one item.
-- One backward pass over the last 14 days of history (older points are never
-- touched), which matters with thousands of items.
---@param it AXT.Item
---@param now integer?
---@return table stats  price, min, qty, listings, seen, change per window (c15, c1, ...), sold per window, soldPerDay
function H.Stats(it, now)
  now = now or time()
  local h = it.h or {}
  local s = { price = it.mkt, min = it.min, qty = it.qty or 0, listings = it.cnt or 0, seen = it.seen }
  -- Changes are measured back from the item's latest price (not from "now"), so an
  -- item last seen yesterday shows how it moved up to then. The reference price for
  -- a window of length w is the last point at or before ref - w but no older than
  -- ref - 2w; too old a point would turn a "1h change" into a "3 days change".
  -- (an imported price newer than your last scan is the latest one: it's it.mkt then)
  local ref = it.packT or math.max(it.seen or 0, it.imported or 0)
  if ref == 0 then ref = now end
  s.age = now - ref
  s.stale = s.age > 6 * 3600

  -- Est. sold: units that left the AH between two scans no more than 12 hours
  -- apart. "Per day" divides by the time actually watched that way.
  local sold15, sold1, sold6, sold12, sold24, sold7, watched = 0, 0, 0, 0, 0, 0, 0
  local found, nextW, nWin = {}, 1, #WIN_LIST
  local stopT = math.min(ref - 2 * LONGEST, now - 7 * DAY)
  local n = #h
  local i = n - STRIDE + 1
  while i >= 1 do
    local t = h[i]
    if t < stopT then break end
    local m, sold = h[i + 1], H.SoldAt(h, i)
    local age = now - t
    if age <= 7 * DAY then
      sold7 = sold7 + sold
      if age <= DAY then sold24 = sold24 + sold end
      if age <= 12 * 3600 then sold12 = sold12 + sold end
      if age <= 6 * 3600 then sold6 = sold6 + sold end
      if age <= 3600 then sold1 = sold1 + sold end
      if age <= 900 then sold15 = sold15 + sold end
      -- (a price pack's or a daily import's point says nothing about what sold: only
      -- time between two scans is watched)
      local gap = watchedGap(h, i)
      if gap then watched = watched + gap end
    end
    -- windows are sorted shortest first, so only the next unresolved one can match
    while nextW <= nWin and m > 0 and t <= ref - WIN_LIST[nextW][2] and not H.Bad(h, i) do
      local w = WIN_LIST[nextW][2]
      found[WIN_LIST[nextW][1]] = (t >= ref - 2 * w) and m or false
      nextW = nextW + 1
    end
    if nextW > nWin and age > 7 * DAY then break end
    i = i - STRIDE
  end
  for k = 1, #WIN_LIST do
    local key = WIN_LIST[k][1]
    s[key] = found[key] and change(found[key], it.mkt) or nil
  end
  s.sold15, s.sold1, s.sold6, s.sold12, s.sold24, s.sold7 = sold15, sold1, sold6, sold12, sold24, sold7
  s.watched = watched
  s.soldPerDay = watched >= 3 * 3600 and (sold7 / (watched / DAY)) or nil
  return s
end

-- Candles on a fixed time grid: each candle covers [t, t + slot) with t a multiple
-- of `slot` (offset by `tz` so daily candles start at local midnight). Because the
-- grid doesn't move with the view, panning slides candles instead of re-grouping
-- them. The whole history is built once per candle size and cached until new data
-- arrives; drawing then only picks the visible ones (see H.CandleRange).
-- Each candle: { t, o, hi, lo, c, v } (open = previous close, like a stock chart).
-- Bad prices (H.Bad) are left out unless `raw`.
local seriesCache = setmetatable({}, { __mode = "k" })
local FILL_MAX = 400
-- In a replay (asOf) each candle only sees observations through its own close.
-- Bad prices (H.Bad) are left out unless `raw`.
function H.CandleSeries(it, slot, tz, raw, asOf)
  local h = it.h or {}
  tz = tz or 0
  local sig = #h .. ":" .. (h[#h - STRIDE + 1] or 0) .. ":" .. (h[#h - STRIDE + 2] or 0) .. ":" .. tz
  local byItem = seriesCache[it]
  if not byItem then byItem = {}; seriesCache[it] = byItem end
  local key = raw and slot .. "r" or slot
  local cached = byItem[key]
  if not asOf and cached and cached.sig == sig then return cached.list end
  -- out of time order, one slot got two candles drawn on the same spot
  if H.RepairItem(it) then
    h = it.h
    sig = #h .. ":" .. (h[#h - STRIDE + 1] or 0) .. ":" .. (h[#h - STRIDE + 2] or 0) .. ":" .. tz
  end
  local list, cur, prev, prevT = {}, nil, nil, nil
  for i = 1, #h, STRIDE do
    local t, m = h[i], h[i + 1]
    if asOf and t > asOf then break end
    local b = math.floor((t + tz) / slot) * slot - tz
    local close = asOf and math.min(asOf, b + slot - 1)
    local s = H.SoldAt(h, i, close)
    if not cur or cur.t ~= b then
      if cur and cur.c then list[#list + 1] = cur; prev, prevT = cur.c, cur.t end
      -- AuctionX: slots with no scan carry the last close as a flat, grey candle
      -- (c.fill), so the chart reads as one run of candles instead of a few lone ticks.
      -- ponytail: gaps over FILL_MAX slots stay empty (a year of 15-minute slots)
      if prev and (b - prevT) / slot - 1 <= FILL_MAX then
        for ft = prevT + slot, b - slot, slot do
          list[#list + 1] = { t = ft, o = prev, hi = prev, lo = prev, c = prev, v = 0, fill = true }
          prevT = ft
        end
      end
      cur = { t = b, v = 0 }
      -- it opens where the candle right before it closed; after a gap with no scans
      -- it opens at its own first price (a body from a days-old close would be made up)
      if prev and b - prevT <= slot then cur.o, cur.hi, cur.lo, cur.c = prev, prev, prev, nil end
    end
    cur.v = cur.v + (s or 0)
    if m > 0 and (raw or not H.Bad(h, i, close)) then
      if not cur.o then cur.o, cur.hi, cur.lo = m, m, m end
      cur.c = m
      if m > cur.hi then cur.hi = m end
      if m < cur.lo then cur.lo = m end
    elseif m == 0 and prev and not cur.c and b - prevT <= slot then
      cur.c = prev -- sold out all slot: flat at the last price
    end
  end
  if cur and cur.c then list[#list + 1] = cur end
  if not asOf then byItem[key] = { sig = sig, list = list } end
  return list
end

-- The candles of a series that touch [from, to] (binary search, no copying of the rest)
function H.CandleRange(list, from, to, slot)
  local lo, hi = 1, #list + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if list[mid].t + slot <= from then lo = mid + 1 else hi = mid end
  end
  local out = {}
  for i = lo, #list do
    local c = list[i]
    if c.t >= to then break end
    out[#out + 1] = c
  end
  return out, lo
end

-- The span of history an item has, for the "All" timeframe
function H.Span(it, now)
  local h = it.h or {}
  if not h[1] then return DAY end
  return math.max(DAY, now - h[1])
end

-- ---------------------------------------------------------------------------
-- The AuctionX Index: a chain-linked index of the market's busiest trade goods,
-- starting at 100. Each scan moves it by the weighted geometric average of those
-- items' price changes since the previous scan (weights = gold traded over 7 days).
-- Geometric, not arithmetic: a price going +25% then -20% is back where it was, and
-- so is the index, where an arithmetic average of 1.25 and 0.8 (1.025) made pure
-- noise drift it upward a little every scan.
-- Only deep, liquid markets count (no gear, 20+ listed in both scans, 20+ sold
-- in a week), and each item's move is capped at -20%/+25% per scan, so a few
-- one-off listings can't drag the whole index around.
-- ---------------------------------------------------------------------------
H.INDEX_SIZE = 25
H.INDEX_VERSION = 3
local INDEX_MIN_QTY, INDEX_MIN_SOLD = 20, 20

-- Units sold in the last 7 days: the same sum H.Stats gives as sold7, without
-- reading further back (Stats looks up to two months back for its % changes). The
-- index needs only this, for thousands of items at the end of every scan.
local function sold7(h, now)
  local stop, total = now - 7 * DAY, 0
  local i = #h - STRIDE + 1
  while i >= 1 do
    local t = h[i]
    if t < stop then break end
    total = total + H.SoldAt(h, i)
    i = i - STRIDE
  end
  return total
end

-- The local scanner owns prevPrices until publication, so its cursor stays valid
-- across frames. Guild scan callers can collect the same candidates in one pass.
function H.IndexCandidates(realm, prevPrices, now, cands, cursor, stopAt)
  for itemID, prev in next, prevPrices, cursor do
    local it = realm.items[itemID]
    if it and it.seen == now and it.mkt and it.mkt > 0 and prev > 0 and (it.qty or 0) >= INDEX_MIN_QTY then
      local _, _, _, _, _, classID = FI.GetItemInfoInstant(itemID)
      local h = it.h
      local prevQty = h and #h >= 2 * STRIDE and h[#h - 2 * STRIDE + 3] or 0
      if classID ~= 2 and classID ~= 4 and prevQty >= INDEX_MIN_QTY then
        local sold = sold7(h, now)
        if sold >= INDEX_MIN_SOLD then
          cands[#cands + 1] = { w = prev * sold, r = math.max(0.8, math.min(1.25, it.mkt / prev)) }
        end
      end
    end
    if stopAt and debugprofilestop() >= stopAt then return itemID end
  end
end

function H.SaveIndex(realm, cands, now)
  local idx = realm.index
  local last = idx[#idx] or 100
  table.sort(cands, function(a, b) return a.w > b.w end)
  local sw, sr = 0, 0
  for i = 1, math.min(H.INDEX_SIZE, #cands) do
    sw = sw + cands[i].w
    sr = sr + cands[i].w * math.log(cands[i].r)
  end
  local level = last
  if sw > 0 then level = last * math.exp(sr / sw) end
  idx[#idx + 1] = now
  idx[#idx + 1] = level
  realm.indexAdds = (realm.indexAdds or 0) + 1
  if realm.indexAdds >= 24 then
    realm.index = H.Compact(idx, now, 2)
    realm.indexAdds = 0
  end
  return level
end

function H.UpdateIndex(realm, prevPrices, now)
  local cands = {}
  H.IndexCandidates(realm, prevPrices, now, cands)
  return H.SaveIndex(realm, cands, now)
end

-- The index method changed: start every realm's index again from 100
FI:On("ADDON_LOADED", function(_, name)
  if not FI.db or FI.db.indexVersion == H.INDEX_VERSION then return end
  for _, r in pairs(FI.db.realms or {}) do r.index, r.indexAdds = {}, 0 end
  FI.db.indexVersion = H.INDEX_VERSION
end)

function H.IndexLevel(realm)
  local idx = realm.index
  return idx[#idx]
end

-- The index's change over `window`, back from its latest level (as H.Stats measures
-- an item's): from the last level at or before then, but no older than twice the
-- window. nil when there's none: a 2-day-old index has no 7-day change, and a scan
-- after 10 days away has no 15-minute one (both used to show the move since the
-- oldest level they could find).
function H.IndexChange(realm, now, window)
  local idx = realm.index
  if #idx < 4 then return nil end
  local last = idx[#idx - 1]
  local ref
  for i = 1, #idx - 2, 2 do
    if idx[i] <= last - window then
      ref = idx[i] >= last - 2 * window and idx[i + 1] or nil
    else break end
  end
  return change(ref, idx[#idx])
end

-- Rows for the overview, rebuilt once per scan (it walks every item)
local function newBuild(realm, now)
  return { realm = realm, scan = realm.lastScan, now = now, rows = {}, listed = 0,
    gold = { sold15 = 0, sold1 = 0, sold6 = 0, sold12 = 0, sold24 = 0, sold7 = 0 } }
end

local function addItem(b, itemID, it)
  local now, realm = b.now, b.realm
  it = FI.Pack:Walk(realm, itemID, it, now - 16 * DAY) -- Stats looks back 14 days
  local s = H.Stats(it, now)
  -- listed now, sold lately, or (imported) seen within the week
  local recent = (it.seen and now - it.seen < 7 * DAY) or (it.imported and now - it.imported < 7 * DAY)
  if (s.qty > 0 or s.sold7 > 0 or recent) and s.price then
    s.id = itemID
    s.cat = FI:Category(itemID)
    b.rows[#b.rows + 1] = s
    -- "on the AH now": listed in a recent scan. Items that aren't have no
    -- current price to compare, so their changes are blank ("-"), not stale moves.
    s.onAH = s.qty > 0 and (it.packT ~= nil or (it.seen ~= nil and (realm.lastScan or 0) - it.seen < 3 * 3600))
    if s.onAH then
      b.listed = b.listed + s.qty
    else
      for key in pairs(H.WINDOWS) do s[key] = nil end
    end
    s.thin = s.qty < 3 -- one or two listings: a price "move" may just be one seller
    local gold = b.gold
    for k in pairs(gold) do gold[k] = gold[k] + s.price * s[k] end
  end
end

local function finishBuild(b)
  H.cache = {
    realm = b.realm, scan = b.scan, rows = b.rows,
    listed = b.listed, gold = b.gold, gold24 = b.gold.sold24, gold7 = b.gold.sold7,
  }
  return H.cache
end

function H.Overview(realm, now)
  if H.cache and H.cache.realm == realm and H.cache.scan == realm.lastScan then return H.cache end
  local b = newBuild(realm, now)
  for itemID, it in pairs(realm.items) do addItem(b, itemID, it) end
  return finishBuild(b)
end

-- Same as Overview, but spread over several frames (~8 ms each) so opening the
-- window or finishing a scan never freezes the game. Returns the current rows if
-- they're up to date; otherwise returns the previous rows (or nil the first time)
-- and fires FI_OVERVIEW_READY when the new ones are done.
local builder = CreateFrame("Frame")
builder:Hide()
local BUILD_MS = 8
builder:SetScript("OnUpdate", function(self)
  local b = H.building
  if not b or b.realm ~= FI:Realm() then H.building = nil; self:Hide(); return end
  local stopAt = FI:WorkUntil(BUILD_MS)
  local items = b.realm.items
  local n = 0
  while true do
    b.i = b.i + 1
    local id = b.ids[b.i]
    if id == nil then
      H.building = nil
      self:Hide()
      finishBuild(b)
      FI:Fire("FI_OVERVIEW_READY")
      return
    end
    local it = items[id]
    if it then addItem(b, id, it) end
    n = n + 1
    -- (the clock every 5 items: a run of 25 big histories could overrun a slice by
    -- 10-20 ms on a slow machine; reading the clock costs far less than an item)
    if n % 5 == 0 and debugprofilestop() > stopAt then return end
  end
end)

function H.OverviewAsync(realm, now)
  local c = H.cache
  if c and c.realm == realm and c.scan == realm.lastScan then return c, false end
  local b = H.building
  -- small realms: just build it now, it takes no time
  local count = 0
  for _ in pairs(realm.items) do count = count + 1; if count > 1500 then break end end
  if count <= 1500 then H.building = nil; return H.Overview(realm, now), false end
  if not (b and b.realm == realm and b.scan == realm.lastScan) then
    -- snapshot the item IDs: scans and syncs may add items while we work
    b = newBuild(realm, now)
    b.ids, b.i = {}, 0
    for id in pairs(realm.items) do b.ids[#b.ids + 1] = id end
    H.building = b
    builder:Show()
  end
  return (c and c.realm == realm) and c or nil, true
end

-- Adds outside history to an item. `points` is a list of { t, mkt, qty }.
-- By default (Auctionator, daily data) a point is skipped when the item already has
-- data that day. With opts.fine (guild catch-up, intraday data) a point is skipped
-- only when one already exists within 10 minutes of it. Importing twice, or next to
-- your own scans, never double counts. Returns how many points were added.
local OWN_PRICE_WINS = 2 * DAY -- a scan of yours (or a guildmate's) this recent is the price
local function byTime(a, b) return a[1] < b[1] end
-- (Imports call this for thousands of items in a row, so it builds no lookup tables
-- and no table per point: the history and the points are both in time order, and one
-- walk along each does the job. The old way's garbage showed up as stutters later.)
function H.Merge(realm, itemID, points, opts)
  local fine = opts and opts.fine
  local it = realm.items[itemID]
  if not it then
    it = { h = {} }
    realm.items[itemID] = it
  end
  H.RepairItem(it) -- (the walk below needs the history in time order)
  local h = it.h
  for k = 2, #points do
    if points[k][1] < points[k - 1][1] then table.sort(points, byTime); break end
  end

  if fine then
    for _, p in ipairs(points) do if p[2] and p[2] > 0 then replaceDaily(it, p[1]) end end
  end
  local nh = #h

  -- Which points are new. j walks the history: the first point at or after this one
  -- (fine) or on or after its day (daily).
  local accept, j, lastAdded = nil, 1, nil
  local limit = time() + H.FUTURE
  for k = 1, #points do
    local p = points[k]
    if p[2] and p[2] > 0 and p[1] <= limit then
      local t, taken = p[1], false
      if fine then
        -- skipped when any point we have (or just added) is within 10 minutes of it
        while j <= nh and h[j] < t do j = j + STRIDE end
        taken = (j <= nh and h[j] - t < 600) or (j > STRIDE and t - h[j - STRIDE] < 600)
          or (lastAdded ~= nil and t - lastAdded < 600)
      else
        -- skipped when that day already has a point
        local day = math.floor(t / DAY)
        while j <= nh and math.floor(h[j] / DAY) < day do j = j + STRIDE end
        taken = (j <= nh and math.floor(h[j] / DAY) == day)
          or (lastAdded ~= nil and math.floor(lastAdded / DAY) == day)
      end
      if not taken then
        accept = accept or {}
        accept[#accept + 1] = k
        lastAdded = t
      end
    end
  end
  if not accept then return 0 end

  -- The merged history, in time order
  local out, n, i, a = {}, 0, 1, 1
  -- (the previous scan in the merged history, whether it's one being added, and the
  -- previous scan the history already had)
  local prevT, prevQ, prevNew, oldT
  while i <= nh or a <= #accept do
    local p = accept[a] and points[accept[a]]
    local t, m, q, s, new
    if p and (i > nh or p[1] < h[i]) then
      -- (scan: a guildmate's scan slotted in by day is still a scan, not a daily import)
      t, m, q, s = p[1], p[2], p[3] or 0, (fine or (opts and opts.scan)) and 0 or DAILY
      a, new = a + 1, true
    else
      t, m, q, s = h[i], h[i + 1], h[i + 2], h[i + 3]
      i = i + STRIDE
    end
    if fine and s ~= DAILY then
      -- Estimate drops between scans only, even when a daily price sits between them.
      -- Only for the points added and the scan right after one: the others' sales were
      -- worked out when they were recorded, from the order books and the listings about
      -- to expire, or added up when old history was thinned; worked out again from the
      -- bare quantities, listings pulled or expired came back as sales and a thinned
      -- bucket's sales were lost.
      if new then
        s = prevT and scanSales(t, q, prevT, prevQ) or 0
      elseif prevNew then
        local fresh = scanSales(t, q, prevT, prevQ)
        -- what sold since the scan added can't be more than what sold since the scan
        -- before it, when that was measured
        if oldT and t - oldT <= 12 * 3600 then fresh = math.min(fresh, math.max(0, s)) end
        s = fresh
      end
      prevT, prevQ, prevNew = t, q, new
      if not new then oldT = t end
    end
    out[n + 1], out[n + 2], out[n + 3], out[n + 4] = t, m, q, s
    n = n + STRIDE
  end
  it.h = out
  local lastT, lastM, lastQ = out[n - 3], out[n - 2], out[n - 1]
  if fine then
    -- guild data: the newest point becomes the current price (lowest-now is unknown)
    if out[n] ~= DAILY and (not it.seen or lastT > it.seen) then
      it.mkt, it.qty, it.seen, it.min, it.shared, it.src = lastM, lastQ, lastT, nil, true, nil
    end
  elseif lastT > (it.seen or 0) and not (it.seen and time() - it.seen < OWN_PRICE_WINS) then
    -- Daily data from elsewhere (Auctionator, older guild history) only becomes the
    -- current price when you have no recent price of your own: Auctionator keeps the
    -- lowest single listing it saw that day, which can be one cheap auction that was
    -- bought right away, so it must never replace a real scan's market price.
    it.mkt = lastM
    it.imported = math.min(lastT, time()) -- (points sit at midday: never "newer than now")
    it.src = opts and opts.source or "import"
  end
  return #accept
end

-- A point from a guildmate's scan at time t. Skipped if we already have a point
-- within 10 minutes of it (our own scan, or another guildmate's of the same moment).
-- Returns true when it was added.
function H.RecordShared(realm, itemID, t, mkt, minPrice, qty, listings)
  local it = realm.items[itemID]
  if not it then
    it = { h = {} }
    realm.items[itemID] = it
  end
  local h = it.h
  replaceDaily(it, t)
  local n = #h
  -- (one that just sold out and is listed again is news, however soon)
  local back = n > 0 and h[n - STRIDE + 3] == 0 and h[n - STRIDE + 1] < t
  if not back then
    for i = n - STRIDE + 1, math.max(1, n - STRIDE * 8), -STRIDE do
      if h[i] and math.abs(h[i] - t) < 600 then return false end
    end
  end
  if n > 0 and h[n - STRIDE + 1] > t then
    -- older than what we have: slot it in by day
    return H.Merge(realm, itemID, { { t, mkt, qty } }, { scan = true }) > 0
  end
  if qty > 0 then mkt = confirmRise(it, mkt, t, h[n - 3]) end
  local sold = scanSales(t, qty, it.seen, it.qty or 0)
  h[n + 1], h[n + 2], h[n + 3], h[n + 4] = t, mkt, qty, sold
  appended(h)
  it.mkt, it.min, it.qty, it.cnt, it.seen = mkt, minPrice, qty, listings, t
  it.shared = true
  it.src = nil
  countAdd(it, itemID, t)
  return true
end

-- ---------------------------------------------------------------------------
-- Baselines, the way TradeSkillMaster does it:
--   Market     - a 14-day average of daily values, weighting the last 3 days more
--   Historical - the 60-day median of daily values (for rare items, which may only
--                show up a few days a month)
-- A "daily value" is the average market price of that day's scans. The latest scan
-- is left out, so a cheap listing being judged can't drag its own yardstick down (and
-- so is the price pack's latest point when that's the price: it's the same thing).
-- ---------------------------------------------------------------------------
-- The tables are reused from call to call (the deals search asks for thousands of
-- items in a row, and new ones made most of its garbage): the list returned is only
-- good until the next call, so every caller is done with it before calling again.
local dvPool, dvByDay, dvOrder, dvVals, dvKept = {}, {}, {}, {}, {}
local function clear(list) for i = #list, 1, -1 do list[i] = nil end end
local function dailyValues(it, now, days)
  local h = it.h
  if not h then return {} end
  local byDay, order, used = dvByDay, dvOrder, 0
  for d in pairs(byDay) do byDay[d] = nil end
  clear(order)
  -- newest first, stopping at the window's start: the history is in time order, so
  -- the 90 days before it needn't be read (the days come out newest first; no caller
  -- depends on their order)
  local span = days * DAY
  local bad = H.BadFlags(h)
  local seen, packT = it.seen, it.packT
  for i = #h - STRIDE + 1, 1, -STRIDE do
    local t, m = h[i], h[i + 1]
    if now - t > span then break end
    if m > 0 and t ~= seen and t ~= packT and bad:byte((i - 1) / STRIDE + 1) ~= 49 then
      local d = math.floor(t / DAY)
      local e = byDay[d]
      if not e then
        used = used + 1
        e = dvPool[used]
        if not e then e = {}; dvPool[used] = e end
        e.day, e.sum, e.n, e.low, e.value = d, 0, 0, m, nil
        byDay[d] = e
        order[#order + 1] = e
      end
      e.sum, e.n = e.sum + m, e.n + 1
      if m < e.low then e.low = m end
    end
  end
  -- (found newest first: put them back in time order)
  local n = #order
  for i = 1, math.floor(n / 2) do order[i], order[n + 1 - i] = order[n + 1 - i], order[i] end
  for _, e in ipairs(order) do e.value = e.sum / e.n end
  -- a day 4x above (or a quarter of) the item's median day is left out: a run of troll
  -- listings (a new item listed only at 400,000g for its first days) isn't its price
  if #order >= 3 then
    local vals = dvVals
    clear(vals)
    for i, e in ipairs(order) do vals[i] = e.value end
    table.sort(vals)
    local med = vals[math.floor((#vals + 1) / 2)]
    local kept = dvKept
    clear(kept)
    for _, e in ipairs(order) do
      if e.value <= med * 4 and e.value * 4 >= med then kept[#kept + 1] = e end
    end
    order = kept
  end
  return order
end

local function median(list)
  local n = #list
  if n == 0 then return nil end
  table.sort(list)
  local mid = math.floor((n + 1) / 2)
  if n % 2 == 1 then return list[mid] end
  return (list[mid] + list[mid + 1]) / 2
end

-- Market value (14 days, recent 3 days count triple). Needs at least 3 earlier
-- points spanning 12 hours; nil otherwise. (Called "fair value" on the Deals tab.)
---@param it AXT.Item
---@param now integer
---@return number? copper
-- Its price lately: the median of its daily prices over the last `days` (3 by default)
function H.RecentValue(it, now, days)
  if not it or not it.h then return nil end
  local list = dailyValues(it, now, days or 3)
  if #list == 0 then return nil end
  local v = {}
  for i, e in ipairs(list) do v[i] = e.value end
  table.sort(v)
  return v[math.floor((#v + 1) / 2)], #v -- (and how many days it's from)
end

-- AuctionX: the last `days` days (7 by default) at a glance: the average and the median of
-- the daily prices, the median of the newest 3 days and of the days before them, and how
-- many days there are. nil without any. (The latest scan isn't in it: see dailyValues.)
---@return { avg: number, median: number, recent: number, before: number?, days: integer }?
function H.Week(it, now, days)
  if not it or not it.h then return nil end
  local list = dailyValues(it, now, days or 7)
  local n = #list
  if n == 0 then return nil end
  local sum, all, recent, before = 0, {}, {}, {}
  for i, e in ipairs(list) do
    sum = sum + e.value
    all[i] = e.value
    local part = i > n - 3 and recent or before
    part[#part + 1] = e.value
  end
  return { avg = sum / n, median = median(all), recent = median(recent), before = median(before), days = n }
end

function H.FairValue(it, now)
  local h = it.h
  if not h then return nil end
  -- newest first, back to 14 days ago (the history is in time order)
  local first, last, points = nil, nil, 0
  local bad = H.BadFlags(h)
  local seen, packT = it.seen, it.packT
  for i = #h - STRIDE + 1, 1, -STRIDE do
    local t = h[i]
    if now - t > 14 * DAY then break end
    -- (troll prices don't count: dailyValues leaves them out, and two of them around
    -- one real price made a market value out of that one)
    if h[i + 1] > 0 and t ~= seen and t ~= packT and bad:byte((i - 1) / STRIDE + 1) ~= 49 then
      last = last or t
      first = t
      points = points + 1
    end
  end
  if points < 3 or (last - first) < 12 * 3600 then return nil end
  local today = math.floor(now / DAY)
  local sum, weight = 0, 0
  for _, e in ipairs(dailyValues(it, now, 14)) do
    local w = (today - e.day <= 2) and 3 or 1
    sum, weight = sum + e.value * w, weight + w
  end
  return weight > 0 and sum / weight or nil
end

-- Long-term picture for rare finds: the 60-day median of daily values, the item's
-- "cheapest typical" price (its 10th-percentile daily low: cheaper than 90% of its
-- days), how many separate days it was seen, and the 14-day market value for trend.
---@param it AXT.Item
---@param now integer
---@return AXT.LongTerm?
function H.LongTerm(it, now)
  local days = dailyValues(it, now, 60)
  if #days == 0 then return nil end
  local values, lows = {}, {}
  for _, e in ipairs(days) do
    values[#values + 1] = e.value
    lows[#lows + 1] = e.low
  end
  table.sort(lows)
  local idx = math.max(1, math.floor(#lows * 0.10 + 0.5))
  local n = #days -- (counted before FairValue reuses the list)
  return {
    historical = median(values),
    typicalLow = lows[idx],
    days = n,
    market = H.FairValue(it, now),
  }
end

-- Older releases appended morning scans after today's imported midday price.
-- Only rebuild a saved series if it actually has an inversion. Retain ambiguous
-- observations in timestamp order, discarding the drop across the inverted pair.
local function repairScanOrder(it)
  local h = it.h
  if not h then return end
  local bad
  for i = 1 + STRIDE, #h, STRIDE do
    if h[i] < h[i - STRIDE] then bad = true; break end
  end
  if not bad then return end
  local rows = {}
  for i = 1, #h, STRIDE do
    local t, nextT = h[i], h[i + STRIDE]
    local inverted = nextT and nextT < t
    local provisional = inverted and it.imported and it.imported <= t and
      math.floor(it.imported / DAY) == math.floor(t / DAY) and t % 900 == 0 and
      h[i + 3] == 0 and t ~= it.seen and math.floor(t / DAY) == math.floor(nextT / DAY)
    if not provisional then
      local sold = h[i + 3]
      if i > STRIDE and t < h[i - STRIDE] then sold = 0 end
      rows[#rows + 1] = {t, h[i + 1], h[i + 2], sold, i}
    end
  end
  table.sort(rows, function(a, b)
    if a[1] == b[1] then return a[5] < b[5] end
    return a[1] < b[1]
  end)
  local ordered = {}
  for _, row in ipairs(rows) do
    for k = 1, STRIDE do ordered[#ordered + 1] = row[k] end
  end
  it.h = ordered
end

FI:On("ADDON_LOADED", function(_, name)
  if name ~= ADDON or not FI.db or FI.db.repairedScanOrder then return end
  for _, realm in pairs(FI.db.realms or {}) do
    -- (one odd saved history must not stop the rest, or the addon's loading)
    for _, it in pairs(realm.items or {}) do pcall(repairScanOrder, it) end
  end
  FI.db.repairedScanOrder = true
end)

-- One-time repair (0.26.2): before, a day of Auctionator data newer than your last
-- scan replaced the scan's market price with Auctionator's lowest listing of that day.
-- Where a scan of yours from within 2 days of it is in the history, its price comes back.
function H.RepairImportedPrices(realm)
  local fixed = 0
  for _, it in pairs(realm.items) do
    if it.imported and it.seen and it.imported > it.seen and it.imported - it.seen < OWN_PRICE_WINS and not it.src then
      local h = it.h or {}
      for i = #h - STRIDE + 1, 1, -STRIDE do
        if h[i] == it.seen then
          if h[i + 1] and h[i + 1] > 0 and h[i + 1] ~= it.mkt then it.mkt = h[i + 1]; fixed = fixed + 1 end
          break
        end
      end
      it.imported = nil
    end
  end
  return fixed
end
FI:On("PLAYER_LOGIN", function()
  if not FI.db or FI.db.repairedImports then return end
  local ok, fixed = pcall(H.RepairImportedPrices, FI:Market("home"))
  FI.db.repairedImports = true
  if ok and fixed > 0 then
    FI:Print("Fixed %s prices that an Auctionator import had replaced with a single cheap listing.", FI.Number(fixed))
  end
end)
FI:On("PLAYER_LOGIN", function()
  if not FI.db then return end
  local ok, n = pcall(H.RepairAll, FI.db)
  if ok and n > 0 then
    FI:Print("Put the price history of %s items back in time order (some points had wrong dates).", FI.Number(n))
  end
end)

-- ---------------------------------------------------------------------------
-- Saved compactly
-- ---------------------------------------------------------------------------
-- Every item's history is saved as one string ("hs"): times as the gap from the one
-- before, the numbers joined by commas. Saved as tables, a season of scans was
-- millions of numbers: the game took most of a second to read them at every login,
-- held tens of MB for them, and wrote them all out again at every logout. A string
-- is read in a blink, and an item's history is only unpacked the first time
-- something looks at it (most items aren't looked at in a session); it's packed
-- again at logout.
-- (whole numbers in base 36, as AuctionXTerminal_Seed\Data.lua has them: "1216" is "xs". Anything
-- else, which shouldn't happen, is written in full after a "!".)
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
-- (AuctionX 3.23.0) every pair of base-36 digits, "00" to "zz", made once: a number is
-- written two digits per step instead of one string per digit (packing at logout)
local PAIR, ONE = {}, {}
for a = 0, 35 do
  ONE[a] = DIGITS:sub(a + 1, a + 1)
  for b = 0, 35 do PAIR[a * 36 + b] = ONE[a] .. DIGITS:sub(b + 1, b + 1) end
end
local function b36(v)
  if v ~= math.floor(v) or v >= 2^52 or v <= -2^52 then return "!" .. ("%.17g"):format(v) end
  if v >= 0 and v < 36 then return ONE[v] end
  local neg = v < 0
  if neg then v = -v end
  local out
  if v < 1296 then
    out = v < 36 and ONE[v] or PAIR[v]
  else
    local d = v % 1296
    out = PAIR[d]
    v = (v - d) / 1296
    while v >= 1296 do
      d = v % 1296
      out = PAIR[d] .. out
      v = (v - d) / 1296
    end
    out = (v < 36 and ONE[v] or PAIR[v]) .. out
  end
  return neg and ("-" .. out) or out
end
H.B36 = b36

function H.Pack(h)
  local out, prev = {}, nil
  for i = 1, #h, STRIDE do
    local v = h[i]
    out[i] = prev and b36(v - prev) or b36(v)
    prev = v
    for k = i + 1, i + STRIDE - 1 do
      local x = h[k]
      if x == nil then break end
      out[k] = b36(x)
    end
  end
  return table.concat(out, ",")
end

local function n36(tok)
  local c = tok:byte(1)
  if c == 33 then return tonumber(tok:sub(2)) or 0 end -- ("!")
  -- (the game's Lua reads "-1" in base 36 as a huge number: the sign is taken off first)
  if c == 45 then return -(tonumber(tok:sub(2), 36) or 0) end
  return tonumber(tok, 36) or 0
end

-- (AuctionX 3.23.0: one gmatch step per point, its 4 numbers at once, and the sign
-- and "!" checks only for a token that has one; this runs for every item the first
-- time it's looked at after login)
function H.Unpack(s)
  local out, i, prev = {}, 0, nil
  local tonumber = tonumber
  local plain = not s:find("[!%-]")
  if plain and select(2, s:gsub(",", ",")) % STRIDE == STRIDE - 1 then
    for a, b, c, d in s:gmatch("(%w+),(%w+),(%w+),(%w+)") do
      local t = tonumber(a, 36) or 0
      if prev then t = prev + t end
      prev = t
      out[i + 1], out[i + 2], out[i + 3], out[i + 4] = t, tonumber(b, 36) or 0, tonumber(c, 36) or 0, tonumber(d, 36) or 0
      i = i + STRIDE
    end
    return out
  end
  for tok in s:gmatch("[^,]+") do
    i = i + 1
    local v = n36(tok)
    if i % STRIDE == 1 then
      if prev then v = prev + v end
      prev = v
    end
    out[i] = v
  end
  return out
end

-- A history unpacked but not changed this session is saved as the very string it came
-- from (packing every item again made logging out slow). Everything that changes a
-- history in place says so (changed / appended, top of this file; H.Changed); its
-- length and newest point are checked too. (Up to 3.22 a weighted sum of every number,
-- worked out at each unpack and again at logout, did this: most of an unpack's time.)
local function sig(h)
  local n = #h
  return n, h[n - 3], h[n - 2]
end

local PACKED = { __index = function(it, k)
  if k ~= "h" then return nil end
  local s = rawget(it, "hs")
  local h = type(s) == "string" and H.Unpack(s) or {}
  rawset(it, "h", h)
  rawset(it, "hs", nil)
  if type(s) == "string" then
    local n, t, m = sig(h)
    unpacked[h] = { s = s, n = n, t = t, m = m }
  end
  return h
end }

-- First timestamp of an item's history without unpacking a packed "hs" string
function H.FirstTime(it)
  if type(it) ~= "table" then return nil end
  local h = rawget(it, "h")
  if type(h) == "table" then return h[1] end
  local s = rawget(it, "hs")
  if type(s) == "string" and s ~= "" then
    local comma = s:find(",", 1, true)
    local tok = comma and s:sub(1, comma - 1) or s
    if tok ~= "" then return n36(tok) end
  end
  return nil
end

function H.HasHistory(it)
  if type(it) ~= "table" then return false end
  local h = rawget(it, "h")
  if type(h) == "table" then return h[1] ~= nil end
  local s = rawget(it, "hs")
  return type(s) == "string" and s ~= ""
end

-- At login: items saved packed unpack themselves when first read
function H.WatchPacked()
  for _, realm in pairs(FI.db and FI.db.realms or {}) do
    for _, it in pairs(realm.items or {}) do
      if type(it) == "table" and rawget(it, "hs") ~= nil and rawget(it, "h") == nil then
        setmetatable(it, PACKED)
      end
    end
  end
end

-- At logout: every unpacked history goes back to a string (one never read is still one)
function H.PackAll()
  for _, realm in pairs(FI.db and FI.db.realms or {}) do
    for _, it in pairs(realm.items or {}) do
      if type(it) == "table" then
        local h = rawget(it, "h")
        if type(h) == "table" then
          local was = unpacked[h]
          local n, t, m = sig(h)
          it.hs = (was and was.n == n and was.t == t and was.m == m) and was.s or H.Pack(h)
          it.h = nil
        end
      end
    end
  end
end

-- (H.WatchPacked runs from Core's ADDON_LOADED, before anything reads a history)
-- Packing must be the last thing at logout: handlers run in the order they were added,
-- and Portfolio's (loaded after this file) values what you hold from these histories.
-- Run before it, the histories it read were unpacked again and saved that way, and those
-- of items new this session were gone when it valued them. Added at login, it comes
-- after every handler added while the files loaded (none adds one later).
local packAtLogout
FI:On("PLAYER_LOGIN", function()
  if packAtLogout then return end
  packAtLogout = true
  FI:On("PLAYER_LOGOUT", function() H.PackAll() end)
end)
