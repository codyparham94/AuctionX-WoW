-- Modified for AuctionX on 2026-12-02, 2026-12-06, 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the quick-buy key's buttons and its status line at the AH.
-- Macro (the same shape as a hand-made AH buy macro):
--   /click AXTBuy
--   /click AXTBuyRow LeftButton 1
--   /click AXTBuyBtn LeftButton 1
--   /click AXTBuyOk LeftButton 1     (optional: the key also confirms the popup)
-- AXTBuy decides (FI.QuickBuy:Press). The secure proxies then click the cheapest
-- row and the game's Buy button when that press decided to buy, or the popup's Buy
-- Now button when it decided to confirm. One press never does both. (Popup mode only:
-- AuctionX never buys and confirms from one press.)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local Q = FI.QuickBuy

local function proxy(name)
  local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
  -- AnyDown only: prevents key-release on a later frame from double-triggering
  b:RegisterForClicks("AnyDown")
  b:Hide()
  return b
end
local rowBtn = proxy("AXTBuyRow")
local buyBtn = proxy("AXTBuyBtn")
local okBtn = proxy("AXTBuyOk")

local function arm(row, btn, ok)
  rowBtn:SetAttribute("type", row and "click" or nil)
  rowBtn:SetAttribute("clickbutton", row)
  buyBtn:SetAttribute("type", btn and "click" or nil)
  buyBtn:SetAttribute("clickbutton", btn)
  okBtn:SetAttribute("type", ok and "click" or nil)
  okBtn:SetAttribute("clickbutton", ok)
end

-- the Buy button (legacy popup mode): AHBuyC override if present, otherwise Blizzard's button
local function buyTarget(fallback)
  local own = _G.AHBuyC
  local t = own and own.GetAttribute and own:GetAttribute("clickbutton")
  if type(t) == "table" then return t, true end
  return fallback, false
end

local main = CreateFrame("Button", "AXTBuy", UIParent)
main:RegisterForClicks("AnyDown")
main:Hide()
local lastPress = -1
main:SetScript("OnClick", function()
  if InCombatLockdown() then return end
  local now = GetTime()
  if now == lastPress then return end
  lastPress = now
  arm(nil, nil, nil)
  local ok, step = pcall(Q.Press, Q)
  if not ok then return end
  -- Direct buys ("buy_direct", "buy_item") already executed inside Q:Press().
  -- Only legacy popup mode steps arm the secure proxy buttons.
  if step == "buy" then
    local row, fallback = Q:Targets()
    local btn = buyTarget(fallback)
    if IsModifiedClick and IsModifiedClick("CHATLINK") then
      -- with Shift held, clicking the row links the item in chat instead of picking
      -- it, so the game's Buy would go for its default quantity of 1
      FI:Print("Let go of Shift for the quick-buy key: with it held, the game won't pick the row and buys just 1.")
    elseif row and btn then
      arm(row, btn)
      -- (only now is the popup the key's own: after Shift or no button, a Buy window
      -- you open yourself must never be taken for it)
      Q:ArmedPopup()
    else
      Q.last.step = "nobutton"
      FI:Fire("FI_QUICKBUY", "nobutton")
    end
  elseif step == "confirm" then
    local confirm = Q:ConfirmTarget()
    if confirm then arm(nil, nil, confirm) end
  elseif step == "dismiss" then
    local okay = Q:OkayTarget()
    if okay then arm(nil, okay, nil) end
  end
end)

buyBtn:HookScript("PostClick", function()
  if not InCombatLockdown() then C_Timer.After(0, function() arm(nil, nil, nil) end) end
end)
okBtn:HookScript("PostClick", function()
  if okBtn:GetAttribute("clickbutton") then Q.quote = nil end
  if not InCombatLockdown() then C_Timer.After(0, function() arm(nil, nil, nil) end) end
end)

-- /axt quickbuy debug: inspect mode, current item, sweepable quantity and AH readiness
function Q:Debug()
  local id, kind, key = self:CurrentView()
  local cap = id and self:Caps()[id] or nil
  local CA = _G.C_AuctionHouse
  local ready = true
  if CA and CA.IsThrottledMessageSystemReady then
    local okR, r = pcall(CA.IsThrottledMessageSystemReady)
    if okR then ready = r end
  end
  FI:Print("Quick buy mode: %s; view: %s (id %s); cap: %s; AH ready: %s.",
    self:Mode(), kind or "none", id and tostring(id) or "none",
    cap and FI.Money(cap) or "not set", tostring(ready))
  if id and cap and kind == "commodity" then
    local qty, lo, hi, total = self:BuyableUnderCap(id, cap)
    FI:Print("Commodity sweep under cap: x%s (%s to %s, total %s).",
      FI.Number(qty), lo and FI.Money(lo) or "-", hi and FI.Money(hi) or "-", FI.Money(total))
  elseif id and kind == "item" then
    local price, _, auctionID = self:Cheapest(id, "item", key)
    FI:Print("Item cheapest buyout: %s (auctionID %s).", price and FI.Money(price) or "none", tostring(auctionID))
  end
  if self:Mode() == "popup" then
    local row, fallback = self:Targets()
    local btn, own = buyTarget(fallback)
    local function name(f) return f and (f.GetDebugName and f:GetDebugName() or tostring(f)) or "not found" end
    FI:Print("Legacy targets: row %s; Buy button %s%s.", name(row), name(btn), own and " (from AHBuyC)" or "")
  end
end

-- ---------------------------------------------------------------------------
-- Status line, under the Auction House window
-- ---------------------------------------------------------------------------
local status
local function statusText()
  local id, kind, key = Q:CurrentView()
  if not id then return nil end
  local cap = Q:Caps()[id]
  if not cap then return "no buy cap for this item (/axt buycap 1g50s)" end
  local last = Q.last
  local step = last and last.id == id and last.step
  local min = Q:MinQty()
  local capText = "cap " .. FI.Money(cap) .. (kind == "commodity" and min > 1 and (", min x" .. FI.Number(min)) or "")

  if Q.confirming and Q.confirming.id == id then
    return ("confirming x%s at %s each..."):format(FI.Number(Q.confirming.qty), FI.Money(Q.confirming.unit))
  end
  if Q:Buying() then return "buying..." end
  if Q:PopupOpen() then
    if Q:OkayTarget() then return "no longer available: press again to close and refresh" end
    if step == "moved" then return "price moved over cap: confirm or cancel in popup (" .. capText .. ")" end
    if step == "confirm" then return "buying..." end
    if Q.quote then return "buy ready: press again or click Buy Now (" .. capText .. ")" end
    return "buy ready: waiting for quote (" .. capText .. ")"
  end

  -- (only while it can still be priced: an older one is never confirmed, see QuickBuy.lua)
  local ab = Q.activeBuy
  if ab and ab.id == id and GetTime() - ab.t < Q.PENDING_TIMEOUT then
    return ("quoting x%s for instant confirm (%s)..."):format(FI.Number(Q.activeBuy.qty), capText)
  end

  if Q.quietUntil and GetTime() < Q.quietUntil then return "the last quote never came: a moment before the next buy..." end
  if FI.Ladder and FI.Ladder.order then return "the Ladder is buying: wait for it to finish (" .. capText .. ")" end
  if step == "blocked" and kind == "item" then return "the game blocked the gear buyout: buy gear at the AH itself (" .. capText .. ")" end
  if step == "blocked" then return "the game blocked the direct buy: use /axt quickbuy mode popup (" .. capText .. ")" end
  if step == "stalled" then return "the AH never priced that buy, so the popup was closed (nothing bought): press again (" .. capText .. ")" end
  if step == "failed" then return "someone bought it before you (the game's \"Internal auction error\"): nothing was bought, press for the next one (" .. capText .. ")" end
  if step == "gone" then return "that listing was gone before the buy went in: press again (" .. capText .. ")" end
  if step == "nomoney" then return "not enough gold for cheapest listing (" .. capText .. ")" end
  if step == "nobutton" then return "couldn't find the game's Buy button" end
  if step == "norefresh" then return "couldn't refresh the list" end
  if step == "buy_failed" then return "purchase blocked or failed: press to refresh (" .. capText .. ")" end

  local ls = Q.loadingSince
  if ls and ls.id == id and ls.tries > 0 then
    return ("search stalled: retrying %d of %d (%s)"):format(ls.tries, Q.MAX_RETRIES, capText)
  end
  if Q.pending and Q.pending.id == id then return "refreshing (" .. capText .. ")..." end
  if Q.queued and Q.queued.id == id then return "refresh queued: fires on AH ready (" .. capText .. ")" end

  -- READY only when the key would buy (what Q:Decide does), not when it would refresh
  local fresh = Q.freshAt[id] and GetTime() - Q.freshAt[id] <= Q.FRESH
  if fresh then
    local direct = kind == "commodity" and Q:Mode() == "direct"
    if direct then
      local qty, cheapest, _, total = Q:BuyableUnderCap(id, cap)
      if qty > 0 and cheapest then
        return ("READY: x%s under %s (from %s, %s in all) — press /click AXTBuy"):format(FI.Number(qty), capText,
          FI.Money(cheapest), FI.Money(total))
      end
    end
    local price, _, auctionID = Q:Cheapest(id, kind, key)
    if price then
      if price > cap then return ("cheapest %s, over %s: press to refresh"):format(FI.Money(price), capText) end
      local money = (GetMoney and GetMoney()) or 0
      if direct then
        -- under the cap, but not as many as your minimum, or not one you can afford
        return ("cheapest %s is under %s, but not enough of it you can buy: press to refresh"):format(FI.Money(price), capText)
      end
      if kind == "item" and not auctionID then return ("press to refresh (%s, %s)"):format(capText, Q:Mode()) end
      if kind == "item" and price > money then return "not enough gold for cheapest listing (" .. capText .. ")" end
      return ("READY: %s under %s — press /click AXTBuy"):format(FI.Money(price), capText)
    end
  end
  return ("press to refresh (%s, %s)"):format(capText, Q:Mode())
end

Q.StatusText = statusText

local function update()
  local ah = _G.AuctionHouseFrame
  if not ah then return end
  if not status then
    status = ah:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    status:SetPoint("TOPRIGHT", ah, "BOTTOMRIGHT", -8, -6)
    status:SetJustifyH("RIGHT")
  end
  local text = statusText()
  if text then
    status:SetText(FI.Tr("|cffffd100AuctionX quick buy:|r " .. text))
    status:Show()
  else
    status:Hide()
  end
end

FI:On("FI_QUICKBUY", function() FI:Debounce("quickbuyStatus", 0.04, update) end)
FI:On("FI_AH_OPEN", function() C_Timer.After(0.3, update) end)
local tick = 0
-- (runs only while the AH is open)
local ticker = CreateFrame("Frame")
ticker:Hide()
ticker:SetScript("OnUpdate", function(_, dt)
  if not FI.ahOpen then return end
  tick = tick + dt
  if tick < 0.5 then return end
  tick = 0
  update()
end)
FI:On("FI_AH_OPEN", function() ticker:Show() end)
FI:On("FI_AH_CLOSED", function() ticker:Hide() end)
