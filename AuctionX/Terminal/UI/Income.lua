-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Income tab (Books.lua). Four views:
--   Income   gold in and out by source, for a period
--   Trades   every trade with a player, rated, with the reason on hover
--   Players  your watchlist of players to be careful with
--   Week     this week and last week at a glance
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.IncomeTab
local T = { view = "Income", period = "Week", tradeSort = { sort = "t", dir = -1 }, playerSort = { sort = "name", dir = 1 } }
FI.IncomeTab = T
local W = FI.Widgets
local C = FI.colors

local ROW_H = 30
local AMBER = { 0.91, 0.72, 0.29 }
local PERIODS = { { "Today", "Today" }, { "This week", "Week" }, { "Last week", "Last" }, { "Last 30 days", "30D" }, { "All time", "All" } }
local FLOW_COLS = {
  { key = "tin", label = "In", r = -300 },
  { key = "tout", label = "Out", r = -160 },
  { key = "net", label = "Net", r = -16 },
}
local TRADE_COLS = {
  { key = "gaveV", label = "You gave", r = -470 },
  { key = "gotV", label = "You got", r = -350 },
  { key = "diff", label = "Difference", r = -230 },
  { key = "rate", label = "Rating", r = -130, dir = 1 },
  { key = "t", label = "When", r = -16 },
}
local PLAYER_COLS = {
  { key = "trades", label = "Trades", r = -130 },
  { key = "t", label = "Added", r = -16 },
}
local FLOW_MONEY = { tin = W.MoneyColumn(), tout = W.MoneyColumn(), net = W.MoneyColumn() }
local TRADE_MONEY = { gaveV = W.MoneyColumn(), gotV = W.MoneyColumn(), diff = W.MoneyColumn() }
local RATE_ORDER = { lopsided = 1, check = 2, fair = 3 }
local TIPS = {
  flow = {
    name = "What you were doing when your gold changed: quests, loot, vendors, the Auction House (buys, deposits and sales, including sale gold taken from the mailbox), mail, trades with players, repairs, training and flights. Other: anything AuctionX couldn't place.",
    tin = "Gold that came in from this source in the period.",
    tout = "Gold that went out to this source in the period.",
    net = "In minus Out.",
  },
  trade = {
    name = "The player you traded with. Right-click a row to put them on your watchlist, or take them off.",
    gaveV = "Everything you gave: gold plus items at what they're worth on the AH (their usual price, from listings).",
    gotV = "Everything you got: gold plus items at what they're worth on the AH.",
    diff = "You got minus You gave. Green: you came out ahead. Red: you gave more than you got.",
    rate = function()
      local R = FI.Books.RATE
      return ("Fair: both sides about even, or you came out ahead.\nCheck: you gave %d%%+ and %s+ more than you got, or an item had no AH price to compare.\nLopsided: you gave %d%%+ and %s+ more, or the player is on your watchlist.\n\nA rating is a private estimate from listing prices, not proof of anything. Gifts, crafting orders and guild help will look lopsided."):format(
        R.CHECK * 100, FI.Coins(R.CHECK_MIN), R.LOPSIDED * 100, FI.Coins(R.LOPSIDED_MIN))
    end,
    t = "When the trade went through.",
  },
  player = {
    name = "A player you want to be careful with. Opening a trade with them shows a warning; nothing is ever blocked. Right-click a row to take them off.",
    trades = "How many trades with them are in your books.",
    t = "When you added them.",
  },
}

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function signed(v) return (v >= 0 and "+" or "-") .. FI.Coins(math.abs(v)) end

-- The days a period covers: from, to (local day numbers)
local function span(period)
  local B = FI.Books
  local today = B.LocalDay(time())
  if period == "Today" then return today, today end
  if period == "Week" then return B:WeekStart(), today end
  if period == "Last" then local from = B:WeekStart(time(), 1); return from, from + 6 end
  if period == "30D" then return today - 29, today end
  return 0, today
end

local function newRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local rule = W.Tex(r, C.border, 0.6, "BORDER")
  rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetHeight(1)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", 12, 0)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
  r.cells = {}
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

local function addCells(r, cols, money, nameRight)
  r.name:SetPoint("RIGHT", r, "RIGHT", nameRight, 0)
  for _, col in ipairs(cols) do
    if money[col.key] then
      r.cells[col.key] = W.MoneyCell(r, col.r, money[col.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end
end

-- A table in a box: header, list, a line for when it's empty, a footer
local function buildTable(f, cols, nameLabel, sortState, makeRow, updateRow, tips, top)
  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, top or -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local hc = { { key = "name", label = nameLabel, x = 12, dir = 1, nosort = not sortState } }
  for _, col in ipairs(cols) do
    hc[#hc + 1] = { key = col.key, label = col.label, r = col.r, dir = col.dir or -1, nosort = not sortState }
  end
  local headers = W.SortHeaders(head, hc, sortState or {}, function() T:Refresh() end)
  -- what each column means, on hover (sortable ones also say how to sort)
  for key, tip in pairs(tips) do
    local b = headers.buttons[key]
    if b then
      b:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(FI.Tr(self.col.label), 1, 0.82, 0)
        GameTooltip:AddLine(FI.Tr(type(tip) == "function" and tip() or tip), 1, 1, 1, true)
        if sortState then
          GameTooltip:AddLine(FI.Tr(sortState.sort == key and "Click to reverse the order" or ("Click to sort by " .. self.col.label:lower())), C.soft[1], C.soft[2], C.soft[3])
        end
        GameTooltip:Show()
      end)
      b:HookScript("OnLeave", GameTooltip_Hide)
    end
  end
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  local list = W.List(holder, 40, ROW_H, makeRow, updateRow)
  list:SetAllPoints(holder)
  local empty = W.Text(tbl, 13, C.muted)
  empty:SetPoint("CENTER", holder, "CENTER")
  empty:SetJustifyH("CENTER")
  empty:SetWidth(560)
  empty:SetWordWrap(true)
  local footer = W.Text(tbl, 10, C.muted)
  footer:SetPoint("BOTTOMLEFT", 12, 8)
  footer:SetPoint("RIGHT", -12, 0)
  footer:SetJustifyH("LEFT")
  footer:SetWordWrap(false)
  return { list = list, empty = empty, footer = footer, headers = headers }
end

-- ---------------------------------------------------------------------------
-- Income
-- ---------------------------------------------------------------------------
local function makeFlowRow(parent)
  local r = newRow(parent)
  addCells(r, FLOW_COLS, FLOW_MONEY, -440)
  return r
end
local function updateFlowRow(r, i)
  local x = T.flowRows[i]
  r.row = x
  r.name:SetText(FI.Tr(x.name))
  setColor(r.name, x.total and C.gold or C.text)
  r.cells.tin:SetMoney(x.tin)
  setColor(r.cells.tin, x.tin > 0 and C.text or C.muted)
  r.cells.tout:SetMoney(x.tout)
  setColor(r.cells.tout, x.tout > 0 and C.text or C.muted)
  r.cells.net:SetMoney(x.net, true)
  setColor(r.cells.net, x.net > 0 and C.up or x.net < 0 and C.down or C.muted)
end

function T:RefreshIncome()
  local B = FI.Books
  local from, to = span(self.period)
  local by, tin, tout = B:Totals(from, to)
  local rows = {}
  for _, s in ipairs(B.SOURCES) do
    local e = by[s[1]]
    if e and (e[1] > 0 or e[2] > 0) then
      rows[#rows + 1] = { name = s[2], tin = e[1], tout = e[2], net = e[1] - e[2] }
    end
  end
  table.sort(rows, function(a, b) return math.max(a.tin, a.tout) > math.max(b.tin, b.tout) end)
  if rows[1] then rows[#rows + 1] = { name = "Total", tin = tin, tout = tout, net = tin - tout, total = true } end
  self.flowRows = rows
  for k, col in pairs(FLOW_MONEY) do col:Fit(rows, k) end
  local v = self.flow
  v.list:SetCount(#rows)
  if #rows == 0 then
    v.empty:SetText(FI.Tr("No gold has moved in this period yet.\nAuctionX files every change in your gold from now on: it can't see what happened before it was installed."))
    v.empty:Show()
  else
    v.empty:Hide()
  end
  v.footer:SetText(FI.Tr(("%s  ·  this character only  ·  Auction House includes sale gold taken from the mailbox  ·  hover a header for what it means"):format(FI:Me())))
end

-- ---------------------------------------------------------------------------
-- Trades
-- ---------------------------------------------------------------------------
-- prices: each kind's price each when you traded (0: none), kept with trades since
-- they were; an older trade's items are at today's prices
local function itemLines(label, gold, items, prices)
  if gold == 0 and not items[1] then return end
  GameTooltip:AddLine(FI.Tr(label), 1, 0.82, 0)
  if gold > 0 then GameTooltip:AddDoubleLine(FI.Tr("Gold"), FI.Tr(FI.Coins(gold)), C.soft[1], C.soft[2], C.soft[3], 1, 1, 1) end
  for i = 1, #items, 2 do
    local id, qty = items[i], items[i + 1]
    local p
    if prices then
      p = prices[(i + 1) / 2]
      if not p or p <= 0 then p = nil end
    else
      p = FI:ValuePrice(id, FI:Market("home"))
    end
    local r, g, b = FI:ItemQualityColor(id)
    GameTooltip:AddDoubleLine(FI.Tr(("%s x%d"):format(FI:ItemName(id), qty)), FI.Tr(p and FI.Coins(p * qty) or "no AH price"), r or 1, g or 1, b or 1, p and 1 or C.muted[1], p and 1 or C.muted[2], p and 1 or C.muted[3])
  end
end

local function rateColor(rate) return rate == "lopsided" and C.down or rate == "check" and AMBER or C.soft end

local function makeTradeRow(parent)
  local r = newRow(parent)
  addCells(r, TRADE_COLS, TRADE_MONEY, -590)
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    local B = FI.Books
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:AddLine(FI.Tr(("Trade with %s"):format(x.who)), 1, 1, 1)
    GameTooltip:AddLine(FI.Tr(date("%b %d, %H:%M", x.t)), C.soft[1], C.soft[2], C.soft[3])
    GameTooltip:AddLine(" ")
    local kept = x.gaveP ~= nil or x.gotP ~= nil
    itemLines("You gave", x.give, x.gave, kept and (x.gaveP or {}) or nil)
    itemLines("You got", x.take, x.got, kept and (x.gotP or {}) or nil)
    GameTooltip:AddLine(" ")
    local c = rateColor(x.rate)
    GameTooltip:AddLine(FI.Tr(("%s: %s"):format(B.RATE_NAMES[x.rate] or "?", x.why or "")), c[1], c[2], c[3], true)
    if kept or not (x.gave[1] or x.got[1]) then
      GameTooltip:AddLine(FI.Tr("|cff9e998fItems are counted at their price when you traded. A rating is a private estimate, not proof of anything.|r"), 1, 1, 1, true)
    else
      -- (a trade from before their prices were kept: the rating used the prices then)
      GameTooltip:AddLine(FI.Tr("|cff9e998fItems are shown at today's price; the rating used their price when you traded. A rating is a private estimate, not proof of anything.|r"), 1, 1, 1, true)
    end
    GameTooltip:AddLine(FI.Tr(("|cff9e998fRight-click: %s.|r"):format(B:Watched(x.who) and "take them off your watchlist" or "put them on your watchlist")))
    GameTooltip:Show()
  end)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if not x or button ~= "RightButton" then return end
    local B = FI.Books
    if B:Watched(x.who) then
      B:UnwatchPlayer(x.who)
      FI:Print("%s is off your watchlist.", x.who)
    else
      B:WatchPlayer(x.who)
      FI:Print("%s is on your watchlist: you'll be warned when a trade with them opens.", x.who)
    end
  end)
  return r
end
local function updateTradeRow(r, i)
  local x = T.tradeRows[i]
  r.row = x
  local watched = FI.Books:Watched(x.who)
  r.name:SetText(FI.Tr(x.who .. (watched and "  |cffff7366(watchlist)|r" or "")))
  setColor(r.name, C.text)
  r.cells.gaveV:SetMoney(x.gaveV)
  r.cells.gotV:SetMoney(x.gotV)
  r.cells.diff:SetMoney(x.diff, true)
  setColor(r.cells.diff, x.diff > 0 and C.up or x.diff < 0 and C.down or C.muted)
  r.cells.rate:SetText(FI.Tr(FI.Books.RATE_NAMES[x.rate] or "?"))
  setColor(r.cells.rate, rateColor(x.rate))
  r.cells.t:SetText(FI.Tr(FI.Ago(x.t)))
  setColor(r.cells.t, C.soft)
end

local TRADE_SORT = {
  name = function(x) return x.who:lower() end,
  rate = function(x) return RATE_ORDER[x.rate] or 9 end,
}
function T:RefreshTrades()
  local rows = {}
  local flagged = 0
  for _, t in ipairs(FI.Books:Data().trades) do
    rows[#rows + 1] = setmetatable({ diff = t.gotV - t.gaveV }, { __index = t })
    if t.rate ~= "fair" then flagged = flagged + 1 end
  end
  local st = self.tradeSort
  W.SortRows(rows, st.sort, st.dir, TRADE_SORT[st.sort])
  self.tradeRows = rows
  for k, col in pairs(TRADE_MONEY) do col:Fit(rows, k) end
  local v = self.trades
  v.list:SetCount(#rows)
  if #rows == 0 then
    v.empty:SetText(FI.Tr("No trades with players yet.\nEvery trade that goes through is written down here, with what each side was worth."))
    v.empty:Show()
  else
    v.empty:Hide()
  end
  v.footer:SetText(FI.Tr(("%d trade%s  ·  %d to look at  ·  items at their AH worth when you traded  ·  hover a row for what changed hands, right-click to watch the player"):format(
    #rows, #rows == 1 and "" or "s", flagged)))
end

-- ---------------------------------------------------------------------------
-- Players
-- ---------------------------------------------------------------------------
local function makePlayerRow(parent)
  local r = newRow(parent)
  addCells(r, PLAYER_COLS, {}, -560)
  r.note = W.Text(r, 12, C.soft)
  r.note:SetPoint("LEFT", r, "RIGHT", -550, 0)
  r.note:SetPoint("RIGHT", r, "RIGHT", -210, 0)
  r.note:SetJustifyH("LEFT")
  r.note:SetWordWrap(false)
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:AddLine(FI.Tr(x.name), 1, 1, 1)
    if x.note then GameTooltip:AddLine(FI.Tr(x.note), 1, 0.82, 0, true) end
    GameTooltip:AddLine(FI.Tr("|cff9e998fYou're warned when a trade with them opens. Right-click: take them off.|r"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if x and button == "RightButton" then
      FI.Books:UnwatchPlayer(x.name)
      FI:Print("%s is off your watchlist.", x.name)
    end
  end)
  return r
end
local function updatePlayerRow(r, i)
  local x = T.playerRows[i]
  r.row = x
  r.name:SetText(FI.Tr(x.name))
  r.note:SetText(FI.Tr(x.note or ""))
  r.cells.trades:SetText(FI.Tr(x.trades > 0 and FI.Number(x.trades) or "-"))
  setColor(r.cells.trades, x.trades > 0 and C.text or C.muted)
  r.cells.t:SetText(FI.Tr(FI.Ago(x.t)))
  setColor(r.cells.t, C.soft)
end

function T:RefreshPlayers()
  local B = FI.Books
  local rows = {}
  for _, e in pairs(B:Watchlist()) do
    local n = 0
    for _, t in ipairs(B:Data().trades) do
      if B:Watched(t.who) == e then n = n + 1 end
    end
    rows[#rows + 1] = { name = e.name, note = e.note, t = e.t or 0, trades = n }
  end
  local st = self.playerSort
  W.SortRows(rows, st.sort, st.dir, st.sort == "name" and function(x) return x.name:lower() end or nil)
  self.playerRows = rows
  local v = self.players
  v.list:SetCount(#rows)
  if #rows == 0 then
    v.empty:SetText(FI.Tr("Nobody on your watchlist.\nAdd a player you want to be careful with: you'll get a warning when a trade with them opens. AuctionX never blocks a trade."))
    v.empty:Show()
  else
    v.empty:Hide()
  end
  v.footer:SetText(FI.Tr(("%d player%s  ·  kept on this computer only  ·  right-click a row to take them off"):format(#rows, #rows == 1 and "" or "s")))
end

-- ---------------------------------------------------------------------------
-- Week
-- ---------------------------------------------------------------------------
local function weekCard(f, title)
  local box = W.Box(f, C.panel, C.border)
  box.title = W.Heading(box, title)
  box.title:SetPoint("TOPLEFT", 14, -12)
  box.dates = W.Text(box, 11, C.muted)
  box.dates:SetPoint("TOPRIGHT", -14, -14)
  box.labels = W.Text(box, 12, C.soft)
  box.labels:SetPoint("TOPLEFT", 14, -40)
  box.labels:SetJustifyH("LEFT")
  box.labels:SetSpacing(6)
  box.values = W.Text(box, 12, C.text, true)
  box.values:SetPoint("TOPRIGHT", -14, -40)
  box.values:SetJustifyH("RIGHT")
  box.values:SetSpacing(6)
  return box
end

-- (from the day's date: noon UTC of it is already the next day east of UTC+12)
local function dayText(day)
  local y, m, d = FI.Books.DayDate(day)
  return date("%b %d", time({ year = y, month = m, day = d, hour = 12 }))
end

local function fillWeek(box, w)
  box.dates:SetText(FI.Tr(dayText(w.from) .. " to " .. dayText(w.to)))
  local labels, values = {}, {}
  local function line(l, v) labels[#labels + 1] = l; values[#values + 1] = v end
  if w.tin == 0 and w.tout == 0 and w.trades == 0 then
    box.labels:SetText(FI.Tr("Nothing in your books for this week."))
    box.values:SetText("")
    return
  end
  line("Gold in", FI.Coins(w.tin))
  line("Gold out", FI.Coins(w.tout))
  line("|cffffd100Net|r", ("|cff%s%s|r"):format(w.net >= 0 and "66c761" or "ff7366", signed(w.net)))
  line(" ", " ")
  for _, s in ipairs(w.by) do
    line(s.name, ("|cff%s%s|r"):format(s.net > 0 and "66c761" or s.net < 0 and "ff7366" or "9e998f", signed(s.net)))
  end
  line(" ", " ")
  line("Trades with players", FI.Number(w.trades))
  line("To look at", w.flagged > 0 and ("|cffe8b84a%d|r"):format(w.flagged) or "0")
  box.labels:SetText(FI.Tr(table.concat(labels, "\n")))
  box.values:SetText(FI.Tr(table.concat(values, "\n")))
end

function T:RefreshWeek()
  fillWeek(self.thisWeek, FI.Books:Week(0))
  fillWeek(self.lastWeek, FI.Books:Week(1))
  self.reportToggle:SetOn(FI.settings.weekReport ~= false)
end

-- ---------------------------------------------------------------------------
function T:Build(parent)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab
  self.flowRows, self.tradeRows, self.playerRows = {}, {}, {}

  local views = W.Choice(tab, { "Income", "Trades", "Players", "Week" }, "seg", function(v) T.view = v; T:Refresh() end, 26)
  views:SetPoint("TOPLEFT", 16, -16)
  views:Select(self.view)
  self.viewChoice = views
  local function sub()
    local f = CreateFrame("Frame", nil, tab)
    f:SetAllPoints()
    f:Hide()
    return f
  end

  -- Income
  local f = sub()
  self.flowFrame = f
  local period = W.Dropdown(f, PERIODS, function(v) T.period = v; T:Refresh() end, 120, "Period")
  period:SetPoint("LEFT", views, "RIGHT", 20, 0)
  period:Select(self.period)
  self.flow = buildTable(f, FLOW_COLS, "Source", nil, makeFlowRow, updateFlowRow, TIPS.flow)

  -- Trades
  f = sub()
  self.tradesFrame = f
  self.trades = buildTable(f, TRADE_COLS, "Player", self.tradeSort, makeTradeRow, updateTradeRow, TIPS.trade)

  -- Players
  f = sub()
  self.playersFrame = f
  local name = W.EditBox(f, 170, "Player name", true)
  name:SetPoint("LEFT", views, "RIGHT", 24, 0)
  local note = W.EditBox(f, 260, "Why (optional)", true)
  note:SetPoint("LEFT", name, "RIGHT", 14, 0)
  local add = W.Button(f, "Add", 70, 26)
  add:SetPoint("LEFT", note, "RIGHT", 10, 0)
  local function addPlayer()
    local n = name:GetText() or ""
    if n:gsub("%s", "") == "" then return end
    FI.Books:WatchPlayer(n, note:GetText())
    name:SetText(""); note:SetText("")
    name:ClearFocus(); note:ClearFocus()
  end
  add:SetScript("OnClick", addPlayer)
  name:SetScript("OnEnterPressed", addPlayer)
  note:SetScript("OnEnterPressed", addPlayer)
  self.players = buildTable(f, PLAYER_COLS, "Player", self.playerSort, makePlayerRow, updatePlayerRow, TIPS.player)

  -- Week
  f = sub()
  self.weekFrame = f
  self.thisWeek = weekCard(f, "This week")
  self.thisWeek:SetPoint("TOPLEFT", 16, -54)
  self.thisWeek:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, 16)
  self.lastWeek = weekCard(f, "Last week")
  self.lastWeek:SetPoint("TOPLEFT", f, "TOP", 6, -54)
  self.lastWeek:SetPoint("BOTTOMRIGHT", -16, 16)
  self.reportToggle = W.Toggle(f, "Show last week's report at the first login of a week", function(on)
    FI.settings.weekReport = on and true or false
  end)
  self.reportToggle:SetPoint("LEFT", views, "RIGHT", 20, 0)

  tab.Refresh = function() T:Refresh() end
  return tab
end

function T:Refresh()
  if not self.frame then return end
  self.viewChoice:Select(self.view)
  self.flowFrame:SetShown(self.view == "Income")
  self.tradesFrame:SetShown(self.view == "Trades")
  self.playersFrame:SetShown(self.view == "Players")
  self.weekFrame:SetShown(self.view == "Week")
  if self.view == "Trades" then return self:RefreshTrades() end
  if self.view == "Players" then return self:RefreshPlayers() end
  if self.view == "Week" then return self:RefreshWeek() end
  self:RefreshIncome()
end

FI:On("FI_BOOKS_CHANGED", function()
  FI:Debounce("booksRefresh", 0.5, function()
    if T.frame and T.frame:IsVisible() then T:Refresh() end
  end)
end)
