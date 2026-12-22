-- AuctionX: the Browse page (sidebar: Market > Browse), the page the window opens on.
-- Laid out like the game's own Browse Auctions window: item categories on the left
-- (Weapons, Armor > Cloth > Chest, ...), a search box on top, and every item listed in
-- the latest scan with its lowest price, level and how many are up. Click a row: its
-- chart. The star marks a favorite (the same list as the Chart page's watchlist).
-- AuctionX's own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.BrowseTab
local T = { search = "", favOnly = false, sortState = { sort = "level", dir = 1 }, open = {} }
FI.BrowseTab = T
local W = FI.Widgets
local C = FI.colors

local ROWS, ROW_H = 40, 24
local TREE_W, TREE_ROWS, TREE_H = 176, 60, 18
local COLS = {
  { key = "level", label = "Level", r = -352 },
  { key = "qty", label = "Available", r = -266 },
  { key = "mkt", label = "Market", r = -138 },
  { key = "price", label = "Price", r = -16 },
}
local NAME_RIGHT = -400
local MONEY = { price = W.MoneyColumn(), mkt = W.MoneyColumn() }

-- The game's auction house order (classic item class IDs); anything else goes after
T.CLASS_ORDER = { 2, 4, 1, 0, 7, 6, 11, 9, 5, 15, 12, 13 }
local CLASS_NAMES = {
  [0] = "Consumables", [1] = "Containers", [2] = "Weapons", [4] = "Armor", [5] = "Reagent", [6] = "Projectile",
  [7] = "Trade Goods", [9] = "Recipes", [11] = "Quiver", [12] = "Quest", [13] = "Keys", [15] = "Miscellaneous",
}
-- armor slots in the game's order (the third level under Armor > Cloth and the rest)
local SLOT_ORDER = {
  "INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_CLOAK", "INVTYPE_CHEST", "INVTYPE_ROBE", "INVTYPE_BODY",
  "INVTYPE_TABARD", "INVTYPE_WRIST", "INVTYPE_HAND", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_FINGER",
  "INVTYPE_TRINKET", "INVTYPE_HOLDABLE", "INVTYPE_SHIELD", "INVTYPE_RELIC",
}
local SLOT_RANK = {}
for i, s in ipairs(SLOT_ORDER) do SLOT_RANK[s] = i end
-- a robe is a chest piece in the game's AH
local SLOT_SAME = { INVTYPE_ROBE = "INVTYPE_CHEST" }

local function className(classID)
  local get = (C_Item and C_Item.GetItemClassInfo) or _G.GetItemClassInfo
  local name = get and get(classID)
  return CLASS_NAMES[classID] or name or ("Class " .. classID)
end

local function subName(classID, subID)
  local get = (C_Item and C_Item.GetItemSubClassInfo) or _G.GetItemSubClassInfo
  local name = get and get(classID, subID)
  return name or ("Type " .. subID)
end

local function slotName(loc) return _G[loc] or (loc:gsub("^INVTYPE_", ""):lower():gsub("^%l", string.upper)) end

-- What never changes about an item: its class, subclass and slot (instant, no server
-- ask), kept so a rebuild after each scan doesn't ask again
local kinds = {}
local function kindOf(id)
  local k = kinds[id]
  if k == nil then
    local _, _, _, loc, _, classID, subID = FI.GetItemInfoInstant(id)
    if classID then
      loc = SLOT_SAME[loc] or loc
      k = { c = classID, s = subID or 0, loc = (classID == 4 and SLOT_RANK[loc]) and loc or nil }
    else
      k = false
    end
    kinds[id] = k
  end
  return k or nil
end

-- Required level and quality, once the game has the item (nil until then)
local levels = {}
local function levelOf(id)
  local v = levels[id]
  if v == nil then
    local name, _, quality, _, minLevel = FI.GetItemInfo(id)
    if not name then return nil end
    v = { minLevel or 0, quality }
    levels[id] = v
  end
  return v[1], v[2]
end

-- A category key: "c", "c:s" or "c:s:loc"; nil = everything
function T.Matches(cat, k)
  if not cat then return true end
  if not k then return false end
  local c, s, loc = cat:match("^(%d+):?(%d*):?(.*)$")
  if tonumber(c) ~= k.c then return false end
  if s ~= "" and tonumber(s) ~= k.s then return false end
  if loc ~= "" and loc ~= k.loc then return false end
  return true
end

-- The listed items of the latest scan, one row each: { id, name, price, mkt, qty, k }.
-- Built again after a scan or a market change; cheap filtering works on this.
function T:Data()
  local realm = FI:Realm()
  local key = tostring(realm.lastScan) .. "|" .. tostring(FI.market)
  if self.cache and self.cache.key == key then return self.cache end
  local all, tree = {}, {}
  for id, it in pairs(realm.items) do
    if (it.qty or 0) > 0 and it.min and it.min > 0 then
      local k = kindOf(id)
      all[#all + 1] = { id = id, price = it.min, mkt = it.mkt, qty = it.qty, k = k }
      if k then
        local c = tree[k.c] or { subs = {} }
        tree[k.c] = c
        local s = c.subs[k.s] or { slots = {} }
        c.subs[k.s] = s
        if k.loc then s.slots[k.loc] = true end
      end
    end
  end
  self.cache = { key = key, all = all, tree = tree }
  self.nodes = nil
  return self.cache
end

-- The category list as shown: open headings show what's under them
function T:Nodes()
  local tree = self:Data().tree
  local out = { { key = nil, label = "All items", depth = 0 } }
  local fav = { key = "fav", label = "Favorites", depth = 0 }
  out[#out + 1] = fav
  local seen, order = {}, {}
  for _, c in ipairs(T.CLASS_ORDER) do
    if tree[c] then order[#order + 1] = c; seen[c] = true end
  end
  local rest = {}
  for c in pairs(tree) do if not seen[c] then rest[#rest + 1] = c end end
  table.sort(rest)
  for _, c in ipairs(rest) do order[#order + 1] = c end
  for _, c in ipairs(order) do
    local ck = tostring(c)
    local subs = {}
    for s in pairs(tree[c].subs) do subs[#subs + 1] = s end
    table.sort(subs)
    out[#out + 1] = { key = ck, label = className(c), depth = 0, kids = #subs > 0 }
    if self.open[ck] then
      for _, s in ipairs(subs) do
        local sk = ck .. ":" .. s
        local slots = {}
        for loc in pairs(tree[c].subs[s].slots) do slots[#slots + 1] = loc end
        table.sort(slots, function(a, b) return SLOT_RANK[a] < SLOT_RANK[b] end)
        local hasSlots = c == 4 and #slots > 1
        out[#out + 1] = { key = sk, label = subName(c, s), depth = 1, kids = hasSlots }
        if hasSlots and self.open[sk] then
          for _, loc in ipairs(slots) do
            out[#out + 1] = { key = sk .. ":" .. loc, label = slotName(loc), depth = 2 }
          end
        end
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Rows
-- ---------------------------------------------------------------------------
local function starTexture(tex)
  if not pcall(tex.SetAtlas, tex, "PetJournal-FavoritesIcon") then tex:SetTexture("Interface\\Common\\FavoritesIcon") end
end

local function paintStar(b, on)
  b.tex:SetDesaturated(not on)
  b.tex:SetAlpha(on and 1 or 0.25)
end

local function showTip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT")
  GameTooltip:SetItemByID(d.id)
  GameTooltip:AddLine("|cff9e998fClick: chart. Shift-click: link.|r")
  GameTooltip:Show()
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  local star = CreateFrame("Button", nil, r)
  star:SetSize(16, 16)
  star:SetPoint("LEFT", 8, 0)
  star.tex = star:CreateTexture(nil, "ARTWORK")
  star.tex:SetAllPoints()
  starTexture(star.tex)
  star:SetScript("OnClick", function()
    local d = r.row
    if not d then return end
    T:ToggleFavorite(d.id)
  end)
  star:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(r.row and FI.Alerts:IsWatched(r.row.id) and "Remove from Favorites" or "Add to Favorites")
    GameTooltip:Show()
  end)
  star:SetScript("OnLeave", GameTooltip_Hide)
  r.star = star
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(18, 18)
  r.icon:SetPoint("LEFT", star, "RIGHT", 8, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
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
  r:SetScript("OnClick", function(self)
    local d = self.row
    if not d then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(d.id)
      if link then ChatEdit_InsertLink(link) end
    else
      FI.UI:ShowItem(d.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local d = T.rows[i]
  r.row = d
  paintStar(r.star, FI.Alerts:IsWatched(d.id))
  r.icon:SetTexture(FI:ItemIcon(d.id))
  r.name:SetText(d.name)
  r.name:SetTextColor(FI:ItemQualityColor(d.id))
  r.cells.level:SetText(d.level and d.level > 0 and tostring(d.level) or "")
  r.cells.qty:SetText(FI.Number(d.qty))
  r.cells.mkt:SetMoney(d.mkt)
  r.cells.mkt:SetTextColor(C.soft[1], C.soft[2], C.soft[3])
  r.cells.price:SetMoney(d.price)
  local cheap = d.mkt and d.price < d.mkt * 0.8
  local c = cheap and C.up or C.text
  r.cells.price:SetTextColor(c[1], c[2], c[3])
end

-- the category list's rows
local function makeNode(parent)
  local r = CreateFrame("Button", nil, parent)
  r.box = W.Text(r, 11, C.muted)
  r.box:SetPoint("LEFT", 6, 0)
  r.text = W.Text(r, 12, C.text)
  r.text:SetJustifyH("LEFT")
  r.text:SetWordWrap(false)
  r.text:SetPoint("RIGHT", r, "RIGHT", -4, 0)
  r.sel = W.Tex(r, C.gold, 0.12, "BACKGROUND")
  r.sel:SetAllPoints()
  r:SetScript("OnClick", function(self)
    local n = self.node
    if not n then return end
    if n.kids and (T.category == n.key or not self.isOpen) then T.open[n.key] = not T.open[n.key] end
    T:Pick(n.key)
  end)
  return r
end

local function updateNode(r, i)
  local n = T.nodes[i]
  r.node = n
  r.isOpen = n.key and T.open[n.key]
  r.box:SetText(n.kids and (r.isOpen and "-" or "+") or "")
  r.text:ClearAllPoints()
  r.text:SetPoint("LEFT", r, "LEFT", 18 + n.depth * 12, 0)
  r.text:SetPoint("RIGHT", r, "RIGHT", -4, 0)
  r.text:SetText(n.label)
  local on = T.category == n.key
  local c = on and C.gold or (n.depth == 0 and C.text or C.soft)
  r.text:SetTextColor(c[1], c[2], c[3])
  r.sel:SetShown(on)
end

-- ---------------------------------------------------------------------------
-- Page
-- ---------------------------------------------------------------------------
function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f
  self.rows, self.nodes = {}, {}

  local side = W.Box(f, C.panel, C.border)
  side:SetPoint("TOPLEFT", 16, -16)
  side:SetPoint("BOTTOMLEFT", 16, 16)
  side:SetWidth(TREE_W)
  self.tree = W.List(side, TREE_ROWS, TREE_H, makeNode, updateNode)
  self.tree:SetPoint("TOPLEFT", 2, -4)
  self.tree:SetPoint("BOTTOMRIGHT", -2, 4)

  local fav = CreateFrame("Button", nil, f)
  fav:SetSize(22, 22)
  fav:SetPoint("TOPLEFT", side, "TOPRIGHT", 14, -2)
  fav.tex = fav:CreateTexture(nil, "ARTWORK")
  fav.tex:SetAllPoints()
  starTexture(fav.tex)
  fav:SetScript("OnClick", function()
    if T.category == "fav" then T:Pick(nil) else T:Pick("fav") end
  end)
  fav:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(T.category == "fav" and "Show all items" or "Show favorites only")
    GameTooltip:Show()
  end)
  fav:SetScript("OnLeave", GameTooltip_Hide)
  self.favButton = fav

  local search = W.EditBox(f, 260, "Search")
  search:SetPoint("LEFT", fav, "RIGHT", 10, 0)
  search:HookScript("OnTextChanged", function(b)
    T.search = (b:GetText() or ""):lower()
    FI:Debounce("browsesearch", 0.2, function() T:Refresh() end)
  end)
  search:SetScript("OnEnterPressed", search.ClearFocus)
  self.searchBox = search

  self.count = W.Text(f, 12, C.muted)
  self.count:SetPoint("TOPRIGHT", -16, -22)
  self.count:SetJustifyH("RIGHT")

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", side, "TOPRIGHT", 12, -38)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 26)
  local cols = { { key = "name", label = "Name", x = 60, dir = 1 } }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = (col.key == "price" or col.key == "level") and 1 or -1 } end
  self.headers = W.SortHeaders(head, cols, self.sortState, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 2)
  self.list = W.List(holder, ROWS, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)

  self.empty = W.Text(tbl, 13, C.muted)
  self.empty:SetPoint("CENTER", holder, "CENTER")
  self.empty:SetJustifyH("CENTER")
  self.empty:SetWidth(520)
  self.empty:SetWordWrap(true)

  f:SetScript("OnShow", function() T:Refresh() end)
  f.Refresh = function() T:Refresh() end
  return f
end

function T:Pick(key)
  self.category = key
  self.list.offset = 0
  self:Refresh()
end

function T:ToggleFavorite(id)
  if FI.Alerts:IsWatched(id) then FI.Alerts:Unwatch(id, true) else FI.Alerts:Watch(id, true) end
  self:Refresh()
end

-- The rows shown: category, favorites and search, sorted by the clicked column
function T:Filter()
  local data = self:Data()
  local cat, q = self.category, self.search
  local favs = FI:Realm().watch or {}
  local rows, waiting = {}, 0
  for _, d in ipairs(data.all) do
    local ok
    if cat == "fav" then ok = favs[d.id] ~= nil else ok = T.Matches(cat, d.k) end
    if ok then
      if not d.name or d.loading then d.name, d.loading = FI:ItemName(d.id) end
      if q ~= "" then ok = d.name:lower():find(q, 1, true) ~= nil end
    end
    if ok then
      if d.level == nil then d.level = levelOf(d.id) end
      if d.loading then waiting = waiting + 1 end
      rows[#rows + 1] = d
    end
  end
  local st = self.sortState
  W.SortRows(rows, st.sort, st.dir)
  return rows, waiting
end

function T:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  self.nodes = self:Nodes()
  self.tree:SetCount(#self.nodes)
  paintStar(self.favButton, self.category == "fav")

  local rows, waiting = self:Filter()
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local st = self.sortState
  local fkey = tostring(self.category) .. "|" .. self.search .. st.sort .. st.dir
  if fkey ~= self.lastFilter then self.list.offset = 0; self.lastFilter = fkey end
  self.list:SetCount(#rows)

  local realm = FI:Realm()
  local parts = { ("%s item%s"):format(FI.Number(#rows), #rows == 1 and "" or "s") }
  if realm.lastScan and realm.lastScan > 0 then parts[#parts + 1] = "scanned " .. FI.Ago(realm.lastScan) end
  if waiting > 0 then parts[#parts + 1] = ("loading %d..."):format(waiting) end
  self.count:SetText(table.concat(parts, "  ·  "))

  if not realm.lastScan or realm.lastScan == 0 then
    self.empty:SetText("Run a full scan at the Auction House to fill this list.")
    self.empty:Show()
  elseif #rows == 0 then
    self.empty:SetText(self.category == "fav" and "No favorites listed right now. Click the star on a row to add one." or "Nothing matches.")
    self.empty:Show()
  else
    self.empty:Hide()
  end
end

local function later()
  T.cache = nil
  if T.frame and T.frame:IsShown() then FI:Debounce("browse", 0.5, function() T:Refresh() end) end
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("FI_MARKET_CHANGED", later)
FI:On("FI_WATCH_CHANGED", function()
  if T.frame and T.frame:IsShown() then FI:Debounce("browse", 0.2, function() T:Refresh() end) end
end)
-- names that were still loading: redraw once they come in (only while the page shows)
FI:On("FI_ITEM_LOADED", function()
  if T.frame and T.frame:IsShown() then FI:Debounce("browse", 0.5, function() T:Refresh() end) end
end)
