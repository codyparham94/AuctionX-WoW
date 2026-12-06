-- Offline cost model of AuctionX away from the AH (tools/perf_bench.py runs it). Loads the addon with a stub WoW API
-- and a real SavedVariables file, then times login, idle frames and common events.
local ADDON = ADDON_DIR
local SV = SV_FILE
local clock = os.clock
local vnow = os.time()
local frameT = 0
function time(t)
  if t then
    return os.time(t)
  end
  return math.floor(vnow)
end
date = os.date
function GetTime()
  return frameT
end
function GetServerTime()
  return math.floor(vnow)
end
function debugprofilestop()
  return clock() * 1000
end
function wipe(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end
tinsert, tremove, strsplit =
  table.insert, table.remove, function(d, s)
    local o = {}
    for p in (s .. d):gmatch("(.-)" .. d:gsub("%p", "%%%0")) do
      o[#o + 1] = p
    end
    return unpack(o)
  end
strtrim = function(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
format = string.format
function hooksecurefunc() end
function UnitFactionGroup()
  return "Alliance"
end
function UnitName()
  return "Tester"
end
function UnitGUID()
  return "Player-1-0001"
end
function GetRealmName()
  return REALM_NAME or "Realm"
end
function GetCurrentRegion()
  return 1
end
function GetNormalizedRealmName()
  return "USRoleplayPvP"
end
function UnitClass()
  return "Warrior", "WARRIOR"
end
function UnitLevel()
  return 37
end
function UnitRace()
  return "Human", "Human"
end
function GetMoney()
  return 1000000
end
function IsShiftKeyDown()
  return false
end
function IsAltKeyDown()
  return false
end
function IsControlKeyDown()
  return false
end
function IsMouseButtonDown()
  return false
end
function InCombatLockdown()
  return false
end
function GetLocale()
  return "enUS"
end
function GetBuildInfo()
  return "1.15.8", "1", "", 11508
end
function geterrorhandler()
  return function(e)
    ERRORS[#ERRORS + 1] = tostring(e)
  end
end
ERRORS = {}
C_GameRules = {
  GetCurrentGameModeRecordID = function()
    return 18
  end,
}
Enum = setmetatable({
  TooltipDataType = { Item = 0 },
  AuctionHouseSortOrder = { Price = 0 },
  AuctionStatus = { Sold = 1 },
  BagIndex = { Backpack = 0, Bag_1 = 1, Bank = -1 },
  ItemQuality = {},
}, {
  __index = function()
    return {}
  end,
})
SlashCmdList, UISpecialFrames = {}, {}
-- timers on virtual time
local timers = {}
local function after(d, fn)
  timers[#timers + 1] = { at = vnow + d, fn = fn }
end
C_Timer = {
  After = after,
  NewTimer = function(d, fn)
    local h = {
      Cancel = function(s)
        s.dead = true
      end,
      IsCancelled = function(s)
        return s.dead
      end,
    }
    after(d, function()
      if not h.dead then
        fn(h)
      end
    end)
    return h
  end,
  NewTicker = function(d, fn, n)
    local h = {
      Cancel = function(s)
        s.dead = true
      end,
      IsCancelled = function(s)
        return s.dead
      end,
    }
    local left = n
    local function tick()
      if h.dead then
        return
      end
      fn(h)
      if left then
        left = left - 1
        if left <= 0 then
          return
        end
      end
      after(d, tick)
    end
    after(d, tick)
    return h
  end,
}
-- stub objects: any field is a function returning nil, any call returns nil
local stubMeta = {}
stubMeta.__index = function()
  return function() end
end
local function stub()
  return setmetatable({}, stubMeta)
end
local frames = {}
local tipCallbacks = {}
TooltipDataProcessor = {
  AddTooltipPostCall = function(_, fn)
    tipCallbacks[#tipCallbacks + 1] = fn
  end,
}
local function newRegion()
  local f = setmetatable({}, stubMeta)
  f.CreateTexture = function()
    return newRegion()
  end
  f.CreateFontString = function()
    return newRegion()
  end
  f.CreateAnimationGroup = function()
    return newRegion()
  end
  f.GetWidth = function()
    return 100
  end
  f.GetHeight = function()
    return 20
  end
  f.GetSize = function()
    return 100, 20
  end
  f.GetScale = function()
    return 1
  end
  f.GetEffectiveScale = function()
    return 1
  end
  f.GetLeft = function()
    return 0
  end
  f.GetTop = function()
    return 0
  end
  f.GetRight = function()
    return 100
  end
  f.GetBottom = function()
    return 0
  end
  f.GetCenter = function()
    return 50, 10
  end
  f.GetFrameLevel = function()
    return 1
  end
  f.GetStringWidth = function()
    return 40
  end
  f.GetNumPoints = function()
    return 0
  end
  f.GetText = function(s)
    return s._text
  end
  f.SetText = function(s, t)
    s._text = t
  end
  f.GetChildren = function() end
  f.GetAlpha = function()
    return 1
  end
  f.GetTextColor = function()
    return 1, 1, 1
  end
  f.GetFont = function()
    return "Fonts\\FRIZQT__.TTF", 12, ""
  end
  f.GetValue = function()
    return 0
  end
  f.GetMinMaxValues = function()
    return 0, 1
  end
  f.GetVerticalScroll = function()
    return 0
  end
  f.GetVerticalScrollRange = function()
    return 0
  end
  f.GetParent = function()
    return UIParent
  end
  f.GetName = function(s)
    return s._name
  end
  f.GetObjectType = function()
    return "Frame"
  end
  f.IsObjectType = function()
    return false
  end
  return f
end
function CreateFrame(kind, name, parent, template)
  local f = newRegion()
  f._name = name
  f.events, f.scripts, f.shown = {}, {}, true
  f.RegisterEvent = function(s, e)
    s.events[e] = true
  end
  f.RegisterUnitEvent = f.RegisterEvent
  f.UnregisterEvent = function(s, e)
    s.events[e] = nil
  end
  f.UnregisterAllEvents = function(s)
    s.events = {}
  end
  f.IsEventRegistered = function(s, e)
    return s.events[e]
  end
  f.SetScript = function(s, k, fn)
    s.scripts[k] = fn
  end
  f.GetScript = function(s, k)
    return s.scripts[k]
  end
  f.HookScript = function(s, k, fn)
    local o = s.scripts[k]
    s.scripts[k] = o and function(...)
      o(...)
      fn(...)
    end or fn
  end
  f.Show = function(s)
    s.shown = true
  end
  f.Hide = function(s)
    s.shown = false
  end
  f.SetShown = function(s, v)
    s.shown = not not v
  end
  f.IsShown = function(s)
    return s.shown
  end
  f.IsVisible = function(s)
    return s.shown and (not s._parent or true)
  end
  if name then
    _G[name] = f
  end
  frames[#frames + 1] = f
  return f
end
UIParent = CreateFrame("Frame", "UIParent")
WorldFrame = CreateFrame("Frame", "WorldFrame")
GameTooltip = CreateFrame("GameTooltip", "GameTooltip")
GameTooltip.lines = 0
GameTooltip.AddLine = function(s)
  s.lines = s.lines + 1
end
GameTooltip.AddDoubleLine = GameTooltip.AddLine
ItemRefTooltip = CreateFrame("GameTooltip", "ItemRefTooltip")
DEFAULT_CHAT_FRAME = { AddMessage = function() end }
CreateFont = function()
  return newRegion()
end
function Mixin(o, ...)
  for _, m in ipairs({ ... }) do
    for k, v in pairs(m) do
      o[k] = v
    end
  end
  return o
end
BackdropTemplateMixin = {}
-- bags: what the saved character carried
local BAGS = {}
C_Container = {
  GetContainerNumSlots = function(bag)
    return (BAGS[bag] and #BAGS[bag]) or 0
  end,
  GetContainerItemInfo = function(bag, slot)
    local e = BAGS[bag] and BAGS[bag][slot]
    if e then
      return {
        itemID = e[1],
        stackCount = e[2],
        hyperlink = "|cffffffff|Hitem:" .. e[1] .. "::::::::|h[Item " .. e[1] .. "]|h|r",
        quality = 1,
      }
    end
  end,
  GetContainerItemID = function(bag, slot)
    local e = BAGS[bag] and BAGS[bag][slot]
    return e and e[1]
  end,
  GetContainerItemLink = function(bag, slot)
    local e = BAGS[bag] and BAGS[bag][slot]
    return e and ("|Hitem:" .. e[1] .. "::|h[x]|h")
  end,
}
C_Item = setmetatable({
  GetItemCount = function()
    return 1
  end,
}, stubMeta)
function GetItemInfo(id)
  id = tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))
  if not id then
    return
  end
  return "Item " .. id, "|Hitem:" .. id .. "::|h[Item " .. id .. "]|h", 1, 30, 25, "Trade Goods", "Cloth", 20, "", 1, 10
end
GetItemInfoInstant = function(id)
  return tonumber(id), "Trade Goods", "Cloth", "", 1, 7, 5
end
function GetInventoryItemLink() end
function GetInventoryItemID() end
-- the rest of the API: tables of no-op functions
local auto = {}
setmetatable(_G, {
  __index = function(_, k)
    if type(k) == "string" and (k:match("^C_")) then
      local s = stub()
      rawset(_G, k, s)
      auto[k] = true
      return s
    end
  end,
})

local function fire(event, ...)
  for _, f in ipairs(frames) do
    if f.events[event] and f.scripts.OnEvent then
      local a = clock()
      local ga = collectgarbage("count")
      local ok, err = pcall(f.scripts.OnEvent, f, event, ...)
      PROF(f.scripts.OnEvent, clock() - a, event .. " " .. tostring((...)), collectgarbage("count") - ga)
      if not ok then
        ERRORS[#ERRORS + 1] = event .. ": " .. tostring(err)
      end
    end
  end
end
-- one frame of the game: due timers, then every shown frame's OnUpdate
local function frame(dt)
  vnow = vnow + dt
  frameT = frameT + dt
  local i = 1
  while i <= #timers do
    local t = timers[i]
    if t.at <= vnow then
      table.remove(timers, i)
      local a = clock()
      local ga = collectgarbage("count")
      local ok, err = pcall(t.fn)
      PROF(t.fn, clock() - a, "timer", collectgarbage("count") - ga)
      if not ok then
        ERRORS[#ERRORS + 1] = "timer: " .. tostring(err)
      end
    else
      i = i + 1
    end
  end
  for _, f in ipairs(frames) do
    local u = f.scripts.OnUpdate
    if u and f.shown then
      local a = clock()
      local ok, err = pcall(u, f, dt)
      PROF(u, clock() - a, "OnUpdate")
      if not ok then
        ERRORS[#ERRORS + 1] = "OnUpdate: " .. tostring(err)
      end
    end
  end
end
local function onUpdateCount()
  local n = 0
  for _, f in ipairs(frames) do
    if f.scripts.OnUpdate and f.shown then
      n = n + 1
    end
  end
  return n
end

PROFS = {}
function PROF(fn, d, what, g)
  if not PROFON then
    return
  end
  local i = debug.getinfo(fn, "S")
  local k = what .. " " .. i.short_src:match("[^/]*/?[^/]*$") .. ":" .. i.linedefined
  if k:find("Core.lua:146") then
    for j = 1, 5 do
      local n, v = debug.getupvalue(fn, j)
      if n == "key" then
        k = k .. " " .. tostring(v)
      end
    end
  end
  local p = PROFS[k] or { n = 0, t = 0, w = 0 }
  PROFS[k] = p
  p.n = p.n + 1
  p.t = p.t + d
  p.g = (p.g or 0) + (g or 0)
  if d > p.w then
    p.w = d
  end
end
local function mem()
  collectgarbage("collect")
  collectgarbage("collect")
  return collectgarbage("count") / 1024
end
local out = {}
local function report(k, v)
  out[#out + 1] = ("%-46s %s"):format(k, v)
end

local m0 = mem()
-- SavedVariables
local t0 = clock()
dofile(SV)
-- play "now" = just after the newest scan in the file, so the history windows see recent data
do
  local newest
  for _, r in pairs(AuctionXDB and AuctionXDB.terminal and AuctionXDB.terminal.realms or {}) do
    if type(r) == "table" and type(r.lastScan) == "number" then
      newest = math.max(newest or 0, r.lastScan)
    end
  end
  if newest then
    vnow = newest + 60
  end
end
report("saved data load (s)", ("%.2f"):format(clock() - t0))
local mSV = mem()
report("saved data in memory (MB)", ("%.1f"):format(mSV - m0))
-- bags from the richest saved character
do
  local best
  for _, c in pairs(AuctionXDB.chars or {}) do
    if c.bags and (not best or #c.bags >= 0) then
      local n = 0
      for _ in pairs(c.bags) do
        n = n + 1
      end
      if not best or n > best.n then
        best = { n = n, bags = c.bags }
      end
    end
  end
  local bag, slot = 0, 0
  BAGS[0] = {}
  for id, n in pairs(best and best.bags or {}) do
    slot = slot + 1
    if slot > 16 then
      bag, slot = bag + 1, 1
      BAGS[bag] = {}
    end
    BAGS[bag][slot] = { tonumber(id), n }
  end
  BAG_IDS = {}
  for b, list in pairs(BAGS) do
    for _, e in ipairs(list) do
      BAG_IDS[#BAG_IDS + 1] = e[1]
    end
  end
end

-- addon files, in toc order
local AX = {}
t0 = clock()
local toc = assert(io.open(ADDON .. "/AuctionX.toc")):read("*a")
for line in toc:gmatch("[^\r\n]+") do
  if line:match("%.lua$") and not line:match("^#") then
    local path = ADDON .. "/" .. line:gsub("\\", "/")
    local chunk, err = loadfile(path)
    if not chunk then
      ERRORS[#ERRORS + 1] = err
    else
      local ok, e2 = pcall(chunk, "AuctionX", AX)
      if not ok then
        ERRORS[#ERRORS + 1] = line .. ": " .. tostring(e2)
      end
    end
  end
end
report("addon code load (s)", ("%.2f"):format(clock() - t0))
local mCode = mem()
report("addon code + static data in memory (MB)", ("%.1f"):format(mCode - mSV))

t0 = clock()
fire("ADDON_LOADED", "AuctionX")
fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD", true, false)
fire("SPELLS_CHANGED")
local tLogin = clock() - t0
-- the first minute after login, 60 fps
local worst, sum = 0, 0
for _ = 1, 3600 do
  local a = clock()
  frame(1 / 60)
  local d = clock() - a
  sum = sum + d
  if d > worst then
    worst = d
  end
end
report("login events (s)", ("%.2f"):format(tLogin))
report("first minute after login: CPU (s)", ("%.2f"):format(sum))
report("first minute after login: worst frame (ms)", ("%.1f"):format(worst * 1000))
local mLogin = mem()
report("memory after login (MB)", ("%.1f"):format(mLogin - m0))

-- out in the world: AH closed, no AuctionX window open
report("OnUpdate scripts running every frame", onUpdateCount())
local N = 60 * 60 * 5 -- five minutes at 60 fps
collectgarbage("collect")
local g0 = collectgarbage("count")
collectgarbage("stop")
t0 = clock()
for _ = 1, N do
  frame(1 / 60)
end
local idle = clock() - t0
local garbage = collectgarbage("count") - g0
collectgarbage("restart")
report("idle: CPU per minute (ms)", ("%.2f"):format(idle / 5 * 1000))
report("idle: garbage per minute (KB)", ("%.1f"):format(garbage / 5))

-- questing: loot something every 10 s, money every 30 s, a cast every 2 s, tooltips on bag items
local function busy(seconds)
  local w, total = 0, 0
  collectgarbage("collect")
  local gb = collectgarbage("count")
  collectgarbage("stop")
  for i = 1, seconds * 60 do
    local a = clock()
    if i % 600 == 1 then
      fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:2589::|h[Linen Cloth]|h|rx2.")
      fire("BAG_UPDATE", 0)
      fire("BAG_UPDATE_DELAYED")
    end
    if i % 1800 == 2 then
      fire("PLAYER_MONEY")
    end
    if i % 120 == 3 then
      fire("UNIT_SPELLCAST_START", "player", "x", 78)
      fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 78)
    end
    if i % 20 == 4 then
      fire("UNIT_SPELLCAST_SUCCEEDED", "target", "y", 1)
    end
    if i % 30 == 5 then
      fire("CHAT_MSG_ADDON", "Questie", "hello", "GUILD", "Someone")
    end
    frame(1 / 60)
    local d = clock() - a
    total = total + d
    if d > w then
      w = d
    end
  end
  local g = collectgarbage("count") - gb
  collectgarbage("restart")
  return total, w, g
end
PROFON = true
local busyT, busyW, busyG = busy(300)
PROFON = false
report("questing 5 min: CPU per minute (ms)", ("%.1f"):format(busyT / 5 * 1000))
report("questing 5 min: worst frame (ms)", ("%.1f"):format(busyW * 1000))
report("questing 5 min: garbage per minute (KB)", ("%.0f"):format(busyG / 5))

-- hovering bag items: the game refreshes a bag tooltip ~5 times a second
do
  local n, w = 0, 0
  collectgarbage("collect")
  local gb = collectgarbage("count")
  collectgarbage("stop")
  t0 = clock()
  for r = 1, 5 do
    for _, id in ipairs(BAG_IDS) do
      frameT = frameT + 0.2
      local a = clock()
      for _, cb in ipairs(tipCallbacks) do
        pcall(cb, GameTooltip, { id = id })
      end
      local d = clock() - a
      if d > w then
        w = d
      end
      n = n + 1
    end
  end
  local tt = clock() - t0
  local g = collectgarbage("count") - gb
  collectgarbage("restart")
  report("tooltip: avg per hover refresh (ms)", ("%.2f"):format(tt / n * 1000))
  report("tooltip: worst (ms)", ("%.1f"):format(w * 1000))
  report("tooltip: garbage per refresh (KB)", ("%.1f"):format(g / n))
end
report("memory at the end (MB)", ("%.1f"):format(mem() - m0))
report("errors", #ERRORS)
for _, l in ipairs(out) do
  print(l)
end
for i = 1, math.min(#ERRORS, 15) do
  print("  ERR " .. ERRORS[i]:sub(1, 220))
end
local list = {}
for k, p in pairs(PROFS) do
  list[#list + 1] = { k, p }
end
table.sort(list, function(a, b)
  return a[2].t > b[2].t
end)
for i = 1, math.min(15, #list) do
  local k, p = list[i][1], list[i][2]
  print(("%-60s n=%6d total=%7.1fms worst=%6.2fms garbage=%7.0fKB"):format(k, p.n, p.t * 1000, p.w * 1000, p.g or 0))
end
