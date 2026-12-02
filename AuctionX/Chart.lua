-- AuctionX price chart on the auction house item pages (Browse > click an item).
-- Draws AuctionX's own saved scans (lowest ask, median ask, units listed) for
-- 24h / 3d / 7d / 1mo, with TSM market value as a reference line, and a box of
-- stats beside it. Read-only: it sends no auction house requests; it only reads
-- scans already stored and redraws when new search results arrive.
local _, AX = ...

local DAY = 86400
AX.CHART_RANGES = {
  { "24h", DAY },
  { "3d", 3 * DAY },
  { "7d", 7 * DAY },
  { "1mo", 30 * DAY },
  { "3mo", 91 * DAY },
  { "1y", 365 * DAY },
}
local FLAT = "Interface\\Buttons\\WHITE8X8"
local BG = { 0.06, 0.06, 0.07, 0.92 }
local EDGE = { 0.28, 0.28, 0.32, 1 }
local ACCENT = { 1, 0.78, 0.2, 1 }
local C_MIN = { 1, 0.78, 0.2, 1 } -- lowest ask
local C_MED = { 0.6, 0.6, 0.65, 0.9 } -- median ask
local C_TSM = { 0.4, 0.8, 1, 0.7 } -- TSM market value
local C_QTY = { 0.3, 0.75, 0.6, 0.55 } -- units listed
local C_FILL = { 1, 0.78, 0.2, 0.09 } -- area under the lowest ask
local GRID = { 1, 1, 1, 0.06 }
local GAP = 6

local function M(v)
  if not v then
    return "|cff555555-|r"
  end
  v = math.floor(v + 0.5)
  if v >= 10000 then
    return ("%dg %02ds"):format(math.floor(v / 10000), math.floor(v / 100) % 100)
  end
  return AX.Money(v)
end
local function Pct(v)
  if not v then
    return "|cff555555-|r"
  end
  local s = ("%+d%%"):format(v * 100 + (v >= 0 and 0.5 or -0.5))
  return (v >= 0 and "|cff66ff66" or "|cffff6666") .. s .. "|r"
end

---------------------------------------------------------------------------
-- Data (pure, tested)
---------------------------------------------------------------------------
-- History from the shared price database (both PCs), written by axparse.py into the
-- AuctionX_History addon: per item "dt,min,qty,median;..." in base 36, dt = seconds
-- since the previous point. Decoded on first use: { { t, min, qty, median }, ... }.
local histCache = {}
function AX.HistoryPoints(id)
  local h = _G.AuctionX_History
  local house = h and h.houses and h.houses[AX.HouseKey()]
  local s = house and house[id]
  if not s then
    return nil
  end
  local key = h.t .. ":" .. id
  if histCache[id] and histCache[id].key == key then
    return histCache[id].pts
  end
  local pts, t = {}, 0
  for dt, mn, q, md in s:gmatch("(%w+),(%w+),(%w+),(%w+)") do
    t = t + tonumber(dt, 36)
    pts[#pts + 1] = { t, tonumber(mn, 36), tonumber(q, 36), tonumber(md, 36) }
  end
  histCache[id] = { key = key, pts = pts }
  return pts
end

-- Points of one item over the last `secs` seconds: { t, min, qty, median }, oldest first.
-- Scans of the same second (a watch and a browse record, or the same scan saved here and
-- in the shared history) count once.
function AX.ChartSeries(id, secs, now)
  now = now or time()
  local pts, seen = {}, {}
  for _, p in ipairs(AX.HistoryPoints(id) or {}) do
    if now - p[1] <= secs and not seen[p[1]] then
      seen[p[1]] = true
      pts[#pts + 1] = { p[1], p[2], p[3], p[4] }
    end
  end
  for _, scan in ipairs(AX.House().scans) do
    local s = scan.items[id]
    if s and now - scan.t <= secs and not seen[scan.t] then
      local mn, q, md = AX.Stats(s)
      if mn then
        seen[scan.t] = true
        pts[#pts + 1] = { scan.t, mn, q or 0, md or mn }
      end
    end
  end
  table.sort(pts, function(a, b)
    return a[1] < b[1]
  end)
  return pts
end

-- Summary of a series: avg/low/high of the lowest ask, change first->last
-- (median of the first and last third once there are 6+ points), average units
-- listed, and the hour of day (local) with the cheapest median lowest ask.
function AX.ChartStats(pts)
  local st = { n = #pts }
  if #pts == 0 then
    return st
  end
  local sum, qsum = 0, 0
  for _, p in ipairs(pts) do
    sum, qsum = sum + p[2], qsum + p[3]
    st.low = math.min(st.low or p[2], p[2])
    st.high = math.max(st.high or p[2], p[2])
  end
  st.avg, st.qavg = sum / #pts, qsum / #pts
  local function med(a, b)
    local l = {}
    for i = a, b do
      l[#l + 1] = pts[i][2]
    end
    table.sort(l)
    return l[math.floor((#l + 1) / 2)]
  end
  if #pts >= 2 then
    local k = #pts >= 6 and math.floor(#pts / 3) or 1
    local first, last = med(1, k), med(#pts - k + 1, #pts)
    st.change = first > 0 and last / first - 1 or nil
  end
  if #pts >= 12 then
    local byHour = {}
    for _, p in ipairs(pts) do
      local h = tonumber(date("%H", p[1]))
      byHour[h] = byHour[h] or {}
      table.insert(byHour[h], p[2])
    end
    local hours = 0
    for h, l in pairs(byHour) do
      hours = hours + 1
      table.sort(l)
      local v = l[math.floor((#l + 1) / 2)]
      if not st.cheapV or v < st.cheapV then
        st.cheapH, st.cheapV = h, v
      end
    end
    if hours < 4 then
      st.cheapH, st.cheapV = nil, nil
    end -- too few hours to call one cheap
  end
  return st
end

-- Label/value lines for the stats box.
function AX.ChartInfo(id, pts, st)
  local lines = {}
  local function add(l, v)
    lines[#lines + 1] = { l, v }
  end
  local tiers, src, seen = AX.Current(id)
  local listed = 0
  for _, t in ipairs(tiers) do
    listed = listed + t[2]
  end
  local now = tiers[1] and tiers[1][1]
  add("Lowest now", now and (M(now) .. (src == "TSM" and " |cff66ccffT|r" or "")) or "|cff777777not listed|r")
  add(
    "Listed now",
    now and (listed < math.huge and tostring(listed) or "?") .. (seen and (" |cff777777" .. AX.Ago(seen) .. "|r") or "") or "0"
  )
  add("Range avg", M(st.avg))
  add("Range low", M(st.low))
  add("Range high", M(st.high))
  add("Change", Pct(st.change))
  if st.qavg then
    add("Avg listed", tostring(math.floor(st.qavg + 0.5)))
  end
  if st.cheapH then
    add("Cheapest hour", ("%02d:00"):format(st.cheapH))
  end
  add("TSM market", M(AX.TSM("dbmarket", id)))
  local region = AX.TSM("dbregionmarketavg", id)
  if region then
    add("TSM region avg", M(region))
  end
  local histv = AX.TSM("dbhistorical", id)
  if histv then
    add("TSM historical", M(histv))
  end
  local sold = AX.GonePerDay(id)
  if sold then
    add("Sold / day", ("%.1f"):format(sold))
  end
  local rate = AX.TSM("dbregionsalerate", id)
  if rate then
    add("Sale rate", ("%d%%"):format(rate * 100 + 0.5))
  end
  if AX.CrateProducers and #AX.CrateProducers(id) > 0 and AX.CheapestFill then
    local ok, res = pcall(AX.CheapestFill, id, 1)
    local c = ok and res and (res.craft or res.learn)
    if c then
      local who = c.known == "me" and "you" or c.known == "alt" and "alt" or "not known"
      local vs = now and c.cost > 0 and (now * 0.95 - c.cost) or nil
      add("Craft cost", M(c.cost) .. " |cff777777" .. who .. "|r")
      if vs then
        add("Craft vs low", (vs >= 0 and "|cff66ff66" or "|cffff6666") .. M(math.abs(vs)) .. (vs >= 0 and " profit" or " loss") .. "|r")
      end
    else
      add("Craft cost", "|cff777777mats missing|r")
    end
  end
  local vendor = AX.SellPrice(id)
  if vendor and vendor > 0 then
    add("Vendor pays", M(vendor))
  end
  local mine, mineQ = 0, 0
  for _, a in ipairs(AX.Char().auctions or {}) do
    if a.id == id and not a.sold then
      mine, mineQ = mine + 1, mineQ + (a.q or 1)
    end
  end
  if mine > 0 then
    add("Your auctions", ("%d (%d units)"):format(mine, mineQ))
  end
  if AX.Owned(id) and now then
    add("Post at", M(src == "scan" and AX.latest[id] and AX.PostPrice(AX.latest[id].s) or math.max(1, now - 1)))
  end
  return lines
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function Flat(f, bg, edge)
  f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
  f:SetBackdropColor(unpack(bg))
  f:SetBackdropBorderColor(unpack(edge))
end

local function Font(parent, template, layer)
  local fs = parent:CreateFontString(nil, layer or "OVERLAY", template or "GameFontHighlightSmall")
  return fs
end

-- Pools of lines and bars on a plot frame, reset before every draw.
local pools = setmetatable({}, { __mode = "k" })
local function Pool(plot)
  local p = pools[plot]
  if not p then
    p = { lines = {}, bars = {}, nl = 0, nb = 0 }
    pools[plot] = p
  end
  return p
end

local function Reset(plot)
  local p = Pool(plot)
  p.nl, p.nb = 0, 0
  for _, l in ipairs(p.lines) do
    l:Hide()
  end
  for _, b in ipairs(p.bars) do
    b:Hide()
  end
end

local function Seg(plot, x1, y1, x2, y2, c, thick)
  local pool = Pool(plot)
  pool.nl = pool.nl + 1
  local l = pool.lines[pool.nl]
  if plot.CreateLine then
    if not l then
      l = plot:CreateLine(nil, "ARTWORK")
      pool.lines[pool.nl] = l
    end
    l:SetThickness(thick or 1.5)
    l:SetColorTexture(c[1], c[2], c[3], c[4])
    l:SetStartPoint("BOTTOMLEFT", plot, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", plot, x2, y2)
  else -- no line objects in this client: a dot at the end point
    if not l then
      l = plot:CreateTexture(nil, "ARTWORK")
      pool.lines[pool.nl] = l
    end
    l:SetColorTexture(c[1], c[2], c[3], c[4])
    l:SetSize(thick and thick + 1 or 3, thick and thick + 1 or 3)
    l:ClearAllPoints()
    l:SetPoint("CENTER", plot, "BOTTOMLEFT", x2, y2)
  end
  l:Show()
end

local function Bar(plot, x, w, h, c, y)
  local pool = Pool(plot)
  pool.nb = pool.nb + 1
  local b = pool.bars[pool.nb]
  if not b then
    b = plot:CreateTexture(nil, "BORDER")
    pool.bars[pool.nb] = b
  end
  b:SetColorTexture(c[1], c[2], c[3], c[4])
  b:ClearAllPoints()
  b:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", x, y or 0)
  b:SetSize(math.max(1, w), math.max(1, h))
  b:Show()
end

-- Polyline of series k (2 = min, 4 = median) scaled to [lo, hi] over the plot.
local function Poly(plot, pts, k, X, lo, hi, h, c, thick)
  local span = math.max(1, hi - lo)
  local px, py
  for _, p in ipairs(pts) do
    local x, y = X(p[1]), (p[k] - lo) / span * h
    if px then
      Seg(plot, px, py, x, y, c, thick)
    end
    px, py = x, y
  end
  if #pts == 1 then
    Seg(plot, 0, py, plot:GetWidth(), py, c, thick)
  end
end

-- One chart: kind "price" (lowest + median + TSM line), "qty" (bars of units
-- listed) or "both" (price lines over translucent quantity bars).
local function CreateChart(parent)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  Flat(f, BG, EDGE)
  f.title = Font(f, "GameFontNormalSmall")
  f.title:SetPoint("TOPLEFT", 8, -6)
  f.hi = Font(f, "GameFontDisableSmall")
  f.hi:SetPoint("TOPLEFT", 8, -22)
  f.lo = Font(f, "GameFontDisableSmall")
  f.lo:SetPoint("BOTTOMLEFT", 8, 18)
  f.from = Font(f, "GameFontDisableSmall")
  f.from:SetPoint("BOTTOMLEFT", 8, 4)
  f.to = Font(f, "GameFontDisableSmall")
  f.to:SetPoint("BOTTOMRIGHT", -8, 4)
  f.empty = Font(f, "GameFontDisableSmall")
  f.empty:SetPoint("CENTER", 0, 0)
  f.lastTag = Font(f, "GameFontHighlightSmall")
  f.lastTag:SetTextColor(1, 0.85, 0.35)
  f.plot = CreateFrame("Frame", nil, f)
  f.plot:SetPoint("TOPLEFT", 8, -36)
  f.plot:SetPoint("BOTTOMRIGHT", -8, 32)
  f.cross = f.plot:CreateTexture(nil, "OVERLAY")
  f.cross:SetColorTexture(1, 1, 1, 0.25)
  f.cross:SetWidth(1)
  f.cross:Hide()
  f:EnableMouse(true)
  f:SetScript("OnLeave", function()
    f.cross:Hide()
    GameTooltip:Hide()
    f:SetScript("OnUpdate", nil)
  end)
  f:SetScript("OnEnter", function()
    f:SetScript("OnUpdate", function()
      local pts, X = f.pts, f.X
      if not pts or #pts == 0 or not X then
        return
      end
      local cx = GetCursorPosition() / f.plot:GetEffectiveScale() - (f.plot:GetLeft() or 0)
      local best, bd
      for _, p in ipairs(pts) do
        local d = math.abs(X(p[1]) - cx)
        if not bd or d < bd then
          best, bd = p, d
        end
      end
      if best == f.hover then
        return
      end
      f.hover = best
      f.cross:ClearAllPoints()
      f.cross:SetPoint("TOP", f.plot, "TOPLEFT", X(best[1]), 0)
      f.cross:SetPoint("BOTTOM", f.plot, "BOTTOMLEFT", X(best[1]), 0)
      f.cross:Show()
      GameTooltip:SetOwner(f, "ANCHOR_TOPRIGHT")
      GameTooltip:SetText(date("%a %d %b %H:%M", best[1]), 1, 1, 1)
      GameTooltip:AddDoubleLine("Lowest ask", AX.Money(best[2]), 1, 0.78, 0.2, 1, 1, 1)
      GameTooltip:AddDoubleLine("Median ask", AX.Money(best[4]), 0.7, 0.7, 0.7, 1, 1, 1)
      GameTooltip:AddDoubleLine("Units listed", tostring(best[3]), 0.3, 0.75, 0.6, 1, 1, 1)
      GameTooltip:Show()
    end)
  end)
  return f
end

local function DrawChart(f, kind, id, pts, secs, now)
  local plot = f.plot
  Reset(plot)
  f.cross:Hide()
  f.pts, f.hover = pts, nil
  local w, h = plot:GetWidth() or 0, plot:GetHeight() or 0
  f.title:SetText(kind == "qty" and "Units listed" or "Lowest ask")
  f.from:SetText(secs >= 3 * DAY and date("%d %b", now - secs) or date("%H:%M", now - secs))
  f.to:SetText(#pts .. " scans  |  now")
  if #pts == 0 or w < 10 or h < 10 then
    f.empty:SetText(#pts == 0 and "No AuctionX scans of this item\nin this range yet." or "")
    f.lastTag:SetText("")
    f.hi:SetText("")
    f.lo:SetText("")
    f.X = nil
    return
  end
  f.empty:SetText(#pts == 1 and "|cff777777one scan only|r" or "")
  f.lastTag:SetText("")
  local t0 = now - secs
  local X = function(t)
    return math.max(0, math.min(w, (t - t0) / secs * w))
  end
  f.X = X
  local qmax = 1
  for _, p in ipairs(pts) do
    qmax = math.max(qmax, p[3])
  end
  -- faint horizontal grid
  for k = 1, 3 do
    Bar(plot, 0, w, 1, GRID, h * k / 4)
  end
  local bw = math.max(2, math.min(10, w / math.max(#pts, 1) - 1))
  if kind == "qty" or kind == "both" then
    local bh = kind == "qty" and h * 0.92 or h * 0.3
    local c = kind == "qty" and { C_QTY[1], C_QTY[2], C_QTY[3], 0.7 } or C_QTY
    local top = { C_QTY[1] + 0.25, C_QTY[2] + 0.2, C_QTY[3] + 0.25, 1 }
    for _, p in ipairs(pts) do
      local bh2 = p[3] / qmax * bh
      Bar(plot, X(p[1]) - bw / 2, bw, bh2, c)
      if kind == "qty" and bh2 >= 3 then
        Bar(plot, X(p[1]) - bw / 2, bw, 2, top, bh2 - 2) -- a bright cap on each bar
      end
    end
  end
  if kind == "qty" then
    f.hi:SetText(tostring(qmax))
    f.lo:SetText("0")
    f.to:SetText(#pts .. " scans  |  now")
    return
  end
  local lo, hi
  for _, p in ipairs(pts) do
    lo = math.min(lo or p[2], p[2])
    hi = math.max(hi or p[2], p[2], p[4])
  end
  local tsm = AX.TSM("dbmarket", id)
  -- keep the TSM line on the chart only when it is near the data, so a far-off value doesn't flatten it
  if tsm and tsm >= lo * 0.5 and tsm <= hi * 1.5 then
    lo, hi = math.min(lo, tsm), math.max(hi, tsm)
  else
    tsm = nil
  end
  local pad = math.max(1, (hi - lo) * 0.12)
  lo, hi = math.max(0, lo - pad), hi + pad
  local function Y(v)
    return (v - lo) / math.max(1, hi - lo) * h
  end
  -- soft fill under the lowest-ask line, in 3px columns
  if #pts >= 2 then
    local i = 1
    for x = math.max(0, X(pts[1][1])), X(pts[#pts][1]), 3 do
      while i < #pts - 1 and X(pts[i + 1][1]) < x do
        i = i + 1
      end
      local x1, x2 = X(pts[i][1]), X(pts[i + 1][1])
      local f2 = x2 > x1 and (x - x1) / (x2 - x1) or 0
      local y = Y(pts[i][2] + (pts[i + 1][2] - pts[i][2]) * math.max(0, math.min(1, f2)))
      Bar(plot, x, 3, y, C_FILL)
    end
  end
  if tsm then
    local y = Y(tsm)
    for x = 0, w - 4, 8 do -- dashed
      Bar(plot, x, 5, 1, C_TSM, y)
    end
  end
  Poly(plot, pts, 4, X, lo, hi, h, C_MED, 1)
  Poly(plot, pts, 2, X, lo, hi, h, C_MIN, 2)
  -- the latest price: a dot and its value
  local last = pts[#pts]
  local lx, ly = X(last[1]), Y(last[2])
  Bar(plot, lx - 2.5, 5, 5, C_MIN, ly - 2.5)
  f.lastTag:ClearAllPoints()
  f.lastTag:SetPoint("BOTTOMRIGHT", plot, "BOTTOMLEFT", math.max(60, lx - 4), math.min(h - 12, ly + 4))
  f.lastTag:SetText(M(last[2]))
  f.hi:SetText(M(hi))
  f.lo:SetText(M(lo))
  f.to:SetText("|cffffc733lowest|r  |cff999999median|r" .. (tsm and "  |cff66ccffTSM|r" or "") .. "   " .. #pts .. " scans")
end

local function CreateStats(parent)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  Flat(f, BG, EDGE)
  f.title = Font(f, "GameFontNormalSmall")
  f.title:SetPoint("TOPLEFT", 8, -6)
  f.title:SetText("AuctionX")
  f.rows = {}
  return f
end

local ROWH = 12
local function DrawStats(f, lines)
  local w, h = f:GetWidth() or 0, f:GetHeight() or 0
  local cols = w >= 320 and 2 or 1
  local cw = (w - 16 - (cols - 1) * 12) / cols
  -- shrink the rows (down to 10px) so every line fits a shorter box
  local rowh = math.max(10, math.min(ROWH, math.floor((h - 26) / math.max(1, math.ceil(#lines / cols)))))
  local perCol = math.max(1, math.floor((h - 26) / rowh))
  for i = 1, math.max(#lines, #f.rows) do
    local r = f.rows[i]
    if not r then
      r = { l = Font(f, "GameFontDisableSmall"), v = Font(f, "GameFontHighlightSmall") }
      r.l:SetJustifyH("LEFT")
      r.v:SetJustifyH("RIGHT")
      f.rows[i] = r
    end
    local line = lines[i]
    local col = math.floor((i - 1) / perCol)
    if line and col < cols then
      local x, y = 8 + col * (cw + 12), -22 - ((i - 1) % perCol) * rowh
      r.l:ClearAllPoints()
      r.l:SetPoint("TOPLEFT", x, y)
      r.v:ClearAllPoints()
      r.v:SetPoint("TOPRIGHT", f, "TOPLEFT", x + cw, y)
      r.l:SetText(line[1])
      r.v:SetText(line[2])
      r.l:Show()
      r.v:Show()
    else
      r.l:Hide()
      r.v:Hide()
    end
  end
end

---------------------------------------------------------------------------
-- Placement on the two item pages
---------------------------------------------------------------------------
local pages = {} -- [buyFrame] = { kind = "item"|"commodity", box, charts, stats, list, orig }

AX.chartPages = pages -- tests look at what was drawn

local function Range()
  local s = AX.db and AX.db.settings
  local i = s and s.chartRange or 3
  return AX.CHART_RANGES[i] and i or 3
end

local function ShownItem(page)
  local f = page.frame
  local ok, id = pcall(function()
    if page.kind == "item" then
      local key = (f.GetItemKey and f:GetItemKey()) or f.itemKey
      return key and key.itemID
    end
    return (f.GetItemID and f:GetItemID()) or f.itemID
  end)
  return ok and tonumber(id) or nil
end

local function SavePoints(frame)
  local pts = {}
  for i = 1, frame:GetNumPoints() do
    pts[i] = { frame:GetPoint(i) }
  end
  return pts
end

local function RestorePoints(frame, pts)
  frame:ClearAllPoints()
  for _, p in ipairs(pts) do
    frame:SetPoint(unpack(p))
  end
end

local function RangeButtons(page, parent)
  page.btns = {}
  for i = #AX.CHART_RANGES, 1, -1 do
    local r = AX.CHART_RANGES[i]
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(27, 16)
    Flat(b, { 0.11, 0.11, 0.13, 1 }, EDGE)
    b:SetNormalFontObject("GameFontHighlightSmall")
    b:SetText(r[1])
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetColorTexture(1, 1, 1, 0.08)
    hl:SetAllPoints()
    b:SetScript("OnClick", function()
      AX.db.settings.chartRange = i
      AX.ChartRefresh(true)
    end)
    local prev = page.btns[i + 1]
    if prev then
      b:SetPoint("RIGHT", prev, "LEFT", -3, 0)
    else
      b:SetPoint("TOPRIGHT", -5, -4)
    end
    page.btns[i] = b
  end
end

-- The commodity page's Buy button (BuyDisplay.BuyButton on the retail-style UI).
local function BuyButtonOf(f)
  local d = rawget(f, "BuyDisplay")
  local b = (type(d) == "table" and rawget(d, "BuyButton")) or rawget(f, "BuyButton")
  if type(b) == "table" and b.GetBottom then
    return b
  end
end

-- Measures the page's price list, puts the box over its lower part (or under
-- it when the list is short) and shortens the list to end above the box.
local function Layout(page)
  local f, list = page.frame, page.list
  if not list or not f:GetLeft() then
    return false
  end
  page.orig = page.orig or SavePoints(list)
  RestorePoints(list, page.orig)
  local pl, pb = f:GetLeft(), f:GetBottom()
  local l, b, w, h = list:GetRect()
  if not l or w < 100 then
    return false
  end
  local x, y = l - pl, b - pb
  local H = page.kind == "item" and 190 or 165
  if h >= H + 70 then
    -- the list keeps its top and ends above our box
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", f, "BOTTOMLEFT", x, y + h)
    list:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", x + w, y + H + GAP)
  else -- short list: our box goes under it, as tall as the room allows
    H = math.min(H, y - GAP - 4)
    y = y - GAP - H
    if H < 90 then
      return false
    end
  end
  page.box:ClearAllPoints()
  page.box:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, y)
  page.box:SetSize(w, H)
  if page.kind == "item" then
    local sw = math.min(200, math.floor(w * 0.27))
    local cw = math.floor((w - sw - 2 * GAP) * 0.6)
    for _, c in ipairs(page.charts) do
      c:ClearAllPoints()
    end
    page.stats:ClearAllPoints()
    page.charts[1]:SetPoint("TOPLEFT", page.box, "TOPLEFT", 0, 0)
    page.charts[1]:SetSize(cw, H)
    page.charts[2]:SetPoint("TOPLEFT", page.charts[1], "TOPRIGHT", GAP, 0)
    page.charts[2]:SetSize(w - sw - 2 * GAP - cw, H)
    page.stats:SetPoint("TOPRIGHT", page.box, "TOPRIGHT", 0, 0)
    page.stats:SetSize(sw, H)
  else
    page.charts[1]:ClearAllPoints()
    page.charts[1]:SetAllPoints(page.box)
    -- stats go under the buy controls on the left, never over the Buy button
    local top = y + H
    local btn = BuyButtonOf(f)
    local bb = btn and btn:IsShown() and btn:GetBottom()
    if bb then
      top = math.min(top, bb - pb - GAP)
    end
    page.stats:ClearAllPoints()
    if top - y >= 60 then
      page.stats:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, y)
      page.stats:SetSize(math.max(150, x - 12 - 2 * GAP), top - y)
      page.statsOff = nil
    else
      page.statsOff = true -- no room left under the Buy button
    end
  end
  return true
end

local function Draw(page)
  local id = ShownItem(page)
  if not id or not AX.db then
    page.box:Hide()
    page.stats:Hide()
    return
  end
  page.id = id
  local ri = Range()
  local secs, now = AX.CHART_RANGES[ri][2], time()
  local pts = AX.ChartSeries(id, secs, now)
  local st = AX.ChartStats(pts)
  for i, c in ipairs(page.charts) do
    c.rangeIdx = ri
    DrawChart(c, page.kind == "item" and (i == 1 and "price" or "qty") or "both", id, pts, secs, now)
  end
  for i, b in ipairs(page.btns) do
    b:SetBackdropBorderColor(unpack(i == ri and ACCENT or EDGE))
  end
  page.stats.title:SetText("AuctionX  |cff777777" .. AX.CHART_RANGES[ri][1] .. "|r")
  DrawStats(page.stats, AX.ChartInfo(id, pts, st))
end

-- "Pop Out Chart": opens the item in the candlestick window (Candles.lua). It sits on
-- the auction house's top row (beside Back / "N Available"), centred on the page,
-- and shows even when the item page chart is turned off.
local function PlacePop(page)
  local pop, f = page.pop, page.frame
  pop:ClearAllPoints()
  local back = rawget(f, "BackButton")
  local ok = false
  if type(back) == "table" and back.GetCenter then
    local bx = back:GetCenter()
    local fx = f:GetCenter()
    if type(bx) == "number" and type(fx) == "number" then
      pop:SetPoint("CENTER", back, "CENTER", fx - bx, 0)
      ok = true
    end
  end
  if not ok then
    pop:SetPoint("BOTTOM", f, "TOP", 0, 4)
  end
end

local function MakePop(page)
  local pop = CreateFrame("Button", nil, page.frame, "UIPanelButtonTemplate")
  pop:SetSize(124, 22)
  pop:SetText("Pop Out Chart")
  -- above Window.lua's drag bar (AuctionHouseFrame level + 20), which would eat clicks
  local ahLevel = AuctionHouseFrame and AuctionHouseFrame.GetFrameLevel and AuctionHouseFrame:GetFrameLevel()
  pop:SetFrameLevel(math.max(page.frame:GetFrameLevel() + 25, (tonumber(ahLevel) or 0) + 30))
  pop:SetScript("OnClick", function()
    local id = page.id or ShownItem(page)
    if id and AX.ShowCandles then
      AX.ShowCandles(id)
    end
  end)
  pop:SetScript("OnEnter", function()
    GameTooltip:SetOwner(pop, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Price chart", 1, 1, 1)
    GameTooltip:AddLine("Opens this item's candlestick chart in its own window.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  pop:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  page.pop = pop
end

local function Show(page)
  if page.pop then
    pcall(PlacePop, page)
  end
  if not (AX.db and AX.db.settings.chart ~= false) then
    return
  end
  if not page.box then
    page.box = CreateFrame("Frame", nil, page.frame)
    page.box:SetFrameLevel(page.frame:GetFrameLevel() + 20)
    page.charts = { CreateChart(page.box) }
    if page.kind == "item" then
      page.charts[2] = CreateChart(page.box)
    end
    page.stats = CreateStats(page.frame)
    page.stats:SetFrameLevel(page.frame:GetFrameLevel() + 20)
    RangeButtons(page, page.charts[1])
  end
  if not Layout(page) then
    page.box:Hide()
    page.stats:Hide()
    return
  end
  page.box:Show()
  if page.statsOff then
    page.stats:Hide()
  else
    page.stats:Show()
  end
  Draw(page)
end

local function Hide(page)
  if page.box then
    page.box:Hide()
    page.stats:Hide()
  end
  if page.orig then
    RestorePoints(page.list, page.orig)
  end
end

-- Re-fit the chart and stats to the page (the AH window was resized or the filter list toggled).
function AX.ChartRelayout()
  for _, page in pairs(pages) do
    if page.box and page.frame:IsShown() then
      Show(page)
    end
  end
end

local pending = false
function AX.ChartRefresh(now)
  local function run()
    pending = false
    for _, page in pairs(pages) do
      if page.frame:IsShown() then
        if page.box and page.box:IsShown() and ShownItem(page) then
          Draw(page)
        else
          Show(page)
        end
      end
    end
  end
  if now then
    return run()
  end
  if pending then
    return
  end
  pending = true
  C_Timer.After(0.2, run) -- several search results arrive together; draw once
end

local function Hook(frame, kind, setter)
  if not frame or pages[frame] then
    return
  end
  local page = { frame = frame, kind = kind, list = frame.ItemList }
  pages[frame] = page
  MakePop(page)
  frame:HookScript("OnShow", function()
    C_Timer.After(0, function()
      if frame:IsShown() then
        Show(page)
      end
    end)
  end)
  frame:HookScript("OnHide", function()
    if page.box then
      page.box:Hide()
      page.stats:Hide()
    end
  end)
  if setter and frame[setter] then
    hooksecurefunc(frame, setter, function()
      C_Timer.After(0, function()
        if frame:IsShown() then
          Show(page)
        end
      end)
    end)
  end
end

AX.On("AUCTION_HOUSE_SHOW", function()
  local ah = AuctionHouseFrame
  if not ah then
    return
  end
  pcall(Hook, ah.ItemBuyFrame, "item", "SetItemKey")
  pcall(Hook, ah.CommoditiesBuyFrame, "commodity", "SetItemIDAndPrice")
end)

-- New search results, scans and TSM refreshes all pass through AX.Refresh.
local refresh = AX.Refresh
AX.Refresh = function(...)
  if refresh then
    refresh(...)
  end
  if next(pages) then
    AX.ChartRefresh()
  end
end

-- /ax chart: turn the item page chart off and on.
function AX.ToggleChart()
  AX.db.settings.chart = AX.db.settings.chart == false
  for _, page in pairs(pages) do
    if AX.db.settings.chart and page.frame:IsShown() then
      Show(page)
    else
      Hide(page)
    end
  end
  AX.Print("item page chart " .. (AX.db.settings.chart and "on" or "off") .. ".")
end
