-- Modified for AuctionX on 2026-12-07, 2026-12-18 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Darkmoon tab (Opportunities). Top: the four card decks, what
-- their eight cards cost against what the deck sells for. Bottom: every prize-ticket
-- turn-in, what it takes and what those items cost, cheapest ticket first (Darkmoon.lua).
-- Tickets: Prizes instead lists what Gelvas Grimegate gives for tickets, with the cheapest
-- turn-ins that earn them and the cheaper of that and the prize's own AH price.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.DarkmoonTab
local D = {}
FI.DarkmoonTab = D
local W = FI.Widgets
local C = FI.colors

D.deckSort = { sort = "profit", dir = -1 }
D.turnSort = { sort = "perTicket", dir = 1 }
D.prizeSort = { sort = "tickets", dir = 1 }
D.tickets = "turnins" -- the bottom table: "turnins" or "prizes"
local ROW_H = 34
local DECK_COLS = {
  { key = "cost", label = "Cards cost", r = -520 },
  { key = "sell", label = "Deck sells", r = -410 },
  { key = "after", label = "After cut", r = -300 },
  { key = "profit", label = "Profit", r = -150 },
  { key = "margin", label = "Margin", r = -16 },
}
local TURN_COLS = {
  { key = "qty", label = "Need", r = -640 },
  { key = "level", label = "Level", r = -560, dir = 1 },
  { key = "tickets", label = "Tickets", r = -470 },
  { key = "price", label = "Each", r = -360, dir = 1 },
  { key = "cost", label = "Cost", r = -200, dir = 1 },
  { key = "perTicket", label = "Per ticket", r = -16, dir = 1 },
}
local PRIZE_COLS = {
  { key = "level", label = "Level", r = -640, dir = 1 },
  { key = "tickets", label = "Tickets", r = -545, dir = 1 },
  { key = "viaTickets", label = "Via turn-ins", r = -390, dir = 1 },
  { key = "ah", label = "AH price", r = -225, dir = 1 },
  { key = "cost", label = "Cheapest", r = -16, dir = 1 },
}
local PRIZE_MONEY = { viaTickets = W.MoneyColumn(), ah = W.MoneyColumn(), cost = W.MoneyColumn() }
local DECK_NAME_RIGHT, TURN_NAME_RIGHT = -610, -700
local DECK_MONEY = { cost = W.MoneyColumn(), sell = W.MoneyColumn(), after = W.MoneyColumn(), profit = W.MoneyColumn() }
local TURN_MONEY = { price = W.MoneyColumn(), cost = W.MoneyColumn(), perTicket = W.MoneyColumn() }
local SORT_GET = {
  name = function(x) return x.name end,
  -- a deck with cards not priced costs more than its priced ones: those go last (a
  -- turn-in with no price has no cost, and goes last too)
  cost = function(x)
    if x.missing then return x.missing == 0 and x.cost or nil end
    return x.cost
  end,
}

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
-- what a price that isn't counted says: none listed now, or too old (with the last one)
local function noPrice(why, last, t)
  if why == "unlisted" then return ("none listed now (last %s)"):format(FI.Coins(last)) end
  if why == "old" then return ("%s from %s: too old to count"):format(FI.Coins(last), FI.Ago(t)) end
  return "none listed"
end
local function grey(text) GameTooltip:AddLine(FI.Tr("|cff9e998f" .. text .. "|r"), 1, 1, 1, true) end
local function line2(a, b, col)
  local m = C.soft
  col = col or { 1, 1, 1 }
  GameTooltip:AddDoubleLine(FI.Tr(a), FI.Tr(b), m[1], m[2], m[3], col[1], col[2], col[3])
end

-- a row: icon, name, a line under it, and its cells (shared by both tables)
local function baseRow(parent, cols, money, nameRight)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(22, 22)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 2)
  r.name:SetPoint("RIGHT", r, "RIGHT", nameRight, 0)
  r.sub = W.Text(r, 10, C.muted)
  r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, -2)
  r.sub:SetPoint("RIGHT", r, "RIGHT", nameRight, 0)
  r.cells = {}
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
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if not x then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(x.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      FI.ChartTab.view = "Profile"
      FI.UI:ShowItem(x.id)
    else
      FI:FindOnAH(x.id)
    end
  end)
  return r
end

local function makeDeckRow(parent)
  local r = baseRow(parent, DECK_COLS, DECK_MONEY, DECK_NAME_RIGHT)
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("Buy the eight cards, complete the deck, sell it"), 1, 0.82, 0)
    for _, card in ipairs(x.cards) do
      line2("   " .. (FI:ItemName(card.id) or card.rank), card.price and FI.Coins(card.price) or noPrice(card.why, card.last, card.t), not card.price and C.muted or nil)
    end
    line2("The cards cost", FI.Coins(x.cost) .. (x.missing > 0 and ("  (%d not priced)"):format(x.missing) or ""))
    line2("The deck sells for", x.sell and FI.Coins(x.sell) or noPrice(x.sellWhy, x.sellLast, x.sellT), not x.sell and C.muted or nil)
    if x.sellCapped then
      line2("   its usual price; listed now at", FI.Coins(x.sellListed), C.muted)
    end
    if x.sell then line2(("   less the AH's %s cut"):format(FI:CutText()), "-" .. FI.Coins(x.sell - x.after), C.down) end
    if x.profit then
      line2("Profit", (x.profit >= 0 and "+" or "-") .. FI.Coins(math.abs(x.profit)) .. ("  (%d%%)"):format(math.floor((x.margin or 0) + 0.5)), x.profit >= 0 and C.up or C.down)
    else
      line2("Profit", "? (needs a price for every card and the deck)", C.muted)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("Or turn it in at the Darkmoon Faire for"), 1, 0.82, 0)
    line2("   " .. (FI:ItemName(x.deck.trinket) or x.deck.trinketName), "trinket, bind on pickup")
    grey("Right-click a card in your bags to combine all eight into the deck. The cards drop from monsters (Aces from bosses); every card and the deck trade on the AH, the trinket doesn't.")
    grey("Click: find the deck on the AH. Right-click: its profile.")
    GameTooltip:Show()
  end)
  return r
end

local function updateDeckRow(r, i)
  local x = D.deckRows[i]
  r.row = x
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(FI.Tr(x.name))
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  if x.missing > 0 then
    r.sub:SetText(FI.Tr(("%d of 8 cards with no price  ·  hover for each card"):format(x.missing)))
    setColor(r.sub, C.down)
  else
    r.sub:SetText(FI.Tr("Turns in for " .. (FI:ItemName(x.deck.trinket) or x.deck.trinketName) .. "  ·  hover for each card"))
    setColor(r.sub, C.muted)
  end
  r.cells.cost:SetMoney(x.cost)
  setColor(r.cells.cost, x.missing > 0 and C.muted or C.text)
  r.cells.sell:SetMoney(x.sell)
  setColor(r.cells.sell, C.soft)
  r.cells.after:SetMoney(x.after)
  setColor(r.cells.after, C.soft)
  r.cells.profit:SetMoney(x.profit, true)
  setColor(r.cells.profit, not x.profit and C.muted or x.profit >= 0 and C.up or C.down)
  r.cells.margin:SetText(FI.Tr(x.margin and ("%d%%"):format(math.floor(x.margin + 0.5)) or "-"))
  setColor(r.cells.margin, not x.margin and C.muted or x.margin >= 0 and C.up or C.down)
end

local function makeTurnRow(parent)
  local r = baseRow(parent, TURN_COLS, TURN_MONEY, TURN_NAME_RIGHT)
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr(("Darkmoon Faire: %s"):format(x.quest)), 1, 0.82, 0)
    line2("Turn in", ("%d x %s"):format(x.qty, x.name))
    line2("For", ("%d prize ticket%s"):format(x.tickets, x.tickets == 1 and "" or "s"))
    line2("Needs level", tostring(x.level))
    line2("Work", x.kind)
    if x.price then
      line2(("%d at the AH price"):format(x.qty), FI.Coins(x.cost))
      line2("Per ticket", FI.Coins(math.floor(x.perTicket + 0.5)), C.up)
      if x.short then grey(("Not enough listed: fewer than %d on the AH now."):format(x.qty)) end
    else
      line2("AH price", noPrice(x.why, x.last, x.t), C.muted)
    end
    grey(x.repeatable and "Repeatable: turn in as many as you bring while the Faire is in town."
      or "Once per Faire visit. The level 40 turn-ins are the ones you can repeat.")
    grey("Prize tickets buy the Faire's rewards from Gelvas Grimegate.")
    grey("Click: find it on the AH. Right-click: its profile.")
    GameTooltip:Show()
  end)
  return r
end

local function updateTurnRow(r, i)
  local x = D.turnRows[i]
  r.row = x
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(FI.Tr(x.name))
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  r.sub:SetText(FI.Tr(x.quest .. "  ·  " .. x.kind .. (x.repeatable and "  ·  repeatable" or "")
    .. (x.short and "  ·  not enough listed" or "")))
  setColor(r.sub, x.short and C.down or x.repeatable and C.gold or C.muted)
  r.cells.qty:SetText(FI.Tr(FI.Number(x.qty)))
  r.cells.level:SetText(FI.Tr(tostring(x.level)))
  setColor(r.cells.level, C.soft)
  r.cells.tickets:SetText(FI.Tr(FI.Number(x.tickets)))
  setColor(r.cells.tickets, C.gold)
  r.cells.price:SetMoney(x.price)
  setColor(r.cells.price, C.soft)
  r.cells.cost:SetMoney(x.cost)
  setColor(r.cells.cost, x.cost and C.text or C.muted)
  r.cells.perTicket:SetMoney(x.perTicket)
  setColor(r.cells.perTicket, x.perTicket and C.up or C.muted)
end

-- a prize's turn-ins, short: "2 x Thorium Widget + 1 x Copper Modulator"
local function planText(x)
  local parts = {}
  for _, step in ipairs(x.plan or {}) do parts[#parts + 1] = ("%d x %s"):format(step.times, step.turnin.quest) end
  return table.concat(parts, " + ")
end

local function makePrizeRow(parent)
  local r = baseRow(parent, PRIZE_COLS, PRIZE_MONEY, TURN_NAME_RIGHT)
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("Gelvas Grimegate's prize"), 1, 0.82, 0)
    line2("Price", ("%d prize tickets"):format(x.tickets), C.gold)
    line2("Needs level", tostring(x.level))
    if x.viaTickets then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(FI.Tr("The cheapest turn-ins for those tickets"), 1, 0.82, 0)
      for _, step in ipairs(x.plan) do
        local t = step.turnin
        line2(("   %d x %s"):format(step.times, t.quest),
          ("%d x %d %s  ·  %s"):format(step.times, t.qty, t.name, FI.Coins(math.floor(t.cost * step.times + 0.5))))
      end
      line2(("Together (%d tickets)"):format(x.earned), FI.Coins(x.viaTickets))
    else
      line2("Via turn-ins", "scan the AH to price the turn-ins", C.muted)
    end
    line2("On the AH", x.ah and FI.Coins(x.ah) or noPrice(x.ahWhy, x.ahLast, x.ahT), not x.ah and C.muted or nil)
    if x.cost then
      line2("Cheapest way", (x.how == "ah" and "buy it on the AH: " or "the turn-ins: ") .. FI.Coins(x.cost), C.up)
    end
    GameTooltip:AddLine(" ")
    grey("Turn-ins at AH prices: the level 40 ones as often as it takes, the others once (each is once a Faire visit).")
    grey("Click: find it on the AH. Right-click: its profile.")
    GameTooltip:Show()
  end)
  return r
end

local function updatePrizeRow(r, i)
  local x = D.prizeRows[i]
  r.row = x
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(FI.Tr(x.name))
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  if x.how == "ah" then
    r.sub:SetText(FI.Tr(("Cheaper on the AH than %d tickets"):format(x.tickets)))
    setColor(r.sub, C.up)
  elseif x.viaTickets then
    r.sub:SetText(planText(x))
    setColor(r.sub, C.muted)
  else
    r.sub:SetText(FI.Tr("Scan the AH to price the turn-ins"))
    setColor(r.sub, C.muted)
  end
  r.cells.level:SetText(FI.Tr(tostring(x.level)))
  setColor(r.cells.level, C.soft)
  r.cells.tickets:SetText(FI.Tr(FI.Number(x.tickets)))
  setColor(r.cells.tickets, C.gold)
  r.cells.viaTickets:SetMoney(x.viaTickets)
  setColor(r.cells.viaTickets, not x.viaTickets and C.muted or x.how == "tickets" and C.text or C.soft)
  r.cells.ah:SetMoney(x.ah)
  setColor(r.cells.ah, not x.ah and C.muted or x.how == "ah" and C.text or C.soft)
  r.cells.cost:SetMoney(x.cost)
  setColor(r.cells.cost, x.cost and C.up or C.muted)
end

local function table_(f, cols, state, nameLabel, rows, makeRow, updateRow)
  local tbl = W.Box(f, C.panel, C.border)
  local head = W.TableHeader(tbl, 30)
  local all = { { key = "name", label = nameLabel, x = 12, dir = 1 } }
  for _, col in ipairs(cols) do all[#all + 1] = { key = col.key, label = col.label, r = col.r, dir = col.dir or -1 } end
  W.SortHeaders(head, all, state, function() D:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 1)
  local list = W.List(holder, rows, ROW_H, makeRow, updateRow)
  list:SetAllPoints(holder)
  return tbl, holder, list
end

function D:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.deckRows, self.turnRows, self.prizeRows = {}, {}, {}

  local decks, _, deckList = table_(f, DECK_COLS, self.deckSort, "Card deck", #FI.Darkmoon.DECKS, makeDeckRow, updateDeckRow)
  decks:SetPoint("TOPLEFT", 16, -16)
  decks:SetPoint("RIGHT", -16, 0)
  decks:SetHeight(30 + #FI.Darkmoon.DECKS * ROW_H + 2)
  self.deckList = deckList

  -- Tickets: how to earn them (the turn-ins), or what they buy (the prizes)
  local show = W.Dropdown(f, { { "Turn-ins: earning them", "turnins" }, { "Prizes: what they buy", "prizes" } },
    function(v) D.tickets = v; D:Refresh() end, 200, "Tickets")
  show:SetPoint("TOPLEFT", decks, "BOTTOMLEFT", 0, -12)
  show:Select(self.tickets)
  self.show = show

  local turns, holder, turnList = table_(f, TURN_COLS, self.turnSort, "Ticket turn-in", #FI.Darkmoon.TURNINS, makeTurnRow, updateTurnRow)
  turns:SetPoint("TOPLEFT", decks, "BOTTOMLEFT", 0, -50)
  turns:SetPoint("BOTTOMRIGHT", -16, 16)
  holder:SetPoint("BOTTOMRIGHT", turns, "BOTTOMRIGHT", -1, 26)
  self.turnTable, self.turnList = turns, turnList
  self.footer = W.Text(turns, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  local prizes, pholder, prizeList = table_(f, PRIZE_COLS, self.prizeSort, "Ticket prize", #FI.Darkmoon.PRIZES, makePrizeRow, updatePrizeRow)
  prizes:SetPoint("TOPLEFT", decks, "BOTTOMLEFT", 0, -50)
  prizes:SetPoint("BOTTOMRIGHT", -16, 16)
  pholder:SetPoint("BOTTOMRIGHT", prizes, "BOTTOMRIGHT", -1, 26)
  self.prizeTable, self.prizeList = prizes, prizeList
  self.prizeFooter = W.Text(prizes, 10, C.muted)
  self.prizeFooter:SetPoint("BOTTOMLEFT", 12, 8)
  self.prizeFooter:SetPoint("RIGHT", -12, 0)

  f.Refresh = function() D:Refresh() end
  return f
end

local function sorted(rows, st, money)
  W.SortRows(rows, st.sort, st.dir, SORT_GET[st.sort])
  for k, col in pairs(money) do col:Fit(rows, k) end
  return rows
end

function D:Refresh()
  if not self.frame then return end
  local DM = FI.Darkmoon
  self.deckRows = sorted(DM:Decks(), self.deckSort, DECK_MONEY)
  self.deckList:SetCount(#self.deckRows)
  local prizes = self.tickets == "prizes"
  self.turnTable:SetShown(not prizes)
  self.prizeTable:SetShown(prizes)
  self.prizeRows = sorted(DM:Prizes(), self.prizeSort, PRIZE_MONEY)
  self.prizeList:SetCount(#self.prizeRows)
  self.turnRows = sorted(DM:TurnIns(), self.turnSort, TURN_MONEY)
  self.turnList:SetCount(#self.turnRows)
  local best
  for _, x in ipairs(self.turnRows) do
    if x.perTicket and not x.short and (not best or x.perTicket < best.perTicket) then best = x end
  end
  -- (the market on screen: its prices and its cut are the ones used)
  local shown = FI:Market(FI.market)
  self.footer:SetText(FI.Tr(("Prices: %s scanned %s, none over a week old  ·  Profit is after the AH's %s cut  ·  %s"):format(
    FI:MarketName(FI.market), (shown.lastScan or 0) > 0 and FI.Ago(shown.lastScan) or "never", FI:CutText(),
    best and ("cheapest tickets: %s at %s each"):format(best.name, FI.Coins(math.floor(best.perTicket + 0.5))) or "scan the AH to price the turn-ins")))
  local rep
  for _, x in ipairs(self.turnRows) do
    if x.repeatable and x.perTicket and not x.short and (not rep or x.perTicket < rep.perTicket) then rep = x end
  end
  self.prizeFooter:SetText(FI.Tr(("Prices: %s scanned %s, none over a week old  ·  %s"):format(
    FI:MarketName(FI.market), (shown.lastScan or 0) > 0 and FI.Ago(shown.lastScan) or "never",
    rep and ("in bulk, tickets cost %s each through %s (repeatable)"):format(FI.Coins(math.floor(rep.perTicket + 0.5)), rep.quest)
      or "scan the AH to price the turn-ins")))
end

-- (new prices and a market switch redraw the open tab from the main window, once: a
-- listener here as well drew it twice)
