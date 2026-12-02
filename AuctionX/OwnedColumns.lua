-- AuctionX OwnedColumns: changes the columns of the auction house's own
-- Auctions tab (your listings). Bid Price is gone; next to Buyout Price come
--   Market  TSM market value per unit (else your usual price),
--   Lowest  the lowest listing of someone else (see Gap),
--   Gap     a green check when your unit price is the lowest, else how far
--           above it you are; the lowest comes from your latest search when it
--           is under 2 hours old, else TSM's lowest buyout (may be your own),
--   Total   quantity x unit buyout: what the whole listing sells for.
-- Read only: it sends no auction house queries.
local _, AX = ...

local FRESH = 2 * 3600

local function Commodity(info)
  local ki = C_AuctionHouse.GetItemKeyInfo and info.itemKey and C_AuctionHouse.GetItemKeyInfo(info.itemKey)
  if ki then
    return ki.isCommodity
  end
  -- not cached yet: stackable items are commodities
  local id = info.itemKey and info.itemKey.itemID
  local stack = id and select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
  return (stack or 1) > 1
end

-- Lowest unit price listed by someone else, and where it came from.
function AX.LowestOther(id, now)
  local l = AX.latest[id]
  if l and (now or time()) - l.t < FRESH then
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
  local mn = AX.TSM("dbminbuyout", id)
  if mn then
    return mn, "TSM"
  end
  if l then
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
end

-- Figures for one row of the Auctions tab (an OwnedAuctionInfo).
-- commodity: per-unit buyout (nil = work it out). Returns a table.
function AX.OwnedFigures(info, commodity)
  local id = info.itemKey and info.itemKey.itemID
  local q, b = info.quantity or 1, info.buyoutAmount
  if commodity == nil then
    commodity = Commodity(info)
  end
  local r = { id = id, q = q }
  if b then
    -- the game shows commodities per unit and other items per auction
    r.unit = (commodity or q <= 1) and b or b / q
    r.total = (commodity and q > 1) and b * q or b
  end
  if id then
    r.market = AX.TSM("dbmarket", id) or AX.Usual(id)
    r.lowest, r.from = AX.LowestOther(id)
  end
  if r.unit and r.lowest and r.lowest > 0 then
    r.gap = (r.unit - r.lowest) / r.lowest * 100
  end
  return r
end

local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"

-- Gap cell text: a green check when you are the lowest (or tied), else how
-- far above the lowest you are. Small gaps keep a decimal: 4s29c against 4s28c
-- is +0.2%, not 0%.
function AX.GapText(gap)
  if not gap then
    return "|cff555555-|r"
  end
  if gap <= 0 then
    local pct = -gap
    if pct < 0.05 then
      return CHECK
    end
    return CHECK .. (pct < 10 and (" |cff66ff66-%.1f%%|r"):format(pct) or (" |cff66ff66-%d%%|r"):format(pct + 0.5))
  end
  if gap < 10 then
    return ("|cffff6666+%.1f%%|r"):format(math.max(gap, 0.1))
  end
  return ("|cffff6666+%d%%|r"):format(gap + 0.5)
end

local function MoneyText(c)
  if not c then
    return "|cff555555-|r"
  end
  c = math.floor(c + 0.5)
  return GetMoneyString and GetMoneyString(c, true) or AX.Money(c)
end

---------------------------------------------------------------------------
-- Cells (template in OwnedColumns.xml): kind is "market", "lowest", "gap" or "total".
---------------------------------------------------------------------------
AuctionXOwnedCellMixin = {}

function AuctionXOwnedCellMixin:Init(_, kind)
  self.kind = kind
end

function AuctionXOwnedCellMixin:Populate(rowData)
  if self.kind == "chg" then -- Browse results: a BrowseResultInfo
    local ok, text = pcall(AX.ChangeText, rowData.itemKey and rowData.itemKey.itemID, rowData.minPrice)
    self.Text:SetText(ok and text or "")
    return
  end
  local ok, r = pcall(AX.OwnedFigures, rowData)
  if not ok then
    self.Text:SetText("")
    return
  end
  local sold = Enum.AuctionStatus and rowData.status == Enum.AuctionStatus.Sold
  self.Text:SetFontObject(sold and Number13FontGray or Number13FontWhite)
  if self.kind == "gap" then
    self.Text:SetText(sold and "" or AX.GapText(r.gap))
  else
    local v = self.kind == "market" and r.market or self.kind == "lowest" and r.lowest or r.total
    self.Text:SetText(MoneyText(v))
  end
end

---------------------------------------------------------------------------
-- The layout: Item | Buyout | Market | Lowest | Gap | Total | time left.
-- Drag the line at a column's left edge to resize it (the Item column takes
-- what is left); right-click a line to reset. Widths are saved.
---------------------------------------------------------------------------
local COLS = { -- key, default width, header (nil = the game's sortable header)
  { "buyout", 105 },
  { "market", 90, "Market" },
  { "lowest", 90, "Lowest" },
  { "gap", 70, "Gap" },
  { "total", 105, "Total" },
  { "time", 50 },
}
local MIN_W, MAX_W = 30, 300

local function Widths()
  local s = AX.db and AX.db.settings
  if not s then
    return {}
  end
  s.ownedCols = s.ownedCols or {}
  return s.ownedCols
end

function AX.OwnedColWidth(key)
  for _, c in ipairs(COLS) do
    if c[1] == key then
      local w = tonumber(Widths()[key]) or c[2]
      return math.max(MIN_W, math.min(MAX_W, w))
    end
  end
end

-- New width for a column whose left edge was dragged dx pixels to the right.
function AX.ResizeOwnedCol(key, dx)
  local w = math.max(MIN_W, math.min(MAX_W, AX.OwnedColWidth(key) - dx))
  Widths()[key] = math.floor(w + 0.5)
  return Widths()[key]
end

function AX.ResetOwnedCols()
  local s = AX.db and AX.db.settings
  if s then
    s.ownedCols = nil
  end
end

local Relayout -- set by AX.InstallOwnedColumns

local function CursorX()
  local x = GetCursorPosition()
  return x / UIParent:GetEffectiveScale()
end

local function Grip(header, key, list)
  local g = header.axGrip
  if not g then
    g = CreateFrame("Button", nil, header)
    g:SetWidth(9)
    g:SetPoint("TOP", header, "TOPLEFT", 0, 0)
    g:SetPoint("BOTTOM", header, "BOTTOMLEFT", 0, 0)
    g:SetFrameLevel(header:GetFrameLevel() + 5)
    g:RegisterForClicks("RightButtonUp")
    local line = g:CreateTexture(nil, "OVERLAY")
    line:SetColorTexture(1, 0.82, 0, 0.35)
    line:SetWidth(2)
    line:SetPoint("TOP", 0, -3)
    line:SetPoint("BOTTOM", 0, 3)
    g.line = line
    g:SetScript("OnEnter", function(self)
      self.line:SetColorTexture(1, 0.82, 0, 1)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine("Drag to resize the column")
      GameTooltip:AddLine("Right-click: reset all column widths", 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    g:SetScript("OnLeave", function(self)
      if not self.from then
        self.line:SetColorTexture(1, 0.82, 0, 0.35)
      end
      GameTooltip:Hide()
    end)
    g:SetScript("OnClick", function()
      AX.ResetOwnedCols()
      Relayout()
    end)
    g:SetScript("OnMouseDown", function(self, button)
      if button ~= "LeftButton" then
        return
      end
      self.from = CursorX()
      local lst = self.lst
      local guide = lst.axGuide
      if not guide then
        guide = lst:CreateTexture(nil, "OVERLAY")
        guide:SetColorTexture(1, 0.82, 0, 0.8)
        guide:SetWidth(2)
        lst.axGuide = guide
      end
      local base = self:GetCenter() - lst:GetLeft()
      local function Place()
        guide:ClearAllPoints()
        guide:SetPoint("TOPLEFT", lst, "TOPLEFT", base + CursorX() - self.from - 1, 0)
        guide:SetPoint("BOTTOMLEFT", lst, "BOTTOMLEFT", base + CursorX() - self.from - 1, 0)
      end
      Place()
      guide:Show()
      self:SetScript("OnUpdate", Place)
    end)
    g:SetScript("OnMouseUp", function(self, button)
      if button ~= "LeftButton" or not self.from then
        return
      end
      self:SetScript("OnUpdate", nil)
      if self.list.axGuide then
        self.list.axGuide:Hide()
      end
      local dx = CursorX() - self.from
      self.from = nil
      self.line:SetColorTexture(1, 0.82, 0, 0.35)
      if math.abs(dx) >= 1 then
        AX.ResizeOwnedCol(self.key, dx)
        Relayout()
      end
    end)
    header.axGrip = g
  end
  g.key, g.list = key, list
  g:SetShown(key ~= nil)
end

local function Build(owner, list, tb)
  local S = Enum.AuctionHouseSortOrder
  local W = AX.OwnedColWidth
  tb:SetColumnHeaderOverlap(2)
  tb:SetHeaderContainer(list:GetHeaderContainer())
  local cols = {}
  cols[#cols + 1] = { nil, tb:AddFillColumn(owner, 0, 1.0, 10, 0, S.Name, "AuctionHouseTableCellAuctionsItemDisplayTemplate") }
  for _, c in ipairs(COLS) do
    local key, col = c[1]
    if key == "buyout" then
      col = tb:AddFixedWidthColumn(owner, 0, W(key), 10, 0, S.Buyout, "AuctionHouseTableCellAllAuctionsBuyoutTemplate")
    elseif key == "time" then
      col = tb:AddFixedWidthColumn(owner, 0, W(key), 0, 10, S.TimeRemaining, "AuctionHouseTableCellTimeLeftTemplate")
    else
      col = tb:AddUnsortableFixedWidthColumn(owner, 0, W(key), key == "gap" and 4 or 10, 0, c[3], "AuctionXOwnedCellTemplate", key)
    end
    cols[#cols + 1] = { key, col }
  end
  for _, c in ipairs(cols) do
    local header = c[2] and c[2].headerFrame
    if header then
      pcall(Grip, header, c[1], list)
    end
  end
end

local function Layout(owner, list)
  return function(tb)
    local ok, err = pcall(Build, owner, list, tb)
    if not ok then -- fall back to the game's own columns
      AX.Print("could not change the Auctions tab columns: " .. tostring(err))
      tb:Reset()
      AuctionHouseTableBuilder.GetAllAuctionsLayout(owner, list)(tb)
    end
  end
end

local installed
function AX.InstallOwnedColumns()
  local af = type(AuctionHouseFrame) == "table" and AuctionHouseFrame.AuctionsFrame
  local list = type(af) == "table" and af.AllAuctionsList
  if installed or type(list) ~= "table" or not (list.SetTableBuilderLayout and list.GetHeaderContainer) then
    return installed
  end
  local tb = list.tableBuilder
  if tb and not (tb.AddUnsortableFixedWidthColumn and tb.AddFixedWidthColumn) then
    return false -- a different auction house UI: leave it alone
  end
  installed = true
  Relayout = function()
    list:SetTableBuilderLayout(Layout(af, list))
  end
  Relayout()
  return true
end

---------------------------------------------------------------------------
-- Browse results: a "7d %" column after the game's own ones. The lowest price
-- listed now against the item's usual price of the last 7 days (median of the
-- scans, else TSM market / your usual): green below usual, red above.
-- The game sets the Browse layout again on new results, so every layout it sets
-- is wrapped to add the column.
---------------------------------------------------------------------------
function AX.WeekChange(id, price)
  local usual = id and (AX.ScanUsual(id, 7) or AX.Usual(id))
  if price and usual and usual > 0 then
    return (price - usual) / usual * 100
  end
end

function AX.ChangeText(id, price)
  local pct = AX.WeekChange(id, price)
  if not pct then
    return "|cff555555-|r"
  end
  local color = pct < -0.5 and "66ff66" or pct > 0.5 and "ff6666" or "cccccc"
  local r = pct < 0 and -math.floor(-pct + 0.5) or math.floor(pct + 0.5)
  return ("|cff%s%+d%%|r"):format(color, r)
end

local browseInstalled
function AX.InstallBrowseColumn()
  local rf = type(AuctionHouseFrame) == "table" and AuctionHouseFrame.BrowseResultsFrame
  local list = type(rf) == "table" and rf.ItemList
  if browseInstalled or type(list) ~= "table" or not list.SetTableBuilderLayout then
    return browseInstalled
  end
  local tb = list.tableBuilder
  if tb and not tb.AddUnsortableFixedWidthColumn then
    return false
  end
  browseInstalled = true
  local wrapping
  local function Wrap(_, layout)
    if wrapping or type(layout) ~= "function" then
      return
    end
    wrapping = true
    list:SetTableBuilderLayout(function(b)
      layout(b)
      pcall(b.AddUnsortableFixedWidthColumn, b, rf, 0, 60, 4, 6, "7d %", "AuctionXOwnedCellTemplate", "chg")
    end)
    wrapping = false
  end
  hooksecurefunc(list, "SetTableBuilderLayout", Wrap)
  if AuctionHouseTableBuilder and AuctionHouseTableBuilder.GetBrowseListLayout then
    list:SetTableBuilderLayout(AuctionHouseTableBuilder.GetBrowseListLayout(rf, list))
  end
  return true
end

AX.On("AUCTION_HOUSE_SHOW", function()
  local ok, err = pcall(AX.InstallOwnedColumns)
  if not ok then
    AX.Print("could not change the Auctions tab columns: " .. tostring(err))
  end
  ok, err = pcall(AX.InstallBrowseColumn)
  if not ok then
    AX.Print("could not add the 7d % column: " .. tostring(err))
  end
end)
