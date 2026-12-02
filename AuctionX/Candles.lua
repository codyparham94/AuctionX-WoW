-- AuctionX candlestick chart: a pop-out window for one item (the "Pop out"
-- button on the item page chart, or /ax candles <link or id>).
-- Candles are built from AuctionX's own saved scans (lowest ask per scan);
-- bars under them are the units listed. Moving averages 7/25, an optional TSM
-- market line, a crosshair with an O/H/L/C legend, the current price ladder and
-- a few stats. Mouse wheel zooms, drag pans, double-click resets.
-- Read-only: it sends no auction house requests.
local _, AX = ...

local DAY = 86400
local FLAT = "Interface\\Buttons\\WHITE8X8"
local BG = { 0.06, 0.06, 0.07, 0.96 }
local PANEL = { 0.09, 0.09, 0.1, 1 }
local BAR = { 0.11, 0.11, 0.13, 1 }
local EDGE = { 0.28, 0.28, 0.32, 1 }
local GRID = { 1, 1, 1, 0.06 }
local ACCENT = { 1, 0.78, 0.2, 1 }
local UP = { 0.26, 0.8, 0.45, 1 }
local DOWN = { 0.9, 0.3, 0.3, 1 }
local LINE = { 1, 0.78, 0.2, 1 }
local MA_C = { { 0.4, 0.68, 1, 0.9 }, { 0.75, 0.55, 0.98, 0.9 } } -- MA 7, MA 25
local C_TSM = { 0.4, 0.8, 1, 0.55 }
local MA_N = { 7, 25 }

local AXIS_W, VOL_H, DEPTH_W, STATS_H = 74, 46, 190, 44
local CANDLE_PX = 9 -- target width of a candle plus its gap
local MIN_SPAN = 2 * 3600

AX.CANDLE_RANGES = {
  { "6h", 6 * 3600 },
  { "24h", DAY },
  { "3d", 3 * DAY },
  { "1w", 7 * DAY },
  { "1mo", 30 * DAY },
}
-- candle sizes, finest first
AX.CANDLE_SLOTS = { 900, 1800, 3600, 2 * 3600, 3 * 3600, 4 * 3600, 6 * 3600, 8 * 3600, 12 * 3600, DAY, 2 * DAY, 3 * DAY, 7 * DAY }
local TICKS = { 1800, 3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, DAY, 2 * DAY, 3 * DAY, 7 * DAY, 14 * DAY }

-- short money: 12g 05s / 18s 57c / 40c
local function M(v)
  if not v then
    return "-"
  end
  v = math.floor(v + 0.5)
  if v >= 10000 then
    return ("%dg %02ds"):format(math.floor(v / 10000), math.floor(v / 100) % 100)
  end
  return AX.Money(v)
end
local function Pct(v)
  if not v then
    return "|cff777777-|r"
  end
  local s = ("%+.1f%%"):format(v * 100)
  return (v >= 0 and "|cff66ff66" or "|cffff6666") .. s .. "|r"
end
local function num(v)
  return type(v) == "number" and v or 0
end

---------------------------------------------------------------------------
-- Data (pure, tested)
---------------------------------------------------------------------------
-- Seconds to add to a UTC time to get local time, so day candles start at local midnight.
function AX.TzOffset()
  local t = time()
  local u = date("!*t", t)
  u.isdst = date("*t", t).isdst
  return t - time(u)
end

-- Candle size that keeps about `px` pixels per candle over `span` seconds.
function AX.CandleSlot(span, width, px)
  local most = math.max(12, math.floor(num(width) / (px or CANDLE_PX)))
  for _, s in ipairs(AX.CANDLE_SLOTS) do
    if span / s <= most then
      return s
    end
  end
  return AX.CANDLE_SLOTS[#AX.CANDLE_SLOTS]
end

-- Candles from chart points { t, min, qty, median } (oldest first):
-- { t = bucket start, o, h, l, c, q = units listed at the close, n = scans }.
-- A candle opens at the previous candle's close, so one scan per candle still
-- shows the move since the last one.
function AX.Candles(pts, slot, tz)
  tz = tz or 0
  local out, cur, prevClose = {}, nil, nil
  for _, p in ipairs(pts) do
    local b = math.floor((p[1] + tz) / slot) * slot - tz
    if not cur or cur.t ~= b then
      if cur then
        prevClose = cur.c
      end
      local o = prevClose or p[2]
      cur = { t = b, o = o, h = math.max(o, p[2]), l = math.min(o, p[2]), c = p[2], q = p[3], n = 0 }
      out[#out + 1] = cur
    end
    cur.h = math.max(cur.h, p[2])
    cur.l = math.min(cur.l, p[2])
    cur.c = p[2]
    cur.q = p[3]
    cur.n = cur.n + 1
  end
  return out
end

-- Simple moving average of candle closes over n candles: { [i] = value } from candle n on.
function AX.MovingAvg(candles, n)
  local out, sum = {}, 0
  for i, c in ipairs(candles) do
    sum = sum + c.c
    if i > n then
      sum = sum - candles[i - n].c
    end
    if i >= n then
      out[i] = sum / n
    end
  end
  return out
end

-- High, low, change (first open -> last close) and scans of candles in [t0, t1].
function AX.CandleStats(candles, t0, t1)
  local st = { n = 0 }
  local first, last
  for _, c in ipairs(candles) do
    if c.t + 1 > t0 and c.t <= t1 then
      first = first or c
      last = c
      st.high = math.max(st.high or c.h, c.h)
      st.low = math.min(st.low or c.l, c.l)
      st.n = st.n + c.n
    end
  end
  if first and first.o > 0 then
    st.change = last.c / first.o - 1
  end
  st.last = last
  return st
end

---------------------------------------------------------------------------
-- Small frame helpers
---------------------------------------------------------------------------
local function Flat(f, bg, edge)
  f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
  f:SetBackdropColor(unpack(bg))
  f:SetBackdropBorderColor(unpack(edge))
end
local function Font(parent, template)
  return parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
end
local function Box(parent, w, h)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  Flat(f, PANEL, EDGE)
  if w then
    f:SetSize(w, h)
  end
  return f
end

-- A pool of textures (or lines) on a frame, reset before each draw.
local function Pool(parent, kind, layer)
  return { parent = parent, kind = kind, layer = layer or "ARTWORK", list = {}, n = 0 }
end
local function Reset(p)
  for i = 1, #p.list do
    p.list[i]:Hide()
  end
  p.n = 0
end
local function Take(p)
  p.n = p.n + 1
  local o = p.list[p.n]
  if not o then
    if p.kind == "line" and p.parent.CreateLine then
      o = p.parent:CreateLine(nil, p.layer)
    elseif p.kind == "text" then
      o = Font(p.parent, "GameFontDisableSmall")
    else
      o = p.parent:CreateTexture(nil, p.layer)
    end
    p.list[p.n] = o
  end
  o:Show()
  return o
end
local function Rect(p, x, y, w, h, c)
  local t = Take(p)
  t:SetColorTexture(c[1], c[2], c[3], c[4])
  t:ClearAllPoints()
  t:SetPoint("BOTTOMLEFT", p.parent, "BOTTOMLEFT", x, y)
  t:SetSize(math.max(1, w), math.max(1, h))
  return t
end
local function Seg(p, x1, y1, x2, y2, c, thick)
  local l = Take(p)
  l:SetColorTexture(c[1], c[2], c[3], c[4])
  if l.SetStartPoint then
    l:SetThickness(thick or 1.5)
    l:SetStartPoint("BOTTOMLEFT", p.parent, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", p.parent, x2, y2)
  else -- no line objects: a dot at the end point
    l:SetSize(2, 2)
    l:ClearAllPoints()
    l:SetPoint("CENTER", p.parent, "BOTTOMLEFT", x2, y2)
  end
end

local function Btn(parent, text, w, onClick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, 18)
  Flat(b, BAR, EDGE)
  b:SetNormalFontObject("GameFontHighlightSmall")
  b:SetText(text)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetColorTexture(1, 1, 1, 0.08)
  hl:SetAllPoints()
  b:SetScript("OnClick", onClick)
  return b
end
local function Lit(b, on)
  b:SetBackdropBorderColor(unpack(on and ACCENT or EDGE))
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local win
AX.candleWin = nil -- tests look at what was drawn

local function Settings()
  local s = AX.db.settings
  s.candles = s.candles or {}
  local c = s.candles
  if c.range == nil or not AX.CANDLE_RANGES[c.range] then
    c.range = 4
  end
  if c.ma == nil then
    c.ma = true
  end
  if c.tsm == nil then
    c.tsm = false
  end
  c.style = c.style == "Line" and "Line" or "Candles"
  return c
end

local function ResetView()
  local now = time()
  win.view = { t0 = now - AX.CANDLE_RANGES[Settings().range][2], t1 = now }
end

local Draw

local function PlotGeom()
  local p = win.plot
  return num(p:GetWidth()), num(p:GetHeight())
end

-- Time under the cursor, or nil when the cursor isn't over the plot.
local function CursorXY()
  local p = win.plot
  local scale = num(p:GetEffectiveScale())
  if scale == 0 or not p:GetLeft() then
    return
  end
  local cx, cy = GetCursorPosition()
  local x, y = cx / scale - num(p:GetLeft()), cy / scale - num(p:GetBottom())
  local w, h = PlotGeom()
  if x < 0 or x > w or y < 0 or y > h then
    return
  end
  return x, y
end

local function Zoom(dir)
  local x = CursorXY()
  local w = PlotGeom()
  local v = win.view
  local span = v.t1 - v.t0
  local at = x and w > 0 and (v.t0 + x / w * span) or v.t1
  local f = dir > 0 and 0.8 or 1.25
  local ns = math.max(MIN_SPAN, math.min(AX.KEEP + DAY, span * f))
  local frac = (at - v.t0) / span
  v.t0 = at - frac * ns
  v.t1 = v.t0 + ns
  local now = time()
  if v.t1 > now + ns * 0.25 then -- don't drift far into the future
    v.t1 = now + ns * 0.25
    v.t0 = v.t1 - ns
  end
  Draw()
end

local function HideCross()
  win.vline:Hide()
  win.hline:Hide()
  win.ptag:Hide()
  win.ttag:Hide()
  win.hover = nil
end

local function Legend(c)
  if not c then
    win.legend:SetText("")
    return
  end
  local col = c.c >= c.o and "|cff66ff66" or "|cffff6666"
  win.legend:SetText(
    ("O %s%s|r   H %s%s|r   L %s%s|r   C %s%s|r   %s   |cff999999listed %d  ·  %d scan%s  ·  %s|r"):format(
      col,
      M(c.o),
      col,
      M(c.h),
      col,
      M(c.l),
      col,
      M(c.c),
      Pct(c.o > 0 and c.c / c.o - 1 or nil),
      c.q or 0,
      c.n,
      c.n == 1 and "" or "s",
      date(win.slot >= DAY and "%a %d %b" or "%a %d %b %H:%M", c.t)
    )
  )
end

-- Crosshair on the candle under the cursor; the legend shows that candle.
local function Hover()
  local vis = win.vis or {}
  local x, y = CursorXY()
  if not x or not win.X or #vis == 0 then
    if win.hover then
      HideCross()
      Legend(vis[#vis])
    end
    return
  end
  local best, bd
  for _, c in ipairs(vis) do
    local d = math.abs(win.X(c.t + win.slot / 2) - x)
    if not bd or d < bd then
      best, bd = c, d
    end
  end
  local w, h = PlotGeom()
  local cx = win.X(best.t + win.slot / 2)
  win.vline:ClearAllPoints()
  win.vline:SetPoint("TOPLEFT", win.plot, "TOPLEFT", cx, 0)
  win.vline:SetPoint("BOTTOMLEFT", win.plot, "BOTTOMLEFT", cx, -VOL_H)
  win.vline:Show()
  win.hline:ClearAllPoints()
  win.hline:SetPoint("BOTTOMLEFT", win.plot, "BOTTOMLEFT", 0, y)
  win.hline:SetWidth(w)
  win.hline:Show()
  win.ptag.text:SetText(M(win.lo + y / math.max(1, h) * (win.hi - win.lo)))
  win.ptag:ClearAllPoints()
  win.ptag:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 2, y)
  win.ptag:Show()
  win.ttag.text:SetText(date(win.slot >= DAY and "%a %d %b" or "%a %d %b %H:%M", best.t))
  win.ttag:ClearAllPoints()
  win.ttag:SetPoint("TOP", win.plot, "BOTTOMLEFT", cx, -VOL_H - 2)
  win.ttag:Show()
  if best ~= win.hover then
    win.hover = best
    Legend(best)
  end
end

local function OnUpdate()
  local v = win.view
  if win.drag then
    local cx = GetCursorPosition() / math.max(0.01, num(win.plot:GetEffectiveScale()))
    local w = PlotGeom()
    if w > 0 then
      local dt = (cx - win.drag.x) / w * (win.drag.t1 - win.drag.t0)
      v.t0, v.t1 = win.drag.t0 - dt, win.drag.t1 - dt
      local now = time()
      local span = v.t1 - v.t0
      if v.t1 > now + span * 0.25 then
        v.t1 = now + span * 0.25
        v.t0 = v.t1 - span
      end
      if math.abs(cx - win.drag.lastX) >= 1 then
        win.drag.lastX = cx
        Draw()
      end
    end
  end
  Hover()
end

local function StatBox(parent, label)
  local b = Box(parent)
  b.label = Font(b, "GameFontNormalSmall")
  b.label:SetPoint("TOPLEFT", 8, -6)
  b.label:SetText(label)
  b.value = Font(b, "GameFontHighlight")
  b.value:SetPoint("BOTTOMLEFT", 8, 6)
  return b
end

local function Create()
  win = CreateFrame("Frame", "AuctionXCandles", UIParent, "BackdropTemplate")
  AX.candleWin = win
  win:SetSize(860, 500)
  win:SetPoint("CENTER")
  win:SetFrameStrata("HIGH")
  win:SetToplevel(true)
  Flat(win, BG, EDGE)
  win:SetMovable(true)
  win:SetResizable(true)
  if win.SetResizeBounds then
    win:SetResizeBounds(620, 380, 1600, 1000)
  elseif win.SetMinResize then
    win:SetMinResize(620, 380)
  end
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "AuctionXCandles")
  CreateFrame("Button", nil, win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", 2, 2)

  -- resize grip, bottom right
  local grip = CreateFrame("Button", nil, win)
  grip:SetSize(14, 14)
  grip:SetPoint("BOTTOMRIGHT", -2, 2)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetScript("OnMouseDown", function()
    win:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    win:StopMovingOrSizing()
    Draw()
  end)
  win:SetScript("OnSizeChanged", function()
    if win.id and win:IsShown() then
      Draw()
    end
  end)

  -- header: icon, name, price and change
  win.icon = win:CreateTexture(nil, "ARTWORK")
  win.icon:SetSize(36, 36)
  win.icon:SetPoint("TOPLEFT", 12, -10)
  win.name = Font(win, "GameFontNormalLarge")
  win.name:SetPoint("TOPLEFT", win.icon, "TOPRIGHT", 8, -1)
  win.price = Font(win, "GameFontHighlightLarge")
  win.price:SetPoint("BOTTOMLEFT", win.icon, "BOTTOMRIGHT", 8, 0)
  win.sub = Font(win, "GameFontDisableSmall")
  win.sub:SetPoint("LEFT", win.price, "RIGHT", 12, 0)

  -- right column: price ladder
  win.depth = Box(win)
  win.depth:SetPoint("TOPRIGHT", -10, -56)
  win.depth:SetPoint("BOTTOMRIGHT", -10, 10)
  win.depth:SetWidth(DEPTH_W)
  win.depth.title = Font(win.depth, "GameFontNormal")
  win.depth.title:SetPoint("TOPLEFT", 8, -8)
  win.depth.title:SetText("Market depth")
  win.depth.count = Font(win.depth, "GameFontDisableSmall")
  win.depth.count:SetPoint("TOPRIGHT", -8, -10)
  local hdr = Font(win.depth, "GameFontDisableSmall")
  hdr:SetPoint("TOPLEFT", 8, -28)
  hdr:SetText("Price")
  local hq = Font(win.depth, "GameFontDisableSmall")
  hq:SetPoint("TOPRIGHT", -62, -28)
  hq:SetText("Qty")
  local ht = Font(win.depth, "GameFontDisableSmall")
  ht:SetPoint("TOPRIGHT", -8, -28)
  ht:SetText("Total")
  win.depth.rows = {}
  win.depth.note = Font(win.depth, "GameFontDisableSmall")
  win.depth.note:SetPoint("BOTTOMLEFT", 8, 8)
  win.depth.note:SetPoint("BOTTOMRIGHT", -8, 8)
  win.depth.note:SetJustifyH("LEFT")

  -- chart panel
  local panel = Box(win)
  panel:SetPoint("TOPLEFT", 10, -56)
  panel:SetPoint("BOTTOMRIGHT", win.depth, "BOTTOMLEFT", -8, STATS_H + 8)
  win.panel = panel

  -- toolbar: ranges | style | indicators
  win.rangeBtns = {}
  for i, r in ipairs(AX.CANDLE_RANGES) do
    local b = Btn(panel, r[1], 34, function()
      Settings().range = i
      ResetView()
      Draw()
    end)
    b:SetPoint("TOPLEFT", 8 + (i - 1) * 37, -7)
    win.rangeBtns[i] = b
  end
  local x0 = 8 + #AX.CANDLE_RANGES * 37 + 10
  win.styleBtns = {}
  for i, s in ipairs({ "Candles", "Line" }) do
    local b = Btn(panel, s, 56, function()
      Settings().style = s
      Draw()
    end)
    b:SetPoint("TOPLEFT", x0 + (i - 1) * 59, -7)
    b.style = s
    win.styleBtns[i] = b
  end
  x0 = x0 + 2 * 59 + 10
  win.maBtn = Btn(panel, "MA 7/25", 60, function()
    Settings().ma = not Settings().ma
    Draw()
  end)
  win.maBtn:SetPoint("TOPLEFT", x0, -7)
  win.tsmBtn = Btn(panel, "TSM market", 74, function()
    Settings().tsm = not Settings().tsm
    Draw()
  end)
  win.tsmBtn:SetPoint("TOPLEFT", x0 + 63, -7)
  win.nowBtn = Btn(panel, "Back to now", 76, function()
    ResetView()
    Draw()
  end)

  win.legend = Font(panel, "GameFontHighlightSmall")
  win.legend:SetPoint("TOPLEFT", 10, -31)
  win.legend:SetPoint("RIGHT", panel, "RIGHT", -AXIS_W, 0)
  win.legend:SetJustifyH("LEFT")

  -- plot, volume strip, axes
  local plot = CreateFrame("Frame", nil, panel)
  plot:SetPoint("TOPLEFT", 10, -50)
  plot:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -AXIS_W, VOL_H + 34)
  if plot.SetClipsChildren then
    plot:SetClipsChildren(true)
  end
  plot:EnableMouse(true)
  plot:EnableMouseWheel(true)
  win.plot = plot
  local vol = CreateFrame("Frame", nil, panel)
  vol:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -4)
  vol:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -4)
  vol:SetHeight(VOL_H - 4)
  if vol.SetClipsChildren then
    vol:SetClipsChildren(true)
  end
  win.vol = vol
  win.nowBtn:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", -4, 4)
  win.nowBtn:SetFrameLevel(plot:GetFrameLevel() + 10)

  win.grid = Pool(plot, "tex", "BACKGROUND")
  win.bodies = Pool(plot, "tex", "ARTWORK")
  win.lines = Pool(plot, "line", "ARTWORK")
  win.vols = Pool(vol, "tex", "ARTWORK")
  win.ylabels = Pool(panel, "text")
  win.xlabels = Pool(panel, "text")

  win.last = Box(panel, AXIS_W - 4, 16)
  win.last:SetFrameLevel(plot:GetFrameLevel() + 6)
  Flat(win.last, UP, UP)
  win.last.text = Font(win.last, "GameFontHighlightSmall")
  win.last.text:SetPoint("CENTER")
  win.last.text:SetTextColor(0, 0, 0)

  win.empty = Font(plot, "GameFontDisable")
  win.empty:SetPoint("CENTER")
  win.empty:SetWidth(360)

  -- crosshair
  local over = CreateFrame("Frame", nil, panel)
  over:SetAllPoints(panel)
  over:SetFrameLevel(plot:GetFrameLevel() + 8)
  win.vline = over:CreateTexture(nil, "OVERLAY")
  win.vline:SetColorTexture(1, 1, 1, 0.3)
  win.vline:SetWidth(1)
  win.hline = over:CreateTexture(nil, "OVERLAY")
  win.hline:SetColorTexture(1, 1, 1, 0.3)
  win.hline:SetHeight(1)
  win.ptag = Box(over, AXIS_W - 4, 16)
  win.ptag.text = Font(win.ptag, "GameFontHighlightSmall")
  win.ptag.text:SetPoint("CENTER")
  win.ttag = Box(over, 120, 16)
  win.ttag.text = Font(win.ttag, "GameFontHighlightSmall")
  win.ttag.text:SetPoint("CENTER")
  HideCross()

  win.hint = Font(panel, "GameFontDisableSmall")
  win.hint:SetPoint("BOTTOMLEFT", 10, 5)
  win.hint:SetText("Scroll to zoom  ·  drag to move  ·  double-click to reset")
  win.slotText = Font(panel, "GameFontDisableSmall")
  win.slotText:SetPoint("BOTTOMRIGHT", -10, 5)

  -- stat boxes under the chart
  win.stats = {}
  for i, label in ipairs({ "High", "Low", "Listed now", "Sold / day" }) do
    win.stats[i] = StatBox(win, label)
  end

  -- mouse: wheel zooms, drag pans, double-click resets
  plot:SetScript("OnMouseWheel", function(_, d)
    Zoom(d)
  end)
  plot:SetScript("OnMouseDown", function(_, button)
    if button ~= "LeftButton" then
      return
    end
    local t = GetTime()
    if win.lastClick and t - win.lastClick < 0.35 then
      win.lastClick = nil
      win.drag = nil
      ResetView()
      Draw()
      return
    end
    win.lastClick = t
    local cx = GetCursorPosition() / math.max(0.01, num(plot:GetEffectiveScale()))
    win.drag = { x = cx, lastX = cx, t0 = win.view.t0, t1 = win.view.t1 }
  end)
  plot:SetScript("OnMouseUp", function()
    win.drag = nil
  end)
  plot:SetScript("OnLeave", function()
    if not win.drag then
      HideCross()
      Legend(win.vis and win.vis[#win.vis])
    end
  end)
  win:SetScript("OnUpdate", OnUpdate)
  win:SetScript("OnHide", function()
    win.drag = nil
  end)
end

local function LayoutStats()
  local pw = num(win.panel:GetWidth())
  local n = #win.stats
  local bw = (pw - (n - 1) * 8) / n
  for i, b in ipairs(win.stats) do
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", win.panel, "BOTTOMLEFT", (i - 1) * (bw + 8), -8)
    b:SetSize(math.max(40, bw), STATS_H)
  end
end

local function DrawDepth(id)
  local d = win.depth
  local tiers, src, seen = AX.Current(id)
  local total = 0
  for _, t in ipairs(tiers) do
    total = total + (t[2] < math.huge and t[2] or 0)
  end
  d.count:SetText(total > 0 and (total .. " listed") or "")
  local h = num(d:GetHeight())
  local fit = math.max(1, math.floor((h - 70) / 16))
  local run = 0
  for i = 1, math.max(#d.rows, math.min(#tiers, fit)) do
    local r = d.rows[i]
    if not r then
      r = CreateFrame("Frame", nil, d)
      r:SetHeight(15)
      r:SetPoint("TOPLEFT", 4, -42 - (i - 1) * 16)
      r:SetPoint("TOPRIGHT", -4, -42 - (i - 1) * 16)
      r.bar = r:CreateTexture(nil, "BACKGROUND")
      r.bar:SetPoint("TOPRIGHT")
      r.bar:SetPoint("BOTTOMRIGHT")
      r.p = Font(r)
      r.p:SetPoint("LEFT", 4, 0)
      r.q = Font(r)
      r.q:SetPoint("RIGHT", -58, 0)
      r.t = Font(r)
      r.t:SetPoint("RIGHT", -4, 0)
      d.rows[i] = r
    end
    local t = i <= fit and tiers[i]
    if t then
      local q = t[2] < math.huge and t[2] or nil
      run = run + (q or 0)
      r.p:SetText(M(t[1]))
      r.q:SetText(q and tostring(q) or "?")
      r.t:SetText(q and tostring(run) or "")
      local share = total > 0 and q and run / total or 0
      r.bar:SetColorTexture(DOWN[1], DOWN[2], DOWN[3], 0.25)
      r.bar:SetWidth(math.max(1, share * (DEPTH_W - 8)))
      r:Show()
    else
      r:Hide()
    end
  end
  if #tiers == 0 then
    d.note:SetText("Not listed in the last scan.")
  elseif src == "TSM" then
    d.note:SetText("From TSM (no fresh AuctionX scan).")
  else
    d.note:SetText("Scanned " .. AX.Ago(seen) .. (#tiers > fit and (" · " .. (#tiers - fit) .. " more tiers") or ""))
  end
end

Draw = function()
  if not win or not win.id then
    return
  end
  local id, s = win.id, Settings()
  local now = time()
  local v = win.view
  local span = math.max(MIN_SPAN, v.t1 - v.t0)
  local w, h = PlotGeom()
  local tz = AX.TzOffset()

  Reset(win.grid)
  Reset(win.bodies)
  Reset(win.lines)
  Reset(win.vols)
  Reset(win.ylabels)
  Reset(win.xlabels)
  HideCross()
  LayoutStats()

  for i, b in ipairs(win.rangeBtns) do
    Lit(b, i == s.range and math.abs(span - AX.CANDLE_RANGES[i][2]) < 60 and math.abs(v.t1 - now) < 120)
  end
  for _, b in ipairs(win.styleBtns) do
    Lit(b, b.style == s.style)
  end
  Lit(win.maBtn, s.ma)
  Lit(win.tsmBtn, s.tsm)
  win.nowBtn:SetShown(v.t1 < now - span * 0.05)

  -- every saved point; candles over all of them so the averages have history
  local pts = AX.ChartSeries(id, AX.KEEP + DAY, now)
  local slot = AX.CandleSlot(span, w)
  win.slot = slot
  local candles = AX.Candles(pts, slot, tz)
  local mas = s.ma and { AX.MovingAvg(candles, MA_N[1]), AX.MovingAvg(candles, MA_N[2]) } or {}
  local vis = {}
  local first, lastIdx
  for i, c in ipairs(candles) do
    if c.t + slot > v.t0 and c.t <= v.t1 then
      vis[#vis + 1] = c
      first = first or i
      lastIdx = i
    end
  end
  win.vis, win.candles = vis, candles

  -- header
  win.name:SetText(AX.ItemName(id))
  local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (GetItemIcon and GetItemIcon(id))
  win.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  local tiers = AX.Current(id)
  local lowNow = tiers[1] and tiers[1][1]
  local st = AX.CandleStats(candles, v.t0, v.t1)
  win.price:SetText((lowNow and M(lowNow) or "|cff777777not listed|r") .. "  " .. Pct(st.change))
  local latest = pts[#pts]
  win.sub:SetText(
    ("%s  ·  %d scan%s in view%s"):format(
      date("%d %b %H:%M", v.t0) .. " - " .. (math.abs(v.t1 - now) < 120 and "now" or date("%d %b %H:%M", v.t1)),
      st.n,
      st.n == 1 and "" or "s",
      latest and ("  ·  last scan " .. AX.Ago(latest[1])) or ""
    )
  )
  win.slotText:SetText(
    (slot >= DAY and (slot / DAY .. "-day") or slot >= 3600 and (slot / 3600 .. "-hour") or (slot / 60 .. "-minute")) .. " candles"
  )

  -- stats
  win.stats[1].value:SetText(M(st.high))
  win.stats[2].value:SetText(M(st.low))
  local listed
  for _, t in ipairs(tiers) do
    listed = (listed or 0) + (t[2] < math.huge and t[2] or 0)
  end
  win.stats[3].value:SetText(listed and tostring(listed) or "0")
  local sold = AX.GonePerDay(id)
  win.stats[4].value:SetText(sold and ("%.1f"):format(sold) or "-")

  DrawDepth(id)

  if #vis == 0 or w < 20 or h < 20 then
    win.X = nil
    win.empty:SetText(
      #pts == 0 and "No AuctionX scans of this item yet.\nSearch it on the auction house or run /ax scan."
        or "No scans in this range.\nScroll out or pick a longer range."
    )
    win.last:Hide()
    Legend(nil)
    return
  end
  win.empty:SetText(#pts == 1 and "|cff777777one scan so far: candles appear as more scans come in|r" or "")

  -- y range over what is in view
  local lo, hi
  for i = first, lastIdx do
    local c = candles[i]
    lo, hi = math.min(lo or c.l, c.l), math.max(hi or c.h, c.h)
    for _, ma in ipairs(mas) do
      if ma[i] then
        lo, hi = math.min(lo, ma[i]), math.max(hi, ma[i])
      end
    end
  end
  local tsm = s.tsm and AX.TSM("dbmarket", id)
  if tsm and tsm >= lo * 0.5 and tsm <= hi * 1.5 then
    lo, hi = math.min(lo, tsm), math.max(hi, tsm)
  else
    tsm = nil
  end
  local pad = math.max(1, (hi - lo) * 0.1)
  lo, hi = math.max(0, lo - pad), hi + pad
  win.lo, win.hi = lo, hi
  local function Y(p)
    return (p - lo) / math.max(1, hi - lo) * h
  end
  local function X(t)
    return (t - v.t0) / span * w
  end
  win.X = X

  -- grid + price axis
  for k = 0, 4 do
    local y = h * k / 4
    Rect(win.grid, 0, y, w, 1, GRID)
    local l = Take(win.ylabels)
    l:ClearAllPoints()
    l:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 6, y)
    l:SetText(M(lo + (hi - lo) * k / 4))
  end
  -- time axis
  local tick = TICKS[#TICKS]
  for _, t in ipairs(TICKS) do
    if span / t <= 6 then
      tick = t
      break
    end
  end
  local t = math.ceil((v.t0 + tz) / tick) * tick - tz
  while t <= v.t1 do
    local x = X(t)
    Rect(win.grid, x, 0, 1, h, GRID)
    local l = Take(win.xlabels)
    l:ClearAllPoints()
    l:SetPoint("TOP", win.plot, "BOTTOMLEFT", x, -VOL_H - 2)
    local d = date("*t", t)
    l:SetText(date((tick >= DAY or (d.hour == 0 and d.min == 0)) and "%a %d" or "%H:%M", t))
    t = t + tick
  end

  -- candles / line and volume
  local cw = math.max(1, slot / span * w)
  local bw = math.max(1, math.min(cw * 0.7, cw - 1))
  local qmax = 1
  for _, c in ipairs(vis) do
    qmax = math.max(qmax, c.q or 0)
  end
  local vh = num(win.vol:GetHeight())
  local px, py
  for _, c in ipairs(vis) do
    local cx = X(c.t + slot / 2)
    local col = c.c >= c.o and UP or DOWN
    if s.style == "Candles" then
      Rect(win.bodies, cx - 0.5, Y(c.l), 1, Y(c.h) - Y(c.l), col)
      local yo, yc = Y(c.o), Y(c.c)
      Rect(win.bodies, cx - bw / 2, math.min(yo, yc), bw, math.abs(yo - yc), col)
    else
      local y = Y(c.c)
      if px then
        Seg(win.lines, px, py, cx, y, LINE, 2)
      end
      px, py = cx, y
    end
    Rect(win.vols, cx - bw / 2, 0, bw, (c.q or 0) / qmax * vh, { col[1], col[2], col[3], 0.45 })
  end
  if s.style == "Line" and #vis == 1 then
    Seg(win.lines, 0, py, w, py, LINE, 2)
  end
  for k, ma in ipairs(mas) do
    local mx, my
    for i = first, lastIdx do
      if ma[i] then
        local x, y = X(candles[i].t + slot / 2), Y(ma[i])
        if mx then
          Seg(win.lines, mx, my, x, y, MA_C[k], 1.2)
        end
        mx, my = x, y
      end
    end
  end
  if tsm then
    local y = Y(tsm)
    Seg(win.lines, 0, y, w, y, C_TSM, 1)
  end

  -- last price tag on the axis
  local lc = vis[#vis]
  local ly = Y(lc.c)
  if ly >= 0 and ly <= h then
    Flat(win.last, lc.c >= lc.o and UP or DOWN, lc.c >= lc.o and UP or DOWN)
    win.last.text:SetText(M(lc.c))
    win.last:ClearAllPoints()
    win.last:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 2, ly)
    win.last:Show()
    Rect(win.grid, 0, ly, w, 1, { 0.26, 0.8, 0.45, 0.35 })
  else
    win.last:Hide()
  end
  Legend(lc)
end

-- Open the candle window on an item (or switch it to another item).
function AX.ShowCandles(id)
  id = tonumber(id)
  if not id or not AX.db then
    return
  end
  if not win then
    Create()
  end
  if C_Item and C_Item.RequestLoadItemDataByID then
    pcall(C_Item.RequestLoadItemDataByID, id)
  end
  if win.id ~= id then
    win.id = id
    ResetView()
  end
  win:Show()
  Draw()
end

-- /ax candles [link or id]: no item given opens the one on the auction house item page.
function AX.CandlesCommand(id)
  if not id then
    for _, page in pairs(AX.chartPages or {}) do
      if page.id and page.frame:IsShown() then
        id = page.id
      end
    end
  end
  if id then
    AX.ShowCandles(id)
  else
    AX.Print("open an item on the auction house first, or use /ax candles <item link or id>.")
  end
end

function AX.HideCandles()
  if win then
    win:Hide()
  end
end

-- New scans, search results and TSM refreshes pass through AX.Refresh.
local refresh = AX.Refresh
AX.Refresh = function(...)
  if refresh then
    refresh(...)
  end
  if win and win:IsShown() and win.id and not win.drag then
    if win.view and math.abs(win.view.t1 - time()) < 600 then
      local span = win.view.t1 - win.view.t0
      win.view.t1 = time()
      win.view.t0 = win.view.t1 - span
    end
    Draw()
  end
end
