-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Overview tab's heat map. The market as tiles, grouped by
-- category: each tile's size is the gold the item traded in the last 7 days, its colour
-- how much its price moved in the time frame picked (green up, red down).
--
-- Only moves you can trust are coloured, the same rules as the rest of AuctionX:
--   - sizes count est. sold (units gone between scans, fake volume left out) at the
--     item's usual price, never a troll price someone has up right now
--   - a move compares the median price of the scans just now with the median of the
--     scans around the start of the time frame, counting only scans with 5+ listed
--     (1-4 can be one seller moving the price alone) and leaving out spikes (a lone
--     point far off its neighbours). Without such scans at both ends, the tile is grey.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local O = FI.OverviewTab
local W = FI.Widgets
local C = FI.colors

local HM = {}
FI.Heatmap = HM
HM.MAX_TILES = 160     -- the biggest this many items get a tile
HM.MIN_LISTED = 5      -- listed now, for a move to be coloured
HM.HEADER = 14         -- a category's name strip
-- how far a move goes before the colour is full, per time frame (%)
HM.SCALE = { ["15m"] = 3, ["1h"] = 4, ["6h"] = 6, ["12h"] = 8, ["24h"] = 10, ["7d"] = 20 }

local GREEN, RED, NEUTRAL, NONE = { 0.19, 0.74, 0.35 }, { 0.90, 0.22, 0.22 }, { 0.22, 0.24, 0.28 }, { 0.14, 0.14, 0.16 }
-- (the Windows 95 skin has black text on its tiles: light greys there)
local NEUTRAL95, NONE95 = { 0.86, 0.86, 0.86 }, { 0.75, 0.75, 0.75 }

---The tile colour for a move of `chg` % (nil: grey, untrusted or unknown)
function HM.Color(chg, scale)
  local NEUTRAL, NONE = NEUTRAL, NONE -- luacheck: ignore 421 (the skin's greys)
  if W.light then NEUTRAL, NONE = NEUTRAL95, NONE95 end
  if not chg then return NONE end
  local t = math.max(-1, math.min(1, chg / (scale or 10)))
  local to = t >= 0 and GREEN or RED
  local k = math.abs(t) ^ 0.75
  return { NEUTRAL[1] + (to[1] - NEUTRAL[1]) * k, NEUTRAL[2] + (to[2] - NEUTRAL[2]) * k, NEUTRAL[3] + (to[3] - NEUTRAL[3]) * k }
end

---Is the item's price right now a lone spike (a troll listing, a single cheap one)?
function HM.SpikeNow(itemID)
  local it = FI:Item(itemID)
  local h = it and it.h
  if not h or #h < 8 then return false end
  local last = #h - 3
  if h[last + 1] <= 0 then return false end
  return FI.History.Spike(h, last)
end

local function median(v)
  if #v == 0 then return nil end
  table.sort(v)
  local m = math.floor((#v + 1) / 2)
  return #v % 2 == 1 and v[m] or (v[m] + v[m + 1]) / 2
end

---A move you can trust, in %: the price now against the price `win` seconds ago, each
---the median of the scans around it that had HM.MIN_LISTED+ listed and weren't spikes
---(so one odd listing at either end can't make a move). nil: not enough to tell.
function HM.Move(itemID, win, now)
  local it = FI:Item(itemID)
  local h = it and it.h
  if not h or #h < 8 then return nil end
  local H = FI.History
  local last = #h - 3
  local tNow = h[last]
  if h[last + 1] <= 0 or h[last + 2] < HM.MIN_LISTED or H.Spike(h, last) then return nil end
  -- now: the scans in the last eighth of the window (at most 3 hours, at least the last one)
  local span = math.min(3 * 3600, math.max(0, win / 8))
  local around = math.max(1800, win / 4) -- and then: a quarter of the window either side
  local cur, ref = {}, {}
  for i = last, 1, -4 do
    local t, m, q = h[i], h[i + 1], h[i + 2]
    if t < tNow - win - around then break end
    if m > 0 and q >= HM.MIN_LISTED and not H.Spike(h, i) then
      if tNow - t <= span then
        cur[#cur + 1] = m
      elseif math.abs((tNow - win) - t) <= around then
        -- (never a scan from "now": on short frames `around` reaches past the present,
        -- and the scan just made in the baseline halved every move and coloured
        -- items with no earlier scan as 0%)
        ref[#ref + 1] = m
      end
    end
  end
  local a, b = median(cur), median(ref)
  if not a or not b or b <= 0 then return nil end
  return (a - b) / b * 100
end

-- Squarified treemap: `items` ({ area = n }, biggest first, areas summing to w*h) laid
-- out in x, y, w, h (y downwards). Each item gets .x .y .w .h.
function HM.Squarify(items, x, y, w, h)
  local i, n = 1, #items
  while i <= n do
    if w <= 0.01 or h <= 0.01 then
      -- (rounding left no room: the rest are too small to see)
      for k = i, n do local it = items[k]; it.x, it.y, it.w, it.h = x, y, 0, 0 end
      break
    end
    local short = math.min(w, h)
    local sum, best, j, mx, mn = 0, math.huge, i, 0, math.huge
    while j <= n do
      local a = items[j].area
      local s2 = sum + a
      local mx2, mn2 = math.max(mx, a), math.min(mn, a)
      local worst = math.max(short * short * mx2 / (s2 * s2), (s2 * s2) / (short * short * mn2))
      if j > i and worst > best then break end
      best, sum, mx, mn, j = worst, s2, mx2, mn2, j + 1
    end
    if w >= h then
      local rw = sum / h
      local yy = y
      for k = i, j - 1 do local it = items[k]; it.x, it.y, it.w, it.h = x, yy, rw, it.area / rw; yy = yy + it.h end
      x, w = x + rw, w - rw
    else
      local rh = sum / w
      local xx = x
      for k = i, j - 1 do local it = items[k]; it.x, it.y, it.w, it.h = xx, y, it.area / rh, rh; xx = xx + it.w end
      y, h = y + rh, h - rh
    end
    i = j
  end
  return items
end

-- biggest first; equal values in item order (so the same rows always give the same map)
local function byValue(a, b)
  if a.value ~= b.value then return a.value > b.value end
  return a.row.id < b.row.id
end

-- The HM.MAX_TILES biggest values seen so far, smallest on top (a binary min-heap).
local function heapAdd(hp, v)
  local n = #hp
  if n < HM.MAX_TILES then
    n = n + 1
    hp[n] = v
    while n > 1 do
      local up = math.floor(n / 2)
      if hp[up] <= hp[n] then break end
      hp[up], hp[n] = hp[n], hp[up]
      n = up
    end
  elseif v > hp[1] then
    hp[1] = v
    local i = 1
    while true do
      local l, r, m = 2 * i, 2 * i + 1, i
      if l <= n and hp[l] < hp[m] then m = l end
      if r <= n and hp[r] < hp[m] then m = r end
      if m == i then break end
      hp[m], hp[i] = hp[i], hp[m]
      i = m
    end
  end
end

---Which items get a tile, and their moves (the slow part, worked out once per data and
---filters; HM.Arrange then lays them out for any size). key: the overview's change field
---(shown greyed when it isn't trusted); win: the time frame in seconds, for HM.Move.
---Sizes are 7-day gold traded at the usual price.
function HM.Pick(rows, key, win, now)
  -- A tile's value is 7-day sales at the usual price, and the usual price is never above
  -- the price now (FI:ValuePrice). So 7-day sales at the price now caps each value: rows
  -- are valued biggest cap first, and once HM.MAX_TILES values beat every cap still to
  -- go, none of the rest can make the cut. (Valuing every row was a long frame: it reads
  -- each item's whole history. Now it's a few hundred.)
  local picked, hp = {}, {}
  local caps, byCap = {}, {}
  for _, s in ipairs(rows) do
    local sold = s.sold7
    if sold and sold > 0 then
      local now = FI:Price(s.id)
      if now and now > 0 then
        local cap = sold * now
        local list = byCap[cap]
        if not list then list = {}; byCap[cap] = list; caps[#caps + 1] = -cap end
        list[#list + 1] = s
      elseif s.price and s.price > 0 then
        -- (no price now: FI:ValuePrice has none either, the row's own price it is)
        local v = sold * s.price
        picked[#picked + 1] = { row = s, value = v, raw = s[key] }
        heapAdd(hp, v)
      end
    end
  end
  table.sort(caps) -- (plain numbers, biggest cap first)
  for _, c in ipairs(caps) do
    local cap = -c
    if #hp >= HM.MAX_TILES and hp[1] > cap then break end
    for _, s in ipairs(byCap[cap]) do
      local each = FI:ValuePrice(s.id) or s.price
      if each and each > 0 then
        local v = s.sold7 * each
        picked[#picked + 1] = { row = s, value = v, raw = s[key] }
        heapAdd(hp, v)
      end
    end
  end
  table.sort(picked, byValue)
  for i = #picked, HM.MAX_TILES + 1, -1 do picked[i] = nil end
  -- (only the tiles shown get the careful look)
  for _, t in ipairs(picked) do
    if t.row.onAH and win then t.chg = HM.Move(t.row.id, win, now or time()) end
  end
  -- grouped by category, biggest group first
  local byCat, groups, total = {}, {}, 0
  for _, t in ipairs(picked) do
    local cat = t.row.cat or "Other"
    local g = byCat[cat]
    if not g then g = { cat = cat, value = 0, items = {} }; byCat[cat] = g; groups[#groups + 1] = g end
    g.value = g.value + t.value
    g.items[#g.items + 1] = t
    total = total + t.value
  end
  table.sort(groups, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.cat < b.cat
  end)
  return { groups = groups, total = total, shown = #picked }
end

---The tiles for HM.Pick's choice in a w x h panel:
---{ groups = { { cat, value, x, y, w, h, items } }, tiles }
function HM.Arrange(pick, w, h, scale)
  local groups, total = pick.groups, pick.total
  if total <= 0 then return { groups = {}, tiles = {} } end
  for _, g in ipairs(groups) do g.area = g.value / total * w * h end
  HM.Squarify(groups, 0, 0, w, h)
  local tiles = {}
  for _, g in ipairs(groups) do
    local head = (g.h >= 40 and g.w >= 50) and HM.HEADER or 0
    g.head = head
    local gw, gh = g.w, g.h - head
    if gw > 2 and gh > 2 then
      for _, t in ipairs(g.items) do t.area = t.value / g.value * gw * gh end
      HM.Squarify(g.items, g.x, g.y + head, gw, gh)
      for _, t in ipairs(g.items) do
        if t.w >= 2 and t.h >= 2 then t.color = HM.Color(t.chg, scale); tiles[#tiles + 1] = t end
      end
    end
  end
  return { groups = groups, tiles = tiles, total = total, shown = pick.shown }
end

---Both at once: the tiles for these overview rows (see HM.Pick and HM.Arrange)
function HM.Layout(rows, key, w, h, scale, win, now)
  return HM.Arrange(HM.Pick(rows, key, win, now), w, h, scale)
end

-- What could change the pick: new prices or history (a scan, guild or imported data,
-- the other market). Counted, and the pick kept until it moves.
local dataGen = 0
for _, e in ipairs({ "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED" }) do
  FI:On(e, function() dataGen = dataGen + 1 end)
end

-- ---------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------
local function tile(parent)
  local b = CreateFrame("Button", nil, parent)
  b:RegisterForClicks("LeftButtonUp")
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetTexture("Interface\\Buttons\\WHITE8X8")
  b.name = W.Text(b, 11, C.text)
  b.name:SetPoint("TOPLEFT", 3, -3)
  b.name:SetPoint("RIGHT", -3, 0)
  b.name:SetJustifyH("CENTER")
  b.pct = W.Text(b, 10, C.text, true)
  b.pct:SetPoint("TOP", b.name, "BOTTOM", 0, -1)
  b.pct:SetJustifyH("CENTER")
  b:SetScript("OnEnter", function(self)
    local t = self.t
    if not t then return end
    local s, m = t.row, C.soft
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(s.id)
    GameTooltip:AddLine(" ")
    local label = O.TF and O.TF[O.tf] and O.TF[O.tf].long or O.tf
    if t.chg then
      local c = t.chg >= 0 and C.up or C.down
      GameTooltip:AddDoubleLine(FI.Tr("Move, " .. label), FI.Tr(FI.Percent(t.chg)), m[1], m[2], m[3], c[1], c[2], c[3])
    elseif t.raw then
      GameTooltip:AddDoubleLine(FI.Tr("Move, " .. label), FI.Tr(FI.Percent(t.raw) .. " (not trusted)"), m[1], m[2], m[3], C.muted[1], C.muted[2], C.muted[3])
    else
      GameTooltip:AddDoubleLine(FI.Tr("Move, " .. label), "-", m[1], m[2], m[3], C.muted[1], C.muted[2], C.muted[3])
    end
    GameTooltip:AddDoubleLine(FI.Tr("Price now"), FI.Tr(s.price and FI.Coins(s.price) or "-"), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Gold traded, 7 days (est.)"), FI.Tr(FI.Coins(math.floor(t.value + 0.5))), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddDoubleLine(FI.Tr("Listed now"), FI.Tr(FI.Number(s.qty or 0)), m[1], m[2], m[3], 1, 1, 1)
    if not t.chg and t.raw then
      if (s.qty or 0) < HM.MIN_LISTED then
        GameTooltip:AddLine(FI.Tr(("|cff9e998fGrey: under %d listed, so one seller can move the price alone.|r"):format(HM.MIN_LISTED)), 1, 1, 1, true)
      elseif HM.SpikeNow(s.id) then
        GameTooltip:AddLine(FI.Tr("|cff9e998fGrey: its price right now is a lone spike off its neighbours (one odd listing), not a move.|r"), 1, 1, 1, true)
      else
        GameTooltip:AddLine(FI.Tr(("|cff9e998fGrey: no scan back then with %d+ listed and no spike to measure the move from.|r"):format(HM.MIN_LISTED)), 1, 1, 1, true)
      end
    end
    GameTooltip:AddLine(FI.Tr("|cff9e998fClick to open the chart.|r"))
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  b:SetScript("OnClick", function(self)
    if not self.t then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(self.t.row.id)
      if link then ChatEdit_InsertLink(link) end
    else
      FI.UI:ShowItem(self.t.row.id)
    end
  end)
  return b
end

local function label(parent)
  local l = CreateFrame("Frame", nil, parent)
  l.text = W.Text(l, 10, C.soft)
  l.text:SetPoint("LEFT", 3, 0)
  l.text:SetPoint("RIGHT", -3, 0)
  return l
end

function HM:Build(holder)
  local panel = CreateFrame("Frame", nil, holder)
  panel:SetPoint("TOPLEFT", 8, -8)
  panel:SetPoint("BOTTOMRIGHT", -8, 30)
  self.panel = panel
  self.tiles, self.labels = {}, {}
  -- (a size change comes every frame while the window's edge is dragged: redrawn a few
  -- times a second then, and at once if the map is still waiting for its first size)
  panel:SetScript("OnSizeChanged", function()
    if not holder:IsVisible() then return end
    if HM.waiting then return HM:Draw() end
    FI:Debounce("heatmapSize", 0.1, function() if holder:IsVisible() then HM:Draw() end end)
  end)
  -- the colour scale, bottom right
  local legend = CreateFrame("Frame", nil, holder)
  legend:SetSize(210, 12)
  legend:SetPoint("BOTTOMRIGHT", -14, 10)
  self.legendSteps = {}
  for i = 1, 7 do
    local t = legend:CreateTexture(nil, "ARTWORK")
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    t:SetSize(30, 12)
    t:SetPoint("LEFT", (i - 1) * 30, 0)
    self.legendSteps[i] = t
  end
  self.legendText = {}
  for i, pos in ipairs({ 1, 4, 7 }) do
    local fs = W.Text(legend, 9, C.text, true)
    fs:SetPoint("CENTER", self.legendSteps[pos], "CENTER")
    self.legendText[i] = fs
  end
  self.note = W.Text(holder, 10, C.muted)
  self.note:SetPoint("BOTTOMLEFT", 14, 10)
  self.note:SetPoint("RIGHT", legend, "LEFT", -12, 0)
  self.empty = W.Text(holder, 13, C.muted)
  self.empty:SetPoint("CENTER")
  self.empty:SetJustifyH("CENTER")
end

-- rows: the overview's filtered rows; key: the change field
function HM:Show(rows, key, tf)
  self.rows, self.key, self.tf = rows, key, tf
  self:Draw()
end

function HM:Draw()
  local panel = self.panel
  if not panel or not self.rows then return end
  local w, h = panel:GetWidth() or 0, panel:GetHeight() or 0
  HM.waiting = w < 50 or h < 50 or nil
  if HM.waiting then return end
  local scale = HM.SCALE[self.tf] or 10
  local tf = O.TF and O.TF[self.tf]
  local win, now = tf and tf.win or 86400, time()
  -- the tiles are picked again only when something they come from changed (the rows,
  -- the change field, the time frame, the data, the market, the hour the usual
  -- prices move on); a new size only lays them out again
  local realm = FI:Realm()
  local k = self.pickKey
  if not (k and k.rows == self.rows and k.key == self.key and k.win == win and k.gen == dataGen
      and k.realm == realm and k.scan == (realm and realm.lastScan) and k.hour == math.floor(now / 3600)) then
    self.pick = HM.Pick(self.rows, self.key, win, now)
    self.pickKey = { rows = self.rows, key = self.key, win = win, gen = dataGen, realm = realm,
      scan = realm and realm.lastScan, hour = math.floor(now / 3600) }
  end
  local map = HM.Arrange(self.pick, w, h, scale)
  self.map = map
  for i, t in ipairs(map.tiles) do
    local b = self.tiles[i] or tile(panel)
    self.tiles[i] = b
    b.t = t
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", panel, "TOPLEFT", math.floor(t.x + 0.5), -math.floor(t.y + 0.5))
    b:SetSize(math.max(1, math.floor(t.w + 0.5) - 1), math.max(1, math.floor(t.h + 0.5) - 1))
    b.bg:SetVertexColor(t.color[1], t.color[2], t.color[3], 1)
    local big = t.w >= 54 and t.h >= 30
    if big then
      local s = t.row
      if not s.name or s.loading then s.name, s.loading = FI:ItemName(s.id) end
      b.name:SetText(FI.Tr(s.name))
      b.pct:SetText(FI.Tr(t.chg and FI.Percent(t.chg) or (t.raw and "~" or "-")))
    end
    b.name:SetShown(big)
    b.pct:SetShown(big)
    b:Show()
  end
  for i = #map.tiles + 1, #self.tiles do self.tiles[i]:Hide(); self.tiles[i].t = nil end
  for i, g in ipairs(map.groups) do
    local l = self.labels[i] or label(panel)
    self.labels[i] = l
    if g.head > 0 then
      l:ClearAllPoints()
      l:SetPoint("TOPLEFT", panel, "TOPLEFT", math.floor(g.x + 0.5), -math.floor(g.y + 0.5))
      l:SetSize(math.max(1, math.floor(g.w + 0.5) - 1), g.head)
      l.text:SetText(FI.Tr(g.cat))
      l:Show()
    else
      l:Hide()
    end
  end
  for i = #map.groups + 1, #self.labels do self.labels[i]:Hide() end
  for i, t in ipairs(self.legendSteps) do
    local c = HM.Color((i - 4) / 3 * scale, scale)
    t:SetVertexColor(c[1], c[2], c[3], 1)
  end
  self.legendText[1]:SetText(FI.Tr(("-%d%%"):format(scale)))
  self.legendText[2]:SetText("0%")
  self.legendText[3]:SetText(FI.Tr(("+%d%%"):format(scale)))
  self.empty:SetShown(#map.tiles == 0)
  self.empty:SetText(FI.Tr("Nothing traded in the last 7 days matches these filters."))
  self.note:SetText(FI.Tr(#map.tiles > 0 and ("%d items by gold traded (7 days, est.)  ·  colour: move over the %s  ·  grey: too thin (under %d listed) or a spike to trust"):format(
    map.shown, O.TF and O.TF[self.tf] and O.TF[self.tf].long or self.tf, HM.MIN_LISTED) or ""))
end
