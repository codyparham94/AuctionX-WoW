-- AuctionX: the Gear Upgrades page (sidebar: Buy & Sell > Gear Upgrades). The best
-- auction house upgrade for every equipment slot, for your level and spec, from the last
-- full scan (the maths is in Upgrades.lua, AX.Upgrades). Left-click a slot to see its
-- other options; right-click an item to buy it (the game's price comes back, then click
-- Buy on it). AuctionX's own code.
local AX = select(2, ...)
local FI = AX.Terminal
---@class AXT.UpgradesTab
local T = {}
FI.UpgradesTab = T
local W = FI.Widgets
local C = FI.colors

local CELL_H, ICON = 50, 36
local OPT_H = 34
local RIGHT_W = 320
-- slots in the grid: two columns, top to bottom
local GRID = {
  { "head", "hands" },
  { "neck", "waist" },
  { "shoulder", "legs" },
  { "back", "feet" },
  { "chest", "rings" },
  { "wrist", "trinkets" },
  { "mainhand", "offhand" },
  { "ranged" },
}
local GREEN, ORANGE, RED, GREY = "|cff66dd55", "|cffff9933", "|cffff5544", "|cff9e998f"

local function UP() return AX.Upgrades end

local function qualityHex(q)
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
  if c and c.hex then return c.hex end
  return "|cffffffff"
end

local function pctText(e)
  if not e then return "" end
  if not e.pct then return "new" end
  local p = e.pct * 100
  if p >= 999 then return "+999%" end
  return ("+%d%%"):format(math.floor(p + 0.5))
end

local function itemName(e)
  return e.c.name or e.c.info.name or ("Item " .. e.c.id)
end

local function plannedLevel()
  local now = UnitLevel and UnitLevel("player") or 1
  return math.max(now, math.min(UP().MAX_LEVEL, T.level or now)), now
end

-- tooltip for an option or a slot's pick
local function showTip(owner, e, slotRes)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if e then
    local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, e.c.link)
    if not ok then GameTooltip:SetItemByID(e.c.id) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Upgrade", ("+%.1f points (%s)"):format(e.gain, pctText(e)), 1, 0.82, 0, 0.4, 0.87, 0.33)
    GameTooltip:AddDoubleLine("Price (last scan)", FI.Coins(e.c.price), 1, 0.82, 0, 1, 1, 1)
    if slotRes and slotRes.eqLink then
      GameTooltip:AddDoubleLine("You wear", slotRes.eqLink, 1, 0.82, 0, 1, 1, 1)
    end
    GameTooltip:AddLine("Right-click to buy. Left-click: price chart.", 0.62, 0.6, 0.56)
  elseif slotRes then
    GameTooltip:AddLine(slotRes.slot.label, 1, 0.82, 0)
    if slotRes.unused then
      GameTooltip:AddLine("Arms uses a two-hander: it goes in the Main Hand slot.", 1, 1, 1, true)
    elseif slotRes.over then
      GameTooltip:AddLine(("The cheapest upgrade is %s, over your max price."):format(FI.Coins(slotRes.over.c.price)), 1, 1, 1, true)
    elseif slotRes.nextLevel then
      GameTooltip:AddLine(("Nothing for your level; the first upgrade comes at level %d."):format(slotRes.nextLevel), 1, 1, 1, true)
    else
      GameTooltip:AddLine("No upgrade on the auction house in this scan.", 1, 1, 1, true)
    end
    if slotRes.eqLink then GameTooltip:AddDoubleLine("You wear", slotRes.eqLink, 1, 0.82, 0, 1, 1, 1) end
  end
  GameTooltip:Show()
end

local function buyEntry(e)
  if not e then return end
  UP().StartBuy(e.c)
end

local function chartEntry(e)
  if e then FI.UI:ShowItem(e.c.id) end
end

-- ---------------------------------------------------------------------------
-- Slot cells
-- ---------------------------------------------------------------------------
local function makeCell(parent, key)
  local b = CreateFrame("Button", nil, parent)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetHeight(CELL_H)
  b.key = key
  b.sel = W.Tex(b, C.raised, 0, "BACKGROUND")
  b.sel:SetAllPoints()
  b.iconBg = W.Tex(b, C.border, 1, "BORDER")
  b.iconBg:SetSize(ICON + 2, ICON + 2)
  b.iconBg:SetPoint("LEFT", 6, 0)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(ICON, ICON)
  b.icon:SetPoint("CENTER", b.iconBg, "CENTER")
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.pct = W.Text(b, 12, C.text, true, "OUTLINE")
  b.pct:SetPoint("BOTTOM", b.icon, "BOTTOM", 0, 1)
  b.name = W.Text(b, 13, C.text)
  b.name:SetPoint("TOPLEFT", b.iconBg, "TOPRIGHT", 8, -3)
  b.name:SetPoint("RIGHT", -6, 0)
  b.sub = W.Text(b, 12, C.soft)
  b.sub:SetPoint("BOTTOMLEFT", b.iconBg, "BOTTOMRIGHT", 8, 3)
  b.sub:SetPoint("RIGHT", -6, 0)
  b:SetScript("OnClick", function(self, button)
    local r = T.res and T.res.slots[self.key]
    if button == "RightButton" then return buyEntry(r and r.best) end
    if r and r.best and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
      local link = select(2, FI.GetItemInfo(r.best.c.link)) or r.best.c.link
      return ChatEdit_InsertLink(link)
    end
    T.slot = self.key
    T:DrawCells()
    T:DrawOptions()
  end)
  b:SetScript("OnEnter", function(self)
    local r = T.res and T.res.slots[self.key]
    if r then showTip(self, r.best, r) end
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  W.RowHover(b) -- after the scripts: it hooks them
  return b
end

local SLOT_NAME = {
  head = "HeadSlot", neck = "NeckSlot", shoulder = "ShoulderSlot", back = "BackSlot", chest = "ChestSlot",
  wrist = "WristSlot", hands = "HandsSlot", waist = "WaistSlot", legs = "LegsSlot", feet = "FeetSlot",
  rings = "Finger0Slot", trinkets = "Trinket0Slot", mainhand = "MainHandSlot", offhand = "SecondaryHandSlot",
  ranged = "RangedSlot",
}
-- what you wear there, or the slot's empty picture
local function equippedIcon(r)
  local tex = GetInventoryItemTexture and GetInventoryItemTexture("player", r.slot.inv[1])
  if tex then return tex end
  local _, empty = GetInventorySlotInfo(SLOT_NAME[r.slot.key] or "HeadSlot")
  return empty
end

local function fillCell(b, r)
  local e = r and r.best
  b.sel:SetAlpha(T.slot == b.key and 1 or 0)
  if e then
    b.icon:SetTexture(e.c.info.icon)
    b.icon:SetDesaturated(false)
    b.icon:SetAlpha(1)
    b.iconBg:SetColorTexture(0.4, 0.87, 0.33, 1)
    b.pct:SetText(GREEN .. pctText(e) .. "|r")
    b.name:SetText(qualityHex(e.c.info.quality) .. itemName(e) .. "|r")
    b.sub:SetText(("%s %s·|r %s"):format(r.slot.label, GREY, FI.Coins(e.c.price)))
    return
  end
  local ok, tex = pcall(equippedIcon, r)
  b.icon:SetTexture(ok and tex or 134400)
  b.icon:SetDesaturated(true)
  b.icon:SetAlpha(0.6)
  b.iconBg:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
  b.pct:SetText("")
  b.name:SetText(GREY .. r.slot.label .. "|r")
  if r.unused then
    b.sub:SetText(GREY .. "two-hander in Main Hand|r")
  elseif r.over then
    b.sub:SetText(ORANGE .. "from " .. FI.Coins(r.over.c.price) .. "|r")
  elseif r.nextLevel then
    b.sub:SetText(RED .. "lvl " .. r.nextLevel .. "|r")
  else
    b.sub:SetText(GREY .. "no upgrade listed|r")
  end
end

-- ---------------------------------------------------------------------------
-- Other options list (right)
-- ---------------------------------------------------------------------------
local function makeOption(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(26, 26)
  r.icon:SetPoint("LEFT", 6, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 0)
  r.name:SetPoint("RIGHT", -18, 0)
  r.sub = W.Text(r, 11, C.soft)
  r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, 0)
  r.sub:SetPoint("RIGHT", -18, 0)
  r:SetScript("OnClick", function(self, button)
    local e = self.e
    if not e then return end
    if button == "RightButton" then return buyEntry(e) end
    if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
      return ChatEdit_InsertLink(select(2, FI.GetItemInfo(e.c.link)) or e.c.link)
    end
    chartEntry(e)
  end)
  r:SetScript("OnEnter", function(self) if self.e then showTip(self, self.e, T.res and T.res.slots[T.slot]) end end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return r
end

local function updateOption(r, i)
  local e = T.opts and T.opts[i]
  r.e = e
  if not e then return end
  r.icon:SetTexture(e.c.info.icon)
  r.name:SetText(qualityHex(e.c.info.quality) .. itemName(e) .. "|r")
  local best = i == 1 and ("|cffffd100BEST|r " .. GREY .. "·|r ") or ""
  r.sub:SetText(("%s%s%s|r %s·|r %s"):format(best, GREEN, pctText(e), GREY, FI.Coins(e.c.price)))
end

-- ---------------------------------------------------------------------------
-- The confirm box: the price the game sends, and Buy
-- ---------------------------------------------------------------------------
local function buildConfirm()
  local d = W.Box(UIParent, { 0.05, 0.05, 0.05, 1 }, C.border)
  d:SetFrameStrata("FULLSCREEN_DIALOG")
  d:SetSize(360, 128)
  d:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
  d:EnableMouse(true)
  d:Hide()
  d.title = W.Heading(d, "Buy this upgrade?")
  d.title:SetPoint("TOPLEFT", 14, -12)
  d.item = W.Text(d, 13, C.text)
  d.item:SetPoint("TOPLEFT", 14, -36)
  d.item:SetPoint("RIGHT", -14, 0)
  d.note = W.Text(d, 12, C.soft)
  d.note:SetPoint("TOPLEFT", 14, -58)
  d.note:SetPoint("RIGHT", -14, 0)
  d.note:SetWordWrap(true)
  d.buy = W.Button(d, "Buy", 150, 30, "gold")
  d.buy:SetPoint("BOTTOMLEFT", 14, 12)
  d.buy:SetScript("OnClick", function() AX.Upgrades.Confirm() end)
  d.cancel = W.Button(d, "Cancel", 150, 30)
  d.cancel:SetPoint("BOTTOMRIGHT", -14, 12)
  d.cancel:SetScript("OnClick", function() AX.Upgrades.Cancel() end)
  if UISpecialFrames then tinsert(UISpecialFrames, "AuctionXUpgradeConfirm") end
  _G.AuctionXUpgradeConfirm = d
  d:SetScript("OnHide", function() if AX.Upgrades.buy.phase == "ready" then AX.Upgrades.Cancel() end end)
  return d
end

function T:DrawBuy(buy)
  if self.msg then self.msg:SetText(buy.msg or "") end
  if buy.phase == "ready" and buy.plan then
    self.confirm = self.confirm or buildConfirm()
    local d, p = self.confirm, buy.plan
    d.item:SetText(("%s  %s"):format(p.link or buy.cand.name or "?", FI.Coins(p.price)))
    local notes = {}
    if p.moved then notes[#notes + 1] = ORANGE .. ("Up from %s in the last scan."):format(FI.Coins(buy.cand.price)) .. "|r" end
    if p.short then notes[#notes + 1] = RED .. "More than the gold you have." .. "|r" end
    if #notes == 0 then notes[1] = "The cheapest listing of this item right now." end
    d.note:SetText(table.concat(notes, " "))
    d:Show()
  elseif self.confirm then
    self.confirm:Hide()
  end
  if buy.phase == nil and self.frame and self.frame:IsShown() then self:Refresh() end
end

-- ---------------------------------------------------------------------------
-- The page
-- ---------------------------------------------------------------------------
local function moneyBox(parent, width, icon)
  local e = W.EditBox(parent, width, nil, true)
  e:SetNumeric(true)
  e:SetMaxLetters(icon == "g" and 6 or 2)
  e:SetJustifyH("RIGHT")
  local coin = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  coin:SetText(FI.COIN[icon])
  coin:SetPoint("LEFT", e, "RIGHT", 2, 0)
  e.coin = coin
  return e
end

function T:ReadMax()
  local g = tonumber(self.goldBox:GetText()) or 0
  local s = tonumber(self.silverBox:GetText()) or 0
  local c = tonumber(self.copperBox:GetText()) or 0
  local v = g * 10000 + math.min(s, 99) * 100 + math.min(c, 99)
  UP().Settings().max = v > 0 and v or UP().DEFAULT_MAX
  self:Refresh()
end

function T:DrawMax()
  local v = UP().Settings().max
  self.goldBox:SetText(tostring(math.floor(v / 10000)))
  self.silverBox:SetText(tostring(math.floor((v % 10000) / 100)))
  self.copperBox:SetText(tostring(v % 100))
end

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f

  -- row 1: spec, max price, rich mode, level
  local specLabel = W.Text(f, 12, C.gold)
  specLabel:SetText("Spec:")
  specLabel:SetPoint("TOPLEFT", 18, -18)
  self.spec = W.Choice(f, UP().SPECS, "pill", function(v)
    UP().SetSpec(v)
    T:Refresh()
  end, 26)
  self.spec:SetPoint("LEFT", specLabel, "RIGHT", 8, 0)

  local maxLabel = W.Text(f, 12, C.gold)
  maxLabel:SetText("Max price:")
  maxLabel:SetPoint("LEFT", self.spec, "RIGHT", 18, 0)
  self.goldBox = moneyBox(f, 56, "g")
  self.goldBox:SetPoint("LEFT", maxLabel, "RIGHT", 10, 0)
  self.silverBox = moneyBox(f, 30, "s")
  self.silverBox:SetPoint("LEFT", self.goldBox, "RIGHT", 18, 0)
  self.copperBox = moneyBox(f, 30, "c")
  self.copperBox:SetPoint("LEFT", self.silverBox, "RIGHT", 18, 0)
  for _, e in ipairs({ self.goldBox, self.silverBox, self.copperBox }) do
    e:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function() T:ReadMax() end)
    e:SetScript("OnEscapePressed", function(b) T:DrawMax(); b:ClearFocus() end)
  end

  self.rich = W.Toggle(f, "Rich mode", function(on)
    UP().Settings().rich = on or nil
    T:Refresh()
  end)
  self.rich:SetPoint("LEFT", self.copperBox, "RIGHT", 22, 0)
  self.rich:HookScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Rich mode", 1, 0.82, 0)
    GameTooltip:AddLine("On: BEST is the biggest upgrade within your max price.", 1, 1, 1, true)
    GameTooltip:AddLine("Off: the most upgrade per gold. The max price is a ceiling either way.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  self.rich:HookScript("OnLeave", function() GameTooltip:Hide() end)

  local plus = W.Button(f, "+", 26, 26)
  plus:SetPoint("TOPRIGHT", -16, -12)
  local minus = W.Button(f, "-", 26, 26)
  minus:SetPoint("RIGHT", plus, "LEFT", -4, 0)
  self.levelText = W.Text(f, 12, C.gold)
  self.levelText:SetPoint("RIGHT", minus, "LEFT", -8, 0)
  local function step(d)
    local lv, now = plannedLevel()
    lv = math.max(now, math.min(UP().MAX_LEVEL, lv + d))
    T.level = lv > now and lv or nil
    T:Refresh()
  end
  plus:SetScript("OnClick", function() step(1) end)
  minus:SetScript("OnClick", function() step(-1) end)
  for _, b in ipairs({ plus, minus }) do
    b:HookScript("OnEnter", function(btn)
      GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Plan for a coming level", 1, 0.82, 0)
      GameTooltip:AddLine("Shows what you can wear at that level. Back to your level when you /reload.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
  end

  -- row 2: scan status, weights
  self.status = W.Text(f, 12, C.soft)
  self.status:SetPoint("TOPLEFT", 18, -48)
  self.status:SetPoint("RIGHT", -200, 0)
  local weights = CreateFrame("Frame", nil, f)
  weights:SetSize(170, 18)
  weights:SetPoint("TOPRIGHT", -16, -46)
  weights:EnableMouse(true)
  self.weightsText = W.Text(weights, 12, C.muted)
  self.weightsText:SetPoint("RIGHT")
  self.weightsText:SetJustifyH("RIGHT")
  weights:SetScript("OnEnter", function(b)
    local spec = UP().Spec()
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine(spec .. " stat weights", 1, 0.82, 0)
    local list = {}
    for k, v in pairs(UP().WEIGHTS[spec]) do list[#list + 1] = { k, v } end
    table.sort(list, function(a, b2) return a[2] > b2[2] end)
    for _, p in ipairs(list) do
      local label = p[1]:gsub("_", " "):lower():gsub("^%l", string.upper)
      if p[1] == "DPS" then label = "Weapon DPS" end
      GameTooltip:AddDoubleLine(label, ("%.2f"):format(p[2]), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:AddLine("Ratings (crit, hit, dodge...) count per rating point, as the game lists them.", 0.62, 0.6, 0.56, true)
    GameTooltip:Show()
  end)
  weights:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- left: best upgrade per slot
  local left = W.Box(f, C.panel, C.border)
  left:SetPoint("TOPLEFT", 16, -72)
  left:SetPoint("BOTTOMRIGHT", -(RIGHT_W + 24), 44)
  local lh = W.TableHeader(left, 26)
  local lt = W.Heading(lh, "Best upgrade per slot")
  lt:SetPoint("LEFT", 10, 0)
  self.topPick = W.Text(lh, 12, C.soft)
  self.topPick:SetPoint("RIGHT", -10, 0)
  self.topPick:SetPoint("LEFT", lt, "RIGHT", 16, 0)
  self.topPick:SetJustifyH("RIGHT")
  local grid = CreateFrame("Frame", nil, left)
  grid:SetPoint("TOPLEFT", 4, -30)
  grid:SetPoint("BOTTOMRIGHT", -4, 4)
  self.cells = {}
  for row, keys in ipairs(GRID) do
    for col, key in ipairs(keys) do
      local b = makeCell(grid, key)
      b:SetPoint("TOP", grid, "TOP", 0, -(row - 1) * CELL_H)
      if col == 1 then
        b:SetPoint("LEFT", grid, "LEFT", 0, 0)
        b:SetPoint("RIGHT", grid, "CENTER", -2, 0)
      else
        b:SetPoint("LEFT", grid, "CENTER", 2, 0)
        b:SetPoint("RIGHT", grid, "RIGHT", 0, 0)
      end
      self.cells[key] = b
    end
  end
  self.empty = W.Text(left, 13, C.soft)
  self.empty:SetPoint("CENTER")
  self.empty:SetWidth(440)
  self.empty:SetWordWrap(true)
  self.empty:SetJustifyH("CENTER")

  -- right: other options for the picked slot
  local right = W.Box(f, C.panel, C.border)
  right:SetPoint("TOPRIGHT", -16, -72)
  right:SetPoint("BOTTOMRIGHT", -16, 44)
  right:SetWidth(RIGHT_W)
  local rh = W.TableHeader(right, 26)
  self.optTitle = W.Heading(rh, "Other options")
  self.optTitle:SetPoint("LEFT", 10, 0)
  local hint = W.Text(right, 11, C.muted)
  hint:SetPoint("BOTTOMLEFT", 10, 8)
  hint:SetPoint("RIGHT", -10, 0)
  hint:SetWordWrap(true)
  hint:SetText("|cffffd100Left-click|r a slot to see its options. |cffffd100Right-click|r an item to buy it.")
  local holder = CreateFrame("Frame", nil, right)
  holder:SetPoint("TOPLEFT", 1, -27)
  holder:SetPoint("BOTTOMRIGHT", -1, 40)
  self.list = W.List(holder, 16, OPT_H, makeOption, updateOption)
  self.list:SetAllPoints(holder)
  holder:SetScript("OnSizeChanged", function() T.list:SetCount(#(T.opts or {})) end)
  self.optEmpty = W.Text(right, 12, C.soft)
  self.optEmpty:SetPoint("TOPLEFT", 12, -40)
  self.optEmpty:SetPoint("RIGHT", -12, 0)
  self.optEmpty:SetWordWrap(true)

  -- footer
  self.total = W.Text(f, 13, C.text)
  self.total:SetPoint("BOTTOMLEFT", 18, 16)
  self.msg = W.Text(f, 12, C.soft)
  self.msg:SetPoint("BOTTOM", f, "BOTTOM", 60, 16)
  self.pickRule = W.Text(f, 11, C.muted)
  self.pickRule:SetPoint("BOTTOMRIGHT", -18, 17)
  self.pickRule:SetJustifyH("RIGHT")

  f:SetScript("OnShow", function() T:Refresh() end)
  UP().onBuy = function(buy) T:DrawBuy(buy) end
  return f
end

function T:DrawCells()
  for key, b in pairs(self.cells) do fillCell(b, self.res and self.res.slots[key]) end
end

function T:DrawOptions()
  local r = self.res and self.res.slots[self.slot or ""]
  self.opts = r and r.options or {}
  self.optTitle:SetText(r and ("Other options: " .. r.slot.label) or "Other options")
  self.list.offset = 0
  self.list:SetCount(#self.opts)
  if not r then
    self.optEmpty:SetText("Click a slot to see its options.")
  elseif #self.opts == 0 then
    self.optEmpty:SetText("No upgrade for this slot within your max price.")
  else
    self.optEmpty:SetText("")
  end
end

function T:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  local up = UP()
  local set = up.Settings()
  local spec = up.Spec()
  self.spec:Select(spec)
  self.rich:SetOn(set.rich)
  if not (self.goldBox:HasFocus() or self.silverBox:HasFocus() or self.copperBox:HasFocus()) then self:DrawMax() end
  local level, now = plannedLevel()
  self.levelText:SetText(("Level: %s%d|r"):format(level > now and "|cff66dd55" or "|cffffffff", level))
  self.weightsText:SetText("Weights: " .. spec .. " (hover)")
  self.pickRule:SetText(set.rich and "BEST = biggest upgrade (Rich mode)" or "BEST = most upgrade per gold")

  local _, class = UnitClass("player")
  if class ~= "WARRIOR" then
    self.res = nil
    self.empty:SetText("Gear Upgrades knows warrior stat weights only for now (Arms, Fury, Protection).")
    self.empty:Show()
    for _, b in pairs(self.cells) do b:Hide() end
    self.status:SetText("")
    self.total:SetText("")
    self.topPick:SetText("")
    self:DrawOptions()
    return
  end

  local ok, res = pcall(up.Run, { spec = spec, level = level, max = set.max, rich = set.rich, bought = up.bought })
  if not ok then
    geterrorhandler()(res)
    self.empty:SetText("Gear Upgrades error: " .. tostring(res))
    self.empty:Show()
    return
  end
  self.res = res
  local scanned = res.lastScan and res.lastScan > 0
  self.empty:SetShown(not scanned)
  self.empty:SetText("No full scan yet. Open the Auction House and scan (header button, or /axt scan).")
  for _, b in pairs(self.cells) do b:SetShown(scanned) end
  local parts = {}
  if scanned then
    parts[#parts + 1] = "Last scan " .. AX.Ago(res.lastScan)
  end
  parts[#parts + 1] = FI.Number(res.gear) .. " gear items"
  parts[#parts + 1] = FI.Number(res.upgrades) .. " upgrades"
  if res.pending > 0 then parts[#parts + 1] = ("loading %d items..."):format(res.pending) end
  self.status:SetText(table.concat(parts, GREY .. "  ·  |r"))
  self.topPick:SetText(res.top and ("Top pick: " .. GREEN .. itemName(res.top) .. "|r") or "")
  self.total:SetText(res.count > 0 and ("Best upgrade in every slot: %d item%s for %s"):format(res.count, res.count == 1 and "" or "s", FI.Coins(res.total))
    or "No upgrades within your max price.")
  if not self.slot then
    for _, s in ipairs(up.SLOTS) do
      if res.slots[s.key].best then self.slot = s.key; break end
    end
  end
  self:DrawCells()
  self:DrawOptions()
end

-- redraw on a new scan, new gear, a new level, and items the game finished loading
local function later()
  FI:Debounce("upgrades", 1, function() T:Refresh() end)
end
FI:On("FI_SCAN_DONE", later)
FI:On("FI_DATA_MERGED", later)
FI:On("PLAYER_EQUIPMENT_CHANGED", later)
FI:On("PLAYER_LEVEL_UP", function() T.level = nil; later() end)
FI:On("GET_ITEM_INFO_RECEIVED", function(_, _, success)
  -- (success = false: the game can't load it, and asking again would loop)
  if success ~= false and T.res and T.res.pending and T.res.pending > 0 then later() end
end)
