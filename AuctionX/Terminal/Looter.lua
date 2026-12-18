-- Modified for AuctionX on 2026-12-12 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: AuctionX Looter
-- Tracks a farming session's raw gold, looted items, elapsed time and gold per hour,
-- valuing every item with AuctionX's own AH prices (usual worth, market price, random
-- suffix prices, or vendor price), with gear never valued below its vendor price (or,
-- if you choose, the higher of that and its expected disenchant value). Off by default: enable with /axt looter.
--
-- Session state is saved per character in FI.db.looter[charKey], so a /reload keeps your
-- run intact. Logging out pauses the timer; logging back in within 2 minutes resumes it
-- automatically (without counting the reload time).
local FI = select(2, ...).Terminal

---@class AXT.Looter
local LT = {}
FI.Looter = LT

LT.PRICE_MODES = { "value", "market", "vendor" }
LT.PRICE_LABELS = { value = "Worth", market = "Market", vendor = "Vendor" }
LT.FLOOR_LABELS = { vendor = "vendor price", disenchant = "higher of disenchant value and vendor price" }
LT.QUALITY_NAMES = { [0] = "Poor+", [1] = "Common+", [2] = "Uncommon+", [3] = "Rare+", [4] = "Epic+" }

local RELOAD_GRACE = 120 -- seconds: a quick /reload resumes a running session automatically
local SELL_BATCH = 12    -- max items sold per click at a vendor (matches the 12-slot buyback tab)

-- ---------------------------------------------------------------------------
-- Settings helpers (off by default)
-- ---------------------------------------------------------------------------
function LT:Enabled()
  return FI.settings ~= nil and FI.settings.looter == true
end

function LT:SetEnabled(on)
  if not FI.settings then return end
  on = on and true or false
  FI.settings.looter = on
  if FI.LooterUI then
    if on then FI.LooterUI:Show() else FI.LooterUI:Hide() end
  end
  FI:Fire("FI_LOOTER_CHANGED")
end

function LT:PriceMode()
  local m = FI.settings and FI.settings.looterPrice
  if m == "market" or m == "vendor" then return m end
  return "value"
end

function LT:SetPriceMode(mode)
  if not FI.settings then return false end
  if mode == "worth" or mode == "usual" then mode = "value" end
  if mode ~= "value" and mode ~= "market" and mode ~= "vendor" then return false end
  FI.settings.looterPrice = mode
  FI:Fire("FI_LOOTER_CHANGED")
  return true
end

function LT:CyclePriceMode()
  local cur = self:PriceMode()
  local nextMode = cur == "value" and "market" or cur == "market" and "vendor" or "value"
  self:SetPriceMode(nextMode)
  return nextMode
end

function LT:MinQuality()
  local q = FI.settings and FI.settings.looterMinQuality
  if type(q) == "number" and q >= 0 and q <= 4 then return math.floor(q) end
  return 0
end

function LT:MinPrice()
  local p = FI.settings and FI.settings.looterMinPrice
  return (type(p) == "number" and p > 0) and math.floor(p) or 0
end

-- Trades with players count (on unless turned off)
function LT:TradesOn()
  return not FI.settings or FI.settings.looterTrades ~= false
end

function LT:UseCut()
  return FI.settings ~= nil and FI.settings.looterCut == true
end

-- Floor for gear: "vendor" (what an NPC pays) or "disenchant" (the higher of that and
-- the expected disenchant value). Vendor by default.
function LT:FloorMode()
  return (FI.settings and FI.settings.looterFloor == "disenchant") and "disenchant" or "vendor"
end

function LT:SetFloorMode(mode)
  if not FI.settings then return false end
  if mode == "de" or mode == "dust" then mode = "disenchant" end
  if mode ~= "vendor" and mode ~= "disenchant" then return false end
  FI.settings.looterFloor = mode
  FI:Fire("FI_LOOTER_CHANGED")
  return true
end

---Expected disenchant value of one item in copper (the AH cut on the materials taken
---off when the cut option is on), or nil when it can't be disenchanted or its
---materials have no price yet.
function LT:DisenchantValue(id)
  local D = FI.Disenchant
  if not (id and D and D.Value) then return nil end
  -- a Summary passes one memo so each material is priced once per refresh
  local ok, v = pcall(D.Value, D, id, nil, self._deMemo)
  if not ok or not v or v <= 0 then return nil end
  if self:UseCut() and FI.CutRate then v = v * (1 - FI:CutRate()) end
  return math.floor(v + 0.5)
end

function LT:VendorButtonEnabled()
  return self:Enabled() and (not FI.settings or FI.settings.looterVendorBtn ~= false)
end

-- ---------------------------------------------------------------------------
-- Session persistence (per character)
-- ---------------------------------------------------------------------------
local function charKey()
  local me = FI.Me and FI:Me() or "Me"
  local realm = GetRealmName and GetRealmName() or ""
  return realm ~= "" and (me .. " - " .. realm) or me
end

local function newSession()
  return {
    running = false,
    elapsed = 0,
    startedAt = nil,
    pausedOnLogout = nil,
    rawGold = 0,
    tradeGold = 0, -- gold in minus gold out, in trades with players
    items = {},
  }
end

function LT:Session()
  if not FI.db then
    self._mem = self._mem or newSession()
    return self._mem
  end
  FI.db.looter = FI.db.looter or {}
  local k = charKey()
  local s = FI.db.looter[k]
  if type(s) ~= "table" then
    s = newSession()
    FI.db.looter[k] = s
  end
  s.elapsed = tonumber(s.elapsed) or 0
  s.rawGold = tonumber(s.rawGold) or 0
  s.tradeGold = tonumber(s.tradeGold) or 0
  if type(s.items) ~= "table" then s.items = {} end
  return s
end

-- Active elapsed seconds in the current session
function LT:Elapsed(now)
  local s = self:Session()
  now = now or time()
  local e = s.elapsed or 0
  if s.running and s.startedAt then
    e = e + math.max(0, now - s.startedAt)
  end
  return e
end

function LT:IsRunning()
  return self:Session().running == true
end

function LT:Start(now)
  local s = self:Session()
  if s.running then return end
  s.running = true
  s.startedAt = now or time()
  s.pausedOnLogout = nil
  FI:Fire("FI_LOOTER_CHANGED")
end

function LT:Pause(now)
  local s = self:Session()
  if not s.running then return end
  now = now or time()
  if s.startedAt then
    s.elapsed = (s.elapsed or 0) + math.max(0, now - s.startedAt)
  end
  s.running = false
  s.startedAt = nil
  FI:Fire("FI_LOOTER_CHANGED")
end

function LT:ToggleTimer(now)
  if self:IsRunning() then self:Pause(now) else self:Start(now) end
end

function LT:Reset()
  local s = self:Session()
  s.running = false
  s.elapsed = 0
  s.startedAt = nil
  s.pausedOnLogout = nil
  s.rawGold = 0
  s.tradeGold = 0
  s.items = {}
  FI:Fire("FI_LOOTER_CHANGED")
end

-- Auto-start when looting into a fresh (empty, unstarted) session
local function autoStart(s, now)
  if not s.running and (s.elapsed or 0) == 0 and (s.rawGold or 0) == 0 and (s.tradeGold or 0) == 0 and next(s.items) == nil then
    s.running = true
    s.startedAt = now or time()
  end
end

-- ---------------------------------------------------------------------------
-- AuctionX item pricing
-- ---------------------------------------------------------------------------
---Returns unitPrice (copper), source ("worth"|"market"|"suffix"|"vendor"|"disenchant"|nil),
---quality, vendorPrice.
---Uses AuctionX's active market prices (usual worth or market price, with random-suffix
---pricing when available). Grey (quality 0) and Bind-on-Pickup items always use the floor.
---The floor is the vendor price, or with the "disenchant" floor mode the higher of the
---vendor price and the expected disenchant value; nothing is valued below it.
function LT:ItemPrice(id, link, fallbackQuality)
  if not id then return 0, nil, fallbackQuality or 1, 0 end
  local _, _, quality, _, _, _, _, _, _, _, vendor, _, _, bindType = FI.GetItemInfo(link or id)
  quality = quality ~= nil and quality or fallbackQuality
  vendor = tonumber(vendor) or 0
  local mode = self:PriceMode()

  -- The floor: vendor price, or the better of that and disenchanting
  local floor, floorSrc = vendor, vendor > 0 and "vendor" or nil
  if self:FloorMode() == "disenchant" and (quality or 0) >= 2 then
    local de = self:DisenchantValue(id)
    if de and de > floor then floor, floorSrc = de, "disenchant" end
  end

  -- Vendor-only mode, poor/grey junk, or Bind-on-Pickup items: the floor only
  if mode == "vendor" or quality == 0 or bindType == 1 then
    return floor, floorSrc, quality, vendor
  end

  local realm = FI.Realm and FI:Realm()
  local ahPrice, src

  -- Random-suffix gear: prefer the suffix's own AuctionX price when known
  if realm and link and FI.Suffix and FI.Suffix.FromLink then
    local variants = FI.Suffix:Variants(realm, id)
    local suffix = variants and FI.Suffix.FromLink(link)
    local variant = suffix and variants[suffix]
    if variant then
      if mode == "value" then
        ahPrice = (FI.Suffix.Value and FI.Suffix:Value(variant)) or variant.mkt
      else
        ahPrice = variant.mkt
      end
      if ahPrice and ahPrice > 0 then src = "suffix" end
    end
  end

  -- Standard AuctionX AH price
  if not ahPrice or ahPrice <= 0 then
    if mode == "value" then
      ahPrice = (FI.ValuePrice and FI:ValuePrice(id, realm)) or (FI.Price and FI:Price(id, realm))
      if ahPrice and ahPrice > 0 then src = "worth" end
    else
      ahPrice = FI.Price and FI:Price(id, realm)
      if ahPrice and ahPrice > 0 then src = "market" end
    end
  end

  if ahPrice and ahPrice > 0 then
    if self:UseCut() and FI.CutRate then
      ahPrice = ahPrice * (1 - FI:CutRate())
    end
    ahPrice = math.floor(ahPrice + 0.5)
    -- Never value an item below its floor (vendor, or disenchanting when chosen)
    if floor > ahPrice then
      return floor, floorSrc, quality, vendor
    end
    return ahPrice, src, quality, vendor
  end

  -- No AH price in AuctionX yet: fall back to the floor
  return floor, floorSrc, quality, vendor
end

-- ---------------------------------------------------------------------------
-- Loot & money parsing
-- ---------------------------------------------------------------------------
local function toPattern(fmt)
  local s = fmt:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
  s = s:gsub("%%%%s", "(.+)")
  s = s:gsub("%%%%d", "(%%d+)")
  return "^" .. s .. "$"
end

local LOOT_ONE  = toPattern(_G.LOOT_ITEM_SELF or "You receive loot: %s.")
local LOOT_MANY = toPattern(_G.LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.")

local function amountPattern(fmt, fallback)
  if type(fmt) == "string" and fmt:find("%%d") then
    local s = fmt:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
    return s:gsub("%%%%d", "(%%d+)")
  end
  return fallback
end

local PAT_GOLD   = amountPattern(_G.GOLD_AMOUNT, "(%d+)%s*[Gg]old")
local PAT_SILVER = amountPattern(_G.SILVER_AMOUNT, "(%d+)%s*[Ss]ilver")
local PAT_COPPER = amountPattern(_G.COPPER_AMOUNT, "(%d+)%s*[Cc]opper")

---Parse a CHAT_MSG_LOOT line for items YOU looted. Returns itemID, qty, link or nil.
function LT.ParseLoot(msg)
  if not FI.Readable(msg) then return nil, 0, nil end
  local link, n = msg:match(LOOT_MANY)
  if not link then link = msg:match(LOOT_ONE) end
  if not link then return nil, 0, nil end
  local id = FI:ItemIDFromLink(link)
  if not id then return nil, 0, nil end
  return id, tonumber(n) or 1, link
end

---Parse a CHAT_MSG_MONEY line into copper (or 0 if none).
function LT.ParseMoney(msg)
  if not FI.Readable(msg) then return 0 end
  local g = tonumber(msg:match(PAT_GOLD) or msg:match("(%d+)%s*[Gg]old")) or 0
  local s = tonumber(msg:match(PAT_SILVER) or msg:match("(%d+)%s*[Ss]ilver")) or 0
  local c = tonumber(msg:match(PAT_COPPER) or msg:match("(%d+)%s*[Cc]opper")) or 0
  return g * 10000 + s * 100 + c
end

local function itemKey(id, link)
  local suffix = link and FI.Suffix and FI.Suffix.FromLink and FI.Suffix.FromLink(link)
  return suffix and (id .. ":" .. suffix) or tostring(id)
end

function LT:RecordLoot(id, qty, link, now)
  if not id or not qty or qty <= 0 then return end
  now = now or time()
  local s = self:Session()
  autoStart(s, now)
  local k = itemKey(id, link)
  local entry = s.items[k]
  local name, _, quality = FI.GetItemInfo(link or id)
  local linkName = link and link:match("%[(.-)%]")
  if not entry then
    entry = {
      key = k,
      id = id,
      link = link,
      name = linkName or name or (FI.ItemName and FI:ItemName(id)) or ("Item " .. id),
      quality = quality,
      qty = qty,
      lastAt = now,
    }
    s.items[k] = entry
  else
    entry.qty = (entry.qty or 0) + qty
    entry.lastAt = now
    if link and not entry.link then entry.link = link end
    if quality ~= nil then entry.quality = quality end
    if (linkName or name) and (not entry.name or entry.name:match("^Item %d+$")) then
      entry.name = linkName or name
    end
  end
  FI:Fire("FI_LOOTER_CHANGED")
end

-- ---------------------------------------------------------------------------
-- Disenchanting: the gear was counted when you looted it, and its materials arrive as
-- loot too. A disenchant swaps one of that item out of the session for what it gave
-- (the real result replaces the estimate); materials from gear you didn't loot this
-- session aren't counted at all (they weren't farmed now).
-- ---------------------------------------------------------------------------
LT.DE_WINDOW = 10 -- seconds after a disenchant that its materials can arrive

---A disenchant just went through. itemID may be nil (we couldn't see which item).
function LT:OnDisenchant(itemID, now)
  now = now or time()
  local s = self:Session()
  local best
  if itemID then
    for _, e in pairs(s.items) do
      if e.id == itemID and (e.qty or 0) > 0 and (not best or (e.lastAt or 0) > (best.lastAt or 0)) then best = e end
    end
  end
  if best then
    best.qty = best.qty - 1
    if best.qty <= 0 then s.items[best.key] = nil end
    FI:Fire("FI_LOOTER_CHANGED")
  end
  self.deAt, self.deKeep = now, best ~= nil
end

---Loot that a recent disenchant gave: "keep" (it replaces looted gear), "skip" (gear
---from before this session), or nil (ordinary loot).
function LT:FromDisenchant(id, now)
  if not self.deAt or not (FI.Disenchant and FI.Disenchant.IsMaterial and FI.Disenchant.IsMaterial(id)) then return nil end
  if (now or time()) - self.deAt > self.DE_WINDOW then return nil end
  return self.deKeep and "keep" or "skip"
end

-- ---------------------------------------------------------------------------
-- Containers (clams, lockboxes, junkboxes, bags of loot): the same swap. Opening one
-- you looted this session takes it off the list, and everything its loot window gives
-- (items and coins) counts in its place; one you had before the session gives loot
-- that isn't counted. The window is open from LOOT_OPENED until LOOT_CLOSED, plus a
-- moment for the last loot lines to arrive.
-- ---------------------------------------------------------------------------
LT.BOX_GRACE = 2    -- seconds after the loot window closes that its loot can arrive
LT.BOX_MAX = 300    -- a container window never left open longer (a missed LOOT_CLOSED)

---A container's loot window opened. itemID is false/nil when we couldn't tell which.
function LT:OnContainerOpened(itemID, now)
  now = now or time()
  -- a disenchant's loot window comes from an item too: that's not a container
  if self.deAt and now - self.deAt <= self.DE_WINDOW then self.box = nil; return end
  local s = self:Session()
  local best
  if itemID then
    for _, e in pairs(s.items) do
      if e.id == itemID and (e.qty or 0) > 0 and (not best or (e.lastAt or 0) > (best.lastAt or 0)) then best = e end
    end
  end
  if best then
    best.qty = best.qty - 1
    if best.qty <= 0 then s.items[best.key] = nil end
    FI:Fire("FI_LOOTER_CHANGED")
  end
  self.box = { at = now, keep = best ~= nil }
end

function LT:OnLootClosed(now)
  if self.box and not self.box.closedAt then self.box.closedAt = now or time() end
end

---Loot (or coins) arriving now from an opened container: "keep" (it replaces a
---container looted this session), "skip" (one from before), or nil (not from one).
function LT:FromContainer(now)
  local b = self.box
  if not b then return nil end
  now = now or time()
  if now - b.at > self.BOX_MAX or (b.closedAt and now - b.closedAt > self.BOX_GRACE) then
    self.box = nil
    return nil
  end
  return b.keep and "keep" or "skip"
end

-- ---------------------------------------------------------------------------
-- Trades with players: gold you get counts, gold you pay comes off (the Trades line);
-- items you get are added like loot. Items you hand over that you looted this session
-- leave the list (what you got for them replaces them: sell farmed loot to a player and
-- the gold takes its place, never both); items from before the session just go.
-- ---------------------------------------------------------------------------
---t: { give = copper, take = copper, gave = { id, qty, ... }, got = { id, qty, ... } }
function LT:RecordTrade(t, now)
  if type(t) ~= "table" then return end
  now = now or time()
  local gave, got = t.gave or {}, t.got or {}
  local gold = (tonumber(t.take) or 0) - (tonumber(t.give) or 0)
  if gold == 0 and #gave == 0 and #got == 0 then return end
  local s = self:Session()
  autoStart(s, now)
  s.tradeGold = (s.tradeGold or 0) + gold
  for i = 1, #gave, 2 do
    local id, left = gave[i], gave[i + 1] or 1
    while left > 0 do
      local best
      for _, e in pairs(s.items) do
        if e.id == id and (e.qty or 0) > 0 and (not best or (e.lastAt or 0) > (best.lastAt or 0)) then best = e end
      end
      if not best then break end
      local n = math.min(left, best.qty)
      best.qty, left = best.qty - n, left - n
      if best.qty <= 0 then s.items[best.key] = nil end
    end
  end
  for i = 1, #got, 2 do
    self:RecordLoot(got[i], got[i + 1] or 1, nil, now)
  end
  FI:Fire("FI_LOOTER_CHANGED")
end

function LT:RecordMoney(copper, now)
  if not copper or copper <= 0 then return end
  now = now or time()
  local s = self:Session()
  autoStart(s, now)
  s.rawGold = (s.rawGold or 0) + copper
  FI:Fire("FI_LOOTER_CHANGED")
end

-- ---------------------------------------------------------------------------
-- Live session summary (always uses fresh AuctionX prices)
-- ---------------------------------------------------------------------------
---Computes live totals, GPH and sorted item rows using current AuctionX prices.
function LT:Summary(now)
  local s = self:Session()
  local elapsed = self:Elapsed(now)
  local minQ = self:MinQuality()
  local minP = self:MinPrice()
  local rows = {}
  local itemsValue, totalQty = 0, 0
  self._deMemo = {}

  for k, entry in pairs(s.items) do
    local unit, src, quality, vendor = self:ItemPrice(entry.id, entry.link, entry.quality)
    if quality ~= nil then entry.quality = quality end
    local q = quality ~= nil and quality or 1
    if q >= minQ and unit >= minP then
      local qty = entry.qty or 1
      local total = unit * qty
      itemsValue = itemsValue + total
      totalQty = totalQty + qty
      local name = entry.name
      if not name or name:match("^Item %d+$") then
        local live = (entry.link and entry.link:match("%[(.-)%]")) or (FI.ItemName and FI:ItemName(entry.id))
        if live then name = live; entry.name = live end
      end
      rows[#rows + 1] = {
        key = k,
        id = entry.id,
        link = entry.link,
        name = name or ("Item " .. entry.id),
        quality = q,
        qty = qty,
        unit = unit,
        total = total,
        source = src,
        vendor = vendor,
        lastAt = entry.lastAt or 0,
      }
    end
  end

  self._deMemo = nil

  table.sort(rows, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    if a.lastAt ~= b.lastAt then return a.lastAt > b.lastAt end
    return (a.name or "") < (b.name or "")
  end)

  local rawGold = s.rawGold or 0
  local tradeGold = s.tradeGold or 0
  local total = rawGold + tradeGold + itemsValue
  local gph = elapsed > 0 and math.floor(total * 3600 / elapsed + 0.5) or 0

  return {
    running = s.running == true,
    elapsed = elapsed,
    rawGold = rawGold,
    tradeGold = tradeGold,
    itemsValue = itemsValue,
    total = total,
    gph = gph,
    itemCount = totalQty,
    kindCount = #rows,
    rows = rows,
  }
end

-- ---------------------------------------------------------------------------
-- Safe grey/junk vendor helper (up to 12 items per click so buyback always works)
-- ---------------------------------------------------------------------------
function LT:GreySummary()
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
    return 0, 0, {}
  end
  local count, value, slots = 0, 0, {}
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isLocked and not info.hasNoValue then
        local _, _, q, _, _, _, _, _, _, _, sell = FI.GetItemInfo(info.hyperlink or info.itemID)
        q = info.quality ~= nil and info.quality or q
        sell = tonumber(sell) or 0
        if q == 0 and sell > 0 then
          local n = info.stackCount or 1
          count = count + 1
          value = value + sell * n
          slots[#slots + 1] = { bag = bag, slot = slot, qty = n, value = sell * n }
        end
      end
    end
  end
  return count, value, slots
end

function LT:SellGreys()
  if not (_G.MerchantFrame and _G.MerchantFrame:IsShown()) then
    return 0, 0, 0
  end
  local useItem = (C_Container and C_Container.UseContainerItem) or UseContainerItem
  if not useItem then return 0, 0, 0 end
  local totalCount, _, slots = self:GreySummary()
  if totalCount == 0 then return 0, 0, 0 end
  local sold, earned = 0, 0
  for i = 1, math.min(SELL_BATCH, #slots) do
    local e = slots[i]
    useItem(e.bag, e.slot)
    sold = sold + 1
    earned = earned + e.value
  end
  return sold, earned, math.max(0, totalCount - sold)
end

-- ---------------------------------------------------------------------------
-- Slash command: /axt looter [on|off|start|pause|reset|price|floor|quality|min|cut|resetpos|help]
-- ---------------------------------------------------------------------------
local QUALITY_PARSE = {
  ["0"] = 0, all = 0, poor = 0, grey = 0, gray = 0,
  ["1"] = 1, common = 1, white = 1,
  ["2"] = 2, uncommon = 2, green = 2,
  ["3"] = 3, rare = 3, blue = 3,
  ["4"] = 4, epic = 4, purple = 4,
}

function LT:Command(rest)
  rest = (rest or ""):match("^%s*(.-)%s*$")
  local sub, arg = rest:match("^(%S+)%s*(.*)$")
  sub = (sub or ""):lower()
  arg = (arg or ""):match("^%s*(.-)%s*$")

  if sub == "" then
    self:SetEnabled(not self:Enabled())
    FI:Print("AuctionX Looter is now %s.", self:Enabled() and "on" or "off")
  elseif sub == "on" or sub == "show" then
    self:SetEnabled(true)
    FI:Print("AuctionX Looter is now on.")
  elseif sub == "off" or sub == "hide" then
    self:SetEnabled(false)
    FI:Print("AuctionX Looter is now off.")
  elseif sub == "start" or sub == "resume" then
    if not self:Enabled() then self:SetEnabled(true) end
    self:Start()
    FI:Print("AuctionX Looter timer started.")
  elseif sub == "pause" or sub == "stop" then
    self:Pause()
    FI:Print("AuctionX Looter timer paused.")
  elseif sub == "reset" or sub == "clear" then
    self:Reset()
    FI:Print("AuctionX Looter session reset.")
  elseif sub == "resetpos" then
    if FI.settings then FI.settings.looterPos = nil end
    if FI.LooterUI then FI.LooterUI:Place() end
    FI:Print("AuctionX Looter moved back to its default position.")
  elseif sub == "price" or sub == "source" then
    if arg == "" then
      FI:Print("AuctionX Looter price source: %s (/axt looter price worth|market|vendor).", LT.PRICE_LABELS[self:PriceMode()])
    elseif self:SetPriceMode(arg:lower()) then
      FI:Print("AuctionX Looter price source set to %s.", LT.PRICE_LABELS[self:PriceMode()])
    else
      FI:Print("Usage: /axt looter price worth|market|vendor")
    end
  elseif sub == "floor" or sub == "de" or sub == "disenchant" then
    local a = arg:lower()
    if sub ~= "floor" and a == "" then a = "toggle" end
    if a == "on" then a = "disenchant" elseif a == "off" then a = "vendor" end
    if a == "toggle" then a = self:FloorMode() == "disenchant" and "vendor" or "disenchant" end
    if a == "" then
      FI:Print("AuctionX Looter floor: %s (/axt looter floor vendor|disenchant).", LT.FLOOR_LABELS[self:FloorMode()])
    elseif self:SetFloorMode(a) then
      FI:Print("AuctionX Looter floor set to %s.", LT.FLOOR_LABELS[self:FloorMode()])
    else
      FI:Print("Usage: /axt looter floor vendor|disenchant")
    end
  elseif sub == "quality" or sub == "minquality" then
    local q = QUALITY_PARSE[arg:lower()]
    if q ~= nil then
      FI.settings.looterMinQuality = q
      FI:Fire("FI_LOOTER_CHANGED")
      FI:Print("AuctionX Looter minimum quality set to %s.", LT.QUALITY_NAMES[q])
    else
      FI:Print("AuctionX Looter minimum quality: %s. Usage: /axt looter quality poor|common|uncommon|rare|epic", LT.QUALITY_NAMES[self:MinQuality()])
    end
  elseif sub == "min" or sub == "minprice" then
    if arg == "" then
      local cur = self:MinPrice()
      FI:Print("AuctionX Looter minimum item value: %s (/axt looter min 50s, or 0 for all).", cur > 0 and FI.Money(cur) or "none")
    else
      local copper = arg == "0" and 0 or FI.ParseMoney(arg)
      if not copper then
        FI:Print("Couldn't read \"%s\". Try 50s, 1g or 0.", arg)
      else
        FI.settings.looterMinPrice = copper
        FI:Fire("FI_LOOTER_CHANGED")
        FI:Print("AuctionX Looter minimum item value: %s.", copper > 0 and FI.Money(copper) or "none")
      end
    end
  elseif sub == "trades" or sub == "trade" then
    local a = arg:lower()
    local nextVal = a == "on" and true or a == "off" and false or (not self:TradesOn())
    FI.settings.looterTrades = nextVal
    FI:Fire("FI_LOOTER_CHANGED")
    FI:Print("AuctionX Looter %s trades with players.", nextVal and "counts" or "doesn't count")
  elseif sub == "cut" then
    local cur = self:UseCut()
    local nextVal = arg:lower() == "on" and true or arg:lower() == "off" and false or (not cur)
    FI.settings.looterCut = nextVal
    FI:Fire("FI_LOOTER_CHANGED")
    FI:Print("AuctionX Looter AH cut (%s) is now %s.", FI:CutText(), nextVal and "subtracted" or "not subtracted")
  else
    FI:Print("AuctionX Looter (%s): /axt looter [on|off|start|pause|reset|price|floor|quality|min|cut|trades|resetpos]", self:Enabled() and "on" or "off")
  end
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
FI:On("CHAT_MSG_LOOT", function(_, msg)
  if not LT:Enabled() then return end
  local id, qty, link = LT.ParseLoot(msg)
  if id and LT:FromDisenchant(id) ~= "skip" and LT:FromContainer() ~= "skip" then LT:RecordLoot(id, qty, link) end
end)

-- Which container a loot window came from: its loot comes from an item ("Item-..."
-- GUID), not a corpse or an object. Returns the item's ID, false when it's a container
-- we can't name, or nil when the loot isn't from an item.
local function lockedBagItem()
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then return nil end
  local found
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.isLocked then
        if found then return nil end -- more than one: can't tell
        found = info.itemID
      end
    end
  end
  return found
end
function LT.ContainerLooted()
  if not (GetNumLootItems and GetLootSourceInfo) then return nil end
  for slot = 1, GetNumLootItems() or 0 do
    local guid = GetLootSourceInfo(slot)
    if type(guid) == "string" and guid:match("^Item%-") then
      local id = C_Item and C_Item.GetItemIDByGUID and C_Item.GetItemIDByGUID(guid)
      if not id then
        local ok, locked = pcall(lockedBagItem)
        id = ok and locked or nil
      end
      return id or false
    end
  end
  return nil
end

FI:On("LOOT_OPENED", function()
  if not LT:Enabled() then return end
  local ok, id = pcall(LT.ContainerLooted)
  if ok and id ~= nil then LT:OnContainerOpened(id or nil)
  else LT.box = nil end -- a corpse, a chest, fishing: ordinary loot
end)

FI:On("LOOT_CLOSED", function()
  if LT:Enabled() then LT:OnLootClosed() end
end)

FI:On("FI_TRADE_COMPLETE", function(_, t)
  if LT:Enabled() and LT:TradesOn() then LT:RecordTrade(t) end
end)

FI:On("FI_DISENCHANTED", function(_, itemID)
  if LT:Enabled() then LT:OnDisenchant(itemID) end
end)

FI:On("CHAT_MSG_MONEY", function(_, msg)
  if not LT:Enabled() then return end
  local copper = LT.ParseMoney(msg)
  if copper > 0 and LT:FromContainer() ~= "skip" then LT:RecordMoney(copper) end
end)

FI:On("PLAYER_LOGOUT", function()
  if not FI.db then return end
  local s = LT:Session()
  if s.running then
    local now = time()
    LT:Pause(now)
    s.pausedOnLogout = now
  end
end)

FI:On("FI_READY", function()
  local s = LT:Session()
  if s.pausedOnLogout then
    local away = time() - s.pausedOnLogout
    s.pausedOnLogout = nil
    if LT:Enabled() and away >= 0 and away <= RELOAD_GRACE then
      LT:Start()
    end
  end
  if LT:Enabled() and FI.LooterUI then
    FI.LooterUI:Show()
  end
end)
