-- AuctionX: the Post from bags page. Everything in your bags that can go on the
-- auction house, priced at the lowest listing up now (Post.lua, AX.Post). Tick items,
-- pick a duration and click Post: each click (or mouse wheel notch over Post, or the
-- "Post next" key) posts the next whole item; Post all where the game posts from a timer.
local AX = select(2, ...)
local FI = AX.Terminal
---@class AXT.PostTab
local T = { sort = { sort = "total", dir = -1 } }
FI.PostTab = T
local W = FI.Widgets
local C = FI.colors

local ROW_H = 28
local SELL_W = 84 -- the Custom sell button at the right of each row
local NAME_RIGHT = -570 - SELL_W
local COLS = {
  { key = "q", label = "Qty", r = -500 - SELL_W, dir = -1 },
  { key = "each", label = "Lowest listing", r = -370 - SELL_W, dir = -1 },
  { key = "vs", label = "vs usual", r = -270 - SELL_W, dir = -1 },
  { key = "dep", label = "Deposit", r = -150 - SELL_W, dir = -1 },
  { key = "total", label = "Total", r = -16 - SELL_W, dir = -1 },
}
local MONEY = { each = W.MoneyColumn(), dep = W.MoneyColumn(), total = W.MoneyColumn() }

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r.bg = W.RowBg(r)
  local rule = W.Tex(r, C.border, 0.6, "BORDER")
  rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetHeight(1)
  r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
  r.check:SetSize(22, 22)
  r.check:SetPoint("LEFT", 8, 0)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20)
  r.icon:SetPoint("LEFT", 36, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.cells = {}
  for _, c in ipairs(COLS) do
    if MONEY[c.key] then
      r.cells[c.key] = W.MoneyCell(r, c.r, MONEY[c.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", c.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[c.key] = fs
    end
  end
  local function toggle()
    local e = r.entry
    if e and e.unit then
      AX.Post.ticked[e.id] = not AX.Post.ticked[e.id] or nil
      T:Refresh()
    end
  end
  r.check:SetScript("OnClick", toggle)
  r.sell = W.Button(r, "Custom sell", SELL_W - 8, 22)
  r.sell:SetPoint("RIGHT", r, "RIGHT", -6, 0)
  r.sell:SetScript("OnClick", function()
    if r.entry then T:OpenCustom(r.entry) end
  end)
  r:SetScript("OnClick", toggle)
  r:SetScript("OnEnter", function(self)
    if not self.entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(self.entry.id)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

local function updateRow(r, i)
  local row = T.rows[i]
  local e = row.e
  r.entry = e
  if r.bg.SetStripe then r.bg:SetStripe(i) end
  r.icon:SetTexture(FI:ItemIcon(e.id) or 134400)
  r.name:SetText(row.name)
  r.name:SetTextColor(FI:ItemQualityColor(e.id))
  r.check:SetChecked(AX.Post.ticked[e.id] and true or false)
  r.check:SetEnabled(e.unit ~= nil)
  r.cells.q:SetText(FI.Number(e.count))
  r.cells.each:SetMoney(row.each)
  setColor(r.cells.each, row.each and C.text or C.muted)
  if row.vs then
    r.cells.vs:SetText(FI.ColoredPercent(row.vs))
  else
    r.cells.vs:SetText("-")
  end
  r.cells.dep:SetMoney(row.dep)
  setColor(r.cells.dep, row.dep and C.text or C.muted)
  r.cells.total:SetMoney(row.total)
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  self.frame = f

  self.summary = W.Text(f, 13, C.text)
  self.summary:SetPoint("TOPLEFT", 18, -20)
  self.summary:SetPoint("RIGHT", -420, 0)

  -- durations, right; All / None beside them
  self.durs = {}
  local prev
  for i = 3, 1, -1 do
    local b = W.Button(f, AX.Post.DurationLabel(i), 56, 24, "pill")
    if prev then b:SetPoint("RIGHT", prev, "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -16, -14) end
    b:SetScript("OnClick", function() AX.Post.Duration(i); T:Refresh() end)
    self.durs[i], prev = b, b
  end
  local none = W.Button(f, "None", 60, 24)
  none:SetPoint("RIGHT", prev, "LEFT", -16, 0)
  none:SetScript("OnClick", function() wipe(AX.Post.ticked); T:Refresh() end)
  local all = W.Button(f, "All", 60, 24)
  all:SetPoint("RIGHT", none, "LEFT", -4, 0)
  all:SetScript("OnClick", function()
    for _, e in ipairs(AX.Post.items) do
      if e.unit then AX.Post.ticked[e.id] = true end
    end
    T:Refresh()
  end)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -50)
  tbl:SetPoint("BOTTOMRIGHT", -16, 60)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "In your bags", x = 68, dir = 1 } }
  for _, c in ipairs(COLS) do cols[#cols + 1] = c end
  self.headers = W.SortHeaders(head, cols, self.sort, function() T:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", 1, -31)
  holder:SetPoint("BOTTOMRIGHT", -1, 1)
  self.list = W.List(holder, 20, ROW_H, makeRow, updateRow)
  self.list:SetAllPoints(holder)
  holder:SetScript("OnSizeChanged", function() T.list:SetCount(#(T.rows or {})) end)
  self.empty = W.Text(tbl, 12, C.soft)
  self.empty:SetPoint("TOPLEFT", 24, -50)
  self.empty:SetPoint("RIGHT", -24, 0)
  self.empty:SetWordWrap(true)

  self.msg = W.Text(f, 12, C.soft)
  self.msg:SetPoint("BOTTOMLEFT", 18, 24)
  self.msg:SetPoint("RIGHT", -270, 0)
  self.msg:SetWordWrap(true)

  self.post = W.Button(f, "Post", 240, 32, "gold")
  self.post:SetPoint("BOTTOMRIGHT", -16, 16)
  self.post:SetScript("OnClick", function() AX.PostClick() end)
  -- each wheel notch over the button posts the next item (a wheel turn counts as a click)
  self.post:EnableMouseWheel(true)
  self.post:SetScript("OnMouseWheel", function() AX.PostNext() end)
  self.post:HookScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:AddLine("Post")
    GameTooltip:AddLine("Posts ticked items at the lowest price listed now, for the chosen duration. Each click posts a whole item: every unit of a stackable good, or every copy of gear that doesn't stack, in one go. Only items split over several partial stacks take one click per stack.", 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("Clicks never wait for the last post to land. The mouse wheel over this button and the AuctionX \"Post next\" key binding work as clicks too.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  self.post:HookScript("OnLeave", GameTooltip_Hide)

  self:BuildCustom(f)

  AX.Post.onChange = function()
    if f:IsVisible() then T:Refresh() end
  end
  f:SetScript("OnShow", function() AX.Post.Rebuild() end)
  self.rows = {}
  return f
end

function T:Refresh()
  if not self.frame then return end
  local P = AX.Post
  local rows, n, sum, deps = {}, 0, 0, 0
  local dur = P.Duration()
  for _, e in ipairs(P.items) do
    local usual = AX.Usual and AX.Usual(e.id)
    local row = {
      e = e, name = AX.ItemName(e.id), q = e.count, each = e.unit,
      vs = (e.unit and usual and usual > 0) and (e.unit / usual - 1) or nil,
      total = e.unit and e.unit * e.count or nil,
      dep = AX.PostDeposit(e, dur),
    }
    rows[#rows + 1] = row
    if P.ticked[e.id] and e.unit then n, sum, deps = n + 1, sum + row.total, deps + (row.dep or 0) end
  end
  W.SortRows(rows, self.sort.sort, self.sort.dir)
  self.rows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  self.headers:Update()
  self.list:SetCount(#rows)
  self.empty:SetShown(#rows == 0)
  self.empty:SetText(FI.ahOpen and "Nothing in your bags can go on the auction house."
    or "Open the auction house to post. Your bags show here once it's open.")
  local gold = GetMoney()
  self.summary:SetText(("%d ticked, about %s at the lowest listings, deposits %s%s"):format(n, FI.Coins(sum), FI.Coins(deps),
    deps > gold and (" |cffff6666(you have %s)|r"):format(FI.Coins(gold)) or ""))
  for i, b in pairs(self.durs) do b:SetSelected(i == dur) end
  local nxt = P.Next()
  local left = P.Left()
  self.post:SetLabel(P.batch and "Stop" or P.Confirming() and "Confirm post"
    or nxt and (P.ClickOnly() and ("Post %s (%d left)"):format(AX.ItemName(nxt.id), left) or ("Post all (%d)"):format(left)) or "Post")
  self.msg:SetText(P.msg or "")
  self:CustomUpdate()
end

-- Custom sell: one item, your own quantity, price each and duration, with the deposit
-- and total, then Post (AX.PostCustom). Commodities and non-stacking items go up in one
-- post; items in several partial stacks one stack per click, the window counting down.
local function money(c)
  c = math.floor(c or 0)
  local g, sv, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local t = {}
  if g > 0 then t[#t + 1] = g .. "g" end
  if sv > 0 then t[#t + 1] = sv .. "s" end
  if cp > 0 or #t == 0 then t[#t + 1] = cp .. "c" end
  return table.concat(t, " ")
end

function T:BuildCustom(parent)
  local box = W.Box(parent, C.panel, C.gold)
  box:SetSize(360, 250)
  box:SetPoint("CENTER")
  box:SetFrameLevel(parent:GetFrameLevel() + 40)
  box:EnableMouse(true)
  box:Hide()
  self.custom = box

  box.icon = box:CreateTexture(nil, "ARTWORK")
  box.icon:SetSize(24, 24)
  box.icon:SetPoint("TOPLEFT", 14, -14)
  box.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  box.title = W.Text(box, 14, C.text)
  box.title:SetPoint("LEFT", box.icon, "RIGHT", 8, 0)
  box.title:SetPoint("RIGHT", box, "RIGHT", -14, 0)

  local function label(text, y)
    local fs = W.Text(box, 12, C.soft)
    fs:SetText(text)
    fs:SetPoint("TOPLEFT", 16, y - 6)
    return fs
  end
  label("Quantity", -52)
  box.qty = W.EditBox(box, 70, "Qty", true)
  box.qty:SetPoint("TOPLEFT", 120, -52)
  box.have = W.Text(box, 11, C.muted)
  box.have:SetPoint("LEFT", box.qty, "RIGHT", 8, 0)
  local maxB = W.Button(box, "Max", 44, 20)
  maxB:SetPoint("TOPRIGHT", -14, -55)
  maxB:SetScript("OnClick", function()
    if box.e then box.qty:SetText(tostring(box.e.count)); T:CustomUpdate() end
  end)

  label("Price each", -86)
  box.price = W.EditBox(box, 120, "e.g. 1g20s", true)
  box.price:SetPoint("TOPLEFT", 120, -86)
  local lowB = W.Button(box, "Lowest", 60, 20)
  lowB:SetPoint("TOPRIGHT", -14, -89)
  lowB:SetScript("OnClick", function()
    if box.e and box.e.unit then box.price:SetText(money(box.e.unit)); T:CustomUpdate() end
  end)

  label("Duration", -120)
  box.durs = {}
  local prev
  for i = 1, 3 do
    local b = W.Button(box, AX.Post.DurationLabel(i), 56, 22, "pill")
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 120, -120) end
    b:SetScript("OnClick", function() box.dur = i; T:CustomUpdate() end)
    box.durs[i], prev = b, b
  end

  box.info = W.Text(box, 12, C.text)
  box.info:SetPoint("TOPLEFT", 16, -156)
  box.info:SetPoint("RIGHT", -14, 0)
  box.info:SetJustifyH("LEFT")
  box.info:SetWordWrap(true)

  box.post = W.Button(box, "Post", 150, 28, "gold")
  box.post:SetPoint("BOTTOMLEFT", 14, 14)
  box.post:SetScript("OnClick", function() T:CustomPost() end)
  local cancel = W.Button(box, "Close", 90, 28, "pill")
  cancel:SetPoint("BOTTOMRIGHT", -14, 14)
  cancel:SetScript("OnClick", function() box:Hide() end)

  for _, e in ipairs({ box.qty, box.price }) do
    e:HookScript("OnTextChanged", function() T:CustomUpdate() end)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  end
  parent:HookScript("OnHide", function() box:Hide() end)
end

function T:OpenCustom(e)
  local box = self.custom
  box.e, box.left, box.dur = e, nil, AX.Post.Duration()
  box.icon:SetTexture(FI:ItemIcon(e.id) or 134400)
  box.title:SetText(AX.ItemName(e.id))
  box.title:SetTextColor(FI:ItemQualityColor(e.id))
  box.qty:SetText(tostring(e.count))
  box.price:SetText(e.unit and money(e.unit) or "")
  box:Show()
  self:CustomUpdate()
end

-- what the window would post now: qty, unit price (nil if unreadable)
local function customValues(box)
  local q = tonumber(box.qty:GetText() or "")
  local unit = FI.ParseMoney(box.price:GetText())
  return q and math.floor(q) or nil, unit
end

function T:CustomUpdate()
  local box = self.custom
  local e = box and box.e
  if not (e and box:IsShown()) then return end
  -- the bags change as posts land: follow the item's current entry
  local fresh
  for _, o in ipairs(AX.Post.items) do
    if o.id == e.id then fresh = o end
  end
  if not fresh then box:Hide(); return end
  e, box.e = fresh, fresh
  if box.left then box.left = math.min(box.left, e.count) end
  for i, b in pairs(box.durs) do b:SetSelected(i == box.dur) end
  box.have:SetText(("of %d"):format(e.count))
  local q, unit = customValues(box)
  if box.left then q = box.left end
  local lines = {}
  if not q or q < 1 or q > e.count then
    lines[1] = ("|cffff6666Quantity: 1 to %d.|r"):format(e.count)
  elseif not unit or unit < 1 then
    lines[1] = "|cffff6666Price: type it like 1g 20s 5c, 35s or 1.5 (gold).|r"
  else
    local singles = true
    for _, l in ipairs(e.locs) do
      if (l.count or 1) ~= 1 then singles = false end
    end
    local whole = e.commodity or singles -- all of it in one post
    local dep = AX.PostDeposit(e, box.dur, whole and q or math.min(q, e.locs[1] and e.locs[1].count or q))
    lines[1] = ("Total %s for %d"):format(FI.Coins(unit * q), q)
    if dep then
      lines[1] = lines[1] .. (", deposit %s%s"):format(FI.Coins(dep), whole and "" or " per stack")
    end
    local usual = AX.Usual and AX.Usual(e.id)
    if usual and usual > 0 then
      lines[2] = ("%s the usual price (%s)."):format(FI.ColoredPercent(unit / usual - 1), FI.Coins(usual))
    end
    if not whole and #e.locs > 1 then
      lines[#lines + 1] = "In several stacks: one stack per click."
    end
  end
  if box.left then lines[#lines + 1] = ("|cffffd100%d left to post.|r"):format(box.left) end
  box.info:SetText(table.concat(lines, "\n"))
  local ok = q and q >= 1 and q <= e.count and unit and unit >= 1
  box.post:SetEnabled(ok and true or false)
  box.post:SetLabel(AX.Post.Confirming() and "Confirm post" or box.left and ("Post (%d left)"):format(box.left) or "Post")
end

function T:CustomPost()
  local box = self.custom
  local e = box.e
  if not e then return end
  if AX.Post.Confirming() then
    AX.PostStep()
    return self:CustomUpdate()
  end
  local q, unit = customValues(box)
  if not (q and unit) then return end
  local want = box.left or q
  local sent = AX.PostCustom(e.id, want, unit, box.dur)
  if sent > 0 then
    local left = want - sent
    if left <= 0 or e.commodity then
      box:Hide()
    else
      box.left = left
    end
  end
  self:CustomUpdate()
end
