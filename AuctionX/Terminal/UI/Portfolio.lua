-- Modified for AuctionX on 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Net Worth tab
-- What you own across your characters: gold, bags, bank, auctions up and mail on the
-- way, valued at market prices less the AH cut. A line of your net worth over time,
-- your unrealized gains (open positions from the P&L at today's price against their
-- cost), and a table by character or by item. Data: Portfolio.lua.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.PortfolioTab
local T = { who = "*", view = "Characters", span = "1M",
  charSort = { sort = "total", dir = -1 }, itemSort = { sort = "value", dir = -1 } }
FI.PortfolioTab = T
local W = FI.Widgets
local C = FI.colors
local DAY = 86400

local ROW_H = 26
-- the chart and gains row: at least MID_MIN tall, and MID_SHARE of the height under
-- the cards when the window is taller, leaving the table at least TABLE_MIN
local MID_MIN, MID_SHARE, TABLE_MIN = 172, 0.5, 170
local GAINS_MIN_W, GAINS_MAX_W = 250, 380
local CARDS = { { "gold", "Gold" }, { "bags", "Bags" }, { "bank", "Bank" }, { "ah", "On the AH" }, { "mail", "Mail on the way" } }
local SPANS = { "1W", "1M", "3M", "All" }
local SPAN_SECONDS = { ["1W"] = 7 * DAY, ["1M"] = 30 * DAY, ["3M"] = 91 * DAY }

local CHAR_COLS = {
  { key = "gold", label = "Gold", r = -466, dir = -1 },
  { key = "bags", label = "Bags", r = -376, dir = -1 },
  { key = "bank", label = "Bank", r = -286, dir = -1 },
  { key = "ah", label = "On the AH", r = -196, dir = -1 },
  { key = "mail", label = "Mail", r = -106, dir = -1 },
  { key = "total", label = "Total", r = -16, dir = -1 },
}
local ITEM_COLS = {
  { key = "bags", label = "Bags", r = -330, dir = -1 },
  { key = "bank", label = "Bank", r = -260, dir = -1 },
  { key = "ah", label = "On AH", r = -190, dir = -1 },
  { key = "mail", label = "Mail", r = -120, dir = -1 },
  { key = "value", label = "Worth", r = -16, dir = -1 },
}
local CHAR_MONEY = {}
for _, c in ipairs(CHAR_COLS) do CHAR_MONEY[c.key] = W.MoneyColumn() end
local ITEM_MONEY = { value = W.MoneyColumn() }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function signColor(v) return (v or 0) >= 0 and C.up or C.down end
local function tipLine(text) GameTooltip:AddLine(FI.Tr(text), 0.82, 0.82, 0.82, true) end
local function hint(text) GameTooltip:AddLine(FI.Tr(text), 0.55, 0.58, 0.64, true) end

-- "+12g 40s" / "-3g": a change in gold
local function signed(v)
  if not v then return "-" end
  return (v >= 0 and "+" or "-") .. FI.Coins(math.abs(v))
end

-- ---------------------------------------------------------------------------
-- Pieces
-- ---------------------------------------------------------------------------
local function card(parent, label)
  local f = W.Box(parent, C.panel, C.border)
  f.label = W.Heading(f, label)
  f.label:SetPoint("TOPLEFT", 12, -9)
  f.value = W.Text(f, 16, C.text, true)
  f.value:SetPoint("TOPLEFT", 12, -26)
  f.value:SetPoint("RIGHT", -8, 0)
  f.sub = W.Text(f, W.SIZE.hint, C.muted)
  f.sub:SetPoint("TOPLEFT", 12, -46)
  f.sub:SetPoint("RIGHT", -8, 0)
  f:EnableMouse(true)
  f:SetScript("OnLeave", GameTooltip_Hide)
  return f
end

local function tableRow(parent, cols, money, nameRight)
  local r = CreateFrame("Button", nil, parent)
  r.bg = W.RowBg(r)
  local rule = W.Tex(r, C.border, 0.6, "BORDER")
  rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(18, 18)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", nameRight, 0)
  r.cells = {}
  for _, c in ipairs(cols) do
    if money[c.key] then
      r.cells[c.key] = W.MoneyCell(r, c.r, money[c.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", c.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[c.key] = fs
    end
  end
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

-- A table panel with sortable headers and a scrolling list
local function tablePanel(parent, firstLabel, cols, state, makeRow, updateRow)
  local box = W.Box(parent, C.panel, C.border)
  local head = W.TableHeader(box, 28)
  local all = { { key = "name", label = firstLabel, x = 40, dir = 1 } }
  for _, c in ipairs(cols) do all[#all + 1] = c end
  box.headers = W.SortHeaders(head, all, state, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, box)
  holder:SetPoint("TOPLEFT", 1, -29)
  holder:SetPoint("BOTTOMRIGHT", -1, 1)
  box.list = W.List(holder, 12, ROW_H, makeRow, updateRow)
  box.list:SetAllPoints(holder)
  holder:SetScript("OnSizeChanged", function() box.list:SetCount(#(box.rows or {})) end)
  box.empty = W.Text(box, 12, C.soft)
  box.empty:SetPoint("TOPLEFT", 20, -44)
  box.empty:SetPoint("RIGHT", -20, 0)
  box.empty:SetJustifyH("LEFT")
  box.empty:SetWordWrap(true)
  box.rows = {}
  return box
end

-- ---------------------------------------------------------------------------
-- By character
-- ---------------------------------------------------------------------------
local function makeCharRow(parent)
  local r = tableRow(parent, CHAR_COLS, CHAR_MONEY, -556)
  r.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
  r:SetScript("OnClick", function(self)
    if not self.c then return end
    T.who = self.c.who
    T.whoChoice:Select(T.who)
    T:Refresh()
  end)
  r:SetScript("OnEnter", function(self)
    local c = self.c
    if not c then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:AddLine(FI.Tr(c.who))
    local soft = C.soft
    local function seen(label, t, missing)
      GameTooltip:AddDoubleLine(FI.Tr(label), FI.Tr(t and FI.Ago(t) or missing), soft[1], soft[2], soft[3], 1, 1, 1)
    end
    seen("Gold last seen", c.goldT, "not yet: log in on them once")
    seen("Bags last seen", c.bagsT, "not yet: log in on them once")
    seen("Bank last seen", c.bankT, "not yet: open their bank once")
    if c.ahCount > 0 then GameTooltip:AddDoubleLine(FI.Tr("Auctions up"), FI.Tr(FI.Number(c.ahCount)), soft[1], soft[2], soft[3], 1, 1, 1) end
    hint("Click to see only this character.")
    GameTooltip:Show()
  end)
  return r
end

local function updateCharRow(r, i)
  local c = T.chars.rows[i]
  r.c = c
  if r.bg.SetStripe then r.bg:SetStripe(i) end
  r.name:SetText(FI.Tr(c.who .. (c.who == FI:Me() and "  |cff9e998f(you)|r" or "")))
  setColor(r.name, C.text)
  if c.gold then r.cells.gold:SetMoney(c.gold) else r.cells.gold:SetText("?") end
  setColor(r.cells.gold, c.gold and C.text or C.muted)
  for _, k in ipairs({ "bags", "bank", "ah", "mail" }) do
    r.cells[k]:SetMoney(c[k])
    setColor(r.cells[k], (c[k] or 0) > 0 and C.text or C.muted)
  end
  r.cells.total:SetMoney(c.total)
end

-- ---------------------------------------------------------------------------
-- By item
-- ---------------------------------------------------------------------------
local function makeItemRow(parent)
  local r = tableRow(parent, ITEM_COLS, ITEM_MONEY, -400)
  r:SetScript("OnEnter", function(self)
    local row = self.row
    if not row then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(row.id)
    -- what this row adds to your net worth, and how
    local each = FI:ValuePrice(row.id, FI:Market(FI.market))
    local n = (row.bags or 0) + (row.bank or 0) + (row.ah or 0) + (row.mail or 0)
    GameTooltip:AddLine(" ")
    if row.value then
      -- (the Worth column's own amount: auctions are valued at their own AH, or at their
      -- buyout when that AH has no price, so the sum here can differ from it)
      local cut = FI:CutRate()
      GameTooltip:AddDoubleLine(FI.Tr("Counted in Net Worth"), FI.Tr(FI.Coins(math.floor(row.value + 0.5))), 1, 0.82, 0, 1, 1, 1)
      local here = each and math.floor(each * n * (1 - cut) + 0.5)
      if here and math.abs(here - row.value) < 1 then
        GameTooltip:AddDoubleLine(FI.Tr(("%d x %s, less the %s cut"):format(n, FI.Coins(math.floor(each + 0.5)), FI:CutText())), "", 0.62, 0.6, 0.56)
      elseif (row.ah or 0) > 0 then
        GameTooltip:AddLine(FI.Tr("|cff9e998fWhat's on the AH counts at its own auction house's price (or its buyout, where that has none).|r"), 1, 1, 1, true)
      end
      local mkt = FI:Price(row.id)
      if each and mkt and mkt > each * 1.05 then
        GameTooltip:AddLine(FI.Tr(("|cff9e998fIts usual price, not today's %s: an odd listing doesn't count.|r"):format(FI.Coins(mkt))), 1, 1, 1, true)
      end
    else
      GameTooltip:AddLine(FI.Tr("|cff9e998fNo AH price yet: not counted in Net Worth.|r"))
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnClick", function(self)
    if self.row and IsModifiedClick and IsModifiedClick("CHATLINK") then
      local _, link = FI.GetItemInfo(self.row.id)
      if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
    elseif self.row and FI.UI then
      FI.UI:ShowItem(self.row.id)
    end
  end)
  return r
end

local function updateItemRow(r, i)
  local row = T.items.rows[i]
  r.row = row
  if r.bg.SetStripe then r.bg:SetStripe(i) end
  r.icon:SetTexture(FI:ItemIcon(row.id))
  r.name:SetText(FI.Tr(row.name))
  r.name:SetTextColor(FI:ItemQualityColor(row.id))
  for _, k in ipairs({ "bags", "bank", "ah", "mail" }) do
    r.cells[k]:SetText(FI.Tr(row[k] > 0 and FI.Number(row[k]) or "-"))
    setColor(r.cells[k], row[k] > 0 and C.text or C.muted)
  end
  if row.value then r.cells.value:SetMoney(row.value) else r.cells.value:SetText(FI.Tr("no price")) end
  setColor(r.cells.value, row.value and C.text or C.muted)
end

-- ---------------------------------------------------------------------------
-- The net worth line
-- ---------------------------------------------------------------------------
local function buildChart(parent)
  local box = W.Box(parent, C.panel, C.border)
  local title = W.Heading(box, "Net worth over time")
  title:SetPoint("TOPLEFT", 12, -10)
  box.spans = W.Choice(box, SPANS, "seg", function(v) T.span = v; T:DrawChart() end, 22)
  box.spans:SetPoint("TOPRIGHT", -8, -5)
  box.spans:Select(T.span)
  local canvas = CreateFrame("Frame", nil, box)
  canvas:SetPoint("TOPLEFT", 76, -38)
  canvas:SetPoint("BOTTOMRIGHT", -14, 22)
  box.canvas = canvas
  box.grid = {}
  for i = 1, 5 do
    local g = W.Tex(canvas, C.border, 0.5, "BACKGROUND")
    g:SetHeight(1)
    box.grid[i] = g
  end
  box.lines = W.Pool(function() return W.Line(canvas, C.gold, 2) or canvas:CreateTexture() end)
  box.ylabels = W.Pool(function()
    local fs = W.Text(box, W.SIZE.hint, C.muted, true)
    fs:SetJustifyH("RIGHT")
    return fs
  end)
  box.xlabels = W.Pool(function() return W.Text(box, W.SIZE.hint, C.muted) end)
  box.empty = W.Text(box, 12, C.soft)
  box.empty:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, -6)
  box.empty:SetPoint("RIGHT", canvas, "RIGHT", 0, 0)
  box.empty:SetJustifyH("LEFT")
  box.empty:SetWordWrap(true)
  canvas:SetScript("OnSizeChanged", function() T:DrawChart() end)
  return box
end

function T:DrawChart()
  local box = self.chart
  if not box then return end
  local canvas = box.canvas
  box.lines:Reset(); box.ylabels:Reset(); box.xlabels:Reset()
  for _, g in ipairs(box.grid) do g:Hide() end
  local PW, PH = canvas:GetWidth() or 0, canvas:GetHeight() or 0
  local now = time()
  local span = SPAN_SECONDS[self.span]
  -- (one character picked: their own line, not the account's)
  local who = self.who ~= "*" and self.who or nil
  local pts = FI.Portfolio:History(span and (now - span) or 0, who)
  -- your net worth right now ends the line, so it's never behind what the cards say
  local current = self.homeTotal
  if current and current > 0 then pts[#pts + 1] = { now, current } end
  if #pts < 2 or PW < 20 or PH < 20 then
    box.empty:SetText(FI.Tr(who and ("%s's own line starts now. AuctionX saves a point each hour you play, so it fills in as you go."):format(who)
      or "Your net worth line starts now. AuctionX saves a point each hour you play, so it fills in as you go."))
    box.empty:Show()
    return
  end
  box.empty:Hide()
  local lo, hi = math.huge, -math.huge
  for _, p in ipairs(pts) do lo, hi = math.min(lo, p[2]), math.max(hi, p[2]) end
  if hi - lo < 10000 then lo, hi = lo - 5000, hi + 5000 end -- a flat line sits in the middle
  local pad = (hi - lo) * 0.08
  lo, hi = math.max(0, lo - pad), hi + pad
  local t0 = span and (now - span) or pts[1][1]
  local tspan = math.max(1, now - t0)
  local function x(t) return (t - t0) / tspan * PW end
  local function y(v) return (v - lo) / (hi - lo) * PH end
  -- grid and price labels: bottom, middle and top, and the quarters too on a tall
  -- chart. Rounded to the gold, or to the silver when the range is under 20g (else
  -- every label would read the same)
  local fracs = PH >= 200 and { 0, 0.25, 0.5, 0.75, 1 } or { 0, 0.5, 1 }
  local unit = ((hi - lo) < 200000 and hi < 10000000) and 100 or 10000 -- (silver only under 1,000g: room)
  for i, frac in ipairs(fracs) do
    local g = box.grid[i]
    g:ClearAllPoints()
    g:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", 0, frac * PH)
    g:SetPoint("BOTTOMRIGHT", canvas, "BOTTOMRIGHT", 0, frac * PH)
    g:Show()
    local l = box.ylabels:Get()
    l:ClearAllPoints()
    l:SetPoint("RIGHT", canvas, "BOTTOMLEFT", -6, frac * PH)
    l:SetText(FI.Tr(FI.Coins(math.floor((lo + (hi - lo) * frac) / unit + 0.5) * unit)))
  end
  -- dates under the line: start and now
  local first = box.xlabels:Get()
  first:ClearAllPoints()
  first:SetPoint("TOPLEFT", canvas, "BOTTOMLEFT", 0, -4)
  first:SetText(FI.Tr(date("%b %d", t0)))
  local last = box.xlabels:Get()
  last:ClearAllPoints()
  last:SetPoint("TOPRIGHT", canvas, "BOTTOMRIGHT", 0, -4)
  last:SetText(FI.Tr("now"))
  -- the line (green if it ends above where it started, red if below)
  local col = pts[#pts][2] >= pts[1][2] and C.up or C.down
  for i = 2, #pts do
    local a, b = pts[i - 1], pts[i]
    local l = box.lines:Get()
    if l.SetStartPoint then
      l:SetColorTexture(col[1], col[2], col[3], 1)
      l:SetStartPoint("BOTTOMLEFT", canvas, math.max(0, x(a[1])), y(a[2]))
      l:SetEndPoint("BOTTOMLEFT", canvas, x(b[1]), y(b[2]))
    else
      l:Hide() -- (a client without lines: the labels still tell the story)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Unrealized gains
-- ---------------------------------------------------------------------------
local TOP_POSITIONS = 14 -- (as many as fit the panel show)
local function buildGains(parent)
  local box = W.Box(parent, C.panel, C.border)
  local title = W.Heading(box, "Unrealized gains")
  title:SetPoint("TOPLEFT", 12, -10)
  box.value = W.Text(box, 18, C.text, true)
  box.value:SetPoint("TOPLEFT", 12, -28)
  box.sub = W.Text(box, W.SIZE.hint, C.muted)
  box.sub:SetPoint("TOPLEFT", 12, -52)
  box.sub:SetPoint("RIGHT", -10, 0)
  box.rows = {}
  for i = 1, TOP_POSITIONS do
    local name = W.Text(box, 11, C.soft)
    name:SetPoint("TOPLEFT", 12, -72 - (i - 1) * 17)
    name:SetPoint("RIGHT", -96, 0)
    local gain = W.Text(box, 11, C.text, true)
    gain:SetPoint("TOPRIGHT", -12, -72 - (i - 1) * 17)
    gain:SetJustifyH("RIGHT")
    box.rows[i] = { name = name, gain = gain }
  end
  box.farmed = W.Text(box, W.SIZE.hint, C.muted)
  box.farmed:SetPoint("BOTTOMLEFT", 12, 10)
  box.farmed:SetPoint("RIGHT", -10, 0)
  box:EnableMouse(true)
  box:SetScript("OnEnter", function(self)
    local g = T.gains
    if not g then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine(FI.Tr("Unrealized gains"))
    tipLine("What you've bought or crafted and not sold yet, at today's market price less the AH cut, against what it cost you. From your P&L (open positions).")
    local soft = C.soft
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(FI.Tr("Cost"), FI.Tr(FI.Coins(g.cost)), soft[1], soft[2], soft[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Worth now"), FI.Tr(FI.Coins(g.value)), soft[1], soft[2], soft[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Gain"), FI.Tr(signed(g.gain)), soft[1], soft[2], soft[3], signColor(g.gain)[1], signColor(g.gain)[2], signColor(g.gain)[3])
    if g.unpriced > 0 then
      hint(("%s units have no price yet: they're left out, and what they cost (%s) with them, until a scan prices them."):format(
        FI.Number(g.unpriced), FI.Coins(g.unpricedCost or 0)))
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(FI.Tr("Farmed / no cost known"), FI.Tr(FI.Coins(g.farmed)), soft[1], soft[2], soft[3], 1, 1, 1)
    hint("What you hold that the P&L has no purchase for: looted, gathered, or from before AuctionX. It's all value, but there's no cost to measure a gain against.")
    hint("Each character's P&L is its own: something bought on one and mailed to another moves there with what it cost (one mailed before AuctionX watched the mail counts as farmed on the second).")
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", GameTooltip_Hide)
  return box
end

-- The biggest open positions, as many as fit above the farmed line (row i's top is
-- 72 + (i-1)*17 down, 14 tall; the farmed line takes the bottom 28)
function T:FillGains()
  local gb, g = self.gainsBox, self.gains
  if not (gb and g) then return end
  local fit = math.max(0, math.floor(((gb:GetHeight() or 0) - 28 - 86) / 17) + 1)
  for i, r in ipairs(gb.rows) do
    local p = i <= fit and g.positions[i]
    if p then
      r.name:SetText(FI.Tr(p.name .. (self.gainsNames and ("  |cff9e998f" .. p.who .. "|r") or "")))
      if (p.unpriced or 0) >= p.units then
        -- (nothing of it has a price: no gain or loss to show)
        r.gain:SetText(FI.Tr("no price"))
        setColor(r.gain, C.muted)
      else
        r.gain:SetText(FI.Tr(signed(p.gain)))
        setColor(r.gain, signColor(p.gain))
      end
    else
      r.name:SetText(""); r.gain:SetText("")
    end
  end
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------
function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  self.frame = f

  local heading = W.Heading(f, "Net worth")
  heading:SetPoint("TOPLEFT", 18, -14)
  self.total = W.Text(f, 26, C.text, true)
  self.total:SetPoint("TOPLEFT", 18, -32)
  self.change = W.Text(f, 12, C.muted, true)
  self.change:SetPoint("BOTTOMLEFT", self.total, "BOTTOMRIGHT", 14, 3)
  local hit = CreateFrame("Frame", nil, f)
  hit:SetPoint("TOPLEFT", heading, "TOPLEFT", -4, 4)
  hit:SetPoint("BOTTOMRIGHT", self.total, "BOTTOMRIGHT", 4, -4)
  hit:EnableMouse(true)
  hit:SetScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine(FI.Tr("Net worth"))
    tipLine(("Gold, plus what your bags, bank, auctions up and mail on the way would bring at %s prices, less the AH cut (%s)."):format(FI:MarketName(), FI:CutText()))
    tipLine("Auctions count at the market price of the auction house they're on, not your asking price.")
    hint("Soulbound items and gear you're wearing don't count. An alt's gold and bags are as of when you last played them; their bank, when you last opened it.")
    GameTooltip:Show()
  end)
  hit:SetScript("OnLeave", GameTooltip_Hide)

  -- (the refresh waits a frame: the game's menu is still handling the click, and a
  -- refresh can rebuild that menu)
  self.whoChoice = W.Dropdown(f, { { "All characters", "*" } }, function(v)
    T.who = v
    C_Timer.After(0, function() T:Refresh() end)
  end, 190)
  self.whoChoice:SetPoint("TOPRIGHT", -16, -18)

  -- the five parts, side by side
  self.cards = {}
  local row = CreateFrame("Frame", nil, f)
  row:SetPoint("TOPLEFT", 16, -76)
  row:SetPoint("TOPRIGHT", -16, -76)
  row:SetHeight(64)
  for i, def in ipairs(CARDS) do
    local c = card(row, def[2])
    c.key = def[1]
    self.cards[def[1]] = c
    self.cards[i] = c
    c:SetScript("OnEnter", function(b) T:CardTip(b) end)
  end
  row:SetScript("OnSizeChanged", function(_, w)
    local gap = 8
    local cw = (w - gap * (#CARDS - 1)) / #CARDS
    for i = 1, #CARDS do
      local c = T.cards[i]
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", row, "TOPLEFT", (i - 1) * (cw + gap), 0)
      c:SetSize(cw, 64)
    end
  end)

  -- the line on the left, gains on the right
  -- (both grow with the window: the chart takes the extra width, and this row
  -- shares the extra height with the table below)
  local mid = CreateFrame("Frame", nil, f)
  mid:SetPoint("TOPLEFT", 16, -150)
  mid:SetPoint("TOPRIGHT", -16, -150)
  mid:SetHeight(MID_MIN)
  self.mid = mid
  self.chart = buildChart(mid)
  self.gainsBox = buildGains(mid)
  self.chart:SetPoint("TOPLEFT", mid, "TOPLEFT", 0, 0)
  self.chart:SetPoint("BOTTOMRIGHT", self.gainsBox, "BOTTOMLEFT", -8, 0)
  self.gainsBox:SetPoint("TOPRIGHT", mid, "TOPRIGHT", 0, 0)
  self.gainsBox:SetPoint("BOTTOMRIGHT", mid, "BOTTOMRIGHT", 0, 0)
  self.gainsBox:SetWidth(GAINS_MIN_W)
  mid:SetScript("OnSizeChanged", function(_, w)
    T.gainsBox:SetWidth(math.max(GAINS_MIN_W, math.min(GAINS_MAX_W, math.floor(w * 0.32))))
  end)
  self.gainsBox:HookScript("OnSizeChanged", function() T:FillGains() end)
  f:SetScript("OnSizeChanged", function(_, _, h)
    -- what's left under the cards, less the view buttons and the margins
    local avail = (h or 0) - 150 - 38 - 16
    local mh = math.floor(avail * MID_SHARE)
    mh = math.max(MID_MIN, math.min(mh, avail - TABLE_MIN))
    T.mid:SetHeight(math.max(MID_MIN, mh))
  end)

  -- the table: by character or by item
  self.views = W.Choice(f, { "Characters", "Holdings" }, "seg", function(v) T.view = v; T:Refresh() end, 26)
  self.views:SetPoint("TOPLEFT", mid, "BOTTOMLEFT", 0, -8)
  self.views:Select(self.view)
  self.chars = tablePanel(f, "Character", CHAR_COLS, self.charSort, makeCharRow, updateCharRow)
  self.items = tablePanel(f, "Item", ITEM_COLS, self.itemSort, makeItemRow, updateItemRow)
  for _, box in ipairs({ self.chars, self.items }) do
    box:SetPoint("TOPLEFT", mid, "BOTTOMLEFT", 0, -38)
    box:SetPoint("BOTTOMRIGHT", -16, 16)
  end
  f.Refresh = function() T:Refresh() end
  return f
end

-- ---------------------------------------------------------------------------
-- Card tooltips: where each number comes from
-- ---------------------------------------------------------------------------
function T:CardTip(b)
  local s = self.shown
  if not s then return end
  GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
  GameTooltip:AddLine(FI.Tr(b.label:GetText()))
  if b.key == "gold" then
    tipLine("The gold each character carries, saved whenever it changes.")
    if (s.noGold or 0) > 0 then hint(("%d of your characters haven't been seen with this version yet. Log in on them once."):format(s.noGold)) end
  elseif b.key == "bags" then
    tipLine("What's in your bags at market price less the AH cut. Saved whenever your bags change; an alt's as of when you last played them.")
  elseif b.key == "bank" then
    tipLine("What's in your bank at market price less the AH cut, as of the last time you opened it.")
  elseif b.key == "ah" then
    tipLine("Your auctions up right now, at the market price of the auction house they're on (less its cut), not your asking price.")
    if s.ahAtBuyout > 0 then hint(("%d with no market price there count at your buyout."):format(s.ahAtBuyout)) end
    hint("Read each time you open the Auction House.")
  elseif b.key == "mail" then
    local soft = C.soft
    GameTooltip:AddDoubleLine(FI.Tr("Gold from sales"), FI.Tr(FI.Coins(s.mailGold)), soft[1], soft[2], soft[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Items coming back"), FI.Tr(FI.Coins(s.mailItems)), soft[1], soft[2], soft[3], 1, 1, 1)
    hint("Sales pay out an hour later by mail; auctions that ran out send the item back.")
  end
  if (s.unpriced or 0) > 0 and b.key ~= "gold" and b.key ~= "mail" then
    hint(("%s things have no price yet and count as nothing until a scan prices them."):format(FI.Number(s.unpriced)))
  end
  GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Refresh
-- ---------------------------------------------------------------------------
function T:Refresh()
  if not self.frame then return end
  local Pf = FI.Portfolio
  Pf:SaveGold() -- (the character you're on is always current)

  local all, list = Pf:All()
  -- the dropdown: everyone we know of
  local entries = { { "All characters", "*" } }
  local known = {}
  local names = {}
  for _, c in ipairs(list) do entries[#entries + 1] = { c.who, c.who }; known[c.who] = true; names[#names + 1] = c.who end
  table.sort(names)
  local key = table.concat(names, "\1")
  if key ~= self.entriesKey then -- (only rebuild the menu when someone new turns up)
    self.entriesKey = key
    self.whoChoice:SetEntries(entries)
  end
  if self.who ~= "*" and not known[self.who] then self.who = "*" end
  if self.whoChoice.value ~= self.who then self.whoChoice:Select(self.who) end
  self.views:Select(self.view)

  local s, whos = all, {}
  if self.who == "*" then
    for _, c in ipairs(list) do whos[#whos + 1] = c.who end
  else
    for _, c in ipairs(list) do if c.who == self.who then s = c end end
    whos = { self.who }
  end
  self.shown = s

  -- the headline, and its change against a week ago (the saved line is at your
  -- faction's prices, so the change is too)
  self.total:SetText(FI.Tr(FI.Coins(s.total)))
  -- (the line is at your faction's prices: so is its last point)
  local homeAll, homeList = all, list
  if FI.market ~= "home" then homeAll, homeList = Pf:All("home") end
  self.homeTotal = homeAll.total
  if self.who ~= "*" then
    self.homeTotal = nil
    for _, c in ipairs(homeList) do if c.who == self.who then self.homeTotal = c.total end end
  end
  do
    local who = self.who ~= "*" and self.who or nil
    local now = time()
    local before = Pf:WorthAt(now - 7 * DAY, who)
    local label = "this week"
    if not before then
      local h = Pf:History(0, who)
      if h[1] then before, label = h[1][2], "since " .. date("%b %d", h[1][1]) end
    end
    if before and before > 0 and self.homeTotal then
      local d = self.homeTotal - before
      self.change:SetText(FI.Tr(("%s (%s%.1f%%) %s"):format(signed(d), d >= 0 and "+" or "", d / before * 100, label)))
      setColor(self.change, signColor(d))
    else
      self.change:SetText("")
    end
  end

  -- the cards
  local cards = self.cards
  if s.gold then cards.gold.value:SetText(FI.Tr(FI.Coins(s.gold))) else cards.gold.value:SetText("?") end
  cards.bags.value:SetText(FI.Tr(FI.Coins(s.bags)))
  cards.bank.value:SetText(FI.Tr(FI.Coins(s.bank)))
  cards.ah.value:SetText(FI.Tr(FI.Coins(s.ah)))
  cards.mail.value:SetText(FI.Tr(FI.Coins(s.mail)))
  if self.who == "*" then
    cards.gold.sub:SetText(FI.Tr(s.noGold > 0 and ("%d character%s not seen yet"):format(s.noGold, s.noGold == 1 and "" or "s")
      or ("%d character%s"):format(#list, #list == 1 and "" or "s")))
    local banks = 0
    for _, c in ipairs(list) do if c.bankT then banks = banks + 1 end end
    cards.bags.sub:SetText("")
    cards.bank.sub:SetText(FI.Tr(("%d of %d banks seen"):format(banks, #list)))
  else
    cards.gold.sub:SetText(FI.Tr(s.goldT and ("seen " .. FI.Ago(s.goldT)) or "log in on them once"))
    cards.bags.sub:SetText(FI.Tr(s.bagsT and ("seen " .. FI.Ago(s.bagsT)) or "log in on them once"))
    cards.bank.sub:SetText(FI.Tr(s.bankT and ("seen " .. FI.Ago(s.bankT)) or "open their bank once"))
  end
  cards.ah.sub:SetText(FI.Tr(("%d auction%s up"):format(s.ahCount, s.ahCount == 1 and "" or "s")))
  cards.mail.sub:SetText(FI.Tr(s.mail > 0 and (s.mailItems > 0 and "gold and returned items" or "gold from sales") or "nothing on the way"))

  -- unrealized gains
  local g = Pf:Gains(whos, s.held)
  self.gains = g
  local gb = self.gainsBox
  if g.cost > 0 then
    gb.value:SetText(FI.Tr(signed(g.gain)))
    setColor(gb.value, signColor(g.gain))
    gb.sub:SetText(FI.Tr(("%s%.1f%% on %s of open positions"):format(g.gain >= 0 and "+" or "", g.gain / g.cost * 100, FI.Coins(g.cost))))
  elseif (g.unpricedCost or 0) > 0 then
    gb.value:SetText("?")
    setColor(gb.value, C.muted)
    gb.sub:SetText(FI.Tr(("%s units have no price yet (cost %s): scan the AH."):format(FI.Number(g.unpriced), FI.Coins(g.unpricedCost))))
  else
    gb.value:SetText("-")
    setColor(gb.value, C.muted)
    gb.sub:SetText(FI.Tr("No open positions: buy or craft something to sell and it shows here."))
  end
  self.gainsNames = self.who == "*" and #whos > 1 -- (say whose each position is)
  self:FillGains()
  gb.farmed:SetText(FI.Tr(g.farmed > 0 and ("Farmed / no cost known: " .. FI.Coins(g.farmed)) or ""))

  self:DrawChart()

  -- the table
  local byChar = self.view == "Characters"
  self.chars:SetShown(byChar)
  self.items:SetShown(not byChar)
  if byChar then
    local rows = {}
    for _, c in ipairs(list) do
      if self.who == "*" or c.who == self.who then rows[#rows + 1] = c end
    end
    for _, r in ipairs(rows) do r.name = r.who end
    W.SortRows(rows, self.charSort.sort, self.charSort.dir)
    self.chars.rows = rows
    for k, col in pairs(CHAR_MONEY) do col:Fit(rows, k) end
    self.chars.headers:Update()
    self.chars.list:SetCount(#rows)
    self.chars.empty:SetShown(#rows == 0)
    self.chars.empty:SetText(FI.Tr("Nothing yet."))
  else
    local rows = {}
    for id, h in pairs(s.held) do
      local units = h.bags + h.bank + h.ah + h.mail
      if units > 0 then
        -- (valued as the Characters view values them: auctions at their own AH)
        rows[#rows + 1] = { id = id, name = FI:ItemName(id), bags = h.bags, bank = h.bank, ah = h.ah, mail = h.mail,
          value = h.value }
      end
    end
    W.SortRows(rows, self.itemSort.sort, self.itemSort.dir) -- (no price: last)
    self.items.rows = rows
    ITEM_MONEY.value:Fit(rows, "value")
    self.items.headers:Update()
    self.items.list:SetCount(#rows)
    self.items.empty:SetShown(#rows == 0)
    self.items.empty:SetText(FI.Tr("Nothing to show yet: your bags are read as you play, and your bank when you open it."))
  end
end

local function refreshIfShown()
  if T.frame and T.frame:IsVisible() then FI:Debounce("portfolioTab", 0.3, function() T:Refresh() end) end
end
for _, e in ipairs({ "FI_WORTH_CHANGED", "FI_BANK_CHANGED", "FI_AUCTIONS_CHANGED", "FI_ITEM_LOADED", "PLAYER_MONEY", "BAG_UPDATE_DELAYED" }) do
  FI:On(e, refreshIfShown)
end
