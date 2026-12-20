-- AuctionX: the Home page (sidebar: Market > Home), the page the window opens on
-- (2026-12-20). Static on purpose: the logo, the version and buttons to the most used
-- pages. It reads no scan data and builds no lists, so opening the window costs nothing;
-- the heavy pages (Browse lists every item) only load when you pick them.
-- AuctionX's own code.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.HomeTab
local T = {}
FI.HomeTab = T
local W = FI.Widgets
local C = FI.colors

-- the quick buttons, three to a row: { page, label }
T.LINKS = {
  { "browse", "Browse" },
  { "chart", "Chart" },
  { "post", "Post from bags" },
  { "auctions", "Auctions" },
  { "ax:crafts", "Crafts" },
  { "worth", "Net Worth" },
}
local BTN_W, BTN_H, GAP, PER_ROW = 170, 30, 12, 3

function T:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  f:Hide()
  self.frame = f

  -- everything sits in one block, centred a little above the middle
  local rows = math.ceil(#T.LINKS / PER_ROW)
  local blockW = PER_ROW * BTN_W + (PER_ROW - 1) * GAP
  local block = CreateFrame("Frame", nil, f)
  block:SetSize(blockW, 120 + 70 + rows * (BTN_H + GAP))
  block:SetPoint("CENTER", 0, 30)

  local bg = block:CreateTexture(nil, "ARTWORK")
  bg:SetTexture("Interface\\AddOns\\AuctionX\\Media\\" .. FI.LOGO_BGS[1])
  bg:SetSize(112, 112)
  bg:SetPoint("TOP")
  if bg.SetMask then bg:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask") end
  local logo = block:CreateTexture(nil, "OVERLAY")
  logo:SetTexture(FI.LOGO)
  logo:SetSize(104, 104)
  logo:SetPoint("CENTER", bg, "CENTER")
  self.logo = logo

  local title = W.Text(block, 22, C.gold)
  title:SetPoint("TOP", bg, "BOTTOM", 0, -12)
  title:SetJustifyH("CENTER")
  title:SetText("AuctionX")
  local version = W.Text(block, W.SIZE.hint, C.muted)
  version:SetPoint("TOP", title, "BOTTOM", 0, -4)
  version:SetJustifyH("CENTER")
  version:SetText("v" .. tostring(FI.version))
  self.version = version

  self.buttons = {}
  for i, link in ipairs(T.LINKS) do
    local b = W.Button(block, link[2], BTN_W, BTN_H)
    local col, row = (i - 1) % PER_ROW, math.floor((i - 1) / PER_ROW)
    b:SetPoint("TOPLEFT", block, "TOPLEFT", col * (BTN_W + GAP), -(120 + 70 + row * (BTN_H + GAP)))
    b:SetScript("OnClick", function() FI.UI:Show(link[1]) end)
    self.buttons[link[1]] = b
  end

  f.Refresh = function() end -- nothing to redraw
  return f
end
