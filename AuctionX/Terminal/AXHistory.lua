-- Modified for AuctionX on 2026-12-18 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: feeds the terminal everything AuctionX knows about prices, so its charts,
-- overview and deals start with full history: the shared price database (the
-- AuctionX_History addon the parser writes: your scans from both PCs, imported days and
-- Blizzard API snapshots) and the scans saved in AuctionXDB. Points within 10 minutes of
-- one the terminal already has are skipped (History.Merge "fine"), so nothing counts
-- twice. Runs a little each frame after login, and again after each AuctionX scan.
local AX = select(2, ...)
local FI = AX.Terminal
---@class AXT.AXHistory
local I = {}
FI.AXHistory = I

local BUDGET_MS = 6
local worker = CreateFrame("Frame")
I.worker = worker
worker:Hide()

-- The price a point carries. A full ladder gets the terminal's market price (the cheapest
-- 15%, see History.MarketPrice), like the terminal's own scans. A summary only has the
-- lowest listing and the median: a lowest under a third of the median is one stray cheap
-- listing (a 5-copper cloth under thousands at 6 silver), not the price, so the point is
-- left out (nil). Those dragged the chart's candles to 0.
I.STRAY = 3
function I.PointPrice(mn, med, ladder)
  if ladder then
    table.sort(ladder, function(a, b) return a[1] < b[1] end)
    local flat, total = {}, 0
    for _, tier in ipairs(ladder) do
      flat[#flat + 1], flat[#flat + 2] = tier[1], tier[2]
      total = total + tier[2]
    end
    if total > 0 then return FI.History.MarketPrice(flat, total) end
  end
  if not mn or mn <= 0 then return nil end
  if med and med > 0 and mn * I.STRAY < med then return nil end
  return mn
end

-- id -> { { t, price, qty }, ... } from both sources, oldest first
local function collect(sinceScan, realm)
  local out = {}
  local function add(id, t, mn, q)
    if id and t and mn and mn > 0 then
      out[id] = out[id] or {}
      local list = out[id]
      list[#list + 1] = { t, mn, q or 0 }
    end
  end
  local h = AX.HistoryData()
  local house = h and h.houses and AX.HouseKey and h.houses[AX.HouseKey()]
  local histT = h and h.t
  if house and histT ~= FI.db.axHistoryT then
    for id in pairs(house) do
      for _, p in ipairs(AX.HistoryPoints and AX.HistoryPoints(id) or {}) do
        add(id, p[1], I.PointPrice(p[2], p[4]), p[3])
      end
    end
  end
  local newest = sinceScan or 0
  for _, scan in ipairs(AX.db and AX.House and AX.House().scans or {}) do
    -- (3.23.0) a full scan the terminal read itself (the same answer from the AH: both
    -- read every full scan) only has points History.Merge would skip as the terminal's
    -- own: decoding its thousands of ladders was most of closing the AH after a scan
    local ownCopy = scan.t and realm and realm.lastFull and (scan.kind == nil or scan.kind == "full")
      and math.abs(scan.t - realm.lastFull) < I.SAME_SCAN
    if scan.t and scan.t > (sinceScan or 0) and not ownCopy then
      -- (3.23.0) the ladder is read in the worker, a slice at a time: decoding every
      -- item of a stored full scan here was one long frame 6 s after login
      for id, s in pairs(scan.items or {}) do
        if id and type(s) == "string" then
          out[id] = out[id] or {}
          local list = out[id]
          list[#list + 1] = { scan.t, nil, 0, raw = s }
        end
      end
    end
    if scan.t and scan.t > (sinceScan or 0) then newest = math.max(newest, scan.t) end
  end
  return out, histT, newest
end

-- AuctionX 3.20.25: AuctionX's own full scans (Scan.lua, in AuctionXDB) count as scans of
-- this market, so the header doesn't say "Scanned never · 0 scans" on an install that
-- only ever scanned that way. One within SAME_SCAN of a scan already counted is the same
-- scan read twice (the terminal and the core both read every full scan), so it isn't
-- counted again. Counted ones are kept in db.axCountedT (scan time -> true). The first
-- time, the stored scans are counted only when the market has no scans of its own: an
-- older install already counted them when the terminal read them.
I.SAME_SCAN = 600
function I.CountFullScans(realm, scans, db)
  if not (realm and db) then return 0 end
  local first = db.axCountedT == nil
  local counted = db.axCountedT or {}
  db.axCountedT = counted
  local full = {}
  for _, scan in ipairs(scans or {}) do
    if scan.t and (scan.kind == nil or scan.kind == "full") then full[#full + 1] = scan end
  end
  table.sort(full, function(a, b) return a.t < b.t end)
  local keep, n = {}, 0
  local countAll = first and (realm.scans or 0) == 0
  local function near(t)
    if realm.lastScan and math.abs(realm.lastScan - t) < I.SAME_SCAN then return true end
    for c in pairs(counted) do
      if math.abs(c - t) < I.SAME_SCAN then return true end
    end
    return false
  end
  for _, scan in ipairs(full) do
    local t = scan.t
    keep[t] = true
    if not counted[t] then
      if (first and not countAll) or near(t) then
        counted[t] = true -- (seen, not counted)
      else
        local items = 0
        for _ in pairs(scan.items or {}) do items = items + 1 end
        counted[t] = true
        n = n + 1
        realm.scans = (realm.scans or 0) + 1
        if t > (realm.lastScan or 0) then realm.lastScan = t end
        if t > (realm.lastFull or 0) then
          realm.lastFull = t
          realm.fullItems = items
        end
        realm.scanDays = realm.scanDays or {}
        realm.scanDays[math.floor(t / 86400)] = true
      end
    end
  end
  -- forget scans AuctionX no longer stores, but keep the last few (the Scanner checks them)
  for t in pairs(counted) do
    if not keep[t] and time() - t > 86400 then counted[t] = nil end
  end
  return n
end

-- true when AuctionX's copy of the scan at t was already counted (Scanner.lua)
function I.Counted(t, db)
  for c in pairs(db and db.axCountedT or {}) do
    if math.abs(c - t) < I.SAME_SCAN then return true end
  end
  return false
end

function I:Run()
  if self.running or not (FI.db and AX.db) then return end
  if AX.House then
    local realm = FI:Market("home")
    if I.CountFullScans(realm, AX.House().scans, FI.db) > 0 then
      FI.History.cache = nil
      FI:Fire("FI_DATA_MERGED", "AuctionX")
    end
  end
  local points, histT, newest = collect(FI.db.axScanT, FI:Market("home"))
  local ids = {}
  for id in pairs(points) do ids[#ids + 1] = id end
  self.points, self.ids, self.i, self.added, self.items = points, ids, 0, 0, 0
  self.histT, self.newest = histT, newest
  self.running = #ids > 0
  if self.running then
    worker:Show()
  else
    FI.db.axHistoryT, FI.db.axScanT = histT, newest
  end
end

worker:SetScript("OnUpdate", function(self)
  local realm = FI:Market("home")
  local stopAt = FI:WorkUntil(BUDGET_MS)
  local n = I.i
  while n < #I.ids do
    n = n + 1
    local id = tonumber(I.ids[n])
    local pts = I.points[I.ids[n]]
    for _, p in ipairs(pts) do
      if p.raw then
        local mn, q, md = AX.Stats(p.raw)
        local tiers = AX.Decode(p.raw)
        p[2], p[3], p.raw = I.PointPrice(mn, md, #tiers > 0 and tiers or nil), q or 0, nil
      end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    local before = realm.items[id] and realm.items[id].shared
    local added = id and FI.History.Merge(realm, id, pts, { fine = true, source = "AuctionX" }) or 0
    local it = realm.items[id]
    if it and not before then it.shared = nil end -- (Merge marks merged points as a guildmate's)
    if added > 0 then
      I.added, I.items = I.added + added, I.items + 1
      realm.scanDays = realm.scanDays or {}
      for _, p in ipairs(pts) do realm.scanDays[math.floor(p[1] / 86400)] = true end
    end
    if debugprofilestop() > stopAt then break end
  end
  I.i = n
  if I.i >= #I.ids then
    self:Hide()
    I.running = false
    FI.db.axHistoryT, FI.db.axScanT = I.histT, I.newest
    FI.History.cache = nil
    if I.added > 0 then
      FI:Print("Added %s price points for %s items from AuctionX's history.", FI.Number(I.added), FI.Number(I.items))
      FI:Fire("FI_DATA_MERGED", "AuctionX")
    end
  end
end)

FI:On("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
  if isLogin or isReload then C_Timer.After(6, function() I:Run() end) end
end)
-- AuctionX's own full scan (cards, /ax scan): its points come over once it's stored
FI:On("FI_AH_CLOSED", function() I:Run() end)
