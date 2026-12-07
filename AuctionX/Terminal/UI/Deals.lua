-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: deals tab
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.DealsTab
local D = { view = "Deals", kind = "All", margin = "5%", minSold = "Any", search = "", sortState = { sort = "profit", dir = -1 } }
FI.DealsTab = D
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
-- BUY AT: the cheapest listing. SELL FOR: what you get per item (after the AH cut
-- when reselling on the AH). PER ITEM / MARGIN: profit on that cheapest one.
-- UNITS / TOTAL: the units under the deal price that are counted (flips and rare finds:
-- at most what the AH buys in a few days), and the profit on those.
-- right edges, evenly spaced by each column's width (money columns get the most room)
local COLS = {
  { key = "kind", label = "Type", r = -594 },
  { key = "price", label = "Buy at", r = -498 },
  { key = "worth", label = "Sell for", r = -402 },
  { key = "perItem", label = "Profit Each", r = -310 },
  { key = "trend", label = "7d Price", r = -246 },
  { key = "units", label = "Units", r = -186 },
  { key = "profit", label = "Total Profit", r = -86 },
  { key = "sold", label = "Volume", r = -16 },
}
local NAME_RIGHT = -690
-- What each column means, shown when you hover its header (D:HeaderTips)
local TIPS = {
  name = function()
    local R = FI.Deals.RISK
    return ("An amber ! after the name means the item has risk flags (red: an unusual price). Hover the row for each one and the numbers behind it. Flips, rare finds and resets get them.\n\n|cffe8b84aUnusual price:|r a lone price 4x off the scans around it in the last %d days, up %d%%+ in 7 days, or a 14-day price %dx its 60-day one.\n|cffe8b84aFalling:|r down %d%%+ in 7 days.\n|cffe8b84aVolatile:|r moves %d%%+ from one day to the next.\n|cffe8b84aLow volume:|r under %d sold a day, or fewer than %d listed.\n|cffe8b84aThin history:|r under %d days of prices.\n|cffe8b84aOld scan|r (resets): the scan is over %d hours old.\n\nA flag is a reason to look closer, not proof of anything."):format(
      R.WINDOW, R.JUMP, R.ABOVE, -R.FALLING, R.SWING, R.SLOW, R.FEW_LISTED, R.FEW_DAYS, R.STALE / 3600)
  end,
  kind = "Flip: listed under its market value, to relist. Rare: a seldom-listed item well under its 60-day price (Rare? = only 3 to 5 days of history). Vendor: under what an NPC pays. Disenchant: gear under what its materials sell for.",
  price = "The cheapest listing in the latest scan. Dearer listings that still pay are counted in Units.",
  worth = function()
    return ("What you keep for each one you sell: the relist price minus the AH's %s cut (a vendor pays in full).\n\nThe relist price starts at the item's 14-day market value. It's lowered to the last 3 days' price (or the last day's, lower still), or the scan before this one, when the item is falling, and to just under the cheapest listing you'd leave when that's lower. Hover a row to see which applied.\n\nThese are listing prices: the game doesn't show what things actually sold for."):format(FI:CutText())
  end,
  perItem = "Sell for minus Buy at, on the cheapest listing. Dearer units make less each.",
  trend = function()
    return ("How its market price moved over the last 7 days. Orange on a flip: it fell %d%% or more, so this may be a falling price, not a bargain."):format(-D.FALLING)
  end,
  units = function()
    local DL = FI.Deals
    return ("How many listings are counted. Flips and rare finds count at most what the AH buys in %d days at the item's est. sales a day; disenchant deals, what their materials' sales cover in %d days.\n\nOther sellers get some of those sales too, so treat it as the most to buy, not a promise.\n\nOrange 12/200: 12 counted of the 200 listed. 1+: from a guild scan, only the lowest price is known."):format(DL.SELL_DAYS, DL.DE_SELL_DAYS)
  end,
  profit = "The profit on the units counted, each at its own price, after the AH cut. The deposit isn't taken off: you get it back when an auction sells and lose it when one expires.",
  sold = "Est. sales a day over the last 7 days, worked out from listings disappearing between scans. A dash means not measured yet: scan a few times a day. Green: sales picking up. Red: slowing down.\n\nDisenchant deals show how many of these the materials' sales a day would cover instead.",
}
-- what each column sorts by (columns not listed sort by the field of the same name)
local SORT_GET = {
  worth = function(d) return d.worth end,
  sold = function(d) return d.soldPerDay end,
  trend = function(d) return d.c7 end,
  kind = function(d) return d.kind end,
}
-- money columns (each lines its amounts up across the rows)
local MONEY = { price = W.MoneyColumn(), worth = W.MoneyColumn(), perItem = W.MoneyColumn(), profit = W.MoneyColumn() }
local MARGINS = { ["5%"] = 0.05, ["10%"] = 0.10, ["20%"] = 0.20, ["50%"] = 0.50 }
local MIN_SOLD = { Any = 0, ["1+"] = 1, ["5+"] = 5, ["20+"] = 20, ["50+"] = 50 }
D.FALLING = FI.Deals.RISK.FALLING -- a flip whose price fell this much (%) in 7 days may just be a falling price
local AMBER = { 0.91, 0.72, 0.29 }

-- Open the item at the Auction House, when it's open: straight to its buy view (one
-- query), or by typing it into the search when that can't be done.
function D:FindOnAH(itemID, fromDeal, dealPrice)
  local name, loading = FI:ItemName(itemID)
  if loading then
    FI:Print("Still loading that item's name. Try again in a moment.")
    return false
  end
  -- buying it next counts as a Deals-tab flip in the P&L
  if fromDeal then FI.Ledger:MarkDeal(name) end
  local ok = false
  local AHF = _G.AuctionHouseFrame
  local CA = _G.C_AuctionHouse
  if AHF and AHF:IsShown() then
    -- fast: the item's own buy view by its key, skipping search -> click -> second query
    local method = "none"
    if AHF.SelectBrowseResult and CA and CA.MakeItemKey then
      ok = pcall(function()
        if AHF.SetDisplayMode and AuctionHouseFrameDisplayMode then AHF:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
        AHF:SelectBrowseResult({ itemKey = CA.MakeItemKey(itemID), minPrice = dealPrice or 0 })
      end)
      if ok then method = "SelectBrowseResult" end
    end
    if not ok and AHF.SearchBar and AHF.SearchBar.SearchBox then
      ok = pcall(function()
        if AHF.SetDisplayMode and AuctionHouseFrameDisplayMode then AHF:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
        AHF.SearchBar.SearchBox:SetText(name)
        AHF.SearchBar:StartSearch()
      end)
      if ok then method = "SearchBar" end
    end
    if FI.Log then
      FI:Log("DEALS", "JUMP id=%s name=%s price=%s method=%s ok=%s",
        tostring(itemID), tostring(name), dealPrice and FI.Money(dealPrice) or "-", method, tostring(ok))
    end
  elseif _G.AuctionFrame and _G.AuctionFrame:IsShown() and _G.BrowseName then
    ok = pcall(function()
      BrowseName:SetText(name)
      AuctionFrameBrowse_Search()
    end)
  end
  if not ok then FI:Print("Open the Auction House to jump to %s.", name) end
  return ok
end

-- "0.4", "3.5", "12": small amounts keep a decimal
local function perDay(n)
  if n and n < 10 then return (("%.1f"):format(n):gsub("%.0$", "")) end
  return FI.Number(n)
end
D.PerDay = perDay

-- A flip or rare find's hover: how its relist price was reached, a line per step, down
-- to what you keep. The step that lowered it is in amber, so it's clear which one applied.
function D.PriceSteps(d)
  local m, a = C.soft, { 0.91, 0.72, 0.29 }
  local function step(label, value, c)
    c = c or m
    GameTooltip:AddDoubleLine(FI.Tr(label), FI.Tr(value), c[1], c[2], c[3], 1, 1, 1)
  end
  if d.suffix then
    -- a suffix flip: that suffix's own prices
    step("This suffix's price (14-day)", FI.Coins(d.fair14 or d.base))
    if d.basis == "recent" then
      step("This suffix's last 3 days' price (falling: used instead)", FI.Coins(d.base), a)
    elseif d.basis == "prev" then
      step("This suffix's price yesterday (falling: used instead)", FI.Coins(d.base), a)
    end
  elseif d.basis == "recent" then
    step(d.kind == "Rare" and "Last 3 days' price (lower: used instead)" or "Last 3 days' price (falling: used instead)", FI.Coins(d.base), a)
  elseif d.basis == "day" then
    step(d.kind == "Rare" and "Last day's price (lower: used instead)" or "Last day's price (falling: used instead)", FI.Coins(d.base), a)
  elseif d.basis == "prev" then
    step(("Price at the scan %s (falling: used instead)"):format(FI.Ago(d.prevT)), FI.Coins(d.base), a)
  end
  if d.wall then step("Cheapest listing left once you've bought", FI.Coins(d.wall), a) end
  step(d.wall and "Relist at (just under it)" or "Relist at", FI.Coins(d.relist))
  step(("AH cut (%s)"):format(FI:CutText()), "-" .. FI.Coins(math.max(0, d.relist - d.worth)))
  step("Sell for (what you keep)", FI.Coins(d.worth))
end

-- A flip or rare find's hover: how fast it sells, how long the counted units take, how
-- much history backs the price, and why fewer than listed were counted
function D.SalesLines(d, capped)
  local m = C.soft
  local DL = FI.Deals
  if d.soldPerDay and d.soldPerDay > 0 then
    local days = d.units / d.soldPerDay
    local took = days < 1 and "under a day" or ("about %s day%s"):format((("%.1f"):format(days):gsub("%.0$", "")), days < 1.05 and "" or "s")
    GameTooltip:AddDoubleLine(FI.Tr("Sold a day (est.)"), FI.Tr(("%s: %s to sell %s"):format(D.PerDay(d.soldPerDay), took, d.units == 1 and "it" or "these")), m[1], m[2], m[3], 1, 1, 1)
  elseif d.noSales then
    GameTooltip:AddLine(FI.Tr("|cffff7366Sales not measured yet: how long it takes to sell isn't known, and every unit is counted. Scanning a few times a day measures it.|r"), 1, 1, 1, true)
  else
    GameTooltip:AddLine(FI.Tr("|cffff7366None seen selling in the last 7 days: only one is counted, and it may sit.|r"), 1, 1, 1, true)
  end
  if capped then
    GameTooltip:AddLine(FI.Tr(("|cffff7366Only %d of the %d listed are counted: more would take over %d days to sell.|r")
      :format(d.units, d.listed, DL.SELL_DAYS)), 1, 1, 1, true)
  end
  if d.histDays then
    GameTooltip:AddDoubleLine(FI.Tr("Price history"), FI.Tr(("%d day%s"):format(d.histDays, d.histDays == 1 and "" or "s")), m[1], m[2], m[3], 1, 1, 1)
  end
  if d.qtyKnown then
    local listed = d.totalListed
    if not listed then
      listed = 0
      for i = 2, #d.levels, 2 do listed = listed + d.levels[i] end
    end
    GameTooltip:AddDoubleLine(FI.Tr("Listed in total"), FI.Tr(FI.Number(listed)), m[1], m[2], m[3], 1, 1, 1)
  end
end

-- A row's risk flags in its hover: each one named, with why it fired
function D.RiskLines(risks)
  if not risks or not risks[1] then return end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(FI.Tr(#risks == 1 and "1 risk flag" or (#risks .. " risk flags")), 1, 0.82, 0)
  for _, r in ipairs(risks) do
    GameTooltip:AddLine(FI.Tr(("|cff%s%s:|r %s"):format(r.key == "odd" and "ff7366" or "e8b84a", r.label, r.why)), 1, 1, 1, true)
  end
end

-- The ! beside a row's name: amber when it has risk flags, red for an unusual price
function D.FlagMark(row, nameRight)
  local fs = W.Text(row, 13, AMBER, true)
  fs:SetPoint("RIGHT", row, "RIGHT", nameRight, 0)
  fs:SetText("!")
  fs:Hide()
  function fs:Set(risks)
    local on = risks and risks[1]
    self:SetShown(on and true or false)
    if on then
      local c = risks[1].key == "odd" and C.down or AMBER
      self:SetTextColor(c[1], c[2], c[3])
    end
  end
  return fs
end

-- "Hide flagged" under a table (Deals and Resets share the setting, kept between sessions)
function D:FlagToggle(tbl, footer)
  local t = W.Toggle(tbl, "Hide flagged", function(on)
    FI.settings.dealsHideFlagged = on or nil
    D:Refresh()
  end)
  t:SetPoint("BOTTOMRIGHT", -10, 3)
  t:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(FI.Tr("Hide flagged"), 1, 0.82, 0)
    GameTooltip:AddLine(FI.Tr("Leaves out every row with a risk flag (the ! after its name): unusual price, falling, volatile, low volume, thin history or an old scan."), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  t:SetScript("OnLeave", GameTooltip_Hide)
  footer:ClearAllPoints()
  footer:SetPoint("BOTTOMLEFT", 12, 8)
  footer:SetPoint("RIGHT", t, "LEFT", -12, 0)
  footer:SetJustifyH("LEFT")
  footer:SetWordWrap(false)
  return t
end
function D:HideFlagged() return FI.settings and FI.settings.dealsHideFlagged and true or false end

-- Hovering a column header says what the column means, then how to sort by it.
-- tips: column key -> text, or a function giving it (for numbers that can change)
function D:HeaderTips(headers, tips, state)
  for key, tip in pairs(tips) do
    local b = headers.buttons[key]
    if b then
      b:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(FI.Tr(self.col.label), 1, 0.82, 0)
        GameTooltip:AddLine(FI.Tr(type(tip) == "function" and tip() or tip), 1, 1, 1, true)
        GameTooltip:AddLine(FI.Tr(state.sort == key and "Click to reverse the order" or ("Click to sort by " .. self.col.label:lower())), C.soft[1], C.soft[2], C.soft[3])
        GameTooltip:Show()
      end)
    end
  end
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
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT - 14, 0)
  r.flag = D.FlagMark(r, NAME_RIGHT)
  r.cells = {}
  for _, col in ipairs(COLS) do
    if MONEY[col.key] then
      r.cells[col.key] = W.MoneyCell(r, col.r, MONEY[col.key])
    else
      local fs = W.Text(r, col.key == "kind" and 12 or W.SIZE.cell, C.text, col.key ~= "kind")
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end
  r:SetScript("OnEnter", function(self)
    local d = self.deal
    if not d then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(d.id)
    GameTooltip:AddLine(" ")
    local muted = FI.colors.soft
    GameTooltip:AddDoubleLine(FI.Tr("Buy at"), FI.Tr(FI.Coins(d.price)), muted[1], muted[2], muted[3], 1, 1, 1)
    if d.kind == "Rare" then
      GameTooltip:AddDoubleLine(FI.Tr("Usual price (60-day median)"), FI.Tr(FI.Coins(d.ref)), muted[1], muted[2], muted[3], 1, 1, 1)
      GameTooltip:AddDoubleLine(FI.Tr("Cheapest it typically goes for"), FI.Tr(FI.Coins(d.typicalLow)), muted[1], muted[2], muted[3], 1, 1, 1)
      GameTooltip:AddDoubleLine(FI.Tr("Under its usual price"), FI.Tr(("%d%%"):format(math.floor(d.under))), muted[1], muted[2], muted[3], C.up[1], C.up[2], C.up[3])
      GameTooltip:AddDoubleLine(FI.Tr("Seen on"), FI.Tr(("%d days (%s)"):format(d.days, d.confidence)), muted[1], muted[2], muted[3], 1, 1, 1)
      D.PriceSteps(d)
      if d.trendDown then GameTooltip:AddLine(FI.Tr("|cffff7366Trending down: its 14-day price is well under its 60-day one.|r")) end
    elseif d.kind == "Flip" then
      if not d.suffix then
        GameTooltip:AddDoubleLine(FI.Tr("Market value (14-day)"), FI.Tr(FI.Coins(d.fair14 or d.ref)), muted[1], muted[2], muted[3], 1, 1, 1)
      end
      if d.usual60 then
        GameTooltip:AddDoubleLine(FI.Tr("Usual price (60-day)"), FI.Tr(FI.Coins(d.usual60)), muted[1], muted[2], muted[3], 1, 1, 1)
      end
      D.PriceSteps(d)
    elseif d.kind == "Vendor" then
      GameTooltip:AddDoubleLine(FI.Tr("Vendors pay (no cut)"), FI.Tr(FI.Coins(d.worth)), muted[1], muted[2], muted[3], 1, 1, 1)
    else
      GameTooltip:AddDoubleLine(FI.Tr("Disenchants for (estimate)"), FI.Tr(FI.Coins(d.ref)), muted[1], muted[2], muted[3], 1, 1, 1)
      GameTooltip:AddDoubleLine(FI.Tr("After " .. FI:CutText() .. " AH cut on the mats"), FI.Tr(FI.Coins(d.worth)), muted[1], muted[2], muted[3], 1, 1, 1)
      -- each material: its chance and how many sell a day; the slowest sets the pace
      if d.mats and d.mats[1] then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(FI.Tr("Mats (chance)"), FI.Tr("Sold a day"), muted[1], muted[2], muted[3], muted[1], muted[2], muted[3])
        for _, m in ipairs(d.mats) do
          local name = FI:ItemName(m.id)
          local left = ("%s%s  %d%%"):format(name, m.converted and " (converted)" or "", math.floor(m.chance * 100 + 0.5))
          local right, c = perDay(m.sold), m.counts and FI.colors.text or muted
          if not m.sold then right = "Not known yet"; if m.counts then c = C.down end
          elseif m.id == d.slowest then right, c = right .. " (slowest)", C.down end
          GameTooltip:AddDoubleLine(FI.Tr(left), FI.Tr(right), 1, 1, 1, c[1], c[2], c[3])
        end
      end
      if d.pace then
        GameTooltip:AddDoubleLine(FI.Tr("Mats sold a day cover"), FI.Tr(("%s of these"):format(perDay(d.pace))), muted[1], muted[2], muted[3], 1, 1, 1)
      else
        GameTooltip:AddLine(FI.Tr("|cffff7366How fast the mats sell isn't known yet, so every unit is counted.|r"), 1, 1, 1, true)
      end
    end
    GameTooltip:AddDoubleLine(FI.Tr("Profit per item"), FI.Tr(("+%s (%d%%)"):format(FI.Coins(d.perItem), math.floor(d.margin))), muted[1], muted[2], muted[3], C.up[1], C.up[2], C.up[3])
    local capped = d.qtyKnown and d.listed and d.listed > d.units
    local allLabel = capped and ("Profit on the %d counted"):format(d.units) or ("Profit on all %s"):format(d.qtyKnown and d.units or "1+")
    GameTooltip:AddDoubleLine(FI.Tr(allLabel), FI.Tr("+" .. FI.Coins(d.profit)), muted[1], muted[2], muted[3], C.up[1], C.up[2], C.up[3])
    if d.kind == "Flip" or d.kind == "Rare" then D.SalesLines(d, capped) end
    if d.kind == "Disenchant" then
      -- disenchanting is luck: the range you'd land in 8 times out of 10
      if d.sdEach and d.qtyKnown and d.units >= 5 then
        local spread = 1.28 * d.sdEach * math.sqrt(d.units)
        local lo, hi = d.profit - spread, d.profit + spread
        local function signed(v) return (v >= 0 and "+" or "") .. FI.Coins(v) end
        local c = lo < 0 and FI.colors.down or FI.colors.up
        GameTooltip:AddDoubleLine(FI.Tr("Likely (8 times in 10)"), FI.Tr(signed(lo) .. " to " .. signed(hi)), muted[1], muted[2], muted[3], c[1], c[2], c[3])
      end
      if capped then
        GameTooltip:AddLine(FI.Tr(("|cffff7366Only %d of the %d listed are counted: mats from more would take over %d days to sell.|r")
          :format(d.units, d.listed, FI.Deals.DE_SELL_DAYS)), 1, 1, 1, true)
      end
      local n = FI.Disenchant:Samples(d.id)
      GameTooltip:AddLine(FI.Tr(n > 0 and ("|cff9e998fOdds: the disenchanting table plus %d of your own disenchants of this kind of gear.|r"):format(n)
        or "|cff9e998fOdds: the disenchanting table. Your own disenchants refine them.|r"), 1, 1, 1, true)
      GameTooltip:AddLine(FI.Tr(("|cff9e998fDisenchant deals need a %d%%+ margin and mats priced in the last day.|r")
        :format(FI.Deals.DE_MIN_MARGIN * 100)), 1, 1, 1, true)
    end
    if d.suffixName then
      GameTooltip:AddLine(FI.Tr(d.shareOf
        and ("|cff9e998fPriced by this suffix's own prices, not the other suffixes'. Sold a day is every suffix together: %d suffixes were listed lately, so this one is counted for 1/%d of those sales.|r"):format(d.shareOf, d.shareOf)
        or "|cff9e998fPriced by this suffix's own prices, not the other suffixes'. Sold a day is every suffix together.|r"), 1, 1, 1, true)
    end
    if d.kind == "Flip" or d.kind == "Rare" then
      local dep = FI.Auctions:DepositEach(d.id)
      if dep and dep > 0 then
        GameTooltip:AddDoubleLine(FI.Tr("Deposit to relist"), FI.Tr(FI.Coins(dep) .. " each (back when it sells, lost if it expires)"), muted[1], muted[2], muted[3], 1, 1, 1)
      end
    end
    if d.c7 then
      local c = FI.ChangeColor(d.c7)
      GameTooltip:AddDoubleLine(FI.Tr("Price, last 7 days"), FI.Tr(("%+.1f%%"):format(d.c7)), muted[1], muted[2], muted[3], c[1], c[2], c[3])
    end
    if d.volTrend then
      local v = d.volTrend
      local word = v >= 1.25 and "picking up" or v <= 0.8 and "slowing down" or "steady"
      local c = v >= 1.25 and C.up or v <= 0.8 and C.down or FI.colors.text
      GameTooltip:AddDoubleLine(FI.Tr("Sales, last 3 days"), FI.Tr(("%s (%+d%%)"):format(word, math.floor((v - 1) * 100 + 0.5))), muted[1], muted[2], muted[3], c[1], c[2], c[3])
    end
    D.RiskLines(d.risks)
    if d.risks and d.risks[1] then GameTooltip:AddLine(" ") end
    GameTooltip:AddLine(FI.Tr(("|cff9e998fSeen %s.|r"):format(FI.Ago(d.seen))))
    if not d.qtyKnown then GameTooltip:AddLine(FI.Tr("|cff9e998fFrom a guild scan: only the lowest price is known.|r")) end
    GameTooltip:AddLine(FI.Tr("|cff9e998fClick: open it on the AH. Ctrl-click: also set its quick buy cap to this price. Right-click: chart. Shift-click: link.|r"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local d = self.deal
    if not d then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(d.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      FI.UI:ShowItem(d.id)
    else
      if IsControlKeyDown() and FI.QuickBuy and d.price and d.price > 0 then
        if d.suffixName then
          -- a cap is for the item, every suffix: it would buy the cheapest one, not this
          FI:Print("No quick buy cap set: a cap covers every suffix of %s, and this deal is %s only.", d.name or FI:ItemLink(d.id) or "it", d.suffixName)
        else
          FI.QuickBuy:Caps()[d.id] = d.price
          FI:Print("Quick buy cap for %s set to %s: press /click AXTBuy.", FI:ItemLink(d.id) or d.name or tostring(d.id), FI.Money(d.price))
          FI:Fire("FI_QUICKBUY", "cap")
        end
      end
      if D:FindOnAH(d.id, true, d.price) and d.suffixName then
        -- the search shows every suffix: this deal is only the one
        FI:Print("The deal is on |cffffd100%s|r only: other suffixes are priced differently.", d.suffixName)
      end
    end
  end)
  return r
end

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function updateRow(r, i)
  local d = D.rows[i]
  r.deal = d
  r.icon:SetTexture(FI:ItemIcon(d.id))
  r.name:SetText(FI.Tr(d.name))
  r.name:SetTextColor(FI:ItemQualityColor(d.id))
  r.flag:Set(d.risks)
  -- rare finds: "RARE?" when only a few days back the usual price; orange when the
  -- whole item is trending down (cheap because the market is falling)
  r.cells.kind:SetText(FI.Tr(d.kind == "Rare" and ("Rare" .. (d.confidence == "Thin" and "?" or "")) or d.kind))
  -- the type is a plain label; only a rare find on a falling market is flagged
  setColor(r.cells.kind, (d.kind == "Rare" and d.trendDown) and C.down or C.soft)
  r.cells.price:SetMoney(d.price)
  setColor(r.cells.price, C.text)
  r.cells.worth:SetMoney(d.worth)
  setColor(r.cells.worth, C.soft)
  -- one green per row (the total): the eye goes straight to it
  r.cells.perItem:SetMoney(d.perItem, true)
  setColor(r.cells.perItem, C.text)
  -- its price over 7 days: a flip on a falling price is flagged in orange
  if d.c7 then
    r.cells.trend:SetText(FI.Tr(("%s%d%%"):format(d.c7 >= 0 and "+" or "", math.floor(d.c7 + (d.c7 >= 0 and 0.5 or -0.5)))))
    setColor(r.cells.trend, (d.kind == "Flip" and d.c7 <= D.FALLING) and C.down or FI.ChangeColor(d.c7))
  else
    r.cells.trend:SetText("-")
    setColor(r.cells.trend, C.muted)
  end
  -- capped by how fast it sells (disenchant: its mats): counted / listed, in orange
  if d.qtyKnown and d.listed and d.listed > d.units then
    r.cells.units:SetText(FI.Tr(FI.Number(d.units) .. "/" .. FI.Number(d.listed)))
    setColor(r.cells.units, C.down)
  else
    r.cells.units:SetText(FI.Tr(d.qtyKnown and FI.Number(d.units) or "1+"))
    setColor(r.cells.units, C.text)
  end
  r.cells.profit:SetMoney(d.profit, true)
  setColor(r.cells.profit, C.up)
  r.cells.sold:SetText(FI.Tr(d.soldPerDay and perDay(d.soldPerDay) or "-"))
  -- sales picking up (green) or drying up (red), last 3 days against the week before
  local v = d.volTrend
  setColor(r.cells.sold, not v and C.text or v >= 1.25 and C.up or v <= 0.8 and C.down or C.text)
end

function D:Build(parent)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab
  self.rows = {}

  -- Deals | Resets (UI/Resets.lua): the deals live in their own frame
  local views = W.Choice(tab, { "Deals", "Resets" }, "seg", function(v) D.view = v; D:Refresh() end, 26)
  views:SetPoint("TOPLEFT", 16, -16)
  views:Select(self.view)
  self.viewChoice = views
  local outer = tab
  tab = CreateFrame("Frame", nil, outer)
  tab:SetAllPoints()
  self.dealsFrame = tab

  local kinds = W.Dropdown(tab, { { "All deals", "All" }, "Rare", "Flip", "Vendor", "Disenchant" }, function(v) D.kind = v; D:Refresh() end, 120, "Type")
  self.kindChoice = kinds
  kinds:SetPoint("LEFT", views, "RIGHT", 20, 0)
  kinds:Select(self.kind)

  local search = W.EditBox(tab, 160, "Search deals")
  search:SetPoint("TOPRIGHT", -16, -16)
  -- how many must sell a day (est.): thin items are hard to judge and to sell again
  local sold = W.Dropdown(tab, { "Any", "1+", "5+", "20+", "50+" }, function(v) D.minSold = v; D:Refresh() end, 64, "Volume")
  sold:SetPoint("RIGHT", search, "LEFT", -12, 0)
  sold:Select(self.minSold)

  local disc = W.Dropdown(tab, { "5%", "10%", "20%", "50%" }, function(v) D.margin = v; D:Refresh() end, 70, "Min margin")
  disc:SetPoint("LEFT", kinds, "RIGHT", 16, 0)
  disc:Select(self.margin)

  -- Category (herbs, cooking, cloth, gear...): lists only the categories the deals on
  -- screen are in (D:SetCategories), and is kept between sessions
  local cat = W.Dropdown(tab, { "All" }, function(v)
    FI.settings.dealCategory = (v ~= "All") and v or nil
    D:Refresh()
  end, 140, "Category")
  cat:SetPoint("LEFT", disc, "RIGHT", 16, 0)
  self.catChoice = cat
  search:HookScript("OnTextChanged", function(self)
    D.search = self:GetText():lower()
    FI:Debounce("dealsearch", 0.2, function() D:Refresh() end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)

  local tbl = W.Box(tab, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do
    cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "kind" and 1 or -1 }
  end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() D:Refresh() end)
  self:HeaderTips(self.headers, TIPS, self.sortState)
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
  self.flagToggle = self:FlagToggle(tbl, self.footer)

  self:BuildResets(outer)
  outer.Refresh = function() D:Refresh() end
  return outer
end

-- The Category filter's pick: a FI.Deals:Category key, or "All"
function D:Category()
  return FI.settings and FI.settings.dealCategory or "All"
end

-- The Category dropdown's options: "All", then each category the deals passing the
-- other filters are in, with how many. The one picked stays listed even when none of
-- the deals are in it (a new scan, a tighter margin), so you can see it and pick another.
function D:SetCategories(counts, picked)
  local DL = FI.Deals
  local keys = {}
  for k in pairs(counts) do keys[#keys + 1] = k end
  if picked ~= "All" and not counts[picked] then keys[#keys + 1] = picked end
  table.sort(keys, function(a, b) return DL:CategoryOrder(a) < DL:CategoryOrder(b) end)
  local entries, sig = { "All" }, {}
  for _, k in ipairs(keys) do
    local n = counts[k]
    entries[#entries + 1] = { n and ("%s (%d)"):format(DL:CategoryName(k), n) or DL:CategoryName(k), k }
    sig[#sig + 1] = k .. "=" .. (n or 0)
  end
  sig = table.concat(sig, ",")
  local dd = self.catChoice
  if sig ~= self.catSig then
    if dd.picking then
      -- the game's menu is still handling the pick: rebuild it once that's done
      FI:Debounce("dealCats", 0, function() D:Refresh() end)
    else
      self.catSig = sig
      dd:SetEntries(entries)
    end
  end
  dd:Select(picked)
end

function D:Refresh()
  if not self.frame then return end
  local resets = self.view == "Resets"
  self.viewChoice:Select(self.view)
  self.dealsFrame:SetShown(not resets)
  self.resetsFrame:SetShown(resets)
  if resets then return self:RefreshResets() end
  if self.kindChoice then self.kindChoice:Select(self.kind) end
  local cat = self:Category()
  -- Deals are found once per scan (in the background); here we only filter them
  local raw = FI.Deals:Latest()
  if not raw then
    self.rows = {}
    self.list:SetCount(0)
    self:SetCategories({}, cat)
    local realm = FI:Realm()
    if realm.lastScan and realm.lastScan > 0 and time() - realm.lastScan <= FI.Deals.maxAge then
      -- a search is already queued right after each scan; only start one if not
      if not FI.Deals:Running() and not FI:Pending("deals") then FI.Deals:Run() end
      self.empty:SetText(FI.Tr("Finding deals in the latest scan..."))
    else
      self.empty:SetText(FI.Tr("Deals come from the latest scan, and listings change fast.\nOpen the Auction House and run a full scan to find deals."))
    end
    self.empty:Show()
    self.footer:SetText("")
    return
  end
  -- names the game hadn't loaded when the deals were found
  for _, d in ipairs(raw) do
    if d.loading then
      d.name, d.loading = FI:ItemName(d.id)
      if d.suffixName then d.name = d.suffixName end
    end
  end
  local all = FI.Deals:Filter(raw, MARGINS[self.margin] or 0.05)
  local rows, total = {}, 0
  -- the category is the last filter: the others decide which categories are offered
  -- (and how many deals each has), so every one offered shows something
  local counts, passed = {}, 0
  local hideFlagged = self:HideFlagged()
  self.flagToggle:SetOn(hideFlagged)
  for _, d in ipairs(all) do
    local ok = self.kind == "All" or d.kind == self.kind
    if ok and hideFlagged then ok = not (d.risks and d.risks[1]) end
    local floor = MIN_SOLD[self.minSold] or 0
    if ok and floor > 0 then ok = d.soldPerDay and d.soldPerDay >= floor end
    if ok and self.search ~= "" then ok = d.name:lower():find(self.search, 1, true) ~= nil end
    if ok then
      passed = passed + 1
      counts[d.cat] = (counts[d.cat] or 0) + 1
      -- (a disenchant deal is in its gear's category, Armor or Weapon: see FI.Deals:Category)
      ok = cat == "All" or d.cat == cat
    end
    if ok then
      rows[#rows + 1] = d
      total = total + d.profit
    end
  end
  self:SetCategories(counts, cat)
  local st = self.sortState
  W.SortRows(rows, st.sort, st.dir, SORT_GET[st.sort])
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.kind .. self.margin .. self.minSold .. cat .. self.search .. st.sort .. st.dir .. tostring(hideFlagged)
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  local realm = FI:Realm()
  if not realm.lastScan or realm.lastScan == 0 or time() - realm.lastScan > FI.Deals.maxAge then
    self.empty:SetText(FI.Tr("Deals come from the latest scan, and listings change fast.\nOpen the Auction House and run a full scan to find deals."))
    self.empty:Show()
  elseif #rows == 0 then
    local msg
    if #all == 0 then
      msg = "No deals in the latest scan. Try a lower margin, or check back after the next scan."
    elseif cat ~= "All" and passed > 0 then
      -- the category alone is hiding them: say so, and how many
      msg = ("No %s deals right now. The Category filter is hiding the other %d deal%s: set it to All to see them.")
        :format(FI.Deals:CategoryName(cat), passed, passed == 1 and "" or "s")
    elseif cat ~= "All" then
      msg = ("No deals match these filters (Category is set to %s)."):format(FI.Deals:CategoryName(cat))
    else
      msg = "No deals match these filters."
    end
    self.empty:SetText(FI.Tr(msg))
    self.empty:Show()
  else
    self.empty:Hide()
  end
  self.footer:SetText(FI.Tr(("%d deal%s  ·  |cff66c761+%s|r on the units counted  ·  after the %s AH cut  ·  scanned %s  ·  hover a header or a row for the math")
    :format(#rows, #rows == 1 and "" or "s", FI.Coins(total), FI:CutText(), FI.Ago(realm.lastScan))))
end

FI:On("FI_DEALS_READY", function() if D.frame and D.frame:IsVisible() then D:Refresh() end end)
FI:On("FI_ITEM_LOADED", function()
  FI:Debounce("dealNames", 0.5, function()
    if D.frame and D.frame:IsVisible() then D:Refresh() end
  end)
end)
