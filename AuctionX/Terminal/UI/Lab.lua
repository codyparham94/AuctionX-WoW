-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Strategy Lab tab (Opportunities). Picks a strategy and a basket
-- of items, replays the strategy over their past prices (Lab.lua) and ranks the items.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.LabTab
local T = {
  strategy = "weekly", buy = "Best", sell = "Best", dip = "20%", hold = "7 days",
  basket = "All", daily = true, sortState = { sort = "week", dir = -1 },
}
FI.LabTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
local COLS = {
  { key = "rule", label = "Strategy", r = -600 },
  { key = "trades", label = "Won", r = -536 },
  { key = "pct", label = "Avg Return", r = -452 },
  { key = "profit", label = "Profit Each", r = -362 },
  { key = "worst", label = "Worst", r = -294 },
  { key = "sold", label = "Volume", r = -214 },
  { key = "week", label = "Profit/Week", r = -96 },
  { key = "days", label = "Days", r = -16 },
}
local NAME_RIGHT = -690
local MONEY = { profit = W.MoneyColumn(), week = W.MoneyColumn() }
local SORT_GET = {
  name = function(x) return x.name end,
  rule = function(x) return x.r.buyDow and (x.r.buyDow * 10 + x.r.sellDow) or x.r.n end,
  trades = function(x) return x.r.wins / x.r.n * 1000 + x.r.n end,
  pct = function(x) return x.r.pct end,
  profit = function(x) return x.r.profit end,
  worst = function(x) return x.r.worst end,
  sold = function(x) return x.soldPerDay end,
  week = function(x) return x.perWeek end,
  days = function(x) return x.days end,
}
local DAYS_PICK = { { "Best day", "Best" }, "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local DOW = { Mon = 1, Tue = 2, Wed = 3, Thu = 4, Fri = 5, Sat = 6, Sun = 7 }
local DIPS = { ["10%"] = 0.10, ["20%"] = 0.20, ["30%"] = 0.30 }
local HOLDS = { ["3 days"] = 3, ["7 days"] = 7, ["14 days"] = 14 }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function pctText(v) return v and ("%s%.1f%%"):format(v >= 0 and "+" or "", v) or "-" end
local function perDay(n)
  if not n then return "-" end
  if n < 10 then return (("%.1f"):format(n):gsub("%.0$", "")) end
  return FI.Number(n)
end
-- a local day number as "Mon Nov 17" (noon of that day, so time zones can't tip it over)
local function dayLabel(d) return date("!%a %b %d", d * 86400 + 43200) end

-- the options a test runs with
local function opts()
  return {
    basket = T.basket, strategy = T.strategy, daily = T.daily,
    buyDow = DOW[T.buy], sellDow = DOW[T.sell], dip = DIPS[T.dip] or 0.2, maxHold = HOLDS[T.hold] or 7,
  }
end
local function optsKey(o)
  return table.concat({ o.basket, o.strategy, tostring(o.daily), tostring(o.buyDow), tostring(o.sellDow), o.dip, o.maxHold }, "|")
end

local function ruleText(r)
  if r.buyDow then return FI.Lab.DAY_NAMES[r.buyDow] .. " > " .. FI.Lab.DAY_NAMES[r.sellDow] end
  return ("-%d%%, %dd"):format(r.dip * 100, r.maxHold)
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
      local fs = W.Text(r, col.key == "rule" and 12 or W.SIZE.cell, C.text, col.key ~= "rule")
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    local res = x.r
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    local m = C.soft
    if res.buyDow then
      GameTooltip:AddLine(FI.Tr(("Buy on %s, sell on %s"):format(FI.Lab.DAY_FULL[res.buyDow], FI.Lab.DAY_FULL[res.sellDow])), 1, 0.82, 0)
      if res.walk then
        GameTooltip:AddLine(FI.Tr("|cff9e998fTested walk-forward: each week's days were picked from the weeks before it only, then that week was traded. These are its latest picks.|r"), 1, 1, 1, true)
      end
    else
      GameTooltip:AddLine(FI.Tr(("Buy %d%% under its 14-day median, sell back at it (or after %d days)"):format(res.dip * 100, res.maxHold)), 1, 0.82, 0, true)
    end
    -- each trade, newest first (up to 8)
    for i = #res.trades, math.max(1, #res.trades - 7), -1 do
      local tr = res.trades[i]
      local c = tr.profit > 0 and C.up or C.down
      GameTooltip:AddDoubleLine(FI.Tr(("%s  %s > %s%s"):format(dayLabel(tr.buyDay), FI.Coins(tr.buy), FI.Coins(tr.sell), tr.open and "  (still held: its last day's price)" or "")),
        FI.Tr(pctText(tr.pct)), m[1], m[2], m[3], c[1], c[2], c[3])
    end
    if #res.trades > 8 then GameTooltip:AddLine(FI.Tr(("...and %d older"):format(#res.trades - 8)), m[1], m[2], m[3]) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(FI.Tr("Won"), FI.Tr(("%d of %d"):format(res.wins, res.n)), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Average, after the " .. FI:CutText() .. " AH cut"), FI.Tr(pctText(res.pct)), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddLine(FI.Tr(("|cff9e998fEach sale is counted %d%% under the day's price (you get undercut), less one deposit for a relist.|r")
      :format(FI.Lab.UNDERCUT * 100)), 1, 1, 1, true)
    GameTooltip:AddDoubleLine(FI.Tr("Best / worst"), FI.Tr(pctText(res.best) .. " / " .. pctText(res.worst)), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Profit a week"), FI.Tr(("%s (%d a time)"):format(FI.Coins(x.perWeek), x.units)), m[1], m[2], m[3], C.up[1], C.up[2], C.up[3])
    GameTooltip:AddLine(FI.Tr(("|cff9e998fUnits a time: a tenth of a day's estimated sales (%s a day), so selling them doesn't crash the price.|r")
      :format(perDay(x.soldPerDay))), 1, 1, 1, true)
    if res.n < FI.Lab.FIRM_TRADES then
      GameTooltip:AddLine(FI.Tr(("|cffe8b84aEarly: seen only %d times. A pattern to watch, not a sure thing.|r"):format(res.n)), 1, 1, 1, true)
    end
    GameTooltip:AddLine(FI.Tr("|cff9e998fClick: profile. Right-click: chart. Shift-click: link.|r"))
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if not x then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(x.id)
      if link then ChatEdit_InsertLink(link) end
    else
      FI.ChartTab.view = button == "RightButton" and "Chart" or "Profile"
      FI.UI:ShowItem(x.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local x = T.rows[i]
  r.row = x
  local res = x.r
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(FI.Tr(x.name))
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  r.cells.rule:SetText(FI.Tr(ruleText(res)))
  setColor(r.cells.rule, C.soft)
  -- a pattern seen fewer than FIRM_TRADES times is early: amber
  r.cells.trades:SetText(FI.Tr(("%d/%d"):format(res.wins, res.n)))
  setColor(r.cells.trades, res.n < FI.Lab.FIRM_TRADES and C.gold or res.wins == res.n and C.text or C.soft)
  r.cells.pct:SetText(FI.Tr(pctText(res.pct)))
  setColor(r.cells.pct, FI.ChangeColor(res.pct))
  r.cells.profit:SetMoney(res.profit, true)
  setColor(r.cells.profit, C.text)
  r.cells.worst:SetText(FI.Tr(pctText(res.worst)))
  setColor(r.cells.worst, res.worst < 0 and C.down or C.soft)
  r.cells.sold:SetText(FI.Tr(perDay(x.soldPerDay)))
  setColor(r.cells.sold, C.text)
  r.cells.week:SetMoney(x.perWeek, true)
  setColor(r.cells.week, x.perWeek > 0 and C.up or C.down)
  r.cells.days:SetText(FI.Tr(tostring(x.days)))
  setColor(r.cells.days, x.days < 14 and C.down or C.soft)
end

function T:Build(parent)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab
  self.rows = {}

  local strat = W.Dropdown(tab, { { "Weekly flip", "weekly" }, { "Buy the dip", "dip" } },
    function(v) T.strategy = v; T:Refresh() end, 130, "Strategy")
  strat:SetPoint("TOPLEFT", 16, -16)
  strat:Select(self.strategy)
  self.stratChoice = strat

  -- weekly flip: which days
  local buy = W.Dropdown(tab, DAYS_PICK, function(v) T.buy = v; T:Refresh() end, 100, "Buy on")
  buy:SetPoint("LEFT", strat, "RIGHT", 16, 0)
  buy:Select(self.buy)
  local sell = W.Dropdown(tab, DAYS_PICK, function(v) T.sell = v; T:Refresh() end, 100, "Sell on")
  sell:SetPoint("LEFT", buy, "RIGHT", 12, 0)
  sell:Select(self.sell)
  -- buy the dip: how far under, how long to wait
  local dip = W.Dropdown(tab, { "10%", "20%", "30%" }, function(v) T.dip = v; T:Refresh() end, 100, "Dip")
  dip:SetPoint("LEFT", strat, "RIGHT", 16, 0)
  dip:Select(self.dip)
  local hold = W.Dropdown(tab, { "3 days", "7 days", "14 days" }, function(v) T.hold = v; T:Refresh() end, 100, "Hold up to")
  hold:SetPoint("LEFT", dip, "RIGHT", 12, 0)
  hold:Select(self.hold)
  self.weeklyCtl, self.dipCtl = { buy, sell }, { dip, hold }

  local basket = W.Dropdown(tab, FI.Lab.BASKETS, function(v) T.basket = v; T:Refresh() end, 170, "Basket")
  basket:SetPoint("LEFT", sell, "RIGHT", 16, 0)
  basket:Select(self.basket)
  self.basketChoice = basket

  local daily = W.Button(tab, "Sells daily", nil, 26, "pill")
  daily:SetPoint("TOPRIGHT", -16, -16)
  daily:SetSelected(self.daily)
  daily:SetScript("OnClick", function(b) T.daily = not T.daily; b:SetSelected(T.daily); T:Refresh() end)
  daily:SetScript("OnEnter", function(b)
    b:Refresh()
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(FI.Tr("Sells daily"))
    GameTooltip:AddLine(FI.Tr("Only items with at least 1 estimated sale a day: a strategy needs buyers to sell to."), 0.82, 0.82, 0.82, true)
    GameTooltip:Show()
  end)
  daily:SetScript("OnLeave", function(b) b:Refresh(); GameTooltip_Hide() end)

  local tbl = W.Box(tab, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = -1 } end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  self.list = W.List(holder, ROWS, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)

  self.empty = W.Text(tbl, 13, C.muted)
  self.empty:SetPoint("CENTER", holder, "CENTER")
  self.empty:SetJustifyH("CENTER")
  self.empty:SetWidth(600)
  self.empty:SetWordWrap(true)

  self.footer = W.Text(tbl, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  tab.Refresh = function() T:Refresh() end
  return tab
end

function T:Refresh()
  if not self.frame then return end
  local weekly = self.strategy ~= "dip"
  self.stratChoice:Select(self.strategy)
  self.basketChoice:Select(self.basket)
  for _, c in ipairs(self.weeklyCtl) do c:SetShown(weekly) end
  for _, c in ipairs(self.dipCtl) do c:SetShown(not weekly) end
  self.basketChoice:ClearAllPoints()
  self.basketChoice:SetPoint("LEFT", weekly and self.weeklyCtl[2] or self.dipCtl[2], "RIGHT", 16, 0)

  local LB = FI.Lab
  local days, first = LB:Coverage()
  local o = opts()
  local key = optsKey(o)
  local res = LB.results
  local realm = FI:Realm()
  local packed = FI.Pack:Items(realm)
  local job = LB.running or res
  if not job or job.key ~= key or job.market ~= realm or job.scan ~= realm.lastScan or job.pack ~= packed then
    LB:Run(o)
    LB.running.key, LB.running.market, LB.running.scan, LB.running.pack = key, realm, realm.lastScan, packed
  end
  if LB.running then
    self.rows = {}
    self.list:SetCount(0)
    self.empty:SetText(FI.Tr(("Testing %s items on %d days of prices..."):format(FI.Number(LB.running.total), days)))
    self.empty:Show()
    self.footer:SetText("")
    return
  end
  local rows = {}
  for _, x in ipairs(res.rows) do
    x.name = x.name or FI:ItemName(x.id)
    rows[#rows + 1] = x
  end
  -- firm results (seen FIRM_TRADES+ times) first, early ones after: each part in the chosen order
  local st = self.sortState
  local firm, early = {}, {}
  for _, x in ipairs(rows) do
    if x.r.n >= LB.FIRM_TRADES then firm[#firm + 1] = x else early[#early + 1] = x end
  end
  W.SortRows(firm, st.sort, st.dir, SORT_GET[st.sort])
  W.SortRows(early, st.sort, st.dir, SORT_GET[st.sort])
  rows = firm
  for _, x in ipairs(early) do rows[#rows + 1] = x end
  self.rows = rows
  for k, col in pairs(MONEY) do
    col:Fit(rows, function(x) return k == "week" and x.perWeek or x.r.profit end)
  end
  local fkey = key .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)
  if days < LB.MIN_DAYS then
    self.empty:SetText(FI.Tr(("The Lab needs at least %d days of prices to test on; this market has %d so far. Scans add a day at a time."):format(LB.MIN_DAYS, days)))
    self.empty:Show()
  elseif #rows == 0 then
    self.empty:SetText(FI.Tr(weekly and "No item in this basket has made money with these days on at least 3 weeks yet. Try 'Best day', another basket, or turn off 'Sells daily'."
      or "No item in this basket dipped this far at least 3 times yet. Try a smaller dip or another basket."))
    self.empty:Show()
  else
    self.empty:Hide()
  end
  local weeks = math.floor(days / 7)
  self.footer:SetText(FI.Tr(("%s items tested on %d days (%d weeks, since %s), after the %s AH cut, %d%% undercut and a deposit. Seen %d+ times first; amber = fewer so far.")
    :format(FI.Number(res.total), days, weeks, first and date("%b %d", first) or "-", FI:CutText(), LB.UNDERCUT * 100, LB.FIRM_TRADES)))
end

FI:On("FI_LAB_DONE", function()
  if T.frame and T.frame:IsVisible() then T:Refresh() end
end)
