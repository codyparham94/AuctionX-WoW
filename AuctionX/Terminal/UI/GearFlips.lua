-- Created for AuctionX on 2026-12-26 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Gear Flips page (sidebar: Buy & Sell > Gear Flips). Thinly listed gear
-- that's cheap for what it usually sells for: what to buy, what to relist it at and how
-- likely it is to sell (the maths is in GearFlips.lua). Click: its chart, with the live
-- listings to buy from. AuctionX's own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.GearFlipsTab
local T = { view = "Best", listed = "Up to 3", cost = "I can afford", search = "", sortState = { sort = "score", dir = -1 } }
FI.GearFlipsTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
local COLS = {
  { key = "listed", label = "Listed", r = -684 },
  { key = "buy", label = "Buy", r = -632 },
  { key = "cost", label = "Cost", r = -530 },
  { key = "avg", label = "7d Avg", r = -430 },
  { key = "pct", label = "vs Avg", r = -366 },
  { key = "relist", label = "Relist at", r = -264 },
  { key = "profit", label = "Profit", r = -160 },
  { key = "sold", label = "Sold 7d", r = -90 },
  { key = "chance", label = "Sells", r = -16 },
}
local NAME_RIGHT = -740
local MONEY = { cost = W.MoneyColumn(), avg = W.MoneyColumn(), relist = W.MoneyColumn(), profit = W.MoneyColumn() }
T.VIEWS = { "Best", "All" }
T.LISTED = { ["1"] = 1, ["Up to 3"] = 3 }
T.COSTS = { "I can afford", "Any" }

local function pct(x) return ("%d%%"):format(math.floor(x + 0.5)) end
local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function showTip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:SetItemByID(d.id)
  GameTooltip:AddLine(" ")
  local m = C.soft
  local function line(l, r, c)
    c = c or { 1, 1, 1 }
    GameTooltip:AddDoubleLine(l, r, m[1], m[2], m[3], c[1], c[2], c[3])
  end
  line(("Buy %d of %d"):format(d.buy, d.listed), FI.Coins(d.cost))
  line("Relist at", FI.Coins(d.relist))
  line("Profit after " .. FI:CutText() .. " cut", ("+%s (%s)"):format(FI.Coins(d.profit), pct(d.roi)), C.up)
  if d.deposit > 0 then line("Deposit", FI.Coins(d.deposit)) end
  line("Sells within 3 days", pct(d.chance * 100))
  if d.falling then GameTooltip:AddLine("Price is falling", C.down[1], C.down[2], C.down[3]) end
  if d.suffix then GameTooltip:AddLine("Random suffix: the average mixes every version", C.down[1], C.down[2], C.down[3]) end
  GameTooltip:Show()
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.cells = {}
  for _, col in ipairs(COLS) do
    if MONEY[col.key] then
      r.cells[col.key] = W.MoneyCell(r, col.r, MONEY[col.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end
  r:SetScript("OnEnter", function(self) if self.row then showTip(self, self.row) end end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local d = self.row
    if not d then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(d.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      FI:FindOnAH(d.id)
    else
      FI.UI:ShowItem(d.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local d = T.rows[i]
  r.row = d
  r.icon:SetTexture(FI:ItemIcon(d.id))
  r.name:SetText(d.name)
  r.name:SetTextColor(FI:ItemQualityColor(d.id))
  local c = r.cells
  c.listed:SetText(tostring(d.listed))
  c.buy:SetText(tostring(d.buy))
  c.cost:SetMoney(d.cost)
  setColor(c.cost, C.text)
  c.avg:SetMoney(d.avg)
  setColor(c.avg, C.soft)
  c.pct:SetText(pct(d.pct))
  setColor(c.pct, d.falling and C.down or C.text)
  c.relist:SetMoney(d.relist)
  setColor(c.relist, C.text)
  c.profit:SetMoney(d.profit, true)
  setColor(c.profit, C.up)
  c.sold:SetText(FI.Number(d.sold))
  c.chance:SetText(pct(d.chance * 100))
  setColor(c.chance, d.chance >= 0.5 and C.up or d.chance >= 0.25 and C.text or C.down)
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.rows = {}

  local function choice(options, key, width, label)
    return W.Dropdown(f, options, function(v)
      T[key] = v
      FI.settings["flip_" .. key] = v
      T:Refresh(true)
    end, width, label)
  end
  self.viewChoice = choice(T.VIEWS, "view", 80, "Show")
  self.viewChoice:SetPoint("TOPLEFT", 16, -16)
  self.listedChoice = choice({ "1", "Up to 3" }, "listed", 90, "Listed")
  self.listedChoice:SetPoint("LEFT", self.viewChoice, "RIGHT", 16, 0)
  self.costChoice = choice(T.COSTS, "cost", 120, "Cost")
  self.costChoice:SetPoint("LEFT", self.listedChoice, "RIGHT", 16, 0)

  local search = W.EditBox(f, 160, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("flipsearch", 0.2, function() T:Refresh(true) end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do
    cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = (col.key == "pct" or col.key == "cost") and 1 or -1 }
  end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() T:Refresh(true) end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  self.list = W.List(holder, ROWS, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)

  self.empty = W.Text(tbl, 13, C.muted)
  self.empty:SetPoint("CENTER", holder, "CENTER")
  self.empty:SetJustifyH("CENTER")

  self.footer = W.Text(tbl, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  f:SetScript("OnShow", function() T:Refresh(true) end)
  f.Refresh = function() T:Refresh() end
  return f
end

-- The finder's rows, or nil while they're being worked out (the page redraws when they
-- are). Found again after a scan, new data or a market change.
function T:Data()
  local key = tostring(FI:Realm().lastScan) .. "|" .. tostring(FI.market)
  if self.cache and self.cache.key == key then return self.cache.rows end
  if self.finding ~= key then
    self.finding = key
    FI.GearFlips:FindAsync(function(rows)
      T.finding = nil
      T.cache = { key = key, rows = rows }
      T:Refresh()
    end)
  end
  return nil
end

-- The rows the filters leave
---@param all AXT.FlipRow[]
---@param gold number
---@return AXT.FlipRow[]
function T:Filter(all, gold)
  local rows, most = {}, T.LISTED[self.listed]
  for _, d in ipairs(all) do
    if (self.view == "All" or d.best) and d.listed <= most and (self.cost == "Any" or d.cost <= gold)
      and (self.search == "" or (d.name or ""):lower():find(self.search, 1, true)) then
      rows[#rows + 1] = d
    end
  end
  return rows
end

-- While the cursor is over the list nothing moves under it: a redraw that wasn't asked
-- for waits until it leaves
local function whenFree()
  if not T.deferred then return end
  if not (T.frame and T.frame:IsShown()) then T.deferred = false; return end
  if T.list:IsMouseOver() then C_Timer.After(0.5, whenFree); return end
  T.deferred = false
  T:Refresh()
end

function T:Refresh(force)
  if not (self.frame and self.frame:IsShown()) then return end
  if not force and self.list:IsMouseOver() then
    if not self.deferred then
      self.deferred = true
      C_Timer.After(0.5, whenFree)
    end
    return
  end
  self.deferred = false
  local s = FI.settings
  self.view = s.flip_view == "All" and "All" or s.flip_view == "Best" and "Best" or self.view
  self.listed = T.LISTED[s.flip_listed] and s.flip_listed or self.listed
  self.cost = s.flip_cost == "Any" and "Any" or s.flip_cost == "I can afford" and "I can afford" or self.cost
  self.viewChoice:Select(self.view)
  self.listedChoice:Select(self.listed)
  self.costChoice:Select(self.cost)

  local found = self:Data()
  -- (a new scan's rows still being worked out: the last ones stay up until then)
  local all = found or self.shown or {}
  self.shown = all
  self.nameWait = {}
  for _, d in ipairs(all) do
    if d.loading then d.name, d.loading = FI:ItemName(d.id) end
    if d.loading then self.nameWait[d.id] = true end
  end
  local rows = self:Filter(all, GetMoney and GetMoney() or 0)
  local st = self.sortState
  W.SortRows(rows, st.sort, st.dir)
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.view .. self.listed .. self.cost .. self.search .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  local scan = FI:Realm().lastScan or 0
  self.empty:SetText(scan == 0 and "Scan the Auction House first." or not found and "Loading..." or "No flips right now.")
  self.empty:SetShown(#rows == 0)
  self.footer:SetText(("%d item%s"):format(#rows, #rows == 1 and "" or "s")
    .. (scan > 0 and "  ·  scanned " .. FI.Ago(scan) or ""))
end

local function later()
  T.cache, T.finding = nil, nil
  if T.frame and T.frame:IsShown() then FI:Debounce("gearflips", 1, function() T:Refresh() end) end
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("FI_MARKET_CHANGED", function() T.shown = nil; later() end)
FI:On("FI_ITEM_LOADED", function(_, id)
  if not (T.nameWait and T.nameWait[id]) then return end
  T.nameWait[id] = nil
  if T.frame and T.frame:IsShown() then FI:Debounce("flipnames", 1, function() T:Refresh() end) end
end)
