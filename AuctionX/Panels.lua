-- AuctionX tabs beyond Crafts/Favorites/Gold: Inventory,
-- Vendor, Skill Up, Raid Items (the Cart is in Cart.lua). A row click searches
-- the auction house; a ticked row goes in the Cart with Add to cart.
local _, AX = ...
local U = AX.UI
local DAY = 86400
local ROW = 26
-- the row width: the AuctionX window's, known once it is built (U.W)
local function RW()
  return U.W - 2 * U.PAD
end

local function M(v)
  return v and AX.Money(math.floor(v + 0.5)) or "|cff555555-|r"
end
local function N(v)
  return v and v ~= 0 and tostring(math.floor(v + 0.5)) or "|cff555555-|r"
end
local function Pct(v)
  return v and ("%d%%"):format(v * 100 + 0.5) or "|cff555555-|r"
end

---------------------------------------------------------------------------
-- Layout helpers
---------------------------------------------------------------------------
local function Panel(parent)
  local p = CreateFrame("Frame", nil, parent)
  p:SetAllPoints()
  p:Hide()
  return p
end

local function Title(p, y, text)
  local fs = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("TOPLEFT", U.PAD, y)
  fs:SetText(text or "")
  return fs
end

local function Foot(p, y, text)
  local fs = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  fs:SetPoint("TOPLEFT", U.PAD, y)
  fs:SetWidth(RW())
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

local function Boxes(p, y, labels)
  local out, w = {}, math.floor((RW() - 8 * (#labels - 1)) / #labels)
  for i, l in ipairs(labels) do
    out[i] = U.Box(p, U.PAD + (i - 1) * (w + 8), y, w, l)
  end
  return out
end

local function MarkDays(p, cur)
  for _, b in ipairs(p.dayBtns) do
    local on, A = b.days == cur, U.ACCENT
    b:SetBackdropBorderColor(unpack(on and A or U.EDGE))
    b:GetFontString():SetTextColor(on and A[1] or 1, on and A[2] or 1, on and A[3] or 1)
  end
end

-- Sortable table: cols as in Crafts.lua ({ title, width, justify, sort key });
-- the first column shows the row's item icon when the row has an id.
local function Table(p, y, cols, n)
  local t = { s = {}, offset = 0, rows = {}, list = {} }
  t.header = U.Header(p, y, cols, t.s)
  for i = 1, n do
    local row = CreateFrame("Button", nil, p)
    row:SetSize(RW(), ROW)
    row:SetPoint("TOPLEFT", U.PAD, y - 22 - (i - 1) * ROW)
    if i % 2 == 0 then
      U.Tex(row, { 1, 1, 1, 0.025 }):SetAllPoints()
    end
    row.tint = U.Tex(row, { 0, 0, 0, 0 }, "BORDER") -- open parent / child row background
    row.tint:SetAllPoints()
    row.guide = U.Tex(row, { 1, 0.78, 0.2, 0.7 }, "ARTWORK") -- tree line beside child rows
    row.guide:SetWidth(2)
    row.guide:SetPoint("TOPLEFT", 11, 0)
    row.guide:SetPoint("BOTTOMLEFT", 11, 0)
    U.Tex(row, U.ACCENT_ROW, "HIGHLIGHT"):SetAllPoints()
    local line = U.Tex(row, U.LINE, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    row.cells = U.Cells(row, cols)
    row.firstW = cols[1][2] * U.COLK
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- cart tick (tables with t.pick set): the row's item, e.need or e.cartQty of it
    row.pick = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.pick:SetSize(18, 18)
    row.pick:Hide()
    row.pick:SetScript("OnClick", function(self)
      AX.SetPick(self.key, self.id, self.qty, self:GetChecked())
      AX.RefreshCrafts()
    end)
    row.pick:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("Pick for the cart")
      GameTooltip:AddLine(
        ("%d x %s. Add to cart (bottom right) puts every ticked row in the Cart."):format(self.qty or 1, AX.ItemName(self.id)),
        1,
        1,
        1,
        true
      )
      GameTooltip:Show()
    end)
    row.pick:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    -- "?": where to get the recipe for this row's item (shown when it has one)
    row.cells[#cols]:SetWidth(cols[#cols][2] - 8 - 16)
    row.info = CreateFrame("Button", nil, row)
    row.info:SetSize(16, 16)
    row.info:SetPoint("RIGHT", -2, 0)
    row.info:SetNormalFontObject("GameFontNormal")
    row.info:SetHighlightFontObject("GameFontHighlight")
    row.info:SetText("?")
    row.info:SetScript("OnClick", function(self)
      AX.ShowRecipeInfo(self.spell)
    end)
    row.info:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("Where to get this recipe")
      GameTooltip:AddLine("Vendors for your faction, trainers and the auction house.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    row.info:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
      if t.click and self.e and t.click(self.e, button) then
        return
      end
      local id = self.e and self.e.id
      if not id then
        return
      end
      if button == "LeftButton" then
        U.SearchAH(id)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if not (self.e and self.e.id) then
        return
      end
      U.ItemTip(self, self.e.id)
      GameTooltip:AddLine("Left click: open its chart.", 0.6, 0.6, 0.6, true)
      if t.tip then -- the tab's own lines (Timed.lua)
        t.tip(self.e)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    t.rows[i] = row
  end
  return t
end

local INDENT = 18
local OPEN_TINT, CHILD_TINT, NO_TINT = { 1, 0.78, 0.2, 0.13 }, { 0.25, 0.5, 1, 0.12 }, { 0, 0, 0, 0 }
local function Fill(t, list, draw, keepOrder)
  t.list = keepOrder and list or AX.SortRows(list, t.s)
  t.offset = math.max(0, math.min(t.offset, #t.list - #t.rows))
  for i, row in ipairs(t.rows) do
    local e = t.list[i + t.offset]
    local now = e and e.id
    row.e = e
    row:SetShown(e ~= nil)
    -- a refresh or scroll put another item under the mouse: redo its tooltip
    if now ~= row.tipId and GameTooltip:IsOwned(row) then
      if now then
        row:GetScript("OnEnter")(row)
      else
        GameTooltip:Hide()
      end
    end
    row.tipId = now
    if e then
      -- e.child: a line under an expanded row, indented with a tinted background;
      -- e.open: the expanded row itself, tinted gold so it heads its children.
      local ind = e.child and INDENT or 0
      local pick = t.pick and e.id and not e.pin
      row.pick:SetShown(pick and true or false)
      if pick then
        local q = math.max(1, math.ceil(e.need or e.cartQty or 1))
        row.pick.key, row.pick.id, row.pick.qty = t.pick .. ":" .. tostring(e.parent or 0) .. ":" .. e.id, e.id, q
        row.pick:ClearAllPoints()
        row.pick:SetPoint("LEFT", ind, 0)
        row.pick:SetChecked(AX.IsPicked(row.pick.key, e.id, q))
      end
      if t.pick then
        ind = ind + 18
      end
      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", 5 + ind, 0)
      row.cells[1]:ClearAllPoints()
      row.cells[1]:SetPoint("LEFT", 24 + ind, 0)
      row.cells[1]:SetWidth(row.firstW - 28 - ind)
      local c = e.child and CHILD_TINT or e.open and OPEN_TINT or NO_TINT
      row.tint:SetColorTexture(c[1], c[2], c[3], c[4])
      row.guide:SetShown(e.child and true or false)
      row.info.spell = AX.RowSpell and AX.RowSpell(e)
      row.info:SetShown(row.info.spell ~= nil)
      row.icon:SetShown(e.id ~= nil)
      if e.id then
        row.icon:SetTexture(U.Icon(e.id))
      end
      local values = draw(e)
      for j, fs in ipairs(row.cells) do
        fs:SetText(values[j] or "")
      end
    end
  end
  U.DrawArrows(t.header, t.s)
end

local function Scrolls(p, t)
  p.Scroll = function(_, delta)
    t.offset = t.offset - delta * 3
  end
end

local function Name(e)
  return e.name or AX.ItemName(e.id)
end

-- Item counts of every character of this auction house.
local function Holdings()
  local items = {}
  local function add(id, where, n)
    local h = items[id] or { id = id, bags = 0, bank = 0, mail = 0, ah = 0 }
    items[id] = h
    h[where] = h[where] + n
  end
  for _, e in ipairs(AX.HouseChars()) do
    local c = e.c
    for id, n in pairs(c.bags or {}) do
      add(id, "bags", n)
    end
    for id, n in pairs(c.bank or {}) do
      add(id, "bank", n)
    end
    for id, n in pairs(c.mail or {}) do
      add(id, "mail", n)
    end
    local now = time()
    for _, a in ipairs(c.auctions or {}) do
      local ended = a.left and c.auctionsAt and a.left - (now - c.auctionsAt) <= 0
      if not a.sold and not ended then
        add(a.id, "ah", a.q or 1)
      end
    end
  end
  return items
end
AX.Holdings = Holdings

local function Value(id)
  local l = AX.latest[id]
  return AX.Usual(id) or AX.TSM("dbminbuyout", id) or (l and AX.Stats(l.s)) or AX.SellPrice(id)
end

---------------------------------------------------------------------------
-- Materials for the tracked crafts (times their quantities),
-- minus what every character of this house already holds.
---------------------------------------------------------------------------
function AX.ShoppingList()
  local p = U.Prefs()
  local need, crafts = {}, 0
  for _, prof in pairs(AX.RECIPES) do
    for spell, rec in pairs(prof.recipes) do
      if p.tracked[spell] then
        crafts = crafts + 1
        local n = p.qty[spell] or 1
        for id, q in rec[4]:gmatch("(%d+):(%d+)") do
          id = tonumber(id)
          need[id] = (need[id] or 0) + tonumber(q) * n
        end
      end
    end
  end
  local held, rows, total = Holdings(), {}, 0
  for id, n in pairs(need) do
    local h = held[id]
    local have = h and (h.bags + h.bank + h.mail) or 0
    local short = math.max(0, n - have)
    local r = { id = id, need = n, have = have, short = short }
    if short > 0 then
      local cost, top, left = AX.UnitCost(id, short)
      local _, src = AX.Current(id)
      r.cost, r.top = cost, top or AX.VendorPrice(id)
      r.src = left > 0 and "|cffff6666not enough listed|r" or AX.VendorPrice(id) and "vendor" or src == "TSM" and "AH (TSM price)" or "AH"
      total = total + cost
    else
      r.src = "|cff66ff66have enough|r"
    end
    rows[#rows + 1] = r
  end
  table.sort(rows, function(a, b)
    return (a.cost or 0) > (b.cost or 0)
  end)
  return rows, crafts, total
end

---------------------------------------------------------------------------
-- My auctions: each listing against the cheapest one of someone else.
---------------------------------------------------------------------------
function AX.MyAuctions(now)
  now = now or time()
  local rows = {}
  for _, ch in ipairs(AX.HouseChars()) do
    local c = ch.c
    for _, a in ipairs(c.auctions or {}) do
      local unit = a.u or a.b
      local r = { id = a.id, char = ch.key:match("^[^-]+"), q = a.q or 1, u = unit, sold = a.sold }
      if a.left and c.auctionsAt then
        r.left = math.max(0, a.left - (now - c.auctionsAt))
        -- time ran out since that character last looked: expired or sold, we can't tell
        r.gone = not a.sold and r.left == 0 or nil
      end
      local l = AX.latest[a.id]
      for _, t in ipairs(l and AX.Decode(l.s) or {}) do
        local others = t[2] - (t[3] or 0)
        if others > 0 then
          r.other = r.other or t[1]
          if unit and t[1] < unit then
            r.ahead = (r.ahead or 0) + others
          end
        end
      end
      if not r.other then
        r.other, r.tsm = AX.TSM("dbminbuyout", a.id), true
      end
      if r.other and unit and r.other < unit and not a.sold and not r.gone then
        r.by, r.repost = unit - r.other, math.max(1, r.other - 1)
      end
      rows[#rows + 1] = r
    end
  end
  table.sort(rows, function(a, b)
    if (a.by or -1) ~= (b.by or -1) then
      return (a.by or -1) > (b.by or -1)
    end
    if (a.gone or false) ~= (b.gone or false) then
      return not a.gone
    end
    local na, nb = AX.ItemName(a.id), AX.ItemName(b.id)
    if na ~= nb then
      return na < nb
    end
    return (a.char or "") < (b.char or "")
  end)
  return rows
end

---------------------------------------------------------------------------
-- Inventory: what every character of this house holds, valued.
---------------------------------------------------------------------------
local INV = {
  { "Item", 250, "LEFT", "name" },
  { "Bags", 70, nil, "bags" },
  { "Bank", 70, nil, "bank" },
  { "Mail", 70, nil, "mail" },
  { "On AH", 70, nil, "ah" },
  { "Total", 70, nil, "total" },
  { "Unit value", 110, nil, "unit" },
  { "Value", 110, nil, "value" },
}

function AX.Inventory()
  local rows, items, ah = {}, 0, 0
  for id, h in pairs(Holdings()) do
    h.total = h.bags + h.bank + h.mail + h.ah
    h.unit = Value(id)
    h.value = h.unit and h.unit * h.total
    if h.unit then
      items = items + h.unit * (h.total - h.ah)
      ah = ah + h.unit * h.ah
    end
    rows[#rows + 1] = h
  end
  table.sort(rows, function(a, b)
    return (a.value or 0) > (b.value or 0)
  end)
  local gold = 0
  for _, e in ipairs(AX.HouseChars()) do
    gold = gold + (e.c.gold or 0)
  end
  return rows, gold, items, ah
end

local function CreateInventory(parent, top)
  local p = Panel(parent)
  p.boxes = Boxes(p, top, { "Gold", "Items", "On auction", "Net worth" })
  p.title = Title(p, top - 70, "Inventory")
  local n = U.Fit(18, ROW)
  p.tbl = Table(p, top - 92, INV, n)
  Scrolls(p, p.tbl)
  Foot(
    p,
    top - 92 - 22 - n * ROW - 8,
    "Every character on this auction house, as of its last login (bank: last visit, "
      .. "mail: last mailbox). Valued at usual price (your price history first, then TSM), else the lowest listing, else vendor price."
  )
  return p
end

local function RefreshInventory(p)
  local rows, gold, items, ah = AX.Cached("inventory", AX.Inventory)
  p.boxes[1].value:SetText(M(gold))
  p.boxes[2].value:SetText(M(items))
  p.boxes[3].value:SetText(M(ah))
  p.boxes[4].value:SetText(M(gold + items + ah))
  p.title:SetText(("Inventory  |cff999999%d items|r"):format(#rows))
  Fill(p.tbl, rows, function(e)
    return { Name(e), N(e.bags), N(e.bank), N(e.mail), N(e.ah), N(e.total), M(e.unit), M(e.value) }
  end)
end

---------------------------------------------------------------------------
-- Price history of one item: the lowest ask of every scan.
---------------------------------------------------------------------------
-- Median lowest ask per hour of day: hours [1..24] = price, lowest, highest,
-- cheapest and dearest hour (1-based).
local function HourStats(pts)
  local byHour = {}
  for _, e in ipairs(pts) do
    local hr = tonumber(date("%H", e[1])) + 1
    byHour[hr] = byHour[hr] or {}
    table.insert(byHour[hr], e[2])
  end
  local hours, lo, hi, cheap, dear = {}, nil, nil, nil, nil
  for hr, list in pairs(byHour) do
    table.sort(list)
    local v = list[math.floor((#list + 1) / 2)]
    hours[hr] = v
    if not lo or v < lo then
      lo, cheap = v, hr
    end
    if not hi or v > hi then
      hi, dear = v, hr
    end
  end
  return hours, lo, hi, cheap, dear
end

function AX.PriceHistory(id, days, now)
  now = now or time()
  local pts = {}
  for _, scan in ipairs(AX.House().scans) do
    local s = scan.items[id]
    if s and now - scan.t <= days * DAY then
      local mn, q = AX.Stats(s)
      if mn then
        pts[#pts + 1] = { scan.t, mn, q }
      end
    end
  end
  table.sort(pts, function(a, b)
    return a[1] < b[1]
  end)
  local mins = {}
  for i, e in ipairs(pts) do
    mins[i] = e[2]
  end
  table.sort(mins)
  local st = { n = #pts, low = mins[1], high = mins[#mins], median = mins[math.floor((#mins + 1) / 2)] }
  if #pts >= 6 then
    local third = math.floor(#pts / 3)
    local function med(a, b)
      local l = {}
      for i = a, b do
        l[#l + 1] = pts[i][2]
      end
      table.sort(l)
      return l[math.floor((#l + 1) / 2)]
    end
    local first, last = med(1, third), med(#pts - third + 1, #pts)
    st.trend = first > 0 and last / first - 1 or nil
  end
  return pts, st
end

---------------------------------------------------------------------------
-- Vendor: listings under vendor price.
---------------------------------------------------------------------------
function AX.VendorFlips()
  local rows = {}
  for id, l in pairs(AX.latest) do
    local v = AX.SellPrice(id)
    if v and v > 1 then
      local n, cost = AX.BuyUpTo(l.s, v - 1)
      if n > 0 then
        rows[#rows + 1] = { id = id, now = AX.Stats(l.s), vendor = v, n = n, cost = cost, profit = n * v - cost, seen = l.t }
      end
    end
  end
  table.sort(rows, function(a, b)
    return a.profit > b.profit
  end)
  return rows
end

local FLIP = {
  { "Item", 300, "LEFT", "name" },
  { "Lowest ask", 110, nil, "now" },
  { "Vendor pays", 110, nil, "vendor" },
  { "Units", 80, nil, "n" },
  { "Cost", 110, nil, "cost" },
  { "Profit", 110, nil, "profit" },
  { "Seen", 90, nil, "seen" },
}

local function CreateVendor(parent, top)
  local p = Panel(parent)
  p.flipTitle = Title(p, top - 4, "")
  local n = U.Fit(22, ROW)
  p.flips = Table(p, top - 22, FLIP, n)
  Scrolls(p, p.flips)
  Foot(
    p,
    top - 22 - 22 - n * ROW - 8,
    "Listings priced below what a vendor pays for the item, from your latest scans. " .. "Buy by hand and sell to any vendor."
  )
  return p
end

local function RefreshVendor(p)
  local flips = AX.Cached("vendor", AX.VendorFlips)
  local sum = 0
  for _, f in ipairs(flips) do
    sum = sum + f.profit
  end
  p.flipTitle:SetText(("Vendor flips  |cff999999listings below what a vendor pays: %d, %s if you buy them all|r"):format(#flips, M(sum)))
  Fill(p.flips, flips, function(e)
    return { Name(e), M(e.now), M(e.vendor), N(e.n), M(e.cost), "|cff66ff66" .. M(e.profit) .. "|r", AX.Ago(e.seen) }
  end)
end

-- Skill-up thresholds of a recipe: learn level, yellow, grey. From
-- Sources.lua (Wowhead Classic) when we have it, else estimated.
-- ponytail: Forever-only recipes guess learn = 2*yellow - grey; real levels need a source for them.
local function Thresholds(spell, r)
  local s = AX.SOURCES and AX.SOURCES[spell]
  if s then
    local learn = math.max(1, s[1])
    -- a recipe you know can be crafted at any skill; a free trainer recipe with no orange level is
    -- one the profession teaches at once (the source lists its yellow level as "learned at")
    if r.known == "me" or (s[2] == 0 and s[6] == "trainer" and (s[7] or 0) == 0 and not s[8]) then
      learn = 1
    end
    local yellow = math.max(s[3], learn)
    return learn, yellow, math.max(s[5], yellow + 1), s
  end
  if r.yellow and r.grey and r.grey > r.yellow then
    return math.max(1, 2 * r.yellow - r.grey), r.yellow, r.grey
  end
end

-- What learning a recipe costs and how: known (0), trainer / vendor (their
-- price), a drop or quest recipe only when its recipe item is on the AH.
local function Acquire(r, s)
  if r.known == "me" then
    return 0, "known"
  end
  if not s then
    return nil
  end
  if s[6] == "trainer" then
    return s[7], "trainer"
  end
  if s[6] == "vendor" then -- price 0 and no cost item = price not known yet: leave it out rather than call it free
    -- also out: recipes bought with a currency (e.g. Merchant's Favor), which gold can't buy
    if s[7] == 0 and (not s[11] or s[11][3] == "currency") then
      return nil
    end
    return AX.RecipePrice(s), "vendor", s[9]
  end
  local item = s[8] or U.RecipeItem(r.name)
  local tiers = item and AX.Current(item)
  if tiers and tiers[1] then
    return tiers[1][1], "AH", nil, item
  end
end

-- What one craft of a recipe's reagents costs for the plan, and its materials.
-- A reagent nobody lists that a recipe of this profession makes (Mote from
-- Strange Dust) is priced as that craft; `needs` is the skill its recipe wants.
local function SkillMats(reagents, makers, depth)
  local cost, mats, missing, needs = 0, {}, false, 0
  for id, qty in reagents:gmatch("(%d+):(%d+)") do
    id, qty = tonumber(id), tonumber(qty)
    local total, _, left = AX.UnitCost(id, qty)
    local m = { id = id, qty = qty, vendor = AX.VendorPrice(id), src = select(2, AX.Current(id)) }
    local mk = left > 0 and depth < 2 and makers[id]
    if mk then
      local each, sub, miss, need = SkillMats(mk.reagents, makers, depth + 1)
      if not miss then
        total, left = each * qty / mk.count, 0
        m.src, m.craft, m.from, m.count, m.via = "craft", mk.name, sub, mk.count, mk.spell
        needs = math.max(needs, mk.learn or 0, need)
      end
    end
    m.cost = total
    cost = cost + total
    missing = missing or left > 0
    mats[#mats + 1] = m
  end
  return cost, mats, missing, needs
end

-- Every recipe of a profession that gives skill, priced on its materials only
-- (what it sells for doesn't matter here): the ones that make an item and the
-- ones that make none (enchants, AX.SKILL_SPELLS).
local function SkillRecipes(skill, knownOnly)
  local mine, alts = AX.KnownSets()
  local list, makers = {}, {}
  for spell, rec in pairs(AX.RECIPES[skill].recipes) do
    list[#list + 1] = { spell, rec[1], rec[2], rec[4], rec[5], rec[6] }
    local s = AX.SOURCES and AX.SOURCES[spell]
    local cur = makers[rec[2]]
    if not cur or (s and s[1] or 0) < (cur.learn or 0) then
      makers[rec[2]] = { name = rec[1], spell = spell, reagents = rec[4], count = rec[3], learn = s and s[1] or rec[5] }
    end
  end
  for spell, rec in pairs(AX.SKILL_SPELLS and AX.SKILL_SPELLS[skill] or {}) do
    list[#list + 1] = { spell, rec[1], nil, rec[2], rec[3], rec[4] }
  end
  local out = {}
  for _, e in ipairs(list) do
    local spell, name = e[1], e[2]
    local known = (mine[spell] or mine[name]) and "me" or ((alts[spell] or alts[name]) and "alt") or nil
    if known or not knownOnly then
      local cost, mats, missing, needs = SkillMats(e[4], makers, 0)
      if not missing and cost > 0 then
        out[#out + 1] =
          { spell = spell, name = name, out = e[3], cost = cost, mats = mats, yellow = e[5], grey = e[6], known = known, needs = needs }
      end
    end
  end
  table.sort(out, function(a, b)
    return a.spell < b.spell
  end)
  return out
end
AX.SkillRecipes = SkillRecipes

-- How many standard deviations of bad luck the plan prices in when it picks a recipe
-- for a point: 1 makes a 50% yellow craft count as 3.4 tries, not 2.
local RISK = 1

-- Greedy cheapest path from `rank` to `target`: each point goes to the recipe
-- with the lowest expected cost for it: materials / chance, plus the recipe's
-- price spread over the points it can still give. Trainer and vendor recipes
-- are always available; drops only when their recipe is listed. Chance is 100%
-- below yellow (orange) and falls linearly to 0 at grey ((grey - skill) / (grey - yellow)).
-- Time-gated recipes (AX.COOLDOWN) get as many crafts as fit in `wait`
-- seconds (one now, one per cooldown after it); none when wait is nil.
-- ponytail: greedy per point, not a global optimum; good enough while recipes are few per bracket.
function AX.SkillPlan(skill, rank, target, knownOnly, wait)
  local cands = {}
  for _, r in ipairs(SkillRecipes(skill, knownOnly)) do
    local learn, yellow, grey, s = Thresholds(r.spell, r)
    local acquire, how, npc, item = Acquire(r, s)
    if learn and acquire then
      local cd = AX.COOLDOWN and AX.COOLDOWN[r.spell]
      cands[#cands + 1] = {
        r = r,
        learn = learn,
        start = math.max(learn, r.needs), -- a reagent made by a recipe learned later waits for it
        yellow = yellow,
        grey = grey,
        acquire = acquire,
        how = how,
        npc = npc,
        item = item,
        vendors = s and s[10],
        costItem = s and s[11],
        cd = cd,
        left = cd and (wait and math.floor(wait / cd) + 1 or 0),
      }
    end
  end
  local plan, mats, recipes, cur = {}, 0, 0, nil
  for at = rank, target - 1 do
    local best, bestScore, bestChance
    for _, c in ipairs(cands) do
      local chance = at < c.yellow and 1 or (c.grey - at) / (c.grey - c.yellow)
      if at >= c.start and at < c.grey and (not c.left or c.left >= 1 / chance) then
        -- risk-averse: the expected crafts plus RISK standard deviations, so a cheap yellow
        -- recipe has to be clearly cheaper to beat an orange one
        local crafts = (1 + RISK * math.sqrt(1 - chance)) / chance
        local score = c.r.cost * crafts + (c.bought and 0 or c.acquire / math.max(1, math.min(c.grey, target) - at))
        if not bestScore or score < bestScore then
          best, bestScore, bestChance = c, score, chance
        end
      end
    end
    if not best then
      break
    end
    local mean, var = 1 / bestChance, (1 - bestChance) / bestChance ^ 2
    if best.left then
      best.left = best.left - mean
    end
    if cur and cur.c == best then
      cur.to, cur.mean, cur.var, cur.chanceEnd = at + 1, cur.mean + mean, cur.var + var, bestChance
    else
      cur = {
        c = best,
        id = best.r.out,
        name = best.r.name,
        from = at,
        to = at + 1,
        mean = mean,
        var = var,
        chance = bestChance,
        each = best.r.cost,
        how = best.how,
        npc = best.npc,
        learn = best.learn,
        acquire = not best.bought and best.acquire or 0,
        spell = best.r.spell,
        mats = best.r.mats,
        vendors = best.vendors,
        costItem = best.costItem,
        cd = best.cd,
      }
      plan[#plan + 1] = cur
      if not best.bought then
        recipes = recipes + best.acquire
      end
      best.bought = true
    end
  end
  -- crafts to plan for: the expected number plus one standard deviation of the step (each
  -- point is a run of tries at its chance), so the counts hold up on a run of bad luck
  for _, e in ipairs(plan) do
    e.crafts = e.mean + math.sqrt(e.var)
    e.cost = e.each * e.crafts
    mats = mats + e.cost
  end
  return plan, mats, recipes
end

---------------------------------------------------------------------------
-- Skill Up tab
---------------------------------------------------------------------------
-- Materials the whole plan needs (each step's crafts rounded up), minus what
-- every character on this house holds; priced up the real listings.
function AX.PlanMaterials(plan)
  local need, order = {}, {}
  local function add(m, n)
    if m.from then -- made by another recipe: shop for what that recipe uses
      for _, sub in ipairs(m.from) do
        add(sub, math.ceil(m.qty * n / m.count))
      end
      return
    end
    if not need[m.id] then
      order[#order + 1] = m.id
    end
    need[m.id] = (need[m.id] or 0) + m.qty * n
  end
  for _, e in ipairs(plan) do
    for _, m in ipairs(e.mats or {}) do
      add(m, math.ceil(e.crafts))
    end
  end
  local held, out = AX.Holdings(), {}
  for _, id in ipairs(order) do
    local h = held[id]
    local have = h and (h.bags + h.bank + h.mail) or 0
    local short = math.max(0, need[id] - have)
    local cost, top, left, ah = AX.UnitCost(id, short)
    out[#out + 1] = {
      id = id,
      qty = short,
      need = need[id],
      have = have,
      cost = cost,
      top = top,
      missing = left,
      ah = ah,
      vendor = AX.VendorPrice(id),
    }
  end
  return out
end

-- What a vendor recipe costs: its gold price plus any item it is paid with, at
-- that item's usual price (unknown when it is not on the AH).
function AX.RecipePrice(s)
  local item = s[11]
  return s[7] + (item and item[3] ~= "currency" and (AX.Usual(item[1]) or 0) * item[2] or 0)
end

-- What a vendor recipe costs: "1g 50s", "120 Merchant's Favor", "50s + 2x Item";
-- `unknown` (default 0 gold) when nothing is known. ci = { item or currency id, count, "currency"? }.
function AX.RecipeCostText(copper, ci, unknown)
  local parts = {}
  if copper and copper > 0 then
    parts[1] = AX.Money(copper)
  end
  if ci then
    parts[#parts + 1] = ci[3] == "currency" and ("%d %s"):format(ci[2], AX.CURRENCIES and AX.CURRENCIES[ci[1]] or ("currency " .. ci[1]))
      or ("%dx %s"):format(ci[2], AX.ItemName(ci[1]))
  end
  return #parts > 0 and table.concat(parts, " + ") or unknown or AX.Money(0)
end

-- The vendor of a recipe for the player's faction: friendly first, then neutral.
function AX.RecipeVendor(ids)
  if not (ids and AX.VENDORS) then
    return
  end
  local side = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and 7 or 6
  local best
  for _, id in ipairs(ids) do
    local v = AX.VENDORS[id]
    if v and v[side] == 1 then
      return v
    end
    if v and v[side] == 0 and not best then
      best = v
    end
  end
  return best or AX.VENDORS[ids[1]]
end

-- Map pin on the vendor (and a TomTom arrow when TomTom is loaded).
local function PinVendor(v, price, item)
  local where = v[2] and ("%s %.1f, %.1f"):format(v[3], v[4], v[5]) or "location unknown"
  local cost = AX.RecipeCostText(price, item)
  AX.Print(("%s sells the recipe for %s: %s."):format(v[1], cost, where))
  if not v[2] then
    return
  end
  if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
    pcall(function()
      C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(v[2], v[4] / 100, v[5] / 100))
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
      end
    end)
    AX.Print("map pin set; open the map to see it.")
  end
  if TomTom and TomTom.AddWaypoint then
    pcall(TomTom.AddWaypoint, TomTom, v[2], v[4] / 100, v[5] / 100, { title = v[1] })
  end
end

-- "vendor  Name, Zone" for a plan step's recipe.
local function VendorText(e)
  local v = AX.RecipeVendor(e.vendors)
  local who = v and (v[1] .. (v[3] and (", " .. v[3]) or "")) or e.npc
  return "|cff66ccffvendor|r" .. (who and (" |cffffd100" .. who .. "|r") or " |cff999999(unknown)|r")
end

AX.PinVendor = PinVendor
local skillTarget
local CD_STEPS =
  { { nil, "Cooldowns: skip" }, { 86400, "Cooldowns: 1 day" }, { 3 * 86400, "Cooldowns: 3 days" }, { 7 * 86400, "Cooldowns: 1 week" } }
local cdStep = 1
local function CdTime(sec)
  if sec < 3600 then
    return ("%dm"):format(sec / 60)
  end
  if sec < 2 * 86400 then
    return ("%dh"):format(sec / 3600 + 0.5)
  end
  return ("%.1fd"):format(sec / 86400)
end
local skillOpen = {}
AX.skillOpen = skillOpen -- expanded plan steps (tests open one)
local PLAN = {
  { "Craft", 200, "LEFT", "name" },
  { "Skill", 70, "CENTER", "from" },
  { "Crafts", 56, nil, "crafts" },
  { "Chance", 56, nil, "chance" },
  { "Mats each", 90, nil, "each" },
  { "Step cost", 96, nil, "cost" },
  { "Recipe from", 160, "LEFT", "how" },
  { "Recipe cost", 90, nil, "acquire" },
  { "Learn", 40, nil, "learn" },
  { "Wait", 50, nil, "waitT" },
}

local function SkillState()
  local skill = U.Skill()
  local prof = AX.RECIPES[skill].name
  local sk = (AX.Char().skills or {})[prof]
  local rank, cap = sk and sk.r or 1, sk and sk.m or 300
  if cap <= rank then
    cap = 300
  end
  return skill, prof, math.max(1, rank), cap
end

local function CreateSkillUp(parent, top)
  local p = Panel(parent)
  p.boxes = Boxes(p, top, { "Skill", "Materials", "Recipes to learn", "Total" })
  p.title = Title(p, top - 70, "")
  p.targets = {}
  for i, t in ipairs({ 75, 150, 225, 300 }) do
    local b = U.Button(p, "to " .. t, 52, function()
      skillTarget = t
      AX.RefreshCrafts()
    end, 20)
    b:SetPoint("TOPRIGHT", -U.PAD - 112 - (4 - i) * 56, top - 68)
    b.days = t
    p.targets[i] = b
  end
  p.cdBtn = U.Button(p, CD_STEPS[1][2], 120, function()
    cdStep = cdStep % #CD_STEPS + 1
    AX.RefreshCrafts()
  end, 20)
  p.cdBtn:SetPoint("TOPRIGHT", -U.PAD - 112 - 4 * 56 - 4, top - 68)
  p.cdBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Time-gated recipes")
    GameTooltip:AddLine(
      "Transmutes and the like have a cooldown. Skip leaves them out; a time lets the plan use as many "
        .. "crafts as fit (one now, then one per cooldown). Wait shows how long a step takes.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  p.cdBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  p.dayBtns = p.targets
  local track = U.Button(p, "Shop all", 100, function()
    if not (p.plan and p.plan[1]) then
      return AX.Print("no plan yet: scan this profession's materials first.")
    end
    local pr = U.Prefs()
    for _, e in ipairs(p.plan) do
      pr.tracked[e.spell] = true
      pr.qty[e.spell] = math.ceil(e.crafts) > 1 and math.ceil(e.crafts) or nil
    end
    AX.StockUp({ { name = "the skill-up plan", mats = AX.PlanMaterials(p.plan) } }, true)
    AX.OpenTab("cart")
  end, 20)
  track:SetPoint("TOPRIGHT", -U.PAD, top - 68)
  local n = U.Fit(18, ROW)
  p.tbl = Table(p, top - 92, PLAN, n)
  p.tbl.pick = "skillup"
  p.tbl.click = function(e, button)
    if button ~= "LeftButton" then
      return
    end
    if e.pin then
      PinVendor(e.pin, e.price, e.item)
      return true
    end
    if e.step then
      skillOpen[e.spell] = not skillOpen[e.spell]
      AX.RefreshCrafts()
      return true
    end
  end
  Scrolls(p, p.tbl)
  Foot(
    p,
    top - 92 - 22 - n * ROW - 8,
    "Click a step for its materials (and where to buy a vendor recipe; click that line for a map pin). Shop all ticks "
      .. "the plan's crafts and adds every material you are short of to the plan, so they go in the Cart and tint in the AH. "
      .. "Cheapest cost per skill point at current prices (fresh scans, else TSM), counting bad luck: orange recipes "
      .. "are preferred, and craft counts cover a run of failed skill-ups on yellow and green steps. "
      .. "Enchants count too, and a reagent nobody lists is priced as the craft that makes it. "
      .. "Trainer and vendor recipes always count; drop recipes only when listed on the AH. Learn levels from Wowhead Classic; "
      .. "WoW Forever-only recipes count only once you know them."
  )
  return p
end

local function RefreshSkillUp(p)
  local skill, prof, rank, cap = SkillState()
  local target = math.min(skillTarget or cap, 300)
  if target <= rank then
    target = math.min(300, cap > rank and cap or 300)
  end
  local plan, mats, recipes = AX.SkillPlan(skill, rank, target, U.KnownOnly(), CD_STEPS[cdStep][1])
  p.cdBtn:SetText(CD_STEPS[cdStep][2])
  for _, e in ipairs(plan) do
    e.waitT = e.cd and (math.ceil(e.crafts) - 1) * e.cd or 0
  end
  p.plan = plan
  local reach = plan[#plan] and plan[#plan].to or rank
  p.boxes[1].value:SetText(("%s %d"):format(prof, rank))
  p.boxes[1].note:SetText("cap " .. cap)
  p.boxes[2].value:SetText(M(mats))
  p.boxes[3].value:SetText(M(recipes))
  p.boxes[4].value:SetText(M(mats + recipes))
  p.title:SetText(
    ("Skill Up  |cff999999%d to %d%s|r"):format(
      rank,
      reach,
      reach < target and ("  (no priced recipe past " .. reach .. "; scan its materials)") or ""
    )
  )
  MarkDays(p, skillTarget or 0)
  local list = {}
  for _, e in ipairs(AX.SortRows(plan, p.tbl.s)) do
    e.step, e.open, e.cartQty = true, skillOpen[e.spell] or nil, math.ceil(e.crafts or 1)
    list[#list + 1] = e
    if skillOpen[e.spell] then
      local n = math.ceil(e.crafts)
      for _, m in ipairs(e.mats or {}) do
        local need = m.qty * n
        local cost = m.from and m.cost * n or AX.UnitCost(m.id, need)
        list[#list + 1] = {
          id = m.id,
          parent = e.spell,
          mat = true,
          child = true,
          need = need,
          cost = cost,
          src = m.vendor and "vendor" or m.src,
          craft = m.craft,
        }
      end
      local v = e.how == "vendor" and AX.RecipeVendor(e.vendors)
      if v then
        list[#list + 1] = { pin = v, child = true, price = e.acquire, item = e.costItem }
      end
    end
  end
  Fill(p.tbl, list, function(e)
    if e.mat then
      return {
        Name(e),
        "",
        N(e.need),
        "",
        M(e.need > 0 and e.cost / e.need or nil),
        M(e.cost),
        e.src == "vendor" and "|cff66ccffvendor|r"
          or e.craft and ("|cffffd100craft|r " .. e.craft)
          or e.src == "TSM" and "AH (TSM price)"
          or "AH",
        "",
        "",
      }
    end
    if e.pin then
      local v = e.pin
      return {
        "|cff66ccffRecipe from " .. v[1] .. "|r",
        "",
        "",
        "",
        "",
        "",
        v[2] and ("|cffffd100%s %.0f,%.0f|r (pin)"):format(v[3], v[4], v[5]) or "|cff999999location unknown|r",
        M(e.price),
        "",
      }
    end
    local how = e.how == "known" and "|cff66ff66known|r"
      or e.how == "trainer" and "trainer"
      or e.how == "vendor" and VendorText(e)
      or "|cffffd100AH|r"
    return {
      (skillOpen[e.spell] and "|cffffd100-|r " or "|cffffd100+|r ") .. Name(e),
      e.from .. "-" .. e.to,
      N(math.ceil(e.crafts)),
      (e.chanceEnd and Pct(e.chanceEnd) ~= Pct(e.chance)) and (Pct(e.chance):gsub("%%", "") .. "-" .. Pct(e.chanceEnd)) or Pct(e.chance),
      M(e.each),
      M(e.cost),
      how,
      e.acquire > 0 and M(e.acquire) or "",
      tostring(e.learn),
      e.cd and ("|cffff9933" .. (e.waitT > 0 and CdTime(e.waitT) or "cd") .. "|r") or "",
    }
  end, true)
end

---------------------------------------------------------------------------
-- Raid: consumables raiders buy (Razmosis's WoW Forever raid prep list),
-- as craft flips (materials vs sale) and timed flips (buy under the usual
-- price, sell over it; cheapest / dearest hour of day from your scans).
---------------------------------------------------------------------------
local RAID = {
  { "Flask", 17635, 13510 },
  { "Flask", 17636, 13511 },
  { "Flask", 17637, 13512 },
  { "Flask", 1293560, 274274 },
  { "Flask", 1293559, 274273 },
  { "Flask", 1293562, 274276 },
  { "Flask", 1293561, 274275 },
  { "Elixir", 17571, 13452 },
  { "Elixir", 1250777, 250328 },
  { "Elixir", 1250782, 250333 },
  { "Elixir", 1250786, 250337 },
  { "Elixir", 1250790, 250341 },
  { "Elixir", 1250797, 250348 },
  { "Elixir", 1250778, 250329 },
  { "Elixir", 1250800, 250351 },
  { "Elixir", 26277, 21546 },
  { "Elixir", 17557, 13453 },
  { "Elixir", 1250792, 250343 },
  { "Elixir", 17573, 13454 },
  { "Elixir", 11476, 9264 },
  { "Elixir", nil, 12820 },
  { "Potion", 17580, 13444 },
  { "Potion", 1251747, 250949 },
  { "Potion", 17570, 13455 },
  { "Potion", 1251740, 250943 },
  { "Potion", 17552, 13442 },
  { "Potion", 1251734, 250937 },
  { "Potion", 17574, 13457 },
  { "Potion", 1244436, 13446 },
  { "Potion", 1231583, 241650 },
  { "Potion", 6624, 5634 },
  { "Rune", nil, 20520 },
  { "Rune", nil, 12662 },
  { "Food", 1250146, 250069 },
  { "Food", 1249962, 249870 },
  { "Food", 1250145, 250068 },
  { "Food", 24801, 20452 },
  { "Food", 18245, 13933 },
  { "Other", nil, 18042 },
  { "Other", nil, 10309 },
  { "Other", nil, 10310 },
  { "Other", 9513, 7676 },
  { "Other", 11343, 8928 },
  { "Other", 22757, 18262 },
  { "Reagent", nil, 21177 },
  { "Reagent", nil, 17030 },
  { "Reagent", nil, 17020 },
  { "Reagent", nil, 17026 },
  { "Reagent", nil, 17029 },
  { "Reagent", nil, 18297 },
}
local FLIP_PCT = 0.15

local spellRec
local function RecipeBySpell(spell)
  if not spellRec then
    spellRec = {}
    for _, prof in pairs(AX.RECIPES) do
      for sid, rec in pairs(prof.recipes) do
        spellRec[sid] = rec
      end
    end
  end
  return spellRec[spell]
end

function AX.RaidRows(now)
  local rows = {}
  for _, it in ipairs(RAID) do
    local cat, spell, id = it[1], it[2], it[3]
    local e = { id = id, cat = cat }
    local rec = spell and RecipeBySpell(spell)
    local r = rec and AX.PriceRecipe(rec, 1)
    if r and not r.missing then
      e.cost, e.sale, e.profit = r.cost, r.sale, r.profit
    end
    if r then
      e.spell, e.mats = spell, r.mats
    end
    local src = spell and AX.SOURCES and AX.SOURCES[spell]
    if src and src[6] == "vendor" then
      e.vendors, e.recipeCost, e.costItem = src[10], AX.RecipePrice(src), src[11]
    end
    local tiers = AX.Current(id)
    e.now = tiers[1] and tiers[1][1]
    local pts, st = AX.PriceHistory(id, 7, now)
    e.usual = st.n >= 3 and st.median or AX.Usual(id)
    if e.now and e.usual and e.usual > 0 then
      e.vs = e.now / e.usual - 1
      e.flip = e.vs <= -FLIP_PCT and "Buy" or e.vs >= FLIP_PCT and "Sell" or "Hold"
    end
    local _, _, _, cheap, dear = HourStats(pts)
    if cheap ~= dear then
      e.buyhr, e.sellhr = cheap, dear
    end
    e.sold = AX.GonePerDay(id)
    rows[#rows + 1] = e
  end
  return rows
end

local RAIDC = {
  { "Item", 184, "LEFT", "name" },
  { "Type", 60, "LEFT", "cat" },
  { "Craft cost", 80, nil, "cost" },
  { "Sells for", 80, nil, "sale" },
  { "Craft profit", 80, nil, "profit" },
  { "Now", 76, nil, "now" },
  { "Usual", 76, nil, "usual" },
  { "vs", 54, nil, "vs" },
  { "Buy hr", 56, nil, "buyhr" },
  { "Sell hr", 56, nil, "sellhr" },
  { "Sold/d", 46, nil, "sold" },
  { "Flip", 62, nil, "flip" },
}
local FLIPC = { Buy = "|cff66ff66Buy|r", Sell = "|cffffd100Sell|r", Hold = "|cff999999Hold|r" }
local DASH = "|cff555555-|r"

local function Hr(h)
  return h and ("%02d:00"):format(h - 1) or DASH
end

-- Raw materials of the raid crafts: every reagent, with crafted in-between
-- reagents (Stonescale Oil, Fire Oil, ...) broken down to what they're made of.
-- Vendor goods (vials, spices, water) are left out; transmutes are not broken down.
local byOutput
local function MakerOf(id)
  if not byOutput then
    byOutput = {}
    for _, prof in pairs(AX.RECIPES or {}) do
      for _, rec in pairs(prof.recipes) do
        if not rec[1]:find("^Transmute") and not byOutput[rec[2]] then
          byOutput[rec[2]] = rec
        end
      end
    end
  end
  return byOutput[id]
end

-- vials, spices, drinks and poison dust: sold by vendors even before you've visited one
local VENDOR_GOODS = {
  [159] = true,
  [1179] = true,
  [2678] = true,
  [2692] = true,
  [3371] = true,
  [3372] = true,
  [3713] = true,
  [8766] = true,
  [8924] = true,
  [8925] = true,
  [18256] = true,
}

local function AddRaw(raw, id, qty, product, depth)
  if VENDOR_GOODS[id] or AX.VendorPrice(id) then
    return
  end
  local rec = depth < 3 and MakerOf(id)
  if rec then
    for rid, q in rec[4]:gmatch("(%d+):(%d+)") do
      AddRaw(raw, tonumber(rid), qty * tonumber(q) / rec[3], product, depth + 1)
    end
    return
  end
  local m = raw[id]
  if not m then
    m = { id = id, uses = 0, need = 0, used = {} }
    raw[id] = m
  end
  if not m.used[product.id] then
    m.used[product.id] = product
    m.uses = m.uses + 1
  end
  m.need = m.need + qty
end

function AX.RaidRawRows(now)
  local raw = {}
  for _, it in ipairs(RAID) do
    local spell, id = it[2], it[3]
    local rec = spell and RecipeBySpell(spell)
    if rec then
      local product = { id = id, spell = spell }
      for rid, q in rec[4]:gmatch("(%d+):(%d+)") do
        AddRaw(raw, tonumber(rid), tonumber(q) / rec[3], product, 0)
      end
    end
  end
  local rows = {}
  for id, m in pairs(raw) do
    local tiers = AX.Current(id)
    m.now = tiers[1] and tiers[1][1]
    local pts, st = AX.PriceHistory(id, 7, now)
    m.usual = st.n >= 3 and st.median or AX.Usual(id)
    if m.now and m.usual and m.usual > 0 then
      m.vs = m.now / m.usual - 1
      m.flip = m.vs <= -FLIP_PCT and "Buy" or m.vs >= FLIP_PCT and "Sell" or "Hold"
    end
    m.market = AX.Usual(id)
    if m.now and m.market and m.market > 0 then
      m.vsmkt = m.now / m.market - 1
    end
    local _, _, _, cheap, dear = HourStats(pts)
    if cheap ~= dear then
      m.buyhr, m.sellhr = cheap, dear
    end
    m.sold = AX.GonePerDay(id)
    rows[#rows + 1] = m
  end
  table.sort(rows, function(a, b)
    if a.uses ~= b.uses then
      return a.uses > b.uses
    end
    return a.id < b.id
  end)
  return rows
end

local RAWC = {
  { "Material", 234, "LEFT", "name" },
  { "Recipes", 56, nil, "uses" },
  { "Now", 76, nil, "now" },
  { "Usual", 76, nil, "usual" },
  { "vs", 54, nil, "vs" },
  { "Market", 76, nil, "market" },
  { "vs market", 114, nil, "vsmkt" },
  { "Buy hr", 56, nil, "buyhr" },
  { "Sell hr", 56, nil, "sellhr" },
  { "Sold/d", 50, nil, "sold" },
  { "Flip", 62, nil, "flip" },
}

local raidOpen, raidQty, rawOpen = {}, 5, {}
AX.raidOpen, AX.rawOpen = raidOpen, rawOpen -- expanded rows (tests open them)
local raidView = "crafts"

local VIEWS = { { "crafts", "Consumables" }, { "raw", "Raw materials" } }
local function ShowView(p)
  p.crafts:SetShown(raidView == "crafts")
  p.raw:SetShown(raidView == "raw")
  for _, b in ipairs(p.viewBtns) do
    local on, A = b.view == raidView, U.ACCENT
    b:SetBackdropBorderColor(unpack(on and A or U.EDGE))
    b:GetFontString():SetTextColor(on and A[1] or 1, on and A[2] or 1, on and A[3] or 1)
  end
end
function AX.RaidView(v)
  raidView = v
end

local function CreateRaid(parent, top)
  local p = Panel(parent)
  p.viewBtns = {}
  for i, v in ipairs(VIEWS) do
    local b = U.Button(p, v[2], 110, function()
      raidView = v[1]
      AX.RefreshCrafts()
    end, 20)
    b:SetPoint("TOPLEFT", U.PAD + (i - 1) * 114, top)
    b.view = v[1]
    p.viewBtns[i] = b
  end
  local rows = U.Fit(20, ROW)
  local tableY = top - 50
  local footY = tableY - 22 - rows * ROW - 8

  -- Consumables
  local c = Panel(p)
  p.crafts = c
  c.title = Title(c, top - 30, "")
  c.dayBtns = {}
  for i, n in ipairs({ 1, 5, 10, 20 }) do
    local b = U.Button(c, "x" .. n, 40, function()
      raidQty = n
      AX.RefreshCrafts()
    end, 20)
    b:SetPoint("TOPRIGHT", -U.PAD - 112 - (4 - i) * 44, top)
    b.days = n
    c.dayBtns[i] = b
  end
  local shop = U.Button(c, "Shop open", 100, function()
    local plan = {}
    for _, e in ipairs(c.rows or {}) do
      if raidOpen[e.id] and e.mats then
        plan[#plan + 1] = { mats = e.mats, crafts = raidQty, spell = e.spell }
      end
    end
    if #plan == 0 then
      return AX.Print("open the crafts you want (click them), pick how many, then Shop open.")
    end
    local pr = U.Prefs()
    for _, e in ipairs(plan) do
      pr.tracked[e.spell] = true
      pr.qty[e.spell] = raidQty > 1 and raidQty or nil
    end
    AX.StockUp({ { name = ("%d raid crafts x%d"):format(#plan, raidQty), mats = AX.PlanMaterials(plan) } }, true)
    AX.OpenTab("cart")
  end, 20)
  shop:SetPoint("TOPRIGHT", -U.PAD, top)
  c.tbl = Table(c, tableY, RAIDC, rows)
  c.tbl.pick = "raid"
  c.tbl.click = function(e, button)
    if button ~= "LeftButton" then
      return
    end
    if e.pin then
      PinVendor(e.pin, e.price, e.item)
      return true
    end
    if e.top and (e.mats or e.vendors) then
      raidOpen[e.id] = not raidOpen[e.id]
      AX.RefreshCrafts()
      return true
    end
  end
  Foot(
    c,
    footY,
    "Click a craft (+) for its materials and, for a vendor recipe, where to buy it (click that line for a map pin). "
      .. "Shop open adds the materials of every open craft, times x1/x5/x10/x20, to the plan and the Cart. "
      .. "Craft flip: materials now vs the post price after the 5% cut. "
      .. "Timed flip: Buy when the lowest ask is 15%+ under the 7-day median, Sell when 15%+ over; buy and sell hours are the "
      .. "cheapest and dearest hour of day in your scans (your clock). Stock up before raid nights, sell on them."
  )

  -- Raw materials
  local r = Panel(p)
  p.raw = r
  r.title = Title(r, top - 30, "")
  r.tbl = Table(r, tableY, RAWC, rows)
  r.tbl.pick = "raw"
  r.tbl.click = function(e, button)
    if button == "LeftButton" and e.top then
      rawOpen[e.id] = not rawOpen[e.id]
      AX.RefreshCrafts()
      return true
    end
  end
  Foot(
    r,
    footY,
    "Raw materials of the raid crafts: crafted in-between reagents (oils) are broken down to what they're made of; "
      .. "vendor goods are left out. Recipes: how many raid crafts use it (click a row to list them). "
      .. "Usual: 7-day median of your scans. Market: TSM market value; vs market says if the lowest ask is above or below it. "
      .. "Flip: Buy when 15%+ under usual, Sell when 15%+ over. Buy and sell hours are the cheapest and dearest hour of day in your scans."
  )

  p.Scroll = function(_, delta)
    local t = raidView == "raw" and r.tbl or c.tbl
    t.offset = t.offset - delta * 3
  end
  return p
end

local function RefreshRaidCrafts(p)
  local rows = AX.Cached("raid", AX.RaidRows)
  p.rows = rows
  MarkDays(p, raidQty)
  p.title:SetText(("Raid consumables  |cff999999%d items: craft flips and timed flips|r"):format(#rows))
  local list = {}
  for _, e in ipairs(AX.SortRows(rows, p.tbl.s)) do
    e.top, e.open, e.cartQty = true, raidOpen[e.id] or nil, raidQty
    list[#list + 1] = e
    if raidOpen[e.id] then
      for _, m in ipairs(e.mats or {}) do
        local need = m.qty * raidQty
        list[#list + 1] = {
          id = m.id,
          parent = e.id,
          mat = true,
          child = true,
          need = need,
          cost = (AX.UnitCost(m.id, need)),
          src = m.vendor and "vendor" or m.src,
        }
      end
      local v = AX.RecipeVendor(e.vendors)
      if v then
        list[#list + 1] = { pin = v, child = true, price = e.recipeCost, item = e.costItem }
      end
    end
  end
  Fill(p.tbl, list, function(e)
    if e.mat then
      return {
        Name(e),
        N(e.need),
        M(e.cost),
        M(e.need > 0 and e.cost / e.need or nil),
        "",
        e.src == "vendor" and "|cff66ccffvendor|r" or e.src == "TSM" and "AH (TSM)" or "AH",
      }
    end
    if e.pin then
      local v = e.pin
      return {
        "|cff66ccffRecipe: " .. v[1] .. "|r",
        "",
        M(e.price),
        "",
        "",
        v[2] and ("|cffffd100" .. v[3] .. "|r") or "|cff999999unknown|r",
        v[2] and ("|cffffd100%.0f,%.0f|r"):format(v[4], v[5]) or "",
        "",
        "",
        "",
        "",
        v[2] and "|cffffd100pin|r" or "",
      }
    end
    local mark = (e.mats or e.vendors) and (raidOpen[e.id] and "|cffffd100-|r " or "|cffffd100+|r ") or "  "
    return {
      mark .. Name(e),
      e.cat,
      M(e.cost),
      M(e.sale),
      e.profit and U.Color(e.profit, M(e.profit)) or DASH,
      M(e.now),
      M(e.usual),
      e.vs and U.Color(-e.vs, ("%+d%%"):format(math.floor(e.vs * 100 + 0.5))) or DASH,
      Hr(e.buyhr),
      Hr(e.sellhr),
      e.sold and ("%.1f"):format(e.sold) or DASH,
      FLIPC[e.flip] or DASH,
    }
  end, true)
end

local function VsMarket(v)
  if not v then
    return DASH
  end
  local pct = math.floor(math.abs(v) * 100 + 0.5)
  if pct == 0 then
    return "|cff999999at market|r"
  end
  return v < 0 and ("|cff66ff66below %d%%|r"):format(pct) or ("|cffff6666above %d%%|r"):format(pct)
end

local function RefreshRaidRaw(p)
  local rows = AX.Cached("raidraw", AX.RaidRawRows)
  local below = 0
  for _, m in ipairs(rows) do
    if m.vsmkt and m.vsmkt < 0 then
      below = below + 1
    end
  end
  p.title:SetText(("Raw materials  |cff999999%d materials used by the raid crafts, %d below market now|r"):format(#rows, below))
  local list = {}
  for _, m in ipairs(AX.SortRows(rows, p.tbl.s)) do
    m.top, m.open = true, rawOpen[m.id] or nil
    list[#list + 1] = m
    if rawOpen[m.id] then
      local used = {}
      for _, prod in pairs(m.used) do
        used[#used + 1] = prod
      end
      table.sort(used, function(a, b)
        return AX.ItemName(a.id) < AX.ItemName(b.id)
      end)
      for _, prod in ipairs(used) do
        list[#list + 1] = { id = prod.id, parent = m.id, spell = prod.spell, child = true, product = true }
      end
    end
  end
  Fill(p.tbl, list, function(e)
    if e.product then
      return { Name(e), "", "", "", "", "", "|cff999999raid craft|r" }
    end
    return {
      (rawOpen[e.id] and "|cffffd100-|r " or "|cffffd100+|r ") .. Name(e),
      tostring(e.uses),
      M(e.now),
      M(e.usual),
      e.vs and U.Color(-e.vs, ("%+d%%"):format(math.floor(e.vs * 100 + 0.5))) or DASH,
      M(e.market),
      VsMarket(e.vsmkt),
      Hr(e.buyhr),
      Hr(e.sellhr),
      e.sold and ("%.1f"):format(e.sold) or DASH,
      FLIPC[e.flip] or DASH,
    }
  end, true)
end

local function RefreshRaid(p)
  ShowView(p)
  if raidView == "raw" then
    RefreshRaidRaw(p.raw)
  else
    RefreshRaidCrafts(p.crafts)
  end
end

---------------------------------------------------------------------------
-- Craft Deals: reagents of every profession listed well under their usual price
-- (AX.Deals), over the last 1, 3 or 7 days; one row per reagent, its professions in a column.
local DEALS = {
  { "Item", 200, "LEFT", "name" },
  { "Profession", 96, "LEFT", "prof" },
  { "Price now", 80, nil, "now" },
  { "Usual", 80, nil, "usual" },
  { "Discount", 64, nil, "off" },
  { "Save/unit", 76, nil, "save" },
  { "Units", 56, nil, "n" },
  { "Total cost", 90, nil, "cost" },
  { "Used by", 54, nil, "used" },
  { "Avail", 54, nil, "listed" },
  { "Seen", 60, nil, "seen" },
}
local deals = { days = 7 }

-- ponytail: recomputed at most every 5 s (AX.Deals walks every recipe); a scan
-- landing inside those 5 s shows on the next refresh.
local function DealList()
  local key = "all:" .. deals.days
  if deals.key == key and deals.list and GetTime() - deals.at < 5 then
    return deals.list
  end
  local skills = {}
  for sk in pairs(AX.RECIPES) do
    skills[#skills + 1] = sk
  end
  table.sort(skills, function(a, b) -- professions column in name order
    return AX.RECIPES[a].name < AX.RECIPES[b].name
  end)
  local by, list = {}, {}
  for _, sk in ipairs(skills) do
    local def = AX.RECIPES[sk]
    for _, cached in ipairs(AX.Cached("deals:" .. sk .. ":" .. deals.days, AX.Deals, sk, deals.days)) do
      local d = {} -- a copy: the cached rows stay as AX.Deals made them
      for k, v in pairs(cached) do
        d[k] = v
      end
      local e = by[d.id]
      if e then
        e.used = e.used + d.used
        e.prof = e.prof .. ", " .. def.name
      else
        d.prof, d.save, d.name = def.name, d.usual - d.now, AX.ItemName(d.id)
        d.cartQty = d.n
        by[d.id] = d
        list[#list + 1] = d
      end
    end
  end
  deals.key, deals.list, deals.at = key, list, GetTime()
  return list
end

local function CreateDeals(parent, top)
  local p = Panel(parent)
  p.title = Title(p, top - 4, "")
  p.dayBtns = {}
  for i, days in ipairs({ 7, 3, 1 }) do
    local b = U.Button(p, days .. " day", 52, function()
      deals.days = days
      AX.RefreshCrafts()
    end, 20)
    b:SetPoint("TOPRIGHT", -U.PAD - (i - 1) * 56, top - 2)
    b.days = days
    p.dayBtns[i] = b
  end
  local n = U.Fit(22, ROW)
  p.tbl = Table(p, top - 26, DEALS, n)
  p.tbl.pick = "deals"
  p.tbl.s.sort, p.tbl.s.dir = "off", -1
  Scrolls(p, p.tbl)
  Foot(
    p,
    top - 26 - 22 - n * ROW - 8,
    "Reagents listed 20%+ under their usual price (your scans over the chosen days; T = TSM's price). "
      .. "Units and Total cost: what is listed under that line. Tick rows, then Add to cart. Click a row: its chart."
  )
  return p
end

local function RefreshDeals(p)
  local list = DealList()
  local save = 0
  for _, d in ipairs(list) do
    save = save + (d.n or 0) * d.save
  end
  p.title:SetText(
    ("Craft Deals  |cff999999all professions: %d reagents under their usual, %s saved if you buy them all|r"):format(#list, M(save))
  )
  MarkDays(p, deals.days)
  Fill(p.tbl, list, function(e)
    return {
      Name(e),
      e.prof,
      M(e.now) .. (e.src == "TSM" and " |cff66ccffT|r" or ""),
      "|cff999999" .. M(e.usual) .. "|r",
      ("|cff66ff66-%d%%|r"):format(math.floor(e.off * 100 + 0.5)),
      "|cff66ff66" .. M(e.save) .. "|r",
      e.n and tostring(e.n) or "?",
      e.cost and M(e.cost) or "?",
      tostring(e.used),
      e.listed and tostring(e.listed) or "?",
      e.seen and AX.Ago(e.seen) or "",
    }
  end)
end

---------------------------------------------------------------------------
for _, def in ipairs({
  { key = "deals", label = "Craft Deals", create = CreateDeals, refresh = RefreshDeals },
  { key = "inventory", label = "Inventory", create = CreateInventory, refresh = RefreshInventory },
  { key = "finds", label = "Vendor", create = CreateVendor, refresh = RefreshVendor },
  { key = "skillup", label = "Skill Up", create = CreateSkillUp, refresh = RefreshSkillUp },
  { key = "raid", label = "Raid Items", create = CreateRaid, refresh = RefreshRaid },
}) do
  AX.PANELS[#AX.PANELS + 1] = def
end

-- Building blocks for tabs in other files (Crates.lua).
AX.PanelKit = {
  Panel = Panel,
  Title = Title,
  Foot = Foot,
  Boxes = Boxes,
  Table = Table,
  Fill = Fill,
  Scrolls = Scrolls,
  Name = Name,
  M = M,
  N = N,
  Pct = Pct,
  ROW = ROW,
}
