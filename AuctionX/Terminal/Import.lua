-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: imports price history from Auctionator, and picks up
-- Auctionator's full scans as they happen.
-- Auctionator keeps, per item and per day, the lowest price it saw and how many were
-- listed. AuctionX adds those days to its own history (never twice, never over a
-- day it scanned itself), so charts start with everything Auctionator remembers.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Import
local I = {}
FI.Import = I
local PER_FRAME = 250

function I:Available()
  local A = _G.Auctionator
  return A and A.Database and A.Database.db and A.Database.GetPriceHistory and A.Constants and A.Constants.SCAN_DAY_0
end

local worker = CreateFrame("Frame")
worker:Hide()

function I:Run(manual)
  if self.running then return end
  if not self:Available() then
    if manual then FI:Print("Auctionator isn't loaded, so there's nothing to import.") end
    return
  end
  local A = _G.Auctionator
  local keys = {}
  for key in pairs(A.Database.db) do
    -- plain item IDs only (gear with suffixes and battle pets use other keys)
    if type(key) == "string" and key:match("^%d+$") then keys[#keys + 1] = key end
  end
  self.keys, self.i, self.items, self.points = keys, 0, 0, 0
  -- what's been imported is noted per market: Auctionator's prices are the AH you were
  -- at, so a market you haven't imported into yet still gets them (account-wide notes
  -- from older versions are dropped: they couldn't say which market they were for)
  self.realm = FI:Market("home")
  self.realm.importSeen = self.realm.importSeen or {}
  FI.db.importSeen = nil
  self.day0 = A.Constants.SCAN_DAY_0
  self.running = true
  if manual then FI:Print("Importing Auctionator's price history for %s items...", FI.Number(#keys)) end
  self.manual = manual
  worker:Show()
end

-- Work for at most ~6 ms per frame so login never stutters
local BUDGET_MS = 6
local clock = debugprofilestop

worker:SetScript("OnUpdate", function(self)
  local A = _G.Auctionator
  local realm = I.realm -- (the market the import started on, even if you change AH)
  local stopAt = FI:WorkUntil(BUDGET_MS)
  local last = math.min(#I.keys, I.i + PER_FRAME)
  for n = I.i + 1, last do
    if n > I.i + 10 and clock() > stopAt then last = n - 1; break end
    local key = I.keys[n]
    local ok, hist = pcall(A.Database.GetPriceHistory, A.Database, key)
    -- skip items whose newest Auctionator day was already imported last login
    local newest = ok and type(hist) == "table" and hist[1] and hist[1].rawDay
    local seen = realm.importSeen
    if newest and seen[key] == newest and not I.manual then ok = false end
    if ok and type(hist) == "table" and #hist > 0 then
      local points = {}
      for _, d in ipairs(hist) do
        local day = tonumber(d.rawDay)
        local price = d.minSeen or d.maxSeen
        if day and price and price > 0 then
          -- midday, so the point lands inside the right calendar day
          points[#points + 1] = { I.day0 + day * 86400 + 43200, price, d.available }
        end
      end
      table.sort(points, function(a, b) return a[1] < b[1] end)
      local added = FI.History.Merge(realm, tonumber(key), points, { source = "Auctionator" })
      -- noted only once its days are in: a day that had no usable price is tried again
      if newest and #points > 0 then seen[key] = newest end
      -- Auctionator scanned on these days too (used to judge how rare items are)
      realm.scanDays = realm.scanDays or {}
      for _, pt in ipairs(points) do realm.scanDays[math.floor(pt[1] / 86400)] = true end
      if added > 0 then
        I.items = I.items + 1
        I.points = I.points + added
      end
    end
  end
  I.i = last
  if I.i >= #I.keys then
    self:Hide()
    I.running, I.realm = false, nil
    FI.db.lastImport = time()
    FI.History.cache = nil
    if I.points > 0 or I.manual then
      FI:Print("Imported %s days of price history for %s items from Auctionator.", FI.Number(I.points), FI.Number(I.items))
    end
    FI:Fire("FI_DATA_MERGED", "Auctionator")
  end
end)

-- Every login: catch up on whatever Auctionator recorded since last time
FI:On("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
  if not (isLogin or isReload) then return end
  if FI.settings.importAuctionator == false then return end
  C_Timer.After(8, function() I:Run(false) end)
end)

