-- AuctionX core: saved data, ladders, history pruning, the import plan.
-- Buying (Cart.lua) and posting (Post.lua) happen only one step per click; nothing runs on its own.
local ADDON, AX = ...

local DAY = 86400
AX.KEEP = 30 * DAY -- history kept at all
AX.RECENT = DAY -- every scan younger than this is kept as is
AX.DETAIL = 3 * DAY -- full ladders kept this long, then reduced to a daily summary
AX.BUCKET = 6 * 3600 -- between RECENT and DETAIL: one full scan per bucket
AX.MAX_DETAILED_FULL = 40 -- hard cap on full scans with complete ladders, per house

-- Events: several modules may listen to one event.
local frame = CreateFrame("Frame")
local handlers = {}
function AX.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    pcall(frame.RegisterEvent, frame, event) -- an event this client lacks is skipped, not an error
  end
  table.insert(handlers[event], fn)
end
frame:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event]) do
    fn(...)
  end
end)

function AX.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffAuctionX|r: " .. msg)
end

-- Plain-text money, e.g. 1g 02s 05c / 1s 19c / 40c; a loss gets a leading "-".
-- (floor/% on a negative amount gave nonsense: -1s 50c read "98s 50c".)
function AX.Money(c)
  if not c then
    return "?"
  end
  c = math.floor(c + 0.5)
  local sign = c < 0 and "-" or ""
  c = math.abs(c)
  local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  if g > 0 then
    return ("%s%dg %02ds %02dc"):format(sign, g, s, cc)
  end
  if s > 0 then
    return ("%s%ds %02dc"):format(sign, s, cc)
  end
  return sign .. cc .. "c"
end

function AX.Ago(t)
  local d = time() - (t or 0)
  if d < 90 then
    return "just now"
  end
  if d < 5400 then
    return math.floor(d / 60) .. "m ago"
  end
  if d < 2 * DAY then
    return math.floor(d / 3600) .. "h ago"
  end
  return math.floor(d / DAY) .. "d ago"
end

---------------------------------------------------------------------------
-- Ladders. A ladder is a string "unit:qty[:own],unit:qty,..." sorted by unit
-- price ascending (copper per item). own = units of that tier that are the
-- player's, only written when known and > 0. A summary (old scans) is
-- "S<min>:<qty>:<median>:<tiers>".
---------------------------------------------------------------------------
function AX.Encode(tiers, own)
  local prices = {}
  for p in pairs(tiers) do
    prices[#prices + 1] = p
  end
  table.sort(prices)
  local parts = {}
  for i, p in ipairs(prices) do
    local o = own and own[p]
    parts[i] = (o and o > 0) and (p .. ":" .. tiers[p] .. ":" .. o) or (p .. ":" .. tiers[p])
  end
  return table.concat(parts, ",")
end

-- Returns array of { price, qty, own } (empty for a summary).
function AX.Decode(s)
  local out = {}
  if not s or s:sub(1, 1) == "S" then
    return out
  end
  for tier in s:gmatch("[^,]+") do
    local p, q, o = tier:match("^(%d+):(%d+):?(%d*)$")
    if p then
      out[#out + 1] = { tonumber(p), tonumber(q), tonumber(o) or 0 }
    end
  end
  return out
end

-- The shared price history: the AuctionX_History addon axparse.py writes on PCs that run the
-- sync (both PCs' scans), else the AuctionX Data pack (AuctionX_Data, a 30-day export of that
-- database that players get from CurseForge). The pack is LoadOnDemand, so it's only loaded
-- (once, on first use) when there is no AuctionX_History. nil when neither is installed.
-- Both have the same format; your own scans still come first wherever they're read with it.
AX.packTried = false -- LoadAddOn("AuctionX_Data") is tried once
function AX.HistoryData()
  local h = _G.AuctionX_History
  if h then
    return h
  end
  if _G.AuctionX_Data == nil and not AX.packTried then
    AX.packTried = true
    local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
    if load then
      pcall(load, "AuctionX_Data")
    end
  end
  return _G.AuctionX_Data
end

-- History from the shared price database (both PCs), written by axparse.py into the
-- AuctionX_History addon: per item "dt,min,qty,median;..." in base 36, dt = seconds
-- since the previous point. Decoded on first use: { { t, min, qty, median }, ... }.
local histCache = {}
function AX.HistoryPoints(id)
  local h = AX.HistoryData()
  local house = h and h.houses and h.houses[AX.HouseKey()]
  local s = house and house[id]
  if not s then
    return nil
  end
  local key = h.t .. ":" .. id
  if histCache[id] and histCache[id].key == key then
    return histCache[id].pts
  end
  local pts, t = {}, 0
  for dt, mn, q, md in s:gmatch("(%w+),(%w+),(%w+),(%w+)") do
    t = t + tonumber(dt, 36)
    pts[#pts + 1] = { t, tonumber(mn, 36), tonumber(q, 36), tonumber(md, 36) }
  end
  histCache[id] = { key = key, pts = pts }
  return pts
end

-- AuctionX_History.sold (axparse sold_lua): units bought per UTC hour, counted
-- from auction ids between Blizzard API snapshots. s = first hour, c = one
-- character per hour from s (0 no data, 1 counted, 2 estimated from tier drops,
-- expiries included), i[id] = "hourGap,units;..." base 36. Cancelled auctions
-- look like sales there too. Your own sales are in it like anyone's.
local soldBy, soldCov, soldKey = {}, nil, nil
local function SoldWindows(house, now)
  local d = date("*t", now)
  local mid = time({ year = d.year, month = d.month, day = d.day, hour = 0 })
  local nowH = math.floor(now / 3600)
  local w = {
    y = { math.floor((mid - 86400) / 3600), math.floor(mid / 3600) }, -- yesterday, local time
    t = { math.floor(mid / 3600), nowH + 1 }, -- today so far, local time
    d = { nowH - 23, nowH + 1 }, -- last 24 hours
    w = { nowH - 24 * 7 + 1, nowH + 1 }, -- last 7 days
  }
  for _, win in pairs(w) do
    local hours, est = 0, false
    for hr = math.max(win[1], house.s), win[2] - 1 do
      local c = house.c:sub(hr - house.s + 1, hr - house.s + 1)
      if c == "1" or c == "2" then
        hours = hours + 1
        est = est or c == "2"
      end
    end
    win.hours, win.est = hours, est
  end
  return w
end

-- Units of `id` bought on the auction house: { yesterday, yHours (hours of
-- yesterday with data, of 24), yEst (some estimated), today (since local midnight),
-- tHours (hours of today with data), tElapsed (hours of today so far), tEst, day (last 24 h), dHours,
-- perDay (over the last 7 days' hours with data; nil under 12 h) }, or nil
-- without sales data for this realm (no shared history, or an old one).
function AX.Sold(id, now)
  local h = AX.HistoryData()
  local house = h and h.sold and h.sold[AX.HouseKey()]
  if not (house and house.s and house.c) then
    return nil
  end
  now = now or time()
  local key = h.t .. ":" .. math.floor(now / 3600)
  if soldKey ~= key then
    soldBy, soldCov, soldKey = {}, SoldWindows(house, now), key
  end
  local by = soldBy[id]
  if not by then
    by = {}
    local hr = house.s
    for dh, n in ((house.i and house.i[id]) or ""):gmatch("(%w+),(%w+)") do
      hr = hr + tonumber(dh, 36)
      by[#by + 1] = { hr, tonumber(n, 36) }
    end
    soldBy[id] = by
  end
  local w = soldCov
  local sum = { y = 0, t = 0, d = 0, w = 0 }
  for _, e in ipairs(by) do
    for k, win in pairs(w) do
      if e[1] >= win[1] and e[1] < win[2] then
        sum[k] = sum[k] + e[2]
      end
    end
  end
  return {
    yesterday = sum.y,
    yHours = w.y.hours,
    yEst = w.y.est,
    today = sum.t,
    tHours = w.t.hours,
    tElapsed = w.t[2] - w.t[1],
    tEst = w.t.est,
    day = sum.d,
    dHours = w.d.hours,
    perDay = w.w.hours >= 12 and sum.w / w.w.hours * 24 or nil,
  }
end

-- What the Crafts table shows as "Sold yday": (units, exact). Exact = all of
-- yesterday counted from auction ids (20+ of 24 hours). Otherwise an estimate:
-- yesterday scaled up from the hours we have (6+), else the per-day rate.
function AX.SoldYesterday(id)
  local st = AX.Sold(id)
  if st and st.yHours >= 20 and not st.yEst then
    -- a missing hour or two (a skipped snapshot) is scaled in, not counted as no sales
    return st.yesterday * 24 / math.min(24, st.yHours), true
  end
  if st and st.yHours >= 6 then
    return st.yesterday * 24 / st.yHours, false
  end
  return AX.GonePerDay and AX.GonePerDay(id), false
end

-- The Chart page's "Sold Today": units bought since local midnight, (units, exact).
-- Exact = every hour so far counted from auction ids (one missing hour allowed, not
-- scaled). Otherwise the hours we have scaled to the hours so far, or nil without any.
function AX.SoldToday(id, now)
  local st = AX.Sold(id, now)
  if not (st and st.tHours and st.tHours > 0) then
    return nil
  end
  if not st.tEst and st.tHours >= st.tElapsed - 1 then
    return st.today, true
  end
  return st.today * st.tElapsed / st.tHours, false
end

-- min, total qty, unit-weighted median, tier count for a ladder or summary.
function AX.Stats(s)
  if not s or s == "" then
    return nil
  end
  if s:sub(1, 1) == "S" then
    local mn, q, md, n = s:match("^S(%d+):(%d+):(%d+):(%d+)")
    return tonumber(mn), tonumber(q), tonumber(md), tonumber(n)
  end
  local tiers = AX.Decode(s)
  if #tiers == 0 then
    return nil
  end
  local total = 0
  for _, t in ipairs(tiers) do
    total = total + t[2]
  end
  local half, run, median = total / 2, 0, tiers[#tiers][1]
  for _, t in ipairs(tiers) do
    run = run + t[2]
    if run >= half then
      median = t[1]
      break
    end
  end
  return tiers[1][1], total, median, #tiers
end

function AX.Summarize(s)
  local mn, q, md, n = AX.Stats(s)
  if not mn then
    return nil
  end
  -- %.0f, not %d: WoW's %d overflows past 2^31 copper and prices can reach 9,999,999g
  return ("S%.0f:%.0f:%.0f:%.0f"):format(mn, q, md, n)
end

-- What to post at, from a ladder: undercut the lowest tier by 1c, but skip a
-- tiny lowest tier (<= 3 units, not the whole board) sitting >20% below the
-- next one: that is a mistake or about to be bought, not the market.
function AX.PostPrice(s)
  local tiers = AX.Decode(s)
  if #tiers == 0 then
    local mn = AX.Stats(s)
    return mn and math.max(1, mn - 1)
  end
  local skipped = 0
  for i = 1, #tiers - 1 do
    skipped = skipped + tiers[i][2]
    if skipped > 3 then
      break
    end
    if tiers[i + 1][1] > tiers[i][1] * 1.2 then
      return math.max(1, tiers[i + 1][1] - 1)
    end
  end
  return math.max(1, tiers[1][1] - 1)
end

-- Units and total cost to buy everything at or below maxUnit, and the next ask after that.
function AX.BuyUpTo(s, maxUnit)
  local qty, cost = 0, 0
  for _, t in ipairs(AX.Decode(s)) do
    if t[1] > maxUnit then
      return qty, cost, t[1]
    end
    local n = t[2] - (t[3] or 0) -- your own listings can't be bought
    qty, cost = qty + n, cost + t[1] * n
  end
  return qty, cost, nil
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
-- The auction house of the character: faction plus, on Forever, the rule set
-- (game mode record), which is what separates the markets. Same key as AuctionMaster.
function AX.HouseKey()
  local faction = UnitFactionGroup("player") or "Neutral"
  local mode = C_GameRules and C_GameRules.GetCurrentGameModeRecordID and C_GameRules.GetCurrentGameModeRecordID()
  if mode and mode ~= 0 then
    return faction .. "-" .. mode
  end
  return faction .. "-" .. (GetRealmName() or "?")
end

function AX.House()
  local key = AX.HouseKey()
  local h = AX.db.houses[key]
  if not h then
    h = { scans = {} }
    AX.db.houses[key] = h
  end
  return h, key
end

-- Characters are keyed by name: this client's realm name comes back empty at
-- times, which split one character into "Name-" and "Name-Realm" entries.
-- ponytail: assumes one realm per game mode (true on WoW Forever); key by realm again if that changes.
function AX.CharKey()
  return UnitName("player") or "?"
end

-- Fold "Name-Realm" / "Name-" entries into one per name; newer data wins field by field.
function AX.MergeChars(chars)
  local groups = {}
  for key, c in pairs(chars) do
    local name = key:match("^(.-)%-") or key
    groups[name] = groups[name] or {}
    table.insert(groups[name], c)
    if key ~= name then
      chars[key] = nil
    end
  end
  for name, list in pairs(groups) do
    if #list > 1 or not chars[name] then
      table.sort(list, function(a, b)
        return (a.t or 0) < (b.t or 0)
      end)
      local merged = {}
      for _, c in ipairs(list) do
        for k, v in pairs(c) do
          merged[k] = v
        end
      end
      chars[name] = merged
    end
  end
end

function AX.Char()
  local key = AX.CharKey()
  local c = AX.db.chars[key]
  if not c then
    c = {}
    AX.db.chars[key] = c
  end
  return c
end

function AX.NoteItem(id, name, quality)
  if not id then
    return
  end
  local it = AX.db.items[id]
  if not it then
    it = {}
    AX.db.items[id] = it
  end
  if name and name ~= "" then
    it.n = name
  end
  if quality then
    it.q = quality
  end
end

-- Vendor sell price (copper), which the auction deposit is based on. Cached in
-- the item table (v) so the parser has it too.
function AX.SellPrice(id)
  local it = AX.db.items[id]
  if it and it.v then
    return it.v
  end
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local v = info and select(11, info(id))
  if v then
    AX.NoteItem(id)
    AX.db.items[id].v = v
  end
  return v
end

function AX.ItemName(id)
  local it = AX.db.items[id]
  if it and it.n then
    return it.n
  end
  local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
  if name then
    AX.NoteItem(id, name)
  end
  return name or ("item " .. id)
end

-- Latest ladder per item for the current house: id -> { t, s }. gone = true (s "") when the
-- newest look found none listed: a complete search, or a full scan without the item.
AX.latest = {}
local GONE_KEEP = 2 * 3600 -- a search's "none listed" is saved this long (house.gone)
-- a full scan with under this share of the last one's items was cut off: nothing is "gone"
local WHOLE_SCAN = 0.5

local function Gone(id, t)
  local l = AX.latest[id]
  if not l or l.t <= t then
    AX.latest[id] = { t = t, s = "", gone = true }
  end
end

local function Count(items)
  local n = 0
  for _ in pairs(items) do
    n = n + 1
  end
  return n
end

-- items not in the newest full scan aren't listed any more. before: how many the full scan
-- before it had
local function GoneSince(scan, before)
  if before and Count(scan.items) < before * WHOLE_SCAN then
    return
  end
  for id, l in pairs(AX.latest) do
    if not scan.items[id] and l.t < scan.t then
      Gone(id, scan.t)
    end
  end
end

-- A complete search found nobody listing id. The scans keep what was seen before; this is
-- saved beside them so a /reload doesn't bring the old listings back.
function AX.SoldOut(id, now)
  now = now or time()
  Gone(id, now)
  local house = AX.House()
  house.gone = house.gone or {}
  house.gone[id] = now
end
-- Page data cache: a page's rows are worked out again only when prices or bags changed
-- (AX.DataChanged: a scan stored, latest rebuilt, bags updated) or CACHE_TTL seconds
-- passed, so switching pages and the window's redraws don't redo the sums.
-- ponytail: other inputs (quest log, settings) show within CACHE_TTL; call
-- AX.DataChanged where one must show at once.
local CACHE_TTL = 15
local cache, dataVersion = {}, 0
function AX.DataChanged()
  dataVersion = dataVersion + 1
end
local function pack(...)
  return { n = select("#", ...), ... }
end
-- fn(...)'s results for this key, from the cache while still current
function AX.Cached(key, fn, ...)
  local c = cache[key]
  if not (c and c.v == dataVersion and GetTime() - c.t < CACHE_TTL) then
    c = { v = dataVersion, t = GetTime(), r = pack(fn(...)) }
    cache[key] = c
  end
  return unpack(c.r, 1, c.r.n)
end
AX.On("BAG_UPDATE_DELAYED", AX.DataChanged)

function AX.RebuildLatest()
  AX.DataChanged()
  wipe(AX.latest)
  local house = AX.House()
  table.sort(house.scans, function(a, b)
    return a.t < b.t
  end)
  local full, before
  for _, scan in ipairs(house.scans) do
    for id, s in pairs(scan.items) do
      AX.latest[id] = { t = scan.t, s = s }
    end
    if scan.kind == "full" then
      full, before = scan, full
    end
  end
  if full then
    GoneSince(full, before and Count(before.items))
  end
  local now = time()
  for id, t in pairs(house.gone or {}) do
    if now - t > GONE_KEEP then
      house.gone[id] = nil
    else
      Gone(id, t)
    end
  end
end

-- Adds a finished scan record { t, kind, items = { [id] = ladder } }.
function AX.StoreScan(rec)
  AX.DataChanged()
  local house = AX.House()
  local before
  for _, scan in ipairs(house.scans) do
    if scan.kind == "full" and scan.t < rec.t and (not before or scan.t > before.t) then
      before = scan
    end
  end
  table.insert(house.scans, rec)
  for id, s in pairs(rec.items) do
    AX.latest[id] = { t = rec.t, s = s }
    if house.gone then
      house.gone[id] = nil
    end
  end
  if rec.kind == "full" then
    GoneSince(rec, before and Count(before.items))
  end
  AX.Prune()
  if AX.PricesChanged then
    AX.PricesChanged()
  end
  if AX.Refresh then
    AX.Refresh()
  end
end

-- Thins history so /reload stays fast. The parser copies every scan it sees
-- into SQLite, so thinned scans are only lost if the parser never ran in between.
function AX.Prune(now)
  now = now or time()
  for _, house in pairs(AX.db.houses) do
    table.sort(house.scans, function(a, b)
      return a.t > b.t
    end) -- newest first
    local kept, buckets, detailedFull, merged = {}, {}, 0, {}
    for _, scan in ipairs(house.scans) do
      local age = now - scan.t
      if age <= AX.KEEP then
        local bucket
        if age > AX.DETAIL then
          bucket = scan.kind .. ":d" .. math.floor(scan.t / DAY)
        elseif age > AX.RECENT and scan.kind == "full" then
          bucket = "full:b" .. math.floor(scan.t / AX.BUCKET)
        end
        local into = bucket and buckets[bucket]
        if into then
          -- watch/browse records of one bucket merge (newest ladder per item wins);
          -- a full scan is dropped for the newer one of its bucket.
          if scan.kind ~= "full" then
            for id, s in pairs(scan.items) do
              if not into.items[id] then
                into.items[id] = s
                merged[into] = true
              end
            end
          end
        else
          if bucket then
            buckets[bucket] = scan
          end
          if scan.kind == "full" and not scan.summary then
            detailedFull = detailedFull + 1
          end
          if not scan.summary and (age > AX.DETAIL or (scan.kind == "full" and detailedFull > AX.MAX_DETAILED_FULL)) then
            for id, s in pairs(scan.items) do
              scan.items[id] = AX.Summarize(s)
            end
            scan.summary = true
          end
          kept[#kept + 1] = scan
        end
      end
    end
    -- merged records may now hold detail older than DETAIL (only those merged into just
    -- now: walking every item of every summary after each scan was most of a frame)
    for _, scan in ipairs(kept) do
      if scan.summary and merged[scan] then
        for id, s in pairs(scan.items) do
          if s:byte(1) ~= 83 then -- ("S")
            scan.items[id] = AX.Summarize(s)
          end
        end
      end
    end
    table.sort(kept, function(a, b)
      return a.t < b.t
    end)
    house.scans = kept
  end
end

---------------------------------------------------------------------------
-- Import plan. Claude writes a line like
--   AX1;B:2771:119:95;S:4593:140:20;W:2589
-- B = buy up to qty at or below unit price, S = post qty at unit price,
-- W = just watch. Prices in copper per item.
---------------------------------------------------------------------------
function AX.ParsePlan(text)
  text = (text or ""):gsub("%s+", "")
  local parts = {}
  for p in text:gmatch("[^;]+") do
    parts[#parts + 1] = p
  end
  if parts[1] ~= "AX1" then
    return nil, "it must start with AX1;"
  end
  local list = {}
  for i = 2, #parts do
    local a, id, price, qty = parts[i]:match("^([BSW]):(%d+):?(%d*):?(%d*)$")
    if not a then
      return nil, "can't read entry " .. (i - 1) .. ": " .. parts[i]
    end
    list[#list + 1] = { a = a, id = tonumber(id), p = tonumber(price), q = tonumber(qty) }
  end
  return list
end

function AX.SetPlan(text)
  local list, err = AX.ParsePlan(text)
  if not list then
    return false, err
  end
  AX.db.plan = { t = time(), raw = text, list = list }
  return true, #list
end

function AX.PlanFor(id)
  local plan = AX.db and AX.db.plan
  if not plan then
    return nil
  end
  for _, e in ipairs(plan.list) do
    if e.id == id then
      return e
    end
  end
end

AX.On("ADDON_LOADED", function(name)
  if name ~= ADDON then
    return
  end
  AuctionXDB = AuctionXDB or {}
  local db = AuctionXDB
  db.version = 1
  db.houses = db.houses or {}
  db.chars = db.chars or {}
  AX.MergeChars(db.chars)
  db.items = db.items or {}
  db.watch = db.watch or {}
  db.settings = db.settings or {}
  if db.settings.watchRecipes == nil then
    db.settings.watchRecipes = true
  end
  AX.db = db
  AX.HistoryData() -- loads the AuctionX Data pack now (when it's the one we use), not mid-click
end)

-- One-time tip when TradeSkillMaster is missing, or installed without its
-- desktop app (no AuctionDB prices). AuctionX works without it: it prices from
-- its own scans (and the shared history when installed); TSM fills the gaps.
AX.TSM_URL = "https://tradeskillmaster.com/install"
function AX.TSMTip(src)
  src = src or (AX.PriceSources and AX.PriceSources())
  if not src or src.tsm == "ok" then
    return nil
  end
  if src.tsm == "off" then
    return "depsNoticed",
      "AuctionX works on its own, from your scans. For better prices on items you haven't scanned lately, "
        .. "install the free TradeSkillMaster addon and the TSM desktop app, which keeps TSM's "
        .. "auction house prices up to date.\n\nGet both at:"
  end
  return "appNoticed",
    "TradeSkillMaster is installed but has no auction house prices yet. Install and run the free "
      .. "TSM desktop app (it downloads TSM's prices); AuctionX uses them where your own scans have none."
      .. "\n\nGet it at:"
end

---------------------------------------------------------------------------
-- 2.4.0 repair: before 2.4.0, gear-style (non-commodity) search results were
-- stored divided by the grouped count (3g 68s x24 became 15s 37c). For
-- browse/watch ladders, a tier of qty > 1 far below the item's full-scan
-- median whose price x qty lands in range is put back to price x qty.
---------------------------------------------------------------------------
function AX.RepairLadders(scans, before)
  local mins = {}
  for _, scan in ipairs(scans) do
    if scan.kind == "full" then
      for id, s in pairs(scan.items) do
        local mn = AX.Stats(s)
        if mn then
          mins[id] = mins[id] or {}
          table.insert(mins[id], mn)
        end
      end
    end
  end
  local ref = {}
  for id, l in pairs(mins) do
    table.sort(l)
    ref[id] = l[math.floor((#l + 1) / 2)]
  end
  local fixed = 0
  for _, scan in ipairs(scans) do
    if scan.kind ~= "full" and scan.t < before then
      for id, s in pairs(scan.items) do
        local r = ref[id]
        if r and s:sub(1, 1) ~= "S" then
          local tiers, own, changed = {}, {}, false
          for _, t in ipairs(AX.Decode(s)) do
            local p, q, o = t[1], t[2], t[3]
            if q > 1 and p < r * 0.4 and p * q >= r * 0.4 and p * q <= r * 3 then
              p, changed = p * q, true
            end
            tiers[p] = (tiers[p] or 0) + q
            if o > 0 then
              own[p] = (own[p] or 0) + o
            end
          end
          if changed then
            scan.items[id] = AX.Encode(tiers, own)
            fixed = fixed + 1
          end
        elseif r and s:sub(1, 1) == "S" then
          local mn, q, md, n = AX.Stats(s)
          if q and q > 1 and mn < r * 0.4 and mn * q >= r * 0.4 and mn * q <= r * 3 and n == 1 then
            scan.items[id] = ("S%.0f:%.0f:%.0f:%.0f"):format(mn * q, q, md * q, n)
            fixed = fixed + 1
          end
        end
      end
    end
  end
  return fixed
end

-- Backfill (Backfill.lua): scans exported from another PC's AuctionX, merged
-- once into this house. Text: "T <idx> <t> <kind>" lines, then
-- "<itemId> <idx>:<min>:<qty>:<median>,..." lines. Stored as summaries.
function AX.ImportBackfill(text, houseKey)
  local house = AX.db.houses[houseKey]
  if not house then
    house = { scans = {} }
    AX.db.houses[houseKey] = house
  end
  local have = {}
  for _, scan in ipairs(house.scans) do
    have[scan.t .. scan.kind] = true
  end
  local recs, added = {}, 0
  for line in text:gmatch("[^\r\n]+") do
    local idx, t, kind = line:match("^T (%d+) (%d+) (%a+)")
    if idx then
      t = tonumber(t)
      if not have[t .. kind] then
        recs[tonumber(idx)] = { t = t, kind = kind, items = {}, summary = true, by = "backfill" }
      end
    else
      local id, rest = line:match("^(%d+) (.+)$")
      if id then
        id = tonumber(id)
        for i, mn, q, md in rest:gmatch("(%d+):(%d+):(%d+):(%d+)") do
          local rec = recs[tonumber(i)]
          if rec then
            rec.items[id] = ("S%s:%s:%s:1"):format(mn, q, md)
          end
        end
      end
    end
  end
  for _, rec in pairs(recs) do
    if next(rec.items) then
      table.insert(house.scans, rec)
      added = added + 1
    end
  end
  table.sort(house.scans, function(a, b)
    return a.t < b.t
  end)
  return added
end

AX.On("PLAYER_ENTERING_WORLD", function()
  local st = AX.db and AX.db.settings
  if st and AX.BACKFILL and st.backfillId ~= AX.BACKFILL_ID then
    local n = AX.ImportBackfill(AX.BACKFILL, AX.BACKFILL_HOUSE or "Alliance-18")
    st.backfillId = AX.BACKFILL_ID
    AX.Print(("price history backfill: %d older scans added."):format(n))
  end
  if st and not st.ladderFix then
    local fixed = 0
    for _, house in pairs(AX.db.houses) do
      fixed = fixed + AX.RepairLadders(house.scans, time())
    end
    st.ladderFix = time()
    if fixed > 0 then
      AX.Print(("repaired %d stored gear-style prices (pre-2.4.0 per-unit bug)."):format(fixed))
    end
  end
  AX.BACKFILL = nil -- free the text
  AX.Prune()
  AX.RebuildLatest()
  -- wait for TSM to load its prices before looking
  if C_Timer and C_Timer.After then
    C_Timer.After(10, AX.ShowTSMTip)
  end
end)

-- Shows the tip once per kind (no TSM / no TSM app); force: show it again (/ax prices).
function AX.ShowTSMTip(force)
  local s = AX.db and AX.db.settings
  if not s or not StaticPopup_Show or not StaticPopupDialogs then
    return
  end
  local flag, text = AX.TSMTip()
  if not flag or (s[flag] and not force) then
    return
  end
  StaticPopupDialogs.AUCTIONX_DEPS = {
    text = text,
    button1 = OKAY,
    hasEditBox = 1,
    editBoxWidth = 260,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if eb then
        eb:SetText(AX.TSM_URL)
        eb:HighlightText()
      end
    end,
    EditBoxOnEscapePressed = function(eb)
      eb:GetParent():Hide()
    end,
    OnHide = function()
      s[flag] = true
    end,
  }
  StaticPopup_Show("AUCTIONX_DEPS")
  AX.Print("tip: TradeSkillMaster + its desktop app improve prices. " .. AX.TSM_URL .. " (/ax prices shows price sources)")
end

AX.On("PLAYER_LOGOUT", function()
  AX.Prune()
end)

function AX.Owned(id)
  local count = (C_Item and C_Item.GetItemCount or GetItemCount)(id, true)
  return (count or 0) > 0
end
