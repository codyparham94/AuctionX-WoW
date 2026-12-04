-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: Auction House value on every item tooltip (bags, bank, mail, links...)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal

local function vendorPrice(itemID)
  local sell = select(11, FI.GetItemInfo(itemID))
  return sell and sell > 0 and sell or nil
end

-- How many are in the hovered stack, when the tooltip is for a bag slot. The owner
-- can be any addon's button, with fields of any type under these names (a text label
-- called "count", a function called "Count"...): only numbers and real labels are
-- read, and nothing here may throw.
local function readCount(owner)
  if type(owner.count) == "number" then return owner.count end
  if owner.GetBagID and owner.GetID and C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(owner:GetBagID(), owner:GetID())
    if type(info) == "table" and type(info.stackCount) == "number" then return info.stackCount end
  end
  local label = owner.Count
  if type(label) == "table" and type(label.GetText) == "function" then
    return tonumber(label:GetText() or "")
  end
end
local function stackCount(tooltip)
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  if type(owner) ~= "table" then return 1 end
  local ok, count = pcall(readCount, owner)
  count = ok and tonumber(count) or nil
  return (count and count > 1) and math.floor(count) or 1
end

-- The lines you can turn on and off (Options in the AuctionX window), in the order
-- they show. Saved in settings.tooltipLines; a line is on unless it's set to false.
FI.TOOLTIP_LINES = {
  { key = "vendor", label = "Vendor", hint = "What a vendor pays for the whole stack" },
  { key = "vendorEach", label = "Vendor (ea)", hint = "What a vendor pays for one (shown on stacks)" },
  { key = "market", label = "Market", hint = "The AH market price of the whole stack" },
  { key = "marketEach", label = "Market (ea)", hint = "The AH market price of one (shown on stacks)" },
  { key = "usual", label = "Worth", hint = "What it's usually worth (its last 3 days), shown when the market price right now is far above that: one odd listing can't make it look valuable. Net Worth counts this." },
  { key = "tsm", label = "TSM", hint = "TradeSkillMaster's price for the whole stack, when TSM is installed (/axt tsm picks which)" },
  { key = "de", label = "Disenchant", hint = "What its disenchant materials are worth" },
  { key = "cap", label = "Buy cap", hint = "Your quick-buy cap for the item, if you set one" },
  { key = "qty", label = "Buy quantity", hint = "The smallest listing your quick-buy key takes (/axt quantity), shown under a buy cap" },
}

-- What each tooltip last got, so the same item isn't added twice in one frame. Kept
-- here rather than as fields on the game's tooltips: AuctionX keeps its notes off
-- Blizzard's frames (whatever an addon writes there is tainted).
local lastAdded = setmetatable({}, { __mode = "k" })

-- A few clean lines: Vendor, Market, Disenchant (for the whole stack), the price of
-- one on a stack, and your buy cap. The one that pays most is green. Hold Shift for
-- the details.
local function addLines(tooltip, itemID, link)
  if not FI.db or not FI.settings.tooltip or not itemID then return end
  local last = lastAdded[tooltip]
  if last and last.id == itemID and last.t == GetTime() then return end
  local realm = FI:Realm()
  local it = realm and FI:Item(itemID)
  local market = it and it.mkt
  -- gear with random suffixes: this suffix's own price ("of the Owl"), not the mix of
  -- every suffix; when this suffix hasn't been seen, say the price is for any suffix
  local variants = realm and FI.Suffix:Variants(realm, itemID)
  local suffix = variants and FI.Suffix.FromLink(link)
  local variant = suffix and variants[suffix]
  local marketLabel = "Market"
  if variant then
    market = variant.mkt
    marketLabel = "Market |cff9e998f" .. (FI.Suffix:Label(itemID, variant) or "this suffix") .. "|r"
  elseif variants then
    marketLabel = "Market |cff9e998f(any suffix)|r"
  end
  local vendor = vendorPrice(itemID)
  -- last known material prices, however old (the line says so when they're over a day)
  local de, deComplete, deParts = FI.Disenchant:Value(itemID, FI.Disenchant.LAST_KNOWN)
  -- your quick-buy cap for this item, if you set one (/axt buycap)
  local cap = FI.QuickBuy and FI.QuickBuy:Caps()[itemID]
  local on = FI.settings.tooltipLines or {}
  -- TradeSkillMaster's price, when it's installed (only shown: never saved)
  local tsm = on.tsm ~= false and FI.TSM:Price(itemID) or nil
  if not (market or vendor or de or cap or tsm) then return end
  local count = stackCount(tooltip)
  local shift = IsShiftKeyDown()
  local soft, up = FI.colors.soft, FI.colors.up

  -- the lines you've left on: { label, key, value, prefix, each, text }. each: the price
  -- of one, not of the whole stack. text: shown as it is, for a line that isn't money.
  -- With nothing to show, AuctionX adds nothing at all.
  local stack = count > 1
  local rows, any = {}, false
  local function add(setting, label, key, value, prefix, each, text)
    if on[setting] == false then return end
    rows[#rows + 1] = { label, key, value, prefix, each, text }
    any = any or value ~= nil
  end
  add("vendor", "Vendor", "vendor", vendor)
  if stack and vendor then add("vendorEach", "Vendor (ea)", "vendor", vendor, nil, true) end
  add("market", marketLabel, "market", market)
  if stack and market then add("marketEach", "Market (ea)", "market", market, nil, true) end
  -- the market right now far above what it usually goes for (one odd listing on a thin
  -- market): what it's really worth, the value Net Worth and the bag total use
  if market and not variant then
    local usual = FI:ValuePrice(itemID, realm)
    if usual and usual < market * 0.67 then
      add("usual", "Worth |cff9e998f(usual price)|r", "market", usual)
    end
  end
  if tsm then
    local src = FI.TSM:Source()
    add("tsm", src == FI.TSM.DEFAULT_SOURCE and "TSM market" or ("TSM |cff9e998f" .. src .. "|r"), "tsm", tsm)
  end
  if de then
    local oldest = deParts and FI.Disenchant:OldestPrice(deParts)
    local old = oldest and time() - oldest > 86400
    add("de", old and ("Disenchant |cff9e998f(mats %s)|r"):format(FI.Ago(oldest)) or "Disenchant", "de", de, "~")
  end
  -- a cap is always a price each
  if cap then
    add("cap", stack and "Buy cap (ea)" or "Buy cap", "cap", cap, nil, true)
    -- ...and the smallest listing the quick-buy key takes goes with it (/axt quantity:
    -- one number for every item)
    local min = FI.QuickBuy:MinQty()
    add("qty", "Buy quantity", "qty", nil, nil, nil, min > 1 and (FI.Number(min) .. " or more") or "any")
  end
  if not any then return end

  -- what each way actually pays you: the vendor pays in full, the AH pays what
  -- you'd sell for (cheapest listing or market, whichever is lower) minus its 5% cut
  local sell = market and (variant and market or FI.Crafting:SellPrice(itemID) or market)
  local net = {
    vendor = vendor,
    market = sell and sell * (1 - FI:CutRate()),
    de = de and de * (1 - FI:CutRate()),
  }
  local best, bestV
  for k, v in pairs(net) do
    if v and (not bestV or v > bestV) then best, bestV = k, v end
  end

  -- header: name on the left, how fresh the price is on the right
  local age
  if variant then
    age = "scanned " .. FI.Ago(variant.seen)
  elseif it and FI.Pack.Is(it) then
    age = "Blizzard, " .. FI.Ago(it.packT)
  elseif it and it.imported and (not it.seen or it.imported > it.seen) then
    age = "Auctionator, " .. FI.Ago(it.imported)
  elseif it and it.seen then
    age = "scanned " .. FI.Ago(it.seen)
  elseif not market then
    age = "not seen on the AH"
  end
  tooltip:AddLine(" ")
  tooltip:AddDoubleLine("|cffffd100AuctionX|r" .. (count > 1 and ("  |cff9e998fx%d|r"):format(count) or ""),
    age and ("|cff9e998f%s|r"):format(age) or "")

  for _, row in ipairs(rows) do
    local label, key, value, prefix, each = row[1], row[2], row[3], row[4], row[5]
    local r, g, b = soft[1], soft[2], soft[3]
    local vr, vg, vb = 1, 1, 1
    if best == key then r, g, b = up[1], up[2], up[3]; vr, vg, vb = up[1], up[2], up[3] end
    local text = row[6] or (value and ((prefix or "") .. FI.Coins(value * (each and 1 or count))) or "|cff9e998f-|r")
    tooltip:AddDoubleLine(label, text, r, g, b, vr, vg, vb)
  end

  if shift then
    local function detail(label, value)
      tooltip:AddDoubleLine("   " .. label, value, soft[1], soft[2], soft[3], soft[1], soft[2], soft[3])
    end
    if variant and (on.market ~= false or on.marketEach ~= false) then
      detail("Lowest now", (variant.qty or 0) > 0 and variant.min and FI.Coins(variant.min) or "none listed")
      local usual = FI.Suffix:Value(variant, time())
      if usual then detail("Usual (14 days)", FI.Coins(usual)) end
      detail("Priced by this suffix only", "")
    elseif it and market and (on.market ~= false or on.marketEach ~= false) then
      local st = FI.History.Stats(it, time())
      if st.min then detail("Lowest now", FI.Coins(st.min))
      elseif it.seen and it.seen == realm.lastScan and not FI.Pack.Is(it) then detail("Lowest now", "none listed") end
      if st.c7 then detail("7 day change", FI.ColoredPercent(st.c7)) end
      if st.soldPerDay then detail("Est. sold / day", FI.Number(st.soldPerDay)) end
    end
    if de and deParts and on.de ~= false then
      for _, p in ipairs(deParts) do
        local qty = p.qty % 1 == 0 and tostring(p.qty) or ("%.1f"):format(p.qty)
        local pct = p.chance < 0.01 and ("%.1f"):format(p.chance * 100) or math.floor(p.chance * 100 + 0.5)
        local priceAge = p.t and time() - p.t > 86400 and (" |cff9e998f(" .. FI.Ago(p.t) .. ")|r") or ""
        detail(("%s%%  %s x%s%s"):format(pct, FI:ItemName(p.id), qty, p.converted and " (3:1 essence)" or ""),
          p.price and (FI.Coins(p.price * p.qty) .. priceAge) or "no price")
      end
      if not deComplete then detail("Some materials have no AH price yet", "") end
      local n = FI.Disenchant:Samples(itemID)
      if n > 0 then detail(("Odds include %d of your disenchants"):format(n), "") end
    end
    tooltip:AddLine("|cff9e998fGreen pays the most after the " .. FI:CutText() .. " AH cut.|r")
  end
  lastAdded[tooltip] = { id = itemID, t = GetTime() }
  tooltip:Show()
end

-- the item and its link (the link carries a random suffix)
local function itemFromTooltip(tooltip, data)
  local link
  if tooltip.GetItem then
    local ok, _, l = pcall(tooltip.GetItem, tooltip)
    if ok then link = l end
  end
  if not link and data and type(data.hyperlink) == "string" then link = data.hyperlink end
  if data and data.id then return data.id, link end
  return FI:ItemIDFromLink(link), link
end

-- This runs on every hover, with any addon's tooltip owners: a mistake here used to be
-- an error on every hover (99 in one session). It's caught and reported once a session.
local reported
local function safeAdd(tooltip, data)
  local ok, err = pcall(function() addLines(tooltip, itemFromTooltip(tooltip, data)) end)
  if not ok and not reported then
    reported = true
    geterrorhandler()(err)
  end
end

FI:On("PLAYER_LOGIN", function()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
      if tooltip == GameTooltip or tooltip == ItemRefTooltip or tooltip == ShoppingTooltip1 then
        safeAdd(tooltip, data)
      end
    end)
  else
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
      tip:HookScript("OnTooltipSetItem", function(self) safeAdd(self) end)
    end
  end
end)
