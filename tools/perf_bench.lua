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
  -- (After(0) runs on the next frame, as in the game)
  timers[#timers + 1] = { at = vnow + math.max(d, 0.001), fn = fn }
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
-- methods only: a template's child pieces (NineSlice, Text...) aren't there
local VERBS = { "Set", "Get", "Is", "Has", "Can", "Create", "Register", "Unregister", "Enable", "Disable", "Show", "Hide" }
for _, v in ipairs({ "Hook", "Clear", "Lock", "Unlock", "Start", "Stop", "Add", "Raise", "Lower", "Click", "Insert" }) do
  VERBS[#VERBS + 1] = v
end
for _, v in ipairs({ "Scroll", "Update", "Refresh", "Highlight", "Unhighlight", "Play", "Fade", "Adjust", "Apply" }) do
  VERBS[#VERBS + 1] = v
end
local function noop() end
stubMeta.__index = function(_, k)
  if type(k) == "string" then
    for _, v in ipairs(VERBS) do
      if k:sub(1, #v) == v then
        return noop
      end
    end
    return nil
  end
  return noop
end
local function stub()
  return setmetatable({}, stubMeta)
end
local frames = {}
UPDATERS = {} -- (frames that ever had an OnUpdate: the frame loop walks only these)
local tipCallbacks = {}
TooltipDataProcessor = {
  AddTooltipPostCall = function(_, fn)
    tipCallbacks[#tipCallbacks + 1] = fn
  end,
}
local newRegion
local function regionProto()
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
  for _, k in ipairs({
    "GetFontString",
    "GetNormalTexture",
    "GetHighlightTexture",
    "GetPushedTexture",
    "GetDisabledTexture",
    "GetCheckedTexture",
    "GetStatusBarTexture",
    "GetScrollChild",
  }) do
    f[k] = function(s)
      s["_" .. k] = s["_" .. k] or newRegion()
      return s["_" .. k]
    end
  end
  f.CreateLine = function()
    return newRegion()
  end
  f.CreateMaskTexture = function()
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
local function frameProto()
  local f = {}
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
    if k == "OnUpdate" and fn and not s.updater then
      s.updater = true
      UPDATERS[#UPDATERS + 1] = s
    end
  end
  f.GetScript = function(s, k)
    return s.scripts[k]
  end
  f.HookScript = function(s, k, fn)
    local o = s.scripts[k]
    s:SetScript(k, o and function(...)
      o(...)
      fn(...)
    end or fn)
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
  return f
end
-- (one copy of every method, shared through metatables: a closure per method per frame
-- made the window build itself look like tens of MB of garbage)
local REGION, FRAME = {}, {}
local regionMeta = {
  __index = function(t, k)
    local m = REGION[k]
    if m ~= nil then
      return m
    end
    return stubMeta.__index(t, k)
  end,
}
local frameMeta = {
  __index = function(t, k)
    local m = FRAME[k]
    if m ~= nil then
      return m
    end
    return regionMeta.__index(t, k)
  end,
}
newRegion = function()
  return setmetatable({}, regionMeta)
end
for k, v in pairs(regionProto()) do
  if type(v) == "function" then
    REGION[k] = v
  end
end
for k, v in pairs(frameProto()) do
  if type(v) == "function" then
    FRAME[k] = v
  end
end
function CreateFrame(kind, name, parent, template)
  local f = setmetatable({ _name = name, events = {}, scripts = {}, shown = true }, frameMeta)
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
C_AddOns = setmetatable({
  GetNumAddOns = function()
    return 0
  end,
}, stubMeta)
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
  for _, f in ipairs(UPDATERS) do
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
FRAMEPARTS = {} -- (this frame's handlers and their times: what made the worst frame)
function PROF(fn, d, what, g)
  if not PROFON then
    return
  end
  local i = debug.getinfo(fn, "S")
  local k = what .. " " .. i.short_src:match("[^/]*/?[^/]*$") .. ":" .. i.linedefined
  if d > 0.001 then
    FRAMEPARTS[#FRAMEPARTS + 1] = ("%s %.1fms"):format(k, d * 1000)
  end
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

-- Sampling profiler (--sample=login or --sample=ah): where the AH section's time goes, by function (self and
-- with what it calls). Slows the run down; the timings above it are then not comparable.
SAMPLES, INCL = {}, {}
local function sampler()
  local info = debug.getinfo(2, "Sl")
  if not info then
    return
  end
  local k = info.short_src:match("[^/]*/?[^/]*$") .. ":" .. (info.currentline or 0)
  SAMPLES[k] = (SAMPLES[k] or 0) + 1
  local seen = {}
  for lv = 2, 40 do
    local f = debug.getinfo(lv, "S")
    if not f then
      break
    end
    local fk = f.short_src:match("[^/]*/?[^/]*$") .. ":" .. f.linedefined
    if not seen[fk] then
      seen[fk] = true
      INCL[fk] = (INCL[fk] or 0) + 1
    end
  end
end
local function sampleOn(phase)
  if SAMPLE == phase then
    SAMPLES, INCL = {}, {}
    debug.sethook(sampler, "", 1000)
  end
end
local function sampleOff(phase)
  if SAMPLE ~= phase then
    return
  end
  debug.sethook()
  local function top(t, n, title)
    local l = {}
    for k, v in pairs(t) do
      l[#l + 1] = { k, v }
    end
    table.sort(l, function(x, y)
      return x[2] > y[2]
    end)
    print(title)
    for i = 1, math.min(n, #l) do
      print(("  %7d  %s"):format(l[i][2], l[i][1]))
    end
  end
  top(SAMPLES, 40, "hot lines (samples, " .. phase .. ")")
  top(INCL, 60, "functions incl. callees (samples, " .. phase .. ")")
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

sampleOn("login")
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
sampleOff("login")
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

-- ---------------------------------------------------------------------------
-- At the auction house: open it, read a full scan of the saved market, open every page.
-- The scan's auctions are made from each item's saved depth (price, quantity pairs), or
-- its last market price and quantity: about what the AH held at the last scan.
-- ---------------------------------------------------------------------------
local FI = AX.Terminal
local LIST = {}
do
  local realm = FI and FI.db and FI.Realm and FI:Realm()
  for itemID, it in pairs(realm and realm.items or {}) do
    local d = type(it) == "table" and rawget(it, "d")
    if type(d) == "table" and #d >= 2 then
      for i = 1, #d - 1, 2 do
        local price, qty = d[i], d[i + 1]
        -- a depth step is many auctions: stacks of up to 20
        while qty > 0 do
          local c = math.min(qty, 20)
          LIST[#LIST + 1] = { itemID, c, price * c }
          qty = qty - c
        end
      end
    elseif type(it) == "table" and (rawget(it, "qty") or 0) > 0 and (rawget(it, "mkt") or 0) > 0 then
      local n = math.max(1, rawget(it, "cnt") or 1)
      local each = math.max(1, math.floor(it.qty / n))
      for _ = 1, n do
        LIST[#LIST + 1] = { itemID, each, it.mkt * each }
      end
    end
  end
end
C_AuctionHouse = setmetatable({
  IsThrottledMessageSystemReady = function()
    return true
  end,
  ReplicateItems = function() end,
  GetNumReplicateItems = function()
    return #LIST
  end,
  GetReplicateItemInfo = function(i)
    local e = LIST[i + 1]
    if not e then
      return
    end
    return "x", nil, e[2], 1, false, 1, nil, 0, 0, e[3], 0, false, nil, "Seller", nil, nil, e[1], true
  end,
  GetReplicateItemTimeLeft = function()
    return 2
  end,
  GetReplicateItemLink = function(i)
    local e = LIST[i + 1]
    return e and ("|Hitem:" .. e[1] .. "::|h[x]|h")
  end,
}, stubMeta)
GetFramerate = function()
  return 60
end
GetCursorPosition = GetCursorPosition or function()
  return 0, 0
end

-- run frames until nothing has work (or `max` seconds), timing each one
local function settle(max, until_)
  local w, total, n = 0, 0, 0
  collectgarbage("collect")
  local gb = collectgarbage("count")
  collectgarbage("stop")
  for _ = 1, max * 60 do
    FRAMEPARTS = {}
    local a = clock()
    frame(1 / 60)
    local d = clock() - a
    total, n = total + d, n + 1
    if d > w then
      w = d
      WORSTPARTS = FRAMEPARTS
    end
    if until_ and until_() then
      break
    end
  end
  local g = collectgarbage("count") - gb
  collectgarbage("restart")
  return total, w, n, g
end
local function timed(fn)
  collectgarbage("collect")
  local gb = collectgarbage("count")
  collectgarbage("stop")
  local a = clock()
  local ok, err = pcall(fn)
  local d = clock() - a
  local g = collectgarbage("count") - gb
  collectgarbage("restart")
  if not ok then
    ERRORS[#ERRORS + 1] = tostring(err)
  end
  return d, g
end
sampleOn("ah")
local ahOut = {}
local function ahReport(k, v)
  ahOut[#ahOut + 1] = ("%-46s %s"):format(k, v)
end
PROFS = {}
PROFON = true
if FI and FI.settings then
  FI.settings.autoScan = false -- the bench starts the scan itself
end
sampleOn("open")
local tOpen = timed(function()
  fire("AUCTION_HOUSE_SHOW")
end)
local sT, sW = settle(3)
sampleOff("open")
ahReport("AH open: event (ms)", ("%.1f"):format(tOpen * 1000))
ahReport("AH open: next 3 s CPU (ms) / worst frame (ms)", ("%.1f / %.1f"):format(sT * 1000, sW * 1000))
ahReport("auctions in the simulated scan", #LIST)
-- the full scan
if FI and FI.Scanner then
  local S = FI.Scanner
  FI.db.lastFullScan, FI.db.lastScanRequest = 0, 0
  if AX.db then
    AX.db.lastReplicate = 0
  end
  S.state = "idle"
  S:Start(true)
  sampleOn("scan")
  local tFire = timed(function()
    fire("REPLICATE_ITEM_LIST_UPDATE")
  end)
  local t, w, n, g = settle(600, function()
    return S.state == "idle"
  end)
  sampleOff("scan")
  ahReport("full scan: read + save CPU (ms)", ("%.0f"):format((t + tFire) * 1000))
  ahReport("full scan: frames / worst frame (ms)", ("%d / %.1f"):format(n, w * 1000))
  ahReport("full scan: garbage (MB)", ("%.1f"):format(g / 1024))
  ahReport("full scan: worst frame was", table.concat(WORSTPARTS or {}, ", "))
  local t2, w2 = settle(5)
  ahReport("after the scan, 5 s: CPU (ms) / worst (ms)", ("%.1f / %.1f"):format(t2 * 1000, w2 * 1000))
end
-- every page, twice (first build, then a second visit)
local UI = FI and FI.UI
if UI then
  pcall(UI.Build, UI)
  local keys = {}
  for k in pairs(UI.tabs or {}) do
    if k ~= "ax" then
      keys[#keys + 1] = k
    end
  end
  table.sort(keys)
  for _, k in ipairs({ "crafts", "deals", "favorites" }) do
    keys[#keys + 1] = "ax:" .. k
  end
  for pass = 1, 2 do
    for _, k in ipairs(keys) do
      sampleOn(pass == 1 and "page:" .. k or "")
      local d, g = timed(function()
        UI:Show(k)
      end)
      local t, w = settle(4)
      sampleOff(pass == 1 and "page:" .. k or "")
      if pass == 1 or d + t > 0.02 then
        ahReport(
          ("page %s%s: show (ms) / next 4 s (ms) / worst (ms) / KB"):format(k, pass == 2 and " (again)" or ""),
          ("%.1f / %.1f / %.1f / %.0f"):format(d * 1000, t * 1000, w * 1000, g)
        )
      end
    end
  end
  -- the chart on the most-listed items
  local busiest, cnt = {}, {}
  for _, e in ipairs(LIST) do
    cnt[e[1]] = (cnt[e[1]] or 0) + 1
  end
  for id, c in pairs(cnt) do
    busiest[#busiest + 1] = { id, c }
  end
  table.sort(busiest, function(a, b)
    return a[2] > b[2]
  end)
  for i = 1, math.min(5, #busiest) do
    local id = busiest[i][1]
    local d, g = timed(function()
      UI:ShowItem(id)
    end)
    local t, w = settle(2)
    ahReport(
      ("chart item with %d auctions: show (ms) / next 2 s / worst / KB"):format(busiest[i][2]),
      ("%.1f / %.1f / %.1f / %.0f"):format(d * 1000, t * 1000, w * 1000, g)
    )
  end
end
local tIdle, wIdle = settle(10)
ahReport("idle at the AH, 10 s: CPU (ms) / worst (ms)", ("%.1f / %.1f"):format(tIdle * 1000, wIdle * 1000))
PROFON = false
local tClose = timed(function()
  fire("AUCTION_HOUSE_CLOSED")
end)
ahReport("AH close (ms)", ("%.1f"):format(tClose * 1000))
local tLogout = timed(function()
  fire("PLAYER_LOGOUT")
end)
ahReport("logout handlers (ms)", ("%.0f"):format(tLogout * 1000))
sampleOff("ah")
for _, l in ipairs(ahOut) do
  out[#out + 1] = l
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
for i = 1, math.min(25, #list) do
  local k, p = list[i][1], list[i][2]
  print(("%-60s n=%6d total=%7.1fms worst=%6.2fms garbage=%7.0fKB"):format(k, p.n, p.t * 1000, p.w * 1000, p.g or 0))
end
