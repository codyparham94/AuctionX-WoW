-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: persistent diagnostic logger for AH QuickBuy & Auctions.
-- Captures millisecond-timed events in AuctionXTerminalDB.diagLog (ring buffer)
-- so any missed bid, throttle stall, UI error, or auction mismatch can be copied
-- straight out of /axt log and diagnosed immediately.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Log
local L = {}
FI.Log = L

local MAX_ENTRIES = 600
local memBuf = {}

local function store()
  if FI.db then
    FI.db.diagLog = FI.db.diagLog or {}
    if #memBuf > 0 then
      for i = 1, #memBuf do
        FI.db.diagLog[#FI.db.diagLog + 1] = memBuf[i]
      end
      memBuf = {}
      while #FI.db.diagLog > MAX_ENTRIES do
        table.remove(FI.db.diagLog, 1)
      end
    end
    return FI.db.diagLog
  end
  return memBuf
end

local function sanitize(s)
  if type(s) ~= "string" then s = tostring(s) end
  -- Strip WoW color/link escape sequences so logs are clean plain text
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
  return s
end

---@param tag string  "QB" | "AH" | "DEALS" | "ERR" | "SYS"
---@param fmt string
function L:Add(tag, fmt, ...)
  local ok, msg
  if select("#", ...) > 0 then
    ok, msg = pcall(string.format, fmt, ...)
    if not ok then msg = tostring(fmt) end
  else
    msg = tostring(fmt)
  end
  msg = sanitize(msg)
  local ts = date and date("%H:%M:%S") or "00:00:00"
  local gt = GetTime and GetTime() or 0
  local line = ("[%s %.3f] [%s] %s"):format(ts, gt % 1000, tag or "SYS", msg)
  local buf = store()
  buf[#buf + 1] = line
  while #buf > MAX_ENTRIES do
    table.remove(buf, 1)
  end
  if FI.settings and FI.settings.logLive then
    local cf = DEFAULT_CHAT_FRAME
    if cf and cf.AddMessage then
      cf:AddMessage("|cff9e998f[GT:" .. (tag or "SYS") .. "]|r " .. msg)
    end
  end
  FI:Fire("FI_LOG_ADDED", line, tag)
end

-- Shorthand on the addon namespace: FI:Log("QB", "..."). FI.Log stays this table
-- (FI.Log:Dump(), :Clear() ...), so the shorthand is a call on the table itself
-- rather than a function that would replace it.
setmetatable(L, { __call = function(_, _, tag, fmt, ...) L:Add(tag, fmt, ...) end })

function L:Entries()
  return store()
end

function L:Clear()
  local buf = store()
  for i = #buf, 1, -1 do buf[i] = nil end
  memBuf = {}
  FI:Fire("FI_LOG_ADDED", nil, "CLEAR")
end

function L:SetLive(arg)
  local a = (arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if a == "on" then
    FI.settings.logLive = true
  elseif a == "off" then
    FI.settings.logLive = false
  else
    FI.settings.logLive = not FI.settings.logLive
  end
  FI:Print("Diagnostic live chat echo is now |cffffd100%s|r.", FI.settings.logLive and "on" or "off")
end

-- Formats a self-contained diagnostic dump ready to paste for troubleshooting.
function L:Dump(filterTag)
  local lines = {}
  local wowVer, wowBuild, _, wowIface = "", "", "", ""
  if GetBuildInfo then
    wowVer, wowBuild, _, wowIface = GetBuildInfo()
  end
  lines[#lines + 1] = "=== AuctionX Diagnostic Log ==="
  lines[#lines + 1] = ("Addon: %s | WoW: %s (%s, iface %s) | Time: %s"):format(
    tostring(FI.version or "dev"), tostring(wowVer), tostring(wowBuild), tostring(wowIface),
    date and date("%Y-%m-%d %H:%M:%S") or "?")
  if FI.QuickBuy then
    local q = FI.QuickBuy
    local id, kind = q:CurrentView()
    local cap = id and q:Caps()[id] or nil
    lines[#lines + 1] = ("QuickBuy: mode=%s sweep=%s fresh=%.2fs minQty=%d ahOpen=%s view=%s id=%s cap=%s"):format(
      q:Mode(), q:SweepEnabled() and "on" or "off", q.FRESH or 0, q:MinQty(),
      tostring(FI.ahOpen), tostring(kind or "none"), tostring(id or "none"),
      cap and FI.Money(cap) or "none")
  end
  if FI.Auctions then
    local d = FI.Auctions:Data()
    local incomingSum, soldCount = 0, 0
    for _, m in ipairs(d.incoming or {}) do
      if not m.expired then
        soldCount = soldCount + 1
        incomingSum = incomingSum + (m.net or 0)
      end
    end
    lines[#lines + 1] = ("Auctions: v=%s incomingRows=%d sold=%d incomingNet=%s"):format(
      tostring(d.v), #(d.incoming or {}), soldCount, FI.Money(incomingSum))
  end
  lines[#lines + 1] = ("Filter: %s | Entries: %d"):format(filterTag or "ALL", #store())
  lines[#lines + 1] = "----------------------------------------"

  local buf = store()
  local want = filterTag and ("[" .. filterTag .. "]") or nil
  local shown = 0
  for i = 1, #buf do
    local entry = buf[i]
    if not want or entry:find(want, 1, true) then
      lines[#lines + 1] = entry
      shown = shown + 1
    end
  end
  if shown == 0 then
    lines[#lines + 1] = "(no log entries yet for this filter — open the AH and use QuickBuy or Auctions)"
  end
  return table.concat(lines, "\n")
end

-- Capture Blizzard AH errors and protected action blocks automatically
FI:On("UI_ERROR_MESSAGE", function(_, errType, msg)
  if FI.ahOpen and msg then
    L:Add("ERR", "UI_ERROR_MESSAGE type=%s msg=%s", tostring(errType), tostring(msg))
  end
end)

FI:On("ADDON_ACTION_BLOCKED", function(_, addonName, funcName)
  if FI.ahOpen or tostring(addonName):find("AuctionX", 1, true) then
    L:Add("ERR", "ADDON_ACTION_BLOCKED addon=%s func=%s", tostring(addonName), tostring(funcName))
  end
end)

FI:On("ADDON_ACTION_FORBIDDEN", function(_, addonName, funcName)
  if FI.ahOpen or tostring(addonName):find("AuctionX", 1, true) then
    L:Add("ERR", "ADDON_ACTION_FORBIDDEN addon=%s func=%s", tostring(addonName), tostring(funcName))
  end
end)

FI:On("FI_AH_OPEN", function()
  L:Add("SYS", "AH_OPEN market=%s money=%s", tostring(FI.ahMarket or "home"), FI.Money((GetMoney and GetMoney()) or 0))
end)

FI:On("FI_AH_CLOSED", function()
  L:Add("SYS", "AH_CLOSED")
end)
