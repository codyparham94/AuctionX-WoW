-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: market resets. A thin market can be bought out and relisted
-- higher: buy every listing well under the item's usual price, relist at that price
-- (or just under the next listing left, if that's lower). Each full scan checks every
-- item against its full list of listings and keeps the ones that would pay; the Deals
-- tab's Resets view shows them with how long the units would take to sell back.
--
-- Saved in realm.resets = { t = scan time, list = { { itemID, units, cost (copper),
-- relist (each), top (dearest bought), wall (cheapest left, 0 if none), listed, usual price }, ... } }
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Resets
local RS = {}
FI.Resets = RS

RS.BUY_UNDER = 0.8      -- buy what's under 80% of the usual price (or the last 3 days', if lower)
RS.MIN_PROFIT = 10000   -- 1g, if every unit sold back
RS.KEEP = 300           -- the best this many are kept
RS.HORIZON = 7          -- days: the expected profit counts what sells back in this long

-- What a reset most likely makes in RS.HORIZON days, not if every unit sold: the units
-- that sell in that time (at its est. sales a day) at the relist price, minus the
-- deposits lost relisting the rest each day they don't sell (listings taken as lasting a
-- day). Units still unsold by then count at what they cost: no gain, no loss. nil when
-- there's no sales estimate to go on.
---@param dep number? deposit each, per listing
function RS.Expected(units, cost, relist, keep, soldPerDay, dep)
  if not soldPerDay or soldPerDay <= 0 or units <= 0 then return nil end
  local each = cost / units
  local sold = math.min(units, soldPerDay * RS.HORIZON)
  local lost = 0
  for day = 1, math.min(RS.HORIZON, math.ceil(units / soldPerDay)) do
    local left = units - soldPerDay * day
    if left > 0 then lost = lost + left * (dep or 0) end
  end
  return sold * (relist * keep - each) - lost
end

---One item, during a full scan. flat: its listings, cheapest first (unit price, count, ...)
function RS.Consider(job, itemID, flat)
  local realm = job.realm
  if FI.Suffix:Variants(realm, itemID) then return end -- prices mix every suffix
  local it = realm.items[itemID]
  if not it or not flat[1] then return end
  -- its usual price, or its last 3 days' if lower: on a falling market the 14-day
  -- price lags, and a crash would look like a bargain
  local fair = FI.History.FairValue(it, job.now)
  if not fair or fair <= 0 then return end
  local recent = FI.History.RecentValue(it, job.now, 3)
  if recent and recent < fair then fair = recent end
  local line = fair * RS.BUY_UNDER
  if flat[1] >= line then return end
  local units, cost, top, wall = 0, 0, 0, nil
  for i = 1, #flat, 2 do
    local p = flat[i]
    if p >= line then wall = p; break end
    units, cost, top = units + flat[i + 1], cost + p * flat[i + 1], p
  end
  -- relisted at the usual price, or just under what's left if that's cheaper
  local relist = wall and math.min(fair, wall - 1) or fair
  local cut = FI:CutRate(job.market)
  local profit = units * relist * (1 - cut) - cost
  if profit < RS.MIN_PROFIT then return end
  local listed = 0
  for i = 2, #flat, 2 do listed = listed + flat[i] end
  job.resets[#job.resets + 1] = { itemID, units, math.floor(cost + 0.5), math.floor(relist + 0.5), top, wall or 0, listed, math.floor(fair + 0.5) }
end

---At the end of a full scan: keep the best
function RS.Save(job)
  local list = job.resets or {}
  local keep = 1 - FI:CutRate(job.market)
  table.sort(list, function(a, b) return a[2] * a[4] * keep - a[3] > b[2] * b[4] * keep - b[3] end)
  for i = #list, RS.KEEP + 1, -1 do list[i] = nil end
  job.realm.resets = { t = job.now, list = list }
end

---The latest scan's resets as rows: { id, units, cost, relist, top, wall, listed,
---profit (expected in RS.HORIZON days), best (if every unit sells), deposit (each),
---soldPerDay, days (to sell the units back) }
function RS:Rows()
  local realm = FI:Realm()
  local r = realm and realm.resets
  if not r or not r.list then return {}, nil end
  local now = time()
  local keep = 1 - FI:CutRate()
  local rows = {}
  for _, e in ipairs(r.list) do
    local id, units, cost, relist = e[1], e[2], e[3], e[4]
    local it = FI:Item(id)
    -- only while these are still the listings: a newer scan of the item replaces them
    if it and (it.seen or 0) <= r.t then
      local st = FI.History.Stats(it, now)
      local spd = st and st.soldPerDay
      local dep = FI.Auctions:DepositEach(id)
      rows[#rows + 1] = {
        id = id, units = units, cost = cost, relist = relist, top = e[5], wall = e[6] > 0 and e[6] or nil, listed = e[7], fair = e[8] or relist,
        best = units * relist * keep - cost, deposit = dep,
        profit = RS.Expected(units, cost, relist, keep, spd, dep),
        soldPerDay = spd, days = spd and spd > 0 and units / spd or nil,
      }
    end
  end
  return rows, r.t
end
