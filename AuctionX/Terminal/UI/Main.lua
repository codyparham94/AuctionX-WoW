-- Modified for AuctionX on 2026-12-02, 2026-12-03, 2026-12-04, 2026-12-05, 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: main window (header, sidebar, scan button, docking beside the AH)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local AX = select(2, ...) -- AuctionX: for the AX button and hiding the game's AH window
---@class AXT.UI
local UI = { tabs = {} }
FI.UI = UI
local W = FI.Widgets
local C = FI.colors

-- (at the smallest width the tabs get 890 beside the sidebar: what they're laid out for)
UI.WIDTH, UI.HEIGHT = 1200, 654
UI.MIN_W, UI.MIN_H = 1102, 614
UI.TITLE = 22 -- the title bar
UI.TOP = 60   -- title bar and header row: the sidebar and body start below this (where the game's own panels start theirs)

-- The sidebar, top to bottom: { heading, { { tab, label }, ... } }. One window: the
-- auction house pages and AuctionX's own ("ax:<key>" = AX.SelectTab(key), all shown
-- in the "ax" page: Crafts.lua and its panels) in one list.
-- Grouped by what you're doing (2026-12-07): finding deals, buying and selling,
-- crafting, then tracking your gold. The most used page of each group is on top.
UI.GROUPS = {
  { "Market", { { "overview", "Overview" }, { "chart", "Chart" }, { "deals", "Deals" }, { "ax:timed", "Timed Trades" }, { "arbitrage", "Arbitrage" },
    { "loot", "Loot" }, { "darkmoon", "Darkmoon" }, { "lab", "Lab" } } },
  { "Buy & Sell", { { "post", "Post from bags" }, { "auctions", "Auctions" }, { "ax:cart", "Cart" }, { "ax:raid", "Raid Items" },
    { "upgrades", "Gear Upgrades" }, { "disenchanting", "Disenchanting" }, { "ax:finds", "Vendor" } } },
  { "Crafting", { { "ax:crafts", "Crafts" }, { "ax:deals", "Craft Deals" }, { "craft", "Craft profit" }, { "ax:favorites", "Favorites" },
    { "ax:skillup", "Skill Up" }, { "ax:writs", "Writs" }, { "ax:crates", "Crates" } } },
  { "Money", { { "worth", "Net Worth" }, { "gains", "Gains" }, { "ax:gold", "Gold" }, { "bank", "Bank" }, { "ax:inventory", "Inventory" },
    { "pnl", "P&L" }, { "ledger", "Ledger" }, { "income", "Income" } } },
}
UI.lastAX = "ax:crafts" -- the AuctionX page /ax opens

local function savePosition(f)
  if f.docked then return end
  local left, top = f:GetLeft(), f:GetTop()
  if not left or not top then return end
  local fScale = f.GetEffectiveScale and f:GetEffectiveScale()
  local uiScale = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()
  local ratio = (fScale and fScale > 0 and uiScale) and (uiScale / fScale) or 1
  local uiLeft = (UIParent and UIParent.GetLeft and UIParent:GetLeft() or 0) * ratio
  local uiBottom = (UIParent and UIParent.GetBottom and UIParent:GetBottom() or 0) * ratio
  local spot = { point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = math.floor(left - uiLeft + 0.5), y = math.floor(top - uiBottom + 0.5) }
  FI.db.window = spot
end

local function restorePosition(f)
  f:ClearAllPoints()
  local p = FI.db.window
  if p and p.point then
    f:SetPoint(p.point, UIParent, p.relPoint, p.x, p.y)
  else
    f:SetPoint("CENTER")
  end
  f.docked = false
end

-- The round portrait: the goblin's face, drawn the way the game draws an NPC's in the
-- quest window. A gold coin shows until then, and stays if the goblin can't be drawn.
local function goblinPortrait(f)
  -- AuctionX: the AX logo, square on the portrait's center. Its dark background goes on the
  -- portrait itself, which the game already draws as a circle filling the frame's ring.
  local face = (f.GetPortrait and f:GetPortrait()) or (f.PortraitContainer and f.PortraitContainer.portrait)
  if face then
    -- on its own frame above the portrait's container: a child frame draws over its parent's
    -- textures whatever their layer, so the logo made on f hid behind the shown background
    local holder = CreateFrame("Frame", nil, f)
    holder:SetAllPoints(face)
    local base = face.GetParent and face:GetParent()
    holder:SetFrameLevel(math.max(f:GetFrameLevel(), base and base.GetFrameLevel and base:GetFrameLevel() or 0) + 5)
    local coin = holder:CreateTexture(nil, "OVERLAY", nil, 7)
    coin:SetTexture(FI.PortraitTexture())
    coin:SetPoint("CENTER", face, "CENTER", 0, 0)
    coin:SetSize(56, 56)
    if FI.PortraitTexture() == FI.LOGO then
      local function paint()
        local i = FI.settings and FI.settings.logoBg or 1
        local bg = "Interface\\AddOns\\AuctionX\\Media\\" .. (FI.LOGO_BGS[i] or FI.LOGO_BGS[1])
        if SetPortraitToTexture then
          SetPortraitToTexture(face, bg)
        else
          face:SetTexture(bg)
        end
        face:SetTexCoord(0, 1, 0, 1)
        face:SetAlpha(1)
      end
      paint()
      -- click the logo: the next background (saved)
      local hit = CreateFrame("Button", nil, f)
      hit:SetAllPoints(coin)
      hit:SetFrameLevel(holder:GetFrameLevel() + 1)
      hit:RegisterForClicks("LeftButtonUp")
      hit:SetScript("OnClick", function()
        if not FI.settings then return end
        local i = (FI.settings.logoBg or 1) % #FI.LOGO_BGS + 1
        FI.settings.logoBg = i > 1 and i or nil
        paint()
      end)
      hit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("AuctionX")
        GameTooltip:AddLine("Click to change the logo's background.", 1, 1, 1, true)
        GameTooltip:Show()
      end)
      hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    else
      face:SetAlpha(0)
    end
  end
  do return end
  if f.SetPortraitToAsset then f:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Coin_02") end
  local tex = (f.GetPortrait and f:GetPortrait()) or (f.PortraitContainer and f.PortraitContainer.portrait)
  if not tex or not SetPortraitTextureFromCreatureDisplayID then return end
  -- an invisible model loads the goblin, just to learn which look (display ID) it has
  local m = W.Goblin(f, true, nil, function(model)
    local id = model.GetDisplayInfo and model:GetDisplayInfo()
    if type(id) == "number" and id > 0 then SetPortraitTextureFromCreatureDisplayID(tex, id) end
    model:Hide()
  end)
  m:SetSize(32, 32)
  m:SetPoint("TOPLEFT")
  m:SetAlpha(0)
  m.Load()
end

local function draggable(region, f)
  region:EnableMouse(true)
  region:RegisterForDrag("LeftButton")
  region:SetScript("OnDragStart", function() f.docked = false; f:StartMoving() end)
  region:SetScript("OnDragStop", function() f:StopMovingOrSizing(); savePosition(f) end)
end

-- The window itself: the game's portrait frame (title bar, round portrait, close
-- button), or a flat box with a title on a client without it.
local function window()
  if W.HasTemplate("PortraitFrameTemplate") then
    local f = CreateFrame("Frame", "AuctionXTerminalFrame", UIParent, "PortraitFrameTemplate")
    if f.SetTitle then f:SetTitle("AuctionX") end
    goblinPortrait(f)
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    f.native = true
    return f
  end
  local f = W.Box(UIParent, { 0.06, 0.06, 0.06 }, C.border, nil, true)
  _G.AuctionXTerminalFrame = f
  W.Shadow(f)
  local title = W.Text(f, 13, C.gold)
  title:SetText(FI.Tr("AuctionX"))
  title:SetPoint("TOP", 0, -5)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 0, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  return f
end

-- ---------------------------------------------------------------------------
-- Options: a button in the title bar and the panel that drops from it (disenchanting,
-- theme, price history). AuctionX adds no price block to item tooltips (removed 2026-12-06).
-- ---------------------------------------------------------------------------
local OPT_PAD, OPT_ROW, OPT_INDENT = 12, 26, 16

-- The button (returned, for the window to place) and the panel that drops from it
local function buildOptions(f, level)
  local btn = W.Button(f, "Options", 76, 20)
  btn:SetFrameLevel(level)

  -- solid, not the see-through panel colour: it opens over the sidebar and the list
  local panel = W.Box(f, { 0.06, 0.06, 0.06 }, nil, 1)
  panel:SetFrameStrata("DIALOG")
  panel:SetPoint("TOPLEFT", btn, "BOTTOMLEFT", 0, -4)
  panel:EnableMouse(true) -- clicks on it don't fall through to the sidebar below
  panel:Hide()

  local toggles = {}
  local y, width = -OPT_PAD, 0
  local function row(region, indent)
    region:SetPoint("TOPLEFT", OPT_PAD + (indent or 0), y)
    return (indent or 0) + (region.GetStringWidth and region:GetStringWidth() or region:GetWidth() or 0)
  end
  local function toggle(label, hint, get, set, indent)
    local t = W.Toggle(panel, label, set)
    width = math.max(width, row(t, indent))
    y = y - OPT_ROW
    t.get = get
    if hint then
      t:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(type(hint) == "function" and hint() or hint, 1, 1, 1, true)
        GameTooltip:Show()
      end)
      t:HookScript("OnLeave", GameTooltip_Hide)
    end
    toggles[#toggles + 1] = t
  end

  width = math.max(width, row(W.Heading(panel, "Disenchanting")))
  y = y - 22
  toggle("I disenchant at an Arcane Salvager", function()
      local boost, n = FI.Disenchant:SalvagerBoost()
      return boost and ("Disenchant values count the Salvager's boost: %+d%% materials, measured on %d of your disenchants there."):format(math.floor((boost - 1) * 100 + 0.5), n)
        or ("The Salvager's boost isn't known yet: %d of %d disenchants there measured. Disenchant at one and AuctionX works it out; values stay normal until then."):format(n, FI.Disenchant.SALVAGER_MIN)
    end,
    function() return FI.settings.deSalvager and true or false end,
    function(on) FI.settings.deSalvager = on; FI.Disenchant:ForgetCache(); FI.Deals:Run() end)
  y = y - 8
  width = math.max(width, row(W.Heading(panel, "Theme")))
  y = y - 24
  local themes = {}
  for _, t in ipairs(FI.THEMES) do themes[#themes + 1] = { FI.ThemeLabel(t), t.key } end
  local themeChoice = W.Dropdown(panel, themes, function(key) FI.ApplyTheme(key, true) end, 180)
  width = math.max(width, row(themeChoice))
  y = y - 34
  width = math.max(width, row(W.Heading(panel, "Price History")))
  y = y - 22
  toggle("Import Auctionator's history at login", function()
      if not FI.Import:Available() then return "Auctionator isn't loaded. With it installed, AuctionX adds every day of prices it remembers to your charts." end
      local last = FI.db.lastImport
      return "Adds every day of prices Auctionator remembers to your charts, never over a day you scanned yourself."
        .. (last and ("\n\nLast import: %s."):format(FI.Ago(last)) or "")
    end,
    function() return FI.settings.importAuctionator ~= false end,
    function(on) FI.settings.importAuctionator = on end)
  local function action(label, hint, onClick)
    local b = W.Button(panel, label, nil, 20)
    width = math.max(width, row(b))
    y = y - 26
    b:SetScript("OnClick", onClick)
    b:HookScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(hint, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    b:HookScript("OnLeave", GameTooltip_Hide)
  end
  action("Import from Auctionator now", "Reads Auctionator's price history again, every item (/axt import).",
    function() FI.Import:Run(true) end)
  panel:SetSize(math.ceil(width) + OPT_PAD * 2, -y + OPT_PAD - 2)

  -- shows what's saved each time it opens (a slash command may have changed it)
  panel:SetScript("OnShow", function()
    for _, t in ipairs(toggles) do t:SetOn(t.get()) end
    themeChoice:Select(FI.Theme().key)
  end)
  btn:SetScript("OnClick", function() panel:SetShown(not panel:IsShown()) end)
  btn.panel = panel
  return btn
end

-- "/axt options": the window with the options panel open
function UI:ShowOptions()
  self:Show()
  if self.optionsButton then self.optionsButton.panel:Show() end
end

function UI:Build()
  if self.frame then return self.frame end
  local f = window()
  f.isPanel = true
  self.frame = f
  -- saved size, never bigger than the screen
  local size = FI.db.size or {}
  local maxW, maxH = UIParent:GetWidth() or self.WIDTH, UIParent:GetHeight() or self.HEIGHT
  local w = math.max(self.MIN_W, math.min(size.w or self.WIDTH, maxW - 20))
  local h = math.max(self.MIN_H, math.min(size.h or self.HEIGHT, maxH - 20))
  f:SetSize(w, h)
  f:SetScale(FI.db.scale or 1)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(self.MIN_W, self.MIN_H, 2400, 1500)
  elseif f.SetMinResize then
    f:SetMinResize(self.MIN_W, self.MIN_H)
  end
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:Hide()
  tinsert(UISpecialFrames, "AuctionXTerminalFrame") -- Escape closes it

  -- Drag by the title bar (left of the close button) or any empty part of the header row
  local titleBar = CreateFrame("Frame", nil, f)
  titleBar:SetPoint("TOPLEFT", f.native and 56 or 0, 0)
  titleBar:SetPoint("TOPRIGHT", -28, 0)
  titleBar:SetHeight(self.TITLE)
  draggable(titleBar, f)

  -- "Update available" in the title bar, left of the close button, when a guildmate
  -- runs a newer AuctionX (Sync.lua); hover for how to update
  local upd = CreateFrame("Frame", nil, f)
  upd:SetPoint("TOPRIGHT", f, "TOPRIGHT", -100, -3)
  upd:SetSize(170, 16)
  upd:SetFrameLevel(titleBar:GetFrameLevel() + 2)
  local updText = W.Text(upd, 11, C.up)
  if W.win95 then updText.raw = true; updText:SetTextColor(1, 1, 0) end -- (on the navy title bar)
  updText:SetPoint("RIGHT")
  updText:SetJustifyH("RIGHT")
  upd.text = updText
  upd:EnableMouse(true)
  upd:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine(self.text:GetText() or "")
    GameTooltip:AddLine(("A guildmate runs a newer AuctionX (you have %s)."):format(FI.version or "?"), 1, 1, 1, true)
    GameTooltip:AddLine("Update it with your addon manager (CurseForge app, WowUp), then /reload.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  upd:SetScript("OnLeave", GameTooltip_Hide)
  upd:Hide()
  self.updateNote = upd

  -- What sits in the title bar goes above the game's own pieces of it: the game's frame
  -- draws its border and title strip from child frames with high levels of their own.
  local top = titleBar:GetFrameLevel() + 2
  for _, key in ipairs({ "NineSlice", "TitleContainer", "CloseButton" }) do
    local part = f[key]
    if part and part.GetFrameLevel then top = math.max(top, part:GetFrameLevel() + 1) end
  end
  local options = buildOptions(f, top)
  options:SetPoint("TOPLEFT", f, "TOPLEFT", f.native and 62 or 8, -1)
  self.optionsButton = options

  -- AuctionX: Back / Forward under Options, through the pages (and charted items) you
  -- went to, like a browser (UI:Note, UI:Go)
  local back = W.Button(f, "<", 26, 20)
  back:SetFrameLevel(top)
  back:SetPoint("TOPRIGHT", options, "BOTTOM", -2, -4) -- the pair centred under Options
  back:SetScript("OnClick", function() UI:Go(-1) end)
  local fwd = W.Button(f, ">", 26, 20)
  fwd:SetFrameLevel(top)
  fwd:SetPoint("LEFT", back, "RIGHT", 4, 0)
  fwd:SetScript("OnClick", function() UI:Go(1) end)
  self.backBtn, self.fwdBtn = back, fwd
  self:DrawNav()

  -- AuctionX: your gold, in the title bar right of Options and level with it, in the
  -- game's coin icons. It sits on its own frame at the button's level so the title
  -- strip doesn't cover it, and hides when the window is too narrow to fit it left of
  -- the centred title.
  local goldHolder = CreateFrame("Frame", nil, f)
  goldHolder:SetFrameLevel(top)
  goldHolder:SetPoint("LEFT", options, "RIGHT", 10, 0)
  goldHolder:SetSize(1, 20)
  local gold = W.Text(goldHolder, 13, C.text, true)
  gold:SetPoint("LEFT")
  gold:SetJustifyH("LEFT")
  local titleText = (f.TitleContainer and f.TitleContainer.TitleText) or f.TitleText
  local function fitGold()
    local tw = titleText and titleText.GetStringWidth and titleText:GetStringWidth() or 60
    local room = (f:GetWidth() or 0) / 2 - tw / 2 - ((f.native and 62 or 8) + options:GetWidth() + 10) - 12
    goldHolder:SetShown((gold:GetStringWidth() or 0) <= room)
  end
  local function drawGold()
    local m = GetMoney and GetMoney() or 0
    gold:SetText(GetCoinTextureString and GetCoinTextureString(m) or FI.Coins(m))
    fitGold()
  end
  drawGold()
  local goldEvents = CreateFrame("Frame", nil, f)
  goldEvents:RegisterEvent("PLAYER_MONEY")
  goldEvents:SetScript("OnEvent", drawGold)
  f:HookScript("OnShow", drawGold)
  f:HookScript("OnSizeChanged", fitGold)
  self.goldText = gold

  -- AuctionX: Refresh, left of the close button: pulls in AuctionX's newest prices,
  -- reads your auctions again at the AH and redraws the open tab. On the Chart page at the
  -- AH it also asks for the item's live listings (one search; the page redraws when they come).
  local refresh = W.Button(f, "Refresh", 64, 20)
  refresh:SetFrameLevel(top)
  refresh:SetPoint("TOPRIGHT", f, "TOPRIGHT", -30, -1)
  refresh:SetScript("OnClick", function()
    local chart = FI.ChartTab
    if FI.ahOpen and UI.current == "chart" and chart and chart.itemID and FI.Ladder then
      local sent, why = FI.Ladder:Load(chart.itemID)
      if not sent and why == "busy" then FI:Print("The Auction House is busy: click Refresh again in a moment.") end
    end
    if FI.AXHistory then FI.AXHistory:Run() end
    if FI.ahOpen and FI.Auctions then FI.Auctions:Query() end
    FI.History.cache = nil
    UI:Relayout()
  end)
  refresh:HookScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Refresh")
    GameTooltip:AddLine("Pulls in AuctionX's newest prices, reads your auctions again at the Auction House and redraws this tab. On the Chart page at the Auction House it also loads the item's live listings.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  refresh:HookScript("OnLeave", GameTooltip_Hide)
  self.refreshButton = refresh

  -- Sell, left of Refresh: opens Post from bags
  local sell = W.Button(f, "Sell", 48, 20)
  sell:SetFrameLevel(top)
  sell:SetPoint("RIGHT", refresh, "LEFT", -4, 0)
  sell:SetScript("OnClick", function() UI:Show("post") end)
  sell:HookScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Sell")
    GameTooltip:AddLine("Opens Post from bags: tick what to sell and click Post.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  sell:HookScript("OnLeave", GameTooltip_Hide)
  self.sellButton = sell

  -- The sidebar, down the left side: which tab to show
  if type(FI.db.sidebarFolded) ~= "table" then FI.db.sidebarFolded = {} end
  local side = W.Sidebar(f, self.GROUPS, function(tab) UI:Show(tab) end, FI.db.sidebarFolded)
  local edge = f.native and 4 or W.win95 and 3 or 1
  side:SetPoint("TOPLEFT", edge, -self.TOP)
  side:SetPoint("BOTTOMLEFT", edge, edge)
  self.sidebar = side
  self.tabLabels = {}
  for _, group in ipairs(self.GROUPS) do
    for _, entry in ipairs(group[2]) do self.tabLabels[entry[1]] = entry[2] end
  end

  -- The body, beside it: the game's dark inset panel; every screen fills it
  local body
  if f.native and W.HasTemplate("InsetFrameTemplate") then
    body = CreateFrame("Frame", nil, f, "InsetFrameTemplate")
    body:SetPoint("TOPLEFT", side, "TOPRIGHT", 4, 0)
    body:SetPoint("BOTTOMRIGHT", -6, 4)
  else
    body = CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", side, "TOPRIGHT", 1, 0)
    body:SetPoint("BOTTOMRIGHT", W.win95 and -3 or -1, W.win95 and 3 or 1)
  end
  body.isPanel = true
  self.body = body

  -- The addon's version, small and grey at the bottom of the sidebar
  local verText = W.Text(side, W.SIZE.hint, C.muted)
  verText:SetPoint("BOTTOMLEFT", 9, 8)
  local version = FI.version or "dev"
  verText:SetText(FI.Tr(version:match("^%d") and ("v" .. version) or version))

  -- Header row: scan status, market picker and scan button, on the right
  local head = CreateFrame("Frame", nil, f)
  head:SetPoint("TOPLEFT", f.native and 58 or 8, -self.TITLE)
  head:SetPoint("TOPRIGHT", -8, -self.TITLE)
  head:SetHeight(self.TOP - self.TITLE)
  draggable(head, f)

  local scan = W.Button(head, "Scan AH", 104, 30, "gold")
  scan:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", 0, 6)
  scan:SetScript("OnClick", function() FI.Scanner:Start(true) end)
  self.scanButton = scan

  -- which auction house's prices the tabs show: yours, or the neutral one (Booty Bay)
  local market = W.Dropdown(head, {
    { FI:MarketName("home"), "home" },
    { "Neutral AH (Booty Bay)", "neutral" },
  }, function(v) FI:SetMarket(v) end, 184)
  market:SetPoint("RIGHT", scan, "LEFT", -12, 0)
  market:Select(FI.market)
  if market.HookScript then
    market:HookScript("OnEnter", function(b)
      GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(FI.Tr("Which auction house's prices to show"))
      GameTooltip:AddLine(FI.Tr("Your faction's AH and the neutral one (Booty Bay, Gadgetzan, Everlook) are separate markets with their own prices. Scans are kept apart; at a neutral AH this switches by itself."), 1, 1, 1, true)
      GameTooltip:AddLine(FI.Tr("Your P&L, recipes, watchlist and the leaderboard are the same in both."), 0.7, 0.7, 0.7, true)
      GameTooltip:Show()
    end)
    market:HookScript("OnLeave", GameTooltip_Hide)
  end
  self.marketChoice = market

  -- AuctionX: find any item, its chart opens (suggestions drop down as you type)
  local find = W.EditBox(head, 260, "Search items")
  find:SetPoint("LEFT", head, "LEFT", 150, 0)
  local function open(id)
    find:SetText("")
    find:ClearFocus()
    UI:ShowItem(id)
  end
  find:SetScript("OnEnterPressed", function(self)
    local id = FI:FindItem(self:GetText())
    if id then open(id) else FI:Print("Couldn't find \"%s\".", self:GetText()) end
  end)
  W.Suggest(find, function(text, n) return FI:MatchItems(text, n) end, open)
  self.findBox = find

  local status = W.Text(head, 11, C.muted)
  status:SetPoint("RIGHT", market, "LEFT", -12, 0)
  status:SetPoint("LEFT", find, "RIGHT", 24, 0) -- cut short before it runs off the row
  status:SetJustifyH("RIGHT")
  status:SetWordWrap(false)
  self.status = status
  local dot = W.Tex(head, C.up)
  dot:SetSize(7, 7)
  dot:SetPoint("RIGHT", status, "LEFT", -6, 0)
  self.statusDot = dot

  -- AuctionX: every page is built on its own: if one fails, the error is reported (chat
  -- and the error frame) and that page shows the error, while the other pages and the
  -- sidebar still work. One broken page used to stop the rest of the window building.
  local function page(key, mod)
    local ok, frame = pcall(function() return mod and mod:Build(body) end)
    if ok and frame then
      self.tabs[key] = frame
      return
    end
    local err = ok and "the page made no frame" or frame
    geterrorhandler()(err)
    FI:Print("The %s page failed to build: %s", key, tostring(err))
    -- whatever the page made before it failed stays hidden
    if type(mod) == "table" and type(mod.frame) == "table" and mod.frame.Hide then mod.frame:Hide() end
    local t = CreateFrame("Frame", nil, body)
    t:SetAllPoints()
    t:Hide()
    t.note = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t.note:SetPoint("CENTER")
    t.note:SetWidth(600)
    t.note:SetText("AuctionX page error: " .. tostring(err))
    self.tabs[key] = t
  end
  page("overview", FI.OverviewTab)
  page("chart", FI.ChartTab)
  page("deals", FI.DealsTab)
  page("lab", FI.LabTab)
  page("loot", FI.LootTab)
  page("pnl", FI.PnLTab)
  page("craft", FI.CraftTab)
  page("auctions", FI.AuctionsTab)
  -- AuctionX's own windows shown inside a tab: dock(tab) moves one in, dock(nil)
  -- gives it back when the tab hides
  local function hostTab(dock, missing)
    local t = CreateFrame("Frame", nil, body)
    t:SetAllPoints()
    t.note = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t.note:SetPoint("CENTER")
    t.note:SetWidth(600)
    t.note:SetText(missing)
    function t.Refresh()
      -- an error shows on the page (and in the error frame) instead of a blank page
      local ok, shown = pcall(function() return AX[dock] and AX[dock](t) end)
      if not ok then
        geterrorhandler()(shown)
        t.note:SetText("AuctionX page error: " .. tostring(shown))
      else
        t.note:SetText(missing)
      end
      t.note:SetShown(not (ok and shown))
    end
    t:SetScript("OnHide", function() if AX[dock] then AX[dock](nil) end end)
    return t
  end
  self.tabs.ax = hostTab("CraftsDock", "AuctionX's recipe data is missing.")
  page("post", FI.PostTab)
  page("worth", FI.PortfolioTab)
  page("gains", FI.GainsTab)
  page("bank", FI.BankTab)
  page("upgrades", FI.UpgradesTab)
  page("disenchanting", FI.DisenchantingTab)
  page("ledger", FI.LedgerTab)
  page("arbitrage", FI.ArbitrageTab)
  page("darkmoon", FI.DarkmoonTab)
  page("income", FI.IncomeTab)

  -- The game's open and close sounds. f.quiet skips them when the window opens and
  -- closes along with the Auction House, which plays its own.
  f:HookScript("OnShow", function()
    UI.opened = true -- (Ledger keeps the P&L worked out ahead from now on)
    if not f.quiet then W.Sound("IG_CHARACTER_INFO_OPEN") end
    f.quiet = nil
    UI:UpdateStatus()
    -- AuctionX: one window at the AH: the terminal hides the game's while it shows
    if FI.ahOpen and FI.settings.dock and AX.TuckAH then AX.TuckAH(true) end
  end)
  f:HookScript("OnHide", function()
    if not f.quiet then W.Sound("IG_CHARACTER_INFO_CLOSE") end
    f.quiet = nil
    -- AuctionX: the game's AH window never shows: closing the terminal closes the AH
    -- (Window.lua puts the game's window back once it has closed)
    if FI.ahOpen and FI.settings.dock and AX.AHTucked and AX.AHTucked() then
      if C_AuctionHouse and C_AuctionHouse.CloseAuctionHouse then
        C_AuctionHouse.CloseAuctionHouse()
      elseif CloseAuctionHouse then
        CloseAuctionHouse()
      end
    elseif AX.TuckAH then
      AX.TuckAH(false)
    end
  end)
  -- refresh the status line every few seconds (cooldown countdown)
  f.elapsed = 0
  f:SetScript("OnUpdate", function(self, e)
    self.elapsed = self.elapsed + e
    if self.elapsed > 1 then self.elapsed = 0; UI:UpdateStatus() end
  end)

  -- resize grip, bottom-right corner
  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetFrameLevel(f:GetFrameLevel() + 20)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    FI.db.size = { w = math.floor(f:GetWidth() + 0.5), h = math.floor(f:GetHeight() + 0.5) }
    savePosition(f)
    UI:Relayout()
  end)
  grip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(FI.Tr("Drag to resize"))
    GameTooltip:AddLine(FI.Tr("|cff9e998f/axt scale 0.9 makes everything smaller|r"), 1, 1, 1)
    GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", GameTooltip_Hide)
  -- redraw while resizing (charts and columns depend on the size)
  f:SetScript("OnSizeChanged", function() FI:Debounce("relayout", 0.1, function() UI:Relayout() end) end)

  restorePosition(f)
  -- The Overview is the tab until another is picked. Not drawn here: every way in
  -- (/axt, the minimap button, an item's chart, the AH) goes on to UI:Show, which draws
  -- the tab it shows (the Overview was drawn twice on the first open).
  self.current = "overview"
  self:Tab("overview"):Show()
  self.sidebar:Select("overview")
  return f
end

function UI:UpdateStatus()
  if not self.frame then return end
  local S = FI.Scanner
  local realm = FI:Realm()
  local text, color
  if S.state == "waiting" then
    text, color = "Waiting for the Auction House...", C.gold
  elseif S.state == "processing" then
    text, color = ("Scanning %d%%"):format(math.floor((S:Progress() or 0) * 100)), C.gold
  elseif (realm.lastScan or 0) == 0 and FI.Pack:Time(realm) then
    text, color = "Blizzard prices from " .. FI.Ago(FI.Pack:Time(realm)), C.muted
  elseif FI.market == "neutral" and (realm.lastScan or 0) == 0 then
    text, color = "No Booty Bay scans yet: scan at a neutral AH", C.gold
  else
    local scans = realm.scans or 0
    local shared = realm.lastShared
    if shared and shared.t == realm.lastScan then
      text = ("Scanned %s by %s"):format(FI.Ago(realm.lastScan), shared.from)
    else
      text = ("Scanned %s  ·  %d scans"):format(FI.Ago(realm.lastScan), scans)
    end
    local q = FI.Sync and FI.Sync:QueueLength() or 0
    if q > 0 then text = text .. "  ·  sharing" end
    color = (realm.lastScan > 0 and time() - realm.lastScan < 3600) and C.up or C.muted
  end
  self.status:SetText(FI.Tr(text))
  self.statusDot:SetColorTexture(color[1], color[2], color[3], 1)
  local newer = FI.Sync and FI.Sync:UpdateAvailable()
  if newer then self.updateNote.text:SetText(FI.Tr(("Update available: %s"):format(newer))) end
  self.updateNote:SetShown(newer ~= nil)
  -- the dot sits just left of the text, however long it is
  local w = math.min(self.status:GetStringWidth() or 0, self.status:GetWidth() or 0)
  self.statusDot:ClearAllPoints()
  self.statusDot:SetPoint("RIGHT", self.status, "RIGHT", -(w + 6), 0)

  local b = self.scanButton
  if S.state ~= "idle" then
    b:SetLabel("Scanning")
    b:Disable()
  elseif not FI.ahOpen then
    b:SetLabel("Scan AH")
    b:Disable()
  else
    local left = S:CooldownLeft()
    if left > 0 then
      b:SetLabel(("Scan in %d:%02d"):format(math.floor(left / 60), left % 60))
      b:Disable()
    else
      b:SetLabel("Full scan ready")
      b:Enable()
    end
  end
end

-- Redraw the current tab at the window's new size
function UI:Relayout()
  if not self.frame or not self.frame:IsShown() then return end
  local t = self:Page()
  if t and t.Refresh then t:Refresh() end
end

function UI:SetScale(scale)
  FI.db.scale = scale
  if self.frame then self.frame:SetScale(scale) end
end

function UI:ResetSize()
  FI.db.size, FI.db.scale, FI.db.window = nil, nil, nil
  if self.frame then
    self.frame:SetScale(1)
    self.frame:SetSize(math.min(self.WIDTH, (UIParent:GetWidth() or self.WIDTH) - 20), math.min(self.HEIGHT, (UIParent:GetHeight() or self.HEIGHT) - 20))
    restorePosition(self.frame)
  end
end

-- The page frame showing `tab` ("ax:<key>" pages all live in the "ax" page)
function UI:Page(tab)
  tab = tab or self.current
  return tab and self.tabs[tab:match("^ax:") and "ax" or tab]
end

function UI:Show(tab, noOpen)
  self:Build()
  tab = tab or self.current or "overview"
  local axKey = tab:match("^ax:(.+)")
  self.current = tab
  if axKey then self.lastAX = tab end
  local page = self:Page(tab)
  for _, t in pairs(self.tabs) do t:SetShown(t == page) end
  self.sidebar:Select(tab)
  if not noOpen then self.frame:Show() end
  if page and page.Refresh then
    local ok, err = pcall(page.Refresh, page)
    if not ok then geterrorhandler()(err) end
  end
  if axKey and AX.SelectTab then
    local ok, err = pcall(AX.SelectTab, axKey)
    if not ok then geterrorhandler()(err) end
  end
  -- a page built just now gets the theme's tint too (Theme.lua)
  if FI.PaintArt then FI.PaintArt(self.frame) end
  self:Note(tab)
end

-- History for Back / Forward: { tab, item } (item = the Chart's item), at most 50
UI.hist, UI.histI = {}, 0
function UI:Note(tab)
  if self.navigating then return end
  local e = { tab = tab, item = tab == "chart" and FI.ChartTab and FI.ChartTab.itemID or nil }
  local cur = self.hist[self.histI]
  if cur and cur.tab == e.tab and cur.item == e.item then return end
  for i = #self.hist, self.histI + 1, -1 do self.hist[i] = nil end
  self.hist[#self.hist + 1] = e
  if #self.hist > 50 then table.remove(self.hist, 1) end
  self.histI = #self.hist
  self:DrawNav()
end

function UI:Go(step)
  local e = self.hist[self.histI + step]
  if not e then return end
  self.histI = self.histI + step
  self.navigating = true
  if e.item then FI.ChartTab:SetItem(e.item) end
  local ok, err = pcall(self.Show, self, e.tab)
  self.navigating = false
  if not ok then geterrorhandler()(err) end
  self:DrawNav()
end

function UI:DrawNav()
  if not self.backBtn then return end
  if self.histI > 1 then self.backBtn:Enable() else self.backBtn:Disable() end
  if self.histI < #self.hist then self.fwdBtn:Enable() else self.fwdBtn:Disable() end
end

function UI:Toggle()
  self:Build()
  if self.frame:IsShown() then self.frame:Hide() else self:Show() end
end

-- /ax: open on the last AuctionX page, or close if one shows already
function UI:ToggleAX()
  self:Build()
  if self.frame:IsShown() and (self.current or ""):match("^ax:") then return self.frame:Hide() end
  self:Show(self.lastAX)
end

---A tab's frame (every page is built with the window)
function UI:Tab(name)
  self:Build()
  return self.tabs[name]
end

function UI:ShowItem(itemID)
  self:Build()
  self:Tab("chart")
  if itemID then FI.ChartTab:SetItem(itemID) end
  self:Show("chart")
end

-- Open beside the Auction House when it opens; go back to the saved spot when it closes
local function ahFrame()
  return _G.AuctionHouseFrame or _G.AuctionFrame
end

FI:On("FI_AH_OPEN", function()
  if not FI.settings.dock then return end
  local f = UI:Build()
  local ah = ahFrame()
  -- AuctionX: the terminal takes the game's AH window's place, and that window is
  -- moved out of sight while the terminal shows (AX.TuckAH, Window.lua). The AH stays
  -- open behind it, so buying, posting and scanning work as before.
  if ah and ah:GetLeft() and ah:GetTop() then
    local k = ah:GetEffectiveScale() / f:GetEffectiveScale()
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", ah:GetLeft() * k, ah:GetTop() * k)
    f.docked = true
  end
  if not f:IsShown() then f.quiet = true end -- the AH plays its own sound
  UI:Show()
  if AX.TuckAH then AX.TuckAH(true) end
end)

FI:On("FI_AH_CLOSED", function()
  if UI.frame and UI.frame.docked then
    if UI.frame:IsShown() then UI.frame.quiet = true end
    UI.frame:Hide()
    restorePosition(UI.frame)
  end
  UI:UpdateStatus()
end)

FI:On("FI_SCAN_STATE", function() UI:UpdateStatus() end)
-- progress comes every frame of a scan: redraw the status only when the % changes
local lastPct
FI:On("FI_SCAN_PROGRESS", function(_, done, total)
  local pct = (total and total > 0) and math.floor((done or 0) / total * 100) or 0
  if pct ~= lastPct then lastPct = pct; UI:UpdateStatus() end
end)

for _, e in ipairs({ "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED" }) do
  FI:On(e, function()
    if e == "FI_MARKET_CHANGED" then UI:UpdateStatus(); if UI.marketChoice then UI.marketChoice:Select(FI.market) end end
    -- several guildmates' scans (or an import and a scan) can land together: one redraw
    FI:Debounce("mainRefresh", 0.3, function()
      local page = UI.frame and UI.frame:IsShown() and UI:Page()
      if page and page.Refresh then page:Refresh() end
    end)
  end)
end

-- ---------------------------------------------------------------------------
-- Layout check (/axt layout): opens every tab and view at the smallest window size
-- and lists anything that sticks out of the panel it sits in (a row of buttons that
-- grew too wide, text running off an edge) or lies on top of something else.

-- the game's own parts of the window and inset: not ours to check
local SKIP = { NineSlice = true, PortraitContainer = true, CloseButton = true, TitleContainer = true, Bg = true, TopTileStreaks = true }
local CONTROL = { Button = true, CheckButton = true, EditBox = true, DropdownButton = true }
local TOL = 2 -- pixels of slack before something counts

local function plain(text)
  return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("\n", " "))
end

local function textOf(o)
  local t = o.GetText and o:GetText()
  if type(t) == "string" and t:find("%S") then
    t = plain(t)
    return #t > 30 and (t:sub(1, 28) .. "...") or t
  end
end

-- a readable name: its own text, else the first few texts inside it
local function describe(o)
  local t = textOf(o)
  if t then return '"' .. t .. '"' end
  local parts = {}
  local function look(x, depth)
    if #parts >= 3 or not x:IsVisible() then return end
    local xt = x ~= o and textOf(x)
    if xt then parts[#parts + 1] = '"' .. xt .. '"'; return end
    if depth > 3 or not x.GetChildren then return end
    for _, r in ipairs({ x:GetRegions() }) do
      local rt = r:GetObjectType() == "FontString" and textOf(r)
      if rt and #parts < 3 then parts[#parts + 1] = '"' .. rt .. '"' end
    end
    for _, c in ipairs({ x:GetChildren() }) do look(c, depth + 1) end
  end
  look(o, 0)
  if #parts > 0 then return "the group with " .. table.concat(parts, ", ") end
  return "a " .. o:GetObjectType():lower()
end

-- where it draws on screen; for text, just the text itself (not its whole box)
local function rectOf(o)
  local l, b, w, h = o:GetRect()
  if not l or not w or w < 1 or not h or h < 1 then return nil end
  if o:GetObjectType() == "FontString" then
    local sw = math.min(o:GetStringWidth() or w, w)
    local sh = math.min(o:GetStringHeight() or h, h)
    local jh, jv = o:GetJustifyH(), o:GetJustifyV()
    if jh == "RIGHT" then l = l + w - sw elseif jh == "CENTER" then l = l + (w - sw) / 2 end
    if jv == "TOP" then b = b + h - sh elseif jv ~= "BOTTOM" then b = b + (h - sh) / 2 end
    w, h = sw, sh
  end
  return { l = l, r = l + w, b = b, t = b + h }
end

local function isAncestor(a, b)
  local p = b:GetParent()
  while p do
    if p == a then return true end
    p = p:GetParent()
  end
  return false
end

-- everything to check: controls and text (and panels, which must sit in their own panel)
local function collect(o, panel, items)
  if not o:IsVisible() then return end
  if o.GetEffectiveAlpha and o:GetEffectiveAlpha() < 0.05 then return end
  local kind = o:GetObjectType()
  local isText = kind == "FontString"
  if CONTROL[kind] or (isText and textOf(o)) or (o.isPanel and panel) then
    local r = rectOf(o)
    if r then items[#items + 1] = { o = o, r = r, panel = panel, text = isText, box = o.isPanel and not CONTROL[kind] } end
  end
  if isText or not o.GetChildren then return end
  if o.native and not o.isPanel then return end -- the game's widgets look after their own insides
  local inner = (o.isPanel or (o.DoesClipChildren and o:DoesClipChildren())) and o or panel
  for _, r in ipairs({ o:GetRegions() }) do
    if r:GetObjectType() == "FontString" then collect(r, inner, items) end
  end
  for _, c in ipairs({ o:GetChildren() }) do
    local skip = false
    for k in pairs(SKIP) do if o[k] == c then skip = true end end
    if not skip then collect(c, inner, items) end
  end
end

local function overlaps(a, b)
  return math.min(a.r, b.r) - math.max(a.l, b.l) > TOL and math.min(a.t, b.t) - math.max(a.b, b.b) > TOL
end

-- What's wrong in the window as it is now: a list of sentences
function UI:FindLayoutProblems(root)
  root = root or self.frame
  local items, out, seen = {}, {}, {}
  collect(root, nil, items)
  local function add(msg)
    if not seen[msg] then seen[msg] = true; out[#out + 1] = msg end
  end
  for _, it in ipairs(items) do
    local pr = it.panel and rectOf(it.panel)
    if pr then
      local r, sides = it.r, {}
      if r.l < pr.l - TOL then sides[#sides + 1] = ("%dpx on the left"):format(pr.l - r.l) end
      if r.r > pr.r + TOL then sides[#sides + 1] = ("%dpx on the right"):format(r.r - pr.r) end
      if r.t > pr.t + TOL then sides[#sides + 1] = ("%dpx at the top"):format(r.t - pr.t) end
      if r.b < pr.b - TOL then sides[#sides + 1] = ("%dpx at the bottom"):format(pr.b - r.b) end
      if #sides > 0 then add(describe(it.o) .. " sticks out of its panel by " .. table.concat(sides, " and ")) end
    end
  end
  for i = 1, #items do
    local a = items[i]
    for j = i + 1, #items do
      local b = items[j]
      -- text only clashes with text in the same row or group; controls with anything
      if not a.box and not b.box and (not (a.text and b.text) or a.o:GetParent() == b.o:GetParent())
        and overlaps(a.r, b.r) and not isAncestor(a.o, b.o) and not isAncestor(b.o, a.o) then
        add(describe(a.o) .. " overlaps " .. describe(b.o))
      end
    end
  end
  return out
end

local CHECKS = {
  { "overview" }, { "deals", "Deals", function(v) FI.DealsTab.view = v end }, { "deals", "Resets", function(v) FI.DealsTab.view = v end }, { "arbitrage" }, { "darkmoon" },
  { "lab", "Weekly flip", function(v) FI.LabTab.strategy = "weekly" end }, { "lab", "Buy the dip", function(v) FI.LabTab.strategy = "dip" end },
  { "loot" },
  { "chart", "Chart", function(v) FI.ChartTab.view = v end }, { "chart", "Profile", function(v) FI.ChartTab.view = v end },
  { "craft", "Overview", function(v) FI.CraftTab.view = v end }, { "craft", "Recipes", function(v) FI.CraftTab.view = v end },
  { "pnl", "Summary", function(v) FI.PnLTab.view = v end }, { "pnl", "Positions", function(v) FI.PnLTab.view = v end },
  { "ledger", "Trades", function(v) FI.LedgerTab.view = v end }, { "ledger", "By item", function(v) FI.LedgerTab.view = v end },
  { "auctions" }, { "disenchanting" }, { "worth", "Characters", function(v) FI.PortfolioTab.view = v end }, { "worth", "Holdings", function(v) FI.PortfolioTab.view = v end },
  { "gains" }, { "bank" },
  { "income", "Income", function(v) FI.IncomeTab.view = v end }, { "income", "Trades", function(v) FI.IncomeTab.view = v end },
  { "income", "Players", function(v) FI.IncomeTab.view = v end }, { "income", "Week", function(v) FI.IncomeTab.view = v end },
}

function UI:CheckLayout()
  if self.checking then return end
  self.checking = true
  self:Build()
  local f = self.frame
  local w, h, tab = f:GetWidth(), f:GetHeight(), self.current
  local views = { craft = FI.CraftTab.view, pnl = FI.PnLTab.view, ledger = FI.LedgerTab.view,
    lab = FI.LabTab.strategy, chart = FI.ChartTab.view, deals = FI.DealsTab.view, worth = FI.PortfolioTab.view, income = FI.IncomeTab.view }
  FI:Print("Checking the layout of every tab at the smallest window size...")
  self:Show(tab)
  f:SetSize(self.MIN_W, self.MIN_H)
  local found, n, i = {}, 0, 0
  local function finish()
    FI.CraftTab.view, FI.PnLTab.view, FI.LedgerTab.view = views.craft, views.pnl, views.ledger
    FI.LabTab.strategy, FI.ChartTab.view, FI.DealsTab.view, FI.PortfolioTab.view = views.lab, views.chart, views.deals, views.worth
    FI.IncomeTab.view = views.income
    f:SetSize(w, h)
    self:Show(tab)
    self.checking = nil
    if n == 0 then
      FI:Print("Layout check: everything fits on all %d views.", #CHECKS)
      return
    end
    FI:Print("Layout check: %d problem%s.", n, n == 1 and "" or "s")
    for _, line in ipairs(found) do DEFAULT_CHAT_FRAME:AddMessage("  " .. line) end
  end
  local function step()
    i = i + 1
    local c = CHECKS[i]
    if not c then return finish() end
    if c[3] then c[3](c[2]) end
    self:Show(c[1])
    -- give resizes and redraws a moment to settle before measuring
    C_Timer.After(0.3, function()
      local where = self.tabLabels[c[1]] .. (c[2] and (" (" .. c[2] .. ")") or "")
      local problems = self:FindLayoutProblems()
      for k, p in ipairs(problems) do
        n = n + 1
        if k <= 8 then found[#found + 1] = "|cffffd100" .. where .. ":|r " .. p end
      end
      if #problems > 8 then found[#found + 1] = ("|cffffd100%s:|r and %d more"):format(where, #problems - 8) end
      step()
    end)
  end
  C_Timer.After(0.3, step)
end
