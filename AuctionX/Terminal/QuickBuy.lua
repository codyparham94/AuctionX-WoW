-- Modified for AuctionX on 2026-12-02, 2026-12-06, 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: one-press direct quick-buy & refresh (modern Auction House).
-- AuctionX: popup mode only (one key press = one purchase step); direct mode is refused.
-- Set a price cap for an item (/axt buycap 1g50s with it open at the AH), then press
-- a single-line macro (/click AXTBuy) as often as you like.
--
-- Direct mode (default, fastest):
--   Commodities:
--     fresh list, units <= cap -> calls C_AuctionHouse.StartCommoditiesPurchase
--       directly for ALL non-owned units priced <= cap (no BuyDialog popup), then
--       auto-confirms inside COMMODITY_PRICE_UPDATED (0ms) if quoted unitPrice <= cap,
--       or cancels immediately if the price jumped above cap.
--     stale list or over cap   -> refreshes immediately (or queues for the next ready slot).
--   Non-commodity items (gear, recipes, BOEs):
--     fresh list, cheapest buyout <= cap -> calls C_AuctionHouse.PlaceBid directly
--       (1-click instant buyout, no StaticPopup).
--     stale list or over cap             -> refreshes item results sorted by buyout.
--
-- Popup mode (/axt quickbuy mode popup):
--   Legacy two-press flow through Blizzard's BuyDialog (requires the 4-line macro).
--
-- In both modes, nothing is sent while a confirmed purchase is on its way (a search
-- or a cancel then makes the server fail it with "Internal auction error"), and a buy
-- popup the AH never priced is closed after a few seconds.
---@type string, AuctionXTerminal
local ADDON = ...
local FI = select(2, ...).Terminal
---@class AXT.QuickBuy
local Q = {}
FI.QuickBuy = Q

Q.FRESH = 1.5           -- seconds a result list counts as current (tight for contested AH)
Q.PENDING_TIMEOUT = 3.5 -- a refresh or quote with no answer by then is given up on
Q.STUCK = 2.0           -- seconds of "Searching..." with no answer before we ask again
Q.MAX_RETRIES = 3       -- and how often, for one stuck search
Q.SWEEP_MAX_ROWS = 25   -- max commodity price tiers scanned under cap in one sweep
Q.STALL = 3             -- seconds a buy popup may wait for the game's price before we close it
Q.BUYING = 15           -- seconds a confirmed purchase may take before we stop waiting on it

Q.pending = nil         -- { id, kind, key, t }: a refresh we're waiting on
Q.queued = nil          -- { id, kind, key, t }: refresh held until AH throttle clears
Q.loadingSince = nil    -- { id, kind, key, t, tries }: list stuck on "Searching..."
Q.quote = nil           -- { unit, total }: price quoted in Blizzard's BuyDialog (popup mode)
Q.activeBuy = nil       -- { id, qty, cap, expectedUnit, expectedTotal, t }: direct commodity purchase awaiting quote
Q.QUIET = 1.0           -- seconds after a quote that never came is given up on before the key starts another
Q.quietUntil = nil      -- GetTime() until then (a late quote for the old one mustn't confirm a new one)
Q.confirming = nil      -- { id, qty, unit, t }: direct commodity purchase awaiting server result
Q.buying = nil          -- GetTime() a purchase was confirmed, until the game says how it went
Q.bidding = nil         -- { id, aid, buyout, cap, t }: a direct gear buyout (PlaceBid) awaiting the game's answer
Q.BID_WAIT = 5          -- seconds a gear buyout may go unanswered before we stop waiting on it
Q.popupSince = nil      -- GetTime() the buy popup opened
Q.popupBuy = nil        -- { id, qty }: the buy our key started in popup mode (only that popup is confirmed)
Q.freshAt = {}          -- itemID -> GetTime() its results last arrived
Q.last = nil

-- AuctionX: always "popup" (the game's Buy popup, confirmed by a second press). The
-- upstream "direct" mode buys and confirms from one press, which breaks AuctionX's
-- one-press-one-purchase-step rule, so it is never used.
function Q:Mode()
  return "popup"
end

function Q:SweepEnabled()
  return not (FI.settings and FI.settings.quickBuySweep == false)
end

function Q:SetSweep(arg)
  local a = (arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if a == "" then
    FI:Print("Quick buy multi-tier sweep is |cffffd100%s|r (/axt quickbuy sweep on|off).",
      self:SweepEnabled() and "on" or "off")
    return
  end
  if a ~= "on" and a ~= "off" then
    FI:Print("Use /axt quickbuy sweep on (buy all tiers <= cap) or off (cheapest tier only).")
    return
  end
  FI.settings.quickBuySweep = (a == "on")
  FI:Print("Quick buy multi-tier sweep is now |cffffd100%s|r.", a)
  if FI.Log then FI:Log("QB", "SET_SWEEP %s", a) end
  FI:Fire("FI_QUICKBUY", "mode")
end

function Q:SetMode(mode)
  local m = (mode or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if m == "" then
    FI:Print("Quick buy mode is |cffffd100%s|r (popup only in AuctionX).", self:Mode())
    return
  end
  if m ~= "popup" then
    FI:Print("AuctionX quick buy always uses the game's Buy popup (one press per purchase step).")
    return
  end
  FI.settings.quickBuyMode = m
  self.activeBuy, self.confirming, self.popupBuy = nil, nil, nil
  FI:Print("Quick buy mode set to |cffffd100%s|r.%s", m,
    m == "direct" and " Macro only needs: /click AXTBuy" or " Uses Blizzard's BuyDialog popup.")
  if FI.Log then FI:Log("QB", "SET_MODE %s", m) end
  FI:Fire("FI_QUICKBUY", "mode")
end

-- Caps per item, per realm (prices differ between realms)
function Q:Caps()
  local realm = FI:Market("home")
  realm.buyCaps = realm.buyCaps or {}
  return realm.buyCaps
end

local function commodityBuyFrame()
  local ah = _G.AuctionHouseFrame
  local f = ah and ah.CommoditiesBuyFrame
  if f and f:IsVisible() then return f end
end

local function itemBuyFrame()
  local ah = _G.AuctionHouseFrame
  local f = ah and ah.ItemBuyFrame
  if f and f:IsVisible() then return f end
end

local function firstRow(f)
  local list = f and f.ItemList
  local box = list and list.ScrollBox
  if not box or not box.GetFrames then return nil end
  local ok, frames = pcall(box.GetFrames, box)
  return ok and frames and frames[1] or nil
end

-- Returns (itemID, kind, itemKey) for whichever AH buy view is open:
-- kind is "commodity" or "item".
function Q:CurrentView()
  local cf = commodityBuyFrame()
  if cf then
    local id
    if cf.GetItemID then
      local ok, res = pcall(cf.GetItemID, cf)
      if ok and res then id = res end
    end
    if not id then
      local row = firstRow(cf)
      id = row and row.rowData and row.rowData.itemID or nil
    end
    if id then return id, "commodity", nil end
  end
  local itf = itemBuyFrame()
  if itf then
    local key
    if itf.GetItemKey then
      local ok, res = pcall(itf.GetItemKey, itf)
      if ok and res then key = res end
    end
    if not key and itf.itemKey then key = itf.itemKey end
    if key and key.itemID then return key.itemID, "item", key end
  end
  return nil, nil, nil
end

-- the item open in the AH's buy view (commodity or non-commodity)
function Q:CurrentItem()
  local id = self:CurrentView()
  return id
end

-- how many in a listing someone else posted (you can't buy your own)
local function others(d)
  local q = d.quantity or 0
  return q - math.min(d.numOwnerItems or 0, q)
end

-- the smallest listing / total sweep the quick-buy key takes (/axt quant 20); 1 takes any
function Q:MinQty()
  local n = math.floor(tonumber(FI.settings.buyMinQty) or 1)
  return n > 1 and n or 1
end

-- Cheapest single buyable listing (used by status line and legacy popup mode).
-- For commodities: returns unitPrice, availQty, rowIndex.
-- For non-commodity items: returns buyoutAmount, 1, auctionID.
function Q:Cheapest(id, kind, itemKey)
  if not kind then
    local curId, curKind, curKey = self:CurrentView()
    if curId == id then kind, itemKey = curKind, curKey else kind = "commodity" end
  end
  local CA = _G.C_AuctionHouse
  if kind == "item" then
    if not (CA and itemKey and CA.GetItemSearchResultInfo) then return nil end
    local count = 20
    if CA.GetNumItemSearchResults then
      local okN, n = pcall(CA.GetNumItemSearchResults, itemKey)
      if okN and type(n) == "number" then count = n end
    end
    local bestPrice, bestAuctionID
    for i = 1, math.min(count, 25) do
      local ok, info = pcall(CA.GetItemSearchResultInfo, itemKey, i)
      if not ok or not info then break end
      local buyout = info.buyoutAmount
      if buyout and buyout > 0 and not info.containsOwnerItem and info.auctionID then
        if not bestPrice or buyout < bestPrice then
          bestPrice = buyout
          bestAuctionID = info.auctionID
        end
      end
    end
    if bestPrice then return bestPrice, 1, bestAuctionID end
    return nil
  end

  local need = self:MinQty()
  if CA and CA.GetCommoditySearchResultInfo then
    for i = 1, self.SWEEP_MAX_ROWS do
      local ok, info = pcall(CA.GetCommoditySearchResultInfo, id, i)
      if not ok or not info or not info.unitPrice then break end
      local n = others(info)
      if n >= need then return info.unitPrice, n, i end
    end
    return nil
  end
  local f = commodityBuyFrame()
  local box = f and f.ItemList and f.ItemList.ScrollBox
  local ok, frames = false, nil
  if box and box.GetFrames then ok, frames = pcall(box.GetFrames, box) end
  if not ok or not frames then return nil end
  for i = 1, math.min(#frames, self.SWEEP_MAX_ROWS) do
    local d = frames[i].rowData
    if d and d.unitPrice and others(d) >= need then return d.unitPrice, others(d), i end
  end
end

-- Sweep consecutive commodity tiers from other sellers priced <= cap,
-- capped by player's current gold. When sweep is off, stops after the first
-- buyable tier so a single-unit snipe at row 1 never spills into a higher tier.
function Q:BuyableUnderCap(id, cap)
  local CA = _G.C_AuctionHouse
  if not (CA and CA.GetCommoditySearchResultInfo) then return 0, nil, nil, 0 end
  local money = (GetMoney and GetMoney()) or 0
  local totalQty, totalCost = 0, 0
  local cheapestUnit, highestUnit
  local sweep = self:SweepEnabled()
  for i = 1, self.SWEEP_MAX_ROWS do
    local ok, info = pcall(CA.GetCommoditySearchResultInfo, id, i)
    if not ok or not info or not info.unitPrice then break end
    if info.unitPrice > cap then break end
    local avail = others(info)
    if avail > 0 and info.unitPrice > 0 then
      local affordable = math.floor((money - totalCost) / info.unitPrice)
      local take = math.min(avail, affordable)
      if take <= 0 then break end
      if not cheapestUnit then cheapestUnit = info.unitPrice end
      highestUnit = info.unitPrice
      totalQty = totalQty + take
      totalCost = totalCost + (take * info.unitPrice)
      if not sweep then break end
    end
  end
  local need = self:MinQty()
  if totalQty < need then return 0, cheapestUnit, highestUnit, 0 end
  return totalQty, cheapestUnit, highestUnit, totalCost
end

-- Compact snapshot of top 3 live search rows for diagnostic logging
local function topRowsSummary(id, kind, itemKey)
  local CA = _G.C_AuctionHouse
  if not CA then return "noCA" end
  local parts = {}
  if kind == "item" then
    if not (itemKey and CA.GetItemSearchResultInfo) then return "noKey" end
    for i = 1, 3 do
      local ok, info = pcall(CA.GetItemSearchResultInfo, itemKey, i)
      if not ok or not info then break end
      parts[#parts + 1] = ("#%d:%s%s"):format(i,
        info.buyoutAmount and FI.Money(info.buyoutAmount) or "bid",
        info.containsOwnerItem and "(own)" or "")
    end
  else
    if not CA.GetCommoditySearchResultInfo then return "noApi" end
    for i = 1, 3 do
      local ok, info = pcall(CA.GetCommoditySearchResultInfo, id, i)
      if not ok or not info or not info.unitPrice then break end
      parts[#parts + 1] = ("#%d:%sx%d(o=%d)"):format(i, FI.Money(info.unitPrice), info.quantity or 0, info.numOwnerItems or 0)
    end
  end
  return #parts > 0 and table.concat(parts, " ") or "empty"
end

local function loading(f)
  local sp = f and f.ItemList and f.ItemList.LoadingSpinner
  return sp and sp:IsShown() or false
end

local hooked
local function popupOpen()
  local dlg = _G.AuctionHouseFrame and _G.AuctionHouseFrame.BuyDialog
  if dlg and not hooked then
    hooked = true
    -- a quote belongs to the popup it was made for: closing the popup drops it
    dlg:HookScript("OnHide", function()
      Q.quote, Q.popupSince, Q.popupBuy = nil, nil, nil
      FI:Fire("FI_QUICKBUY", "closed")
    end)
  end
  local open = dlg and dlg:IsShown() or false
  if open and not Q.popupSince then Q.popupSince = GetTime() end
  return open
end
function Q:PopupOpen() return popupOpen() end

-- A purchase you confirmed (direct or in the popup) and the game hasn't answered yet.
-- Nothing may cancel it or send a search meanwhile: either one makes the server fail
-- it with "Internal auction error".
function Q:Buying(now)
  now = now or GetTime()
  local bid = self.bidding
  if bid and now - bid.t >= self.BID_WAIT then
    -- no answer: the press after this one refreshes and shows what's really listed
    self.bidding, self.buying = nil, nil
    if FI.Log then FI:Log("QB", "BID_NO_ANSWER id=%d aid=%s", bid.id, tostring(bid.aid)) end
  end
  local c = self.confirming
  if c then
    if now - c.t < self.BUYING then return true end
    self.confirming = nil
  end
  local b = self.buying
  if b and now - b < self.BUYING then return true end
  self.buying = nil
  return false
end

-- A buy popup is open or a purchase is on its way: other AH requests (your auctions,
-- a scan) wait. Auctions.lua asks this before reading your auctions.
function Q:Busy()
  local now = GetTime()
  local ab = self.activeBuy
  return self:Buying(now) or (ab ~= nil and now - ab.t < self.PENDING_TIMEOUT) or popupOpen()
end

-- A buy popup the AH never priced: both its buttons stay greyed out for good (the
-- server dropped the request, or someone bought the listing as you asked). Nothing
-- can be bought from it, so it's safe to close.
function Q:Stalled(now)
  -- after Buy Now the popup greys its buttons out again while the purchase goes
  -- through: that's not a stalled popup
  if self:Buying(now) then return false end
  if not popupOpen() or self.quote or self:OkayTarget() then return false end
  local dlg = _G.AuctionHouseFrame.BuyDialog
  local btn = dlg.BuyNowButton or dlg.BuyButton
  if btn and btn.IsEnabled and btn:IsEnabled() then return false end
  return self.popupSince ~= nil and now - self.popupSince >= self.STALL
end

-- close it, tell the game the purchase is off, and refresh the list
function Q:Unstick()
  local dlg = _G.AuctionHouseFrame and _G.AuctionHouseFrame.BuyDialog
  local CA = _G.C_AuctionHouse
  if CA and CA.CancelCommoditiesPurchase then pcall(CA.CancelCommoditiesPurchase) end
  if dlg then pcall(dlg.Hide, dlg) end
  self.quote, self.popupSince = nil, nil
  local id, kind, key = self:CurrentView()
  if id then
    self.freshAt[id] = nil
    self.queued = { id = id, kind = kind, key = key, t = GetTime() }
  end
  self.last = { step = "stalled", id = id, t = GetTime() }
  if FI.Log then FI:Log("QB", "POPUP_STALLED closed id=%s", tostring(id)) end
  FI:Fire("FI_QUICKBUY", "stalled")
end

-- The popup's Okay button: all it offers when the item sold before you could buy.
function Q:OkayTarget()
  local dlg = _G.AuctionHouseFrame and _G.AuctionHouseFrame.BuyDialog
  if not (dlg and dlg:IsShown()) then return nil end
  local btn = dlg.OkayButton
  if btn and btn.IsShown and btn:IsShown() then return btn end
  local okay = _G.OKAY
  if not okay or not dlg.GetChildren then return nil end
  for _, child in ipairs({ dlg:GetChildren() }) do
    if child ~= dlg.BuyNowButton and child ~= dlg.CancelButton and child.IsObjectType
      and child:IsObjectType("Button") and child:IsShown() and child.GetText and child:GetText() == okay then
      return child
    end
  end
end

-- the popup's Buy Now button, once the game has priced the purchase and enabled it
function Q:ConfirmTarget()
  local dlg = _G.AuctionHouseFrame and _G.AuctionHouseFrame.BuyDialog
  if not (dlg and dlg:IsShown()) then return nil end
  local btn = dlg.BuyNowButton or dlg.BuyButton
  if btn and btn:IsShown() and (not btn.IsEnabled or btn:IsEnabled()) then return btn end
end

local function searchReady()
  local CA = _G.C_AuctionHouse
  if CA and CA.IsThrottledMessageSystemReady then
    local ok, ready = pcall(CA.IsThrottledMessageSystemReady)
    return not ok or ready
  end
  return true
end

local function buyoutSorts()
  local order = _G.Enum and _G.Enum.AuctionHouseSortOrder and _G.Enum.AuctionHouseSortOrder.Buyout or 4
  return { { sortOrder = order, reverseSort = false } }
end

local function safeItemKey(CA, id, itemKey)
  if itemKey then return itemKey end
  if not (CA and CA.MakeItemKey) then return nil end
  local ok, key = pcall(CA.MakeItemKey, id)
  return ok and key or nil
end

local function sendRefresh(id, kind, itemKey)
  local CA = _G.C_AuctionHouse
  if not CA then return false end
  if kind == "item" then
    local key = safeItemKey(CA, id, itemKey)
    if not key then return false end
    if CA.RefreshItemSearchResults then
      return (pcall(CA.RefreshItemSearchResults, key))
    elseif CA.SendSearchQuery then
      return (pcall(CA.SendSearchQuery, key, buyoutSorts(), false))
    end
    return false
  end
  if CA.RefreshCommoditySearchResults then
    return (pcall(CA.RefreshCommoditySearchResults, id))
  elseif CA.SendSearchQuery then
    local key = safeItemKey(CA, id, nil)
    return key ~= nil and (pcall(CA.SendSearchQuery, key, {}, false))
  end
  return false
end

-- A search the AH never answered: ask again, alternating full query and refresh.
local function resendSearch(id, kind, itemKey, try)
  local CA = _G.C_AuctionHouse
  if not CA then return false end
  local function search()
    if not CA.SendSearchQuery then return false end
    local key = safeItemKey(CA, id, itemKey)
    if not key then return false end
    local sorts = kind == "item" and buyoutSorts() or {}
    return (pcall(CA.SendSearchQuery, key, sorts, false))
  end
  if (try or 1) % 2 == 1 then return search() or sendRefresh(id, kind, itemKey) end
  return sendRefresh(id, kind, itemKey) or search()
end

-- has this item's list sat on "Searching..." too long to still be on its way?
function Q:Stuck(id, now)
  local ls = self.loadingSince
  return ls ~= nil and ls.id == id and (ls.tries > 0 or now - ls.t >= self.STUCK)
end

-- Queue a refresh and fire it immediately if the AH throttle is already open.
function Q:QueueRefresh(id, kind, itemKey, now)
  self.queued = { id = id, kind = kind or "commodity", key = itemKey, t = now or GetTime() }
  if searchReady() and not popupOpen() then
    self:SendQueued()
  end
end

-- What one press should do.
function Q:Decide(now)
  local id, kind, itemKey = self:CurrentView()
  if not id then return "noitem" end
  local cap = self:Caps()[id]
  if not cap then return "nocap", id, nil, nil, kind, itemKey end

  -- A purchase on its way: nothing until the game answers. A second confirm, a
  -- cancel or a refresh now would make the server fail it.
  if self:Buying(now) then return "buying", id, nil, cap, kind, itemKey end

  -- If Blizzard's BuyDialog is open (popup mode or manually opened), handle it cleanly.
  if popupOpen() then
    if self:OkayTarget() then return "dismiss", id, nil, cap, kind, itemKey end
    local q = self.quote
    if q and self:ConfirmTarget() then
      -- Only a popup our key opened for this item, and only for what it set out to
      -- buy: a Buy window you opened yourself (any quantity) is never confirmed by the key.
      local mine = self.popupBuy
      if not (mine and mine.id == id) then return "popup", id, nil, cap, kind, itemKey end
      local money = (GetMoney and GetMoney()) or 0
      local total = q.total
      if q.unit <= cap and total and total <= cap * math.max(mine.qty or 1, 1) and total <= money then
        return "confirm", id, q.unit, cap, kind, itemKey
      end
      return "moved", id, q.unit, cap, kind, itemKey
    end
    return "popup", id, nil, cap, kind, itemKey
  end

  -- Guard active direct commodity purchase (awaiting quote or purchase confirmation).
  if self.activeBuy then
    if now - self.activeBuy.t < self.PENDING_TIMEOUT then
      return "quoting", id, self.activeBuy.expectedUnit, cap, kind, itemKey
    end
    self.activeBuy = nil
    if _G.C_AuctionHouse and _G.C_AuctionHouse.CancelCommoditiesPurchase then
      pcall(_G.C_AuctionHouse.CancelCommoditiesPurchase)
    end
    self.quietUntil = now + self.QUIET
  end
  if self.quietUntil and now < self.quietUntil then
    return "quoting", id, nil, cap, kind, itemKey
  end
  -- the Ladder's own purchase on its way: this key starts nothing until it's done
  if FI.Ladder and FI.Ladder.order then return "ladder", id, nil, cap, kind, itemKey end
  if self.confirming then
    if now - self.confirming.t < self.PENDING_TIMEOUT then
      return "confirming", id, self.confirming.unit, cap, kind, itemKey
    end
    self.confirming = nil
  end

  local p = self.pending
  if p and p.id == id and now - p.t < self.PENDING_TIMEOUT then
    return "waiting", id, nil, cap, kind, itemKey
  end
  local qd = self.queued
  if qd and qd.id == id and now - qd.t < self.PENDING_TIMEOUT then
    return "queued", id, nil, cap, kind, itemKey
  end
  if p then self.pending = nil end

  -- Check fresh C_AuctionHouse data BEFORE Blizzard's LoadingSpinner so a lagging
  -- spinner frame never blocks an already-received listing from buying.
  local fresh = self.freshAt[id] and now - self.freshAt[id] <= self.FRESH
  if kind == "item" then
    local price, _, auctionID = self:Cheapest(id, "item", itemKey)
    if fresh and price and auctionID and price <= cap then
      if price > ((GetMoney and GetMoney()) or 0) then
        return "nomoney", id, price, cap, kind, itemKey
      end
      return "buy_item", id, price, cap, kind, itemKey
    end
    local f = itemBuyFrame()
    if loading(f) and not self:Stuck(id, now) then return "waiting", id, nil, cap, kind, itemKey end
    if not searchReady() then return "throttled", id, fresh and price or nil, cap, kind, itemKey end
    return "refresh", id, fresh and price or nil, cap, kind, itemKey
  end

  -- Commodity view
  if self:Mode() == "direct" and _G.C_AuctionHouse and _G.C_AuctionHouse.StartCommoditiesPurchase then
    local qty, cheapest = self:BuyableUnderCap(id, cap)
    if fresh and qty > 0 and cheapest and cheapest <= cap then
      return "buy_direct", id, cheapest, cap, kind, itemKey
    end
    local f = commodityBuyFrame()
    if loading(f) and not self:Stuck(id, now) then return "waiting", id, nil, cap, kind, itemKey end
    local rawPrice = self:Cheapest(id, "commodity")
    if not searchReady() then return "throttled", id, fresh and rawPrice or nil, cap, kind, itemKey end
    return "refresh", id, fresh and rawPrice or nil, cap, kind, itemKey
  end

  local f = commodityBuyFrame()
  if loading(f) and not self:Stuck(id, now) then return "waiting", id, nil, cap, kind, itemKey end
  local price = self:Cheapest(id, "commodity")
  if fresh and price and price <= cap then return "buy", id, price, cap, kind, itemKey end
  if not searchReady() then return "throttled", id, fresh and price or nil, cap, kind, itemKey end
  return "refresh", id, fresh and price or nil, cap, kind, itemKey
end

-- Called directly from AXTBuy's OnClick (a hardware event).
function Q:Press()
  local now = GetTime()
  -- with no Buy window open, an earlier press's popup never opened (or closed): a Buy
  -- window that opens later isn't the key's to confirm
  if not popupOpen() then self.popupBuy = nil end
  local step, id, price, cap, kind, itemKey = self:Decide(now)
  local popupQty
  local freshMs = (id and self.freshAt[id]) and math.floor((now - self.freshAt[id]) * 1000) or -1
  if FI.Log then
    FI:Log("QB", "PRESS step=%s kind=%s id=%s cap=%s freshMs=%d ready=%s rows=[%s]",
      tostring(step), tostring(kind or "-"), tostring(id or "-"),
      cap and FI.Money(cap) or "-", freshMs, tostring(searchReady()),
      id and topRowsSummary(id, kind, itemKey) or "-")
  end

  if step == "refresh" then
    local sent
    if self:Stuck(id, now) then
      local ls = self.loadingSince
      ls.tries, ls.t = ls.tries + 1, now
      sent = resendSearch(id, kind, itemKey, ls.tries)
    else
      sent = sendRefresh(id, kind, itemKey)
    end
    if sent then
      self.pending = { id = id, kind = kind, key = itemKey, t = now }
    else
      step = "norefresh"
      if FI.Log then FI:Log("QB", "REFRESH_FAILED id=%s kind=%s", tostring(id), tostring(kind)) end
    end

  elseif step == "throttled" then
    self.queued = { id = id, kind = kind, key = itemKey, t = now }
    step = "queued"

  elseif step == "dismiss" then
    self.quote = nil
    self.freshAt[id] = nil
    self.queued = { id = id, kind = kind, key = itemKey, t = now }

  elseif step == "buy_direct" then
    -- Direct 1-press commodity sweep: hardware event starts purchase,
    -- COMMODITY_PRICE_UPDATED auto-confirms in 0ms with no BuyDialog.
    -- (the total is what the status line showed you: the quote may not come to more)
    local qty, cheapest, highest, totalCost = self:BuyableUnderCap(id, cap)
    local CA = _G.C_AuctionHouse
    if qty > 0 and CA and CA.StartCommoditiesPurchase then
      self.freshAt[id] = nil
      self.activeBuy = { id = id, qty = qty, cap = cap, expectedUnit = cheapest, highestUnit = highest,
        expectedTotal = totalCost, t = now }
      local ok, err = pcall(CA.StartCommoditiesPurchase, id, qty)
      if FI.Log then
        FI:Log("QB", "START_COMMODITY id=%d qty=%d lo=%s hi=%s cap=%s ok=%s%s",
          id, qty, cheapest and FI.Money(cheapest) or "-", highest and FI.Money(highest) or "-",
          FI.Money(cap), tostring(ok), not ok and (" err=" .. tostring(err)) or "")
      end
      if not ok then
        self.activeBuy = nil
        step = "buy_failed"
      end
    else
      step = "refresh"
    end

  elseif step == "buy_item" then
    -- Direct 1-press non-commodity buyout via C_AuctionHouse.PlaceBid (no StaticPopup).
    local buyout, _, auctionID = self:Cheapest(id, "item", itemKey)
    local CA = _G.C_AuctionHouse
    if buyout and auctionID and buyout <= cap and CA and CA.PlaceBid then
      self.freshAt[id] = nil
      local ok, err = pcall(CA.PlaceBid, auctionID, buyout)
      if FI.Log then
        FI:Log("QB", "PLACE_BID id=%d aid=%s buyout=%s cap=%s ok=%s%s",
          id, tostring(auctionID), FI.Money(buyout), FI.Money(cap), tostring(ok),
          not ok and (" err=" .. tostring(err)) or "")
      end
      if ok then
        -- The buyout is on its way, not done: wait for the game's answer before saying
        -- "Bought" or sending any search (a search now would make the server fail it).
        self.bidding = { id = id, aid = auctionID, buyout = buyout, cap = cap, key = itemKey, t = now }
        self.buying = now
        FI:Print("Buying %s for %s (cap %s)...",
          FI:ItemLink(id) or tostring(id), FI.Money(buyout, true), FI.Money(cap, true))
      else
        step = "buy_failed"
      end
    else
      step = "refresh"
    end

  elseif step == "buy" then
    -- Legacy popup mode
    -- (the popup becomes the key's own, Q.popupBuy, only once UI/QuickBuy.lua has armed
    -- the row and Buy buttons that open it: see Q:ArmedPopup)
    self.quote = nil
    local _, qty = self:Cheapest(id, "commodity")
    popupQty = qty
    FI:Print("Buy ready: %s x%s at %s each (your cap %s). Confirm in the popup.",
      FI:ItemLink(id) or tostring(id), qty and FI.Number(qty) or "?", FI.Money(price, true), FI.Money(cap, true))
  end

  self.last = { step = step, id = id, price = price, cap = cap, t = now, qty = popupQty }
  FI:Fire("FI_QUICKBUY", step)
  return step, id, price, cap
end

-- The key armed the buttons that open the Buy popup for its "buy" step: that popup, for
-- that quantity, is the one a later press may confirm.
function Q:ArmedPopup()
  local l = self.last
  if l and l.step == "buy" and l.id then self.popupBuy = { id = l.id, qty = l.qty } end
end

-- The listing a row on screen shows, read from the row itself, never by its place:
-- the list reuses its row frames as it scrolls, so the 3rd frame isn't always the
-- 3rd listing.
local function rowData(r)
  if not r then return nil end
  local d = r.rowData
  if not d and r.GetElementData then
    local ok, e = pcall(r.GetElementData, r)
    d = ok and e or nil
  end
  return type(d) == "table" and d or nil
end

-- Legacy popup mode targets (unused in direct mode): the row showing the cheapest
-- listing you can buy, found by its price among the rows on screen, and the Buy
-- button that opens the game's confirmation. No row showing it: nothing to click.
function Q:Targets()
  local f = commodityBuyFrame()
  if not f then return nil end
  local id = self:CurrentItem()
  local unit = self:Cheapest(id, "commodity")
  local row
  local box = f.ItemList and f.ItemList.ScrollBox
  local ok, frames = false, nil
  if box and box.GetFrames then ok, frames = pcall(box.GetFrames, box) end
  if unit and ok and frames then
    local best
    for _, fr in ipairs(frames) do
      local d = rowData(fr)
      local shown = not fr.IsShown or fr:IsShown()
      if shown and d and d.unitPrice and d.unitPrice <= unit and (not d.itemID or d.itemID == id)
        and (not best or d.unitPrice > best) then
        row, best = fr, d.unitPrice
      end
    end
  end
  local btn = f.BuyDisplay and f.BuyDisplay.BuyButton
  return row, btn
end

FI:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, id)
  if not id then return end
  local now = GetTime()
  local rtt = (Q.pending and Q.pending.id == id) and math.floor((now - Q.pending.t) * 1000) or -1
  Q.freshAt[id] = now
  if Q.pending and Q.pending.id == id then Q.pending = nil end
  if Q.queued and Q.queued.id == id then Q.queued = nil end
  if FI.Log and Q:Caps()[id] then
    local cap = Q:Caps()[id]
    local qty, lo = Q:BuyableUnderCap(id, cap)
    FI:Log("QB", "RESULTS commodity id=%d rttMs=%d underCapQty=%d lo=%s cap=%s rows=[%s]",
      id, rtt, qty, lo and FI.Money(lo) or "-", FI.Money(cap), topRowsSummary(id, "commodity", nil))
  end
  FI:Fire("FI_QUICKBUY", "results")
end)

FI:On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
  local id = itemKey and itemKey.itemID
  if not id then return end
  local now = GetTime()
  local rtt = (Q.pending and Q.pending.id == id) and math.floor((now - Q.pending.t) * 1000) or -1
  Q.freshAt[id] = now
  if Q.pending and Q.pending.id == id then Q.pending = nil end
  if Q.queued and Q.queued.id == id then Q.queued = nil end
  if FI.Log and Q:Caps()[id] then
    FI:Log("QB", "RESULTS item id=%d rttMs=%d cap=%s rows=[%s]",
      id, rtt, FI.Money(Q:Caps()[id]), topRowsSummary(id, "item", itemKey))
  end
  FI:Fire("FI_QUICKBUY", "results")
end)

FI:On("FI_AH_CLOSED", function()
  if Q.activeBuy and _G.C_AuctionHouse and _G.C_AuctionHouse.CancelCommoditiesPurchase then
    pcall(_G.C_AuctionHouse.CancelCommoditiesPurchase)
  end
  Q.pending, Q.queued, Q.quote, Q.activeBuy, Q.confirming, Q.buying = nil, nil, nil, nil, nil, nil
  Q.bidding, Q.popupBuy = nil, nil
end)

-- The game refused a direct buy as a protected action (this client wants a real
-- click for it): nothing is on its way, so don't wait on it, and say what works.
local function blocked(_, addon, func)
  if addon ~= ADDON then return end
  local fn = tostring(func or "")
  if not (fn:find("CommoditiesPurchase", 1, true) or fn:find("PlaceBid", 1, true)) then return end
  local CA = _G.C_AuctionHouse
  if CA and CA.CancelCommoditiesPurchase then pcall(CA.CancelCommoditiesPurchase) end
  Q.activeBuy, Q.confirming, Q.buying, Q.bidding = nil, nil, nil, nil
  if Q.last then Q.last.step = "blocked" end
  if fn:find("PlaceBid", 1, true) then
    -- gear is bought outright on the press in both modes: popup mode doesn't help here
    FI:Print("The game blocked a direct gear buyout (%s): nothing was bought. Buy gear at the Auction House itself.", fn)
  else
    FI:Print("The game blocked a direct buy (%s): nothing was bought. Use popup mode: /axt quickbuy mode popup (it needs the 4-line macro, see /axt quickbuy).", fn)
  end
  FI:Fire("FI_QUICKBUY", "blocked")
end
FI:On("ADDON_ACTION_BLOCKED", blocked)
FI:On("ADDON_ACTION_FORBIDDEN", blocked)

-- however the purchase is confirmed (our key, a click on Buy Now, another addon)
if hooksecurefunc and _G.C_AuctionHouse and _G.C_AuctionHouse.ConfirmCommoditiesPurchase then
  hooksecurefunc(_G.C_AuctionHouse, "ConfirmCommoditiesPurchase", function() Q.buying = GetTime() end)
end

-- Server quote for an in-flight commodity purchase:
-- In direct mode, ConfirmCommoditiesPurchase requires NO hardware event, so we
-- confirm immediately (0ms) when unitPrice <= cap, or cancel & refresh if moved.
-- Is this quote the one for `b`? The event doesn't say which purchase it prices: one
-- for another quantity (another addon's, a Buy window you opened, the Ladder's) can't
-- be told apart except by its numbers, so a quote that can't be for b.qty units at the
-- prices seen is left alone (b then runs out and is cancelled; nothing is bought).
local function quoteFits(b, unit, total)
  if type(unit) ~= "number" or type(total) ~= "number" then return true end -- (judged below)
  return total <= unit * b.qty and total >= (b.expectedUnit or 0) * b.qty
end

FI:On("COMMODITY_PRICE_UPDATED", function(_, unit, total)
  local b = Q.activeBuy
  -- the Ladder's purchase, started after ours: the quote is most likely its, and ours is
  -- dropped (not cancelled: that would cancel the Ladder's)
  if b and FI.Ladder and FI.Ladder.order then
    Q.activeBuy = nil
    if Q.last then Q.last.step = "moved" end
    if FI.Log then FI:Log("QB", "QUOTE_LADDER id=%d qty=%d: dropped", b.id, b.qty) end
    FI:Fire("FI_QUICKBUY", "moved")
    return
  end
  -- Ours only while it can still be: a quote after PENDING_TIMEOUT, or with a Buy window
  -- open, is most likely for a Buy window you opened yourself. Ours is dropped (not
  -- cancelled: that would cancel yours) and never confirmed; the quote is the popup's.
  if b and (GetTime() - b.t >= Q.PENDING_TIMEOUT or popupOpen()) then
    Q.activeBuy = nil
    Q.quietUntil = GetTime() + Q.QUIET
    if FI.Log then FI:Log("QB", "QUOTE_LATE id=%d qty=%d: dropped, not confirmed", b.id, b.qty) end
    b = nil
  end
  if b and not quoteFits(b, unit, total) then
    if FI.Log then
      FI:Log("QB", "QUOTE_IGNORED id=%d qty=%d unit=%s total=%s: not this purchase's", b.id, b.qty,
        tostring(unit), tostring(total))
    end
    return
  end
  if b then
    Q.activeBuy = nil
    local now = GetTime()
    local quoteMs = math.floor((now - b.t) * 1000)
    local CA = _G.C_AuctionHouse
    local money = (GetMoney and GetMoney()) or 0
    -- the cap as it is now: lowered or cleared since the press, the lower one counts
    local cap = math.min(b.cap, Q:Caps()[b.id] or 0)
    local maxTotal = cap * b.qty
    -- unit is the max unit price of the quote; verify unit <= cap, and that the total
    -- is there, no more than the total you were shown, under cap*qty and affordable
    local shown = b.expectedTotal or maxTotal
    if type(unit) == "number" and unit <= cap and type(total) == "number" and total <= maxTotal
      and total <= shown and total <= money then
      Q.confirming = { id = b.id, qty = b.qty, unit = unit, total = total, t = now, startT = b.t }
      if Q.last then Q.last.step = "confirming" end
      local ok, err = false, "noApi"
      if CA and CA.ConfirmCommoditiesPurchase then
        ok, err = pcall(CA.ConfirmCommoditiesPurchase, b.id, b.qty)
        if not ok then
          Q.confirming = nil
          if CA.CancelCommoditiesPurchase then pcall(CA.CancelCommoditiesPurchase) end
        end
      end
      if FI.Log then
        FI:Log("QB", "QUOTE_CONFIRM id=%d qty=%d unit=%s total=%s cap=%s quoteMs=%d ok=%s%s",
          b.id, b.qty, FI.Money(unit), total and FI.Money(total) or "-", FI.Money(cap),
          quoteMs, tostring(ok), not ok and (" err=" .. tostring(err)) or "")
      end
      FI:Fire("FI_QUICKBUY", "confirming")
    else
      if CA and CA.CancelCommoditiesPurchase then pcall(CA.CancelCommoditiesPurchase) end
      if Q.last then Q.last.step = "moved" end
      local reason = (type(unit) ~= "number" and "badUnit")
        or (unit > cap and "unitOverCap")
        or (type(total) ~= "number" and "noTotal")
        or (total > money and "noMoney")
        or (total > shown and "totalOverShown")
        or "totalOverCap"
      if FI.Log then
        FI:Log("QB", "QUOTE_CANCEL reason=%s id=%d qty=%d unit=%s total=%s cap=%s money=%s quoteMs=%d",
          reason, b.id, b.qty, type(unit) == "number" and FI.Money(unit) or "?",
          total and FI.Money(total) or "-", FI.Money(cap), FI.Money(money), quoteMs)
      end
      if type(unit) == "number" and unit <= cap and type(total) == "number" and total > shown and total <= money then
        FI:Print("Skipped %s x%s: it came to %s, more than the %s shown.",
          FI:ItemLink(b.id) or tostring(b.id), FI.Number(b.qty), FI.Money(total, true), FI.Money(shown, true))
      else
        FI:Print("Skipped %s x%s: price moved to %s each (over cap %s).",
          FI:ItemLink(b.id) or tostring(b.id), FI.Number(b.qty),
          type(unit) == "number" and FI.Money(unit, true) or "?", FI.Money(cap, true))
      end
      Q:QueueRefresh(b.id, "commodity", nil, now)
      FI:Fire("FI_QUICKBUY", "moved")
    end
    return
  end

  -- Popup mode quote tracking
  Q.quote = type(unit) == "number" and { unit = unit, total = total } or nil
  FI:Fire("FI_QUICKBUY", "quote")
end)

FI:On("COMMODITY_PRICE_UNAVAILABLE", function()
  local b = Q.activeBuy
  if b then
    Q.activeBuy = nil
    local now = GetTime()
    local ms = math.floor((now - b.t) * 1000)
    local CA = _G.C_AuctionHouse
    if CA and CA.CancelCommoditiesPurchase then pcall(CA.CancelCommoditiesPurchase) end
    if Q.last then Q.last.step = "gone" end
    if FI.Log then
      FI:Log("QB", "QUOTE_UNAVAILABLE id=%d qty=%d ms=%d", b.id, b.qty, ms)
    end
    Q:QueueRefresh(b.id, "commodity", nil, now)
    FI:Fire("FI_QUICKBUY", "gone")
    return
  end
  Q.quote = nil
  FI:Fire("FI_QUICKBUY", "quote")
end)

-- A purchase went through (or failed): refresh immediately (no BuyDialog OnHide collision in direct mode).
local function afterPurchase(event)
  local c = Q.confirming
  local now = GetTime()
  Q.quote, Q.activeBuy, Q.confirming, Q.buying = nil, nil, nil, nil
  if FI.Log then
    local confMs = c and math.floor((now - c.t) * 1000) or -1
    local totalMs = (c and c.startT) and math.floor((now - c.startT) * 1000) or -1
    FI:Log("QB", "%s id=%s qty=%s confMs=%d totalMs=%d",
      tostring(event), c and tostring(c.id) or "-", c and tostring(c.qty) or "-", confMs, totalMs)
  end
  if c and event == "COMMODITY_PURCHASE_SUCCEEDED" then
    local avg = c.total and c.qty > 0 and math.floor(c.total / c.qty + 0.5) or c.unit
    FI:Print("Bought %s x%s at %s each%s.",
      FI:ItemLink(c.id) or tostring(c.id), FI.Number(c.qty), FI.Money(avg, true),
      c.total and (" (" .. FI.Money(c.total, true) .. " total)") or "")
  end
  local id, kind, key = Q:CurrentView()
  if id and Q:Caps()[id] then
    Q.freshAt[id] = nil
    Q:QueueRefresh(id, kind, key, now)
  end
  if Q.last then Q.last.step = event == "COMMODITY_PURCHASE_SUCCEEDED" and "bought" or "failed" end
  FI:Fire("FI_QUICKBUY", "purchase")
end
FI:On("COMMODITY_PURCHASE_SUCCEEDED", afterPurchase)
FI:On("COMMODITY_PURCHASE_FAILED", afterPurchase)

-- A direct gear buyout (PlaceBid) answered: say how it went, then refresh the list.
local function afterBid(ok, auctionID)
  local bid = Q.bidding
  if not bid then return end
  if ok and auctionID and bid.aid and auctionID ~= bid.aid then return end -- someone else's
  Q.bidding, Q.buying = nil, nil
  local now = GetTime()
  if FI.Log then
    FI:Log("QB", "BID_%s id=%d aid=%s ms=%d", ok and "DONE" or "FAILED", bid.id,
      tostring(bid.aid), math.floor((now - bid.t) * 1000))
  end
  if ok then
    FI:Print("Bought %s for %s (cap %s).",
      FI:ItemLink(bid.id) or tostring(bid.id), FI.Money(bid.buyout, true), FI.Money(bid.cap, true))
  else
    FI:Print("Couldn't buy %s: the game refused the buyout (sold already, or not enough gold).",
      FI:ItemLink(bid.id) or tostring(bid.id))
  end
  if Q.last then Q.last.step = ok and "bought" or "failed" end
  local id, kind, key = Q:CurrentView()
  if id and id == bid.id then
    Q.freshAt[id] = nil
    Q:QueueRefresh(id, kind, key, now)
  end
  FI:Fire("FI_QUICKBUY", "purchase")
end
FI:On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) afterBid(true, auctionID) end)
FI:On("AUCTION_HOUSE_SHOW_ERROR", function() afterBid(false) end)

-- Send a queued refresh the instant the AH throttle opens (event-driven + 20ms fallback).
function Q:SendQueued()
  local qd = self.queued
  if not qd then return end
  local now = GetTime()
  local curId = self:CurrentItem()
  if not FI.ahOpen or now - qd.t >= self.PENDING_TIMEOUT or curId ~= qd.id or popupOpen() or self.activeBuy or self.confirming then
    self.queued = nil
    FI:Fire("FI_QUICKBUY", "dropped")
    return
  end
  if not searchReady() or self:Buying(now) then return end
  self.queued = nil
  local waitMs = math.floor((now - qd.t) * 1000)
  if sendRefresh(qd.id, qd.kind, qd.key) then
    self.pending = { id = qd.id, kind = qd.kind, key = qd.key, t = now }
    if self.last then self.last.step = "refresh" end
    if FI.Log then FI:Log("QB", "QUEUED_REFRESH_SENT id=%d waitMs=%d", qd.id, waitMs) end
  end
  FI:Fire("FI_QUICKBUY", "sent")
end
FI:On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() Q:SendQueued() end)
local qtick = 0
-- (these two watchers only run while the AH is open: shown and hidden with it, below)
local queueWatch = CreateFrame("Frame")
queueWatch:Hide()
queueWatch:SetScript("OnUpdate", function(_, dt)
  if not Q.queued then return end
  qtick = qtick + dt
  if qtick < 0.02 then return end
  qtick = 0
  Q:SendQueued()
end)

-- Watch the open buy list: if it stays on "Searching..." for Q.STUCK seconds, retry cleanly.
function Q:WatchStuck()
  if self:Stalled(GetTime()) then return self:Unstick() end
  local id, kind, key = self:CurrentView()
  local f = kind == "item" and itemBuyFrame() or commodityBuyFrame()
  if not (id and f and loading(f)) then
    self.loadingSince = nil
    return
  end
  local now = GetTime()
  local ls = self.loadingSince
  if not ls or ls.id ~= id then
    self.loadingSince = { id = id, kind = kind, key = key, t = now, tries = 0 }
    return
  end
  if now - ls.t < self.STUCK or ls.tries >= self.MAX_RETRIES then return end
  if popupOpen() or self.activeBuy or self:Buying(now) or not searchReady() then return end
  ls.tries, ls.t = ls.tries + 1, now
  if resendSearch(id, kind, key, ls.tries) then
    self.pending = { id = id, kind = kind, key = key, t = now }
  end
  FI:Fire("FI_QUICKBUY", "retry")
end
local stick = 0
local stuckWatch = CreateFrame("Frame")
stuckWatch:Hide()
stuckWatch:SetScript("OnUpdate", function(_, dt)
  if not FI.ahOpen then
    Q.loadingSince = nil
    return
  end
  stick = stick + dt
  if stick < 0.25 then return end
  stick = 0
  Q:WatchStuck()
end)

FI:On("FI_AH_OPEN", function() queueWatch:Show(); stuckWatch:Show() end)
FI:On("FI_AH_CLOSED", function() queueWatch:Hide(); stuckWatch:Hide(); Q.loadingSince = nil end)

-- the item in the AH's sell view, if one is in the slot
local function sellItem()
  local ah = _G.AuctionHouseFrame
  if not (ah and C_Item and C_Item.GetItemID) then return nil end
  for _, key in ipairs({ "CommoditiesSellFrame", "ItemSellFrame" }) do
    local f = ah[key]
    if f and f:IsVisible() and f.GetItem then
      local ok, loc = pcall(f.GetItem, f)
      if ok and loc then
        local ok2, id = pcall(C_Item.GetItemID, loc)
        if ok2 and id then return id end
      end
    end
  end
end

-- "/axt quant 20": the quick-buy key only takes a listing/sweep of 20 or more.
function Q:SetMinQty(text)
  local arg = (text or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if arg == "" then
    local n = self:MinQty()
    FI:Print(n > 1 and "Quick buy requires %s or more units under your cap. /axt quant 1 takes any."
      or "Quick buy takes any quantity under your cap. /axt quant 20 skips smaller lots.", FI.Number(n))
    return
  end
  local n = (arg == "off" or arg == "clear" or arg == "any") and 1 or tonumber(arg:match("^x?(%d+)$"))
  if not n or n < 1 then
    FI:Print("Couldn't read that quantity. Try /axt quant 20, or /axt quant 1 for any size.")
    return
  end
  FI.settings.buyMinQty = n
  FI:Print(n > 1 and "Quick buy now requires at least %s units under your cap."
    or "Quick buy takes any quantity again.", FI.Number(n))
  FI:Fire("FI_QUICKBUY", "cap")
end

-- a word that is only gold, silver or copper amounts: "1g", "50s", "1g50s"
local function moneyWord(w)
  local l = w:lower()
  if not l:find("[gsc]$") then return false end
  return (l:gsub("[%d%.]+[gsc]", "")) == ""
end

-- "/axt buycap 1g50s": the cap for the item open at the AH (buy or sell view).
-- "/axt buycap Mageweave Cloth 2s50c" names the item, so it works from anywhere.
function Q:SetCap(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local id
  local itemText, last = text:match("^(.-)%s+(%S+)$")
  -- "[Dreamfoil] 1g 50s": a price with spaces is every amount word at the end (only the
  -- last one was read: a 50s cap)
  if itemText and moneyWord(last) then
    while moneyWord(itemText:match("(%S+)$") or "") do
      local word = itemText:match("(%S+)$")
      last = word .. last
      itemText = itemText:sub(1, #itemText - #word):gsub("%s+$", "")
    end
  end
  if itemText and itemText ~= "" then
    -- a link with other words next to it: one of them may be part of the price
    local extra = FI.Sell and FI.Sell.AroundLink and FI.Sell.AroundLink(itemText)
    if extra and extra ~= "" then
      FI:Print("Couldn't read \"%s\" next to the item, so the cap wasn't changed. Write it like 1g 50s, 1g50s or 75s.", extra)
      return
    end
    local named = FI:FindItem(itemText)
    if named then id, text = named, last end
  end
  id = id or self:CurrentItem() or sellItem()
  if not id then
    FI:Print("Open the item at the Auction House (Buy or Sell), or name it: /axt buycap Mageweave Cloth 2s50c")
    return
  end
  local caps = self:Caps()
  local arg = (text or ""):lower()
  if arg == "off" or arg == "clear" then
    caps[id] = nil
    FI:Print("No buy cap for %s now: the quick-buy key won't buy it.", FI:ItemLink(id) or id)
  elseif arg == "" then
    FI:Print("%s: buy cap %s. /axt buycap 1g50s sets it, /axt buycap off clears it.",
      FI:ItemLink(id) or id, caps[id] and FI.Money(caps[id], true) or "not set")
  else
    -- A bare number could mean gold, silver or copper, and a wrong guess is a cap
    -- 100 times too high: you have to say which.
    local bare = arg:gsub("%s+", "")
    if tonumber(bare) then
      FI:Print("Is that gold, silver or copper? Type /axt buycap %sg, %ss or %sc. The cap for %s wasn't changed.",
        bare, bare, bare, FI:ItemLink(id) or id)
      return
    end
    local copper = FI.ParseMoney(text)
    if not copper or copper <= 0 then
      FI:Print("Couldn't read that price. Try 1g50s, 75s or 40c.")
      return
    end
    caps[id] = copper
    FI:Print("%s: quick buy (%s) buys at %s each or less.", FI:ItemLink(id) or id, self:Mode(), FI.Money(copper, true))
  end
  -- a purchase the key started under the old cap is never confirmed under the new one:
  -- it's dropped (not cancelled: a Buy window may be yours), and the key waits a moment
  -- so its late quote can't confirm a new one
  local b = self.activeBuy
  if b and b.id == id and arg ~= "" then
    self.activeBuy = nil
    self.quietUntil = GetTime() + self.QUIET
  end
  FI:Fire("FI_QUICKBUY", "cap")
end
