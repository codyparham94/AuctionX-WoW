-- Window.lua: makes Blizzard's auction house window movable and resizable, and remembers
-- where you left it. Drag the top bar (or any empty part of the window) to move. The gold
-- grip just below the bottom right corner changes width and height (lists grow); Ctrl+scroll
-- on the top bar zooms (scale). Also: AuctionX coin over the NPC portrait, and a button that
-- collapses the category filter list so the results get the room.
-- AuctionX panels on the AH are children of the window, so they move and scale with it.
-- /ax ah reset | /ax ah scale <0.5-1.6> | /ax ah lock | /ax ah filters | /ax ah logo
local _, AX = ...

local MIN_SCALE, MAX_SCALE = 0.5, 1.6
local ah, bar, grip
local sizing, moving
local defaultW, defaultH -- Blizzard's own size, the smallest we allow

local function Settings()
  return AX.db and AX.db.settings or {}
end

local function Saved()
  return Settings().ahWin
end

local function Locked()
  return Settings().ahLocked and true or false
end

function AX.ClampAHScale(s)
  s = tonumber(s) or 1
  if s < MIN_SCALE then
    return MIN_SCALE
  elseif s > MAX_SCALE then
    return MAX_SCALE
  end
  return math.floor(s * 100 + 0.5) / 100
end

-- Top-left corner offsets that keep the window's top-left on the same screen spot when
-- its scale goes from old to new (SetPoint offsets are in the frame's own scale).
function AX.RescaleOffsets(x, y, old, new)
  return x * old / new, y * old / new
end

local function Place(x, y)
  ah:ClearAllPoints()
  ah:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
end

-- While the terminal shows, the game's AH window is out of sight (see AX.TuckAH).
local tucked, tuckedPoints
local function TuckAway()
  ah:SetAlpha(0)
  ah:SetClampedToScreen(false)
  ah:ClearAllPoints()
  ah:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", -500, 0)
end

-- Put the window where it was saved. Blizzard's panel manager re-places it on every
-- show and whenever another panel opens, so this runs after each of those.
local function Apply()
  if ah and tucked then
    return TuckAway()
  end
  local w = Saved()
  -- never fight a drag or resize in progress: snapping back to the saved spot here
  -- while the client moves the window to the cursor made it jump back and forth
  if not ah or not w or sizing or moving then
    return
  end
  local s = AX.ClampAHScale(w.s)
  if math.abs(ah:GetScale() - s) > 0.001 then
    ah:SetScale(s)
  end
  if w.w and w.h and defaultW then
    local cw, ch = ah:GetSize()
    if math.abs(cw - w.w) > 0.5 or math.abs(ch - w.h) > 0.5 then
      ah:SetSize(math.max(w.w, defaultW), math.max(w.h, defaultH))
      AX.AHReflow()
    end
  end
  if w.x and w.y then
    Place(w.x, w.y)
  end
end

local function Save()
  local l, t = ah:GetLeft(), ah:GetTop()
  if not (l and t) then
    return
  end
  local w, h = ah:GetSize()
  local custom = defaultW and (math.abs(w - defaultW) > 1 or math.abs(h - defaultH) > 1)
  Settings().ahWin = {
    x = l,
    y = t,
    s = AX.ClampAHScale(ah:GetScale()),
    w = custom and math.floor(w + 0.5) or nil,
    h = custom and math.floor(h + 0.5) or nil,
  }
end

local function SetScale(s)
  s = AX.ClampAHScale(s)
  local old = ah:GetScale()
  local l, t = ah:GetLeft(), ah:GetTop()
  ah:SetScale(s)
  if l and t then
    Place(AX.RescaleOffsets(l, t, old, s))
  end
  Save()
end

local function StartMove()
  if Locked() or sizing then
    return
  end
  ah:SetMovable(true)
  ah:StartMoving()
  moving = true
end

local function StopMove()
  if not moving then
    return
  end
  moving = nil
  ah:StopMovingOrSizing()
  -- keep the spot in our own saved variables, not the client's layout cache
  pcall(ah.SetUserPlaced, ah, false)
  Save()
  Apply()
end

-- Let the AH's own lists and AuctionX's panels catch up with a new size
-- (resize, filter list toggled). Debounced: OnSizeChanged fires every frame while sizing.
local reflowPending
local function Reflow()
  reflowPending = nil
  if not (ah and ah:IsShown()) then
    return
  end
  for _, key in ipairs({
    "BrowseResultsFrame",
    "CommoditiesBuyFrame",
    "ItemBuyFrame",
    "ItemSellFrame",
    "CommoditiesSellFrame",
    "AuctionsFrame",
  }) do
    local f = ah[key]
    local lists = type(f) == "table" and { f.ItemList, f.AllAuctionsList, f.BidsList, f.SummaryList, f.ItemDisplay }
    for _, list in ipairs(lists or {}) do
      if type(list) == "table" and list.IsShown and list:IsShown() then
        -- Blizzard sets the table (column) width once and only redoes it when the layout is
        -- marked dirty, so without this the columns keep their old width after a resize or
        -- after the category list folds away, leaving an empty strip on the right.
        if list.tableBuilder and list.UpdateTableBuilderLayout then
          list.tableBuilderLayoutDirty = true
        end
        for _, fn in ipairs({ "UpdateTableBuilderLayout", "RefreshScrollFrame", "Refresh" }) do
          if type(list[fn]) == "function" then
            pcall(list[fn], list)
          end
        end
      end
    end
  end
  if AX.ChartRelayout then
    AX.ChartRelayout()
  end
end

function AX.AHReflow()
  if reflowPending then
    return
  end
  reflowPending = true
  C_Timer.After(0.05, Reflow)
end

-- Resize grip: real width/height (lists get more rows and wider columns), top-left stays.
local function StopSize()
  if not sizing then
    return
  end
  grip:SetScript("OnUpdate", nil)
  sizing = nil
  ah:StopMovingOrSizing()
  pcall(ah.SetUserPlaced, ah, false)
  Save()
  Apply()
  AX.AHReflow()
end

local function SizeUpdate()
  -- the button can be released off the grip (or over another window); stop then
  if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
    StopSize()
  end
end

local function StartSize()
  if Locked() or moving or not defaultW then
    return
  end
  local l, t = ah:GetLeft(), ah:GetTop()
  if not (l and t) then
    return
  end
  sizing = { left = l, top = t }
  ah:SetResizable(true)
  local mw, mh = defaultW * 2, defaultH * 2
  if ah.SetResizeBounds then
    ah:SetResizeBounds(defaultW, defaultH, mw, mh)
  else
    pcall(ah.SetMinResize, ah, defaultW, defaultH)
    pcall(ah.SetMaxResize, ah, mw, mh)
  end
  ah:StartSizing("BOTTOMRIGHT")
  grip:SetScript("OnUpdate", SizeUpdate)
end

local function GripTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  if Locked() then
    GameTooltip:AddLine("AuctionX: window locked (/ax ah lock to unlock)")
  else
    GameTooltip:AddLine("AuctionX: drag to resize the auction house")
    GameTooltip:AddLine("Ctrl+scroll on the title bar: zoom. /ax ah reset", 1, 1, 1)
  end
  GameTooltip:Show()
end

local LOGO = "Interface\\AddOns\\AuctionX\\Media\\Logo"

-- AuctionX coin drawn over the NPC portrait (our own texture on top; Blizzard's is untouched).
local function AddLogo()
  local pc = ah.PortraitContainer
  local portrait = pc and pc.portrait or ah.portrait or (ah.GetPortrait and ah:GetPortrait())
  local holder = CreateFrame("Frame", nil, ah)
  holder:SetFrameLevel(((pc and pc.GetFrameLevel and pc:GetFrameLevel()) or ah:GetFrameLevel()) + 5)
  local tex = holder:CreateTexture(nil, "OVERLAY")
  tex:SetTexture(LOGO)
  if portrait and portrait.GetLeft then
    -- a square coin on the portrait's center: the portrait can be taller than wide, which
    -- stretched the coin and pushed "AX" low
    holder:SetAllPoints(portrait)
    tex:SetPoint("CENTER", holder, "CENTER", 0, 0)
    local function Fit(_, w, h)
      local side = math.min(w or 0, h or 0) - 2
      tex:SetSize(side > 0 and side or 56, side > 0 and side or 56)
    end
    holder:SetScript("OnSizeChanged", Fit)
    Fit(nil, portrait:GetWidth(), portrait:GetHeight())
  else
    holder:SetSize(58, 58)
    holder:SetPoint("TOPLEFT", ah, "TOPLEFT", -5, 7)
    tex:SetAllPoints(holder)
  end
  holder:SetShown(Settings().ahLogo ~= false)
  ah.axLogo = holder
end

-- Collapsible category filter list (Browse/Buy pages): the results take its room.
local catsW
local function CatsHidden()
  return Settings().ahCatsHidden and true or false
end

local function ApplyCats()
  local cats = type(ah.CategoriesList) == "table" and ah.CategoriesList or nil
  if not cats then
    return
  end
  catsW = catsW or cats:GetWidth()
  if CatsHidden() then
    cats:SetWidth(1)
    cats:SetAlpha(0)
    cats:EnableMouse(false)
  else
    cats:SetWidth(catsW)
    cats:SetAlpha(1)
    cats:EnableMouse(true)
  end
  local t = ah.axCatsBtn
  if t then
    t:SetNormalTexture(
      CatsHidden() and "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up" or "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up"
    )
    t:SetPushedTexture(
      CatsHidden() and "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down" or "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down"
    )
  end
  AX.AHReflow()
end

function AX.ToggleAHCategories()
  Settings().ahCatsHidden = not CatsHidden() or nil
  if ah then
    ApplyCats()
  end
end

local function AddCatsToggle()
  local cats = type(ah.CategoriesList) == "table" and ah.CategoriesList or nil
  if not cats then
    return
  end
  local b = CreateFrame("Button", nil, ah)
  b:SetSize(24, 24)
  b:SetPoint("BOTTOMLEFT", cats, "TOPLEFT", -2, 0)
  b:SetFrameLevel(ah:GetFrameLevel() + 20)
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  b:SetScript("OnClick", AX.ToggleAHCategories)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(CatsHidden() and "AuctionX: show categories" or "AuctionX: hide categories (more room for results)")
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  -- only on the pages that show the category list
  b:SetShown(cats:IsShown())
  cats:HookScript("OnShow", function()
    b:Show()
  end)
  cats:HookScript("OnHide", function()
    b:Hide()
  end)
  ah.axCatsBtn = b
  ApplyCats()
end

-- "AX" tab on the AH's bottom tab row: opens the /ax window. Our own button (not added to
-- ah.Tabs, so Blizzard's tab selection is untouched), placed right of the last shown tab,
-- whichever addon made it. Re-placed on every show because other addons add tabs late.
local function RightmostTab(self)
  local best, bestR
  local function consider(t)
    if type(t) == "table" and t ~= self and t.IsShown and t:IsShown() and t.GetRight then
      local r = t:GetRight()
      if r and (not bestR or r > bestR) then
        best, bestR = t, r
      end
    end
  end
  for _, t in ipairs(type(ah.Tabs) == "table" and ah.Tabs or {}) do
    consider(t)
  end
  for i = 1, 20 do
    consider(_G["AuctionHouseFrameTab" .. i])
  end
  return best
end

local function PlaceAXTab()
  local b = ah.axTab
  if not b then
    return
  end
  b:ClearAllPoints()
  local last = RightmostTab(b)
  if last then
    b:SetPoint("LEFT", last, "RIGHT", 3, 0)
  else
    b:SetPoint("TOPLEFT", ah, "BOTTOMLEFT", 20, 2)
  end
end

local function AddAXTab()
  local b
  for _, template in ipairs({ "PanelTabButtonTemplate", "CharacterFrameTabButtonTemplate", "UIPanelButtonTemplate" }) do
    local ok, f = pcall(CreateFrame, "Button", "AuctionXAHTab", ah, template)
    if ok and f then
      b = f
      break
    end
  end
  if not b then
    return
  end
  b:SetText("AX")
  if PanelTemplates_TabResize then
    pcall(PanelTemplates_TabResize, b, 0, nil, 60)
  else
    b:SetSize(60, 32)
  end
  b:SetScript("OnClick", function()
    if AX.ToggleCrafts then
      AX.ToggleCrafts()
    end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("AuctionX: open or close the AuctionX window (/ax)")
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  ah.axTab = b
  PlaceAXTab()
end

local function Hook()
  if ah or not AuctionHouseFrame then
    return
  end
  ah = AuctionHouseFrame
  defaultW, defaultH = ah:GetSize()
  ah:SetMovable(true)
  ah:SetClampedToScreen(true)
  ah:EnableMouse(true)
  ah:RegisterForDrag("LeftButton")
  ah:HookScript("OnDragStart", StartMove)
  ah:HookScript("OnDragStop", StopMove)
  ah:HookScript("OnShow", function()
    Apply()
    C_Timer.After(0, Apply)
  end)
  ah:HookScript("OnSizeChanged", function()
    AX.AHReflow()
  end)
  ah:HookScript("OnHide", function()
    StopMove()
    StopSize()
  end)

  -- drag bar over the title, clear of the portrait and the close button
  bar = CreateFrame("Frame", nil, ah)
  bar:SetPoint("TOPLEFT", 58, 0)
  bar:SetPoint("TOPRIGHT", -28, 0)
  bar:SetHeight(22)
  bar:SetFrameLevel(ah:GetFrameLevel() + 20)
  bar:EnableMouse(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", StartMove)
  bar:SetScript("OnDragStop", StopMove)
  bar:EnableMouseWheel(true)
  bar:SetScript("OnMouseWheel", function(_, delta)
    if IsControlKeyDown() and not Locked() then
      SetScale(ah:GetScale() + delta * 0.05)
    end
  end)

  -- hangs just below the bottom-right corner, clear of Cancel Auction / Buyout buttons
  grip = CreateFrame("Button", nil, ah, "BackdropTemplate")
  grip:SetSize(24, 24)
  grip:SetPoint("TOPRIGHT", ah, "BOTTOMRIGHT", 0, -2)
  grip:SetFrameLevel(ah:GetFrameLevel() + 20)
  if grip.SetBackdrop then
    grip:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8X8",
      edgeFile = "Interface\\Buttons\\WHITE8X8",
      edgeSize = 1,
    })
    grip:SetBackdropColor(0.05, 0.05, 0.06, 0.95)
    grip:SetBackdropBorderColor(1, 0.82, 0, 1)
  end
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  for _, get in ipairs({ "GetNormalTexture", "GetHighlightTexture", "GetPushedTexture" }) do
    local tex = grip[get] and grip[get](grip)
    if tex then
      tex:ClearAllPoints()
      tex:SetPoint("TOPLEFT", 3, -3)
      tex:SetPoint("BOTTOMRIGHT", -3, 3)
    end
  end
  local nt = grip:GetNormalTexture()
  if nt then
    nt:SetVertexColor(1, 0.85, 0.2)
  end
  grip:SetScript("OnMouseDown", StartSize)
  grip:SetScript("OnMouseUp", StopSize)
  grip:SetScript("OnEnter", GripTooltip)
  grip:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  grip:SetShown(not Locked())

  pcall(AddLogo)
  pcall(AddCatsToggle)
  pcall(AddAXTab)

  -- Blizzard re-places UI panels when any panel opens or closes
  if UpdateUIPanelPositions then
    hooksecurefunc("UpdateUIPanelPositions", function()
      if not ah:IsShown() then
        return
      elseif sizing then
        -- Blizzard just put it back at its default spot: keep the resize anchored
        Place(sizing.left, sizing.top)
      else
        Apply()
      end
    end)
  end
  Apply()
end

-- The terminal takes the AH window's place: on = move the game's window out of sight
-- (still open, so buying, posting and scans work), off = put it back where it was.
-- Only moves and fades it; nothing of Blizzard's is replaced.
function AX.TuckAH(on)
  Hook()
  if (on and tucked) or (not on and not tucked) then
    return tucked
  end
  if not ah then
    -- the AH's code isn't loaded yet (first open of a session): tuck it as soon as
    -- Hook finds it (its OnShow and the panel manager run Apply)
    tucked = on or nil
    return tucked
  end
  if on then
    tuckedPoints = {}
    for i = 1, ah:GetNumPoints() do
      tuckedPoints[i] = { ah:GetPoint(i) }
    end
    tucked = true
    TuckAway()
  else
    tucked = nil
    ah:SetAlpha(1)
    ah:SetClampedToScreen(true)
    ah:ClearAllPoints()
    for _, p in ipairs(tuckedPoints or {}) do
      ah:SetPoint(unpack(p))
    end
    if not (tuckedPoints and tuckedPoints[1]) and UpdateUIPanelPositions then
      pcall(UpdateUIPanelPositions, ah) -- tucked before it had a spot: Blizzard's
    end
    tuckedPoints = nil
    Apply()
  end
  return tucked
end

function AX.AHTucked()
  return tucked and true or false
end

-- The game's AH window never shows on its own: closing the terminal closes the AH
-- (Terminal/UI/Main.lua), and the window is put back only once the AH has closed.
AX.On("AUCTION_HOUSE_CLOSED", function()
  AX.TuckAH(false)
end)

AX.On("AUCTION_HOUSE_SHOW", function()
  Hook()
  if ah then
    Apply()
    C_Timer.After(0, Apply)
    C_Timer.After(0.2, function()
      pcall(PlaceAXTab)
    end)
  end
end)

-- /ax ah [reset | scale <n> | lock | filters | logo]
function AX.AHWindowCommand(rest)
  local sub, arg = (rest or ""):lower():match("^(%S*)%s*(.-)$")
  if sub == "reset" then
    Settings().ahWin = nil
    if ah then
      ah:SetScale(1)
      if defaultW then
        ah:SetSize(defaultW, defaultH)
      end
      if UpdateUIPanelPositions and ah:IsShown() then
        UpdateUIPanelPositions(ah)
      end
    end
    return AX.Print("auction house window back to Blizzard's spot and size.")
  elseif sub == "scale" and tonumber(arg) then
    if not (ah and ah:IsShown()) then
      local w = Saved() or {}
      w.s = AX.ClampAHScale(arg)
      Settings().ahWin = w
    else
      SetScale(arg)
    end
    return AX.Print(("auction house window scale %.2f."):format(AX.ClampAHScale(arg)))
  elseif sub == "filters" or sub == "cats" then
    AX.ToggleAHCategories()
    return AX.Print("category list " .. (Settings().ahCatsHidden and "hidden." or "shown."))
  elseif sub == "logo" then
    Settings().ahLogo = Settings().ahLogo == false
    if ah and ah.axLogo then
      ah.axLogo:SetShown(Settings().ahLogo ~= false)
    end
    return AX.Print("AuctionX logo on the auction house " .. (Settings().ahLogo ~= false and "on." or "off."))
  elseif sub == "lock" then
    Settings().ahLocked = not Locked() or nil
    if grip then
      grip:SetShown(not Locked())
    end
    return AX.Print("auction house window " .. (Locked() and "locked." or "unlocked: drag the top bar to move, corner grip to resize."))
  end
  local w = Saved()
  AX.Print(
    ("auction house window: %s%s, scale %.2f%s. /ax ah reset | scale <%.1f-%.1f> | lock | filters | logo"):format(
      w and w.x and "moved" or "Blizzard's spot",
      w and w.w and (", %dx%d"):format(w.w, w.h) or "",
      w and w.s or 1,
      Locked() and ", locked" or "",
      MIN_SCALE,
      MAX_SCALE
    )
  )
end
