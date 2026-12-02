-- Color themes for the /ax window: eleven palettes, picked from the gear (Settings) button
-- in the title bar or with /ax theme. Saved account-wide in AX.db.settings.theme.
local _, AX = ...

-- bg = window, bar = title/ribbon/buttons/header bars, edge = borders, line = row dividers,
-- tab = inactive tab fill, accent = active tab, selected borders and bars, head = title and header text.
AX.THEMES = {
  {
    key = "obsidian",
    name = "Obsidian",
    bg = { 0.05, 0.05, 0.05, 0.98 },
    bar = { 0, 0, 0, 0.4 },
    edge = { 0.42, 0.4, 0.36, 1 },
    line = { 1, 0.95, 0.85, 0.06 },
    tab = { 0.17, 0.17, 0.17, 1 },
    accent = { 1, 0.82, 0, 1 },
    head = { 1, 0.82, 0, 1 },
  },
  {
    key = "goldsteel",
    name = "Gold & Steel",
    bg = { 0.06, 0.06, 0.07, 0.97 },
    bar = { 0.11, 0.11, 0.13, 1 },
    edge = { 0.28, 0.28, 0.32, 1 },
    line = { 1, 1, 1, 0.07 },
    tab = { 0.16, 0.16, 0.19, 1 },
    accent = { 1, 0.78, 0.2, 1 },
    head = { 1, 0.82, 0, 1 },
  },
  {
    key = "midnight",
    name = "Midnight",
    bg = { 0.04, 0.05, 0.10, 0.97 },
    bar = { 0.08, 0.10, 0.18, 1 },
    edge = { 0.22, 0.28, 0.45, 1 },
    line = { 0.6, 0.7, 1, 0.08 },
    tab = { 0.11, 0.14, 0.25, 1 },
    accent = { 0.35, 0.65, 1, 1 },
    head = { 0.55, 0.78, 1, 1 },
  },
  {
    key = "emerald",
    name = "Emerald",
    bg = { 0.04, 0.07, 0.05, 0.97 },
    bar = { 0.07, 0.13, 0.09, 1 },
    edge = { 0.2, 0.38, 0.26, 1 },
    line = { 0.6, 1, 0.7, 0.07 },
    tab = { 0.1, 0.18, 0.12, 1 },
    accent = { 0.3, 0.85, 0.45, 1 },
    head = { 0.5, 0.95, 0.6, 1 },
  },
  {
    key = "crimson",
    name = "Crimson",
    bg = { 0.08, 0.04, 0.04, 0.97 },
    bar = { 0.15, 0.07, 0.07, 1 },
    edge = { 0.42, 0.18, 0.18, 1 },
    line = { 1, 0.6, 0.6, 0.07 },
    tab = { 0.22, 0.1, 0.1, 1 },
    accent = { 0.95, 0.3, 0.3, 1 },
    head = { 1, 0.5, 0.45, 1 },
  },
  {
    key = "arcane",
    name = "Arcane",
    bg = { 0.06, 0.04, 0.09, 0.97 },
    bar = { 0.12, 0.08, 0.17, 1 },
    edge = { 0.34, 0.24, 0.48, 1 },
    line = { 0.85, 0.7, 1, 0.07 },
    tab = { 0.17, 0.12, 0.25, 1 },
    accent = { 0.72, 0.48, 1, 1 },
    head = { 0.82, 0.65, 1, 1 },
  },
  {
    key = "tidal",
    name = "Tidal",
    bg = { 0.03, 0.07, 0.08, 0.97 },
    bar = { 0.06, 0.13, 0.15, 1 },
    edge = { 0.18, 0.38, 0.4, 1 },
    line = { 0.6, 1, 1, 0.07 },
    tab = { 0.09, 0.19, 0.21, 1 },
    accent = { 0.2, 0.85, 0.8, 1 },
    head = { 0.45, 0.95, 0.9, 1 },
  },
  {
    key = "ember",
    name = "Ember",
    bg = { 0.08, 0.05, 0.03, 0.97 },
    bar = { 0.15, 0.09, 0.05, 1 },
    edge = { 0.45, 0.25, 0.12, 1 },
    line = { 1, 0.75, 0.5, 0.07 },
    tab = { 0.22, 0.13, 0.07, 1 },
    accent = { 1, 0.55, 0.15, 1 },
    head = { 1, 0.68, 0.3, 1 },
  },
  {
    key = "slate",
    name = "Slate",
    bg = { 0.09, 0.1, 0.11, 0.97 },
    bar = { 0.15, 0.16, 0.18, 1 },
    edge = { 0.36, 0.38, 0.42, 1 },
    line = { 1, 1, 1, 0.08 },
    tab = { 0.2, 0.21, 0.24, 1 },
    accent = { 0.85, 0.87, 0.92, 1 },
    head = { 0.92, 0.93, 0.96, 1 },
  },
  {
    key = "sandstone",
    name = "Sandstone",
    bg = { 0.09, 0.07, 0.05, 0.97 },
    bar = { 0.16, 0.13, 0.09, 1 },
    edge = { 0.42, 0.34, 0.24, 1 },
    line = { 1, 0.9, 0.7, 0.07 },
    tab = { 0.23, 0.18, 0.13, 1 },
    accent = { 0.9, 0.75, 0.5, 1 },
    head = { 0.95, 0.83, 0.6, 1 },
  },
  {
    key = "rose",
    name = "Rose",
    bg = { 0.08, 0.04, 0.06, 0.97 },
    bar = { 0.15, 0.08, 0.12, 1 },
    edge = { 0.44, 0.22, 0.34, 1 },
    line = { 1, 0.7, 0.85, 0.07 },
    tab = { 0.22, 0.11, 0.17, 1 },
    accent = { 1, 0.5, 0.75, 1 },
    head = { 1, 0.65, 0.82, 1 },
  },
}
AX.DEFAULT_THEME = "obsidian"

function AX.FindTheme(key)
  key = key and key:lower()
  for i, t in ipairs(AX.THEMES) do
    if t.key == key or t.name:lower() == key or tostring(i) == key then
      return t
    end
  end
end

function AX.ThemeKey()
  local saved = AX.db and AX.db.settings and AX.db.settings.theme
  return AX.FindTheme(saved) and saved or AX.DEFAULT_THEME
end

local function Set(dst, src, alpha)
  dst[1], dst[2], dst[3], dst[4] = src[1], src[2], src[3], alpha or src[4]
end

-- Fill AX.UI.PALETTE from theme `key` (default: the saved one), save it, repaint.
-- quiet = true: only fill the tables (used before the window is first drawn).
function AX.ApplyTheme(key, quiet)
  local t = AX.FindTheme(key or AX.ThemeKey()) or AX.FindTheme(AX.DEFAULT_THEME)
  if key and AX.db then
    AX.db.settings.theme = t.key ~= AX.DEFAULT_THEME and t.key or nil
  end
  local P = AX.UI.PALETTE
  for _, k in ipairs({ "bg", "bar", "edge", "line", "tab", "accent", "head" }) do
    Set(P[k], t[k])
  end
  Set(P.accentFill, t.accent, 0.3)
  Set(P.accentBar, t.accent, 0.55)
  Set(P.accentHL, t.accent, 0.12)
  Set(P.accentRow, t.accent, 0.08)
  if not quiet then
    AX.UI.Repaint()
    if AX.RefreshThemeMenu then
      AX.RefreshThemeMenu()
    end
    if _G.AuctionXCrafts and _G.AuctionXCrafts:IsShown() then
      AX.RefreshCrafts() -- redraws borders that depend on state (selected buttons)
    end
  end
  return t
end

---------------------------------------------------------------------------
-- Theme menu: a list of the themes under the Theme button.
---------------------------------------------------------------------------
local menu
local ROW_H = 24

local function Swatch(parent, x, color)
  local s = parent:CreateTexture(nil, "ARTWORK")
  s:SetSize(14, 14)
  s:SetPoint("LEFT", x, 0)
  s:SetColorTexture(color[1], color[2], color[3], 1)
  return s
end

local function CreateMenu(anchor)
  local U = AX.UI
  menu = CreateFrame("Frame", "AuctionXThemeMenu", _G.AuctionXCrafts, "BackdropTemplate")
  menu:SetSize(200, 36 + #AX.THEMES * ROW_H)
  menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  menu:SetFrameStrata("DIALOG")
  menu:EnableMouse(true)
  U.Flat(menu, U.PALETTE.bg, U.PALETTE.accent)
  local title = U.Ink(menu:CreateFontString(nil, "OVERLAY", "GameFontNormal"), U.PALETTE.head)
  title:SetPoint("TOPLEFT", 10, -9)
  title:SetText("Theme")
  local hint = menu:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("TOPRIGHT", -10, -11)
  hint:SetText("saved per account")
  menu.rows = {}
  for i, t in ipairs(AX.THEMES) do
    local b = CreateFrame("Button", nil, menu, "BackdropTemplate")
    b:SetSize(184, ROW_H - 2)
    b:SetPoint("TOPLEFT", 8, -30 - (i - 1) * ROW_H)
    -- each row previews its own theme, not the current one
    b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    b:SetBackdropColor(t.bar[1], t.bar[2], t.bar[3], 1)
    Swatch(b, 6, t.bg)
    Swatch(b, 22, t.edge)
    Swatch(b, 38, t.accent)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", 60, 0)
    fs:SetText(t.name)
    fs:SetTextColor(t.head[1], t.head[2], t.head[3])
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    b.check = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.check:SetPoint("RIGHT", -8, 0)
    b.check:SetText("current")
    b.check:SetTextColor(t.accent[1], t.accent[2], t.accent[3])
    b.theme = t
    b:SetScript("OnClick", function()
      AX.ApplyTheme(t.key)
    end)
    menu.rows[i] = b
  end
  menu:SetScript("OnShow", AX.RefreshThemeMenu)
end

function AX.RefreshThemeMenu()
  if not menu then
    return
  end
  local cur = AX.ThemeKey()
  for _, b in ipairs(menu.rows) do
    local on, t = b.theme.key == cur, b.theme
    local e = on and t.accent or t.edge
    b:SetBackdropBorderColor(e[1], e[2], e[3], 1)
    b.check:SetShown(on)
  end
end

function AX.ToggleThemeMenu(anchor)
  if not menu then
    CreateMenu(anchor)
    AX.RefreshThemeMenu()
    return
  end
  menu:SetShown(not menu:IsShown())
end

-- /ax theme [name|number|list]
function AX.ThemeCommand(arg)
  arg = arg and arg:match("^%s*(.-)%s*$") or ""
  if arg == "" or arg == "list" then
    local names = {}
    for i, t in ipairs(AX.THEMES) do
      names[i] = i .. " " .. t.name .. (t.key == AX.ThemeKey() and " (current)" or "")
    end
    AX.Print("themes: " .. table.concat(names, ", ") .. ". Use /ax theme <name or number>.")
    return
  end
  local t = AX.FindTheme(arg)
  if not t then
    AX.Print("no theme called '" .. arg .. "'. Type /ax theme to list them.")
    return
  end
  AX.ApplyTheme(t.key)
  AX.Print("theme: " .. t.name .. ".")
end
