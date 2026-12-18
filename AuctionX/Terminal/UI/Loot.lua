-- Modified for AuctionX on 2026-12-02, 2026-12-18 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Loot tab. Dungeon drops you can sell on the AH: where they
-- drop, how often, and what they're worth.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
-- One list: a row per dungeon, lined up with the item columns (level under Req,
-- best drop under AH Value, a run's worth under Per Kill, runs under Kills); click
-- one to open its drops. Sections start closed: `expanded` holds the ones you opened.
---@class AXT.LootTab
local T = { filter = "All", search = "", expanded = {}, itemSort = { sort = "value", dir = -1 } }
FI.LootTab = T
local W = FI.Widgets
local C = FI.colors
local function literal(value) return FI.Loot.LiteralText(value) end

local ITEM_COLS = {
  { key = "req", label = "Req", r = -322 },
  { key = "chance", label = "Chance", r = -258 },
  { key = "value", label = "AH Value", r = -162 },
  { key = "perKill", label = "Per Kill", r = -72 },
  { key = "kills", label = "Kills", r = -16 },
}
local FROM_LEFT, FROM_RIGHT = -620, -372 -- "drops from" column (offsets from the right)
-- money columns (each lines its amounts up across the rows, dungeon rows included)
local MONEY = { value = W.MoneyColumn(), perKill = W.MoneyColumn() }
local TAG = { twink = "Twink %d", rare = "|cff66adffRare drop|r" }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

-- A dungeon's drops show once you click its row. While you search, the matching
-- sections open by themselves (otherwise the results would be hidden).
function T:IsOpen(g)
  return self.expanded[g.name] or (self.search or "") ~= ""
end

-- ---------------------------------------------------------------------------
-- Rows
-- ---------------------------------------------------------------------------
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
  r.name:SetPoint("RIGHT", r, "RIGHT", FROM_LEFT - 12, 0)
  r.from = W.Text(r, 12, C.soft)
  r.from:SetPoint("LEFT", r, "RIGHT", FROM_LEFT, 0)
  r.from:SetPoint("RIGHT", r, "RIGHT", FROM_RIGHT, 0)
  r.cells = {}
  for _, col in ipairs(ITEM_COLS) do
    if MONEY[col.key] then
      r.cells[col.key] = W.MoneyCell(r, col.r, MONEY[col.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end

  -- a dungeon's row
  r.gBg = W.Tex(r, C.raised, 1, "BACKGROUND")
  r.gBg:SetAllPoints()
  if not W.Native() then -- the game's look marks a group with +/- alone
    r.gBar = W.Tex(r, C.gold, 1, "BORDER")
    r.gBar:SetPoint("TOPLEFT"); r.gBar:SetPoint("BOTTOMLEFT"); r.gBar:SetWidth(3)
  end
  r.gArrow = W.Expander(r)
  r.gArrow:SetPoint("LEFT", W.Native() and 10 or 14, 0)
  r.gName = W.Text(r, 13, C.gold)
  r.gName:SetPoint("LEFT", 32, 0)
  r.gName:SetPoint("RIGHT", r, "RIGHT", FROM_LEFT - 12, 0)

  r:SetScript("OnEnter", function(self)
    local row = self.row
    if not row then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    local soft = C.soft
    if row.group then
      GameTooltip:AddLine(FI.Tr(literal(row.name)))
      if row.minLevel then GameTooltip:AddDoubleLine(FI.Tr("Levels"), FI.Tr(("%d-%d"):format(row.minLevel, row.maxLevel or row.minLevel)), soft[1], soft[2], soft[3], 1, 1, 1) end
      GameTooltip:AddDoubleLine(FI.Tr("Drops you can sell"), FI.Tr(row.count), soft[1], soft[2], soft[3], 1, 1, 1)
      if row.best and row.best.price then
        local q = { FI:ItemQualityColor(row.best.id) }
        GameTooltip:AddDoubleLine(FI.Tr("Most valuable drop"), FI.Tr(row.best.name), soft[1], soft[2], soft[3], q[1], q[2], q[3])
        GameTooltip:AddDoubleLine(" ", FI.Tr(FI.Coins(row.best.price)), 1, 1, 1, 1, 1, 1)
      end
      if row.perClear and row.perClear > 0 then GameTooltip:AddDoubleLine(FI.Tr("Worth per run (bosses and chests)"), FI.Tr(FI.Coins(row.perClear)), soft[1], soft[2], soft[3], C.up[1], C.up[2], C.up[3]) end
      -- (rare spawns aren't up every run: their drops are on top, when one is)
      if row.perRare and row.perRare > 0 then GameTooltip:AddDoubleLine(FI.Tr("   + rare spawns, when they're up"), FI.Tr("+" .. FI.Coins(row.perRare)), soft[1], soft[2], soft[3], 0.82, 0.82, 0.82) end
      if row.runs and row.runs > 0 then GameTooltip:AddDoubleLine(FI.Tr("Runs counted"), FI.Tr(FI.Number(row.runs)), soft[1], soft[2], soft[3], 1, 1, 1) end
      GameTooltip:AddLine(FI.Tr(T:IsOpen(row) and "|cff9e998fClick to hide its drops.|r" or "|cff9e998fClick to show its drops.|r"))
    else
      GameTooltip:SetItemByID(row.id)
      GameTooltip:AddLine(" ")
      GameTooltip:AddDoubleLine(FI.Tr("Drops from"), FI.Tr(row.trash and ("Trash in " .. literal(row.instance)) or (literal(row.boss) .. ", " .. literal(row.instance))), soft[1], soft[2], soft[3], 1, 1, 1)
      if row.trash and row.listedChance then
        GameTooltip:AddDoubleLine(FI.Tr("Drop chance, per trash mob"), FI.Tr(("%.2f%%"):format(row.chance * 100)), soft[1], soft[2], soft[3], 1, 1, 1)
        if row.drops > 0 then GameTooltip:AddDoubleLine(FI.Tr("   Seen by you and your guild"), FI.Tr(("%d times"):format(row.drops)), soft[1], soft[2], soft[3], 0.82, 0.82, 0.82) end
      elseif row.trash then
        GameTooltip:AddDoubleLine(FI.Tr("Seen"), FI.Tr(("%d times in %d looted mobs"):format(row.drops, row.kills)), soft[1], soft[2], soft[3], 1, 1, 1)
      elseif row.chance then
        GameTooltip:AddDoubleLine(FI.Tr("Drop chance"), FI.Tr(("%.1f%%"):format(row.chance * 100)), soft[1], soft[2], soft[3], 1, 1, 1)
        if row.listedChance then
          GameTooltip:AddDoubleLine(FI.Tr("   Listed (WoW Forever loot tables)"), FI.Tr(("%.1f%%"):format(row.listedChance * 100)), soft[1], soft[2], soft[3], 0.82, 0.82, 0.82)
        end
        if row.kills > 0 then
          GameTooltip:AddDoubleLine(FI.Tr("   Your and your guild's kills"), FI.Tr(("%d of %d"):format(row.drops, row.kills)), soft[1], soft[2], soft[3], 0.82, 0.82, 0.82)
          if row.uncertain then
            GameTooltip:AddLine(FI.Tr(("|cff9e998fNo listed chance and only %d kill%s seen: a guess, not counted in a run's worth until %d kills.|r"):format(row.kills, row.kills == 1 and "" or "s", FI.Loot.MIN_KILLS)), 1, 1, 1, true)
          end
        elseif row.listedChance then
          GameTooltip:AddLine(FI.Tr("|cff9e998fYour kills will sharpen this as you play.|r"))
        end
      else
        GameTooltip:AddDoubleLine(FI.Tr("Drop chance"), FI.Tr("not seen drop yet"), soft[1], soft[2], soft[3], 0.55, 0.58, 0.64)
      end
      if row.price then
        if row.priceOld then
          GameTooltip:AddDoubleLine(FI.Tr("AH value"), FI.Tr(FI.Coins(row.price) .. " (" .. FI.Ago(row.priceT) .. ": old)"), soft[1], soft[2], soft[3], 0.55, 0.58, 0.64)
          GameTooltip:AddLine(FI.Tr("|cff9e998fNot seen on the AH for over two weeks: left out of the dungeon's worth per run.|r"), 1, 1, 1, true)
        else
          GameTooltip:AddDoubleLine(FI.Tr("AH value"), FI.Tr(FI.Coins(row.price)), soft[1], soft[2], soft[3], 1, 1, 1)
        end
        if row.perKill then
          GameTooltip:AddDoubleLine(FI.Tr(row.trash and "Worth per trash mob, on average" or (row.object and "Worth per chest, on average" or "Worth per kill, on average")),
            FI.Tr(FI.Coins(row.perKill)), soft[1], soft[2], soft[3], C.up[1], C.up[2], C.up[3])
        end
      else
        GameTooltip:AddDoubleLine(FI.Tr("AH value"), FI.Tr("not seen on the AH"), soft[1], soft[2], soft[3], 0.55, 0.58, 0.64)
      end
      if row.twink then GameTooltip:AddLine(FI.Tr(("|cffffd100Twink gear:|r one of the priciest items for the %d bracket."):format(row.bracket)), 1, 1, 1, true) end
      if row.rare then GameTooltip:AddLine(FI.Tr("|cff66adffRare drop|r worth real gold."), 1, 1, 1, true) end
      GameTooltip:AddLine(FI.Tr("|cff9e998fClick: find it on the AH. Right-click: chart. Shift-click: link.|r"))
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local row = self.row
    if not row then return end
    if row.group then
      T.expanded[row.name] = not T:IsOpen(row) or nil
      T:Refresh()
      return
    end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(row.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      FI.UI:ShowItem(row.id)
    else
      FI:FindOnAH(row.id)
    end
  end)
  return r
end

local function showGroup(r, on)
  r.gBg:SetShown(on); r.gArrow:SetShown(on)
  if r.gBar then r.gBar:SetShown(on) end
  r.gName:SetShown(on)
  r.name:SetShown(not on)
  r.icon:SetShown(not on)
end

local function updateItemRow(r, row)
  showGroup(r, false)
  r.icon:SetTexture(FI:ItemIcon(row.id))
  local tags = {}
  if row.twink then tags[#tags + 1] = TAG.twink:format(row.bracket) end
  if row.rare then tags[#tags + 1] = TAG.rare end
  r.name:SetText(FI.Tr(row.name .. (#tags > 0 and ("   " .. table.concat(tags, "  ")) or "")))
  r.name:SetTextColor(FI:ItemQualityColor(row.id))
  r.from:SetText(FI.Tr(row.trash and "Trash (any mob)" or (literal(row.boss) .. (row.rareSpawn and " (rare spawn)" or "") .. (row.object and " (chest)" or ""))))
  local c = r.cells
  c.req:SetText(FI.Tr(row.req > 1 and row.req or "-"))
  setColor(c.req, C.soft)
  if row.trash and not row.listedChance then
    c.chance:SetText(FI.Tr(("seen %dx"):format(row.drops)))
    setColor(c.chance, C.soft)
  elseif row.chance and row.drops == 0 and not row.listedChance then
    c.chance:SetText(FI.Tr("none yet"))
    setColor(c.chance, C.muted)
  elseif row.uncertain then
    -- too few kills for a chance: what was seen
    c.chance:SetText(FI.Tr(("%d of %d"):format(row.drops, row.kills)))
    setColor(c.chance, C.muted)
  elseif row.chance then
    local pct = row.chance * 100
    c.chance:SetText(FI.Tr(pct >= 10 and ("%d%%"):format(math.floor(pct + 0.5)) or (pct >= 1 and ("%.1f%%"):format(pct) or ("%.2f%%"):format(pct))))
    setColor(c.chance, C.text)
  else
    c.chance:SetText(FI.Tr("not yet"))
    setColor(c.chance, C.muted)
  end
  c.value:SetMoney(row.price)
  setColor(c.value, row.price and not row.priceOld and C.text or C.muted)
  c.perKill:SetMoney(row.perKill)
  setColor(c.perKill, row.perKill and not row.uncertain and not row.priceOld and C.up or C.muted)
  c.kills:SetText(FI.Tr(row.kills > 0 and FI.Number(row.kills) or "-"))
  setColor(c.kills, C.soft)
end

-- a dungeon: its numbers sit in the item columns, so every amount lines up
local function updateGroupRow(r, g)
  showGroup(r, true)
  r.zebra:Hide()
  if T:IsOpen(g) then r.gArrow:SetDown(true) else r.gArrow:SetRight() end
  r.gName:SetText(FI.Tr(literal(g.name)))
  r.from:SetText(FI.Tr(("%d drop%s"):format(g.count, g.count == 1 and "" or "s")
    .. (g.bossCount and g.bossCount > 0 and ("  ·  %d boss%s"):format(g.bossCount, g.bossCount == 1 and "" or "es") or "")))
  local c = r.cells
  c.req:SetText(FI.Tr(g.minLevel and ("%d-%d"):format(g.minLevel, g.maxLevel or g.minLevel) or "-"))
  setColor(c.req, C.soft)
  c.chance:SetText("")
  local best = g.best and g.best.price
  c.value:SetMoney(best)
  setColor(c.value, best and C.text or C.muted)
  c.perKill:SetMoney(g.perClear > 0 and g.perClear or nil)
  setColor(c.perKill, g.perClear > 0 and C.up or C.muted)
  c.kills:SetText(FI.Tr(g.runs > 0 and FI.Number(g.runs) or "-"))
  setColor(c.kills, C.soft)
end

local function updateRow(r, i)
  local row = T.rows[i]
  r.row = row
  if row.group then updateGroupRow(r, row) else updateItemRow(r, row) end
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------
-- what each column sorts by
local ITEM_SORT = {
  from = function(r) return (r.instance or "") .. "/" .. (r.trash and "~" or (r.boss or "")) end,
  value = function(r) return r.price end,
}
-- what each column orders the dungeons by. Req, Per Kill and Kills move the
-- dungeons too (by level, a run's worth, runs); the other columns only sort the
-- drops inside each one, and the dungeons stay lowest level first.
local GROUP_SORT = {
  req = function(g) return g.minLevel and (g.minLevel * 1000 + (g.order or 999)) or nil end,
  perKill = function(g) return g.perClear > 0 and g.perClear or nil end,
  kills = function(g) return g.runs > 0 and g.runs or nil end,
}

local function header(tbl)
  local head = W.TableHeader(tbl, 30)
  T.itemHead = CreateFrame("Frame", nil, head)
  T.itemHead:SetAllPoints()
  local cols = { { key = "name", label = "Item", x = 14, dir = 1 }, { key = "from", label = "Drops from", at = FROM_LEFT, dir = 1 } }
  for _, col in ipairs(ITEM_COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "req" and 1 or -1 } end
  W.SortHeaders(T.itemHead, cols, T.itemSort, function() T:Refresh() end)
end

function T:Build(parent)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetAllPoints()
  self.frame = tab

  local search = W.EditBox(tab, 220, "Search items, bosses, dungeons")
  search:SetPoint("TOPRIGHT", -16, -16)
  search:HookScript("OnTextChanged", function(self)
    T.search = (self:GetText() or ""):lower()
    T:Refresh()
  end)

  local filters = W.Dropdown(tab, { { "All items", "All" }, "Twink gear", "Rare drops", "Recipes & mats" }, function(v) T.filter = v; T:Refresh() end, 140, "Show")
  filters:SetPoint("TOPLEFT", 16, -16)
  filters:Select(self.filter)
  self.filterChoice = filters

  -- open every dungeon at once (or close them all again)
  local fold = W.Button(tab, "Expand all", nil, 24, "pill")
  fold:SetPoint("LEFT", filters, "RIGHT", 12, 0)
  fold:SetScript("OnClick", function()
    local anyOpen = false
    for _, g in ipairs(T.groups or {}) do if T:IsOpen(g) then anyOpen = true end end
    for _, g in ipairs(T.groups or {}) do T.expanded[g.name] = (not anyOpen) or nil end
    T:Refresh()
  end)
  self.collapseAll = fold

  local tbl = W.Box(tab, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  header(tbl)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", 1, -31)
  holder:SetPoint("BOTTOMRIGHT", -1, 30)
  self.list = W.List(holder, 30, 30, makeRow, updateRow, true)
  self.list:SetAllPoints(holder)

  self.empty = W.Text(tbl, 12, C.soft)
  self.empty:SetPoint("TOPLEFT", 24, -56)
  self.empty:SetPoint("RIGHT", -24, 0)
  self.empty:SetJustifyH("LEFT")
  self.empty:SetWordWrap(true)

  self.footer = W.Text(tbl, 11, C.muted)
  self.footer:SetPoint("BOTTOMLEFT", 14, 10)
  self.footer:SetPoint("RIGHT", -14, 0)
  self.footer:SetJustifyH("LEFT")
  self.footer:SetWordWrap(false)
  -- what the counts mean, on hover (the line itself stays short so it fits)
  local why = CreateFrame("Frame", nil, tbl)
  why:SetPoint("BOTTOMLEFT", 1, 1)
  why:SetPoint("BOTTOMRIGHT", -1, 1)
  why:SetHeight(28)
  why:EnableMouse(true)
  why:SetScript("OnEnter", function(f)
    GameTooltip:SetOwner(f, "ANCHOR_TOP")
    GameTooltip:AddLine(FI.Tr("Reading the list"))
    GameTooltip:AddLine(FI.Tr("A dungeon's row: its level range under Req, its best drop under AH Value, what a run's sellable boss drops are worth under Per Kill, and runs counted under Kills."), 0.82, 0.82, 0.82, true)
    GameTooltip:AddLine(FI.Tr("Sorting by Req, Per Kill or Kills reorders the dungeons too; the other columns sort the drops inside each one."), 0.82, 0.82, 0.82, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(FI.Tr("Where the drop chances come from"))
    GameTooltip:AddLine(FI.Tr("WoW Forever's loot tables, plus boss kills seen by you and guildmates running AuctionX."), 0.82, 0.82, 0.82, true)
    GameTooltip:AddLine(FI.Tr("Only Bind on Equip and unbound drops are listed: what you can sell on the AH."), 0.55, 0.58, 0.64, true)
    GameTooltip:Show()
  end)
  why:SetScript("OnLeave", GameTooltip_Hide)

  tab.Refresh = function() T:Refresh() end
  self.rows = {}
  return tab
end

-- ---------------------------------------------------------------------------
-- Refresh
-- ---------------------------------------------------------------------------
local function matches(text, q)
  return q == "" or (text and text:lower():find(q, 1, true))
end

function T:Refresh()
  if not self.frame then return end
  local L = FI.Loot
  local q = self.search or ""

  local realm = FI:Realm()
  local all = L:RowsAsync()
  if all then
    self.displayRealm, self.displayRows = realm, all
  elseif self.displayRealm == realm then
    -- Filters and expand/collapse still work on the last rows while replacements load.
    all = self.displayRows
  end
  if not all then
    self.displayRealm, self.displayRows = nil, nil
    self.rows, self.groups = {}, {}
    self.list:SetCount(0)
    self.empty:Hide()
    self.collapseAll:Hide()
    self.footer:SetText(FI.Tr("Updating dungeon loot..."))
    return
  end
  self.collapseAll:Show()
  local rows = {}
  local kills, bosses = 0, {}
  for _, r in ipairs(all) do
    if not r.trash and r.boss and r.kills > 0 then
      local key = r.instance .. "/" .. r.boss
      if not bosses[key] then bosses[key] = true; kills = kills + r.kills end
    end
  end
  -- bosses and runs per dungeon (from every drop, not just the filtered ones)
  local info = {}
  for _, dg in ipairs(L:Dungeons(all)) do info[dg.name] = dg end

  for _, r in ipairs(all) do
    local ok = true
    if self.filter == "Twink gear" and not r.twink then ok = false end
    if self.filter == "Rare drops" and not r.rare then ok = false end
    if self.filter == "Recipes & mats" and r.gear then ok = false end
    if ok and q ~= "" and not (matches(r.name, q) or matches(r.boss, q) or matches(r.instance, q)) then ok = false end
    if ok then rows[#rows + 1] = r end
  end
  -- one section per dungeon
  local byDungeon, groups = {}, {}
  for _, r in ipairs(rows) do
    local key = r.instance or "?"
    local g = byDungeon[key]
    if not g then
      local lv = L.dungeonInfo[key] or {}
      local dg = info[key] or {}
      g = { group = true, name = key, minLevel = lv.min, maxLevel = lv.max, order = lv.order, items = {}, perClear = 0, perRare = 0,
        bossCount = dg.bossCount, runs = dg.kills or 0 }
      byDungeon[key] = g
      groups[#groups + 1] = g
    end
    table.insert(g.items, r)
    if L.CountsPerRun(r) then g.perClear = g.perClear + r.perKill end
    g.perRare = g.perRare + L.RareSpawnWorth(r)
    -- (the most valuable drop at a price that still counts: one over two weeks old is greyed)
    if r.price and not r.priceOld and (not g.best or r.price > g.best.price) then g.best = r end
  end
  local function byLevel(a, b)
    local la, lb = a.minLevel or 999, b.minLevel or 999
    if la ~= lb then return la < lb end
    if (a.order or 999) ~= (b.order or 999) then return (a.order or 999) < (b.order or 999) end
    return a.name < b.name
  end
  local gkey, dir = GROUP_SORT[self.itemSort.sort], self.itemSort.dir
  if gkey then
    -- dungeons without the number go last; ties stay lowest level first
    table.sort(groups, function(a, b)
      local va, vb = gkey(a), gkey(b)
      if va and vb and va ~= vb then if dir > 0 then return va < vb else return va > vb end end
      if (va == nil) ~= (vb == nil) then return va ~= nil end
      return byLevel(a, b)
    end)
  else
    table.sort(groups, byLevel)
  end
  rows = {}
  for _, g in ipairs(groups) do
    g.count = #g.items
    rows[#rows + 1] = g
    if self:IsOpen(g) then
      W.SortRows(g.items, self.itemSort.sort, self.itemSort.dir, ITEM_SORT[self.itemSort.sort])
      for _, r in ipairs(g.items) do rows[#rows + 1] = r end
    end
  end
  self.groups = groups
  self.rows = rows
  MONEY.value:Fit(rows, function(row) if row.group then return row.best and row.best.price end return row.price end)
  MONEY.perKill:Fit(rows, function(row) if row.group then return row.perClear > 0 and row.perClear or nil end return row.perKill end)
  -- Back to the top only when what's listed changed (filter, sort, search).
  -- Background refreshes (item info loading, new kills, a scan) keep your place.
  local st = self.itemSort
  local listKey = table.concat({ self.filter, st.sort, st.dir, q }, "|")
  if listKey ~= self.listKey then
    self.listKey = listKey
    self.list.offset = 0
  end
  self.list:SetCount(#rows)

  local none = #all == 0
  self.empty:SetShown(#rows == 0)
  if none then
    self.empty:SetText(FI.Tr("No dungeon loot recorded yet.\n\nAuctionX learns what drops where by watching boss kills: loot a boss in any dungeon and its drops are counted. Guildmates running AuctionX share their kills too, so drop chances fill in quickly.\n\nOnly items you can sell on the AH are listed: Bind on Equip gear, recipes and materials."))
  else
    self.empty:SetText(FI.Tr("Nothing matches these filters."))
  end
  local items = 0
  for _, g in ipairs(groups) do items = items + g.count end
  local pending = L.pendingItems or 0
  self.footer:SetText(FI.Tr(("%s%d item%s in %d dungeon%s  ·  %s boss kills counted")
    :format(pending > 0 and ("Item details unavailable for %d item%s  ·  "):format(pending, pending == 1 and "" or "s") or "",
      items, items == 1 and "" or "s", #groups, #groups == 1 and "" or "s", FI.Number(kills))))
  local anyOpen = false
  for _, g in ipairs(groups) do if self:IsOpen(g) then anyOpen = true end end
  self.collapseAll:SetLabel(anyOpen and "Collapse all" or "Expand all")
end

FI:On("FI_LOOT_CHANGED", function()
  if T.frame and T.frame:IsVisible() then
    FI:Debounce("lootRefresh", 0, function() if T.frame:IsVisible() then T:Refresh() end end)
  end
end)
