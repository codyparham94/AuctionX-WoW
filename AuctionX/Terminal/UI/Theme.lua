-- AuctionX: color themes for the whole window (every page, AuctionX and terminal alike).
-- Picked in Options (title bar) or with /ax theme. Saved account-wide in
-- AuctionXDB.terminal.settings.theme (nil = Classic, the game's own look).
--
-- A theme sets four colors (3.20.16: each theme uses at least three different ones):
--   accent: replaces the game's gold (headings, sidebar labels, selected items, chart line)
--   frame:  tint for the window's border art
--   button: tint for buttons, sidebar buttons, tabs and dropdowns
--   bg:     tint for the stone background behind the pages and the sidebar
-- Tinted art is drawn in grey first so the tint comes out clean.
-- Classic has no tints: the window looks exactly like the game's own frames.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local AX = select(2, ...)
local W = FI.Widgets
local C = FI.colors

FI.THEMES = {
  { key = "classic", name = "Classic", accent = { 1.00, 0.82, 0.00 } },
  { key = "goldsteel", name = "Gold & Steel", accent = { 1.00, 0.82, 0.00 }, frame = { 0.80, 0.82, 0.88 }, button = { 1.00, 0.76, 0.42 }, bg = { 0.52, 0.58, 0.70 } },
  { key = "midnight", name = "Midnight", accent = { 0.55, 0.82, 1.00 }, frame = { 0.82, 0.84, 0.92 }, button = { 0.45, 0.55, 1.00 }, bg = { 0.32, 0.38, 0.72 } },
  { key = "emerald", name = "Emerald", accent = { 1.00, 0.85, 0.35 }, frame = { 0.40, 0.92, 0.55 }, button = { 0.82, 0.88, 0.85 }, bg = { 0.40, 0.66, 0.46 } },
  { key = "crimson", name = "Crimson", accent = { 1.00, 0.80, 0.30 }, frame = { 1.00, 0.40, 0.36 }, button = { 0.76, 0.76, 0.80 }, bg = { 0.66, 0.36, 0.38 } },
  { key = "arcane", name = "Arcane", accent = { 1.00, 0.60, 0.95 }, frame = { 0.70, 0.55, 1.00 }, button = { 0.50, 0.90, 1.00 }, bg = { 0.46, 0.40, 0.82 } },
  { key = "tidal", name = "Tidal", accent = { 1.00, 0.66, 0.50 }, frame = { 0.40, 0.90, 0.88 }, button = { 1.00, 0.90, 0.70 }, bg = { 0.36, 0.60, 0.72 } },
  { key = "ember", name = "Ember", accent = { 1.00, 0.86, 0.30 }, frame = { 1.00, 0.60, 0.28 }, button = { 1.00, 0.42, 0.34 }, bg = { 0.70, 0.58, 0.52 } },
  { key = "slate", name = "Slate", accent = { 1.00, 0.76, 0.36 }, frame = { 0.82, 0.84, 0.90 }, button = { 0.58, 0.72, 0.92 }, bg = { 0.56, 0.58, 0.62 } },
  { key = "sandstone", name = "Sandstone", accent = { 0.40, 0.90, 0.85 }, frame = { 1.00, 0.88, 0.66 }, button = { 1.00, 0.60, 0.45 }, bg = { 0.86, 0.76, 0.60 } },
  { key = "rose", name = "Rose", accent = { 1.00, 0.85, 0.45 }, frame = { 1.00, 0.60, 0.80 }, button = { 0.80, 0.55, 0.95 }, bg = { 0.80, 0.56, 0.68 } },
}
FI.DEFAULT_THEME = "classic"

-- A theme by key, name or number ("midnight", "Midnight", "3"); nil if none matches
---@param key string|number|nil
function FI.FindTheme(key)
  if key == nil then return nil end
  key = tostring(key):lower()
  for i, t in ipairs(FI.THEMES) do
    if t.key == key or t.name:lower() == key or tostring(i) == key then return t end
  end
end

-- The theme in use
function FI.Theme()
  local saved = FI.settings and FI.settings.theme
  return FI.FindTheme(saved) or FI.FindTheme(FI.DEFAULT_THEME)
end

local function hex(c)
  return ("ff%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- "|cff...Midnight|r": the theme's name in its own accent (for the menu and chat)
function FI.ThemeLabel(t)
  return ("|c%s%s|r"):format(hex(t.accent), t.name)
end

-- ---------------------------------------------------------------------------
-- Painting. Text, lines and bars made in the accent are remembered (Widgets.lua), so a
-- new theme recolors them in place; everything drawn on a refresh reads C.gold anew.
-- ---------------------------------------------------------------------------
local ART_KEYS = {
  "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive",
  "LeftDisabled", "MiddleDisabled", "RightDisabled", "LeftHighlight", "MiddleHighlight", "RightHighlight",
  "Background",
}

local function tint(tex, color)
  if not tex or not tex.SetVertexColor then return end
  if tex.SetDesaturated then tex:SetDesaturated(color ~= nil) end
  if color then tex:SetVertexColor(color[1], color[2], color[3]) else tex:SetVertexColor(1, 1, 1) end
end

local function tintRegions(frame, color)
  if not (frame and frame.GetRegions) then return end
  for _, r in ipairs({ frame:GetRegions() }) do
    if r.GetObjectType and r:GetObjectType() == "Texture" then tint(r, color) end
  end
end

-- Tints the game art on `frame` and everything inside it
local function paintArt(frame, t, depth)
  if not frame or depth > 40 then return end
  if frame.NineSlice then tintRegions(frame.NineSlice, t.frame) end
  if frame.Bg and frame.Bg.SetVertexColor then tint(frame.Bg, t.bg) end
  if frame.artBg then tint(frame.artBg, t.bg) end
  if frame.art then for _, tex in ipairs(frame.art) do tint(tex, t.button) end end
  if frame.GetObjectType then
    local kind = frame:GetObjectType()
    if kind == "Button" or kind == "DropdownButton" or kind == "CheckButton" then
      for _, k in ipairs(ART_KEYS) do
        local tex = frame[k]
        if type(tex) == "table" and tex.GetObjectType and tex:GetObjectType() == "Texture" then tint(tex, t.button) end
      end
    end
  end
  if frame.GetChildren then
    for _, child in ipairs({ frame:GetChildren() }) do paintArt(child, t, depth + 1) end
  end
end

-- Tints the window's art (and the AuctionX pages in it) for the current theme
function FI.PaintArt(frame)
  local t = FI.Theme()
  frame = frame or (FI.UI and FI.UI.frame)
  if not frame then return end
  local tinted = t.frame ~= nil or t.button ~= nil or t.bg ~= nil
  if not (tinted or frame.themed) then return end -- Classic, never tinted: nothing to undo
  frame.themed = tinted
  paintArt(frame, t, 0)
end

local function set(dst, src, alpha)
  dst[1], dst[2], dst[3] = src[1], src[2], src[3]
  if alpha then dst[4] = alpha end
end

-- Fills the shared colors from theme `key` (default: the saved one). save = true stores
-- the choice; then the open window repaints at once.
---@param key string?
---@param save boolean?
function FI.ApplyTheme(key, save)
  local t = FI.FindTheme(key) or FI.Theme()
  if save and FI.settings then
    FI.settings.theme = t.key ~= FI.DEFAULT_THEME and t.key or nil
  end
  local old = { C.gold[1], C.gold[2], C.gold[3] }
  set(C.gold, t.accent)
  FI.hex.gold = hex(t.accent)
  -- the AuctionX pages' own palette (Crafts.lua): accent, headings and the accent fills
  local P = AX.UI and AX.UI.PALETTE
  if P then
    set(P.accent, t.accent, 1)
    set(P.head, t.accent, 1)
    set(P.accentFill, t.accent, 0.3)
    set(P.accentBar, t.accent, 0.55)
    set(P.accentHL, t.accent, 0.12)
    set(P.accentRow, t.accent, 0.08)
  end
  if save then
    if W.Recolor then W.Recolor(old, C.gold) end
    if P and AX.UI.Repaint then AX.UI.Repaint() end
    FI.PaintArt()
    local UI = FI.UI
    if UI and UI.frame and UI.frame:IsShown() and UI.current then
      local page = UI:Page(UI.current)
      if page and page.Refresh then pcall(page.Refresh, page) end
      if UI.sidebar then UI.sidebar:Select(UI.current) end
    end
    if AX.RefreshCrafts and _G.AuctionXCrafts and _G.AuctionXCrafts:IsVisible() then pcall(AX.RefreshCrafts) end
  end
  return t
end

-- /ax theme [name|number]: lists the themes, or picks one
function FI.ThemeCommand(arg)
  arg = arg and arg:match("^%s*(.-)%s*$") or ""
  if arg == "" then
    local names = {}
    for i, t in ipairs(FI.THEMES) do names[#names + 1] = i .. " " .. FI.ThemeLabel(t) end
    FI:Print("Theme: %s. Pick one with /ax theme <name or number>, or in Options: %s", FI.ThemeLabel(FI.Theme()), table.concat(names, ", "))
    return
  end
  local t = FI.FindTheme(arg)
  if not t then return FI:Print("No theme called \"%s\". /ax theme lists them.", arg) end
  FI.ApplyTheme(t.key, true)
  FI:Print("Theme: %s.", FI.ThemeLabel(t))
end

-- The saved theme is in place before any window is drawn
FI:On("ADDON_LOADED", function(_, name)
  if name ~= "AuctionX" or not FI.settings then return end
  -- 2.x kept the /ax window's theme in AX.db.settings.theme: carry it over once
  local legacy = AX.db and AX.db.settings and AX.db.settings.theme
  if FI.settings.theme == nil and legacy and FI.FindTheme(legacy) then
    FI.settings.theme = legacy ~= FI.DEFAULT_THEME and legacy or nil
  end
  FI.ApplyTheme()
end)
