-- AuctionX UI: tooltip hints, plan highlights, the plan import box, /ax.
-- The main window is the Crafts window (Crafts.lua).
-- It only adds its own frames and an overlay texture on browse rows; it never
-- replaces Blizzard's or other addons' frames.
local _, AX = ...

local importBox

local function PlanLine(e)
  local l = AX.latest[e.id]
  local name = AX.ItemName(e.id)
  if e.a == "B" then
    local have = l and AX.BuyUpTo(l.s, e.p or 0) or 0
    return ("|cff66ff66BUY|r %s x%s at <= %s  |cff999999(%d there now)|r"):format(name, e.q or "?", AX.Money(e.p), have)
  elseif e.a == "S" then
    local mn = l and AX.Stats(l.s)
    return ("|cff66ccffSELL|r %s x%s at %s  |cff999999(low %s)|r"):format(name, e.q or "?", AX.Money(e.p), AX.Money(mn))
  end
  return "|cffccccccWATCH|r " .. name
end

-- Redraws what shows prices: browse-list tints and the Crafts window.
function AX.Refresh()
  AX.Tint()
  if AX.RefreshCrafts then
    AX.RefreshCrafts()
  end
end

local function Button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function CreateImport()
  local f = CreateFrame("Frame", "AuctionXImport", UIParent, "BackdropTemplate")
  f:SetSize(420, 96)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  f:SetBackdropColor(0, 0, 0, 0.92)
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText("Paste the AuctionX plan from Claude (Ctrl+V):")
  local eb = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  eb:SetSize(390, 22)
  eb:SetPoint("TOPLEFT", 16, -30)
  eb:SetAutoFocus(true)
  eb:SetMaxLetters(0)
  eb:SetScript("OnEscapePressed", function()
    f:Hide()
  end)
  local function apply()
    local ok, res = AX.SetPlan(eb:GetText())
    if ok then
      AX.Print(("plan imported: %d entries."):format(res))
      f:Hide()
      AX.Refresh()
    else
      AX.Print("|cffff6666" .. res .. "|r")
    end
  end
  eb:SetScript("OnEnterPressed", apply)
  Button(f, "Import", 90, apply):SetPoint("BOTTOMRIGHT", -108, 10)
  Button(f, "Clear plan", 90, function()
    AX.db.plan = nil
    f:Hide()
    AX.Refresh()
  end):SetPoint("BOTTOMRIGHT", -12, 10)
  f.eb = eb
  f:Hide()
  return f
end

function AX.ShowImport()
  importBox = importBox or CreateImport()
  importBox.eb:SetText("")
  importBox:Show()
end

---------------------------------------------------------------------------
-- Highlights: plan items in the browse list get a tint.
---------------------------------------------------------------------------
local COLORS = { B = { 0.2, 1, 0.3 }, S = { 0.3, 0.7, 1 }, W = { 1, 0.85, 0.2 } }
function AX.Tint()
  local list = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame and AuctionHouseFrame.BrowseResultsFrame.ItemList
  local box = list and list.ScrollBox
  if not box or not box.ForEachFrame then
    return
  end
  pcall(box.ForEachFrame, box, function(row)
    local data = row.GetElementData and row:GetElementData()
    local id = type(data) == "table" and data.itemKey and data.itemKey.itemID
    local e = id and AX.PlanFor(id)
    if e and not row.axGlow then
      row.axGlow = row:CreateTexture(nil, "OVERLAY")
      row.axGlow:SetAllPoints()
    end
    if row.axGlow then
      if e then
        local c = COLORS[e.a]
        row.axGlow:SetColorTexture(c[1], c[2], c[3], 0.18)
      end
      row.axGlow:SetShown(e ~= nil)
    end
  end)
end

local hooked = false
local function HookAH()
  if hooked or not AuctionHouseFrame then
    return
  end
  hooked = true
  local list = AuctionHouseFrame.BrowseResultsFrame and AuctionHouseFrame.BrowseResultsFrame.ItemList
  local box = list and list.ScrollBox
  if box and box.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
    pcall(box.RegisterCallback, box, ScrollBoxListMixin.Event.OnDataRangeChanged, function()
      AX.Tint()
    end, box)
  end
end

AX.On("AUCTION_HOUSE_SHOW", HookAH)
AX.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
  C_Timer.After(0, AX.Tint)
end)
AX.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function()
  C_Timer.After(0, AX.Tint)
end)

---------------------------------------------------------------------------
-- Tooltips: market line on every item seen, post hint on items you own, plan line.
---------------------------------------------------------------------------
local function AddTooltip(tt, id)
  if not id or not AX.db then
    return
  end
  local l, e = AX.latest[id], AX.PlanFor(id)
  if l then
    local mn, qty = AX.Stats(l.s)
    tt:AddLine(("AuctionX: low %s, %d listed (%s)"):format(AX.Money(mn), qty or 0, AX.Ago(l.t)), 0.4, 0.8, 1)
    if AX.Owned(id) then
      tt:AddLine("  post at " .. AX.Money(e and e.a == "S" and e.p or AX.PostPrice(l.s)), 0.4, 0.8, 1)
    end
  end
  if e then
    tt:AddLine("  plan: " .. PlanLine(e), 1, 1, 1)
  end
end

if TooltipDataProcessor and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
    if tt == GameTooltip or tt == ItemRefTooltip then
      AddTooltip(tt, data and data.id)
    end
  end)
else
  GameTooltip:HookScript("OnTooltipSetItem", function(tt)
    local _, link = tt:GetItem()
    AddTooltip(tt, link and tonumber(link:match("item:(%d+)")))
  end)
end

---------------------------------------------------------------------------
-- /ax
---------------------------------------------------------------------------
local function ParseId(arg)
  return tonumber(arg and (arg:match("item:(%d+)") or arg:match("^%s*(%d+)%s*$")))
end

SLASH_AUCTIONX1 = "/ax"
SLASH_AUCTIONX2 = "/auctionx"
SlashCmdList.AUCTIONX = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "crafts" or cmd == "c" then
    AX.ToggleCrafts()
  elseif cmd == "scan" then
    AX.StartFullScan()
  elseif cmd == "watchscan" then
    AX.StartWatchScan()
  elseif cmd == "post" then
    AX.TogglePost()
  elseif cmd == "ah" then
    AX.AHWindowCommand(rest)
  elseif cmd == "theme" or cmd == "themes" then
    AX.ThemeCommand(rest)
  elseif cmd == "opacity" or cmd == "alpha" then
    AX.OpacityCommand(rest)
  elseif cmd == "buy" then
    AX.CartBuyAll()
  elseif cmd == "cart" then
    AX.OpenTab("cart")
  elseif cmd == "chart" then
    AX.ToggleChart()
  elseif cmd == "candles" or cmd == "candle" then
    AX.CandlesCommand(ParseId(rest), rest:lower())
  elseif cmd == "import" then
    AX.ShowImport()
  elseif cmd == "watch" then
    local sub, arg = rest:match("^(%S*)%s*(.-)$")
    local id = ParseId(arg)
    if sub == "add" and id then
      AX.db.watch[id] = true
      AX.Print(AX.ItemName(id) .. " watched.")
    elseif (sub == "del" or sub == "remove") and id then
      AX.db.watch[id] = nil
      AX.Print(AX.ItemName(id) .. " removed.")
    elseif sub == "clear" then
      wipe(AX.db.watch)
      AX.Print("manual watchlist cleared.")
    elseif sub == "recipes" then
      AX.db.settings.watchRecipes = not AX.db.settings.watchRecipes
      AX.Print("recipe items in the watchlist: " .. (AX.db.settings.watchRecipes and "on" or "off"))
    else
      local names = {}
      for _, wid in ipairs(AX.WatchItems()) do
        names[#names + 1] = AX.ItemName(wid)
      end
      AX.Print(#names .. " watched: " .. table.concat(names, ", "))
    end
    AX.Refresh()
  else
    AX.Print(
      "/ax (crafts window), /ax scan (full scan), /ax watchscan, /ax import (paste a plan), /ax cart, /ax buy (Buy all, one step), /ax post (bag posting window on/off), /ax ah [reset|scale <n>|lock|filters|logo] (AH window), /ax chart (item page chart on/off), /ax candles [link or id] (candlestick window), /ax theme [name or number] (window colors), /ax opacity [60-100] (window see-through), /ax watch [add|del <link or id>|clear|recipes]"
    )
  end
end
