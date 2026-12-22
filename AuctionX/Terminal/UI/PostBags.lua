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
local SELL_W = 150 -- the Sell and Undercut buttons at the right of each row (3.20.28)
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
      AX.Post.ticked[e.key] = not AX.Post.ticked[e.key] or nil
      T:Refresh()
    end
  end
  r.check:SetScript("OnClick", toggle)
  -- AuctionX 3.20.28 (the user's ask): Sell posts the row at the lowest listing, Undercut
  -- 1c under it, for the page's duration; one click = one post (AX.PostCustom: the whole
  -- item where the API allows, else one stack per click). They replaced Custom sell.
  r.cut = W.Button(r, "Undercut", 74, 22)
  r.cut:SetPoint("RIGHT", r, "RIGHT", -6, 0)
  r.cut:SetScript("OnClick", function() T:SellRow(r.entry, true) end)
  r.sell = W.Button(r, "Sell", 60, 22)
  r.sell:SetPoint("RIGHT", r.cut, "LEFT", -4, 0)
  r.sell:SetScript("OnClick", function() T:SellRow(r.entry, false) end)
  for _, b in ipairs({ r.sell, r.cut }) do
    b:HookScript("OnEnter", function(btn)
      local e = r.entry
      if not (e and e.unit) then return end
      GameTooltip:SetOwner(btn, "ANCHOR_TOP")
      GameTooltip:AddLine(("%s at %s each"):format(btn == r.cut and "Undercut" or "Sell", FI.Coins(T.RowPrice(e, btn == r.cut))))
      GameTooltip:Show()
    end)
    b:HookScript("OnLeave", GameTooltip_Hide)
  end
  r:SetScript("OnClick", toggle)
  r:SetScript("OnEnter", function(self)
    if not self.entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    if self.entry.link then GameTooltip:SetHyperlink(self.entry.link) else GameTooltip:SetItemByID(self.entry.id) end
    local bait, usual = T.Bait(self.entry)
    if bait then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(("Possible bait: the lowest listing is well under its usual price (%s) and the market just dropped there."):format(FI.Money(usual)), 1, 0.6, 0.2, true)
      GameTooltip:AddLine("That drop can be one seller's cheap listing, there to get you to sell yours low. \"All\" leaves it unticked.", 0.8, 0.8, 0.8, true)
    end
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
  -- a possible bait price (FI.Sell.Bait): flagged, hover for why
  if row.bait then r.name:SetText("|cffff9933(bait?)|r " .. row.name) end
  r.check:SetChecked(AX.Post.ticked[e.key] and true or false)
  r.check:SetEnabled(e.unit ~= nil)
  r.sell:SetEnabled(e.unit ~= nil and FI.ahOpen and true or false)
  r.cut:SetEnabled(e.unit ~= nil and FI.ahOpen and true or false)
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

-- a possible bait price (FI.Sell.Bait); suffixed gear against its own suffix's usual price
function T.Bait(e)
  if not e.suffix then return FI.Sell.Bait(e.id, e.unit) end
  return e.unit and e.usual and e.unit < e.usual * FI.Sell.BAIT_RATIO or false, e.usual
end

-- a row's Sell / Undercut price: the lowest listing, or 1c under it
function T.RowPrice(e, undercut)
  if not (e and e.unit) then return nil end
  return undercut and math.max(1, e.unit - 1) or e.unit
end

-- post all of a row (one click = one post) at the lowest listing, or 1c under it
function T:SellRow(e, undercut)
  local unit = T.RowPrice(e, undercut)
  if not unit then return end
  return AX.PostCustom(e.key, e.count, unit, AX.Post.Duration())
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
    -- (rows flagged as a possible bait price stay unticked: tick them yourself)
    for _, e in ipairs(AX.Post.items) do
      if e.unit and not T.Bait(e) then AX.Post.ticked[e.key] = true end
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

  AX.Post.onChange = function()
    if f:IsVisible() then T:Refresh() end
  end
  f:SetScript("OnShow", function()
    AX.Post.watching = true
    AX.Post.Rebuild()
  end)
  f:HookScript("OnHide", function() AX.Post.watching = false end)
  self.rows = {}
  return f
end

-- the damaged items left out of the list, by name ("" for none)
function T.DamagedText(damaged)
  local names = {}
  for id in pairs(damaged) do names[#names + 1] = AX.ItemName(id) end
  if #names == 0 then return "" end
  table.sort(names)
  return "|cffff6666Repair to sell:|r " .. table.concat(names, ", ")
end

function T:Refresh()
  if not self.frame then return end
  local P = AX.Post
  local rows, n, sum, deps = {}, 0, 0, 0
  local dur = P.Duration()
  for _, e in ipairs(P.items) do
    local usual = e.usual
    if not e.suffix then usual = AX.Usual and AX.Usual(e.id) end
    local row = {
      e = e, name = P.Name(e), q = e.count, each = e.unit,
      vs = (e.unit and usual and usual > 0) and (e.unit / usual - 1) or nil,
      total = e.unit and e.unit * e.count or nil,
      dep = AX.PostDeposit(e, dur),
      bait = T.Bait(e),
    }
    rows[#rows + 1] = row
    if P.ticked[e.key] and e.unit then n, sum, deps = n + 1, sum + row.total, deps + (row.dep or 0) end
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
    or nxt and (P.ClickOnly() and ("Post %s (%d left)"):format(P.Name(nxt), left) or ("Post all (%d)"):format(left)) or "Post")
  self.msg:SetText(P.msg and P.msg ~= "" and P.msg or T.DamagedText(P.damaged))
end
