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
local function collect(sinceScan)
  local out = {}
  local function add(id, t, mn, q)
    if id and t and mn and mn > 0 then
      out[id] = out[id] or {}
      local list = out[id]
      list[#list + 1] = { t, mn, q or 0 }
    end
  end
  local h = _G.AuctionX_History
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
    if scan.t and scan.t > (sinceScan or 0) then
      for id, s in pairs(scan.items or {}) do
        local mn, q, md = AX.Stats(s)
        local tiers = AX.Decode(s)
        add(id, scan.t, I.PointPrice(mn, md, #tiers > 0 and tiers or nil), q)
      end
      newest = math.max(newest, scan.t)
    end
  end
  return out, histT, newest
end

function I:Run()
  if self.running or not (FI.db and AX.db) then return end
  local points, histT, newest = collect(FI.db.axScanT)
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
