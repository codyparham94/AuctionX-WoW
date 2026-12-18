-- Modified for AuctionX on 2026-12-12 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: AuctionX Looter floating overlay and merchant vendor button.
-- Compact, movable farming HUD showing gold/hour, elapsed timer, total / items / raw gold,
-- and a scrollable list of looted items priced with AuctionX's own AH prices.
-- Off by default: enable with /axt looter.
local FI = select(2, ...).Terminal

---@class AXT.LooterUI
local LU = {}
FI.LooterUI = LU

local W = FI.Widgets
local C = FI.colors

local WIDTH = 278
local COMPACT_H = 116
local FULL_H = 316
local ROW_H = 24
local VISIBLE_ROWS = 8
local VALUE_COL = W.MoneyColumn()

local SOURCE_LABEL = {
  worth = "AuctionX worth (usual price)",
  market = "AuctionX market price",
  suffix = "AuctionX suffix price",
  vendor = "Vendor sell price",
  disenchant = "Expected disenchant value (beats vendor price)",
}

local function setColor(fs, c)
  fs:SetTextColor(c[1], c[2], c[3])
end

-- "00:14:32" or "14:32"
local function clockText(sec)
  sec = math.max(0, math.floor(sec or 0))
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  local s = sec % 60
  if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
  return ("%02d:%02d"):format(m, s)
end

-- Save UIParent-relative TOPLEFT (no drift on scaled/ultrawide UIs, same math as BankValue)
local function savePosition(f)
  if f.SetUserPlaced then pcall(f.SetUserPlaced, f, false) end
  local left, top = f:GetLeft(), f:GetTop()
  if not left or not top or not FI.settings then return end
  local fScale = f.GetEffectiveScale and f:GetEffectiveScale()
  local uiScale = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()
  local ratio = (fScale and fScale > 0 and uiScale) and (uiScale / fScale) or 1
  local uiLeft = (UIParent and UIParent.GetLeft and UIParent:GetLeft() or 0) * ratio
  local uiTop = (UIParent and UIParent.GetTop and UIParent:GetTop() or UIParent:GetHeight() or 0) * ratio
  local x = math.floor(left - uiLeft + 0.5)
  local y = math.floor(top - uiTop + 0.5)
  FI.settings.looterPos = { x = x, y = y, moved = true }
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")

  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(18, 18)
  r.icon:SetPoint("LEFT", 6, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  r.value = W.MoneyCell(r, -6, VALUE_COL, 11)

  r.name = W.Text(r, 11, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
  r.name:SetPoint("RIGHT", r.value, "LEFT", -6, 0)
  r.name:SetJustifyH("LEFT")
  if r.name.SetWordWrap then r.name:SetWordWrap(false) end

  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    if x.link and GameTooltip.SetHyperlink then
      GameTooltip:SetHyperlink(x.link)
    elseif GameTooltip.SetItemByID then
      GameTooltip:SetItemByID(x.id)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("AuctionX Looter"), 1, 0.82, 0)
    local soft = C.soft
    local function line(a, b, col)
      col = col or C.text
      GameTooltip:AddDoubleLine(FI.Tr(a), FI.Tr(b), soft[1], soft[2], soft[3], col[1], col[2], col[3])
    end
    line("Looted", "x" .. FI.Number(x.qty))
    line("Each", x.unit > 0 and FI.Coins(x.unit) or "no price", x.unit > 0 and C.text or C.muted)
    line("Source", SOURCE_LABEL[x.source] or "No AuctionX or vendor price", C.muted)
    local sum = LU.lastSummary
    local share = (sum and sum.total > 0 and x.total > 0) and ("  (%d%%)"):format(math.floor(x.total / sum.total * 100 + 0.5)) or ""
    line("Session total", FI.Coins(x.total) .. share, C.gold)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("|cff9e998fClick: find on AH. Right-click: profile. Shift-click: link.|r"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if not x then return end
    if IsModifiedClick("CHATLINK") then
      local link = x.link or FI:ItemLink(x.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      if FI.ChartTab and FI.UI then
        FI.ChartTab.view = "Profile"
        FI.UI:ShowItem(x.id)
      end
    elseif FI.DealsTab and FI.DealsTab.FindOnAH then
      FI.DealsTab:FindOnAH(x.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local x = LU.rows and LU.rows[i]
  r.row = x
  if not x then return end
  r.icon:SetTexture(FI:ItemIcon(x.id))
  local label = x.qty > 1 and (x.name .. " |cff9e998fx" .. x.qty .. "|r") or x.name
  r.name:SetText(label)
  local qc = x.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[x.quality]
  if qc then
    r.name:SetTextColor(qc.r, qc.g, qc.b)
  else
    setColor(r.name, C.text)
  end
  r.value:SetMoney(x.total)
  setColor(r.value, x.total > 0 and ((x.source == "vendor" or x.source == "disenchant") and C.soft or C.text) or C.muted)
end

function LU:Place()
  local f = self.frame
  if not f then return end
  f:ClearAllPoints()
  local p = FI.settings and FI.settings.looterPos
  if p and p.moved and p.x and p.y then
    f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", p.x, p.y)
  else
    f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -180)
  end
end

function LU:Build()
  if self.frame then return self.frame end
  local LT = FI.Looter

  local f = W.Box(UIParent, W.win95 and C.window or C.bg, C.gold, 0.94)
  f:SetSize(WIDTH, FULL_H)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  self.frame = f
  self:Place()

  -- Draggable title bar
  local bar = CreateFrame("Frame", nil, f)
  bar:SetPoint("TOPLEFT", 2, -2)
  bar:SetPoint("TOPRIGHT", -2, -2)
  bar:SetHeight(24)
  bar:EnableMouse(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", function()
    GameTooltip_Hide()
    f:StartMoving()
  end)
  bar:SetScript("OnDragStop", function()
    f:StopMovingOrSizing()
    savePosition(f)
  end)
  local barBg = W.Tex(bar, W.win95 and C.band or C.side, W.win95 and 1 or 0.75, "BACKGROUND")
  barBg:SetAllPoints()

  local title = W.Text(bar, 12, W.win95 and C.bandText or C.gold, nil, nil, true)
  if W.win95 then title.raw = true; setColor(title, C.bandText) end
  title:SetPoint("LEFT", 8, 0)
  title:SetText(FI.Tr("AuctionX Looter"))
  self.title = title

  local closeBtn = W.Button(bar, "X", 20, 18, "ghost")
  closeBtn:SetPoint("RIGHT", -3, 0)
  closeBtn:SetScript("OnClick", function() LT:SetEnabled(false) end)

  local optsBtn = W.Button(bar, "Opts", 36, 18, "ghost")
  optsBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
  -- AuctionX: no Settings page; the button prints the /axt looter options
  optsBtn:SetScript("OnClick", function() LT:Command("") end)
  optsBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(FI.Tr("AuctionX Looter options: prints the /axt looter commands"))
    GameTooltip:Show()
  end)
  optsBtn:SetScript("OnLeave", GameTooltip_Hide)

  local foldBtn = W.Button(bar, "-", 20, 18, "ghost")
  foldBtn:SetPoint("RIGHT", optsBtn, "LEFT", -2, 0)
  foldBtn:SetScript("OnClick", function()
    if FI.settings then FI.settings.looterCollapsed = not FI.settings.looterCollapsed end
    LU:ApplyLayout()
  end)
  foldBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(FI.Tr("Show or hide the looted items list"))
    GameTooltip:Show()
  end)
  foldBtn:SetScript("OnLeave", GameTooltip_Hide)
  self.foldBtn = foldBtn

  -- KPI summary block (GPH, timer, total / items / raw)
  local kpi = CreateFrame("Frame", nil, f)
  kpi:SetPoint("TOPLEFT", 8, -30)
  kpi:SetPoint("TOPRIGHT", -8, -30)
  kpi:SetHeight(50)
  kpi:EnableMouse(true)
  kpi:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(FI.Tr("AuctionX Looter  ·  " .. FI:MarketName()))
    GameTooltip:AddLine(FI.Tr("Pricing: " .. (SOURCE_LABEL[LT:PriceMode()] or LT:PriceMode()) .. (LT:UseCut() and (" (less " .. FI:CutText() .. " AH cut)") or "")), 0.85, 0.85, 0.85, true)
    if LT:FloorMode() == "disenchant" then
      GameTooltip:AddLine(FI.Tr("Gear is never valued below the higher of its vendor price and its expected disenchant value. Grey and Bind-on-Pickup items use that; items with no AH price fall back to it."), 0.72, 0.72, 0.72, true)
    else
      GameTooltip:AddLine(FI.Tr("Poor (grey) and Bind-on-Pickup items always use vendor price; items with no AH price fall back to vendor."), 0.72, 0.72, 0.72, true)
    end
    GameTooltip:AddLine(FI.Tr("|cff9e998fDrag the title bar to move. /axt looter help for commands.|r"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  kpi:SetScript("OnLeave", GameTooltip_Hide)

  self.gphText = W.Text(kpi, 14, C.gold, true, nil, true)
  self.gphText:SetPoint("TOPLEFT", 2, 0)
  self.gphText:SetJustifyH("LEFT")

  self.clockText = W.Text(kpi, 13, C.muted, true)
  self.clockText:SetPoint("TOPRIGHT", -2, -1)
  self.clockText:SetJustifyH("RIGHT")

  self.statsText = W.Text(kpi, 11, C.soft, true)
  self.statsText:SetPoint("TOPLEFT", 2, -22)
  self.statsText:SetPoint("RIGHT", -2, 0)
  self.statsText:SetJustifyH("LEFT")

  self.subText = W.Text(kpi, 10, C.muted, true)
  self.subText:SetPoint("TOPLEFT", 2, -37)
  self.subText:SetPoint("RIGHT", -2, 0)
  self.subText:SetJustifyH("LEFT")

  -- Controls bar: Start/Pause, Reset, Price source cycle
  local ctrl = CreateFrame("Frame", nil, f)
  ctrl:SetPoint("TOPLEFT", 8, -84)
  ctrl:SetPoint("TOPRIGHT", -8, -84)
  ctrl:SetHeight(24)

  local startBtn = W.Button(ctrl, "Start", 64, 22, "pill")
  startBtn:SetPoint("LEFT", 0, 0)
  startBtn:SetScript("OnClick", function() LT:ToggleTimer() end)
  self.startBtn = startBtn

  local resetBtn = W.Button(ctrl, "Reset", 58, 22, "pill")
  resetBtn:SetPoint("LEFT", startBtn, "RIGHT", 6, 0)
  resetBtn:SetScript("OnClick", function() LT:Reset() end)
  self.resetBtn = resetBtn

  local priceBtn = W.Button(ctrl, "Worth", 88, 22, "pill")
  priceBtn:SetPoint("RIGHT", 0, 0)
  priceBtn:SetScript("OnClick", function() LT:CyclePriceMode() end)
  priceBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(FI.Tr("AuctionX price source"))
    GameTooltip:AddLine(FI.Tr("Click to switch: Worth (usual AH price) -> Market (current AH) -> Vendor."), 0.85, 0.85, 0.85, true)
    GameTooltip:Show()
  end)
  priceBtn:SetScript("OnLeave", GameTooltip_Hide)
  self.priceBtn = priceBtn

  -- Looted items list (hidden when collapsed)
  local listBox = W.Box(f, C.panel, C.border)
  listBox:SetPoint("TOPLEFT", 8, -112)
  listBox:SetPoint("BOTTOMRIGHT", -8, 8)
  self.listBox = listBox

  local holder = CreateFrame("Frame", nil, listBox)
  holder:SetPoint("TOPLEFT", 2, -2)
  holder:SetPoint("BOTTOMRIGHT", -2, 2)
  self.list = W.List(holder, VISIBLE_ROWS, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)

  self.emptyText = W.Text(listBox, 11, C.muted)
  self.emptyText:SetPoint("CENTER", 0, 0)
  self.emptyText:SetJustifyH("CENTER")
  self.emptyText:SetText(FI.Tr("Loot items or gold to start."))

  -- Throttled 0.5s tick ONLY while visible and running
  local acc = 0
  f:SetScript("OnUpdate", function(_, dt)
    if not LT:IsRunning() then acc = 0; return end
    acc = acc + (dt or 0)
    if acc < 0.5 then return end
    acc = 0
    LU:UpdateClock()
  end)

  f:Hide()
  self:ApplyLayout()
  return f
end

function LU:ApplyLayout()
  local f = self.frame
  if not f then return end
  local collapsed = FI.settings and FI.settings.looterCollapsed == true
  f:SetHeight(collapsed and COMPACT_H or FULL_H)
  self.listBox:SetShown(not collapsed)
  if self.foldBtn and self.foldBtn.SetLabel then
    self.foldBtn:SetLabel(collapsed and "+" or "-")
  elseif self.foldBtn and self.foldBtn.SetText then
    self.foldBtn:SetText(collapsed and "+" or "-")
  end
  if not collapsed and self.list then
    self.list:Fit()
    self.list:Refresh()
  end
end

-- Fast path: updates timer & GPH without rebuilding/sorting item rows
function LU:UpdateClock()
  if not self.frame or not self.frame:IsShown() then return end
  local LT = FI.Looter
  local sum = self.lastSummary
  if not sum then return self:Refresh() end
  local elapsed = LT:Elapsed()
  local gph = elapsed > 0 and math.floor(sum.total * 3600 / elapsed + 0.5) or 0
  self.gphText:SetText(FI.Coins(gph) .. FI.Tr("/hr"))
  self.clockText:SetText(clockText(elapsed))
  setColor(self.clockText, LT:IsRunning() and C.up or C.muted)
end

function LU:Refresh()
  if not self.frame then return end
  local LT = FI.Looter
  local sum = LT:Summary()
  self.lastSummary = sum
  self.rows = sum.rows
  VALUE_COL:Fit(sum.rows, "total")

  self.gphText:SetText(FI.Coins(sum.gph) .. FI.Tr("/hr"))
  setColor(self.gphText, sum.gph > 0 and C.gold or C.muted)

  self.clockText:SetText(clockText(sum.elapsed))
  setColor(self.clockText, sum.running and C.up or C.muted)

  self.statsText:SetText(FI.Tr("Total: ") .. FI.Coins(sum.total) .. "   " .. FI.Tr("Raw: ") .. FI.Coins(sum.rawGold))
  local items = FI.Tr("Items: ") .. FI.Coins(sum.itemsValue) .. (" (%d)"):format(sum.itemCount)
  -- (only once a trade has moved gold, so the line stays short otherwise)
  if (sum.tradeGold or 0) ~= 0 then items = items .. "   " .. FI.Tr("Trades: ") .. FI.Coins(sum.tradeGold) end
  self.subText:SetText(items)

  local startLabel = sum.running and "Pause" or (sum.elapsed > 0 and "Resume" or "Start")
  if self.startBtn.SetLabel then self.startBtn:SetLabel(startLabel)
  elseif self.startBtn.SetText then self.startBtn:SetText(FI.Tr(startLabel)) end
  if self.startBtn.SetSelected then self.startBtn:SetSelected(sum.running) end

  local modeLabel = LT.PRICE_LABELS[LT:PriceMode()] or "Worth"
  if self.priceBtn.SetLabel then self.priceBtn:SetLabel(modeLabel)
  elseif self.priceBtn.SetText then self.priceBtn:SetText(FI.Tr(modeLabel)) end

  self.emptyText:SetShown(#sum.rows == 0)
  self.list:SetCount(#sum.rows)
end

function LU:Show()
  self:Build()
  self:ApplyLayout()
  self:Refresh()
  self.frame:Show()
  self:RefreshVendorButton()
end

function LU:Hide()
  if self.frame then self.frame:Hide() end
  if self.vendorBtn then self.vendorBtn:Hide() end
  GameTooltip_Hide()
end

-- ---------------------------------------------------------------------------
-- Safe "Sell Greys" button on MerchantFrame (up to 12 items per click)
-- ---------------------------------------------------------------------------
function LU:RefreshVendorButton()
  local LT = FI.Looter
  local mf = _G.MerchantFrame
  if not (LT:VendorButtonEnabled() and mf and mf:IsShown()) then
    if self.vendorBtn then self.vendorBtn:Hide() end
    return
  end
  if not self.vendorBtn then
    local b = W.Button(mf, "Sell Greys", 92, 22, "pill")
    b:SetPoint("TOPRIGHT", mf, "TOPRIGHT", -34, -28)
    b:SetScript("OnClick", function()
      local sold, earned, left = LT:SellGreys()
      if sold > 0 then
        FI:Print("AuctionX Looter sold %d grey item%s for %s%s.",
          sold, sold == 1 and "" or "s", FI.Coins(earned),
          left > 0 and (" (" .. left .. " more left; click again)") or "")
      end
      C_Timer.After(0.2, function() LU:RefreshVendorButton() end)
    end)
    b:SetScript("OnEnter", function(self)
      local n, val = LT:GreySummary()
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(FI.Tr("AuctionX Looter: Sell Greys"))
      if n > 0 then
        GameTooltip:AddLine(FI.Tr(("%d grey stack%s worth %s."):format(n, n == 1 and "" or "s", FI.Coins(val))), 0.9, 0.9, 0.9)
        GameTooltip:AddLine(FI.Tr("Sells up to 12 stacks per click so buyback always covers them."), 0.72, 0.72, 0.72, true)
      else
        GameTooltip:AddLine(FI.Tr("No grey items in your bags."), 0.72, 0.72, 0.72)
      end
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    self.vendorBtn = b
  end
  local n = LT:GreySummary()
  local label = n > 0 and ("Sell Greys (" .. n .. ")") or "Sell Greys"
  if self.vendorBtn.SetLabel then self.vendorBtn:SetLabel(label)
  elseif self.vendorBtn.SetText then self.vendorBtn:SetText(FI.Tr(label)) end
  self.vendorBtn:SetEnabled(n > 0)
  self.vendorBtn:Show()
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
FI:On("FI_LOOTER_CHANGED", function()
  if LU.frame and LU.frame:IsShown() then LU:Refresh() end
  LU:RefreshVendorButton()
end)

for _, ev in ipairs({ "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED", "FI_ITEM_LOADED" }) do
  FI:On(ev, function()
    if LU.frame and LU.frame:IsShown() then
      FI:Debounce("looterRefresh", 0.25, function()
        if LU.frame and LU.frame:IsShown() then LU:Refresh() end
      end)
    end
  end)
end

FI:On("MERCHANT_SHOW", function() LU:RefreshVendorButton() end)
FI:On("MERCHANT_CLOSED", function() if LU.vendorBtn then LU.vendorBtn:Hide() end end)
FI:On("BAG_UPDATE_DELAYED", function()
  if _G.MerchantFrame and _G.MerchantFrame:IsShown() and FI.Looter:VendorButtonEnabled() then
    LU:RefreshVendorButton()
  end
end)
