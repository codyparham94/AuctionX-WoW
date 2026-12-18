-- AuctionX: the Disenchanting page (sidebar: Buy & Sell > Disenchanting). Cheap gear on
-- the auction house whose expected disenchant value is more than its price, best
-- expected profit first (the maths is in DEShop.lua). Click: find it on the AH.
-- Right-click: its chart (buy from the price ladder there). AuctionX's own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.DisenchantingTab
local T = { quality = "Greens", margin = "10%", search = "", sortState = { sort = "profit", dir = -1 } }
FI.DisenchantingTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 30
-- right edges of the columns (money columns get the most room)
local COLS = {
  { key = "level", label = "Lvl", r = -664 },
  { key = "price", label = "Buy at", r = -566 },
  { key = "worth", label = "DE Value", r = -470 },
  { key = "perItem", label = "Profit Each", r = -378 },
  { key = "win", label = "Win", r = -318 },
  { key = "margin", label = "Margin", r = -250 },
  { key = "units", label = "Units", r = -190 },
  { key = "profit", label = "Total Profit", r = -88 },
  { key = "pace", label = "Mats/Day", r = -16 },
}
local NAME_RIGHT = -700
local MONEY = { price = W.MoneyColumn(), worth = W.MoneyColumn(), perItem = W.MoneyColumn(), profit = W.MoneyColumn() }
T.QUALITIES = { Greens = { [2] = true }, ["Greens + Blues"] = { [2] = true, [3] = true }, All = { [2] = true, [3] = true, [4] = true } }
T.MARGINS = { Any = 0, ["10%"] = 0.10, ["25%"] = 0.25, ["50%"] = 0.50 }

-- "0.4", "3.5", "12": small amounts keep a decimal
local function perDay(n)
  if n and n < 10 then return (("%.1f"):format(n):gsub("%.0$", "")) end
  return FI.Number(n)
end

local function pct(x) return ("%d%%"):format(math.floor(x * 100 + 0.5)) end

local function showTip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:SetItemByID(d.id)
  GameTooltip:AddLine(" ")
  local m = C.soft
  local function line(l, r, c)
    c = c or { 1, 1, 1 }
    GameTooltip:AddDoubleLine(l, r, m[1], m[2], m[3], c[1], c[2], c[3])
  end
  line("Buy at (cheapest)", FI.Coins(d.price))
  line("Disenchants for (estimate)", FI.Coins(d.value))
  line("After " .. FI:CutText() .. " AH cut on the mats", FI.Coins(d.worth))
  line("Profit per item (average)", ("+%s (%d%%)"):format(FI.Coins(d.perItem), math.floor(d.margin)), C.up)
  line(("Profit on all %s"):format(d.qtyKnown and d.units or "1+"), "+" .. FI.Coins(d.profit), C.up)
  line("One disenchant beats the price", pct(d.win), d.win >= 0.5 and C.up or C.down)
  -- each result: chance, amount, what one sells for
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Result (chance x amount)", "Each", m[1], m[2], m[3], m[1], m[2], m[3])
  for _, p in ipairs(d.parts) do
    local name = FI:ItemName(p.id)
    local left = ("%s  %s x %s"):format(name, pct(p.chance), (("%.1f"):format(p.qty):gsub("%.0$", "")))
    local right
    if not p.price then
      right = "|cffff7366no price|r"
    else
      right = FI.Coins(p.price)
      if p.tsm then right = right .. " (TSM)"
      elseif p.converted then right = right .. " (as " .. FI:ItemName(p.sellAs) .. ")" end
    end
    GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
  end
  if d.pace then
    line("Mats sold a day cover", ("%s of these"):format(perDay(d.pace)))
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Required level", tostring(d.level) .. (d.ilvl and ("  (item level " .. d.ilvl .. ")") or ""), m[1], m[2], m[3], 1, 1, 1)
  if d.blocked then
    GameTooltip:AddLine("|cffff7366A disenchant of gear this level failed for low Enchanting skill.|r", 1, 1, 1, true)
  end
  if d.oldest and time() - d.oldest > 24 * 3600 then
    GameTooltip:AddLine(("|cffff9933Material prices from %s: scan again for fresher ones.|r"):format(FI.Ago(d.oldest)), 1, 1, 1, true)
  end
  local n = FI.Disenchant:Samples(d.id)
  GameTooltip:AddLine(n > 0 and ("|cff9e998fOdds: the disenchanting table plus %d of your own disenchants of this kind of gear.|r"):format(n)
    or "|cff9e998fOdds: the disenchanting table. Your own disenchants refine them.|r", 1, 1, 1, true)
  if not d.qtyKnown then GameTooltip:AddLine("|cff9e998fFrom a guild scan: only the lowest price is known.|r") end
  GameTooltip:AddLine("|cff9e998fClick: find it on the AH. Right-click: chart (buy there). Shift-click: link.|r")
  GameTooltip:Show()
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
      FI.UI:ShowItem(d.id)
    else
      FI.DealsTab:FindOnAH(d.id)
    end
  end)
  return r
end

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function updateRow(r, i)
  local d = T.rows[i]
  r.row = d
  r.icon:SetTexture(FI:ItemIcon(d.id))
  r.name:SetText(d.name)
  r.name:SetTextColor(FI:ItemQualityColor(d.id))
  r.cells.level:SetText(tostring(d.level))
  setColor(r.cells.level, d.blocked and C.down or C.soft)
  r.cells.price:SetMoney(d.price)
  setColor(r.cells.price, C.text)
  r.cells.worth:SetMoney(d.worth)
  setColor(r.cells.worth, C.soft)
  r.cells.perItem:SetMoney(d.perItem, true)
  setColor(r.cells.perItem, C.text)
  r.cells.win:SetText(pct(d.win))
  setColor(r.cells.win, d.win >= 0.5 and C.up or d.win >= 0.2 and C.text or C.down)
  r.cells.margin:SetText(("%d%%"):format(math.floor(d.margin + 0.5)))
  setColor(r.cells.margin, C.text)
  r.cells.units:SetText(d.qtyKnown and FI.Number(d.units) or "1+")
  -- more listed than the mats' market takes in 2 days: orange
  setColor(r.cells.units, (d.pace and d.units > d.pace * 2) and C.down or C.text)
  r.cells.profit:SetMoney(d.profit, true)
  setColor(r.cells.profit, C.up)
  r.cells.pace:SetText(d.pace and perDay(d.pace) or "-")
  setColor(r.cells.pace, C.text)
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.rows = {}

  local quality = W.Dropdown(f, { "Greens", "Greens + Blues", "All" }, function(v)
    T.quality = v
    FI.settings.deQuality = v
    T:Refresh()
  end, 130, "Quality")
  quality:SetPoint("TOPLEFT", 16, -16)
  self.qualityChoice = quality

  local margin = W.Dropdown(f, { "Any", "10%", "25%", "50%" }, function(v)
    T.margin = v
    FI.settings.deMargin = v
    T:Refresh()
  end, 70, "Min margin")
  margin:SetPoint("LEFT", quality, "RIGHT", 16, 0)
  self.marginChoice = margin

  self.skillText = W.Text(f, 12, C.soft)
  self.skillText:SetPoint("LEFT", margin, "RIGHT", 18, 0)

  local search = W.EditBox(f, 160, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("desearch", 0.2, function() T:Refresh() end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)
  self.skillText:SetPoint("RIGHT", search, "LEFT", -12, 0)
  self.skillText:SetJustifyH("LEFT")
  self.skillText:SetWordWrap(false)

  local tbl = W.Box(f, C.panel, C.border)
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
  self.empty:SetWidth(560)
  self.empty:SetWordWrap(true)

  self.footer = W.Text(tbl, 10, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 12, 8)
  self.footer:SetPoint("RIGHT", -12, 0)

  f:SetScript("OnShow", function() T:Refresh() end)
  f.Refresh = function() T:Refresh() end
  return f
end

-- The finder's rows for the latest scan (found again after a scan, a market change,
-- or something learned about disenchanting; at most once a minute otherwise)
function T:Data()
  local realm = FI:Realm()
  local key = tostring(realm.lastScan) .. "|" .. tostring(FI.market) .. "|" .. tostring(self.learned or 0)
  local now = time()
  if not self.cache or self.cache.key ~= key or now - self.cache.at > 60 then
    local rows, pending, pendingIDs = FI.DEShop:Find(now)
    self.cache = { key = key, at = now, rows = rows, pending = pending, pendingIDs = pendingIDs }
  end
  return self.cache.rows, self.cache.pending
end

function T:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  self.quality = FI.settings.deQuality or self.quality
  self.margin = FI.settings.deMargin or self.margin
  if not T.QUALITIES[self.quality] then self.quality = "Greens" end
  if not T.MARGINS[self.margin] then self.margin = "10%" end
  self.qualityChoice:Select(self.quality)
  self.marginChoice:Select(self.margin)

  local skill = FI.DEShop.EnchantingSkill()
  self.skillText:SetText(skill and ("Your Enchanting: |cffffffff%d|r  ·  on WoW Forever any skill can disenchant anything"):format(skill)
    or "|cffff7366You don't have Enchanting: a character with it does the disenchanting.|r")

  local all, pending = self:Data()
  local waiting = self.cache.pendingIDs or {}
  for _, d in ipairs(all) do
    if d.loading then d.name, d.loading = FI:ItemName(d.id) end
    if d.loading then waiting[d.id] = true end
  end
  local q = T.QUALITIES[self.quality]
  local minMargin = T.MARGINS[self.margin] * 100
  local rows, total = {}, 0
  for _, d in ipairs(all) do
    local ok = q[d.quality] and d.margin >= minMargin
    if ok and self.search ~= "" then ok = (d.name or ""):lower():find(self.search, 1, true) ~= nil end
    if ok then
      rows[#rows + 1] = d
      total = total + d.profit
    end
  end
  local st = self.sortState
  W.SortRows(rows, st.sort, st.dir)
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.quality .. self.margin .. self.search .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  local realm = FI:Realm()
  if not realm.lastScan or realm.lastScan == 0 then
    self.empty:SetText("Open the Auction House and run a full scan: this page lists gear from the latest scan\nthat disenchants for more than it costs.")
    self.empty:Show()
  elseif #rows == 0 then
    self.empty:SetText(#all > 0 and "Nothing matches these filters. Try another quality or a lower margin."
      or "No gear in the latest scan is listed under its disenchant value. Check back after the next scan.")
    self.empty:Show()
  else
    self.empty:Hide()
  end
  local parts = {
    ("%d item%s"):format(#rows, #rows == 1 and "" or "s"),
    ("|cff66c761+%s|r expected if you bought every unit"):format(FI.Coins(total)),
    "after the " .. FI:CutText() .. " AH cut on the mats",
    "Win = chance one disenchant beats the price",
    "scanned " .. FI.Ago(realm.lastScan),
  }
  if pending > 0 then parts[#parts + 1] = ("loading %d items..."):format(pending) end
  self.footer:SetText(table.concat(parts, "  ·  "))
end

local function later()
  T.cache = nil
  FI:Debounce("disenchanting", 1, function() T:Refresh() end)
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("FI_MARKET_CHANGED", later)
FI:On("SKILL_LINES_CHANGED", function() if T.frame and T.frame:IsShown() then later() end end)
FI:On("FI_DISENCHANT_LEARNED", function() T.learned = (T.learned or 0) + 1; later() end)
-- Only an item this page is waiting for, and only once it loaded: an item the game can't
-- load answers every request with success = false, and refreshing on that asked again,
-- which looped (the page redrew and re-sorted every second, 3.22.1).
FI:On("GET_ITEM_INFO_RECEIVED", function(_, id, success)
  local waiting = T.cache and T.cache.pendingIDs
  if success == false or not (waiting and waiting[id]) then return end
  waiting[id] = nil
  if T.frame and T.frame:IsShown() then later() end
end)
