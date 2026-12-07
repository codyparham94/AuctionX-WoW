-- AuctionX: the Bank page (sidebar: Portfolio > Bank). What every character keeps in
-- the bank, grouped by character, with what each item is worth and how it trades:
-- value each and in all (the same valuation as Net Worth: FI.Portfolio.Worth, market
-- price capped at the usual price, less the AH cut), today's market price, the 7-day
-- price change (usual price now against a week ago), sales a day on the whole AH, and
-- how many days your stack takes to sell when it waits its turn behind what's listed
-- (Days to sell = (listed + yours) / sold a day: sales go to the AH's supply in turn,
-- so yours sell at your share of it). The bank copies are the ones Ledger.lua saves each time a bank opens
-- (FI:Market("home").bank[who] = { t, items = { [id] = n }, bound }).
---@type string, AuctionXTerminal
local AX = select(2, ...)
local FI = AX.Terminal
---@class AXT.BankTab
local T = { who = "*", state = { sort = "worth", dir = -1 } }
FI.BankTab = T
local W = FI.Widgets
local C = FI.colors

local ROW_H = 26
local WEEK = 7          -- "sells within a week"
local SLOW_DAYS = 30    -- a stack that needs more days of sales than this is slow
T.WEEK, T.SLOW_DAYS = WEEK, SLOW_DAYS

local COLS = {
  { key = "qty", label = "Qty", r = -565, dir = -1 },
  { key = "each", label = "Value each", r = -485, dir = -1 },
  { key = "market", label = "Market", r = -395, dir = -1 },
  { key = "c7", label = "7 days", r = -315, dir = -1 },
  { key = "sold", label = "Sold/day", r = -235, dir = -1 },
  { key = "days", label = "Days to sell", r = -150, dir = 1 },
  { key = "worth", label = "Total", r = -16, dir = -1 },
}
local MONEY = { each = W.MoneyColumn(), market = W.MoneyColumn(), worth = W.MoneyColumn() }
local CARDS = {
  { "worth", "Bank value" },
  { "change", "Change in 7 days" },
  { "week", "Sells within a week" },
  { "slow", "Slow or not selling" },
}

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function tipLine(text) GameTooltip:AddLine(text, 0.82, 0.82, 0.82, true) end
local function hint(text) GameTooltip:AddLine(text, 0.55, 0.58, 0.64, true) end
local function pair(label, value)
  local s = C.soft
  GameTooltip:AddDoubleLine(label, value, s[1], s[2], s[3], 1, 1, 1)
end
local function signed(v)
  if not v then return "-" end
  return (v >= 0 and "+" or "-") .. FI.Coins(math.abs(math.floor(v + 0.5)))
end

-- "0.4", "12", "1,250": sales a day
local function rate(v)
  if not v then return "-" end
  if v < 10 then return ("%.1f"):format(v) end
  return FI.Number(math.floor(v + 0.5))
end

-- "<1", "2.5", "40": days of the AH's sales your stack is
local function daysText(v)
  if not v then return "-" end
  if v < 1 then return "<1" end
  if v < 10 then return ("%.1f"):format(v) end
  return FI.Number(math.floor(v + 0.5))
end

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------
-- How one item trades, at the market `realm` (cached per call of T:Data)
-- The item's usual price around `at`: the median of its daily average market prices
-- over the `span` days (default 3) up to `at`, troll prices left out (like the usual
-- price FI:ValuePrice caps a value at, but able to look back). nil without any.
-- The 7-day change used to compare today's single market price with one point a week
-- ago (3.20.1): with a scan or two a day back then, one odd listing swung it 100%+.
local DAY = 86400
T.WEEK_SPAN = 4 -- days of history a week back that make the price "a week ago"
function T.UsualAt(it, at, span)
  span = (span or 3) * DAY
  local h = it and it.h
  if not h then return nil end
  local H, STRIDE = FI.History, FI.History.STRIDE
  local byDay, days = {}, {}
  for i = #h - STRIDE + 1, 1, -STRIDE do
    local t, m = h[i], h[i + 1]
    if t <= at then
      if at - t > span then break end
      if m > 0 and t ~= it.packT and not H.Bad(h, i) then
        local d = math.floor(t / DAY)
        local e = byDay[d]
        if not e then e = { sum = 0, n = 0 }; byDay[d] = e; days[#days + 1] = e end
        e.sum, e.n = e.sum + m, e.n + 1
      end
    end
  end
  if #days == 0 then return nil end
  local v = {}
  for i, e in ipairs(days) do v[i] = e.sum / e.n end
  table.sort(v)
  return v[math.floor((#v + 1) / 2)]
end

-- Units sold a day on the whole AH: the terminal's scan estimate (units bought from the
-- cheap end of the book, so listings cancelled above the market don't count), else
-- AuctionX's own figure (the Crafts "Sold/d": Blizzard API history, scans, TSM).
local function soldPerDay(id, st)
  if st.soldPerDay then return st.soldPerDay end
  local ok, v = pcall(function() return AX.GonePerDay and AX.GonePerDay(id) end)
  if ok and v and v > 0 then return v end
  return nil
end
T.SoldPerDay = soldPerDay

local function trade(id, realm, now, cache)
  local s = cache[id]
  if s then return s end
  local it = FI:Item(id, realm)
  local st = it and FI.History.Stats(it, now) or {}
  local nowUsual, weekUsual = T.UsualAt(it, now), T.UsualAt(it, now - 7 * DAY, T.WEEK_SPAN)
  s = {
    each = FI:ValuePrice(id, realm),
    market = FI:Price(id, realm),
    min = st.min,
    listed = st.qty,
    c7 = (nowUsual and weekUsual) and (nowUsual - weekUsual) / weekUsual * 100 or nil,
    c24 = st.c24,
    sold = T.SoldPerDay(id, st),
    seen = st.seen,
  }
  cache[id] = s
  return s
end

---Every character's bank, or one character's (`who`), at the market `which` (nil: the
---one you're viewing).
---Returns { groups = { { who, t?, bound, units, worth, rows } }, worth, units, stacks,
---  unpriced, change, week, slow, slowUnits, seen, total = characters }.
---Each row: { id, name, who, qty, each, market, min, listed, c7, c24, sold, days, worth }.
---`worth` is after the AH cut, like Net Worth's bank card; `each` is before it.
function T:Data(who, which)
  which = which or FI.market
  local realm = FI:Market(which)
  local home = FI:Market("home")
  local banks = home.bank or {}
  local now = time()
  local cache = {}
  local out = { groups = {}, worth = 0, units = 0, stacks = 0, unpriced = 0, change = 0, week = 0, slow = 0,
    slowUnits = 0, seen = 0, total = 0 }
  local names = FI.Portfolio and FI.Portfolio:Characters() or {}
  if not FI.Portfolio then
    for name in pairs(banks) do names[#names + 1] = name end
    table.sort(names)
  end
  local cut = 1 - FI:CutRate(which)
  for _, name in ipairs(names) do
    if who == "*" or who == nil or who == name then
      out.total = out.total + 1
      local b = banks[name]
      local g = { who = name, t = b and b.t, bound = b and b.bound or 0, units = 0, worth = 0, rows = {} }
      if b then out.seen = out.seen + 1 end
      for id, n in pairs(b and b.items or {}) do
        local s = trade(id, realm, now, cache)
        local worth = FI.Portfolio and FI.Portfolio.Worth(id, n, which) or (s.each and s.each * n * cut)
        local r = { id = id, name = FI:ItemName(id), who = name, qty = n, each = s.each, market = s.market,
          min = s.min, listed = s.listed, c7 = s.c7, c24 = s.c24, sold = s.sold, worth = worth }
        -- your stack sells when the AH's supply ahead of it has: listed + yours over
        -- what sells a day (the same as your share of the sales, n / (listed + n))
        if s.sold and s.sold > 0 then r.days = ((s.listed or 0) + n) / s.sold end
        g.rows[#g.rows + 1] = r
        g.units = g.units + n
        out.units = out.units + n
        out.stacks = out.stacks + 1
        if worth then
          g.worth = g.worth + worth
          out.worth = out.worth + worth
          -- what it was worth a week ago, at the price then
          if s.c7 and s.c7 > -100 then out.change = out.change + worth - worth / (1 + s.c7 / 100) end
          -- the part that sells within a week, waiting its turn behind what's listed
          if r.days then
            out.week = out.week + worth * math.max(0, math.min(1, (WEEK * s.sold - (s.listed or 0)) / n))
          end
          if not (r.days and r.days <= SLOW_DAYS) then
            out.slow = out.slow + worth
            out.slowUnits = out.slowUnits + n
          end
        else
          out.unpriced = out.unpriced + 1
        end
      end
      out.groups[#out.groups + 1] = g
    end
  end
  -- richest bank first; banks never seen last
  table.sort(out.groups, function(a, b)
    if (a.t ~= nil) ~= (b.t ~= nil) then return a.t ~= nil end
    if a.worth ~= b.worth then return a.worth > b.worth end
    return a.who < b.who
  end)
  return out
end

-- The list: a heading row per character (when showing all of them) and its items under
-- it, sorted by the picked column within each character.
function T:Rows(data, all)
  local rows = {}
  for _, g in ipairs(data.groups) do
    W.SortRows(g.rows, self.state.sort, self.state.dir)
    if all then rows[#rows + 1] = { group = g, name = g.who } end
    for _, r in ipairs(g.rows) do rows[#rows + 1] = r end
  end
  return rows
end

-- ---------------------------------------------------------------------------
-- Rows
-- ---------------------------------------------------------------------------
local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.bg = W.RowBg(r)
  r.band = W.Tex(r, C.side, 1, "BACKGROUND")
  r.band:SetAllPoints()
  r.band:Hide()
  local rule = W.Tex(r, C.border, 0.6, "BORDER")
  rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(18, 18)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", -600, 0)
  r.name:SetWordWrap(false)
  -- a character heading's note ("bank seen 2 days ago"), right after the name and
  -- inside the name column (it ran over the Qty column in 3.20.1)
  r.note = W.Text(r, W.SIZE.hint, C.muted)
  r.note:SetPoint("RIGHT", r, "RIGHT", -600, 0)
  r.note:SetJustifyH("LEFT")
  r.note:SetWordWrap(false)
  r.cells = {}
  for _, c in ipairs(COLS) do
    if MONEY[c.key] then
      r.cells[c.key] = W.MoneyCell(r, c.r, MONEY[c.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", c.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[c.key] = fs
    end
  end
  r:SetScript("OnClick", function(self, button)
    local row = self.row
    if not row then return end
    if row.group then
      if not row.group.t then return end
      T.who = row.group.who
      C_Timer.After(0, function() T:Refresh() end)
    elseif IsModifiedClick and IsModifiedClick("CHATLINK") then
      local _, link = FI.GetItemInfo(row.id)
      if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
    elseif FI.UI and button ~= "RightButton" then
      FI.UI:ShowItem(row.id)
    end
  end)
  r:SetScript("OnEnter", function(self) T:RowTip(self) end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

local function updateRow(r, i)
  local row = T.rows[i]
  r.row = row
  if r.bg.SetStripe then r.bg:SetStripe(i) end
  local g = row.group
  r.band:SetShown(g ~= nil)
  if g then
    r.icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_10_Blue")
    r.name:SetText(g.who .. (g.who == UnitName("player") and "  |cff9e998f(you)|r" or ""))
    setColor(r.name, C.gold)
    r.note:SetText(g.t and ("bank seen " .. FI.Ago(g.t)) or "bank not seen yet")
    r.note:SetPoint("LEFT", r.name, "LEFT", math.ceil(r.name:GetStringWidth() or 0) + 10, 0)
    r.cells.qty:SetText(g.t and FI.Number(g.units) or "")
    for _, k in ipairs({ "each", "market", "c7", "sold", "days" }) do r.cells[k]:SetText("") end
    if g.t then r.cells.worth:SetMoney(g.worth) else r.cells.worth:SetText("") end
    setColor(r.cells.qty, C.soft)
    setColor(r.cells.worth, C.gold)
    return
  end
  r.note:SetText("")
  r.icon:SetTexture(FI:ItemIcon(row.id))
  r.name:SetText(row.name)
  r.name:SetTextColor(FI:ItemQualityColor(row.id))
  r.cells.qty:SetText(FI.Number(row.qty))
  setColor(r.cells.qty, C.text)
  for _, k in ipairs({ "each", "market" }) do
    if row[k] then r.cells[k]:SetMoney(row[k]) else r.cells[k]:SetText("-") end
    setColor(r.cells[k], row[k] and C.text or C.muted)
  end
  r.cells.c7:SetText(FI.Percent(row.c7))
  setColor(r.cells.c7, FI.ChangeColor(row.c7))
  r.cells.sold:SetText(rate(row.sold))
  setColor(r.cells.sold, row.sold and C.text or C.muted)
  r.cells.days:SetText(daysText(row.days))
  setColor(r.cells.days, not row.days and C.muted or (row.days > SLOW_DAYS and C.down or (row.days <= WEEK and C.up or C.text)))
  if row.worth then r.cells.worth:SetMoney(row.worth) else r.cells.worth:SetText("no price") end
  setColor(r.cells.worth, row.worth and C.text or C.muted)
end

function T:RowTip(r)
  local row = r.row
  if not row then return end
  GameTooltip:SetOwner(r, "ANCHOR_CURSOR_RIGHT")
  local g = row.group
  if g then
    GameTooltip:AddLine(g.who)
    if g.t then
      pair("Bank seen", FI.Ago(g.t))
      pair("Worth (after the AH cut)", FI.Coins(math.floor(g.worth + 0.5)))
      pair("Items", ("%s in %d stack%s"):format(FI.Number(g.units), #g.rows, #g.rows == 1 and "" or "s"))
      if g.bound > 0 then hint(("%d soulbound stack%s not counted."):format(g.bound, g.bound == 1 and "" or "s")) end
      hint("Click to see only this character.")
    else
      tipLine("Open this character's bank once and AuctionX remembers what's in it.")
    end
    GameTooltip:Show()
    return
  end
  GameTooltip:SetItemByID(row.id)
  GameTooltip:AddLine(" ")
  if row.worth then
    pair("Counted at", FI.Coins(math.floor(row.worth + 0.5)))
    hint(("%s x %s, less the %s cut (the same value as Net Worth)."):format(FI.Number(row.qty), FI.Coins(math.floor(row.each + 0.5)), FI:CutText()))
  else
    hint("No AH price yet: not counted.")
  end
  if row.market then pair("Market price now", FI.Coins(row.market)) end
  if row.min then pair("Lowest listing", FI.Coins(row.min)) end
  if row.listed then pair("Listed on the AH", FI.Number(row.listed)) end
  if row.c24 then pair("Price, last 24 h", FI.ColoredPercent(row.c24)) end
  if row.c7 then pair("Price, last 7 days", FI.ColoredPercent(row.c7)) end
  if row.sold then
    pair("Sold a day (whole AH)", rate(row.sold))
    pair("Days to sell yours", daysText(row.days))
    hint(("Behind the %s listed now, at today's pace: (listed + yours) / sold a day."):format(FI.Number(row.listed or 0)))
  else
    hint("Sales a day not known yet: it takes a few scans hours apart.")
  end
  -- in every bank: who else keeps some
  if self.data and self.who == "*" then
    local others = {}
    for _, gr in ipairs(self.data.groups) do
      for _, o in ipairs(gr.rows) do
        if o.id == row.id and o.who ~= row.who then others[#others + 1] = ("%s (%s)"):format(o.who, FI.Number(o.qty)) end
      end
    end
    if #others > 0 then hint("Also in the bank of " .. table.concat(others, ", ")) end
  end
  hint("Click: chart. Shift-click: link.")
  GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Build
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

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  self.frame = f

  local heading = W.Heading(f, "Bank")
  heading:SetPoint("TOPLEFT", 18, -14)
  self.total = W.Text(f, 26, C.text, true)
  self.total:SetPoint("TOPLEFT", 18, -32)
  self.summary = W.Text(f, 12, C.muted)
  self.summary:SetPoint("BOTTOMLEFT", self.total, "BOTTOMRIGHT", 14, 3)

  self.whoChoice = W.Dropdown(f, { { "All characters", "*" } }, function(v)
    T.who = v
    C_Timer.After(0, function() T:Refresh() end)
  end, 190)
  self.whoChoice:SetPoint("TOPRIGHT", -16, -18)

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

  local box = W.Box(f, C.panel, C.border)
  box:SetPoint("TOPLEFT", 16, -150)
  box:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(box, 28)
  local cols = { { key = "name", label = "Item", x = 40, dir = 1 } }
  for _, c in ipairs(COLS) do cols[#cols + 1] = c end
  self.headers = W.SortHeaders(head, cols, self.state, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, box)
  holder:SetPoint("TOPLEFT", 1, -29)
  holder:SetPoint("BOTTOMRIGHT", -1, 1)
  self.list = W.List(holder, 24, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)
  holder:SetScript("OnSizeChanged", function() T.list:SetCount(#(T.rows or {})) end)
  self.empty = W.Text(box, 12, C.soft)
  self.empty:SetPoint("TOPLEFT", 20, -44)
  self.empty:SetPoint("RIGHT", -20, 0)
  self.empty:SetJustifyH("LEFT")
  self.empty:SetWordWrap(true)
  self.box = box
  self.rows = {}
  f.Refresh = function() T:Refresh() end
  return f
end

function T:CardTip(b)
  local d = self.data
  if not d then return end
  GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
  GameTooltip:AddLine(b.label:GetText())
  if b.key == "worth" then
    tipLine(("What's in the bank at %s prices less the AH cut (%s): the same value Net Worth's Bank card counts."):format(FI:MarketName(), FI:CutText()))
    hint("Each item at its market price, but never above its usual price, so one odd listing doesn't count.")
    if d.unpriced > 0 then hint(("%s items have no price yet and count as nothing."):format(FI.Number(d.unpriced))) end
  elseif b.key == "change" then
    tipLine("How much the same items' value moved in the last 7 days, from each item's usual price a week ago (the median of its daily prices then) to its usual price now.")
    hint("Items with no price a week ago are left out.")
  elseif b.key == "week" then
    tipLine(("The part of the bank that sells within %d days at today's pace, waiting its turn behind what's listed on the AH now."):format(WEEK))
    hint("Sales are estimated from what leaves the AH between scans; cancelled auctions look like sales.")
  elseif b.key == "slow" then
    tipLine(("Items whose stack is more than %d days of the AH's sales, or that haven't been seen selling."):format(SLOW_DAYS))
    hint("Candidates to sell off slowly, use, or vendor.")
  end
  GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Refresh
-- ---------------------------------------------------------------------------
function T:Refresh()
  if not self.frame then return end
  -- the dropdown: every character with a bank seen
  local banks = FI:Market("home").bank or {}
  local names = {}
  for name in pairs(banks) do names[#names + 1] = name end
  table.sort(names)
  local key = table.concat(names, "\1")
  if key ~= self.entriesKey then
    self.entriesKey = key
    local entries = { { "All characters", "*" } }
    for _, n in ipairs(names) do entries[#entries + 1] = { n, n } end
    self.whoChoice:SetEntries(entries)
  end
  if self.who ~= "*" and not banks[self.who] then self.who = "*" end
  if self.whoChoice.value ~= self.who then self.whoChoice:Select(self.who) end

  local all = self.who == "*"
  local d = self:Data(self.who)
  self.data = d

  self.total:SetText(FI.Coins(math.floor(d.worth + 0.5)))
  local parts = {}
  if all then parts[#parts + 1] = ("banks seen on %d of %d characters"):format(d.seen, d.total) end
  if not all and d.groups[1] and d.groups[1].t then parts[#parts + 1] = "seen " .. FI.Ago(d.groups[1].t) end
  parts[#parts + 1] = ("%s items in %s stacks"):format(FI.Number(d.units), FI.Number(d.stacks))
  if d.unpriced > 0 then parts[#parts + 1] = ("%s unpriced"):format(FI.Number(d.unpriced)) end
  self.summary:SetText(table.concat(parts, "  ·  "))

  local cards = self.cards
  cards.worth.value:SetText(FI.Coins(math.floor(d.worth + 0.5)))
  cards.worth.sub:SetText(("after the %s AH cut"):format(FI:CutText()))
  cards.change.value:SetText(signed(d.change))
  setColor(cards.change.value, FI.ChangeColor(d.change))
  local before = d.worth - d.change
  cards.change.sub:SetText(before > 0 and FI.Percent(d.change / before * 100) or "")
  cards.week.value:SetText(FI.Coins(math.floor(d.week + 0.5)))
  cards.week.sub:SetText(d.worth > 0 and ("%.0f%% of the bank"):format(d.week / d.worth * 100) or "")
  cards.slow.value:SetText(FI.Coins(math.floor(d.slow + 0.5)))
  cards.slow.sub:SetText(d.slowUnits > 0 and ("%s items"):format(FI.Number(d.slowUnits)) or "nothing slow")

  local rows = self:Rows(d, all)
  self.rows = rows
  local items = {}
  for _, r in ipairs(rows) do if not r.group then items[#items + 1] = r end end
  for _, g in ipairs(d.groups) do items[#items + 1] = g end -- (character totals share the Total column)
  for k, col in pairs(MONEY) do col:Fit(items, k) end
  self.headers:Update()
  self.list:SetCount(#rows)
  self.empty:SetShown(d.seen == 0)
  self.empty:SetText("No bank seen yet. Open your bank once on each character and AuctionX remembers what's in it.")
end

local function refreshIfShown()
  if T.frame and T.frame:IsVisible() then FI:Debounce("bankTab", 0.3, function() T:Refresh() end) end
end
for _, e in ipairs({ "FI_BANK_CHANGED", "FI_ITEM_LOADED", "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED" }) do
  FI:On(e, refreshIfShown)
end
