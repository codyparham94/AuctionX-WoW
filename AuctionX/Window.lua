-- AuctionX Window: the game's auction house window never shows. The terminal
-- (Terminal/UI/Main.lua) takes its place; the game's window stays open out of sight
-- (alpha 0, off the left edge of the screen) so the AH session, buying, posting and
-- scans keep working. Only moves and fades it; nothing of Blizzard's is replaced.
local _, AX = ...

local ah -- AuctionHouseFrame, once its code has loaded
local tucked, tuckedPoints

local function TuckAway()
  ah:SetAlpha(0)
  ah:SetClampedToScreen(false)
  ah:ClearAllPoints()
  ah:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", -500, 0)
end

-- Blizzard's panel manager re-places the window on every show and whenever another
-- panel opens, so this runs after each of those.
local function Apply()
  if ah and tucked then
    TuckAway()
  end
end

local function Hook()
  if ah or not AuctionHouseFrame then
    return
  end
  ah = AuctionHouseFrame
  ah:HookScript("OnShow", function()
    Apply()
    C_Timer.After(0, Apply)
  end)
  if hooksecurefunc then
    hooksecurefunc("UpdateUIPanelPositions", function()
      if ah:IsShown() then
        Apply()
      end
    end)
  end
end

-- on = move the game's window out of sight, off = put it back where it was.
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
  end
  return tucked
end

function AX.AHTucked()
  return tucked and true or false
end

-- Closing the terminal closes the AH (Terminal/UI/Main.lua); the game's window is put
-- back only once the AH has closed.
AX.On("AUCTION_HOUSE_CLOSED", function()
  AX.TuckAH(false)
end)

AX.On("AUCTION_HOUSE_SHOW", function()
  Hook()
  if ah then
    Apply()
    C_Timer.After(0, Apply)
  end
end)
