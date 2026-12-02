-- Window.lua: makes Blizzard's auction house window movable and resizable (scale),
-- and remembers where you left it. Drag the top bar (or any empty part of the window)
-- to move, drag the gold grip just below the bottom right corner or Ctrl+scroll on the top bar to
-- resize. AuctionX panels on the AH (item page chart, stats box, post window) are
-- children of the window, so they move and scale with it.
-- /ax ah reset | /ax ah scale <0.5-1.6> | /ax ah lock
local _, AX = ...

local MIN_SCALE, MAX_SCALE = 0.5, 1.6
local ah, bar, grip
local sizing, moving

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

-- Put the window where it was saved. Blizzard's panel manager re-places it on every
-- show and whenever another panel opens, so this runs after each of those.
local function Apply()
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
  if w.x and w.y then
    Place(w.x, w.y)
  end
end

local function Save()
  local l, t = ah:GetLeft(), ah:GetTop()
  if not (l and t) then
    return
  end
  Settings().ahWin = { x = l, y = t, s = AX.ClampAHScale(ah:GetScale()) }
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

-- Resize grip: scale follows the cursor, top-left corner stays put.
local function StopSize()
  if not sizing then
    return
  end
  grip:SetScript("OnUpdate", nil)
  sizing = nil
  Save()
end

local function SizeUpdate()
  -- the button can be released off the grip (or over another window); stop then
  if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
    return StopSize()
  end
  local px = ah:GetEffectiveScale() / ah:GetScale() -- screen pixels per parent unit
  local cx = GetCursorPosition()
  local left = sizing.left * sizing.s * px
  local width = cx - left
  if width < 50 then
    return
  end
  local s = AX.ClampAHScale(width / (ah:GetWidth() * px))
  if math.abs(s - ah:GetScale()) > 0.004 then
    ah:SetScale(s)
    Place(AX.RescaleOffsets(sizing.left, sizing.top, sizing.s, s))
  end
end

local function StartSize()
  if Locked() then
    return
  end
  local l, t = ah:GetLeft(), ah:GetTop()
  if not (l and t) then
    return
  end
  sizing = { left = l, top = t, s = ah:GetScale() }
  grip:SetScript("OnUpdate", SizeUpdate)
end

local function Tooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  if Locked() then
    GameTooltip:AddLine("AuctionX: window locked (/ax ah lock to unlock)")
  else
    GameTooltip:AddLine("AuctionX: drag to move the auction house")
    GameTooltip:AddLine("Ctrl+scroll or the corner grip to resize. /ax ah reset", 1, 1, 1)
  end
  GameTooltip:Show()
end

local function Hook()
  if ah or not AuctionHouseFrame then
    return
  end
  ah = AuctionHouseFrame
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
  bar:SetScript("OnEnter", Tooltip)
  bar:SetScript("OnLeave", function()
    GameTooltip:Hide()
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
  grip:SetScript("OnEnter", Tooltip)
  grip:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  grip:SetShown(not Locked())

  -- Blizzard re-places UI panels when any panel opens or closes
  if UpdateUIPanelPositions then
    hooksecurefunc("UpdateUIPanelPositions", function()
      if not ah:IsShown() then
        return
      elseif sizing then
        -- Blizzard just put it back at its default spot: keep the resize anchored
        Place(AX.RescaleOffsets(sizing.left, sizing.top, sizing.s, ah:GetScale()))
      else
        Apply()
      end
    end)
  end
  Apply()
end

AX.On("AUCTION_HOUSE_SHOW", function()
  Hook()
  if ah then
    Apply()
    C_Timer.After(0, Apply)
  end
end)

-- /ax ah [reset | scale <n> | lock]
function AX.AHWindowCommand(rest)
  local sub, arg = (rest or ""):lower():match("^(%S*)%s*(.-)$")
  if sub == "reset" then
    Settings().ahWin = nil
    if ah then
      ah:SetScale(1)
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
  elseif sub == "lock" then
    Settings().ahLocked = not Locked() or nil
    if grip then
      grip:SetShown(not Locked())
    end
    return AX.Print("auction house window " .. (Locked() and "locked." or "unlocked: drag the top bar to move, corner grip to resize."))
  end
  local w = Saved()
  AX.Print(
    ("auction house window: %s, scale %.2f%s. /ax ah reset | scale <%.1f-%.1f> | lock"):format(
      w and w.x and "moved" or "Blizzard's spot",
      w and w.s or 1,
      Locked() and ", locked" or "",
      MIN_SCALE,
      MAX_SCALE
    )
  )
end
