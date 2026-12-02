-- AHSkin.lua: the auction house window's AuctionX look. A row of market cards over the
-- Browse results (listings, items tracked, your auctions, gold, full scan), a gold
-- heading over the category list. Only adds frames
-- and moves the Browse results down to make room (put back when the cards hide);
-- Blizzard's frames are not replaced. /ax ah cards turns the cards off and on.
local _, AX = ...

local CARD_H, GAP = 54, 6
local FLAT = "Interface\\Buttons\\WHITE8X8"
local TIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local ah, cards, results, resultsPoints

local function Settings()
  return AX.db and AX.db.settings or {}
end

local function CardsOn()
  return Settings().ahCards ~= false
end

-- 55309 -> "55,309"
function AX.Thousands(n)
  local s = tostring(math.floor((n or 0) + 0.5))
  local out
  repeat
    s, out = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
  until out == 0
  return s
end

-- Newest full scan of this house: auctions, items and when (nil when there is none).
function AX.LastFullScan()
  local best
  for _, scan in ipairs(AX.House().scans or {}) do
    if scan.kind == "full" and scan.n and (not best or scan.t > best.t) then
      best = scan
    end
  end
  if best then
    local items = 0
    for _ in pairs(best.items or {}) do
      items = items + 1
    end
    return best.n, items, best.t
  end
end

-- The numbers on the cards: { label = { value, note } }
function AX.AHCardValues(now)
  now = now or time()
  local out = {}
  local n, items, t = AX.LastFullScan()
  out.listings = n and { AX.Thousands(n), ("%s items, %s"):format(AX.Thousands(items), AX.Ago(t)) } or { "-", "no full scan yet" }
  local tracked = 0
  for _ in pairs(AX.latest) do
    tracked = tracked + 1
  end
  out.tracked = { AX.Thousands(tracked), "items with a price" }
  local live, under = 0, 0
  for _, r in ipairs(AX.MyAuctions(now)) do
    if not r.gone and not r.sold then
      live = live + 1
      if r.by then
        under = under + 1
      end
    end
  end
  out.mine = { tostring(live), under > 0 and ("|cffff6666%d undercut|r"):format(under) or "none undercut" }
  out.gold = { AX.Money(GetMoney()), UnitName("player") or "" }
  local wait = AX.FullScanWait()
  out.scan = wait > 0 and { ("%d:%02d"):format(wait / 60, wait % 60), "until the next full scan" }
    or { "|cff66ff66Ready|r", "click to scan the whole AH" }
  return out
end

local CARDS = {
  { "listings", "Listings on AH" },
  { "tracked", "Items tracked" },
  { "mine", "Your auctions" },
  { "gold", "Gold" },
  { "scan", "Full scan" },
}

local function Card(parent, label)
  local c = CreateFrame("Button", nil, parent, "BackdropTemplate")
  c:SetBackdrop({ bgFile = FLAT, edgeFile = TIP_EDGE, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  c:SetBackdropColor(0, 0, 0, 0.55)
  c:SetBackdropBorderColor(0.62, 0.62, 0.62, 1)
  c.label = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  c.label:SetPoint("TOPLEFT", 10, -8)
  c.label:SetText(label)
  c.value = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  c.value:SetPoint("TOPLEFT", 10, -21)
  c.note = c:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  c.note:SetPoint("BOTTOMLEFT", 10, 7)
  c.note:SetPoint("RIGHT", -6, 0)
  c.note:SetJustifyH("LEFT")
  c.note:SetWordWrap(false)
  return c
end

local function Draw(all)
  if not (cards and cards:IsShown()) then
    return
  end
  -- the heavy numbers (your auctions walk every ladder) only on show and every 10 s
  if all or not cards.values then
    cards.values = AX.AHCardValues()
  else
    cards.values.scan = AX.AHCardValues().scan
  end
  for _, c in ipairs(cards.list) do
    local v = cards.values[c.key]
    c.value:SetText(v[1])
    c.note:SetText(v[2])
  end
  -- Full scan ready: the card lights up gold and pulses, with one chime when the
  -- cooldown ends while the AH is open. Only a click on the card scans.
  local ready = AX.FullScanWait() <= 0
  local scan = cards.list[#cards.list]
  if ready ~= scan.ready then
    if ready and scan.ready == false and PlaySound then
      pcall(PlaySound, SOUNDKIT and SOUNDKIT.READY_CHECK or 8960)
    end
    scan.ready = ready
    scan:SetBackdropBorderColor(1, ready and 0.82 or 0.62, ready and 0 or 0.62, 1)
    scan.glow:SetShown(ready)
  end
end

local function LayoutCards()
  local w = cards:GetWidth()
  if not w or w < 50 then
    return
  end
  local cw = (w - GAP * (#cards.list - 1)) / #cards.list
  for i, c in ipairs(cards.list) do
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", (i - 1) * (cw + GAP), 0)
    c:SetSize(cw, CARD_H)
  end
end

-- Browse results start CARD_H + GAP lower while the cards show (top anchors only).
local function Shift(on)
  if not results then
    return
  end
  resultsPoints = resultsPoints or {}
  if #resultsPoints == 0 then
    for i = 1, results:GetNumPoints() do
      resultsPoints[i] = { results:GetPoint(i) }
    end
  end
  results:ClearAllPoints()
  for _, p in ipairs(resultsPoints) do
    local pt, rel, rp, x, y = unpack(p)
    if on and pt:find("^TOP") then
      y = (y or 0) - CARD_H - GAP
    end
    results:SetPoint(pt, rel, rp, x, y)
  end
  if AX.AHReflow then
    AX.AHReflow()
  end
end

local function Apply()
  if not cards then
    return
  end
  local on = CardsOn() and results:IsShown()
  if on ~= cards:IsShown() then
    cards:SetShown(on)
    Shift(on)
  end
end

local function CreateCards()
  results = ah.BrowseResultsFrame
  if type(results) ~= "table" or not results.GetNumPoints then
    return
  end
  cards = CreateFrame("Frame", nil, ah)
  cards:SetFrameLevel(results:GetFrameLevel() + 5)
  -- where the results' top was: the cards take that strip, the results move down
  cards:SetPoint("BOTTOMLEFT", results, "TOPLEFT", 0, GAP)
  cards:SetPoint("BOTTOMRIGHT", results, "TOPRIGHT", 0, GAP)
  cards:SetHeight(CARD_H)
  cards.list = {}
  for i, def in ipairs(CARDS) do
    local c = Card(cards, def[2])
    c.key = def[1]
    cards.list[i] = c
  end
  local scan = cards.list[#cards.list]
  scan.glow = scan:CreateTexture(nil, "ARTWORK")
  scan.glow:SetPoint("TOPLEFT", 3, -3)
  scan.glow:SetPoint("BOTTOMRIGHT", -3, 3)
  scan.glow:SetColorTexture(1, 0.82, 0, 0.18)
  scan.glow:Hide()
  scan:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  scan:SetScript("OnClick", function()
    AX.StartFullScan() -- a click: one ReplicateItems, refused inside the 15 min window
    Draw(true)
  end)
  scan:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Full scan")
    GameTooltip:AddLine("Click to scan every auction at once. The server allows one per 15 minutes per account.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  scan:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  cards:SetScript("OnSizeChanged", LayoutCards)
  local elapsed, heavy = 0, 0
  cards:SetScript("OnUpdate", function(_, dt)
    elapsed, heavy = elapsed + dt, heavy + dt
    local glow = cards.list[#cards.list].glow
    if glow:IsShown() then
      glow:SetAlpha(0.45 + 0.55 * math.abs(math.sin(GetTime() * 2)))
    end
    if elapsed >= 1 then
      elapsed = 0
      Draw(heavy >= 10)
      if heavy >= 10 then
        heavy = 0
      end
    end
  end)
  cards:SetScript("OnShow", function()
    LayoutCards()
    Draw(true)
  end)
  cards:Hide()
  results:HookScript("OnShow", Apply)
  results:HookScript("OnHide", Apply)
  Apply()
end

-- Gold "Categories" heading over the category list, beside the collapse arrow.
local function AddHeading()
  local list = type(ah.CategoriesList) == "table" and ah.CategoriesList or nil
  if not list then
    return
  end
  local holder = CreateFrame("Frame", nil, ah)
  holder:SetFrameLevel(ah:GetFrameLevel() + 20)
  holder:SetAllPoints(list)
  local h = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  h:SetPoint("BOTTOMLEFT", list, "TOPLEFT", 24, 6)
  h:SetText("Categories")
  local function Sync()
    holder:SetShown(list:IsShown() and not Settings().ahCatsHidden)
  end
  list:HookScript("OnShow", Sync)
  list:HookScript("OnHide", Sync)
  hooksecurefunc(AX, "ToggleAHCategories", Sync)
  Sync()
end

local function Hook()
  if ah or not AuctionHouseFrame then
    return
  end
  ah = AuctionHouseFrame
  pcall(CreateCards)
  pcall(AddHeading)
end

AX.On("AUCTION_HOUSE_SHOW", function()
  Hook()
  if cards and cards:IsShown() then
    Draw(true)
  end
end)

function AX.ToggleAHCards()
  if CardsOn() then
    Settings().ahCards = false
  else
    Settings().ahCards = nil
  end
  if cards then
    Apply()
  end
  return CardsOn()
end

-- /ax ah cards (the rest of /ax ah is Window.lua's)
local windowCommand = AX.AHWindowCommand
function AX.AHWindowCommand(rest)
  if (rest or ""):lower():match("^%s*cards") then
    return AX.Print("market cards on the auction house " .. (AX.ToggleAHCards() and "on." or "off."))
  end
  return windowCommand(rest)
end
