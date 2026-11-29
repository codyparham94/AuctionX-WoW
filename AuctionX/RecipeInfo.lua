-- "?" recipe info box, on every tab: where the recipe for an item can be had.
-- Vendors your faction can use (with map pins), the trainers that teach it,
-- the recipe item on the auction house, and monsters only when it only drops.
-- Read-only, display only.
local _, AX = ...
local U = AX.UI

local RANKS = { "Apprentice", "Journeyman", "Expert", "Artisan" }
local KNOWN_HOW = { vendor = true, trainer = true, quest = true, drop = true, fishing = true }
local GREY, GOLD, GREEN, BLUE = "|cff999999", "|cffffd100", "|cff66ff66", "|cff66ccff"

-- spell -> profession skill line; output item -> spell (first recipe found)
local spellSkill, itemSpell
local function Index()
  if spellSkill then
    return
  end
  spellSkill, itemSpell = {}, {}
  for skill, prof in pairs(AX.RECIPES or {}) do
    for sid, rec in pairs(prof.recipes) do
      spellSkill[sid] = skill
      if rec[2] and not itemSpell[rec[2]] then
        itemSpell[rec[2]] = sid
      end
    end
  end
end

function AX.SpellForItem(id)
  Index()
  return id and itemSpell[id]
end

-- The recipe a table row stands for, if any.
function AX.RowSpell(e)
  if not e or e.pin then
    return
  end
  return e.spell or AX.SpellForItem(e.id)
end

local function Side()
  return UnitFactionGroup and UnitFactionGroup("player") == "Horde" and 7 or 6
end

local function Where(v)
  return v[2] and ("%s %.1f, %.1f"):format(v[3], v[4], v[5]) or "location unknown"
end

-- NPCs from a list your faction can use: friendly first, then neutral; and how many are the other faction's.
local function Usable(ids)
  local side, out, other = Side(), {}, 0
  for pass = 1, 0, -1 do
    for _, id in ipairs(ids or {}) do
      local v = AX.VENDORS and AX.VENDORS[id]
      local react = v and v[side]
      if v and (react == pass or (pass == 0 and react == nil)) then
        out[#out + 1] = v
      end
      if pass == 1 and v and react == -1 then
        other = other + 1
      end
    end
  end
  return out, other
end

local function Rank(learn)
  return learn < 75 and 1 or learn < 150 and 2 or learn < 225 and 3 or 4
end

-- Lines for the box: { text = ..., pin = vendor or nil, price = ..., item = ... }
function AX.RecipeInfoLines(spell)
  Index()
  local lines = {}
  local function Add(text, extra)
    local l = extra or {}
    l.text = text
    lines[#lines + 1] = l
  end
  local skill = spellSkill[spell]
  local prof = skill and AX.RECIPES[skill].name or "profession"
  local s = AX.SOURCES and AX.SOURCES[spell]
  local how = s and s[6]
  local learn, est = AX.LearnSkill(spell, skill and AX.RECIPES[skill].recipes[spell])
  learn = learn or 0
  if learn > 0 then
    Add(GREY .. (est and "Learned at %s %d or lower." or "Learned at %s %d."):format(prof, learn) .. "|r")
  end

  -- vendors
  if how == "vendor" then
    local cost = AX.RecipeCostText(s[7], s[11], "price unknown")
    Add(GOLD .. "Vendors|r  (" .. cost .. ")")
    local list, other = Usable(s[10])
    for _, v in ipairs(list) do
      Add("  " .. BLUE .. v[1] .. "|r  " .. GREY .. Where(v) .. "|r", v[2] and { pin = v, price = s[7], item = s[11] })
    end
    if #list == 0 then
      Add("  " .. GREY .. (s[9] or "a vendor") .. " (location unknown)|r")
    end
    if other > 0 then
      Add("  " .. GREY .. other .. " more for the other faction only.|r")
    end
  end

  -- trainers
  if how == "trainer" then
    Add(GOLD .. "Trainer|r" .. (s and s[7] and s[7] > 0 and ("  (" .. AX.Money(s[7]) .. ")") or ""))
    local rank = Rank(learn)
    local ids = AX.TRAINERS and skill and AX.TRAINERS[skill] and AX.TRAINERS[skill][rank]
    local list = Usable(ids)
    if #list > 0 then
      for i, v in ipairs(list) do
        if i > 8 then
          Add("  " .. GREY .. (#list - 8) .. " more.|r")
          break
        end
        Add("  " .. v[1] .. "  " .. GREY .. Where(v) .. "|r", v[2] and { pin = v })
      end
    else
      Add("  Any " .. RANKS[rank] .. (rank < 4 and " (or higher)" or "") .. " " .. prof .. " trainer.")
    end
  end

  -- quests
  if how == "quest" then
    Add(GOLD .. "Quest|r  " .. GREY .. "Learned from a quest (see the Wowhead link).|r")
  end
  if how == "fishing" then
    Add(GOLD .. "Fishing|r  " .. GREY .. "Fished up; no vendor sells it.|r")
  end
  if how and not KNOWN_HOW[how] then
    Add(GOLD .. "Source|r  " .. GREY .. how .. " (see the Wowhead link).|r")
  end
  -- never guess: a recipe Wowhead Forever has no source for says so
  if not s then
    Add(GOLD .. "Source unknown|r  " .. GREY .. "not on Wowhead WoW Forever.|r")
  end

  -- auction house: the recipe item
  local rec = skill and AX.RECIPES[skill].recipes[spell]
  local item = s and s[8] or (rec and U.RecipeItem and U.RecipeItem(rec[1]))
  if how ~= "trainer" then
    if item then
      local tiers, src, t = AX.Current(item)
      local low = tiers[1] and tiers[1][1]
      Add(
        GOLD
          .. "Auction house|r  "
          .. (
            low
              and (GREEN .. AX.Money(low) .. "|r " .. GREY .. "(" .. (src == "TSM" and "TSM" or AX.Ago(t)) .. ", " .. (tiers[1][2] == math.huge and "?" or tiers[1][2]) .. " listed)|r")
            or (GREY .. "not seen listed" .. (AX.Usual(item) and (", usually " .. AX.Money(AX.Usual(item))) or "") .. "|r")
          ),
        { item = item, ah = true }
      )
    elseif how then
      Add(GOLD .. "Auction house|r  " .. GREY .. "no recipe item known.|r")
    end
  end

  -- monster drops: only when the recipe only drops
  if how == "drop" then
    Add(GOLD .. "Drops from|r")
    local list = {}
    for _, id in ipairs(AX.DROPS and AX.DROPS[spell] or {}) do
      local v = AX.VENDORS and AX.VENDORS[id]
      if v then
        list[#list + 1] = v
      end
    end
    for _, v in ipairs(list) do
      Add("  " .. v[1] .. "  " .. GREY .. Where(v) .. "|r", v[2] and { pin = v })
    end
    if #list == 0 then
      Add("  " .. GREY .. "monsters (see the Wowhead link).|r")
    end
  end
  return lines
end

local function WikiUrl(spell, name)
  return "https://www.wowhead.com/forever/spell=" .. spell
end

local box
local MAXL = 24
local function Box()
  if box then
    return box
  end
  box = CreateFrame("Frame", "AuctionXRecipeInfo", UIParent, "BackdropTemplate")
  box:SetSize(440, 100)
  box:SetPoint("CENTER", 0, 80)
  box:SetFrameStrata("DIALOG")
  box:SetMovable(true)
  box:EnableMouse(true)
  box:RegisterForDrag("LeftButton")
  box:SetScript("OnDragStart", box.StartMoving)
  box:SetScript("OnDragStop", box.StopMovingOrSizing)
  U.Flat(box, { 0.06, 0.06, 0.07, 0.97 }, U.EDGE)
  tinsert(UISpecialFrames, "AuctionXRecipeInfo")
  box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  box.title:SetPoint("TOPLEFT", 12, -10)
  box.title:SetWidth(390)
  box.title:SetJustifyH("LEFT")
  CreateFrame("Button", nil, box, "UIPanelCloseButton"):SetPoint("TOPRIGHT", 2, 2)
  box.lines = {}
  for i = 1, MAXL do
    local b = CreateFrame("Button", nil, box)
    b:SetSize(416, 16)
    b:SetPoint("TOPLEFT", 12, -36 - (i - 1) * 16)
    b.fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.fs:SetAllPoints()
    b.fs:SetJustifyH("LEFT")
    b.fs:SetWordWrap(false)
    b.hl = U.Tex(b, { 1, 0.8, 0.3, 0.1 }, "HIGHLIGHT")
    b.hl:SetAllPoints()
    b:SetScript("OnClick", function(self)
      local l = self.l
      if l and l.pin then
        AX.PinVendor(l.pin, l.price, l.item)
      end
      if l and l.ah then
        U.SearchAH(l.item)
      end
    end)
    b:SetScript("OnEnter", function(self)
      local l = self.l
      if not (l and (l.pin or l.ah)) then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(l.pin and "Click for a map pin" or "Click to search the auction house")
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    box.lines[i] = b
  end
  box.linkLabel = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  box.linkLabel:SetText("Wowhead (Ctrl+C to copy):")
  local eb = CreateFrame("EditBox", nil, box, "BackdropTemplate")
  eb:SetSize(416, 22)
  U.Flat(eb, { 0.11, 0.11, 0.13, 1 }, U.EDGE)
  eb:SetFontObject("ChatFontNormal")
  eb:SetTextInsets(6, 6, 0, 0)
  eb:SetAutoFocus(false)
  eb:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    box:Hide()
  end)
  eb:SetScript("OnEditFocusGained", function(self)
    self:HighlightText()
  end)
  eb:SetScript("OnTextChanged", function(self, user)
    if user then
      self:SetText(box.url or "")
    end
  end)
  box.eb = eb
  return box
end

function AX.ShowRecipeInfo(spell)
  if not spell then
    return
  end
  Index()
  local skill = spellSkill[spell]
  local rec = skill and AX.RECIPES[skill].recipes[spell]
  local name = rec and rec[1] or ("spell " .. spell)
  local b = Box()
  b.title:SetText("Recipe: " .. name)
  local lines = AX.RecipeInfoLines(spell)
  local n = math.min(#lines, MAXL)
  for i, row in ipairs(b.lines) do
    row.l = lines[i]
    row:SetShown(i <= n)
    row.fs:SetText(lines[i] and lines[i].text or "")
  end
  local y = -36 - n * 16 - 8
  b.linkLabel:ClearAllPoints()
  b.linkLabel:SetPoint("TOPLEFT", 12, y)
  b.eb:ClearAllPoints()
  b.eb:SetPoint("TOPLEFT", 12, y - 14)
  b.url = WikiUrl(spell, name)
  b.eb:SetText(b.url)
  b:SetHeight(-y + 14 + 22 + 12)
  b:Show()
end
