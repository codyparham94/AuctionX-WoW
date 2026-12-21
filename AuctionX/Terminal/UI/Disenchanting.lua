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
  if d.vendor and d.vendor > 0 then
    line("A vendor pays", FI.Coins(d.vendor), d.vendor >= d.worth and C.up or nil)
  end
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
      FI:FindOnAH(d.id)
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
    T:Refresh(true)
  end, 130, "Quality")
  quality:SetPoint("TOPLEFT", 16, -16)
  self.qualityChoice = quality

  local margin = W.Dropdown(f, { "Any", "10%", "25%", "50%" }, function(v)
    T.margin = v
    FI.settings.deMargin = v
    T:Refresh(true)
  end, 70, "Min margin")
  margin:SetPoint("LEFT", quality, "RIGHT", 16, 0)
  self.marginChoice = margin

  self.skillText = W.Text(f, 12, C.soft)
  self.skillText:SetPoint("LEFT", margin, "RIGHT", 18, 0)

  local search = W.EditBox(f, 160, "Search")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(b)
    T.search = b:GetText():lower()
    FI:Debounce("desearch", 0.2, function() T:Refresh(true) end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)
  local refresh = W.Button(f, "Refresh", 90, 24)
  refresh:SetPoint("RIGHT", search, "LEFT", -12, 0)
  refresh:SetScript("OnClick", function() T:CheckLive() end)
  refresh:HookScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Check what's still listed")
    GameTooltip:AddLine(("One search at the Auction House for the top %d rows."):format(T.LIVE_MAX), 0.76, 0.79, 0.83, true)
    GameTooltip:Show()
  end)
  refresh:HookScript("OnLeave", GameTooltip_Hide)
  self.refreshButton = refresh
  self.skillText:SetPoint("RIGHT", refresh, "LEFT", -12, 0)
  self.skillText:SetJustifyH("LEFT")
  self.skillText:SetWordWrap(false)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = -1 } end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() T:Refresh(true) end)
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

  f:SetScript("OnShow", function() T:Refresh(true, true) end)
  f.Refresh = function() T:Refresh() end
  return f
end

-- Items whose info never came in: not waited for again (each one a server request)
T.gaveUp = {}

-- The finder's rows for the latest scan. Found again only after a scan, new data, a
-- market change or something learned about disenchanting, and when the page opens
-- (or you change a filter) a minute after the last search, for prices the chart's live
-- listings brought in. Never from items loading: those are added one by one (AddLoaded).
function T:Data(reopen)
  local realm = FI:Realm()
  local key = tostring(realm.lastScan) .. "|" .. tostring(FI.market) .. "|" .. tostring(self.learned or 0)
  local now = time()
  local c = self.cache
  if not c or c.key ~= key or (reopen and now - c.at > 60) then
    local rows, pending, pendingIDs = FI.DEShop:Find(now, self.gaveUp)
    c = { key = key, at = now, rows = rows, pending = pending, pendingIDs = pendingIDs, loaded = {} }
    self.cache = c
    self:ApplySeen()
  end
  return c
end

-- Items that finished loading since the last redraw: each one is valued once and added
-- to the list. One that still doesn't load is given up on (no new request, no redraw).
function T:AddLoaded()
  local c = self.cache
  if not (c and next(c.loaded)) then return end
  local ctx = FI.DEShop:Context()
  for id in pairs(c.loaded) do
    local row, known = FI.DEShop:Row(id, ctx)
    local seen = row and self:Seen(id)
    if seen then FI.DEShop.ApplyLive(row, seen.min, seen.qty, ctx.cut) end
    if row and not row.gone then c.rows[#c.rows + 1] = row end
    if not known then self.gaveUp[id] = true end
  end
  c.loaded = {}
end

-- While the cursor is over the list, nothing moves under it: a redraw that wasn't
-- asked for (a scan finishing, an item loading) waits until the cursor leaves.
local function whenFree()
  if not T.deferred then return end
  if not (T.frame and T.frame:IsShown()) then
    T.deferred = false -- the page redraws when it opens again
    return
  end
  if T.list and T.list:IsMouseOver() then
    C_Timer.After(0.5, whenFree)
    return
  end
  T.deferred = false
  T:Refresh()
end

-- force: asked for (the page opening, a filter, a sort, a search), so it runs even
-- with the cursor over the list. reopen: the page opening.
function T:Refresh(force, reopen)
  if not (self.frame and self.frame:IsShown()) then return end
  if not force and self.list and self.list:IsMouseOver() then
    if not self.deferred then
      self.deferred = true
      C_Timer.After(0.5, whenFree)
    end
    return
  end
  self.deferred = false
  self.quality = FI.settings.deQuality or self.quality
  self.margin = FI.settings.deMargin or self.margin
  if not T.QUALITIES[self.quality] then self.quality = "Greens" end
  if not T.MARGINS[self.margin] then self.margin = "10%" end
  self.qualityChoice:Select(self.quality)
  self.marginChoice:Select(self.margin)

  local skill = FI.DEShop.EnchantingSkill()
  self.skillText:SetText(skill and ("Your Enchanting: |cffffffff%d|r  ·  on WoW Forever any skill can disenchant anything"):format(skill)
    or "|cffff7366You don't have Enchanting: a character with it does the disenchanting.|r")

  local c = self:Data(reopen or force)
  self:AddLoaded()
  local all, pending = c.rows, c.pending
  -- names still loading: looked up again (FI:ItemName asks the game once per item and
  -- FI_ITEM_LOADED redraws when it answers)
  self.nameWait = {}
  for _, d in ipairs(all) do
    if d.loading then d.name, d.loading = FI:ItemName(d.id) end
    if d.loading then self.nameWait[d.id] = true end
  end
  local q = T.QUALITIES[self.quality]
  local minMargin = T.MARGINS[self.margin]
  local rows, total = {}, 0
  for _, d in ipairs(all) do
    local ok = q[d.quality] and d.margin >= minMargin * 100
    if ok and self.search ~= "" then ok = (d.name or ""):lower():find(self.search, 1, true) ~= nil end
    if ok then
      -- units and profit only on the listings that still clear the margin you picked
      if d.levels then d.units, d.profit = FI.DEShop.Units(d.levels, d.worth, minMargin) end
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
  if self.liveAt then parts[#parts + 1] = "refreshed " .. FI.Ago(self.liveAt) end
  if pending > 0 then parts[#parts + 1] = ("loading %d items..."):format(pending) end
  self.footer:SetText(table.concat(parts, "  ·  "))
end

-- ---------------------------------------------------------------------------
-- Refresh: what's still listed. One click sends ONE browse search for the top LIVE_MAX
-- rows' items (C_AuctionHouse.SearchForItemKeys); its answer gives each item's cheapest
-- price and how many are up. Bought-out rows drop, the rest are worked out again at the
-- live price. What it saw is kept for this scan (T.seen), so the list doesn't bring
-- back sold items when it's found again. Away from the AH it only reads the data again.
-- ---------------------------------------------------------------------------
T.LIVE_MAX = 100
T.LIVE_WAIT = 10 -- seconds to wait for the answer
T.seen = {}

-- What Refresh saw of an item, for the latest scan only
function T:Seen(id)
  local s = self.seen[id]
  if s and s.scan == FI:Realm().lastScan and s.market == FI.market then return s end
end

-- Puts what Refresh saw on a fresh search's rows
function T:ApplySeen()
  local c = self.cache
  if not (c and next(self.seen)) then return end
  local cut, keep = FI:CutRate(), {}
  for _, row in ipairs(c.rows) do
    local s = self:Seen(row.id)
    if not s or FI.DEShop.ApplyLive(row, s.min, s.qty, cut) then keep[#keep + 1] = row end
  end
  c.rows = keep
end

local function CA() return _G.C_AuctionHouse end

local function liveDone()
  T.live = nil
  if T.refreshButton then T.refreshButton:SetLabel("Refresh"); T.refreshButton:Enable() end
end

function T:CheckLive()
  if self.live then return false end
  local ca = CA()
  if not (FI.ahOpen and ca and ca.SearchForItemKeys and ca.MakeItemKey) then
    self.cache = nil
    self:Refresh(true)
    FI:Print("Open the Auction House to check what's still listed.")
    return false
  end
  if ca.IsThrottledMessageSystemReady then
    local ok, ready = pcall(ca.IsThrottledMessageSystemReady)
    if ok and not ready then
      FI:Print("The Auction House is busy. Try again in a moment.")
      return false
    end
  end
  local keys, ids = {}, {}
  for i = 1, math.min(#(self.rows or {}), self.LIVE_MAX) do
    local id = self.rows[i].id
    local ok, key = pcall(ca.MakeItemKey, id)
    if ok and key and not ids[id] then
      keys[#keys + 1] = key
      ids[id] = true
    end
  end
  if #keys == 0 then return false end
  local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
  local sorts = { { sortOrder = E and E.Price or 0, reverseSort = false } }
  if not pcall(ca.SearchForItemKeys, keys, sorts) then
    FI:Print("The Auction House didn't take the search. Try again in a moment.")
    return false
  end
  local at = GetTime()
  self.live = { ids = ids, n = #keys, at = at }
  if self.refreshButton then self.refreshButton:SetLabel("Checking..."); self.refreshButton:Disable() end
  C_Timer.After(self.LIVE_WAIT, function()
    if T.live and T.live.at == at then
      liveDone()
      FI:Print("No answer from the Auction House. Try Refresh again.")
    end
  end)
  return true
end

-- The browse answer: { [itemID] = { min, qty } }, and whether it's complete
---@return table<integer, {min: number, qty: integer}> found
---@return boolean full
function T.ReadBrowse()
  local ca, found = CA(), {}
  local ok, results = pcall(ca.GetBrowseResults)
  for _, r in ipairs(ok and results or {}) do
    local id = r.itemKey and r.itemKey.itemID
    if id and r.minPrice and r.minPrice > 0 then
      local f = found[id]
      if not f then
        found[id] = { min = r.minPrice, qty = r.totalQuantity or 1 }
      else -- (one item in more than one result: cheapest price, every unit)
        f.min, f.qty = math.min(f.min, r.minPrice), f.qty + (r.totalQuantity or 1)
      end
    end
  end
  local full = true
  if ca.HasFullBrowseResults then
    local okF, f = pcall(ca.HasFullBrowseResults)
    full = not okF or f ~= false
  end
  return found, full
end

-- Applies an answer to the asked-for rows. An item missing from a complete answer is
-- gone, but only when the answer has any of the asked-for items (an empty one may be the client not
-- matching these searches, so nothing is dropped on it).
---@return integer listed
---@return integer gone
function T:TakeLive(ids, found, full)
  local any = false -- (counted on the asked-for items: a search of your own could answer first)
  for id in pairs(ids) do
    if found[id] then any = true; break end
  end
  local realm, cut, now = FI:Realm(), FI:CutRate(), time()
  local listed, gone = 0, 0
  for id in pairs(ids) do
    local f = found[id]
    if f then
      self.seen[id] = { min = f.min, qty = f.qty, scan = realm.lastScan, market = FI.market, t = now }
    elseif any and full then
      self.seen[id] = { min = nil, qty = 0, scan = realm.lastScan, market = FI.market, t = now }
    end
  end
  local c = self.cache
  if c then
    local keep = {}
    for _, row in ipairs(c.rows) do
      local s = ids[row.id] and self:Seen(row.id)
      local ok = true
      if s then
        ok = FI.DEShop.ApplyLive(row, s.min, s.qty, cut)
        if ok then listed = listed + 1 else gone = gone + 1 end
      end
      if ok then keep[#keep + 1] = row end
    end
    c.rows = keep
  end
  self.liveAt = now
  return listed, gone
end

FI:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
  local live = T.live
  if not live then return end
  local found, full = T.ReadBrowse()
  liveDone()
  local listed, gone = T:TakeLive(live.ids, found, full)
  FI:Print("Disenchanting: %d still pay, %d gone or no longer worth it.", listed, gone)
  if T.frame and T.frame:IsShown() then T:Refresh(true) end
end)
FI:On("FI_AH_CLOSED", function()
  if T.live then liveDone() end
end)

local function later()
  T.cache = nil
  FI:Debounce("disenchanting", 1, function() T:Refresh() end)
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("FI_MARKET_CHANGED", later)
FI:On("SKILL_LINES_CHANGED", function()
  if T.frame and T.frame:IsShown() then FI:Debounce("disenchanting", 1, function() T:Refresh() end) end
end)
FI:On("FI_DISENCHANT_LEARNED", function() T.learned = (T.learned or 0) + 1; later() end)
-- An item the page was waiting for came in: it's valued on its own and added at the next
-- redraw, never by searching everything again. (3.22.1 searched everything again, which
-- asked the game about every unloaded item once more, whose answers searched again:
-- the page kept redrawing and re-sorting, and rows moved under the cursor.) Each item
-- is waited for once; one that fails to load is given up on.
FI:On("GET_ITEM_INFO_RECEIVED", function(_, id, success)
  local c = T.cache
  if not (c and c.pendingIDs and c.pendingIDs[id]) then return end
  c.pendingIDs[id] = nil
  c.pending = math.max(0, (c.pending or 1) - 1)
  if success == false then
    T.gaveUp[id] = true
    return
  end
  c.loaded = c.loaded or {}
  c.loaded[id] = true
  if T.frame and T.frame:IsShown() then FI:Debounce("deloaded", 2, function() T:Refresh() end) end
end)
-- a name the list shows as loading came in: redraw (no new search)
FI:On("FI_ITEM_LOADED", function(_, id)
  if not (T.nameWait and T.nameWait[id]) then return end
  T.nameWait[id] = nil
  if T.frame and T.frame:IsShown() then FI:Debounce("denames", 1, function() T:Refresh() end) end
end)
