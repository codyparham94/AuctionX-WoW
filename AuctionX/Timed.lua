-- Timed Trades tab: items that, day after day over the last week, are cheap at the
-- auction house's quiet hours (the morning) and dearer at its busy ones (the evening),
-- so you buy in the morning and post the same evening. Read-only like every tab: a row
-- click opens the item's chart, a tick puts the suggested day's buy in the Cart, a
-- right-click watches it in the terminal.
--
-- Hourly prices come from the shared price database (AuctionX_History.timed, written by
-- axparse.py: one market price per item per hour from the Blizzard API snapshots and
-- in-game full scans); without it, from the terminal's own full scans (it keeps every
-- scan for 2 days). Times are the game client's local time.
local _, AX = ...
local U, K = AX.UI, AX.PanelKit
local M, N, Name, ROW = K.M, K.N, K.Name, K.ROW
local DAY, HOUR = 86400, 3600
local DASH = "|cff555555-|r"

local T = {}
AX.Timed = T
T.DAYS = 7 -- look-back
T.WIN = 4 -- hours in each window
T.BUY, T.SELL = 7, 19 -- default windows (local start hour): 7-11 AM and 7-11 PM
T.MIN_COVER = 16 -- hours of the day with a listing count before the windows come from data
T.MIN_APART = 6 -- the two windows start at least this many hours apart
T.MIN_SWING = 1.03 -- busiest window's listings over the quietest's, or the defaults stay
T.MIN_DAYS = 2 -- days that saw both windows
T.MIN_HELD = 0.6 -- share of those days the pattern held
T.MIN_RISE = 0.10 -- a day holds when its evening price is 10%+ over its morning one and it pays
T.MIN_QTY = 5 -- units listed in the buy window on average
T.TERMINAL_SPAN = 2 * DAY -- the terminal's history has every scan this far back only
T.BUY_SHARE, T.SOLD_SHARE = 0.5, 0.3 -- suggested buy a day: of what's listed in the morning, of daily sales
T.BLIND_SHARE, T.BLIND_MAX = 0.25, 20 -- ... and when daily sales aren't known
T.REUSE = 300 -- seconds a result is kept while its data hasn't changed
local AH_CUT = 0.95

local function median(list)
  if #list == 0 then
    return nil
  end
  table.sort(list)
  local n = #list
  if n % 2 == 1 then
    return list[(n + 1) / 2]
  end
  return (list[n / 2] + list[n / 2 + 1]) / 2
end

-- Seconds to add to a UTC time for the client's local time (taken once per run).
function T.Offset(now)
  local u = date("!*t", now)
  u.isdst = false
  local off = now - time(u) + (date("*t", now).isdst and HOUR or 0)
  return math.floor(off / 900 + 0.5) * 900 -- time zones are whole quarter hours
end

-- "7-11 AM", "10 PM-2 AM"
local function hr(h)
  h = h % 24
  return (h % 12 == 0 and 12 or h % 12), h < 12 and "AM" or "PM"
end
function T.WindowText(start, len)
  len = len or T.WIN
  local a, am = hr(start)
  local b, bm = hr(start + len)
  if am == bm then
    return ("%d-%d %s"):format(a, b, am)
  end
  return ("%d %s-%d %s"):format(a, am, b, bm)
end

-- The quietest and busiest WIN-hour blocks of the day by listings, from
-- auctions = { [UTC hour index] = listings }. Returns buy, sell (local start
-- hours) and true when they came from the data, else the defaults.
function T.Windows(auctions, off)
  local sum, n, covered = {}, {}, 0
  for hour, a in pairs(auctions or {}) do
    local h = math.floor((hour * HOUR + off) / HOUR) % 24
    if not n[h] then
      covered = covered + 1
    end
    sum[h], n[h] = (sum[h] or 0) + a, (n[h] or 0) + 1
  end
  if covered < T.MIN_COVER then
    return T.BUY, T.SELL, false
  end
  local lo, hi, loAt, hiAt
  for s = 0, 23 do
    local total, ok = 0, true
    for k = 0, T.WIN - 1 do
      local h = (s + k) % 24
      if not n[h] then
        ok = false
        break
      end
      total = total + sum[h] / n[h]
    end
    if ok then
      if not lo or total < lo then
        lo, loAt = total, s
      end
      if not hi or total > hi then
        hi, hiAt = total, s
      end
    end
  end
  if not lo or hi < lo * T.MIN_SWING then
    return T.BUY, T.SELL, false
  end
  local apart = math.abs(hiAt - loAt)
  if math.min(apart, 24 - apart) < T.MIN_APART then
    return T.BUY, T.SELL, false
  end
  return loAt, hiAt, true
end

-- The outlier filter the charts use (terminal History.Bad: troll prices and points 3x off
-- their neighbours); pts sorted by time. Returns the points to keep.
local function clean(pts)
  local H = AX.Terminal and AX.Terminal.History
  if not (H and H.Bad) or #pts < 4 then
    return pts
  end
  local h = {}
  for i, p in ipairs(pts) do
    local j = (i - 1) * 4
    h[j + 1], h[j + 2], h[j + 3], h[j + 4] = p[1], p[2], p[3] or 0, 0
  end
  local out = {}
  for i, p in ipairs(pts) do
    if not H.Bad(h, (i - 1) * 4 + 1) then
      out[#out + 1] = p
    end
  end
  return out
end

-- One item: pts = { {t, price, qty}, ... } oldest first. Per trading day (starting at the
-- buy window), the median price in the buy window and in the sell window.
function T.Item(pts, buy, sell, off, now)
  local sellOff = (sell - buy) % 24
  local first = now - T.DAYS * DAY
  local days = {}
  for _, p in ipairs(clean(pts)) do
    local t = p[1]
    if t >= first and p[2] > 0 then
      local loc = t + off - buy * HOUR
      local d = math.floor(loc / DAY)
      local o = math.floor((loc % DAY) / HOUR)
      local slot = o < T.WIN and "b" or (o >= sellOff and o < sellOff + T.WIN) and "s" or nil
      if slot then
        local e = days[d] or { b = {}, s = {}, q = {} }
        days[d] = e
        table.insert(e[slot], p[2])
        if slot == "b" then
          table.insert(e.q, p[3] or 0)
        end
      end
    end
  end
  local r = { buys = {}, sells = {}, qty = {}, days = 0, held = 0, list = {} }
  for d, e in pairs(days) do
    if #e.b > 0 and #e.s > 0 then
      local b, s = median(e.b), median(e.s)
      r.days = r.days + 1
      r.buys[#r.buys + 1], r.sells[#r.sells + 1] = b, s
      r.list[#r.list + 1] = { d = d, b = b, s = s }
      local q = 0
      for _, v in ipairs(e.q) do
        q = q + v
      end
      r.qty[#r.qty + 1] = q / #e.q
    end
  end
  table.sort(r.list, function(a, b)
    return a.d < b.d
  end)
  return r
end

-- What posting costs per unit sold: the deposits lost on relists. The deposit itself comes
-- back with the sale (as in AX.PriceRecipe); counting it as a cost too hid cheap items
-- with a high vendor price.
local function deposit(id)
  local v = AX.SellPrice(id) or 0
  return AX.LostDeposits(v * AX.DepositRate(), AX.TSM("dbregionsalerate", id))
end

-- Rows for the page from data = { auctions = {[hour] = n} or nil, items = {[id] = pts} }.
function T.Analyze(data, now)
  now = now or time()
  local off = T.Offset(now)
  local buy, sell, auto = T.Windows(data.auctions, off)
  local rows, seen, results = {}, {}, {}
  for id, pts in pairs(data.items) do
    local r = T.Item(pts, buy, sell, off, now)
    results[id] = r
    for _, e in ipairs(r.list) do
      seen[e.d] = true
    end
  end
  local n = 0
  for _ in pairs(seen) do
    n = n + 1
  end
  -- While the data is younger than MIN_DAYS (the hourly prices only started recently),
  -- ask for every day there is, so the page shows early picks instead of nothing.
  local need = math.max(1, math.min(T.MIN_DAYS, n))
  for id, r in pairs(results) do
    if r.days >= need then
      local dep = deposit(id)
      for _, e in ipairs(r.list) do
        e.ok = e.s >= e.b * (1 + T.MIN_RISE) and e.s * AH_CUT - e.b - dep > 0
        r.held = r.held + (e.ok and 1 or 0)
      end
      local b, s, q = median(r.buys), median(r.sells), median(r.qty)
      local profit = s * AH_CUT - b - dep
      if r.held >= need and r.held >= r.days * T.MIN_HELD and profit > 0 and q >= T.MIN_QTY then
        local sold = AX.GonePerDay(id)
        local per
        if sold and sold > 0 then
          per = math.min(q * T.BUY_SHARE, sold * T.SOLD_SHARE)
        else
          per = math.min(q * T.BLIND_SHARE, T.BLIND_MAX)
        end
        per = math.max(1, math.floor(per))
        local tiers = AX.Current(id)
        rows[#rows + 1] = {
          id = id,
          name = AX.ItemName(id),
          buy = b,
          sell = s,
          profit = profit,
          rise = s / b - 1,
          held = r.held / r.days,
          heldN = r.held,
          days = r.days,
          listed = q,
          sold = sold,
          perDay = per,
          cartQty = per,
          est = profit * per,
          now = tiers[1] and tiers[1][1],
          list = r.list,
          dep = dep,
        }
      end
    end
  end
  table.sort(rows, function(a, b)
    return a.est > b.est
  end)
  return rows, { buy = buy, sell = sell, auto = auto, days = n, need = need }
end

-- The shared database's hourly prices for this house, decoded once per History.lua.
local decoded
local function FromHistory()
  local h = _G.AuctionX_History
  local td = h and h.timed and h.timed[AX.HouseKey()]
  if not td then
    return nil
  end
  if decoded and decoded.t == h.t then
    return decoded.data
  end
  local auctions, items = {}, {}
  local hour = td.s
  for v in ((td.a or "") .. ","):gmatch("([^,]*),") do
    if v ~= "" then
      auctions[hour] = tonumber(v, 36)
    end
    hour = hour + 1
  end
  for id, s in pairs(td.i or {}) do
    local pts, at = {}, td.s
    for gap, p, q in s:gmatch("(%w+),(%w+),(%w+)") do
      at = at + tonumber(gap, 36)
      pts[#pts + 1] = { at * HOUR + HOUR / 2, tonumber(p, 36), tonumber(q, 36) }
    end
    items[tonumber(id)] = pts
  end
  decoded = { t = h.t, data = { auctions = auctions, items = items, source = "db" } }
  return decoded.data
end

-- Without the database: the terminal's own scans of the last 2 days (every scan kept).
local function FromTerminal(now)
  local FI = AX.Terminal
  local realm = FI and FI.db and FI.Market and FI:Market("home")
  local items = {}
  for id, it in pairs(realm and realm.items or {}) do
    local h = it.h
    if h and (it.qty or 0) >= T.MIN_QTY then
      local pts = {}
      for i = 1, #h, 4 do
        if now - h[i] <= T.TERMINAL_SPAN and h[i + 1] > 0 then
          pts[#pts + 1] = { h[i], h[i + 1], h[i + 2] }
        end
      end
      if #pts >= 4 then
        items[id] = pts
      end
    end
  end
  return { items = items, source = "scans" }
end

local result
function T.Rows(now)
  now = now or time()
  local data = FromHistory()
  local key = data and ("db" .. _G.AuctionX_History.t) or "scans"
  if result and result.key == key and now - result.at < T.REUSE then
    return result.rows, result.info
  end
  data = data or FromTerminal(now)
  local rows, info = T.Analyze(data, now)
  info.source = data.source
  result = { key = key, at = now, rows = rows, info = info }
  return rows, info
end
function T.Reset()
  result, decoded = nil, nil
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local COLS = {
  { "Item", 196, "LEFT", "name" },
  { "Now", 76, nil, "now" },
  { "Buy at", 76, nil, "buy" },
  { "Sell at", 76, nil, "sell" },
  { "Rise", 50, nil, "rise" },
  { "Profit/u", 76, nil, "profit" },
  { "Held", 50, nil, "held" },
  { "Listed AM", 66, nil, "listed" },
  { "Sold/d", 54, nil, "sold" },
  { "Buy/d", 50, nil, "perDay" },
  { "Est./day", 86, nil, "est" },
}

local function watched(id)
  local FI = AX.Terminal
  return FI and FI.Alerts and FI.db and FI.Alerts:IsWatched(id)
end

local function Tip(e)
  local FI = AX.Terminal
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(("Timed trade: buy %s, sell %s"):format(T.WindowText(T.info.buy), T.WindowText(T.info.sell)), 1, 0.82, 0)
  for _, d in ipairs(e.list or {}) do
    local when = date("%a %b %d", d.d * DAY + T.info.buy * HOUR - (T.info.off or 0))
    GameTooltip:AddDoubleLine(
      when,
      ("%s  ->  %s"):format(M(d.b), M(d.s)),
      0.8,
      0.8,
      0.8,
      d.ok and 0.4 or 0.6,
      d.ok and 1 or 0.6,
      d.ok and 0.4 or 0.6
    )
  end
  GameTooltip:AddLine(("Deposits lost on relists: %s a unit (the deposit comes back on a sale)."):format(M(e.dep)), 0.6, 0.6, 0.6, true)
  if FI and FI.Alerts then
    GameTooltip:AddLine(
      watched(e.id) and "Right click: stop watching." or "Right click: watch it (price alerts, Chart watchlist).",
      0.6,
      0.6,
      0.6,
      true
    )
  end
end

local function Create(parent, top)
  local p = K.Panel(parent)
  p.title = K.Title(p, top - 4, "")
  local n = U.Fit(21, ROW)
  p.tbl = K.Table(p, top - 26, COLS, n)
  p.tbl.pick = "timed"
  p.tbl.s.sort, p.tbl.s.dir = "off", -1
  p.tbl.tip = Tip
  p.tbl.click = function(e, button)
    local FI = AX.Terminal
    if button == "RightButton" and FI and FI.Alerts and FI.db then
      if watched(e.id) then
        FI.Alerts:Unwatch(e.id)
      else
        FI.Alerts:Watch(e.id)
      end
      return true
    end
  end
  K.Scrolls(p, p.tbl)
  p.foot = K.Foot(p, top - 26 - 22 - n * ROW - 8, "")
  return p
end

local function Refresh(p)
  local rows, info = AX.Timed.Rows()
  info.off = T.Offset(time())
  T.info = info
  local how = info.auto and "quietest and busiest hours by listings" or "default hours (not enough listing counts yet)"
  p.title:SetText(
    ("Timed Trades  |cff999999buy %s, sell %s your time (%s): %d items|r"):format(
      T.WindowText(info.buy),
      T.WindowText(info.sell),
      how,
      #rows
    )
  )
  local src = info.source == "db" and "hourly prices from the shared price database"
    or "your in-game scans of the last 2 days (the shared price database gives a full week)"
  local status = ("%d of %d days had both windows (%s)."):format(info.days, T.DAYS, src)
  if info.days > 0 and info.need < T.MIN_DAYS then
    status = status
      .. (" |cffffd100Early picks:|r only %d day of data so far, so one good day is enough; from %d days on, an item needs %d+."):format(
        info.days,
        T.MIN_DAYS,
        T.MIN_DAYS
      )
  elseif #rows == 0 then
    status = status .. (" An item shows once its pattern held on %d+ days."):format(T.MIN_DAYS)
  end
  p.foot:SetText(
    status
      .. " Buy at / Sell at: typical prices in each window; Profit/u after the 5% cut and deposits lost on relists; "
      .. "Held: days the evening price beat the morning one by 10%+ and paid. Tick rows, then Add to cart."
  )
  K.Fill(p.tbl, rows, function(e)
    local nowC = e.now and (e.now <= e.buy and "|cff66ff66" or "|cffffffff") .. M(e.now) .. "|r" or DASH
    return {
      (watched(e.id) and "|cffffd100*|r " or "") .. Name(e),
      nowC,
      M(e.buy),
      M(e.sell),
      ("+%d%%"):format(e.rise * 100 + 0.5),
      "|cff66ff66" .. M(e.profit) .. "|r",
      ("%d/%d"):format(e.heldN, e.days),
      N(e.listed),
      e.sold and N(e.sold) or DASH,
      N(e.perDay),
      "|cff66ff66" .. M(e.est) .. "|r",
    }
  end)
end

AX.PANELS[#AX.PANELS + 1] = { key = "timed", label = "Timed Trades", create = Create, refresh = Refresh }
