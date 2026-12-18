-- AuctionX: the Gains page (sidebar: Money > Gains). A ledger of every flip and craft
-- you've made, on all your characters, from the first one recorded: what went in (the
-- materials you bought, or your own for a craft), what it made, what it cost, what it
-- sold for, what's still held and its worth now, and the profit or loss. Sold ones and
-- open ones alike. Each row is one P&L position (Ledger.lua L:Positions, the same
-- chains as P&L > Positions), so the numbers always agree with the P&L. AuctionX's
-- own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.GainsTab
local T = { kind = "All", status = "All", period = "All", search = "", sortState = { sort = "last", dir = -1 } }
FI.GainsTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 30, 36
-- left columns (x from the left edge) and number columns (right edges)
local DATE_X, STATUS_X, ICON_X, NAME_X, NAME_RIGHT = 12, 70, 140, 168, -540
local COLS = {
  { key = "who", label = "Character", r = -456 },
  { key = "cost", label = "Cost", r = -366 },
  { key = "proceeds", label = "Sold for", r = -276 },
  { key = "worth", label = "Held worth", r = -176 },
  { key = "profit", label = "Profit", r = -76 },
  { key = "pct", label = "%", r = -16 },
}
local MONEY = { cost = W.MoneyColumn(), proceeds = W.MoneyColumn(), worth = W.MoneyColumn(), profit = W.MoneyColumn() }
T.KINDS = { "All", "Crafts", "Flips" }
T.STATUSES = { "All", "Sold", "Open" }
T.STATUS_TEXT = { sold = "Sold", part = "Part sold", open = "Open", used = "Used", lost = "Written off" }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function signColor(n) return n >= 0 and C.up or C.down end
local function signed(n) return (n >= 0 and "+" or "-") .. FI.Coins(math.abs(n)) end

-- One row from one position. Profit = what sold made (after the AH cut, deposits
-- lost and what the sold units cost) plus, while some is held, its worth now less
-- its cost (units with no price left out of both, as on the P&L).
function T.Row(g, who)
  local L = FI.Ledger
  local mats, product = g.inList or {}, g.outList or {}
  if #product == 0 then product = mats end -- (a plain buy: it holds what it bought)
  local d = {
    g = g, who = who, crafted = g.crafted == true, mats = mats, product = product,
    last = g.closed or g.last, opened = g.opened,
    cost = g.cost, proceeds = g.proceeds, realized = g.realized or 0,
    unrealized = g.status == "open" and (g.unrealized or 0) or 0,
    worth = g.status == "open" and g.openValue or nil,
  }
  d.profit = d.realized + d.unrealized
  d.pct = g.cost > 0 and d.profit / g.cost * 100 or nil
  if g.status == "open" then
    d.state = g.proceeds > 0 and "part" or "open"
  elseif L.UsedOnly(g) then
    d.state = "used"
  elseif g.proceeds > 0 then
    d.state = "sold"
  else
    d.state = "lost"
  end
  d.productText = table.concat(product, ", ")
  d.matsText = d.crafted and ("from " .. table.concat(mats, ", ")) or "bought"
  d.name = d.productText -- (W.SortRows breaks ties by name)
  return d
end

-- Every position of every character with a ledger since `since` (0: all history).
-- Positions mailed off whole to another of your characters are left out: they go on
-- there, and counting them twice would double their cost.
function T.Data(since)
  local L = FI.Ledger
  local rows = {}
  local ledgers = FI:Market("home").ledger or {}
  local whos = {}
  for who in pairs(ledgers) do whos[#whos + 1] = who end
  table.sort(whos)
  for _, who in ipairs(whos) do
    local ok, positions = pcall(L.Positions, L, since or 0, who)
    if ok and positions then
      for _, g in ipairs(positions) do
        if not L.SentOnly(g) then rows[#rows + 1] = T.Row(g, who) end
      end
    end
  end
  return rows
end

local function showTip(owner, d)
  local g = d.g
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:AddLine((d.crafted and "Craft" or "Flip") .. "  ·  " .. T.STATUS_TEXT[d.state])
  local m = C.soft
  local function line(l, r, c)
    c = c or { 1, 1, 1 }
    GameTooltip:AddDoubleLine(l, r, m[1], m[2], m[3], c[1], c[2], c[3])
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(d.crafted and "Materials" or "Bought", m[1], m[2], m[3])
  for _, n in ipairs(d.mats) do GameTooltip:AddLine("  " .. n, 1, 1, 1) end
  if d.crafted and #d.product > 0 then
    GameTooltip:AddLine("Made", m[1], m[2], m[3])
    for _, n in ipairs(d.product) do GameTooltip:AddLine("  " .. n, 1, 1, 1) end
  end
  local held = {}
  for n, q in pairs(g.held or {}) do held[#held + 1] = { n, q } end
  table.sort(held, function(a, b) return a[1] < b[1] end)
  if #held > 0 then
    GameTooltip:AddLine("Still held", m[1], m[2], m[3])
    for _, h in ipairs(held) do GameTooltip:AddDoubleLine("  " .. h[1], FI.Number(h[2]), 1, 1, 1, 1, 1, 1) end
  end
  GameTooltip:AddLine(" ")
  line("Cost", FI.Coins(d.cost))
  if g.proceeds > 0 then
    line("Sold for (after the AH cut)", FI.Coins(g.proceeds))
    line("  AH cut paid", FI.Coins(g.fees or 0))
  end
  if (g.deposits or 0) > 0 then line("Deposits lost", FI.Coins(g.deposits), C.down) end
  if (g.usedCost or 0) > 0 then line("Used up (cost)", FI.Coins(g.usedCost)) end
  if g.proceeds > 0 or g.soldCost > 0 then line("Made on what's gone", signed(d.realized), signColor(d.realized)) end
  if d.worth then
    line(("Held: %s units, worth now"):format(FI.Number(g.openUnits)), FI.Coins(d.worth))
    line("Gain on what's held", signed(d.unrealized), signColor(d.unrealized))
  end
  line("Profit", signed(d.profit) .. (d.pct and ("  (" .. FI.Percent(d.pct) .. ")") or ""), signColor(d.profit))
  GameTooltip:AddLine(" ")
  line("Character", d.who)
  line("Started", date("%b %d %Y", d.opened))
  if g.closed then line("Closed", date("%b %d %Y", g.closed)) end
  if (g.unpriced or 0) > 0 then
    GameTooltip:AddLine(("|cffff9933%s held units have no price yet and are left out of the gain.|r"):format(FI.Number(g.unpriced)), 1, 1, 1, true)
  end
  GameTooltip:AddLine("|cff9e998fA craft's cost includes your own materials at their market price. Each step: P&L > Positions. Click: chart. Shift-click: link.|r", 1, 1, 1, true)
  GameTooltip:Show()
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  r.date = W.Text(r, W.SIZE.cell, C.soft)
  r.date:SetPoint("LEFT", DATE_X, 0)
  r.status = W.Text(r, 12, C.soft)
  r.status:SetPoint("LEFT", STATUS_X, 0)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(22, 22)
  r.icon:SetPoint("LEFT", ICON_X, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.product = W.Text(r, 12, C.text)
  r.product:SetPoint("TOPLEFT", r, "TOPLEFT", NAME_X, -4)
  r.product:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.product:SetJustifyH("LEFT")
  r.product:SetWordWrap(false)
  r.mats = W.Text(r, 11, C.muted)
  r.mats:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", NAME_X, 5)
  r.mats:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.mats:SetJustifyH("LEFT")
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
  r.cells.who:SetWidth(84)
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

local STATE_COLOR = { sold = "text", part = "gold", open = "gold", used = "muted", lost = "down" }

local function updateRow(r, i)
  local d = T.rows[i]
  r.row = d
  if d.id == nil and d.product[1] then d.id = select(2, FI.Ledger:PriceByName(d.product[1])) or false end
  r.date:SetText(date("%b %d", d.last))
  r.status:SetText(T.STATUS_TEXT[d.state])
  setColor(r.status, C[STATE_COLOR[d.state]] or C.soft)
  r.icon:SetTexture(d.id and FI:ItemIcon(d.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
  r.product:SetText(d.productText)
  if d.id then r.product:SetTextColor(FI:ItemQualityColor(d.id)) else setColor(r.product, C.text) end
  r.mats:SetText(d.matsText)
  r.cells.who:SetText(d.who)
  setColor(r.cells.who, C.soft)
  r.cells.cost:SetMoney(d.cost)
  setColor(r.cells.cost, C.soft)
  if d.proceeds > 0 then r.cells.proceeds:SetMoney(d.proceeds) else r.cells.proceeds:SetText("|cff9e998f-|r") end
  setColor(r.cells.proceeds, C.text)
  if d.worth then r.cells.worth:SetMoney(d.worth) else r.cells.worth:SetText("|cff9e998f-|r") end
  setColor(r.cells.worth, C.text)
  r.cells.profit:SetMoney(d.profit, true)
  setColor(r.cells.profit, signColor(d.profit))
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
  end, 90, "Show")
  kind:SetPoint("TOPLEFT", 16, -16)
  self.kindChoice = kind

  local status = W.Dropdown(f, T.STATUSES, function(v)
    T.status = v
    FI.settings.gainsStatus = v
    T:Refresh()
  end, 80, "Status")
  status:SetPoint("LEFT", kind, "RIGHT", 16, 0)
  self.statusChoice = status

  local period = W.Dropdown(f, FI.PnLTab.PERIODS, function(v)
    T.period = v
    FI.settings.gainsPeriod = v
    T:Refresh()
  end, 120)
  period:SetPoint("LEFT", status, "RIGHT", 16, 0)
  self.periodChoice = period

  local search = W.EditBox(f, 150, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("gainssearch", 0.2, function() T:Refresh() end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)

  self.summary = W.Text(f, 12, C.soft)
  self.summary:SetPoint("LEFT", period, "RIGHT", 16, 0)
  self.summary:SetPoint("RIGHT", search, "LEFT", -12, 0)
  self.summary:SetJustifyH("RIGHT")
  self.summary:SetWordWrap(false)
  self.summary:EnableMouse(true)
  self.summary:SetScript("OnEnter", function(b)
    local s = T.totals
    if not s then return end
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("The rows shown, added up")
    local m = C.soft
    local function line(l, v, c)
      c = c or { 1, 1, 1 }
      GameTooltip:AddDoubleLine(l, v, m[1], m[2], m[3], c[1], c[2], c[3])
    end
    line("Made on what's gone", signed(s.realized), signColor(s.realized))
    line("Gain on what's held", signed(s.unrealized), signColor(s.unrealized))
    line("Profit", signed(s.profit), signColor(s.profit))
    line("Winners / losers (sold)", ("%d / %d"):format(s.wins, s.losses))
    if s.best then line("Best", s.best.productText .. "  " .. signed(s.best.profit), C.up) end
    if s.worst then line("Worst", s.worst.productText .. "  " .. signed(s.worst.profit), C.down) end
    GameTooltip:Show()
  end)
  self.summary:SetScript("OnLeave", GameTooltip_Hide)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = {
    { key = "last", label = "Date", x = DATE_X, dir = -1 },
    { key = "state", label = "Status", x = STATUS_X, dir = 1 },
    { key = "productText", label = "Made / bought", x = NAME_X, dir = 1 },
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

local function pick(want, list, default)
  for _, v in ipairs(list) do
    if (type(v) == "table" and v[2] or v) == want then return want end
  end
  return default
end

function T:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  self.kind = pick(FI.settings.gainsKind or self.kind, T.KINDS, "All")
  self.status = pick(FI.settings.gainsStatus or self.status, T.STATUSES, "All")
  self.period = pick(FI.settings.gainsPeriod or self.period, FI.PnLTab.PERIODS, "All")
  self.kindChoice:Select(self.kind)
  self.statusChoice:Select(self.status)
  self.periodChoice:Select(self.period)

  local since = FI.PnLTab.since(self.period)
  local all = T.Data(since)
  local rows = {}
  local s = { realized = 0, unrealized = 0, profit = 0, wins = 0, losses = 0 }
  for _, d in ipairs(all) do
    local ok = self.kind == "All" or (self.kind == "Crafts") == d.crafted
    if ok and self.status ~= "All" then
      local open = d.state == "open" or d.state == "part"
      ok = (self.status == "Open") == open
    end
    if ok and self.search ~= "" then
      local hay = (d.productText .. " " .. table.concat(d.mats, " ") .. " " .. d.who):lower()
      ok = hay:find(self.search, 1, true) ~= nil
    end
    if ok then
      rows[#rows + 1] = d
      s.realized, s.unrealized, s.profit = s.realized + d.realized, s.unrealized + d.unrealized, s.profit + d.profit
      if d.state == "sold" or d.state == "lost" then
        if d.profit >= 0 then s.wins = s.wins + 1 else s.losses = s.losses + 1 end
      end
      if not s.best or d.profit > s.best.profit then s.best = d end
      if not s.worst or d.profit < s.worst.profit then s.worst = d end
    end
  end
  if s.best and s.best.profit <= 0 then s.best = nil end
  if s.worst and s.worst.profit >= 0 then s.worst = nil end
  self.totals = s
  local st = self.sortState
  -- (status sorts open first, then sold, used, written off)
  local ORDER = { open = 1, part = 2, sold = 3, used = 4, lost = 5 }
  W.SortRows(rows, st.sort, st.dir, st.sort == "state" and function(d) return ORDER[d.state] end or nil)
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.kind .. self.status .. self.period .. self.search .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  if #rows > 0 then
    local c = signColor(s.profit)
    self.summary:SetText(("%d trade%s  ·  profit |cff%02x%02x%02x%s|r"):format(#rows, #rows == 1 and "" or "s",
      math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), signed(s.profit)))
    self.empty:Hide()
  else
    self.summary:SetText("")
    self.empty:SetText(#all > 0 and "Nothing matches. Try Show: All, Status: All or a longer period, or clear the search."
      or "No flips or crafts recorded yet. Buy something on the AH (or materials to craft with) and sell it: each one shows here with what it made. Open your mailbox after trading so the AH invoices get read.")
    self.empty:Show()
  end
  self.footer:SetText("Every flip and craft from the P&L, all your characters  ·  profit = sold for (after the "
    .. FI:CutText() .. " AH cut) less cost and deposits, plus what's held at today's price  ·  hover a row for details")
end

local function later()
  if T.frame and T.frame:IsVisible() then FI:Debounce("gainsTab", 0.3, function() T:Refresh() end) end
end
for _, e in ipairs({ "FI_LEDGER_CHANGED", "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED", "FI_ITEM_LOADED" }) do
  FI:On(e, later)
end
