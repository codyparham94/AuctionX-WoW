-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Arbitrage tab (Opportunities). Items cheaper in one auction
-- house (your faction's, or the neutral one) than they sell for in the other (Arbitrage.lua).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.ArbitrageTab
local D = {}
FI.ArbitrageTab = D
local W = FI.Widgets
local C = FI.colors

D.arbWay, D.arbAge, D.arbMargin = "All", "1 day", "20%"
D.arbSort = { sort = "net", dir = -1 }
local ROWS, ROW_H = 40, 34
local COLS = {
  { key = "buy", label = "Buy at", r = -600 },
  { key = "sell", label = "Sell at", r = -510 },
  { key = "nominal", label = "Nominal", r = -420 },
  { key = "actual", label = "Actual", r = -330 },
  { key = "units", label = "Units", r = -272 },
  { key = "net", label = "Net", r = -178 },
  { key = "capital", label = "Capital", r = -84 },
  { key = "age", label = "Data", r = -16 },
}
local NAME_RIGHT = -690
local MONEY = { buy = W.MoneyColumn(), sell = W.MoneyColumn(), nominal = W.MoneyColumn(), actual = W.MoneyColumn(), net = W.MoneyColumn(), capital = W.MoneyColumn() }
local AGES = { ["1 hour"] = 3600, ["6 hours"] = 6 * 3600, ["1 day"] = 86400, ["3 days"] = 3 * 86400, Any = nil }
local MARGINS = { ["5%"] = 5, ["10%"] = 10, ["20%"] = 20, ["50%"] = 50 }
local SORT_GET = {
  name = function(x) return x.name end,
  capital = function(x) return x.capital end,
  net = function(x) return x.net or -1 end,
}

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function otherFaction() local f = UnitFactionGroup("player"); return f == "Horde" and "Alliance" or f == "Alliance" and "Horde" or "Other" end
local function short(which)
  if which == "neutral" then return "Neutral" end
  if which == "other" then return otherFaction() end
  return UnitFactionGroup("player") or "Faction"
end
local function marketName(which)
  if which == "other" then return otherFaction() .. " AH" end
  return FI:MarketName(which)
end
local function ageText(s)
  if not s then return "?" end
  if s < 3600 then return ("%dm"):format(math.max(1, math.floor(s / 60))) end
  if s < 86400 then return ("%dh"):format(math.floor(s / 3600)) end
  return ("%dd"):format(math.floor(s / 86400))
end
local function source(x, which)
  local shared, pack = x["shared" .. which], x["pack" .. which]
  return pack and "AuctionX Data" or shared and "a guildmate's scan" or "your scan"
end

local function makeRow(parent)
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
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.route = W.Text(r, 10, C.muted)
  r.route:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, -2)
  r.route:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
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
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    local m, w = C.soft, { 1, 1, 1 }
    local function line2(a, b, col) col = col or w; GameTooltip:AddDoubleLine(FI.Tr(a), FI.Tr(b), m[1], m[2], m[3], col[1], col[2], col[3]) end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr(("Arbitrage: buy at the %s, sell at the %s"):format(marketName(x.from), marketName(x.to))), 1, 0.82, 0)
    line2(("Buy at the %s"):format(marketName(x.from)), FI.Coins(x.buy) .. " each")
    if x.qtyKnown and x.units > 1 then line2("   the units worth buying, up to", FI.Coins(x.top)) end
    line2(("Sell at the %s"):format(marketName(x.to)), FI.Coins(x.sell) .. " each")
    line2("   its usual price there", x.usual and FI.Coins(math.floor(x.usual + 0.5)) or "?")
    if x.recent then line2("   its last 3 days there", FI.Coins(math.floor(x.recent + 0.5))) end
    if x.toMin then line2("   cheapest listed there now", FI.Coins(x.toMin)) end
    GameTooltip:AddLine(" ")
    line2("Nominal spread (each)", "+" .. FI.Coins(x.nominal))
    line2(("   less the %s's %d%% cut"):format(marketName(x.to), math.floor(x.cut * 100 + 0.5)), "-" .. FI.Coins(math.floor(x.sell * x.cut + 0.5)), C.down)

    if x.cross then
      line2(("   less the neutral AH's 15%% on the handoff"), "-" .. FI.Coins(math.floor(x.leak + 0.5)), C.down)
    end
    line2("Actual spread (each)", "+" .. FI.Coins(math.floor(x.actual + 0.5)) .. ("  (%d%%)"):format(math.floor(x.margin + 0.5)), C.up)
    if x.cross then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(FI.Tr(("Handoff: list at the Neutral AH, your %s alt buys it back"):format(otherFaction())), 1, 0.82, 0)
      line2("   list it there at", FI.Coins(x.handoff) .. " each")
      line2("   neutral AH price now", x.viaPrice and FI.Coins(x.viaPrice) or "none listed", C.soft)
      line2("   lost to its 15% cut", FI.Coins(math.floor(x.leak + 0.5)) .. " each", C.down)
      line2("Capital (each)", FI.Coins(x.capitalEach) .. "  (buy + handoff)")
      GameTooltip:AddLine(FI.Tr(("|cff9e998fThe handoff is priced %d%% over the best anyone could get for it (here, there or at the neutral AH), so nobody snipes it. Your alt needs that gold to buy it back; 85%% of it comes back to you, 15%% is the leakage.|r"):format(FI.Arbitrage.HANDOFF_PAD * 100)), 1, 1, 1, true)
    end
    if x.net then
      line2(("Net: %s unit%s"):format(FI.Number(x.units), x.units == 1 and "" or "s"), "+" .. FI.Coins(math.floor(x.net + 0.5)), C.up)
      line2("   for", FI.Coins(x.cost))
    else
      line2("Net", "? (no sales seen there yet)", C.muted)
    end
    if x.cap then line2(("   the %s buys about"):format(marketName(x.to)), ("%s in %d days"):format(FI.Number(x.cap), FI.Arbitrage.HORIZON)) end
    if x.paceFromListings then
      GameTooltip:AddLine(FI.Tr("|cff9e998f(No sales measured there yet: estimated from listings going, and never more than are listed there now.)|r"), 1, 1, 1, true)
    end
    line2("Capital", FI.Coins(math.floor(x.capital + 0.5)) .. (x.deposit and not x.cross and "  (with the deposit)" or ""))
    if x.soldPerDay then line2(("Sold a day at the %s (est.)"):format(marketName(x.to)), (("%.1f"):format(x.soldPerDay):gsub("%.0$", ""))) end
    if not x.cross then
      if x.deposit then
        line2("Deposit to list them there", FI.Coins(x.deposit * x.units) .. " (back when they sell)", C.soft)
      else
        line2("Deposit to list them there", "? (known once you've posted there)", C.muted)
      end
    end
    GameTooltip:AddLine(FI.Tr("|cffe8b84aDeposits are lost on any that expire unsold.|r"), 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    line2(marketName(x.from) .. " price", ("%s old, from %s"):format(ageText(time() - x.tFrom), source(x, "From")))
    line2(marketName(x.to) .. " price", ("%s old, from %s"):format(ageText(time() - x.tTo), source(x, "To")))
    if not x.qtyKnown then
      GameTooltip:AddLine(FI.Tr("|cffe8b84aOnly the cheapest price here is known (not how many are listed), so Net counts one.|r"), 1, 1, 1, true)
    end
    GameTooltip:AddLine(FI.Tr("|cff9e998fNominal: what it sells for there minus what it costs here. Actual: after that AH's cut (15% at the neutral AH, 5% at yours). Net: every unit that earns at least the Min margin, cheapest first, up to what the other AH buys in " .. FI.Arbitrage.HORIZON .. " days. Prices only last until the next scan: check both before you carry anything over.|r"), 1, 1, 1, true)
    GameTooltip:AddLine(FI.Tr("|cff9e998fLeft out: prices nobody pays (listings sitting for days with none going, or too few scans there to tell), anything none are listed of where you'd buy, and 5x spreads with under 5 listed. Where only 1 or 2 are listed, it's priced at the lowest listing there in 3 days.|r"), 1, 1, 1, true)
    GameTooltip:AddLine(FI.Tr("|cff9e998fClick: find it on the AH. Right-click: its profile.|r"))
    GameTooltip:Show()
  end)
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
      FI.DealsTab:FindOnAH(x.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local x = D.arbRows[i]
  r.row = x
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(FI.Tr(x.name))
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  -- (across factions in gold, like its Capital: the hover has the handoff)
  r.route:SetText(FI.Tr(("%s  >  %s"):format(short(x.from), short(x.to))))
  setColor(r.route, x.cross and C.gold or C.muted)
  r.cells.buy:SetMoney(x.buy)
  setColor(r.cells.buy, C.text)
  r.cells.sell:SetMoney(x.sell)
  setColor(r.cells.sell, C.soft)
  r.cells.nominal:SetMoney(x.nominal, true)
  setColor(r.cells.nominal, C.soft)
  r.cells.actual:SetMoney(x.actual, true)
  setColor(r.cells.actual, C.up)
  r.cells.units:SetText(FI.Tr(x.qtyKnown and FI.Number(x.units) or "1+"))
  setColor(r.cells.units, x.qtyKnown and C.text or C.muted)
  r.cells.net:SetMoney(x.net, true)
  setColor(r.cells.net, x.net and C.up or C.muted)
  r.cells.capital:SetMoney(x.capital)
  setColor(r.cells.capital, x.cross and C.gold or C.soft)
  r.cells.age:SetText(FI.Tr(ageText(x.age)))
  setColor(r.cells.age, x.age > 6 * 3600 and C.down or x.age > 3600 and C.soft or C.up)
end

function D:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f

  local fac, oth = UnitFactionGroup("player") or "Faction", otherFaction()
  local routes = { { "All routes", "All" }, { fac .. " > Neutral", "home>neutral" }, { "Neutral > " .. fac, "neutral>home" } }
  if FI.Arbitrage.CROSS_FACTION then
    routes[#routes + 1] = { fac .. " > " .. oth, "home>other" }
    routes[#routes + 1] = { oth .. " > " .. fac, "other>home" }
  end
  local way = W.Dropdown(f, routes,
    function(v) D.arbWay = v; D:Refresh() end, 150, "Route")
  way:SetPoint("TOPLEFT", 16, -16)
  way:Select(self.arbWay)
  self.arbWayDD = way
  local margin = W.Dropdown(f, { "5%", "10%", "20%", "50%" }, function(v) D.arbMargin = v; D:Refresh() end, 70, "Min margin")
  margin:SetPoint("LEFT", way, "RIGHT", 16, 0)
  margin:Select(self.arbMargin)
  self.arbMarginDD = margin
  local age = W.Dropdown(f, { "1 hour", "6 hours", "1 day", "3 days", "Any" }, function(v) D.arbAge = v; D:Refresh() end, 90, "Prices within")
  age:SetPoint("LEFT", margin, "RIGHT", 16, 0)
  age:Select(self.arbAge)
  self.arbAgeDD = age

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "age" and 1 or -1 } end
  W.SortHeaders(head, cols, self.arbSort, function() D:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  -- (rows are made as they're first needed, not all 40 when the tab is built)
  self.arbList = W.List(holder, ROWS, ROW_H, makeRow, updateRow, true)
  self.arbList:SetAllPoints(holder)
  self.arbEmpty = W.Text(tbl, 13, C.muted)
  self.arbEmpty:SetPoint("CENTER", holder, "CENTER")
  self.arbEmpty:SetJustifyH("CENTER")
  self.arbEmpty:SetWidth(600)
  self.arbEmpty:SetWordWrap(true)
  self.arbFooter = W.Text(tbl, 10, C.muted)
  self.arbFooter:SetPoint("BOTTOMLEFT", 12, 8)
  self.arbFooter:SetPoint("RIGHT", -12, 0)
  self.arbRows = {}
  f.Refresh = function() D:Refresh() end
  return f
end

-- found again at most once a minute, or when a scan lands
local cache
FI:On("FI_SCAN_DONE", function() cache = nil end)
FI:On("FI_DATA_MERGED", function() cache = nil end)

function D:Refresh()
  if not self.frame then return end
  self.arbWayDD:Select(self.arbWay)
  self.arbMarginDD:Select(self.arbMargin)
  self.arbAgeDD:Select(self.arbAge)
  local maxAge = AGES[self.arbAge]
  local now = time()
  if not cache or cache.age ~= self.arbAge or now - cache.t > 60 then
    -- found in the background (a few ms a frame); the last routes stay up meanwhile
    local age = self.arbAge
    if not (self.finding == age and FI.Arbitrage:Running()) then
      self.finding = age
      FI.Arbitrage:Run(maxAge, function(rows)
        self.finding = nil
        cache = { t = time(), age = age, rows = rows }
        if self.frame and self.frame:IsVisible() then D:Refresh() end
      end)
    end
    if not cache or cache.age ~= age then
      self.arbRows = {}
      self.arbList:SetCount(0)
      self.arbEmpty:SetText(FI.Tr("Finding routes..."))
      self.arbEmpty:Show()
      self.arbFooter:SetText("")
      return
    end
  end
  local all = cache.rows
  local minMargin = MARGINS[self.arbMargin] or 10
  local rows = {}
  for _, x in ipairs(all) do
    if x.margin >= minMargin and (self.arbWay == "All" or self.arbWay == x.from .. ">" .. x.to) then
      -- Units, Net and Capital count only the units at this margin or better
      x.units, x.cost, x.net, x.top, x.capital = FI.Arbitrage.AtMargin(x, minMargin)
      if x.units > 0 then
        x.name = x.name or FI:ItemName(x.id)
        rows[#rows + 1] = x
      end
    end
  end
  local st = self.arbSort
  W.SortRows(rows, st.sort, st.dir, SORT_GET[st.sort])
  self.arbRows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.arbWay .. self.arbAge .. self.arbMargin .. st.sort .. st.dir
  if fkey ~= self.lastArbFilter then self.arbList.offset = 0; self.lastArbFilter = fkey end
  self.arbList:SetCount(#rows)
  local neutral = FI:Market("neutral")
  local haveNeutral = (neutral.lastScan or 0) > 0 or (FI.Pack.Time and FI.Pack:Time(neutral))
  if not haveNeutral then
    self.arbEmpty:SetText(FI.Tr("Arbitrage compares your faction's auction house with the neutral one (Booty Bay, Gadgetzan, Everlook). Scan the neutral AH once (or get a guildmate's scan of it) to see the routes."))
    self.arbEmpty:Show()
  elseif #rows == 0 then
    self.arbEmpty:SetText(FI.Tr(#all == 0 and ("No item is cheaper in one auction house than it sells for in the other, with prices from the last %s."):format(self.arbAge:lower())
      or "No route fits these limits. Try a lower margin, or allow older prices."))
    self.arbEmpty:Show()
  else
    self.arbEmpty:Hide()
  end
  local home = FI:Market("home")
  self.arbFooter:SetText(FI.Tr(("%d route%s  ·  %s scanned %s, Neutral AH %s  ·  cuts: %s %s, Neutral %s  ·  Net: what the other AH buys in %d days"):format(
    #rows, #rows == 1 and "" or "s", FI:MarketName("home"), (home.lastScan or 0) > 0 and FI.Ago(home.lastScan) or "never",
    (neutral.lastScan or 0) > 0 and FI.Ago(neutral.lastScan) or "never",
    short("home"), FI:CutText("home"), FI:CutText("neutral"), FI.Arbitrage.HORIZON)))
end
