-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: round button under the minimap (click to open the terminal)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal

local button

local function place()
  button:ClearAllPoints()
  local p = FI.db.minimap
  if p and p.x then
    button:SetPoint("CENTER", Minimap, "CENTER", p.x, p.y)
  else
    -- default: just below the minimap
    button:SetPoint("TOP", Minimap, "BOTTOM", 0, -6)
  end
end

local function showTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine(FI.Tr("|cffffd100AuctionX|r"))
  local realm = FI:Realm()
  local level = FI.History.IndexLevel(realm)
  if level then
    local ch = FI.History.IndexChange(realm, time(), 86400)
    GameTooltip:AddDoubleLine(FI.Tr("AuctionX Index"), FI.Tr(("%.1f  %s"):format(level, FI.ColoredPercent(ch))), 0.82, 0.82, 0.82, 1, 1, 1)
  end
  GameTooltip:AddDoubleLine(FI.Tr("Last scan"), FI.Tr(FI.Ago(realm.lastScan)), 0.82, 0.82, 0.82, 1, 1, 1)
  local packT = FI.Pack:Time(realm)
  if packT then GameTooltip:AddDoubleLine(FI.Tr("Blizzard prices"), FI.Tr(FI.Ago(packT)), 0.82, 0.82, 0.82, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(FI.Tr("Gold on your characters"))
  FI.Gold:AddToTooltip(GameTooltip, 8)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(FI.Tr("|cff9e998fClick|r open or close the terminal"), 1, 1, 1)
  GameTooltip:AddLine(FI.Tr("|cff9e998fRight-click|r your P&L"), 1, 1, 1)
  GameTooltip:AddLine(FI.Tr("|cff9e998fDrag|r move this button"), 1, 1, 1)
  GameTooltip:Show()
end

local function build()
  if button or not Minimap then return end
  button = CreateFrame("Button", "AuctionXTerminalMinimapButton", Minimap)
  button:SetSize(32, 32)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(Minimap:GetFrameLevel() + 8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetMovable(true)

  local bg = button:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(22, 22)
  bg:SetPoint("CENTER")

  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(FI.PortraitTexture())
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER")

  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(54, 54)
  border:SetPoint("TOPLEFT")

  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  button:SetScript("OnClick", function(_, mouse)
    if mouse == "RightButton" then FI.UI:Show("pnl") else FI.UI:Toggle() end
  end)
  button:SetScript("OnEnter", showTooltip)
  button:SetScript("OnLeave", GameTooltip_Hide)
  button:SetScript("OnDragStart", function(self)
    GameTooltip_Hide()
    self:SetScript("OnUpdate", function()
      local scale = Minimap:GetEffectiveScale()
      local cx, cy = GetCursorPosition()
      local mx, my = Minimap:GetCenter()
      local x, y = cx / scale - mx, cy / scale - my
      self:ClearAllPoints()
      self:SetPoint("CENTER", Minimap, "CENTER", x, y)
      FI.db.minimap = { x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
    end)
  end)
  button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

  place()
end

function FI:SetMinimapButton(show)
  FI.settings.minimapButton = show
  if show then
    build()
    if button then place(); button:Show() end
  elseif button then
    button:Hide()
  end
end

FI:On("PLAYER_LOGIN", function()
  if FI.settings.minimapButton == nil then FI.settings.minimapButton = true end
  FI:SetMinimapButton(FI.settings.minimapButton)
end)
