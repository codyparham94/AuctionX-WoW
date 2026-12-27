-- Created for AuctionX on 2026-12-27 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Item Flips page (sidebar: Buy & Sell > Item Flips). On top what to buy now,
-- below it what you hold of earlier flips: sell, hold or buy more (the maths is in
-- ItemFlips.lua). Click: its chart, with the live listings to buy from. AuctionX's own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.ItemFlipsTab
local T = { view = "Best", gold = 10, parts = 3, search = "", sortState = { sort = "profit", dir = -1 }, holdSort = { sort = "name", dir = 1 } }
FI.ItemFlipsTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
local HOLD_ROWS = 6 -- shown at once (it scrolls)
local BUY_COLS = {
  { key = "buy", label = "Buy", r = -690 },
  { key = "cost", label = "Cost", r = -600, money = true },
  { key = "each", label = "Each", r = -510, money = true },
  { key = "usual", label = "7d Avg", r = -420, money = true },
  { key = "pct", label = "vs Avg", r = -360 },
  { key = "upTo", label = "Buy up to", r = -266, money = true },
  { key = "sellAt", label = "Sell at", r = -176, money = true },
  { key = "profit", label = "Profit", r = -90, money = true },
  { key = "perDay", label = "Sold/day", r = -16 },
}
local HOLD_COLS = {
  { key = "held", label = "Held", r = -690 },
  { key = "parts", label = "Bought", r = -620 },
  { key = "avg", label = "Avg cost", r = -530, money = true },
  { key = "even", label = "Break-even", r = -430, money = true },
  { key = "now", label = "Price now", r = -335, money = true },
  { key = "sellAt", label = "Sell at", r = -240, money = true },
  { key = "profit", label = "Profit now", r = -110, money = true },
  { key = "action", label = "", r = -16 },
}
local NAME_RIGHT = -745
T.VIEWS = { "Best", "All" }
T.GOLD = { { "1 gold", 1 }, { "5 gold", 5 }, { "10 gold", 10 }, { "25 gold", 25 }, { "50 gold", 50 }, { "100 gold", 100 } }
T.PARTS = { { "1 part", 1 }, { "3 parts", 3 } }

local function pct(x) return ("%d%%"):format(math.floor(x + 0.5)) end
local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function tip(owner, d, lines)
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:SetItemByID(d.id)
  GameTooltip:AddLine(" ")
  local m = C.soft
  lines(function(l, r, c)
    c = c or { 1, 1, 1 }
    GameTooltip:AddDoubleLine(l, r, m[1], m[2], m[3], c[1], c[2], c[3])
  end)
  GameTooltip:Show()
end

local function buyTip(owner, d)
  tip(owner, d, function(line)
    line(("Buy %s"):format(FI.Number(d.buy)), FI.Coins(d.cost))
    line("Pay at most, each", FI.Coins(d.upTo))
    line("Sell at", FI.Coins(d.usual))
    line("Profit after " .. FI:CutText() .. " cut", "+" .. FI.Coins(d.profit), C.up)
    if d.stock then line("Listed vs usual", pct(d.stock * 100), d.stock > FI.ItemFlips.MAX_STOCK and C.down or nil) end
    if d.falling then GameTooltip:AddLine("Price is falling", C.down[1], C.down[2], C.down[3]) end
    if d.deposit > FI.ItemFlips.MAX_DEPOSIT and d.deposit < math.huge then
      GameTooltip:AddLine("High deposit", C.down[1], C.down[2], C.down[3])
    end
  end)
end

local function holdTip(owner, d)
  tip(owner, d, function(line)
    line("Usual price", FI.Coins(d.usual))
    if d.more then line(("Buy %s more, each at most"):format(FI.Number(d.more)), FI.Coins(d.moreAt)) end
  end)
end

local function makeRow(cols, money, showTip)
  return function(parent)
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
    for _, col in ipairs(cols) do
      if col.money then
        r.cells[col.key] = W.MoneyCell(r, col.r, money[col.key])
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
end

local function fillItem(r, d)
  r.row = d
  r.icon:SetTexture(FI:ItemIcon(d.id))
  r.name:SetText(d.name)
  r.name:SetTextColor(FI:ItemQualityColor(d.id))
end

local function updateBuy(r, i)
  local d = T.rows[i]
  fillItem(r, d)
  local c = r.cells
  c.buy:SetText(FI.Number(d.buy))
  c.cost:SetMoney(d.cost)
  c.each:SetMoney(d.each)
  c.usual:SetMoney(d.usual)
  setColor(c.usual, C.soft)
  c.pct:SetText(pct(d.pct))
  setColor(c.pct, d.falling and C.down or C.text)
  c.upTo:SetMoney(d.upTo)
  c.sellAt:SetMoney(d.usual)
  c.profit:SetMoney(d.profit, true)
  setColor(c.profit, C.up)
  c.perDay:SetText(FI.Number(math.floor(d.perDay + 0.5)))
end

local ACTION_COLOR = { Sell = C.up, ["Buy more"] = C.gold, Hold = C.soft }
local function updateHold(r, i)
  local d = T.held[i]
  fillItem(r, d)
  local c = r.cells
  c.held:SetText(FI.Number(d.held))
  c.parts:SetText(("%d of %d"):format(d.parts, T.parts))
  c.avg:SetMoney(d.avg)
  c.even:SetMoney(d.even)
  c.now:SetMoney(d.now)
  c.sellAt:SetMoney(d.sellAt)
  c.profit:SetMoney(d.profit, true)
  setColor(c.profit, not d.profit and C.soft or d.profit >= 0 and C.up or C.down)
  c.action:SetText(d.action)
  setColor(c.action, ACTION_COLOR[d.action])
end

local function headers(tbl, cols, state, list)
  local head = W.TableHeader(tbl, 30)
  local out = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(cols) do
    if col.label ~= "" then out[#out + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "pct" and 1 or -1 } end
  end
  W.SortHeaders(head, out, state, function() T:Refresh(true) end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, list)
  return holder
end

local function moneyColumns(cols)
  local out = {}
  for _, col in ipairs(cols) do if col.money then out[col.key] = W.MoneyColumn() end end
  return out
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.rows, self.held = {}, {}

  local function choice(options, key, width, label)
    return W.Dropdown(f, options, function(v)
      T[key] = v
      FI.settings["itemflip_" .. key] = v
      T:Refresh(true)
    end, width, label)
  end
  self.viewChoice = choice(T.VIEWS, "view", 80, "Show")
  self.viewChoice:SetPoint("TOPLEFT", 16, -16)
  self.goldChoice = choice(T.GOLD, "gold", 100, "Max per item")
  self.goldChoice:SetPoint("LEFT", self.viewChoice, "RIGHT", 16, 0)
  self.partsChoice = choice(T.PARTS, "parts", 90, "Buy in")
  self.partsChoice:SetPoint("LEFT", self.goldChoice, "RIGHT", 16, 0)

  local search = W.EditBox(f, 160, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("itemflipsearch", 0.2, function() T:Refresh(true) end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)

  self.buyMoney, self.holdMoney = moneyColumns(BUY_COLS), moneyColumns(HOLD_COLS)
  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  self.buyBox = tbl
  local holder = headers(tbl, BUY_COLS, self.sortState, 26)
  self.list = W.List(holder, ROWS, ROW_H, makeRow(BUY_COLS, self.buyMoney, buyTip), updateBuy)
  self.list:SetAllPoints(holder)
  self.empty = W.Text(tbl, 13, C.muted)
  self.empty:SetPoint("CENTER", holder, "CENTER")
  self.empty:SetJustifyH("CENTER")
  self.footer = W.Text(tbl, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  local hold = W.Box(f, C.panel, C.border)
  hold:SetPoint("BOTTOMLEFT", 16, 16)
  hold:SetPoint("BOTTOMRIGHT", -16, 16)
  self.holdBox = hold
  local title = W.Text(hold, 13, C.gold)
  title:SetPoint("BOTTOMLEFT", hold, "TOPLEFT", 0, 6)
  title:SetText("Holding")
  local under = headers(hold, HOLD_COLS, self.holdSort, 1)
  self.holdList = W.List(under, HOLD_ROWS, ROW_H, makeRow(HOLD_COLS, self.holdMoney, holdTip), updateHold)
  self.holdList:SetAllPoints(under)

  f:SetScript("OnShow", function() T:Refresh(true) end)
  f.Refresh = function() T:Refresh() end
  return f
end

function T:Context() return FI.ItemFlips:Context(self.gold * 10000, self.parts) end

-- The finder's rows, or nil while they're being worked out (the page redraws when they
-- are). Found again after a scan, new data, a market change or another gold limit.
function T:Data()
  local key = table.concat({ tostring(FI:Realm().lastScan), tostring(FI.market), self.gold, self.parts }, "|")
  if self.cache and self.cache.key == key then return self.cache.rows end
  if self.finding ~= key then
    self.finding = key
    local ctx = self:Context()
    FI.ItemFlips:FindAsync(ctx, function(rows)
      T.finding = nil
      T.cache = { key = key, rows = rows }
      FI.ItemFlips:Note(rows, ctx)
      T:Refresh()
    end)
  end
  return nil
end

-- The rows the filters leave: what you hold is in the other list
---@param all AXT.ItemFlipRow[]
---@param held AXT.ItemHoldRow[]
---@return AXT.ItemFlipRow[]
function T:Filter(all, held)
  local rows, have = {}, {}
  for _, d in ipairs(held) do have[d.id] = true end
  for _, d in ipairs(all) do
    if (self.view == "All" or d.best) and not have[d.id] and (self.search == "" or (d.name or ""):lower():find(self.search, 1, true)) then
      rows[#rows + 1] = d
    end
  end
  return rows
end

-- While the cursor is over a list nothing moves under it: a redraw that wasn't asked
-- for waits until it leaves
local function hovered() return T.list:IsMouseOver() or (T.holdBox:IsShown() and T.holdList:IsMouseOver()) end
local function whenFree()
  if not T.deferred then return end
  if not (T.frame and T.frame:IsShown()) then T.deferred = false; return end
  if hovered() then C_Timer.After(0.5, whenFree); return end
  T.deferred = false
  T:Refresh()
end

local function known(list, v)
  for _, e in ipairs(list) do if e == v or (type(e) == "table" and e[2] == v) then return true end end
  return false
end

function T:Refresh(force)
  if not (self.frame and self.frame:IsShown()) then return end
  if not force and hovered() then
    if not self.deferred then
      self.deferred = true
      C_Timer.After(0.5, whenFree)
    end
    return
  end
  self.deferred = false
  for key, list in pairs({ view = T.VIEWS, gold = T.GOLD, parts = T.PARTS }) do
    local v = FI.settings["itemflip_" .. key]
    if known(list, v) then self[key] = v end
    self[key .. "Choice"]:Select(self[key])
  end

  local found = self:Data()
  -- (a new scan's rows still being worked out: the last ones stay up until then)
  local all = found or self.shown or {}
  self.shown = all
  self:Load(all)

  local held = FI.ItemFlips:Holding(self:Context())
  local hs = self.holdSort
  W.SortRows(held, hs.sort, hs.dir)
  self.held = held
  for k, col in pairs(self.holdMoney) do col:Fit(held, k) end
  self.holdBox:SetShown(#held > 0)
  local h = 32 + ROW_H * math.min(#held, HOLD_ROWS)
  self.holdBox:SetHeight(h)
  self.buyBox:SetPoint("BOTTOMRIGHT", self.frame, "BOTTOMRIGHT", -16, #held > 0 and h + 46 or 16)
  self.holdList:SetCount(#held)

  local rows = self:Filter(all, held)
  local st = self.sortState
  W.SortRows(rows, st.sort == "sellAt" and "usual" or st.sort, st.dir)
  self.rows = rows
  for k, col in pairs(self.buyMoney) do col:Fit(rows, k == "sellAt" and "usual" or k) end
  local fkey = table.concat({ self.view, self.gold, self.parts, self.search, st.sort, st.dir }, "|")
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  local scan = FI:Realm().lastScan or 0
  self.empty:SetText(scan == 0 and "Scan the Auction House first." or not found and "Loading..." or "No flips right now.")
  self.empty:SetShown(#rows == 0)
  self.footer:SetText(("%d item%s"):format(#rows, #rows == 1 and "" or "s")
    .. (scan > 0 and "  ·  scanned " .. FI.Ago(scan) or ""))
end

local function redraw() if T.frame and T.frame:IsShown() then FI:Debounce("itemflips", 1, function() T:Refresh() end) end end
local function later()
  T.cache, T.finding = nil, nil
  redraw()
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("FI_MARKET_CHANGED", function() T.shown = nil; later() end)
FI:On("FI_LEDGER_CHANGED", redraw)
-- A row whose item isn't loaded has no name or vendor price yet: asked for once, and the
-- rows are worked out again when it's there
local asked = {}
function T:Load(rows)
  if not (Item and Item.CreateFromItemID) then return end
  for _, d in ipairs(rows) do
    if d.loading and not asked[d.id] then
      asked[d.id] = true
      Item:CreateFromItemID(d.id):ContinueOnItemLoad(later)
    end
  end
end
