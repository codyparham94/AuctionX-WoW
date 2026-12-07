-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: P&L tab with a shareable card (goblin included)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.PnLTab
local P = { period = "7D", show = "All", view = "Summary", tradeSort = { sort = "t", dir = -1 } }
FI.PnLTab = P
-- the period dropdown on P&L and Positions: { text shown, value }
P.PERIODS = { "Today", { "Last 7 days", "7D" }, { "Last 30 days", "30D" }, { "All time", "All" } }
local W = FI.Widgets
local C = FI.colors
local DAY = 86400

local PERIODS = {
  ["Today"] = { label = "today" },
  ["7D"] = { span = 7 * DAY, label = "7 days" },
  ["30D"] = { span = 30 * DAY, label = "30 days" },
  ["All"] = { span = nil, label = "all time" },
}

local COINS = { "Interface\\Icons\\INV_Misc_Coin_01", "Interface\\Icons\\INV_Misc_Coin_02", "Interface\\Icons\\INV_Misc_Coin_03" }

local function since(period)
  local now = time()
  if period == "Today" then
    local d = date("*t", now)
    d.hour, d.min, d.sec = 0, 0, 0
    return time(d)
  end
  local p = PERIODS[period]
  -- to the minute: a rolling start is a new second every redraw, and the ledger's
  -- summary cache (keyed on it) would miss and go through the whole ledger each time
  return p.span and (now - now % 60 - p.span) or 0
end
P.since = since

local function buildGoblin(card)
  local holder = CreateFrame("Frame", nil, card)
  holder:SetPoint("TOPRIGHT", -8, -8)
  holder:SetPoint("BOTTOMRIGHT", -8, 34)
  holder:SetWidth(210)

  -- gold glow behind the goblin
  local glow = holder:CreateTexture(nil, "BACKGROUND")
  glow:SetPoint("BOTTOM", 0, 10)
  glow:SetSize(170, 170) -- stays inside the card
  glow:SetTexture("Interface\\Cooldown\\star4")
  glow:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 0.35)
  glow:SetBlendMode("ADD")

  -- coin pile at his feet (also the fallback if no goblin model loads)
  local coins = {}
  local spots = { { -70, 4, 34 }, { -38, 0, 40 }, { -2, 2, 36 }, { 34, 0, 40 }, { 68, 4, 32 }, { -52, 26, 30 }, { 14, 28, 34 }, { 50, 24, 28 } }
  for i, s in ipairs(spots) do
    local t = holder:CreateTexture(nil, "ARTWORK")
    t:SetTexture(COINS[(i % #COINS) + 1])
    t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    t:SetSize(s[3], s[3])
    t:SetPoint("BOTTOM", holder, "BOTTOM", s[1], s[2])
    coins[i] = t
  end

  local m = W.Goblin(holder, false, function()
    -- no model: make the coin pile the picture
    for _, t in ipairs(coins) do t:SetSize(t:GetWidth() * 1.4, t:GetHeight() * 1.4) end
  end)
  m:SetPoint("TOPLEFT", 0, 0)
  m:SetPoint("BOTTOMRIGHT", 0, 22)
  m:SetFrameLevel(holder:GetFrameLevel() + 1)
  holder.model = m
  holder.Load = m.Load
  return holder
end

-- one half of the card: Flipping or Farming
local function panel(card, title, sub)
  local f = W.Box(card, C.panel, C.border)
  f.title = W.Text(f, 12, C.gold)
  f.title:SetText(FI.Tr(title))
  f.title:SetPoint("TOPLEFT", 14, -12)
  f.sub = W.Text(f, 11, C.muted)
  f.sub:SetText(FI.Tr(sub))
  f.sub:SetPoint("LEFT", f.title, "RIGHT", 8, 0)
  f.value = W.Text(f, 24, C.up, true)
  f.value:SetPoint("TOPLEFT", 14, -34)
  -- the return on what you spent, as colored text after the amount
  f.badge = CreateFrame("Frame", nil, f)
  f.badge:SetHeight(20)
  f.badge:SetPoint("LEFT", f.value, "RIGHT", 10, 0)
  f.badge.text = W.Text(f.badge, 13, C.up, true)
  f.badge.text:SetPoint("LEFT")
  f.stats = {}
  for i = 1, 3 do
    local st = CreateFrame("Frame", nil, f)
    st:SetSize(10, 34)
    st.label = W.Heading(st, "")
    st.label:SetPoint("TOPLEFT")
    st.value = W.Text(st, 13, C.text, true)
    st.value:SetPoint("BOTTOMLEFT")
    f.stats[i] = st
  end
  f.stats[1]:SetPoint("TOPLEFT", 14, -72)
  f.line1 = W.Text(f, 11, C.soft)
  f.line1:SetPoint("TOPLEFT", 14, -116)
  f.line1:SetPoint("RIGHT", -12, 0)
  f.line2 = W.Text(f, 11, C.soft)
  f.line2:SetPoint("TOPLEFT", 14, -134)
  f.line2:SetPoint("RIGHT", -12, 0)
  f.line3 = W.Text(f, 11, C.soft)
  f.line3:SetPoint("TOPLEFT", 14, -152)
  f.line3:SetPoint("RIGHT", -12, 0)
  -- the three small numbers share the panel's width
  f:SetScript("OnSizeChanged", function(self, w)
    local each = math.floor(((w or 300) - 28) / 3)
    for i, st in ipairs(self.stats) do
      st:SetWidth(each)
      if i > 1 then st:ClearAllPoints(); st:SetPoint("LEFT", self.stats[i - 1], "RIGHT", 0, 0) end
    end
  end)
  return f
end

local function setBadge(b, text, col)
  if not text then b:Hide(); return end
  b:Show()
  b.text:SetText(FI.Tr(text))
  b.text:SetTextColor(col[1], col[2], col[3])
  b:SetWidth(b.text:GetStringWidth() + 2)
end

-- Is this game file there? (true when the client can't say)
local function hasFile(path)
  if not GetFileIDFromPath then return true end
  return GetFileIDFromPath(path) ~= nil
end
local GOLD_EDGE = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border"

local function buildCard(tab)
  local card = W.Box(tab, C.side, C.gold)
  card:SetSize(660, 420)
  card:SetPoint("TOPLEFT", 24, -52)
  P.card = card

  if card.edge and hasFile(GOLD_EDGE) then
    -- the game's gold dialog frame (like a quest reward or a gold popup)
    card:SetBackdrop({ bgFile = W.WHITE, insets = { left = 5, right = 5, top = 5, bottom = 5 } })
    card:SetBackdropColor(C.side[1], C.side[2], C.side[3], C.side[4] or 1)
    card.edge:SetBackdrop({ edgeFile = GOLD_EDGE, edgeSize = 24 })
    card.edge:SetBackdropBorderColor(1, 1, 1, 1)
  elseif not card.edge then
    local band = W.Tex(card, C.gold, 1, "BORDER")
    band:SetPoint("TOPLEFT", 1, -1); band:SetPoint("TOPRIGHT", -1, -1); band:SetHeight(4)
  end

  local brand = W.Text(card, 13, C.gold)
  brand:SetText("AUCTIONX")
  brand:SetPoint("TOPLEFT", 26, -24)
  card.period = W.Text(card, 13, C.muted)
  card.period:SetPoint("LEFT", brand, "RIGHT", 10, 0)

  card.who = W.Text(card, 15, C.text)
  card.who:SetPoint("TOPLEFT", 26, -50)

  local totalLabel = W.Heading(card, "Total Made on the AH")
  totalLabel:SetPoint("TOPLEFT", 26, -88)
  card.total = W.Text(card, 40, C.up, true)
  card.total:SetPoint("TOPLEFT", 24, -104)
  card.split = W.Text(card, 12, C.soft)
  card.split:SetPoint("TOPLEFT", 26, -156)

  card.goblin = buildGoblin(card)
  card.goblin:ClearAllPoints()
  card.goblin:SetPoint("TOPRIGHT", -8, -8)
  card.goblin:SetSize(220, 186)
  card.split:SetPoint("RIGHT", card.goblin, "LEFT", -10, 0)

  card.flip = panel(card, "Flipping", "bought and sold on the AH")
  card.flip:SetPoint("TOPLEFT", 16, -196)
  card.flip:SetPoint("BOTTOMRIGHT", card, "BOTTOM", -6, 46)
  card.farm = panel(card, "Farming", "found, looted or crafted, then sold")
  local function explain(f, title, lines)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(FI.Tr(title))
      for _, l in ipairs(lines) do GameTooltip:AddLine(FI.Tr(l), 0.82, 0.82, 0.82, true) end
      -- (all of what didn't sell, which the panel's line may not have room for)
      if self.kept and #self.kept > 0 then
        GameTooltip:AddLine(" ")
        for _, k in ipairs(self.kept) do GameTooltip:AddDoubleLine(FI.Tr(k[1]), FI.Tr(k[2]), 0.82, 0.82, 0.82, 1, 1, 1) end
      end
      GameTooltip:Show()
    end)
    f:SetScript("OnLeave", GameTooltip_Hide)
  end
  explain(card.flip, "Flipping", {
    "Things you bought on the AH and sold again (or crafted / disenchanted first).",
    "Profit = what you got after the AH cut, minus what those exact units cost you. Units are matched oldest purchase first.",
    "Things you bought and haven't sold yet aren't a loss: they show as \"holding\".",
    "\"Crafted\" and \"Deals tab\" are what those sales made: write-offs and lost deposits count only in the total.",
  })
  explain(card.farm, "Farming", {
    "AH sales of things you didn't buy on the AH: farmed, looted or gathered. Things another of your characters bought and mailed here carry what they cost, so they're flips.",
    "When \"your own mats\" count at market price, what they earned inside crafts you sold is added here too, so Flipping + Farming is exactly the gold you made.",
  })
  card.farm:SetPoint("TOPLEFT", card, "TOP", 6, -196)
  card.farm:SetPoint("BOTTOMRIGHT", -16, 46)


  local foot = W.Tex(card, C.border, 1)
  foot:SetPoint("BOTTOMLEFT", 1, 34); foot:SetPoint("BOTTOMRIGHT", -1, 34); foot:SetHeight(1)
  card.stamp = W.Text(card, 11, C.muted)
  card.stamp:SetPoint("BOTTOMLEFT", 26, 12)
  local mark = W.Text(card, 11, C.gold)
  mark:SetText(FI.Tr("AuctionX  ·  /axt"))
  mark:SetPoint("BOTTOMRIGHT", -16, 12)
  mark:SetJustifyH("RIGHT")
end

-- what a trade's type says in the list (a plain label: the amount carries the color)
local KINDS = {
  flip = "Flip", farmed = "Farmed", part = "Flip+", crafted = "Crafted", buy = "Bought", deal = "Deal",
  made = "Made", used = "Used", de = "DE'd", vendor = "Vendor", gone = "Gone", deposit = "Deposit",
  sent = "Sent", got = "Got",
}
P.amountColumn = W.MoneyColumn()

local function buildSide(tab)
  local side = W.Box(tab, C.panel, C.border)
  side:SetPoint("TOPLEFT", P.card, "TOPRIGHT", 24, 0)
  side:SetPoint("BOTTOMRIGHT", -24, 24)

  local periods = W.Dropdown(side, P.PERIODS, function(v) P.period = v; P:Refresh() end, 130)
  periods:SetPoint("TOPLEFT", 14, -14)
  periods:Select(P.period)
  P.periodChoice = periods

  local share = W.Button(side, "Share in chat", nil, 28, "gold")
  share:SetPoint("TOPLEFT", 14, -52)
  share:SetScript("OnClick", function() P:Share() end)
  local shot = W.Button(side, "Screenshot", nil, 28, "pill")
  shot:SetPoint("LEFT", share, "RIGHT", 8, 0)
  shot:SetScript("OnClick", function() if Screenshot then Screenshot() end end)
  -- on a narrow window "Share in chat" becomes "Share", so both stay inside the panel
  local shareWide = share:GetWidth()
  side:HookScript("OnSizeChanged", function(_, w)
    share:SetLabel(14 + shareWide + 8 + shot:GetWidth() + 14 > w and "Share" or "Share in chat")
    local tw = share.native and share:GetTextWidth() or share.label:GetStringWidth()
    share:SetWidth(math.max(40, tw + (share.native and 24 or 22)))
  end)

  -- materials you gathered yourself, when you craft with them
  -- (the label sits above, so the dropdown fits however narrow the panel gets)
  local ownLabel = W.Text(side, 12, C.soft)
  ownLabel:SetText(FI.Tr("Your own mats count as"))
  ownLabel:SetPoint("TOPLEFT", 14, -92)
  local own = W.Dropdown(side, { "Market price", "Free" }, function(v)
    FI.settings.ownMats = (v == "Free") and "free" or "market"
    P:Refresh()
  end, 150)
  own:SetPoint("TOPLEFT", 14, -108)
  own:Select(FI.settings and FI.settings.ownMats == "free" and "Free" or "Market price")
  own:SetTooltip(function(tip)
    tip:AddLine(FI.Tr("Your own materials, when you craft with them"))
    tip:AddLine(FI.Tr("Market price: counts what you'd have got selling your gathered materials instead, so the profit shows whether crafting beat selling the mats."), 0.82, 0.82, 0.82, true)
    tip:AddLine(FI.Tr("Free: they cost nothing, so a crafted item's profit is everything above what you actually spent on materials."), 0.82, 0.82, 0.82, true)
    tip:AddLine(FI.Tr("Bought materials always count at what you paid; vendor materials at the vendor price."), 0.55, 0.58, 0.64, true)
  end)

  local head = W.Heading(side, "Trades")
  head:SetPoint("TOPLEFT", 14, -146)
  local hint = W.Text(side, W.SIZE.hint, C.muted)
  hint:SetPoint("LEFT", head, "RIGHT", 8, 0)
  hint:SetText(FI.Tr("hover one for details"))
  local show = W.Dropdown(side, { { "All trades", "All" }, "Flips", "Farmed", "Bought", "Used" }, function(v) P.show = v; P:Refresh() end, 120, "Show")
  show:SetPoint("TOPLEFT", 14, -161)
  show:Select(P.show)

  -- click a header to sort the trades
  local hf = CreateFrame("Frame", nil, side)
  hf:SetPoint("TOPLEFT", 0, -192)
  hf:SetPoint("TOPRIGHT", 0, -192)
  hf:SetHeight(22)
  P.tradeHeaders = W.SortHeaders(hf, {
    { key = "t", label = "Date", x = 14 }, { key = "k", label = "Type", x = 62, dir = 1 },
    { key = "i", label = "Item", x = 110, dir = 1 }, { key = "amount", label = "Amount", r = -14 },
  }, P.tradeSort, function() P:Refresh() end)
  -- what each type means, under the Type header's own tooltip
  P.tradeHeaders.buttons.k:HookScript("OnEnter", function()
    local soft = C.soft
    GameTooltip:AddLine(" ")
    for _, l in ipairs({
      { "Flip", "a sale of what you bought on the AH first" }, { "Flip+", "a sale, only part of it bought first" },
      { "Crafted", "a sale of what you crafted" }, { "Farmed", "a sale of what you didn't buy" },
      { "Vendor", "sold to a vendor" }, { "Bought", "a buy on the AH" }, { "Deal", "a buy from the Deals tab" },
      { "Made", "a craft" }, { "Used", "used it yourself" }, { "DE'd", "disenchanted" },
      { "Sent", "mailed to another of your characters" }, { "Got", "mailed to you by another of your characters" },
      { "Deposit", "the listing deposit lost when you cancelled an auction or it ran out" },
    }) do
      GameTooltip:AddDoubleLine(FI.Tr(l[1]), FI.Tr(l[2]), 1, 1, 1, soft[1], soft[2], soft[3])
    end
    GameTooltip:Show()
  end)

  local holder = CreateFrame("Frame", nil, side)
  holder:SetPoint("TOPLEFT", 0, -216)
  holder:SetPoint("BOTTOMRIGHT", 0, 10)
  P.list = W.List(holder, 30, 28, function(parent)
    local r = CreateFrame("Frame", nil, parent)
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self) if self.e then P:TradeTooltip(self, self.e) end end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    r.when = W.Text(r, 11, C.muted, true)
    r.when:SetPoint("LEFT", 14, 0)
    r.kind = W.Text(r, 11, C.soft)
    r.kind:SetPoint("LEFT", 62, 0)
    r.item = W.Text(r, 11, C.text)
    r.item:SetPoint("LEFT", 110, 0)
    r.item:SetPoint("RIGHT", -76, 0) -- stops before the amount
    r.amt = W.MoneyCell(r, -14, P.amountColumn, 12)
    return r
  end, function(r, i)
    local e = P.recent[i]
    r.e = e
    r.when:SetText(FI.Tr(date("%b %d", e.t)))
    local kind = P:Kind(e)
    local sale = e.k == "sale" or e.k == "vendor"
    r.kind:SetText(FI.Tr(KINDS[kind]))
    r.item:SetText(FI.Tr((e.q and e.q > 1) and (e.i .. " x" .. e.q) or e.i))
    r.item:SetTextColor(C.text[1], C.text[2], C.text[3])
    if kind == "sent" or kind == "got" then
      -- mailed between your characters: no gold moved; the cost that went with it (muted)
      local s = P.summary
      local q = kind == "sent" and (s and s.sentOf[e] or 0) or math.max(1, e.q or 1)
      local text = (q > 1) and (e.i .. " x" .. q) or e.i
      r.item:SetText(FI.Tr(kind == "sent" and ("%s  to %s"):format(text, e.to or "?") or ("%s  from %s"):format(text, e.from or "?")))
      local cost = s and ((kind == "sent" and s.sentCostOf[e]) or (kind == "got" and s.gotCostOf[e]))
      if cost then r.amt:SetMoney(cost) else r.amt:SetText("") end
      r.amt:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    elseif kind == "gone" then
      -- written off: what it cost is a loss
      local s = P.summary
      r.amt:SetMoney(-((s and s.goneCostOf[e]) or 0), true)
      r.amt:SetTextColor(C.down[1], C.down[2], C.down[3])
    elseif kind == "made" or kind == "used" or kind == "de" then
      -- a craft or a use moves no gold: show what it cost you (muted)
      local s = P.summary
      local cost = s and ((kind == "made" and s.craftCostOf[e]) or (kind == "de" and s.deCostOf[e]) or s.usedCostOf[e])
      if kind == "used" and s and (s.usedOf[e] or 0) ~= (e.q or 1) then
        r.item:SetText(FI.Tr((s.usedOf[e] or 0) > 1 and (e.i .. " x" .. s.usedOf[e]) or e.i))
      end
      if cost then r.amt:SetMoney(cost) else r.amt:SetText("") end
      r.amt:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    else
      r.amt:SetMoney(sale and (e.g - e.f) or (kind == "deposit" and -e.f or -e.g), true)
      local ac = sale and C.up or C.down
      r.amt:SetTextColor(ac[1], ac[2], ac[3])
    end
  end)
  P.list:SetAllPoints(holder)

  P.empty = W.Text(side, 11, C.muted)
  P.empty:SetPoint("TOPLEFT", 14, -224)
  P.empty:SetPoint("RIGHT", -14, 0)
  P.empty:SetWordWrap(true)
  P.empty:SetText(FI.Tr("No trades yet. Open your mailbox after selling or buying on the AH: AuctionX reads the AH invoices there."))

end

function P:Build(parent)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab
  self.recent = {}
  -- Summary (the card) or Positions (each buy-to-sale chain)
  local views = W.Choice(tab, { "Summary", "Positions" }, "seg", function(v) P.view = v; P:Refresh() end, 26)
  views:SetPoint("TOPLEFT", 16, -14)
  views:Select(self.view)
  self.viewChoice = views
  for v, b in pairs(views.buttons) do
    b:HookScript("OnEnter", function(btn)
      GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
      local tips = {
        Summary = { "Your P&L card and recent trades", "Totals for flipping and farming, ready to share." },
        Positions = { "Positions: every buy-to-sale chain", "What you bought and at what price, what you crafted or disenchanted it into, what it sold for, and the P&L." },
        Leaderboard = { "Leaderboard: who in your guild makes the most", "Guildmates who chose to share their totals, ranked by what they made on the AH. Yours stay private until you share them." },
      }
      GameTooltip:AddLine(FI.Tr(tips[v][1]))
      GameTooltip:AddLine(FI.Tr(tips[v][2]), 0.82, 0.82, 0.82, true)
      GameTooltip:Show()
    end)
    b:HookScript("OnLeave", GameTooltip_Hide)
  end
  local summary = CreateFrame("Frame", nil, tab)
  summary:SetAllPoints()
  self.summaryFrame = summary
  buildCard(summary)
  buildSide(summary)

  -- how fresh the numbers are (they come from the AH mail)
  local fresh = CreateFrame("Frame", nil, summary)
  -- from the period dropdown to the panel's edge, so it wraps instead of spilling out
  fresh:SetPoint("TOPLEFT", self.periodChoice, "TOPRIGHT", 10, 0)
  fresh:SetPoint("TOPRIGHT", self.periodChoice:GetParent(), "TOPRIGHT", -10, -14)
  fresh:SetHeight(26)
  fresh:EnableMouse(true)
  self.fresh = W.Text(fresh, 10, C.muted)
  self.fresh:SetPoint("LEFT")
  self.fresh:SetPoint("RIGHT")
  self.fresh:SetWordWrap(true)
  fresh:SetScript("OnEnter", function(f)
    GameTooltip:SetOwner(f, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(FI.Tr("Where these numbers come from"))
    GameTooltip:AddLine(FI.Tr("Every AH sale and purchase sends you a mail with an invoice. AuctionX reads those when you open a mailbox, so trades since then show up after your next visit."), 0.82, 0.82, 0.82, true)
    GameTooltip:AddLine(FI.Tr("Crafts, disenchants, vendor sales and things you use are tracked as they happen."), 0.55, 0.58, 0.64, true)
    GameTooltip:Show()
  end)
  fresh:SetScript("OnLeave", GameTooltip_Hide)
  self.positionsFrame = FI.PositionsView:Build(tab)
  self.boardFrame = CreateFrame("Frame", nil, tab) -- AuctionX: no guild leaderboard
  -- the card shrinks a little on narrow windows; the trade list takes the rest
  summary:SetScript("OnSizeChanged", function(_, w)
    P.card:SetWidth(math.max(600, math.min(700, w - 48 - 24 - 320)))
  end)
  tab.Refresh = function() P:Refresh() end
  return tab
end

local function tip(l, v, c)
  local soft = C.soft
  c = c or C.text
  GameTooltip:AddDoubleLine(FI.Tr(l), FI.Tr(v), soft[1], soft[2], soft[3], c[1], c[2], c[3])
end
local function money(v) return FI.Coins(math.floor((v or 0) + 0.5)) end
local function signedMoney(v) return (v >= 0 and "+" or "-") .. money(math.abs(v)) end

-- Hovering a trade: what happened, in plain words, with the numbers behind it
function P:TradeTooltip(owner, e)
  local s = self.summary
  if not s then return end
  local q = math.max(1, e.q or 1)
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:AddLine(FI.Tr(((q > 1) and (q .. "x ") or "") .. e.i))
  tip("When", date("%b %d, %H:%M", e.t))
  local kind = self:Kind(e)
  if e.k == "buy" then
    tip("Bought on the AH for", money(e.g), C.down)
    if q > 1 then tip("Each", money(e.g / q)) end
    if e.deal then GameTooltip:AddLine(FI.Tr("You opened this from the Deals tab."), C.gold[1], C.gold[2], C.gold[3]) end
  elseif e.k == "sale" or e.k == "vendor" then
    local got, cost = s.flipOf[e] or 0, (s.saleCostOf or {})[e] or 0
    if e.k == "vendor" then
      tip("Sold to a vendor for", money(e.g), C.up)
    elseif e.via == "trade" then
      -- (in a trade window: no AH, no cut)
      tip("Sold by trade for", money(e.g), C.up)
      if e.to then tip("To", e.to) end
    else
      tip("Sold on the AH for", money(e.g))
      tip("AH cut", "-" .. money(e.f), C.down)
      tip("You got", money(e.g - e.f), C.up)
    end
    if q > 1 then tip("Each", money(e.g / q)) end
    if got > 0 then
      local share = got / q
      local profit = (e.g - e.f) * share - cost
      GameTooltip:AddLine(" ")
      tip(got < q and ("%d of these came from the AH, cost"):format(got) or "They cost you", money(cost))
      tip("Profit", signedMoney(profit), profit >= 0 and C.up or C.down)
      if cost > 0 then tip("Return", FI.Percent(profit / cost * 100), profit >= 0 and C.up or C.down) end
      if got < q then
        GameTooltip:AddLine(FI.Tr(("The other %d weren't bought on the AH: that part counts as farming."):format(q - got)), 0.55, 0.58, 0.64, true)
      end
      if kind == "crafted" then GameTooltip:AddLine(FI.Tr("You crafted these: the cost is what their materials cost."), 0.55, 0.58, 0.64, true) end
    else
      GameTooltip:AddLine(FI.Tr("Not bought on the AH (farmed or looted, or no cost known for it): counts as farming."), 0.55, 0.58, 0.64, true)
    end
  elseif e.k == "deposit" then
    tip("Lost listing deposit", money(e.f), C.down)
  elseif e.k == "craft" then
    tip("Crafted", ("%d %s"):format(q, e.i))
    for _, m in ipairs(e.r or {}) do
      tip("  " .. m[2] .. "x " .. m[1], m[4] and "vendor" or "", C.muted)
    end
    tip("Materials cost", money(s.craftCostOf[e]))
    GameTooltip:AddLine(FI.Tr("Materials you bought on the AH count at what you paid; your own at "
      .. ((FI.settings.ownMats == "free") and "nothing" or "market price") .. "; vendor ones at the vendor price."), 0.55, 0.58, 0.64, true)
  elseif kind == "gone" then
    tip("Written off", money(s.goneCostOf[e]), C.down)
    if e.k == "de" then
      GameTooltip:AddLine(FI.Tr("Disenchanted, but no dust was seen: what it cost is a loss."), 0.55, 0.58, 0.64, true)
    elseif e.wasUse then
      GameTooltip:AddLine(FI.Tr("Logged as \"used\" by an older version. You're an enchanter and it's gear: it was disenchanted, so what it cost is a loss."), 0.55, 0.58, 0.64, true)
    else
      GameTooltip:AddLine(FI.Tr("Bought, but no longer in your bags, bank, mailbox or auctions, and never seen sold: most likely disenchanted, used up, deleted, traded or mailed to someone else. What it cost is a loss."), 0.55, 0.58, 0.64, true)
    end
  elseif e.k == "use" then
    tip("Used yourself", ("%d (drank, ate, equipped...)"):format(s.usedOf[e] or q))
    tip("They had cost", money(s.usedCostOf[e]))
    GameTooltip:AddLine(FI.Tr("Not a loss on a flip: it's no longer counted as held."), 0.55, 0.58, 0.64, true)
  elseif e.k == "sent" then
    tip("Sent to", e.to or "?")
    tip("They had cost", money(s.sentCostOf[e]))
    GameTooltip:AddLine(FI.Tr("Mailed to another of your characters: not a loss, and no gold changed hands. What they cost goes with them, so selling them there is a flip."), 0.55, 0.58, 0.64, true)
  elseif e.k == "got" then
    tip("From", e.from or "?")
    tip("They had cost", money(s.gotCostOf[e]))
    if q > 1 then tip("Each", money((s.gotCostOf[e] or 0) / q)) end
    GameTooltip:AddLine(FI.Tr("Mailed to you by another of your characters: no gold changed hands. Selling them is a flip against what they cost there."), 0.55, 0.58, 0.64, true)
  elseif e.k == "de" then
    local outs = {}
    for _, o in ipairs(e.out or {}) do outs[#outs + 1] = o[2] .. "x " .. o[1] end
    tip("Disenchanted into", table.concat(outs, ", "))
    tip("Its cost moved onto those", money(s.deCostOf[e]))
  end
  if not e.v and (e.k == "buy" or e.k == "sale") then
    GameTooltip:AddLine(FI.Tr("Saved before 0.25: its quantity may be wrong."), 0.94, 0.38, 0.23, true)
  end
  GameTooltip:Show()
end

-- what a trade was: flip (bought on the AH first), part (partly), crafted (made
-- from your materials), farmed, buy, deal, made (a craft)
function P:Kind(e)
  if e.k == "deposit" then return "deposit" end
  if e.k == "craft" then return "made" end
  if e.k == "gone" or (e.k == "de" and self.summary and self.summary.goneCostOf[e]) then return "gone" end
  if e.k == "use" then return "used" end
  if e.k == "de" then return "de" end
  if e.k == "vendor" then return "vendor" end
  if e.k == "sent" then return "sent" end
  if e.k == "got" then return "got" end
  if e.k ~= "sale" then return e.deal and "deal" or "buy" end
  local s = self.summary
  local got = s and s.flipOf[e] or 0
  local q = math.max(1, e.q or 1)
  if got <= 0 then return "farmed" end
  if s and (s.craftOf[e] or 0) >= got and got >= q then return "crafted" end
  return got < q and "part" or "flip"
end

-- The Flipping panel's line on what didn't sell: written off first (a loss), then what
-- you used yourself, then what you still hold, then what you mailed to your characters.
-- `fits(text)` says whether a line fits; the parts at the end are left off until it
-- does (written off always stays). Also
-- returns all of them, for the panel's tooltip.
function P.KeptLine(s, fits)
  local parts, all = {}, {}
  if s.written > 0 then
    parts[#parts + 1] = ("Written off |cffff7366%s|r"):format(FI.Coins(s.written))
    all[#all + 1] = { "Written off", FI.Coins(s.written) }
  end
  if s.uses > 0 then
    parts[#parts + 1] = (#parts > 0 and "used yourself |cffaab4c0%s|r" or "Used yourself |cffaab4c0%s|r"):format(FI.Coins(s.used))
    all[#all + 1] = { "Used yourself", FI.Coins(s.used) }
  end
  if s.holdingUnits > 0 then
    parts[#parts + 1] = (#parts > 0 and "holding |cffe6e0d1%s|r unsold" or "Holding |cffe6e0d1%s|r unsold"):format(FI.Coins(s.holding))
    all[#all + 1] = { "Holding unsold", FI.Coins(s.holding) }
  end
  -- (last: it's the first left off)
  if (s.sends or 0) > 0 then
    parts[#parts + 1] = (#parts > 0 and "sent to your characters |cffaab4c0%s|r" or "Sent to your characters |cffaab4c0%s|r"):format(FI.Coins(s.sent))
    all[#all + 1] = { "Sent to your characters", FI.Coins(s.sent) }
  end
  if #parts == 0 then return nil, all end
  local text = table.concat(parts, "  ·  ")
  while #parts > 1 and fits and not fits(text) do
    table.remove(parts)
    text = table.concat(parts, "  ·  ")
  end
  return text, all
end

local function signed(v) return (v >= 0 and "+" or "-") .. FI.Coins(math.abs(v)) end
local function colorOf(v) return v >= 0 and C.up or C.down end

function P:Refresh()
  if not self.frame then return end
  self.viewChoice:Select(self.view)
  local positions, board = self.view == "Positions", self.view == "Leaderboard"
  self.summaryFrame:SetShown(not positions and not board)
  self.positionsFrame:SetShown(positions)
  self.boardFrame:SetShown(board)
  if positions then FI.PositionsView:Refresh(); return end
  if board then
    -- opening the board: ask the guild for fresh totals (at most once a minute)
    return
  end
  self.periodChoice:Select(self.period)
  local last = FI.Ledger:Data().lastInbox
  if last then
    local ago = time() - last
    local txt = ago < 3600 and (math.floor(ago / 60) .. " min ago") or ago < 86400 and (math.floor(ago / 3600) .. " h ago")
      or (math.floor(ago / 86400) .. " days ago")
    self.fresh:SetText(FI.Tr("Mail read\n" .. txt))
  else
    self.fresh:SetText(FI.Tr("Open a mailbox\nto load trades"))
  end
  local card = self.card
  card.goblin.Load()
  local from = since(self.period)
  local s = FI.Ledger:Summary(from)
  self.summary = s

  card.period:SetText(FI.Tr("P&L  ·  " .. PERIODS[self.period].label))
  card.who:SetText(FI.Tr(("%s  ·  %s"):format(FI:Me(), FI.Markets.Name() or GetRealmName() or "")))
  local col = colorOf(s.total)
  card.total:SetText(FI.Tr((s.total >= 0 and "+" or "-") .. FI.Coins(math.abs(s.total))))
  card.total:SetTextColor(col[1], col[2], col[3])
  card.split:SetText(FI.Tr(("Flipping %s  ·  Farming %s"):format(signed(s.net), signed(s.farmed))))

  -- Flipping
  local f = card.flip
  col = colorOf(s.net)
  f.value:SetText(FI.Tr((s.net >= 0 and "+" or "-") .. FI.Coins(math.abs(s.net))))
  f.value:SetTextColor(col[1], col[2], col[3])
  setBadge(f.badge, s.roi and (FI.Percent(s.roi) .. " ROI"), col)
  local labels = { "Sold for", "Cost", "AH Fees" }
  local values = { s.income, s.spent, s.fees }
  for i, st in ipairs(f.stats) do st.label:SetText(FI.Tr(labels[i])); st.value:SetText(FI.Tr(FI.Coins(values[i]))) end
  if s.sales > 0 then
    local best = s.best and s.best.net > 0 and ("  ·  best: |cffe6e0d1%s|r |cff66c761+%s|r"):format(s.best.name, FI.Coins(s.best.net)) or ""
    f.line1:SetText(FI.Tr(("%d flip%s sold%s"):format(s.sales, s.sales == 1 and "" or "s", best)))
  else
    f.line1:SetText(FI.Tr("No flips sold yet: buy low on the AH, sell it again."))
  end
  -- line 2: crafted and Deals-tab results; line 3: what you used yourself and still hold
  local function res(v, roi)
    return ("|cff%s%s|r%s"):format(v >= 0 and "66c761" or "ff7366", (v >= 0 and "+" or "-") .. FI.Coins(math.abs(v)),
      roi and ("  (" .. FI.Percent(roi) .. ")") or "")
  end
  local lines, results = {}, {}
  -- both: just the gold; one alone also gets its count and ROI
  if s.craftSales > 0 then results[#results + 1] = "Crafted: " .. res(s.craftNet) end
  if s.dealSales > 0 then results[#results + 1] = "Deals tab: " .. res(s.dealNet) end
  if #results == 1 then
    -- room for the count too
    results[1] = s.craftSales > 0 and ("Crafted: %d sale%s "):format(s.craftSales, s.craftSales == 1 and "" or "s") .. res(s.craftNet, s.craftRoi)
      or ("Deals tab: %d flip%s "):format(s.dealSales, s.dealSales == 1 and "" or "s") .. res(s.dealNet, s.dealRoi)
  end
  if #results > 0 then lines[#lines + 1] = table.concat(results, "  ·  ") end
  -- (measured on the line it goes on: what doesn't fit is left off, and is in the tooltip)
  local on = lines[1] and f.line3 or f.line2
  local kept, all = P.KeptLine(s, function(text)
    local w = on:GetWidth() or 0
    if w <= 0 then return true end -- (not laid out yet)
    on:SetText(FI.Tr(text))
    return on:GetStringWidth() <= w
  end)
  f.kept = all
  if kept then lines[#lines + 1] = kept end
  if #lines == 0 then lines[1] = "Profit = what you sold for, minus the AH cut and what those units cost." end
  f.line2:SetText(FI.Tr(lines[1]))
  f.line3:SetText(FI.Tr(lines[2] or ""))

  -- Farming
  local m = card.farm
  -- (below zero when listing deposits lost on farmed things are all there is)
  local fc = s.farmed >= 0 and C.up or C.down
  m.value:SetText(FI.Tr((s.farmed >= 0 and "+" or "-") .. FI.Coins(math.abs(s.farmed))))
  m.value:SetTextColor(fc[1], fc[2], fc[3])
  setBadge(m.badge, nil)
  labels = { "Sold for", "AH Cut", "Sales" }
  for i, st in ipairs(m.stats) do st.label:SetText(FI.Tr(labels[i])) end
  m.stats[1].value:SetText(FI.Tr(FI.Coins(s.farmGross)))
  m.stats[2].value:SetText(FI.Tr(FI.Coins(s.farmFees)))
  m.stats[3].value:SetText(FI.Tr(FI.Number(s.farmedSales)))
  m.line1:SetText(FI.Tr(s.farmTop and ("Top seller: |cffe6e0d1%s|r |cff66c761+%s|r"):format(s.farmTop.name, FI.Coins(s.farmTop.net))
    or "Nothing farmed and sold yet."))
  -- what's in your bags at market (your bank's worth is shown on the bank itself)
  local worth = ("Bags worth |cffe6e0d1%s|r at market right now"):format(FI.Coins(FI.Ledger:BagValue()))
  if (s.ownMatsSold or 0) > 0 then
    m.line2:SetText(FI.Tr(((s.ownLost or 0) > 0 and "incl. |cff66c761+%s|r from your own mats in crafts you sold or lost"
      or "incl. |cff66c761+%s|r from your own mats in crafts you sold"):format(FI.Coins(s.ownMatsSold))))
    m.line3:SetText(FI.Tr(worth))
    m.worthLine = "line3"
  else
    m.line2:SetText(FI.Tr(worth))
    m.line3:SetText("")
    m.worthLine = "line2"
  end
  card.stamp:SetText(FI.Tr(date("%B %d, %Y")))

  local recent = {}
  local want = ({ Flips = { flip = true, part = true, crafted = true, made = true, de = true, vendor = true, gone = true, deposit = true,
    sent = true, got = true }, Farmed = { farmed = true, part = true },
    Bought = { buy = true, deal = true }, Used = { used = true } })[self.show]
  for _, e in ipairs(FI.Ledger:Data().entries) do
    local shown = (e.k ~= "use" or (s.usedOf[e] or 0) > 0) and (e.k ~= "de" or s.deCostOf[e] or s.goneCostOf[e])
      and (e.k ~= "gone" or s.goneCostOf[e]) -- uses of farmed copies aren't listed
      and (e.k ~= "sent" or (s.sentOf[e] or 0) > 0)
    if shown and e.t >= from and (not want or want[self:Kind(e)]) then recent[#recent + 1] = e end
  end
  -- in the order picked by the headers (amount: what it added or cost you)
  local st = self.tradeSort
  local get = ({
    amount = function(e)
      if e.k == "deposit" then return -e.f end
      if e.k == "sale" or e.k == "vendor" then return e.g - e.f end
      if P.summary.goneCostOf[e] then return -P.summary.goneCostOf[e] end
      if e.k == "use" then return -(P.summary.usedCostOf[e] or 0) end
      if e.k == "craft" then return -(P.summary.craftCostOf[e] or 0) end
      if e.k == "de" then return -(P.summary.deCostOf[e] or 0) end
      if e.k == "sent" then return -(P.summary.sentCostOf[e] or 0) end
      if e.k == "got" then return -(P.summary.gotCostOf[e] or 0) end
      return -(e.g or 0)
    end,
    -- (by the type as it reads in the list, not its inner name)
    k = function(e) return FI.Tr(KINDS[P:Kind(e)] or "") end,
  })[st.sort]
  W.SortRows(recent, st.sort, st.dir, get)
  self.recent = recent
  -- (each row's amount as the row shows it, so the widest one fits)
  P.amountColumn:Fit(recent, function(e)
    if e.k == "sent" then return s.sentCostOf[e] end
    if e.k == "got" then return s.gotCostOf[e] end
    if s.goneCostOf[e] then return s.goneCostOf[e] end
    if e.k == "craft" then return s.craftCostOf[e] end
    if e.k == "de" then return s.deCostOf[e] end
    if e.k == "use" then return s.usedCostOf[e] end
    return e.k == "deposit" and e.f or e.g
  end)
  -- back to the top only when what's listed changes, not when new mail arrives
  local key = self.period .. "|" .. self.show .. "|" .. st.sort .. st.dir
  if key ~= self.listKey then self.listKey = key; self.list.offset = 0 end
  self.list:SetCount(#recent)
  self.empty:SetShown(#recent == 0)
  self.empty:SetText(FI.Tr(#FI.Ledger:Data().entries == 0
    and "No trades yet. Open your mailbox after selling or buying on the AH: AuctionX reads the AH invoices there."
    or "No trades of this kind in this period."))
end

function P:Share()
  local s = self.summary or FI.Ledger:Summary(since(self.period))
  local function m(v) return (v >= 0 and "+" or "-") .. FI.Money(math.abs(v)) end
  local parts = { ("[AuctionX] %s on the AH: %s"):format(PERIODS[self.period].label, m(s.total)) }
  parts[#parts + 1] = ("flipping %s%s"):format(m(s.net), s.roi and (" (" .. FI.Percent(s.roi) .. " ROI)") or "")
  parts[#parts + 1] = ("farming %s"):format(m(s.farmed))
  if s.best and s.best.net > 0 then parts[#parts + 1] = ("best flip %s"):format(s.best.name) end
  SendChatMessage(table.concat(parts, " - "), IsInGuild() and "GUILD" or "SAY")
end

for _, e in ipairs({ "FI_LEDGER_CHANGED" }) do
  FI:On(e, function()
    -- (on screen: the tab shown with its window open, not only the tab picked)
    if P.frame and P.frame:IsVisible() then P:Refresh() end
  end)
end
