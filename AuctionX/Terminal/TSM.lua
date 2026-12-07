-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: prices from TradeSkillMaster, when it's installed.
-- TSM keeps one current value per item (its market value, minimum buyout, region
-- average...), downloaded by the TSM desktop app. AuctionX reads it through TSM's
-- public addon API (TSM_API) to show it on tooltips, and to stand in for an AH price
-- in crafting when AuctionX has no recent price of its own. It is only read, never
-- saved and never shared with the guild: those values are TSM's.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.TSM

local T = {}
FI.TSM = T

T.DEFAULT_SOURCE = "DBMarket"
local CACHE_FOR = 60 -- seconds: crafting asks for the same reagents many times

local cache, cacheSource = {}, nil

local function api()
  local A = _G.TSM_API
  if type(A) == "table" and type(A.GetCustomPriceValue) == "function" then return A end
end

---TSM is loaded and AuctionX may use it (/axt tsm off turns it off)
function T:Available()
  return api() ~= nil and FI.settings and FI.settings.tsm ~= false
end

-- Is TradeSkillMaster there at all? (whatever the setting says)
function T:Installed() return api() ~= nil end

---The TSM price used: a price source or any TSM custom price ("DBMarket" by default)
function T:Source()
  local s = FI.settings and FI.settings.tsmSource
  return (type(s) == "string" and s ~= "") and s or T.DEFAULT_SOURCE
end

---TSM's value for one of an item, in copper, or nil (no TSM, no data, or turned off)
---@param itemID integer
---@return integer?
function T:Price(itemID)
  if not itemID or not self:Available() then return nil end
  local source = self:Source()
  if cacheSource ~= source then cache, cacheSource = {}, source end
  local c = cache[itemID]
  local now = GetTime()
  if c and now - c.t < CACHE_FOR then return c.v end
  local ok, v = pcall(api().GetCustomPriceValue, source, "i:" .. itemID)
  v = ok and type(v) == "number" and v > 0 and math.floor(v + 0.5) or nil
  cache[itemID] = { v = v, t = now }
  return v
end

---Whether TSM understands a price source or custom price. Returns ok, error text.
function T:Valid(source)
  local A = api()
  if not A then return false, "TradeSkillMaster isn't loaded." end
  if type(A.IsCustomPriceValid) ~= "function" then return true end
  local ok, valid, err = pcall(A.IsCustomPriceValid, source)
  if not ok then return false, "TSM couldn't read that price." end
  return valid and true or false, err
end

-- (TSM's data changes when its desktop app updates it, or a market change in AuctionX)
FI:On("FI_MARKET_CHANGED", function() cache = {} end)

---/axt tsm [on | off | <price source>]
function T:Command(rest)
  local arg = (rest or ""):match("^%s*(.-)%s*$")
  local low = arg:lower()
  if low == "on" or low == "off" then
    FI.settings.tsm = low == "on"
    cache = {}
    return FI:Print("TradeSkillMaster prices are now %s.", low)
  end
  if low == "default" or low == "reset" then
    FI.settings.tsmSource = nil
    cache = {}
    return FI:Print("Using TSM's %s again.", T.DEFAULT_SOURCE)
  end
  if arg ~= "" then
    local ok, err = self:Valid(arg)
    if not ok then return FI:Print("TSM doesn't know \"%s\"%s", arg, err and (": " .. err) or ".") end
    FI.settings.tsmSource = arg
    cache = {}
    return FI:Print("AuctionX now uses TSM's %s.", arg)
  end
  if not api() then
    return FI:Print("TradeSkillMaster isn't loaded. With it installed, AuctionX shows its prices on tooltips and uses them in crafting when it has no recent price of its own.")
  end
  FI:Print("TradeSkillMaster prices: %s, using %s.", FI.settings.tsm == false and "off" or "on", self:Source())
  FI:Print("  /axt tsm on|off  ·  /axt tsm DBMinBuyout (or any TSM price source)  ·  /axt tsm default")
end
