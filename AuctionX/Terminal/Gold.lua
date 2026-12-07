-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: your gold on every character.
-- Each character's gold is saved whenever it changes (and at login and logout), in
-- AuctionXTerminalDB.gold, which every character on the account shares. Log in on a
-- character once with AuctionX and it's counted from then on. The total shows in the
-- main window's title bar and the minimap button's tooltip; /axt gold lists them.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local G = {}
FI.Gold = G

---@class AXT.GoldChar
---@field name string
---@field realm string
---@field faction string?
---@field class string?    English class token ("MAGE"), for the class colour
---@field money integer    copper
---@field t integer        when it was last seen
---@field full boolean?    saved under the full name (0.65+); older entries used the first name

local function store()
  FI.db.gold = FI.db.gold or {}
  return FI.db.gold
end

-- Keyed by full name (first name and surname, FI:Me), like everything else: two
-- characters can share a first name, and keyed by that alone they'd overwrite each
-- other's gold. Versions up to 0.64 used the first name alone.
local function myKey()
  return FI:Me() .. " - " .. (GetRealmName() or "?")
end
local function oldKey()
  return (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?")
end

-- Save this character's gold now; `quiet` doesn't tell the panels (they're asking).
-- Around login and logout the game can say 0 while your gold isn't loaded (or is
-- already gone), so a 0 is only believed when it comes with a change of money
-- (`changed`, PLAYER_MONEY); otherwise it never replaces gold we've seen.
function G:Record(quiet, changed)
  if not FI.db then return end
  local money = GetMoney and GetMoney()
  if type(money) ~= "number" then return end
  local name = UnitName("player")
  if not name or name == "" or name == UNKNOWNOBJECT then return end
  local key = myKey()
  if key:find("^%?") then return end -- full name not known yet
  local legacy = oldKey()
  local was = store()[legacy]
  if legacy ~= key and type(was) == "table" and not was.full then
    -- an old first-name entry (this character's, or a namesake's: theirs comes back
    -- at their next login under their own full name). Entries saved by this version
    -- are marked `full`, so a namesake with no surname keeps theirs.
    store()[legacy] = nil
  end
  local old = store()[key]
  if money == 0 and not changed and old and (old.money or 0) > 0 then return end
  -- unchanged: just note when it was last seen, no new table and no redraw
  if old and old.money == money and old.class and old.full then old.t = time(); return end
  local _, class = UnitClass("player")
  store()[key] = {
    name = FI:Me(), realm = GetRealmName() or "?", faction = UnitFactionGroup("player"),
    class = class, money = money, t = time(), full = true,
  }
  if not quiet and (not old or old.money ~= money) then FI:Fire("FI_GOLD_CHANGED") end
end

---Every character, the richest first, and the total.
---@return AXT.GoldChar[] list, integer total
function G:All()
  if FI.db then self:Record(true) end
  local list, total = {}, 0
  for key, c in pairs(FI.db and store() or {}) do
    if type(c) == "table" and type(c.money) == "number" then
      c.key = key
      list[#list + 1] = c
      total = total + c.money
    end
  end
  table.sort(list, function(a, b)
    if a.money ~= b.money then return a.money > b.money end
    return a.key < b.key
  end)
  return list, total
end

---The total of every character.
---@return integer
function G:Total()
  local _, total = self:All()
  return total
end

-- "Name" coloured by class, with the realm when it isn't this one
function G:Label(c)
  local name = c.name or c.key
  local col = c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
  if col then name = ("|cff%02x%02x%02x%s|r"):format(col.r * 255, col.g * 255, col.b * 255, name) end
  if c.realm and c.realm ~= GetRealmName() then name = name .. " |cff8b95a3- " .. c.realm .. "|r" end
  return name
end

-- The list, in a tooltip that's already open. `max` caps the rows (the rest are summed).
function G:AddToTooltip(tip, max)
  local list, total = self:All()
  local me = myKey()
  max = max or #list
  for i, c in ipairs(list) do
    if i > max then
      local rest = 0
      for j = i, #list do rest = rest + list[j].money end
      tip:AddDoubleLine(FI.Tr(("  and %d more"):format(#list - max)), FI.Tr(FI.Coins(rest)), 0.55, 0.58, 0.64, 1, 1, 1)
      break
    end
    local label = "  " .. self:Label(c)
    if c.key ~= me and c.t and FI.Ago then label = label .. " |cff8b95a3(" .. FI.Ago(c.t) .. ")|r" end
    tip:AddDoubleLine(FI.Tr(label), FI.Tr(FI.Coins(c.money)), 1, 1, 1, 1, 1, 1)
  end
  tip:AddDoubleLine(FI.Tr(("All characters (%d)"):format(#list)), FI.Tr(FI.Coins(total)), 1, 0.82, 0, 1, 1, 1)
end

-- /axt gold | gold forget <name>
function G:Command(rest)
  rest = (rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local forget = rest:match("^[Ff][Oo][Rr][Gg][Ee][Tt]%s+(.+)$")
  if forget then
    local want, gone = forget:lower(), {}
    for key, c in pairs(store()) do
      local name = type(c) == "table" and c.name or key
      if key:lower() == want or (name and name:lower() == want) then gone[#gone + 1] = key end
    end
    if #gone == 0 then return FI:Print("No character called %q in your gold list.", forget) end
    if #gone > 1 then
      return FI:Print("%d characters are called that; give the realm too, e.g. /axt gold forget %s", #gone, gone[1])
    end
    if gone[1] == myKey() then return FI:Print("That's the character you're on; it's counted while you play it.") end
    store()[gone[1]] = nil
    FI:Fire("FI_GOLD_CHANGED")
    return FI:Print("Forgot %s's gold.", gone[1])
  end
  local list, total = self:All()
  FI:Print("Gold on your characters: %s in all (%d).", FI.Coins(total), #list)
  local me = myKey()
  for _, c in ipairs(list) do
    DEFAULT_CHAT_FRAME:AddMessage(("  %s  %s%s"):format(self:Label(c), FI.Coins(c.money),
      (c.key ~= me and c.t and FI.Ago) and (" |cff8b95a3(as of " .. FI.Ago(c.t) .. ")|r") or ""))
  end
  if #list <= 1 then
    DEFAULT_CHAT_FRAME:AddMessage("  |cff8b95a3Log in on your other characters once and they're counted too.|r")
  end
end

FI:On("PLAYER_LOGIN", function() G:Record() end)
FI:On("PLAYER_ENTERING_WORLD", function()
  G:Record()
  -- your gold can arrive a moment after you're in the world: look again
  for _, s in ipairs({ 2, 10, 30 }) do C_Timer.After(s, function() G:Record() end) end
end)
FI:On("PLAYER_MONEY", function() G:Record(false, true) end)
FI:On("PLAYER_LOGOUT", function() G:Record(true) end)
