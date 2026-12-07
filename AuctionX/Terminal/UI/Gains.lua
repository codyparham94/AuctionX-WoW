-- AuctionX: the Gains page (sidebar: Portfolio > Gains). Every open position from the
-- P&L in full: what went in (the materials you bought, or your own for a craft), what
-- it made, what it cost, what it's worth now after the AH cut, and the gain. The Net
-- Worth page's "Unrealized gains" box shows the top few of the same list; both come
-- from FI.Portfolio:Gains (Portfolio.lua), so the numbers always agree. AuctionX's
-- own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.GainsTab
local T = { kind = "All", search = "", sortState = { sort = "gain", dir = -1 } }
FI.GainsTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
-- right edges of the number columns
local COLS = {
  { key = "who", label = "Character", r = -478 },
  { key = "units", label = "Units", r = -404 },
  { key = "cost", label = "Cost", r = -300 },
  { key = "value", label = "Worth now", r = -196 },
  { key = "gain", label = "Gain", r = -88 },
  { key = "pct", label = "Gain %", r = -16 },
}
local PRODUCT_X, MATS_X, MATS_RIGHT = 40, 250, -590
local MONEY = { cost = W.MoneyColumn(), value = W.MoneyColumn(), gain = W.MoneyColumn() }
T.KINDS = { "All", "Crafts", "Bought" }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function signColor(n) return n >= 0 and C.up or C.down end
local function signed(n) return (n >= 0 and "+" or "-") .. FI.Coins(math.abs(n)) end

local function showTip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:AddLine(d.crafted and "Craft" or "Bought to sell")
  local m = C.soft
  local function line(l, r, c)
    c = c or { 1, 1, 1 }
    GameTooltip:AddDoubleLine(l, r, m[1], m[2], m[3], c[1], c[2], c[3])
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(d.crafted and "Materials" or "Bought", m[1], m[2], m[3])
  for _, n in ipairs(d.mats) do GameTooltip:AddLine("  " .. n, 1, 1, 1) end
  if #d.product > 0 and d.crafted then
    GameTooltip:AddLine("Makes", m[1], m[2], m[3])
    for _, n in ipairs(d.product) do GameTooltip:AddLine("  " .. n, 1, 1, 1) end
  end
  -- what's still held, by item
  local held = {}
  for n, q in pairs(d.held or {}) do held[#held + 1] = { n, q } end
  table.sort(held, function(a, b) return a[1] < b[1] end)
  if #held > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Still held", m[1], m[2], m[3])
    for _, h in ipairs(held) do GameTooltip:AddDoubleLine("  " .. h[1], FI.Number(h[2]), 1, 1, 1, 1, 1, 1) end
  end
  GameTooltip:AddLine(" ")
  line("Cost", FI.Coins(d.cost))
  line("Worth now (after the " .. FI:CutText() .. " AH cut)", FI.Coins(d.value))
  line("Gain", signed(d.gain) .. (d.pct and ("  (%s%.1f%%)"):format(d.pct >= 0 and "+" or "", d.pct) or ""), signColor(d.gain))
  line("Character", d.who)
  if d.opened then line("Started", FI.Ago(d.opened)) end
  if d.unpriced > 0 then
    GameTooltip:AddLine(("|cffff9933%s units have no price yet and count as nothing.|r"):format(FI.Number(d.unpriced)), 1, 1, 1, true)
  end
  GameTooltip:AddLine("|cff9e998fCost includes your own materials at their market price when you crafted. Click: chart of what it made. Shift-click: link.|r", 1, 1, 1, true)
  GameTooltip:Show()
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.product = W.Text(r, 12, C.text)
  r.product:SetPoint("LEFT", r, "LEFT", PRODUCT_X, 0)
  r.product:SetPoint("RIGHT", r, "LEFT", MATS_X - 10, 0)
  r.product:SetWordWrap(false)
  r.mats = W.Text(r, 12, C.soft)
  r.mats:SetPoint("LEFT", r, "LEFT", MATS_X, 0)
  r.mats:SetPoint("RIGHT", r, "RIGHT", MATS_RIGHT, 0)
  r.mats:SetWordWrap(false)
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
  r.cells.who:SetWidth(100)
  r.cells.who:SetWordWrap(false)
  r:SetScript("OnEnter", function(self) if self.row then showTip(self, self.row) end end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self)
    local d = self.row
    if not (d and d.id) then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(d.id)
      if link then ChatEdit_InsertLink(link) end
    else
      FI.UI:ShowItem(d.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local d = T.rows[i]
  r.row = d
  r.icon:SetTexture(d.id and FI:ItemIcon(d.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
  r.product:SetText(d.productText)
  if d.id then r.product:SetTextColor(FI:ItemQualityColor(d.id)) else setColor(r.product, C.text) end
  r.mats:SetText(d.matsText)
  r.cells.who:SetText(d.who)
  setColor(r.cells.who, C.soft)
  r.cells.units:SetText(FI.Number(d.units))
  setColor(r.cells.units, C.text)
  r.cells.cost:SetMoney(d.cost)
  setColor(r.cells.cost, C.soft)
  r.cells.value:SetMoney(d.value)
  setColor(r.cells.value, d.unpriced > 0 and C.down or C.text)
  r.cells.gain:SetMoney(d.gain, true)
  setColor(r.cells.gain, signColor(d.gain))
  r.cells.pct:SetText(d.pct and ("%s%.0f%%"):format(d.pct >= 0 and "+" or "", d.pct) or "-")
  setColor(r.cells.pct, d.pct and signColor(d.pct) or C.muted)
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.rows = {}

  local kind = W.Dropdown(f, T.KINDS, function(v)
    T.kind = v
    FI.settings.gainsKind = v
    T:Refresh()
  end, 110, "Show")
  kind:SetPoint("TOPLEFT", 16, -16)
  self.kindChoice = kind

  self.summary = W.Text(f, 12, C.soft)
  self.summary:SetPoint("LEFT", kind, "RIGHT", 18, 0)
  self.summary:SetJustifyH("LEFT")
  self.summary:SetWordWrap(false)

  local search = W.EditBox(f, 160, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("gainssearch", 0.2, function() T:Refresh() end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)
  self.summary:SetPoint("RIGHT", search, "LEFT", -12, 0)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = {
    { key = "productText", label = "Makes / holds", x = PRODUCT_X, dir = 1 },
    { key = "matsText", label = "From", x = MATS_X, dir = 1 },
  }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "who" and 1 or -1 } end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  self.list = W.List(holder, ROWS, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)

  self.empty = W.Text(tbl, 13, C.muted)
  self.empty:SetPoint("CENTER", holder, "CENTER")
  self.empty:SetJustifyH("CENTER")
  self.empty:SetWidth(560)
  self.empty:SetWordWrap(true)

  self.footer = W.Text(tbl, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  f:SetScript("OnShow", function() T:Refresh() end)
  f.Refresh = function() T:Refresh() end
  return f
end

-- One row per open position, for every character (the same list as Net Worth's
-- "Unrealized gains" box with All characters picked)
function T:Data()
  local Pf = FI.Portfolio
  local whos = {}
  for _, who in ipairs(Pf:Characters()) do whos[#whos + 1] = who end
  local g = Pf:Gains(whos, nil)
  local rows = {}
  for _, p in ipairs(g.positions) do
    local mats, product = p.mats or {}, p.product or {}
    local d = {
      who = p.who, units = p.units, cost = p.cost, value = p.value, gain = p.gain, unpriced = p.unpriced or 0,
      crafted = p.crafted, held = p.held, opened = p.opened, mats = mats, product = product,
      pct = p.cost > 0 and p.gain / p.cost * 100 or nil,
    }
    -- a plain buy holds what it bought: no "made" side
    if #product == 0 then product = mats end
    d.productText = table.concat(product, ", ")
    d.matsText = d.crafted and table.concat(mats, ", ") or "|cff9e998fbought|r"
    d.name = d.productText -- (W.SortRows breaks ties by name)
    if product[1] then d.id = select(2, FI.Ledger:PriceByName(product[1])) end
    rows[#rows + 1] = d
  end
  return rows, g
end

function T:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  local want = FI.settings.gainsKind or self.kind
  self.kind = (want == "Crafts" or want == "Bought") and want or "All"
  self.kindChoice:Select(self.kind)

  local all = self:Data()
  local rows, cost, value, gain = {}, 0, 0, 0
  for _, d in ipairs(all) do
    local ok = self.kind == "All" or (self.kind == "Crafts") == (d.crafted == true)
    if ok and self.search ~= "" then
      local hay = (d.productText .. " " .. table.concat(d.mats, " ") .. " " .. d.who):lower()
      ok = hay:find(self.search, 1, true) ~= nil
    end
    if ok then
      rows[#rows + 1] = d
      cost, value, gain = cost + d.cost, value + d.value, gain + d.gain
    end
  end
  local st = self.sortState
  W.SortRows(rows, st.sort, st.dir)
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.kind .. self.search .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  if #rows > 0 then
    local c = signColor(gain)
    self.summary:SetText(("%d open  ·  cost %s  ·  worth %s  ·  |cff%02x%02x%02x%s%s|r"):format(#rows, FI.Coins(cost), FI.Coins(value),
      math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), signed(gain),
      cost > 0 and (" (%s%.1f%%)"):format(gain >= 0 and "+" or "", gain / cost * 100) or ""))
  else
    self.summary:SetText("")
  end
  if #rows == 0 then
    self.empty:SetText(#all > 0 and "Nothing matches. Try Show: All or clear the search."
      or "No open positions yet. Buy materials and craft something to sell (or buy something to resell) and it shows here until it sells.")
    self.empty:Show()
  else
    self.empty:Hide()
  end
  self.footer:SetText("Unsold things you bought or crafted, at today's price (no more than the usual price) less the "
    .. FI:CutText() .. " AH cut, against what they cost  ·  each character's own P&L  ·  sold ones move to P&L > Positions")
end

local function later()
  if T.frame and T.frame:IsVisible() then FI:Debounce("gainsTab", 0.3, function() T:Refresh() end) end
end
for _, e in ipairs({ "FI_LEDGER_CHANGED", "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED", "FI_ITEM_LOADED" }) do
  FI:On(e, later)
end
