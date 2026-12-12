-- AuctionX CraftWindow: the game's profession windows (TradeSkillFrame, CraftFrame for
-- Enchanting, ProfessionsFrame where the client has it) work while the auction house is
-- open, and can be dragged anywhere; the spot is saved.
-- The game's panel manager puts these windows in the "left" slot and the AH window in the
-- "doublewide" slot, so opening one closes the other (and closing the AH closes the
-- terminal). Taking the profession windows out of the panel manager (their own
-- UIPanelLayout attributes, the way the manager reads them) ends that: they open and close
-- like any plain window. Only attributes, hooks and points; nothing is replaced.
local _, AX = ...

AX.CRAFT_WINDOWS = { "TradeSkillFrame", "CraftFrame", "ProfessionsFrame" }

local freed = {}

local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }

-- Parts the game draws in a strata above their window (the profession book's rank bars, HIGH on a
-- MEDIUM window): once the window itself is HIGH they share its strata and land under the book
-- page (frame level 100). Found before the strata change.
local function AboveKids(f, base, out, depth)
  if depth > 8 then
    return out
  end
  for _, c in ipairs({ f:GetChildren() }) do
    if (STRATA[c:GetFrameStrata()] or 0) > base then
      out[#out + 1] = c
    end
    AboveKids(c, base, out, depth + 1)
  end
  return out
end

-- Keeps those parts over whatever they sit on.
local function Lift(list)
  for _, c in ipairs(list) do
    local p = c:GetParent()
    if p and c:GetFrameLevel() <= p:GetFrameLevel() + 10 then
      c:SetFrameLevel(math.min(p:GetFrameLevel() + 20, 9000))
    end
  end
end

local function Settings()
  local s = AX.db and AX.db.settings
  if not s then
    return {}
  end
  s.craftWin = s.craftWin or {}
  return s.craftWin
end

-- Where a profession window opens: your saved spot; else, with the terminal open, the
-- right side of the screen (the terminal sits where the game's left panels go); else the
-- game's usual left-panel spot.
local function Place(f)
  local p = Settings()[f:GetName()]
  f:ClearAllPoints()
  if p and p.point then
    f:SetPoint(p.point, UIParent, p.relPoint or p.point, p.x or 0, p.y or 0)
    return
  end
  local top = tonumber(UIParent.GetAttribute and UIParent:GetAttribute("TOP_OFFSET")) or -104
  local left = tonumber(UIParent.GetAttribute and UIParent:GetAttribute("LEFT_OFFSET")) or 0
  local term = _G.AuctionXTerminalFrame
  if term and term:IsShown() then
    f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, top)
  else
    f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", left, top)
  end
end

local function Save(f)
  local point, _, relPoint, x, y = f:GetPoint(1)
  if point then
    Settings()[f:GetName()] = { point = point, relPoint = relPoint, x = x, y = y }
  end
end

function AX.FreeCraftWindow(name)
  local f = _G[name]
  if not f or freed[f] then
    return f and freed[f] or false
  end
  freed[f] = true
  -- out of the panel manager: ShowUIPanel / HideUIPanel now just Show / Hide it, so it
  -- no longer closes the AH (nor the AH it) and the manager stops moving it
  if f.SetAttribute then
    f:SetAttribute("UIPanelLayout-defined", true)
    f:SetAttribute("UIPanelLayout-enabled", false)
    f:SetAttribute("UIPanelLayout-area", nil)
    f:SetAttribute("UIPanelLayout-pushable", nil)
    f:SetAttribute("UIPanelLayout-whileDead", nil)
  end
  -- Escape still closes it (the manager did that before)
  local listed
  for _, n in ipairs(UISpecialFrames) do
    listed = listed or n == name
  end
  if not listed then
    tinsert(UISpecialFrames, name)
  end
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  -- the terminal is HIGH: same strata, and a click brings either one to the front
  local above = AboveKids(f, STRATA[f:GetFrameStrata()] or 0, {}, 1)
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  if #above > 0 then
    Lift(above)
    f:HookScript("OnShow", function()
      Lift(above)
    end)
    f:HookScript("OnMouseDown", function()
      Lift(above)
    end)
  end
  AX.liftedKids = AX.liftedKids or {}
  AX.liftedKids[name] = above
  f:RegisterForDrag("LeftButton")
  f:HookScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  f:HookScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    if self.SetUserPlaced then
      self:SetUserPlaced(false) -- AuctionX keeps the spot, not the game's layout cache
    end
    Save(self)
  end)
  f:HookScript("OnShow", Place)
  if f:IsShown() then
    Place(f)
  end
  return true
end

local function FreeAll()
  for _, name in ipairs(AX.CRAFT_WINDOWS) do
    AX.FreeCraftWindow(name)
  end
end

-- /ax craftwin reset: back to the default spot
function AX.ResetCraftWindows()
  if AX.db and AX.db.settings then
    AX.db.settings.craftWin = nil
  end
  for _, name in ipairs(AX.CRAFT_WINDOWS) do
    local f = _G[name]
    if f and freed[f] and f:IsShown() then
      Place(f)
    end
  end
end

-- The profession UIs load on demand: ADDON_LOADED comes inside the game's LoadAddOn, before
-- it shows the window, so the window is freed before its first show.
AX.On("ADDON_LOADED", function(name)
  if name == "AuctionX" or (type(name) == "string" and name:find("^Blizzard_")) then
    FreeAll()
  end
end)
AX.On("PLAYER_LOGIN", FreeAll)
-- in case another addon loaded the UI first
AX.On("TRADE_SKILL_SHOW", FreeAll)
AX.On("CRAFT_SHOW", FreeAll)
