-- Modified for AuctionX on 2026-12-02, 2026-12-03, 2026-12-06, 2026-12-07, 2026-12-18, 2026-12-22 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: chart tab (watchlist, candlestick chart, market depth, Buy/Sell pane)
-- AuctionX: AX is the addon's namespace (the Custom sell box calls AX.Post). It must be
-- a local here: there is no global AX, and a missing one stopped the whole window building.
local AX = select(2, ...)
---@type AuctionXTerminal
local FI = AX.Terminal
---@class AXT.ChartTab
local T = { tf = "1W", watchSort = { sort = "name", dir = 1 }, view = "Chart" }
FI.ChartTab = T
local W = FI.Widgets
local C = FI.colors
local H

local LEFT_W, RIGHT_W = 214, 256
local PAD = 18
-- AuctionX: the Buy/Sell pane's height (bottom of the right column); Market Depth shows
-- as many levels as fit above it
local PANE_H, PANE_W = 300, 228 -- PANE_W: RIGHT_W less the side's 14 px margins
local FLOW_H = 54 -- the buys / listings bar under the stats
local DEPTH_MAX = 48 -- Market Depth rows built (as many show as fit; the list scrolls)
-- Shift-clicking an item while one of our edit boxes has focus puts the link there
local focused
local function trackFocus(e)
  e:HookScript("OnEditFocusGained", function(self) focused = self end)
  e:HookScript("OnEditFocusLost", function(self) if focused == self then focused = nil end end)
end
if hooksecurefunc then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    if focused and focused:HasFocus() and link then focused:SetText(FI.Tr(link)) end
  end)
end

-- ---------------------------------------------------------------------------
-- Watchlist (left)
-- ---------------------------------------------------------------------------
local function buildWatchlist(tab)
  local side = W.Box(tab, C.side, C.border)
  side:SetPoint("TOPLEFT", 0, 0)
  side:SetPoint("BOTTOMLEFT", 0, 0)
  side:SetWidth(LEFT_W)

  local head = W.Heading(side, "Watchlist")
  head:SetPoint("TOPLEFT", 14, -14)

  local add = W.EditBox(side, LEFT_W - 28, "Add item or shift-click")
  add:SetPoint("TOPLEFT", 14, -34)
  trackFocus(add)
  local function pick(id)
    FI.Alerts:Watch(id)
    T:SetItem(id)
    add:SetText("")
    add:ClearFocus()
  end
  add:SetScript("OnEnterPressed", function(self)
    local id = FI:FindItem(self:GetText())
    if id then
      pick(id)
    else
      FI:Print("Couldn't find \"%s\". Shift-click the item, or scan the AH first.", self:GetText())
    end
  end)
  -- (after the scripts above: SetScript would drop its hooks)
  -- matching names drop down as you type: click one to watch and chart it
  W.Suggest(add, function(text, n) return FI:MatchItems(text, n) end, pick)

  -- click a header to sort the watchlist
  local hf = CreateFrame("Frame", nil, side)
  hf:SetPoint("TOPLEFT", 0, -64)
  hf:SetPoint("TOPRIGHT", 0, -64)
  hf:SetHeight(22)
  W.SortHeaders(hf, {
    { key = "name", label = "Item", x = 14, dir = 1 }, { key = "price", label = "Price", x = 110 },
    { key = "c7", label = "7d %", r = -12 },
  }, T.watchSort, function() T:Refresh() end)

  local listHolder = CreateFrame("Frame", nil, side)
  listHolder:SetPoint("TOPLEFT", 0, -88)
  listHolder:SetPoint("BOTTOMRIGHT", 0, 0)

  local list = W.List(listHolder, 24, 44, function(parent)
    local r = CreateFrame("Button", nil, parent)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.bg = W.RowSelect(r) -- the item on the chart
    r.line = W.Tex(r, C.border, 1, "BORDER")
    r.line:SetPoint("TOPLEFT"); r.line:SetPoint("TOPRIGHT"); r.line:SetHeight(1)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(26, 26)
    r.icon:SetPoint("LEFT", 12, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = W.Text(r, 12, C.text)
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0)
    r.name:SetPoint("RIGHT", -60, 0)
    r.price = W.Text(r, 12, C.text, true)
    r.price:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, 0)
    r.chg = W.Text(r, 12, C.up, true)
    r.chg:SetPoint("RIGHT", -12, 0)
    r.chg:SetJustifyH("RIGHT")
    r:SetScript("OnClick", function(self, button)
      if button == "RightButton" then FI.Alerts:Unwatch(self.itemID)
      elseif IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(FI:ItemLink(self.itemID))
      else T:SetItem(self.itemID) end
    end)
    return r
  end, function(r, i)
    local id = T.watch[i]
    r.itemID = id
    r.on = id == T.itemID
    r.bg:SetAlpha(r.on and 1 or 0)
    r.icon:SetTexture(FI:ItemIcon(id))
    r.name:SetText(FI.Tr(FI:ItemName(id)))
    local it = FI:Item(id)
    if it and it.mkt then
      local s = H.Stats(it, time())
      r.price:SetText(FI.Tr(FI.Coins(it.mkt)))
      r.chg:SetText(FI.Tr(s.c7 and FI.Percent(s.c7) or ""))
      local c = FI.ChangeColor(s.c7)
      r.chg:SetTextColor(c[1], c[2], c[3])
    else
      r.price:SetText(FI.Tr("no data yet"))
      r.chg:SetText("")
    end
  end)
  list:SetAllPoints(listHolder)
  tab.watchList = list

  local empty = W.Text(side, 11, C.muted)
  empty:SetPoint("TOPLEFT", 14, -98)
  empty:SetPoint("RIGHT", -14, 0)
  empty:SetWordWrap(true)
  empty:SetText(FI.Tr("Add items to follow them here. Right-click an item to remove it."))
  tab.watchEmpty = empty
end

-- ---------------------------------------------------------------------------
-- Center: header, timeframe, chart, stats
-- ---------------------------------------------------------------------------
local function statBox(parent)
  local b = W.Box(parent, C.panel, C.border)
  b:SetHeight(50)
  b.label = W.Heading(b, "")
  b.label:SetPoint("TOPLEFT", 12, -9)
  b.label:SetPoint("RIGHT", -8, 0) -- never past the box's edge
  b.label:SetJustifyH("LEFT")
  b.label:SetWordWrap(false)
  b.value = W.Text(b, 15, C.text, true)
  b.value:SetPoint("BOTTOMLEFT", 12, 9)
  return b
end

local function buildCenter(tab)
  local center = CreateFrame("Frame", nil, tab)
  center:SetPoint("TOPLEFT", LEFT_W, 0)
  center:SetPoint("BOTTOMRIGHT", -RIGHT_W, 0)
  tab.center = center

  local icon = center:CreateTexture(nil, "ARTWORK")
  icon:SetSize(40, 40)
  icon:SetPoint("TOPLEFT", PAD, -PAD)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  tab.icon = icon
  -- hovering the icon shows the game's item tooltip; shift-click links it in chat
  local iconHit = CreateFrame("Button", nil, center)
  iconHit:SetAllPoints(icon)
  iconHit:SetScript("OnEnter", function(self)
    local id = T.itemID
    if not id then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(id)
    GameTooltip:Show()
  end)
  iconHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
  iconHit:SetScript("OnClick", function()
    if T.itemID and IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(FI:ItemLink(T.itemID)) end
  end)
  tab.iconHit = iconHit

  local name = W.Text(center, 18, C.text)
  name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 12, 2)
  name:SetPoint("RIGHT", center, "RIGHT", -150, 0)
  tab.name = name

  local price = W.Text(center, 22, C.text, true)
  price:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 12, -4)
  tab.price = price

  -- the change, as colored text next to the price (green up, red down)
  local pill = CreateFrame("Frame", nil, center)
  pill:SetHeight(20)
  pill:SetPoint("LEFT", price, "RIGHT", 10, 0)
  pill.text = W.Text(pill, 15, C.up, true)
  pill.text:SetPoint("LEFT")
  tab.pill = pill
  -- "Live" after the change while the price is the live listings' (DrawLiveHeader)
  tab.liveTag = W.Text(center, 12, C.up, true)
  tab.liveTag:SetPoint("LEFT", pill, "RIGHT", 8, 0)

  local tfLabel = W.Text(center, 11, C.muted)
  tfLabel:SetPoint("TOPLEFT", center, "TOPLEFT", PAD, -72)
  tfLabel:SetPoint("RIGHT", center, "RIGHT", -PAD, 0)
  tab.tfLabel = tfLabel

  local watchBtn = W.Toggle(center, "Watch", function(on)
    if not T.itemID then return end
    if on then FI.Alerts:Watch(T.itemID) else FI.Alerts:Unwatch(T.itemID) end
  end)
  watchBtn:SetPoint("TOPRIGHT", -PAD, -PAD)
  tab.watchBtn = watchBtn

  -- Chart | Profile (UI/Profile.lua)
  local views = W.Choice(center, { "Chart", "Profile" }, "seg", function(v) T.view = v; T:Refresh() end, 26)
  -- (on the "past 7 days" line, so the item's name keeps the title row)
  views:SetPoint("TOPRIGHT", -PAD, -64)
  views:Select(T.view)
  tab.viewChoice = views
  tab.tfLabel:SetPoint("RIGHT", views, "LEFT", -12, 0)

  -- (timeframes live in the chart's own top bar, so the title row never overlaps)
  tab.name:SetPoint("RIGHT", watchBtn, "LEFT", -12, 0)

  -- Interactive chart (UI/ChartView.lua)
  local view = FI.ChartView:Create(center, { preset = T.tf, onDraw = function(info) T:OnChartDrawn(info) end })
  view.box:SetPoint("TOPLEFT", PAD, -96)
  view.box:SetPoint("RIGHT", center, "RIGHT", -PAD, 0)
  view.box:SetHeight(360)
  tab.view = view
  tab.box = view.box
  local box = view.box

  -- Stats row
  local stats = {}
  -- AuctionX 3.20.2: Sold Yesterday (AX.SoldYesterday: real sales, grey when estimated)
  local labels = { "High", "Low", "Listed Now", "Sold Today", "Sold Yesterday" }
  for i = 1, #labels do
    local s = statBox(center)
    s.label:SetText(FI.Tr(labels[i]))
    stats[i] = s
  end
  stats[1]:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -12)
  for i = 2, #stats do stats[i]:SetPoint("TOPLEFT", stats[i - 1], "TOPRIGHT", 10, 0) end
  center:SetScript("OnSizeChanged", function(self, w)
    local each = (w - PAD * 2 - 10 * (#stats - 1)) / #stats
    for i = 1, #stats do stats[i]:SetWidth(each) end
  end)
  tab.stats = stats

  -- Flow: what was bought (green) against what was newly listed (red) in the chart's
  -- window, in units and gold, with a bar split by their gold
  local flow = W.Box(center, C.panel, C.border)
  flow:SetHeight(FLOW_H)
  flow:SetPoint("TOPLEFT", stats[1], "BOTTOMLEFT", 0, -10)
  flow:SetPoint("RIGHT", center, "RIGHT", -PAD, 0)
  local cols = {
    { "Volume", "LEFT", 0.00, "Gold bought plus gold newly listed in the chart's window." },
    { "Buys", "CENTER", 0.36, "Units bought (Est. sold) and what they cost: each at the price before it sold." },
    { "Listings", "CENTER", 0.64, "Units newly listed and their gold at the price they were scanned at. An expiry at the same scan hides as many, so this is a floor." },
    { "Change", "RIGHT", 1.00, "The price change over the chart's window." },
  }
  flow.cols = {}
  for k, c in ipairs(cols) do
    local col = CreateFrame("Frame", nil, flow)
    col:SetSize(150, 36)
    col.label = W.Heading(col, "")
    col.label:SetText(FI.Tr(c[1]))
    col.value = W.Text(col, 13, C.text, true)
    local pt = c[2] == "LEFT" and "LEFT" or c[2] == "RIGHT" and "RIGHT" or ""
    col.label:SetPoint("TOP" .. pt, col, "TOP" .. pt, 0, 0)
    col.value:SetPoint("BOTTOM" .. pt, col, "BOTTOM" .. pt, 0, 0)
    col.frac, col.anchor = c[3], c[2]
    col:EnableMouse(true)
    col:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(FI.Tr(c[1]), 1, 1, 1)
      GameTooltip:AddLine(FI.Tr(c[4]), nil, nil, nil, true)
      GameTooltip:Show()
    end)
    col:SetScript("OnLeave", function() GameTooltip:Hide() end)
    flow.cols[k] = col
  end
  -- the split bar along the bottom: green from the left, red from the right
  flow.buy = flow:CreateTexture(nil, "ARTWORK")
  flow.buy:SetPoint("BOTTOMLEFT", 12, 8)
  flow.buy:SetHeight(3)
  flow.buy:SetColorTexture(C.up[1], C.up[2], C.up[3], 1)
  flow.list = flow:CreateTexture(nil, "ARTWORK")
  flow.list:SetPoint("BOTTOMRIGHT", -12, 8)
  flow.list:SetHeight(3)
  flow.list:SetColorTexture(C.down[1], C.down[2], C.down[3], 1)
  flow:SetScript("OnSizeChanged", function(self) T:LayoutFlow() end)
  tab.flow = flow
end

-- Gold in short: 177.4k, 2.35m, 950
local function shortGold(copper)
  local g = (copper or 0) / 10000
  local txt
  if g >= 1e6 then txt = ("%.2fm"):format(g / 1e6)
  elseif g >= 1e3 then txt = ("%.1fk"):format(g / 1e3)
  elseif g >= 10 then txt = ("%d"):format(math.floor(g + 0.5))
  else txt = ("%.2f"):format(g) end
  return txt .. FI.COIN.g
end
local function shortNumber(n)
  if n >= 1e6 then return ("%.1fm"):format(n / 1e6) end
  if n >= 1e4 then return ("%.1fk"):format(n / 1e3) end
  return FI.Number(n)
end

-- Columns spread across the box; the bar split by bought and listed gold
function T:LayoutFlow()
  local flow = self.frame and self.frame.flow
  if not flow then return end
  local w = (flow:GetWidth() or 0) - 24
  if w < 40 then return end
  for _, col in ipairs(flow.cols) do
    col:ClearAllPoints()
    local x = 12 + w * col.frac
    if col.anchor == "LEFT" then col:SetPoint("TOPLEFT", flow, "TOPLEFT", x, -8)
    elseif col.anchor == "RIGHT" then col:SetPoint("TOPRIGHT", flow, "TOPLEFT", x, -8)
    else col:SetPoint("TOP", flow, "TOPLEFT", x, -8) end
  end
  local b, l = flow.bought or 0, flow.listedG or 0
  local share = (b + l) > 0 and b / (b + l) or 0.5
  local gap = 2
  flow.buy:SetWidth(math.max(1, w * share - gap / 2))
  flow.list:SetWidth(math.max(1, w * (1 - share) - gap / 2))
  local empty = (b + l) <= 0
  flow.buy:SetAlpha(empty and 0.25 or 1)
  flow.list:SetAlpha(empty and 0.25 or 1)
end

local function setFlow(tab, it, info)
  local flow = tab.flow
  if not flow then return end
  local bU, bG, lU, lG = 0, 0, 0, 0
  if it and info.startT then bU, bG, lU, lG = H.Flow(it, info.startT, info.endT) end
  flow.bought, flow.listedG = bG, lG
  local c = flow.cols
  c[1].value:SetText(FI.Tr(shortGold(bG + lG)))
  c[1].value:SetTextColor(C.text[1], C.text[2], C.text[3])
  local x = "|cff" .. "8a8f98" .. " | |r"
  c[2].value:SetText(FI.Tr(shortNumber(bU)) .. x .. FI.Tr(shortGold(bG)))
  c[2].value:SetTextColor(C.up[1], C.up[2], C.up[3])
  c[3].value:SetText(FI.Tr(shortNumber(lU)) .. x .. FI.Tr(shortGold(lG)))
  c[3].value:SetTextColor(C.down[1], C.down[2], C.down[3])
  local cc = FI.ChangeColor(info.change)
  c[4].value:SetText(FI.Tr(info.change and FI.Percent(info.change) or "-"))
  c[4].value:SetTextColor(cc[1], cc[2], cc[3])
  T:LayoutFlow()
end

-- ---------------------------------------------------------------------------
-- Right: depth, and the Buy/Sell pane under it
-- ---------------------------------------------------------------------------
local function buildRight(tab)
  local side = W.Box(tab, C.side, C.border)
  side:SetPoint("TOPRIGHT", 0, 0)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(RIGHT_W)
  tab.side = side

  local head = W.Heading(side, "Market Depth")
  head:SetPoint("TOPLEFT", 14, -16)
  -- AuctionX: a click on the title asks the AH for the item's live listings (one query)
  local load = CreateFrame("Button", nil, side)
  load:SetPoint("TOPLEFT", 10, -10)
  load:SetPoint("TOPRIGHT", -10, -10)
  load:SetHeight(22)
  load:SetScript("OnClick", function()
    if not FI.ahOpen then return FI:Print("Open the Auction House to load live listings.") end
    if not T.itemID then return end
    local sent, why = FI.Ladder:Load(T.itemID)
    if sent then return T:DrawDepth(FI:Item(T.itemID)) end
    if why == "busy" then FI:Print("The Auction House is busy: click again in a moment.") end
  end)
  load:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Load live listings")
    GameTooltip:AddLine("Asks the Auction House for this item's listings now.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  load:SetScript("OnLeave", GameTooltip_Hide)
  tab.listed = W.Text(side, 11, C.muted)
  tab.listed:SetPoint("TOPRIGHT", -14, -16)
  tab.listed:SetJustifyH("RIGHT")

  local cols = { { "Price", "LEFT", 22 }, { "Qty", "RIGHT", -86 }, { "Total", "RIGHT", -22 } }
  for _, c in ipairs(cols) do
    local fs = W.Text(side, 10, C.muted)
    fs:SetText(FI.Tr(c[1]))
    if c[2] == "LEFT" then fs:SetPoint("TOPLEFT", c[3], -38) else fs:SetPoint("TOPRIGHT", c[3], -38); fs:SetJustifyH("RIGHT") end
  end

  -- the price ladder: click a level to buy up to it, right-click to post under it
  -- (see Ladder.lua). AuctionX 3.23.0: every level, in a list that scrolls (mouse wheel or
  -- the bar), between the column titles and the wall line above the Buy/Sell pane.
  local holder = CreateFrame("Frame", nil, side)
  holder:SetPoint("TOPLEFT", 14, -52)
  holder:SetPoint("BOTTOMRIGHT", -14, 14 + PANE_H + 44)
  local list = W.List(holder, DEPTH_MAX, 24, function(parent)
    local r = CreateFrame("Button", nil, parent)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", function(self, button) T:LadderClick(self.index, button) end)
    r:SetScript("OnEnter", function(self) T:LadderTip(self) end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    local bg = W.Tex(r, C.panel, 1, "BACKGROUND")
    bg:SetPoint("TOPLEFT", 0, -1); bg:SetPoint("BOTTOMRIGHT", -10, 1)
    r.bar = W.Tex(r, C.down, 0.22, "BORDER")
    r.bar:SetPoint("TOPLEFT", 0, -1); r.bar:SetPoint("BOTTOMLEFT", 0, 1)
    -- a gold edge on levels where some of the listings are yours
    r.mine = W.Tex(r, C.gold, 1, "ARTWORK")
    r.mine:SetPoint("TOPLEFT", 0, -1); r.mine:SetPoint("BOTTOMLEFT", 0, 1)
    r.mine:SetWidth(3)
    r.price = W.Text(r, 12, C.text, true)
    r.price:SetPoint("LEFT", 8, 0)
    r.qty = W.Text(r, 12, C.text, true)
    r.qty:SetPoint("RIGHT", -72, 0)
    r.qty:SetJustifyH("RIGHT")
    r.cum = W.Text(r, 12, C.muted, true)
    r.cum:SetPoint("RIGHT", -12, 0)
    r.cum:SetJustifyH("RIGHT")
    return r
  end, function(r, i) T:FillDepthRow(r, i) end)
  list:SetAllPoints(holder)
  tab.depthList = list
  holder:SetScript("OnSizeChanged", function()
    if T.itemID and tab:IsShown() then list:SetCount(#(T.ladder or {})) end
  end)
  -- while the AH is open: keep the item's listings live (AuctionX 3.23.0, Ladder:AutoLoad,
  -- one load every Ladder.AUTO_EVERY s at most; /axt chartlive off stops it) and redraw
  -- every 10 s so "Live" drops once they're out of date
  local since, tick = 0, 0
  side:HookScript("OnUpdate", function(_, dt)
    if not (FI.ahOpen and T.itemID and T.view ~= "Profile") then return end
    tick = tick + dt
    if tick >= 1 then
      tick = 0
      FI.Ladder:AutoLoad(T.itemID)
    end
    since = since + dt
    if since < 10 then return end
    since = 0
    T:DrawDepth(FI:Item(T.itemID))
  end)
  tab.wall = W.Text(side, 11, C.soft)
  tab.wall:SetPoint("TOPLEFT", holder, "BOTTOMLEFT", 0, -6)
  tab.wall:SetPoint("RIGHT", -14, 0)
  tab.wall:SetWordWrap(true)

  -- a ladder or Buy pane purchase waiting on your click: a solid dialog in the middle of the screen,
  -- above everything (on UIParent, so the window's opacity doesn't see through it)
  local ob = W.Box(UIParent, { 0.06, 0.06, 0.06 }, C.gold, 1)
  ob:SetSize(320, 132)
  ob:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  ob:SetFrameStrata("FULLSCREEN_DIALOG")
  ob:SetToplevel(true)
  ob:SetClampedToScreen(true)
  ob:EnableMouse(true)
  -- closing the chart (or the window) lets a purchase not yet confirmed go
  tab:HookScript("OnHide", function()
    ob:Hide()
    local o = FI.Ladder.order
    if o and o.state ~= "buying" then FI.Ladder:Cancel() end
  end)
  ob.head = W.Heading(ob, "Buy")
  ob.head:SetPoint("TOPLEFT", 12, -12)
  ob.text = W.Text(ob, 12, C.text)
  ob.text:SetPoint("TOPLEFT", 12, -34)
  ob.text:SetPoint("RIGHT", -12, 0)
  ob.text:SetJustifyH("LEFT")
  ob.text:SetWordWrap(true)
  ob.buy = W.Button(ob, "Buy", 90, 28, "gold")
  ob.buy:SetPoint("BOTTOMRIGHT", ob, "BOTTOM", -4, 12)
  ob.buy:SetScript("OnClick", function() FI.Ladder:Confirm() end)
  ob.cancel = W.Button(ob, "Cancel", 90, 28, "pill")
  ob.cancel:SetPoint("LEFT", ob.buy, "RIGHT", 8, 0)
  ob.cancel:SetScript("OnClick", function() FI.Ladder:Cancel() end)
  ob:Hide()
  tab.orderBox = ob
  T:BuildPane(side)
end

-- ---------------------------------------------------------------------------
function T:Build(parent)
  H = FI.History
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab
  self.watch = {}
  buildWatchlist(tab)
  buildCenter(tab)
  buildRight(tab)
  self:BuildProfile(tab)
  tab.Refresh = function() T:Refresh() end
  return tab
end

function T:SetItem(itemID)
  self.itemID = itemID
  if self.sell and self.sell.st.id ~= itemID then self:PaneItem(itemID) end
  if self.frame and self.frame:IsShown() then self:Refresh() end
  -- another item on the Chart page is a step Back can return from
  if FI.UI.current == "chart" then FI.UI:Note("chart") end
end

-- Pick something sensible to show when nothing is selected
local function defaultItem()
  local list = FI.Alerts:List()
  if list[1] then return list[1] end
  local best, bestV
  for id, it in pairs(FI:Realm().items) do
    local v = (it.mkt or 0) * (it.qty or 0)
    if (it.seen or it.imported) and (not bestV or v > bestV) then best, bestV = id, v end
  end
  return best
end

-- a sold count: always a whole number (3.20.5: no "~" or decimals); grey when estimated,
-- "-" when unknown
local function soldText(y, exact)
  if not y then return "-" end
  local n = FI.Number(math.floor(y + 0.5))
  if exact then return n end
  return "|cff9e998f" .. n .. "|r"
end
T.SoldText = soldText

-- Sold Yesterday card: AX.SoldYesterday
local function soldYesterday(id)
  return soldText(AX.SoldYesterday and AX.SoldYesterday(id))
end

-- AuctionX 3.20.3: Sold Today card, since local midnight, whatever range the chart
-- shows: AX.SoldToday (real sales), else this item's scans (H.SoldSince, an estimate)
function T.SoldToday(id, it, now)
  now = now or time()
  local y, exact = AX.SoldToday and AX.SoldToday(id, now)
  if y then return y, exact end
  if not (it and it.h) then return nil end
  local d = date("*t", now)
  local mid = time({ year = d.year, month = d.month, day = d.day, hour = 0 })
  return FI.History.SoldSince(it, mid, now), false
end

local function setChange(tab, v)
  local c = FI.ChangeColor(v)
  tab.pill.text:SetTextColor(c[1], c[2], c[3])
  tab.pill.text:SetText(FI.Tr(v and FI.Percent(v) or "new"))
  tab.pill:SetWidth(tab.pill.text:GetStringWidth() + 2)
end

-- The chart grows with the window: whatever height the stats row doesn't need
function T:FitChart()
  local tab = self.frame
  local h = tab.center:GetHeight()
  if not h or h < 200 then return end
  tab.box:SetHeight(math.max(240, h - 96 - 62 - 16 - FLOW_H - 10))
end

-- Header and stats follow whatever window the chart shows (preset, zoom or pan)
local PRESET_LABEL = {
  ["15M"] = "past 15 minutes", ["1H"] = "past hour", ["6H"] = "past 6 hours", ["12H"] = "past 12 hours",
  ["1D"] = "past 24 hours", ["1W"] = "past 7 days", ["1M"] = "past 30 days", ["All"] = "all history",
}
function T:OnChartDrawn(info)
  local tab = self.frame
  local view = tab.view
  self.tf = view.preset
  local it = self.itemID and FI:Item(self.itemID)
  if not it or not it.mkt then return end
  local label = view.customSpan and ("showing " .. FI.Duration(info.span)) or (PRESET_LABEL[view.preset] or "")
  if info.offset and info.offset > 0 then label = label .. ", ending " .. FI.Duration(info.offset) .. " ago" end
  local fromAtr = it.imported and (not it.seen or it.imported > it.seen)
  tab.tfLabel:SetText(FI.Tr(label .. "  ·  " .. (FI.Pack.Is(it) and ("Blizzard data " .. FI.Ago(it.packT))
    or fromAtr and ("from Auctionator " .. FI.Ago(it.imported)) or ("scanned " .. FI.Ago(it.seen)))))
  setChange(tab, info.change)
  tab.stats[1].value:SetText(FI.Tr(info.hi and info.hi > -math.huge and FI.Coins(info.hi) or "-"))
  tab.stats[2].value:SetText(FI.Tr(info.lo and info.lo < math.huge and FI.Coins(info.lo) or "-"))
  setFlow(tab, it, info)
end

-- Market Depth, as a price ladder: live listings while the AH is open (see Ladder.lua),
-- the last scan's otherwise
function T:DrawDepth(it)
  local tab = self.frame
  local id = self.itemID
  local levels, listed, live, depthT = FI.Ladder:Levels(id, it)
  self.ladder = levels
  -- live listings go stale after Ladder.LIVE seconds: redraw then, so "Live" never outstays them
  local cur = live and FI.Ladder:Live(id)
  if cur then
    FI:Debounce("ladderLive", math.max(1, FI.Ladder.LIVE - (GetTime() - cur.t)) + 0.2, function()
      if tab:IsShown() then self:DrawDepth(self.itemID and FI:Item(self.itemID)) end
    end)
  end
  -- the wall: the biggest level among the first ten (a wall far up the book isn't one)
  local qmax, wallI = 0, nil
  for i, lv in ipairs(levels) do
    if i > 10 then break end
    if lv.qty > qmax then qmax, wallI = lv.qty, i end
  end
  local below = 0
  for i = 1, (wallI or 1) - 1 do below = below + levels[i].qty end
  -- running totals and the bar scale over every level, for the scrolling list
  local cum, top = {}, 0
  for i, lv in ipairs(levels) do
    cum[i] = (cum[i - 1] or 0) + lv.qty
    if lv.qty > top then top = lv.qty end
  end
  self.depthCum, self.depthTop, self.depthWall = cum, top, wallI
  tab.depthList:SetCount(#levels)
  -- older than the price shown: say so (WoW has no buy orders, so this is only listings)
  local age = (not live and depthT and it and it.seen and depthT < it.seen) and ("|cffe8b84afrom your scan " .. FI.Ago(depthT) .. "|r") or nil
  tab.listed:SetText(FI.Tr((live and "|cff66c761Live|r  ·  " or "") .. (age or (listed and (FI.Number(listed) .. " listed") or ""))))
  local text
  if wallI and wallI > 1 and qmax >= 20 then
    text = ("Wall: |cffe6e0d1%s|r at %s. Only %s below it."):format(FI.Number(qmax), FI.Coins(levels[wallI].price), FI.Number(below))
  elseif levels[1] then
    text = "No big wall right now."
  else
    text = live and "Nothing listed right now." or "Nothing listed in the last scan."
  end
  tab.wall:SetText(FI.Tr(text))
  self:DrawLiveHeader(it)
  self:DrawOrder()
  self:BuyUpdate()
end

-- one Market Depth row: level i of the ladder on show
function T:FillDepthRow(r, i)
  local lv = self.ladder and self.ladder[i]
  r.index = i
  if not lv then return end
  local top = math.max(1, self.depthTop or lv.qty)
  r.price:SetText(FI.Tr(FI.Coins(lv.price)))
  r.qty:SetText(FI.Tr(FI.Number(lv.qty)))
  r.cum:SetText(FI.Tr(FI.Number(self.depthCum and self.depthCum[i] or lv.qty)))
  r.bar:SetWidth(math.max(1, lv.qty / top * (RIGHT_W - 28 - 12))) -- (rows are the column's width, less the scroll bar)
  local wall = i == self.depthWall
  r.bar:SetColorTexture(C.down[1], C.down[2], C.down[3], wall and 0.42 or 0.2)
  local qc = wall and C.gold or C.text
  r.qty:SetTextColor(qc[1], qc[2], qc[3])
  r.mine:SetShown(lv.own > 0)
end

-- AuctionX 3.23.0: the header's price and Listed Now follow the live listings while there
-- are current ones (the cheapest listed now and how many), else the last scan's market price
function T.LiveLevels(id)
  local live = id and FI.Ladder:Live(id)
  if live and live.levels and live.levels[1] then return live end
end
function T:DrawLiveHeader(it)
  local tab = self.frame
  local id = self.itemID
  if not tab then return end
  if not id then return tab.liveTag:SetText("") end
  local live = T.LiveLevels(id)
  if live then
    tab.price:SetText(FI.Tr(FI.Coins(live.levels[1].price)))
    tab.stats[3].value:SetText(FI.Tr(FI.Number(live.listed or 0)))
    tab.liveTag:SetText(FI.Tr("|cff66c761Live|r"))
  else
    tab.liveTag:SetText("")
    if it and it.mkt then tab.price:SetText(FI.Tr(FI.Coins(it.mkt))) end
  end
end

-- the purchase waiting on your click, if any
function T:DrawOrder()
  local tab = self.frame
  local o = FI.Ladder.order
  local ob = tab.orderBox
  ob:SetShown(o ~= nil and tab:IsVisible())
  if not o then return end
  local name = FI:ItemName(o.id) or ("item " .. o.id)
  if o.state == "pricing" then
    local upTo = o.upTo and (", up to %s each"):format(FI.Coins(o.upTo)) or ""
    local qty = o.qty and o.qty > 0 and (" x" .. FI.Number(o.qty)) or ""
    local wait = o.item and "Looking up the listings..." or "Getting the game's price..."
    ob.text:SetText(("%s%s%s.\n|cff9e998f%s|r"):format(name, qty, upTo, wait))
  elseif o.state == "ready" then
    local q = o.quote
    local moved = FI.Ladder.Moved(o) and ("\n|cffffb34dUp %s since the ladder: listings moved.|r"):format(FI.Money(q.total - o.est)) or ""
    -- an item (recipe, gear...) is sold one listing at a time: one Buy click each; an item
    -- that stacks, offered only as a bigger stack, is bought whole
    local first = o.item and o.list and o.list[1]
    -- (gear: the listing this click buys, by its full name: its suffix decides its stats)
    name = first and FI.Suffix.SuffixOf(first.link) and first.link or name
    local each = first and first.whole
        and ("\n|cffffb34dOnly sold as a stack of %d: Buy buys all of it.|r"):format(first.q)
      or o.item and o.qty and o.qty > 1
        and ("\n|cff9e998f%d to buy: each Buy click buys the cheapest listing.|r"):format(o.qty)
      or ""
    ob.text:SetText(("%s x%s\nfor |cffffffff%s|r (%s each).%s%s"):format(name, FI.Number(o.qty), FI.Money(q.total), FI.Coins((o.qty or 0) > 0 and math.floor(q.total / o.qty + 0.5) or q.unit), moved, each)) -- (each: the average, not the dearest tier)
  else
    ob.text:SetText(FI.Tr(("%s x%s\n|cff9e998fBuying...|r"):format(name, FI.Number(o.qty))))
  end
  if o.state == "ready" then ob.buy:Enable() else ob.buy:Disable() end
  if o.state == "buying" then ob.cancel:Disable() else ob.cancel:Enable() end
end

function T:LadderClick(i, button)
  local id = self.itemID
  if not id then return end
  -- AuctionX: with the Sell panel open, a click prices your post just under that level
  if button ~= "RightButton" and self:Selling() then return self:SellAtLevel(i) end
  local L = FI.Ladder
  if not FI.ahOpen then return FI:Print("Open the Auction House to trade from the ladder.") end
  if button == "RightButton" then
    -- posting prices off the ladder itself, so it needs the listings as they are now
    if not L:Live(id) then
      local sent, why = L:Load(id)
      if not sent and why == "busy" then return FI:Print("The Auction House is busy: click again in a moment.") end
      return FI:Print("Loading live listings for %s: right-click again in a moment.", FI:ItemLink(id) or FI:ItemName(id))
    end
    return L:Post(id, i)
  end
  -- buying: the game quotes the real price before anything is bought, so no reload first
  local ok, why = L:Buy(id, i)
  if not ok and why then FI:Print(why) end
end

function T:LadderTip(row)
  local lv = self.ladder and self.ladder[row.index]
  if not lv then return end
  local L = FI.Ladder
  GameTooltip:SetOwner(row, "ANCHOR_LEFT")
  GameTooltip:AddLine(FI.Tr(FI.Money(lv.price) .. " each"))
  GameTooltip:AddDoubleLine(FI.Tr("Listed at this price"), FI.Tr(FI.Number(lv.qty)), C.soft[1], C.soft[2], C.soft[3], 1, 1, 1)
  if lv.own > 0 then GameTooltip:AddDoubleLine(FI.Tr("Yours"), FI.Tr(FI.Number(lv.own)), C.soft[1], C.soft[2], C.soft[3], C.gold[1], C.gold[2], C.gold[3]) end
  local live = L:Live(self.itemID)
  if live then
    local qty, cost = L.UpTo(live.levels, row.index)
    GameTooltip:AddLine(" ")
    if self:Selling() then
      GameTooltip:AddLine(("Click: sell at %s (in the Sell pane)"):format(FI.Money(L.PostPrice(live.levels, row.index))), 0.94, 0.78, 0.3, true)
    elseif qty > 0 then
      GameTooltip:AddLine(("Click: buy all %s up to here for %s (%s each on average)"):format(FI.Number(qty), FI.Money(cost), FI.Money(math.floor(cost / qty + 0.5))), 0.4, 0.78, 0.38, true)
    end
  elseif FI.ahOpen then
    GameTooltip:AddLine(FI.Tr("From the last scan. Click to load live listings."), 0.55, 0.58, 0.64, true)
  else
    GameTooltip:AddLine(FI.Tr("From the last scan. Open the Auction House to buy and post from this ladder."), 0.55, 0.58, 0.64, true)
  end
  GameTooltip:Show()
end

function T:Refresh()
  local tab = self.frame
  if not tab then return end
  -- the watchlist, in the order picked by its headers
  local wrows, now = {}, time()
  for _, wid in ipairs(FI.Alerts:List()) do
    local wit = FI:Item(wid)
    wrows[#wrows + 1] = { id = wid, name = FI:ItemName(wid), price = wit and wit.mkt,
      c7 = wit and wit.mkt and H.Stats(wit, now).c7 or nil }
  end
  W.SortRows(wrows, self.watchSort.sort, self.watchSort.dir)
  self.watch = {}
  for i, w in ipairs(wrows) do self.watch[i] = w.id end
  tab.watchList:SetCount(#self.watch)
  tab.watchEmpty:SetShown(#self.watch == 0)

  if not self.itemID then
    self.itemID = defaultItem()
  end
  local id = self.itemID
  -- Chart or Profile: the profile takes the chart's and the depth panel's place
  local profile = self.view == "Profile"
  tab.viewChoice:Select(self.view)
  tab.box:SetShown(not profile)
  for _, s in ipairs(tab.stats) do s:SetShown(not profile) end
  tab.flow:SetShown(not profile)
  tab.side:SetShown(not profile)
  tab.profile:SetShown(profile)
  if profile then self:DrawProfile(id) end
  self:FitChart()
  if not id then
    tab.name:SetText(FI.Tr("No data yet"))
    tab.price:SetText("")
    tab.pill:Hide()
    tab.tfLabel:SetText(FI.Tr("Open the Auction House and scan to start."))
    tab.icon:SetTexture(nil)
    tab.watchBtn:Hide()
    tab.view:SetItem(nil)
    tab.view.empty:SetText(FI.Tr("Open the Auction House: AuctionX scans it and starts building charts."))
    self:DrawDepth(nil)
    return
  end
  local it = FI:Item(id)
  tab.watchBtn:Show()
  tab.watchBtn:SetOn(FI.Alerts:IsWatched(id))
  tab.icon:SetTexture(FI:ItemIcon(id))
  tab.name:SetText(FI.Tr(FI:ItemName(id)))
  tab.name:SetTextColor(FI:ItemQualityColor(id))
  if self.sell and self.sell.st.id ~= id then self:PaneItem(id) end

  if not it or not it.mkt then
    tab.price:SetText("-")
    tab.pill:Hide()
    tab.tfLabel:SetText(FI.Tr("Not seen on the AH yet"))
    for _, s in ipairs(tab.stats) do s.value:SetText("-") end
    tab.stats[4].value:SetText(FI.Tr(soldText(T.SoldToday(id, it))))
    tab.stats[5].value:SetText(FI.Tr(soldYesterday(id)))
    tab.view:SetItem(id)
    self:DrawDepth(nil)
    tab.watchList:Refresh()
    return
  end

  local s = H.Stats(it, now)
  tab.price:SetText(FI.Tr(FI.Coins(it.mkt)))
  tab.pill:Show()
  tab.stats[3].value:SetText(FI.Tr(FI.Number(s.qty)))
  tab.stats[4].value:SetText(FI.Tr(soldText(T.SoldToday(id, it, now))))
  tab.stats[5].value:SetText(FI.Tr(soldYesterday(id)))
  tab.view:SetItem(id) -- draws, then OnChartDrawn fills the header and stats
  self:DrawDepth(it)
  tab.watchList:Refresh()
end

FI:On("FI_WATCH_CHANGED", function() if T.frame and T.frame:IsShown() then T:Refresh() end end)
-- live listings arrived for this item: they're in its history now (Ladder.lua L.Record), so
-- redraw the whole page (price, chart, stats, depth); a ladder purchase moved on: the ladder only
FI:On("FI_LADDER", function(_, what, recorded)
  if not (T.frame and T.frame:IsShown() and T.view ~= "Profile") then return end
  if type(what) == "number" then
    if what ~= T.itemID then return end
    -- (an automatic load between history points: the price, Listed Now and depth only)
    if recorded == false and FI.Ladder.auto[what] then return T:DrawDepth(FI:Item(what)) end
    return T:Refresh()
  end
  T:DrawDepth(T.itemID and FI:Item(T.itemID))
end)
FI:On("FI_AH_OPEN", function() if T.frame and T.frame:IsVisible() then T:DrawDepth(T.itemID and FI:Item(T.itemID)) end end)
FI:On("FI_ITEM_LOADED", function()
  FI:Debounce("chart", 0.3, function()
    if T.frame and T.frame:IsVisible() then T:Refresh() end
  end)
end)

-- ---------------------------------------------------------------------------
-- AuctionX: the Buy/Sell pane, always at the bottom of the right column under Market
-- Depth, with a Buy | Sell switch at its top.
--   Buy: quantity and (optional) most each; Buy asks the game to price that many at the
--     cheapest listings at or under it (FI.Ladder:Buy), and the purchase waits on your
--     click on the game's quote, like a Market Depth click.
--   Sell: quantity, price each (a click on a depth level sets it just under that level),
--     duration, total, deposit, vs usual, then Post (AX.PostCustom). Commodities and
--     items that don't stack go up in one post; items in several partial stacks one stack
--     per click, the pane counting down what is left. Post from bags' Custom sell opens it.
-- ---------------------------------------------------------------------------
local function money(c)
  c = math.floor(c or 0)
  local g, sv, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local t = {}
  if g > 0 then t[#t + 1] = g .. "g" end
  if sv > 0 then t[#t + 1] = sv .. "s" end
  if cp > 0 or #t == 0 then t[#t + 1] = cp .. "c" end
  return table.concat(t, " ")
end

-- the bag entry of an item; gear with several suffixes has one each: the one with this key
-- while it is there, else the first
local function bagEntry(id, key)
  local P = AX.Post
  -- (not "while the list is empty": Rebuild redraws this pane, which looped with nothing to sell)
  if not P.built or P.stale then P.Rebuild() end
  local first
  for _, o in ipairs(P.items) do
    if o.id == id then
      if key == nil or o.key == key then return o end
      first = first or o
    end
  end
  return first
end

-- an edit box's text ("" when empty)
local function textOf(e)
  local t = e:GetText()
  return type(t) == "string" and t or ""
end

local function label(box, text, y)
  local fs = W.Text(box, 12, C.soft)
  fs:SetText(text)
  fs:SetPoint("TOPLEFT", 12, y - 6)
end

-- The pane's summary (3.20.22): a rule, then one line per row (label left, value right,
-- each its own FontString so nothing is cut), then notes full width under the rows.
-- sum:Set(rows, notes): rows are { label, value } pairs, notes plain lines.
local SUM_ROWS, SUM_LINE = 6, 17
local function summary(box, y)
  local rule = W.Tex(box, C.border, 1, "ARTWORK")
  rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", 12, y)
  rule:SetPoint("RIGHT", -12, 0)
  local sum = { rule = rule, rows = {} }
  for i = 1, SUM_ROWS do
    local ry = y - 9 - (i - 1) * SUM_LINE
    local l = W.Text(box, 12, C.soft)
    l:SetPoint("TOPLEFT", 12, ry)
    l:SetJustifyH("LEFT")
    l:SetWordWrap(false)
    local r = W.Text(box, 12, C.text)
    r:SetPoint("TOPRIGHT", -12, ry)
    r:SetJustifyH("RIGHT")
    r:SetWordWrap(false)
    sum.rows[i] = { l = l, r = r }
  end
  sum.notes = W.Text(box, 11, C.muted)
  sum.notes:SetJustifyH("LEFT")
  sum.notes:SetWordWrap(true)
  function sum:Set(rows, notes)
    rows = rows or {}
    for i, fs in ipairs(self.rows) do
      local row = rows[i]
      fs.l:SetText(row and row[1] or "")
      fs.r:SetText(row and row[2] or "")
    end
    local n = math.min(#rows, SUM_ROWS)
    self.notes:ClearAllPoints()
    self.notes:SetPoint("TOPLEFT", box, "TOPLEFT", 12, y - 9 - n * SUM_LINE - (n > 0 and 4 or 0))
    self.notes:SetPoint("RIGHT", box, "RIGHT", -12, 0)
    self.notes:SetText(table.concat(notes or {}, "\n"))
  end
  return sum
end

function T:BuildPane(side)
  local pane = W.Box(side, C.panel, C.border)
  pane:SetPoint("BOTTOMLEFT", 14, 14)
  pane:SetPoint("BOTTOMRIGHT", -14, 14)
  pane:SetHeight(PANE_H)
  pane:EnableMouse(true)
  -- (state in a plain table: mode "Buy"/"Sell", id, e = bag entry, left = still to post, dur)
  pane.st = { mode = "Buy" }
  self.sell = pane
  -- (3.20.21 layout) one label column, controls from X to the right edge, a row every
  -- ROW px; the summary under a rule; Buy / Post full width at the bottom
  local X, ROW, R1 = 72, 30, -40
  local IN = PANE_W - X - 12 -- the control column's width
  local function row(i) return R1 - (i - 1) * ROW end
  local function wideButton(parent, text, style)
    local b = W.Button(parent, text, PANE_W - 24, 26, style)
    b:SetPoint("BOTTOMLEFT", 12, 12)
    b:SetPoint("BOTTOMRIGHT", -12, 12)
    return b
  end

  pane.modes = W.Choice(pane, { "Buy", "Sell" }, "seg", function(v) T:SetMode(v) end, 22)
  pane.modes:SetPoint("TOPLEFT", 10, -8)
  pane.have = W.Text(pane, 11, C.muted)
  pane.have:SetPoint("TOPRIGHT", -12, -14)
  pane.have:SetJustifyH("RIGHT")

  -- Buy: Quantity, summary, Buy
  local buy = CreateFrame("Frame", nil, pane)
  buy:SetAllPoints()
  pane.buyF = buy
  label(buy, "Quantity", row(1))
  buy.qty = W.EditBox(buy, 64, "Qty", true)
  buy.qty:SetNumeric(true)
  buy.qty:SetPoint("TOPLEFT", X, row(1))
  -- AuctionX 3.20.30 (the user's ask): Max = as many as your gold buys, cheapest first
  -- (at or under the limit); Limit = a limit order, nothing above that price each
  -- (empty: at market)
  local buyMax = W.Button(buy, "Max", 50, 22)
  buyMax:SetPoint("TOPRIGHT", -12, row(1) + 1)
  buyMax:SetScript("OnClick", function() T:BuyMax() end)
  label(buy, "Limit", row(2))
  buy.limit = W.EditBox(buy, IN, "market", true)
  buy.limit:SetPoint("TOPLEFT", X, row(2))
  buy.limit:SetPoint("RIGHT", buy, "RIGHT", -12, 0)
  buy.limit:HookScript("OnTextChanged", function() T:BuyUpdate() end)
  buy.limit:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  buy.sum = summary(buy, row(3) + 2)
  buy.go = wideButton(buy, "Buy", "gold")
  buy.go:SetScript("OnClick", function() T:BuyQty() end)
  buy.qty:HookScript("OnTextChanged", function() T:BuyUpdate() end)
  buy.qty:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    T:BuyQty()
  end)

  -- Sell: Quantity + Max, Each, Lowest + Undercut, Duration, summary, Post
  local box = CreateFrame("Frame", nil, pane)
  box:SetAllPoints()
  box:Hide()
  pane.sellF = box
  label(box, "Quantity", row(1))
  pane.qty = W.EditBox(box, 64, "Qty", true)
  pane.qty:SetPoint("TOPLEFT", X, row(1))
  local maxB = W.Button(box, "Max", 50, 22)
  maxB:SetPoint("TOPRIGHT", -12, row(1) + 1)
  maxB:SetScript("OnClick", function()
    if pane.st.e then pane.qty:SetText(tostring(pane.st.e.count)); T:SellUpdate() end
  end)

  -- Each spans the column, so 9999g 99s 99c fits
  label(box, "Each", row(2))
  pane.price = W.EditBox(box, IN, "1g20s", true)
  pane.price:SetPoint("TOPLEFT", X, row(2))
  pane.price:SetPoint("RIGHT", box, "RIGHT", -12, 0)

  local half = (IN - 6) / 2
  local lowS = W.Button(box, "Lowest", half, 22)
  lowS:SetPoint("TOPLEFT", X, row(3) + 1)
  lowS:SetScript("OnClick", function()
    if pane.st.e and pane.st.e.unit then pane.price:SetText(money(pane.st.e.unit)); T:SellUpdate() end
  end)
  -- AuctionX 3.20.4: Undercut = 1c under the cheapest listing that isn't yours
  local cutB = W.Button(box, "Undercut", half, 22)
  cutB:SetPoint("LEFT", lowS, "RIGHT", 6, 0)
  cutB:SetScript("OnClick", function()
    -- (a suffix: under its own lowest; the ladder mixes every suffix)
    local e = pane.st.e
    local price = T.UndercutPrice(not (e and e.suffix) and T.ladder or nil, e and e.unit)
    if price then
      pane.price:SetText(money(price))
      T:SellUpdate()
    else
      FI:Print("Nothing listed by others to undercut.")
    end
  end)

  label(box, "Duration", row(4))
  pane.durs = {}
  local third, prev = (IN - 12) / 3, nil
  for i = 1, 3 do
    local b = W.Button(box, AX.Post.DurationLabel(i), third, 22, "pill")
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", X, row(4) + 1) end
    b:SetScript("OnClick", function() pane.st.dur = i; T:SellUpdate() end)
    pane.durs[i], prev = b, b
  end

  pane.sum = summary(box, row(5) + 2)
  pane.post = wideButton(box, "Post", "gold")
  pane.post:SetScript("OnClick", function() T:SellPost() end)

  for _, e in ipairs({ pane.qty, pane.price }) do
    e:HookScript("OnTextChanged", function() T:SellUpdate() end)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  end
  -- the bags change as posts land
  local prevChange = AX.Post.onSellChange
  AX.Post.onSellChange = function()
    if prevChange then prevChange() end
    if pane:IsVisible() then T:SellUpdate() end
  end
  pane.modes:Select(pane.st.mode)
end

-- Buy | Sell
function T:SetMode(mode)
  local pane = self.sell
  if not pane then return end
  pane.st.mode = mode == "Sell" and "Sell" or "Buy"
  pane.modes:Select(pane.st.mode)
  pane.buyF:SetShown(pane.st.mode == "Buy")
  pane.sellF:SetShown(pane.st.mode == "Sell")
  if pane.st.mode == "Sell" then self:SellUpdate() else self:BuyUpdate() end
  -- the depth hint and tooltips say what a click on a level does in this mode
  if self.itemID and self.frame then self:DrawDepth(FI:Item(self.itemID)) end
end

-- what the Buy side would cost: live listings, or the last ones seen
function T:BuyUpdate()
  local pane = self.sell
  if not (pane and pane.st.mode == "Buy") then return end
  local buy, id = pane.buyF, self.itemID
  local have = id and FI.GetItemCount and FI.GetItemCount(id)
  pane.have:SetText(have and ("%s in bags"):format(FI.Number(have)) or "")
  local n = tonumber(textOf(buy.qty))
  local rows, lines, ok = {}, {}, false
  local limitText = textOf(buy.limit)
  local limit = limitText ~= "" and FI.ParseMoney(limitText) or nil
  if limitText ~= "" and not (limit and limit >= 1) then
    lines[1] = "|cffff6666Limit: 1g 20s 5c, 35s or 1.5.|r"
  elseif id and n and n > 0 then
    local levels, _, live = FI.Ladder:Levels(id, FI:Item(id))
    local qty, cost, top = FI.Ladder.ForQty(FI.Ladder.UnderLimit(levels, limit), n)
    if qty == 0 then
      lines[1] = limit and ("|cff9e998fNone at or under %s.|r"):format(FI.Coins(limit)) or "|cff9e998fNone listed.|r"
    else
      ok = true
      -- (no "~" on last-seen listings since 3.20.24, the user's ask)
      rows[1] = { "Total (" .. FI.Number(qty) .. ")", FI.Coins(cost) }
      rows[2] = { "Each (avg)", FI.Coins(math.floor(cost / qty + 0.5)) }
      rows[3] = { "Up to", FI.Coins(top) }
      if qty < n and limit then
        -- a limit order buys what is there at or under the limit
        lines[#lines + 1] = ("|cffffb34dOnly %s at or under %s.|r"):format(FI.Number(qty), FI.Coins(limit))
      elseif qty < n then
        lines[#lines + 1] = ("|cffffb34dOnly %s listed.|r"):format(FI.Number(qty))
        -- more than is listed is refused while the listings are live
        if live then ok = false end
      end
      if GetMoney and cost > GetMoney() then
        lines[#lines + 1] = "|cffff6666More than your gold.|r"
        ok = false
      end
      local usual = AX.Usual and AX.Usual(id)
      if usual and usual > 0 then
        rows[#rows + 1] = { "vs usual (" .. FI.Coins(usual) .. ")", FI.ColoredPercent(cost / qty / usual - 1) }
      end
    end
  end
  if not FI.ahOpen then lines[#lines + 1] = "Auction House closed." end
  buy.sum:Set(rows, lines)
  buy.go:SetEnabled(ok and FI.ahOpen and true or false)
end

-- the pane's Buy button (or Enter in its boxes): first click of the game's two
function T:BuyQty()
  local id = self.itemID
  local buy = self.sell and self.sell.buyF
  if not (id and buy) then return end
  local n = tonumber(textOf(buy.qty))
  if not (n and n > 0) then return FI:Print("Type how many to buy first.") end
  if not FI.ahOpen then return FI:Print("Open the Auction House to buy.") end
  local limitText = textOf(buy.limit)
  local limit = limitText ~= "" and FI.ParseMoney(limitText) or nil
  if limitText ~= "" and not (limit and limit >= 1) then return FI:Print("Limit: like 1g 20s 5c, 35s or 1.5.") end
  -- no reload first: the game quotes the real price before anything is bought
  local ok, why = FI.Ladder:Buy(id, nil, n, limit)
  if not ok and why then FI:Print(why) end
end

-- the Buy side's Max: as many as the gold in your bags buys, cheapest first, at or
-- under the limit
function T:BuyMax()
  local id = self.itemID
  local buy = self.sell and self.sell.buyF
  if not (id and buy) then return end
  local limitText = textOf(buy.limit)
  local limit = limitText ~= "" and FI.ParseMoney(limitText) or nil
  local levels = FI.Ladder:Levels(id, FI:Item(id))
  local n = FI.Ladder.MaxAffordable(levels or {}, GetMoney and GetMoney() or 0, limit)
  buy.qty:SetText(n > 0 and tostring(n) or "")
  if n == 0 then FI:Print("Your gold doesn't buy any of what is listed.") end
  self:BuyUpdate()
end

-- another item on the page: the pane follows it (sell fields from your bags, buy fields empty)
function T:PaneItem(id)
  local pane = self.sell
  if not pane then return end
  local e = id and bagEntry(id)
  pane.st.id, pane.st.e, pane.st.left, pane.st.dur = id, e, nil, pane.st.dur or AX.Post.Duration()
  pane.st.key = e and e.key
  pane.qty:SetText(e and tostring(e.count) or "")
  pane.price:SetText(e and e.unit and money(e.unit) or "")
  pane.buyF.qty:SetText("")
  pane.buyF.limit:SetText("")
  if pane.st.mode == "Sell" then self:SellUpdate() else self:BuyUpdate() end
end

function T:Selling()
  return self.sell and self.sell.st.mode == "Sell" and self.sell.st.id == self.itemID
end

-- the Chart page for id, its pane on Sell with your bags' count and the lowest price
function T:OpenSell(id)
  FI.UI:ShowItem(id)
  if not self.sell then return end
  self.sell.st.dur = AX.Post.Duration()
  self:PaneItem(id)
  self:SetMode("Sell")
end

-- AuctionX 3.20.28 (the user's ask): with the Auction House open, right-clicking an item
-- in your bags opens its Chart page, the pane on Sell. Hooks only: the game's own
-- right-click (the item into the AH's sell slot) still happens.
-- 3.20.29: the 3.20.28 hook on C_Container.UseContainerItem alone never fired here (at
-- the AH the game's bag button hands the item to the AH's sell frame instead), so the
-- click is caught three ways, the first to see it wins (one open per item per second):
-- the right button coming up over a bag button (GLOBAL_MOUSE_UP: the game's buttons say
-- their bag with GetBagID, most bag addons' keep the bag number on the parent), the AH's
-- SetPostItem, and UseContainerItem.
local lastOpen = { id = nil, t = 0 }
local function openFromBag(id, how)
  if not (id and FI.ahOpen) then return end
  local now = GetTime()
  if lastOpen.id == id and now - lastOpen.t < 1 then return end
  lastOpen.id, lastOpen.t = id, now
  if FI.Log then FI:Log("UI", "BAG_RIGHTCLICK id=%d via %s", id, how) end
  T:OpenSell(id)
end

local function sellable(bag, slot)
  if type(bag) ~= "number" or type(slot) ~= "number" or slot < 1 then return nil end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  return info and not info.isBound and info.itemID or nil
end

function T.BagRightClick(bag, slot, how)
  if not FI.ahOpen then return end
  openFromBag(sellable(bag, slot), how or "use")
end

-- the bag slot under the mouse, if it is a bag button
function T.BagSlotUnderMouse()
  local focus
  if GetMouseFoci then
    local list = GetMouseFoci()
    focus = list and list[1]
  elseif GetMouseFocus then
    focus = GetMouseFocus()
  end
  if type(focus) ~= "table" or not focus.GetID then return nil end
  local bag
  if focus.GetBagID then
    bag = focus:GetBagID()
  elseif focus.GetParent and focus:GetParent() and focus:GetParent().GetID then
    bag = focus:GetParent():GetID()
  end
  return bag, focus:GetID()
end

FI:On("GLOBAL_MOUSE_UP", function(_, button)
  if button ~= "RightButton" or not FI.ahOpen then return end
  local ok, bag, slot = pcall(T.BagSlotUnderMouse)
  if ok and bag then T.BagRightClick(bag, slot, "mouse") end
end)
if hooksecurefunc and C_Container and C_Container.UseContainerItem then
  hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
    if GetMouseButtonClicked and GetMouseButtonClicked() == "LeftButton" then return end
    T.BagRightClick(bag, slot, "use")
  end)
end
-- the AH's own sell frame taking the item (its frame loads with the AH: hooked on first open)
local postHooked = false
FI:On("FI_AH_OPEN", function()
  local ah = _G.AuctionHouseFrame
  if postHooked or not (hooksecurefunc and ah and ah.SetPostItem) then return end
  postHooked = true
  hooksecurefunc(ah, "SetPostItem", function(_, loc)
    if not (loc and loc.GetBagAndSlot) then return end
    local ok, bag, slot = pcall(loc.GetBagAndSlot, loc)
    if ok then T.BagRightClick(bag, slot, "post") end
  end)
end)

-- a depth level clicked while selling: post 1c under it (at it, when it is all yours)
-- the Undercut price: 1c under the cheapest level with others' listings (levels are
-- Market Depth's, own counted per level); without levels, 1c under the bag entry's
-- lowest listing. nil when there is nothing to undercut.
function T.UndercutPrice(levels, lowest)
  for _, lv in ipairs(levels or {}) do
    if lv.qty > (lv.own or 0) then return math.max(1, lv.price - 1) end
  end
  if levels and levels[1] then return nil end -- every listing is yours
  return lowest and math.max(1, lowest - 1) or nil
end

function T:SellAtLevel(i)
  local levels = self.ladder
  local price = levels and FI.Ladder.PostPrice(levels, i)
  if price and self.sell then
    self.sell.price:SetText(money(price))
    self:SellUpdate()
  end
end

local function sellValues(box)
  local q = tonumber(textOf(box.qty))
  return q and math.floor(q) or nil, FI.ParseMoney(textOf(box.price))
end

function T:SellUpdate()
  local box = self.sell
  if not (box and box.st.mode == "Sell") then return end
  if box.st.id ~= self.itemID then return self:PaneItem(self.itemID) end
  local e = bagEntry(box.st.id, box.st.key)
  -- the suffix shown is gone from the bags: the next one starts with its own count and price
  if e and e.key ~= box.st.key then return self:PaneItem(box.st.id) end
  box.st.e = e
  for i, b in pairs(box.durs) do b:SetSelected(i == box.st.dur) end
  if not e then
    -- (damaged gear can't be auctioned: say so, it is in your bags)
    local damaged = AX.Post.damaged[box.st.id]
    box.have:SetText(damaged and "damaged" or "none in bags")
    box.sum:Set(nil, { damaged and "|cffff6666Repair it to sell it.|r" or FI.ahOpen and "" or "Auction House closed." })
    box.post:SetEnabled(false)
    return
  end
  -- (gear with a random suffix: the pane sells one suffix at a time, named here)
  local suffix = e.suffix and FI.Suffix:Label(e.id, { n = e.name })
  box.have:SetText(("%s%s in bags"):format(suffix and suffix .. ": " or "", FI.Number(e.count)))
  if box.st.left then box.st.left = math.min(box.st.left, e.count) end
  local q, unit = sellValues(box)
  if box.st.left then q = box.st.left end
  local rows, lines = {}, {}
  local ok = q and q >= 1 and q <= e.count and unit and unit >= 1
  if not q or q < 1 or q > e.count then
    lines[1] = ("|cffff6666Quantity: 1 to %d.|r"):format(e.count)
  elseif not unit or unit < 1 then
    lines[1] = "|cffff6666Price: 1g 20s 5c, 35s or 1.5.|r"
  else
    local singles = true
    for _, l in ipairs(e.locs) do
      if (l.count or 1) ~= 1 then singles = false end
    end
    local whole = e.commodity or singles
    local dep = AX.PostDeposit(e, box.st.dur, whole and q or math.min(q, e.locs[1] and e.locs[1].count or q))
    rows[1] = { "Total (" .. FI.Number(q) .. ")", FI.Coins(unit * q) }
    if dep then rows[2] = { whole and "Deposit" or "Deposit per stack", FI.Coins(dep) } end
    local usual = e.usual
    if not e.suffix then usual = AX.Usual and AX.Usual(e.id) end
    if usual and usual > 0 then
      rows[#rows + 1] = { "vs usual (" .. FI.Coins(usual) .. ")", FI.ColoredPercent(unit / usual - 1) }
    end
    local low = e.unit
    if low then rows[#rows + 1] = { "Lowest", FI.Coins(low) } end
  end
  box.sum:Set(rows, lines)
  box.post:SetEnabled(ok and FI.ahOpen and true or false)
  box.post:SetLabel(AX.Post.Confirming() and "Confirm post" or box.st.left and ("Post (%d left)"):format(box.st.left) or "Post")
end

function T:SellPost()
  local box = self.sell
  local e = box and box.st.e
  if not e then return end
  if AX.Post.Confirming() then
    AX.PostStep()
    return self:SellUpdate()
  end
  local q, unit = sellValues(box)
  if not (q and unit) then return end
  local want = box.st.left or q
  local sent = AX.PostCustom(e.key, want, unit, box.st.dur)
  if sent > 0 then
    local left = want - sent
    box.st.left = left > 0 and left or nil
    if not box.st.left then
      FI:Print("Posting %s x%s at %s each.", e.link or FI:ItemLink(e.id) or FI:ItemName(e.id), FI.Number(sent), FI.Money(unit))
    end
    C_Timer.After(1.5, function()
      if FI.ahOpen and T.itemID == e.id then FI.Ladder:Load(e.id) end
    end)
  elseif AX.Post.msg and AX.Post.msg ~= "" then
    FI:Print("%s", AX.Post.msg)
  end
  self:SellUpdate()
end
