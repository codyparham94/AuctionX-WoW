-- AuctionX candlestick chart: a pop-out window for one item (the "Pop Out Chart"
-- button on the auction house item page, or /ax candles <link or id>).
-- Candles are built from AuctionX's saved scans and the shared price history
-- (lowest ask per scan); empty stretches between scans carry the last price
-- forward as flat candles. Bars under the candles are units listed. Moving
-- averages 7/25, an optional TSM market line, a crosshair with an O/H/L/C
-- legend, the current price ladder and a few stats. Mouse wheel zooms, drag
-- pans, double-click resets. Read-only: it sends no auction house requests.
local _, AX = ...

local DAY = 86400
local FLAT = "Interface\\Buttons\\WHITE8X8"
local TIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local GOLD = { 1, 0.82, 0, 1 }
local UP = { 0.25, 0.85, 0.35, 1 }
local DOWN = { 0.92, 0.27, 0.27, 1 }
local FLATC = { 0.55, 0.62, 0.72, 0.9 } -- carried-forward candles
local LINE = { 1, 0.82, 0.2, 1 }
local MA_C = { { 0.4, 0.68, 1, 0.95 }, { 0.75, 0.55, 0.98, 0.95 } } -- MA 7, MA 25
local C_TSM = { 0.55, 0.62, 0.72, 0.8 }
local MA_N = { 7, 25 }

local AXIS_W, VOL_H, DEPTH_W, STATS_H = 82, 44, 250, 50
local CANDLE_PX = 8 -- target width of a candle plus its gap
local MIN_SPAN = 2 * 3600
local MAX_FILL = 2000 -- most candles drawn at once

AX.CANDLE_RANGES = {
  { "6 hours", 6 * 3600 },
  { "1 day", DAY },
  { "3 days", 3 * DAY },
  { "1 week", 7 * DAY },
  { "1 month", 30 * DAY },
  { "3 months", 91 * DAY },
  { "1 year", 365 * DAY },
}
local STYLES = { "Candles", "Line", "Area" }
-- candle sizes, finest first
AX.CANDLE_SLOTS = { 900, 1800, 3600, 2 * 3600, 3 * 3600, 4 * 3600, 6 * 3600, 8 * 3600, 12 * 3600, DAY, 2 * DAY, 3 * DAY, 7 * DAY }
local TICKS = { 1800, 3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, DAY, 2 * DAY, 3 * DAY, 7 * DAY, 14 * DAY, 30 * DAY, 61 * DAY }

-- Money with coin icons where the client has them; whole silver from 1g up.
local function Coins(v)
  if not v then
    return "-"
  end
  v = math.floor(v + 0.5)
  if v >= 10000 then
    v = math.floor(v / 100 + 0.5) * 100
  end
  if GetCoinTextureString then
    return GetCoinTextureString(v)
  end
  return AX.Money(v)
end
local function Pct(v)
  if not v then
    return "|cff777777-|r"
  end
  return (v >= 0 and "|cff33dd55" or "|cffee4444") .. ("%+.1f%%"):format(v * 100) .. "|r"
end
local function num(v)
  return type(v) == "number" and v or 0
end
local function SpanName(secs)
  for _, r in ipairs(AX.CANDLE_RANGES) do
    if math.abs(r[2] - secs) < 60 then
      return r[1]
    end
  end
  if secs >= 2 * DAY then
    return ("%.0f days"):format(secs / DAY)
  end
  return ("%.0f hours"):format(secs / 3600)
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
-- shows the move since the last one. With fillTo, empty buckets between scans
-- (and after the last one up to fillTo) become flat candles at the last close
-- with n = 0.
function AX.Candles(pts, slot, tz, fillTo)
  tz = tz or 0
  local out, cur = {}, nil
  local function bucket(t)
    return math.floor((t + tz) / slot) * slot - tz
  end
  local function carry(upTo)
    while cur and cur.t + slot < upTo and #out < MAX_FILL * 4 do
      cur = { t = cur.t + slot, o = cur.c, h = cur.c, l = cur.c, c = cur.c, q = cur.q, n = 0 }
      out[#out + 1] = cur
    end
  end
  for _, p in ipairs(pts) do
    local b = bucket(p[1])
    if not cur or cur.t ~= b then
      if fillTo then
        carry(b)
      end
      local o = cur and cur.c or p[2]
      cur = { t = b, o = o, h = math.max(o, p[2]), l = math.min(o, p[2]), c = p[2], q = p[3], n = 0 }
      out[#out + 1] = cur
    end
    cur.h = math.max(cur.h, p[2])
    cur.l = math.min(cur.l, p[2])
    cur.c = p[2]
    cur.q = p[3]
    cur.n = cur.n + 1
  end
  if fillTo then
    carry(bucket(fillTo) + slot)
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

-- The biggest tier when it stands out: at least 30% of all listed and 3x the
-- next biggest. Returns its index or nil.
function AX.PriceWall(tiers)
  local total, best, second = 0, nil, 0
  for i, t in ipairs(tiers) do
    local q = t[2] < math.huge and t[2] or 0
    total = total + q
    if not best or q > tiers[best][2] then
      second = best and tiers[best][2] or second
      best = i
    elseif q > second then
      second = q
    end
  end
  if best and total > 0 and tiers[best][2] >= total * 0.3 and tiers[best][2] >= 3 * math.max(1, second) then
    return best
  end
end

---------------------------------------------------------------------------
-- Frame helpers
---------------------------------------------------------------------------
local function Panel(parent)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetBackdrop({ bgFile = FLAT, edgeFile = TIP_EDGE, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  f:SetBackdropColor(0, 0, 0, 0.55)
  f:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
  return f
end
local function Tag(parent, bg, fg)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
  f:SetBackdropColor(bg[1], bg[2], bg[3], 1)
  f:SetBackdropBorderColor(bg[1] * 0.7, bg[2] * 0.7, bg[3] * 0.7, 1)
  f:SetSize(AXIS_W - 6, 17)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.text:SetPoint("CENTER", 0, 0)
  f.text:SetTextColor(fg[1], fg[2], fg[3])
  return f
end
local function Font(parent, template)
  return parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
end

-- A pool of textures, lines or labels on a frame, reset before each draw.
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
      o = Font(p.parent, "GameFontHighlightSmall")
      o:SetTextColor(0.72, 0.72, 0.72)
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

-- Dropdown: a box with the current choice and a gold arrow; click lists the choices.
local openMenu
local function Dropdown(parent, w, items, onPick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, 22)
  b:SetBackdrop({ bgFile = FLAT, edgeFile = TIP_EDGE, edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
  b:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
  b:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  b.text = Font(b, "GameFontHighlightSmall")
  b.text:SetPoint("LEFT", 8, 0)
  local arrow = b:CreateTexture(nil, "ARTWORK")
  arrow:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
  arrow:SetSize(22, 22)
  arrow:SetPoint("RIGHT", 2, 0)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetColorTexture(1, 1, 1, 0.06)
  hl:SetAllPoints()
  local menu = CreateFrame("Frame", nil, b, "BackdropTemplate")
  menu:SetBackdrop({ bgFile = FLAT, edgeFile = TIP_EDGE, edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
  menu:SetBackdropColor(0.04, 0.04, 0.04, 0.98)
  menu:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -1)
  menu:SetSize(w, #items * 18 + 8)
  menu:Hide()
  for i, it in ipairs(items) do
    local o = CreateFrame("Button", nil, menu)
    o:SetSize(w - 8, 18)
    o:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 18)
    o:SetNormalFontObject("GameFontHighlightSmall")
    o:SetText(it[1])
    local fs = o:GetFontString()
    if fs and fs.ClearAllPoints then
      fs:ClearAllPoints()
      fs:SetPoint("LEFT", 6, 0)
    end
    local ohl = o:CreateTexture(nil, "HIGHLIGHT")
    ohl:SetColorTexture(1, 0.82, 0, 0.18)
    ohl:SetAllPoints()
    o:SetScript("OnClick", function()
      menu:Hide()
      openMenu = nil
      b:Set(it[2])
      onPick(it[2])
    end)
  end
  b:SetScript("OnClick", function()
    if menu:IsShown() then
      menu:Hide()
      openMenu = nil
    else
      if openMenu then
        openMenu:Hide()
      end
      menu:Show()
      openMenu = menu
    end
  end)
  function b:Set(v)
    for _, it in ipairs(items) do
      if it[2] == v then
        self.text:SetText(it[1])
        return
      end
    end
    self.text:SetText("Custom")
  end
  b.menu = menu
  return b
end

local function Check(parent, label, onClick)
  local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  c:SetSize(22, 22)
  c.label = Font(c, "GameFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 1, 0)
  c.label:SetText(label)
  c:SetScript("OnClick", function(self)
    onClick(self:GetChecked() and true or false)
  end)
  return c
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
  if not AX.CANDLE_RANGES[c.range or 0] then
    c.range = 4
  end
  if c.ma == nil then
    c.ma = true
  end
  c.tsm = c.tsm and true or false
  if c.style ~= "Line" and c.style ~= "Area" then
    c.style = "Candles"
  end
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

-- Cursor position inside the plot, or nil when the cursor isn't over it.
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

local function Clamp(v)
  local now = time()
  local span = v.t1 - v.t0
  if v.t1 > now + span * 0.1 then -- don't drift far into the future
    v.t1 = now + span * 0.1
    v.t0 = v.t1 - span
  end
  if v.t0 < now - 366 * DAY then
    v.t0 = now - 366 * DAY
    v.t1 = v.t0 + span
  end
end

local function Zoom(dir)
  local x = CursorXY()
  local w = PlotGeom()
  local v = win.view
  local span = v.t1 - v.t0
  local at = x and w > 0 and (v.t0 + x / w * span) or v.t1
  local ns = math.max(MIN_SPAN, math.min(366 * DAY, span * (dir > 0 and 0.8 or 1.25)))
  local frac = (at - v.t0) / span
  v.t0 = at - frac * ns
  v.t1 = v.t0 + ns
  Clamp(v)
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
  local col = c.n == 0 and "|cffaab4c0" or c.c >= c.o and "|cff33dd55" or "|cffee4444"
  win.legend:SetText(
    ("|cffaaaaaaO|r %s%s|r  |cffaaaaaaH|r %s%s|r  |cffaaaaaaL|r %s%s|r  |cffaaaaaaC|r %s%s|r  %s   |cff888888%s|r"):format(
      col,
      Coins(c.o),
      col,
      Coins(c.h),
      col,
      Coins(c.l),
      col,
      Coins(c.c),
      Pct(c.o > 0 and c.c / c.o - 1 or nil),
      c.n == 0 and "no scan, last price carried" or ("listed %d  ·  %d scan%s"):format(c.q or 0, c.n, c.n == 1 and "" or "s")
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
  win.ptag.text:SetText(Coins(win.lo + y / math.max(1, h) * (win.hi - win.lo)))
  win.ptag:ClearAllPoints()
  win.ptag:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 3, y)
  win.ptag:Show()
  win.ttag.text:SetText(date(win.slot >= DAY and "%a %b %d" or "%b %d %H:%M", best.t))
  win.ttag:ClearAllPoints()
  win.ttag:SetPoint("TOP", win.plot, "BOTTOMLEFT", cx, -VOL_H - 1)
  win.ttag:Show()
  if best ~= win.hover then
    win.hover = best
    Legend(best)
  end
end

local function OnUpdate()
  if win.drag then
    local cx = GetCursorPosition() / math.max(0.01, num(win.plot:GetEffectiveScale()))
    local w = PlotGeom()
    if w > 0 and math.abs(cx - win.drag.lastX) >= 1 then
      local dt = (cx - win.drag.x) / w * (win.drag.t1 - win.drag.t0)
      win.view.t0, win.view.t1 = win.drag.t0 - dt, win.drag.t1 - dt
      Clamp(win.view)
      win.drag.lastX = cx
      Draw()
    end
  end
  Hover()
end

local function StatBox(parent, label)
  local b = Panel(parent)
  b.label = Font(b, "GameFontNormal")
  b.label:SetPoint("TOPLEFT", 10, -8)
  b.label:SetText(label)
  b.value = Font(b, "GameFontHighlight")
  b.value:SetPoint("BOTTOMLEFT", 10, 9)
  return b
end

-- Default spot: right of the auction house (and of the post window when it is open).
local function Place()
  win:ClearAllPoints()
  local s = Settings()
  if s.pos then
    win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", s.pos[1], s.pos[2])
    return
  end
  local post = _G.AuctionXPost
  local ah = AuctionHouseFrame
  local anchor = (post and post.IsShown and post:IsShown() and post) or (ah and ah.IsShown and ah:IsShown() and ah)
  if anchor then
    win:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 6, 0)
  else
    win:SetPoint("CENTER")
  end
end

local function Create()
  win = CreateFrame("Frame", "AuctionXCandles", UIParent, "BackdropTemplate")
  AX.candleWin = win
  local s = Settings()
  win:SetSize(s.size and s.size[1] or 900, s.size and s.size[2] or 540)
  win:SetFrameStrata("HIGH")
  win:SetToplevel(true)
  win:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 26,
    insets = { left = 8, right = 8, top = 8, bottom = 8 },
  })
  win:SetBackdropColor(0.55, 0.55, 0.55, 0.97)
  win:SetMovable(true)
  win:SetResizable(true)
  if win.SetResizeBounds then
    win:SetResizeBounds(720, 440, 1700, 1100)
  elseif win.SetMinResize then
    win:SetMinResize(720, 440)
  end
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", function()
    win:StopMovingOrSizing()
    Settings().pos = { num(win:GetLeft()), num(win:GetTop()) }
  end)
  win:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "AuctionXCandles")
  CreateFrame("Button", nil, win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -3, -3)

  -- title bar
  local tbar = win:CreateTexture(nil, "ARTWORK")
  tbar:SetColorTexture(0, 0, 0, 0.45)
  tbar:SetPoint("TOPLEFT", 9, -9)
  tbar:SetPoint("TOPRIGHT", -9, -9)
  tbar:SetHeight(22)
  local title = Font(win, "GameFontNormal")
  title:SetPoint("TOP", 0, -14)
  title:SetText("AuctionX Price Chart")

  -- resize grip, bottom right
  local grip = CreateFrame("Button", nil, win)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -6, 6)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    win:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    win:StopMovingOrSizing()
    Settings().size = { num(win:GetWidth()), num(win:GetHeight()) }
    Settings().pos = { num(win:GetLeft()), num(win:GetTop()) }
    Draw()
  end)
  win:SetScript("OnSizeChanged", function()
    if win.id and win:IsShown() then
      Draw()
    end
  end)

  -- right column: market depth
  local depth = Panel(win)
  depth:SetPoint("TOPRIGHT", -14, -40)
  depth:SetPoint("BOTTOMRIGHT", -14, 14)
  depth:SetWidth(DEPTH_W)
  depth.title = Font(depth, "GameFontNormal")
  depth.title:SetPoint("TOPLEFT", 12, -12)
  depth.title:SetText("Market Depth")
  depth.count = Font(depth, "GameFontDisableSmall")
  depth.count:SetPoint("TOPRIGHT", -12, -13)
  for _, h in ipairs({ { "Price", "TOPLEFT", 12 }, { "Qty", "TOPRIGHT", -78 }, { "Total", "TOPRIGHT", -12 } }) do
    local fs = Font(depth, "GameFontDisableSmall")
    fs:SetPoint(h[2], h[3], -32)
    fs:SetText(h[1])
  end
  depth.rows = {}
  depth.wall = Font(depth, "GameFontHighlightSmall")
  depth.wall:SetPoint("LEFT", 12, 0)
  depth.wall:SetPoint("RIGHT", -12, 0)
  depth.wall:SetJustifyH("LEFT")
  depth.note = Font(depth, "GameFontDisableSmall")
  depth.note:SetPoint("BOTTOMLEFT", 12, 12)
  depth.note:SetPoint("BOTTOMRIGHT", -12, 12)
  depth.note:SetJustifyH("LEFT")
  win.depth = depth

  -- header: icon, name, price and change
  local iconBg = CreateFrame("Frame", nil, win, "BackdropTemplate")
  iconBg:SetSize(42, 42)
  iconBg:SetPoint("TOPLEFT", 18, -40)
  iconBg:SetBackdrop({ edgeFile = TIP_EDGE, edgeSize = 10 })
  iconBg:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  win.icon = iconBg:CreateTexture(nil, "ARTWORK")
  win.icon:SetPoint("TOPLEFT", 3, -3)
  win.icon:SetPoint("BOTTOMRIGHT", -3, 3)
  win.iconBg = iconBg
  win.name = Font(win, "GameFontNormalLarge")
  win.name:SetPoint("TOPLEFT", iconBg, "TOPRIGHT", 10, -1)
  win.price = Font(win, "GameFontHighlightLarge")
  win.price:SetPoint("BOTTOMLEFT", iconBg, "BOTTOMRIGHT", 10, 1)
  win.sub = Font(win, "GameFontDisableSmall")
  win.sub:SetPoint("TOPLEFT", iconBg, "BOTTOMLEFT", 0, -6)

  -- chart panel
  local panel = Panel(win)
  panel:SetPoint("TOPLEFT", 14, -104)
  panel:SetPoint("BOTTOMRIGHT", depth, "BOTTOMLEFT", -10, STATS_H + 10)
  win.panel = panel

  -- toolbar: range | style | indicators
  local ranges = {}
  for i, r in ipairs(AX.CANDLE_RANGES) do
    ranges[i] = { r[1], i }
  end
  win.rangeDD = Dropdown(panel, 112, ranges, function(i)
    Settings().range = i
    ResetView()
    Draw()
  end)
  win.rangeDD:SetPoint("TOPLEFT", 10, -9)
  local styles = {}
  for i, st in ipairs(STYLES) do
    styles[i] = { st, st }
  end
  win.styleDD = Dropdown(panel, 104, styles, function(st)
    Settings().style = st
    Draw()
  end)
  win.styleDD:SetPoint("LEFT", win.rangeDD, "RIGHT", 10, 0)
  win.maChk = Check(panel, "MA 7/25", function(on)
    Settings().ma = on
    Draw()
  end)
  win.maChk:SetPoint("LEFT", win.styleDD, "RIGHT", 12, 0)
  win.tsmChk = Check(panel, "TSM market", function(on)
    Settings().tsm = on
    Draw()
  end)
  win.tsmChk:SetPoint("LEFT", win.maChk.label, "RIGHT", 12, 0)

  win.legend = Font(panel, "GameFontHighlightSmall")
  win.legend:SetPoint("TOPLEFT", 14, -38)
  win.legend:SetPoint("RIGHT", panel, "RIGHT", -AXIS_W, 0)
  win.legend:SetJustifyH("LEFT")

  -- plot, volume strip
  local plot = CreateFrame("Frame", nil, panel)
  plot:SetPoint("TOPLEFT", 12, -56)
  plot:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -AXIS_W, VOL_H + 34)
  if plot.SetClipsChildren then
    plot:SetClipsChildren(true)
  end
  plot:EnableMouse(true)
  plot:EnableMouseWheel(true)
  win.plot = plot
  local vol = CreateFrame("Frame", nil, panel)
  vol:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -3)
  vol:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -3)
  vol:SetHeight(VOL_H - 3)
  if vol.SetClipsChildren then
    vol:SetClipsChildren(true)
  end
  local volLine = panel:CreateTexture(nil, "ARTWORK")
  volLine:SetColorTexture(1, 1, 1, 0.12)
  volLine:SetPoint("TOPLEFT", vol, "TOPLEFT")
  volLine:SetPoint("TOPRIGHT", vol, "TOPRIGHT")
  volLine:SetHeight(1)
  win.vol = vol

  win.nowBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  win.nowBtn:SetSize(96, 20)
  win.nowBtn:SetText("Back to now")
  win.nowBtn:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", -4, 4)
  win.nowBtn:SetFrameLevel(plot:GetFrameLevel() + 10)
  win.nowBtn:SetScript("OnClick", function()
    ResetView()
    Draw()
  end)

  win.grid = Pool(plot, "tex", "BACKGROUND")
  win.area = Pool(plot, "tex", "BORDER")
  win.bodies = Pool(plot, "tex", "ARTWORK")
  win.lines = Pool(plot, "line", "OVERLAY")
  win.vols = Pool(vol, "tex", "ARTWORK")
  win.ylabels = Pool(panel, "text")
  win.xlabels = Pool(panel, "text")

  win.last = Tag(panel, { 0.25, 0.8, 0.32 }, { 0, 0, 0 })
  win.last:SetFrameLevel(plot:GetFrameLevel() + 6)

  win.empty = Font(plot, "GameFontDisable")
  win.empty:SetPoint("CENTER")
  win.empty:SetWidth(380)

  -- crosshair
  local over = CreateFrame("Frame", nil, panel)
  over:SetAllPoints(panel)
  over:SetFrameLevel(plot:GetFrameLevel() + 8)
  win.vline = over:CreateTexture(nil, "OVERLAY")
  win.vline:SetColorTexture(1, 1, 1, 0.35)
  win.vline:SetWidth(1)
  win.hline = over:CreateTexture(nil, "OVERLAY")
  win.hline:SetColorTexture(1, 1, 1, 0.35)
  win.hline:SetHeight(1)
  win.ptag = Tag(over, { 0.16, 0.16, 0.18 }, { 1, 1, 1 })
  win.ttag = Tag(over, { 0.16, 0.16, 0.18 }, { 1, 1, 1 })
  win.ttag:SetWidth(104)
  HideCross()

  win.hint = Font(panel, "GameFontDisableSmall")
  win.hint:SetPoint("BOTTOMLEFT", 14, 8)
  win.hint:SetText("Scroll to zoom  ·  drag to move  ·  double-click to reset")
  win.slotText = Font(panel, "GameFontDisableSmall")
  win.slotText:SetPoint("BOTTOMRIGHT", -12, 8)

  -- stat boxes under the chart
  win.stats = {}
  for i, label in ipairs({ "High", "Low", "Listed Now", "Sold / Day" }) do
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
    if openMenu then
      openMenu:Hide()
      openMenu = nil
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
  win:SetScript("OnUpdate", OnUpdate)
  win:SetScript("OnHide", function()
    win.drag = nil
    if openMenu then
      openMenu:Hide()
      openMenu = nil
    end
  end)
  Place()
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
  local fit = math.max(1, math.floor((h - 110) / 20))
  local wall = AX.PriceWall(tiers)
  local run = 0
  local shown = math.min(#tiers, fit)
  for i = 1, math.max(#d.rows, shown) do
    local r = d.rows[i]
    if not r then
      r = CreateFrame("Frame", nil, d)
      r:SetHeight(19)
      r:SetPoint("TOPLEFT", 6, -48 - (i - 1) * 20)
      r:SetPoint("TOPRIGHT", -6, -48 - (i - 1) * 20)
      r.bg = r:CreateTexture(nil, "BACKGROUND")
      r.bg:SetAllPoints()
      r.bar = r:CreateTexture(nil, "BORDER")
      r.bar:SetPoint("TOPLEFT")
      r.bar:SetPoint("BOTTOMLEFT")
      r.p = Font(r)
      r.p:SetPoint("LEFT", 6, 0)
      r.q = Font(r)
      r.q:SetPoint("RIGHT", -72, 0)
      r.t = Font(r)
      r.t:SetPoint("RIGHT", -6, 0)
      d.rows[i] = r
    end
    local t = i <= shown and tiers[i]
    if t then
      local q = t[2] < math.huge and t[2] or nil
      run = run + (q or 0)
      r.p:SetText(Coins(t[1]))
      r.q:SetText(q and tostring(q) or "?")
      r.q:SetTextColor(1, i == wall and 0.82 or 1, i == wall and 0 or 1)
      r.t:SetText(q and tostring(run) or "")
      r.bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0)
      local share = total > 0 and q and q / total or 0
      r.bar:SetColorTexture(0.75, 0.15, 0.15, i == wall and 0.55 or 0.35)
      r.bar:SetWidth(math.max(1, share * (DEPTH_W - 12)))
      r:Show()
    else
      r:Hide()
    end
  end
  d.wall:ClearAllPoints()
  d.wall:SetPoint("TOPLEFT", 12, -56 - shown * 20)
  d.wall:SetPoint("RIGHT", -12, 0)
  if wall then
    d.wall:SetText(("|cffffd100Wall:|r %d at %s"):format(tiers[wall][2], Coins(tiers[wall][1])))
  else
    d.wall:SetText(#tiers > 0 and "|cff999999No big wall right now.|r" or "")
  end
  if #tiers == 0 then
    d.note:SetText("Not listed in the last scan.")
  elseif src == "TSM" then
    d.note:SetText("From TSM (no fresh AuctionX scan).")
  else
    d.note:SetText("Scanned " .. AX.Ago(seen) .. (#tiers > shown and ("  ·  " .. (#tiers - shown) .. " more tiers") or ""))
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
  Reset(win.area)
  Reset(win.bodies)
  Reset(win.lines)
  Reset(win.vols)
  Reset(win.ylabels)
  Reset(win.xlabels)
  HideCross()
  LayoutStats()

  local atNow = math.abs(v.t1 - now) < 120
  if atNow and math.abs(span - AX.CANDLE_RANGES[s.range][2]) < 60 then
    win.rangeDD:Set(s.range)
  else
    win.rangeDD:Set(nil)
  end
  win.styleDD:Set(s.style)
  win.maChk:SetChecked(s.ma)
  win.tsmChk:SetChecked(s.tsm)
  win.nowBtn:SetShown(v.t1 < now - span * 0.05)

  -- points from a little before the view (so the averages have history) to now
  local slot = AX.CandleSlot(span, w)
  win.slot = slot
  local from = v.t0 - (MA_N[2] + 1) * slot
  local older = AX.ChartSeries(id, 366 * DAY, now)
  local pts = {}
  for _, p in ipairs(older) do
    if p[1] >= from then
      pts[#pts + 1] = p
    else -- the last point before the window seeds the first open
      pts[1] = { from, p[2], p[3], p[4] }
    end
  end
  local candles = AX.Candles(pts, slot, tz, math.min(now, v.t1))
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
  local name, quality = AX.ItemName(id), nil
  if C_Item and C_Item.GetItemQualityByID then
    quality = C_Item.GetItemQualityByID(id)
  elseif GetItemInfo then
    local _, _, q = GetItemInfo(id)
    quality = q
  end
  local qc = type(quality) == "number" and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[quality]
  win.name:SetText(name)
  if qc then
    win.name:SetTextColor(qc.r, qc.g, qc.b)
    win.iconBg:SetBackdropBorderColor(qc.r, qc.g, qc.b, 1)
  else
    win.name:SetTextColor(1, 1, 1)
  end
  local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (GetItemIcon and GetItemIcon(id))
  win.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  local tiers = AX.Current(id)
  local lowNow = tiers[1] and tiers[1][1]
  local st = AX.CandleStats(candles, v.t0, v.t1)
  win.price:SetText((lowNow and Coins(lowNow) or "|cff777777not listed|r") .. "   " .. Pct(st.change))
  local latest = older[#older]
  win.sub:SetText(
    ("%s  ·  %d scan%s in view%s"):format(
      atNow and ("past " .. SpanName(span)) or (date("%b %d %H:%M", v.t0) .. " - " .. date("%b %d %H:%M", v.t1)),
      st.n,
      st.n == 1 and "" or "s",
      latest and ("  ·  scanned " .. AX.Ago(latest[1])) or ""
    )
  )
  win.slotText:SetText(
    (slot >= DAY and (slot / DAY .. "-day") or slot >= 3600 and (slot / 3600 .. "-hour") or (slot / 60 .. "-minute")) .. " candles"
  )

  -- stats
  win.stats[1].value:SetText(Coins(st.high))
  win.stats[2].value:SetText(Coins(st.low))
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
      #older == 0 and "No AuctionX scans of this item yet.\nSearch it on the auction house or run /ax scan."
        or "No scans in this range.\nScroll out or pick a longer range."
    )
    win.last:Hide()
    Legend(nil)
    return
  end
  win.empty:SetText(#older == 1 and "|cff888888One scan so far: candles fill in as more scans come in.|r" or "")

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
  local pad = math.max(1, (hi - lo) * 0.12, hi * 0.03)
  lo, hi = math.max(0, lo - pad), hi + pad
  win.lo, win.hi = lo, hi
  local function Y(p)
    return (p - lo) / math.max(1, hi - lo) * h
  end
  local function X(t)
    return (t - v.t0) / span * w
  end
  win.X = X

  local lc = vis[#vis]
  local ly = Y(lc.c)

  -- grid + price axis (labels too close to the last price tag are left out)
  local GRID = { 1, 1, 1, 0.07 }
  for k = 0, 4 do
    local y = h * (k + 0.5) / 5
    Rect(win.grid, 0, y, w, 1, GRID)
    if math.abs(y - ly) > 14 then
      local l = Take(win.ylabels)
      l:ClearAllPoints()
      l:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 8, y)
      l:SetText(Coins(lo + (hi - lo) * (k + 0.5) / 5))
    end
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
    l:SetPoint("TOP", win.plot, "BOTTOMLEFT", x, -VOL_H - 3)
    local d = date("*t", t)
    l:SetText(date((tick >= DAY or (d.hour == 0 and d.min == 0)) and "%a %d" or "%H:%M", t))
    t = t + tick
  end

  -- candles / line / area and volume
  local cw = slot / span * w
  local bw = math.max(1, math.floor(cw * 0.72))
  if bw > 2 and bw % 2 == 0 then
    bw = bw - 1 -- odd widths keep the wick centred
  end
  local qmax = 1
  for _, c in ipairs(vis) do
    if c.n > 0 then
      qmax = math.max(qmax, c.q or 0)
    end
  end
  local vh = num(win.vol:GetHeight())
  local px, py
  for _, c in ipairs(vis) do
    local cx = math.floor(X(c.t + slot / 2)) + 0.5
    local col = c.n == 0 and FLATC or c.c >= c.o and UP or DOWN
    if s.style == "Candles" then
      if c.h > c.l then
        Rect(win.bodies, cx - 0.5, Y(c.l), 1, Y(c.h) - Y(c.l), col)
      end
      local yo, yc = Y(c.o), Y(c.c)
      Rect(win.bodies, cx - bw / 2, math.min(yo, yc), bw, math.max(1, math.abs(yo - yc)), col)
    else
      local y = Y(c.c)
      if s.style == "Area" then
        Rect(win.area, cx - cw / 2, 0, cw + 0.5, y, { LINE[1], LINE[2], LINE[3], 0.13 })
      end
      if px then
        Seg(win.lines, px, py, cx, y, LINE, 2)
      end
      px, py = cx, y
    end
    if c.n > 0 then
      Rect(win.vols, cx - bw / 2, 0, bw, (c.q or 0) / qmax * vh, { col[1], col[2], col[3], 0.5 })
    end
  end
  if s.style ~= "Candles" and #vis == 1 then
    Seg(win.lines, 0, py, w, py, LINE, 2)
  end
  for k, ma in ipairs(mas) do
    local mx, my
    for i = first, lastIdx do
      if ma[i] then
        local x, y = X(candles[i].t + slot / 2), Y(ma[i])
        if mx then
          Seg(win.lines, mx, my, x, y, MA_C[k], 1.3)
        end
        mx, my = x, y
      end
    end
  end
  if tsm then
    local y = Y(tsm)
    for x = 0, w, 10 do -- dashed
      Rect(win.grid, x, y, 6, 1, C_TSM)
    end
  end

  -- last price: a line across and a tag on the axis
  if ly >= 0 and ly <= h then
    local up = lc.n == 0 or lc.c >= lc.o
    local tc = up and { 0.25, 0.8, 0.32 } or { 0.85, 0.25, 0.25 }
    win.last:SetBackdropColor(tc[1], tc[2], tc[3], 1)
    win.last:SetBackdropBorderColor(tc[1] * 0.7, tc[2] * 0.7, tc[3] * 0.7, 1)
    win.last.text:SetText(Coins(lc.c))
    win.last:ClearAllPoints()
    win.last:SetPoint("LEFT", win.plot, "BOTTOMRIGHT", 3, ly)
    win.last:Show()
    Rect(win.grid, 0, ly, w, 1, { tc[1], tc[2], tc[3], 0.6 })
  else
    win.last:Hide()
  end
  Legend(lc)
end

-- Open the chart window on an item (or switch it to another item).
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
-- /ax candles reset puts the window back beside the auction house.
function AX.CandlesCommand(id, arg)
  if arg == "reset" then
    local s = Settings()
    s.pos, s.size = nil, nil
    if win then
      win:SetSize(900, 540)
      Place()
    end
    AX.Print("chart window position reset.")
    return
  end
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
