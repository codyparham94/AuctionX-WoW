-- AuctionX Gear Upgrades: the best auction house upgrade for every equipment slot,
-- for the character's level and spec, from the last full scan.
--
-- How it works (AuctionX's own code and numbers):
--   * Every weapon and armor piece listed in the terminal's last scan is a candidate; a
--     random-suffix item ("... of the Monkey") is one candidate per suffix, at that
--     suffix's own lowest price (Terminal/Suffix.lua).
--   * An item's score = the sum of its stats x the spec's weight for each stat
--     (WEIGHTS below). Weapons add their DPS x the spec's DPS weight for that slot.
--   * The upgrade is the candidate's score minus what you wear in that slot now (rings and
--     trinkets: the weaker of the two). % = that gain over the worn item's score.
--   * BEST in a slot = the most upgrade per gold: gain / (price + a base cost that grows
--     with level), so a tiny upgrade for a few copper doesn't beat a real one. Rich mode:
--     the biggest upgrade within the max price.
-- Buying: one click searches the item, the next click (on the price the game sends) buys
-- it. Nothing is sent without a click.
local _, AX = ...

local UP = {}
AX.Upgrades = UP

UP.MAX_LEVEL = 60
UP.SPECS = { "Arms", "Fury", "Protection" }
UP.DEFAULT_MAX = 500000 -- 50g: the default max price per item
UP.OPTIONS = 40 -- other options listed per slot
UP.SEARCH_WAIT = 8 -- seconds a buy search may go unanswered
UP.PRICE_MOVED = 1.1 -- a listing this much over the scan's price is flagged on the confirm

-- Stat weights per point, as the game's GetItemStats reports them. On WoW Forever the
-- percent stats come as ratings (crit: 14 for 1%, hit 10, dodge 12, parry 15, block 5), so
-- those weights are per rating point. DPS = weapon damage per second.
UP.WEIGHTS = {
  Arms = {
    STRENGTH = 1.0,
    AGILITY = 0.6,
    STAMINA = 0.3,
    ATTACK_POWER = 0.5,
    CRIT_RATING = 0.7,
    HIT_RATING = 0.8,
    HASTE_RATING = 0.5,
    EXPERTISE_RATING = 0.6,
    ARMOR = 0.01,
    DEFENSE_SKILL_RATING = 0.1,
    DODGE_RATING = 0.1,
    PARRY_RATING = 0.1,
    DPS = 7.0,
  },
  Fury = {
    STRENGTH = 1.0,
    AGILITY = 0.65,
    STAMINA = 0.3,
    ATTACK_POWER = 0.5,
    CRIT_RATING = 0.75,
    HIT_RATING = 0.9,
    HASTE_RATING = 0.6,
    EXPERTISE_RATING = 0.6,
    ARMOR = 0.01,
    DEFENSE_SKILL_RATING = 0.1,
    DODGE_RATING = 0.1,
    PARRY_RATING = 0.1,
    DPS = 5.0,
  },
  Protection = {
    STAMINA = 1.0,
    ARMOR = 0.05,
    DEFENSE_SKILL_RATING = 1.2,
    DODGE_RATING = 1.0,
    PARRY_RATING = 0.7,
    BLOCK_RATING = 0.6,
    BLOCK_VALUE = 0.35,
    STRENGTH = 0.5,
    AGILITY = 0.55,
    ATTACK_POWER = 0.15,
    HIT_RATING = 0.5,
    CRIT_RATING = 0.2,
    EXPERTISE_RATING = 0.4,
    DPS = 1.5,
  },
}
-- share of the spec's DPS weight a weapon gets in each weapon slot
UP.DPS_SHARE = {
  Arms = { mainhand = 1, offhand = 0, ranged = 0.15 },
  Fury = { mainhand = 1, offhand = 0.5, ranged = 0.15 },
  Protection = { mainhand = 1, offhand = 0, ranged = 0.2 },
}

-- GetItemStats keys -> our names (the "ITEM_MOD_" and "_SHORT" parts are taken off first)
local ALIAS = {
  RESISTANCE0_NAME = "ARMOR",
  EXTRA_ARMOR = "ARMOR",
  CRIT_MELEE_RATING = "CRIT_RATING",
  HIT_MELEE_RATING = "HIT_RATING",
  HASTE_MELEE_RATING = "HASTE_RATING",
  DAMAGE_PER_SECOND = "DPS",
  DEFENSE_SKILL = "DEFENSE_SKILL_RATING",
}
-- one stat the game may report under two keys (crit as both CRIT and CRIT_MELEE): count it once
local ONCE = { CRIT_RATING = true, HIT_RATING = true, HASTE_RATING = true }

function UP.NormaliseStats(raw)
  local out = {}
  for k, v in pairs(raw or {}) do
    if type(v) == "number" then
      local n = tostring(k):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", "")
      n = ALIAS[n] or n
      if ONCE[n] then
        out[n] = math.max(out[n] or 0, v)
      else
        out[n] = (out[n] or 0) + v
      end
    end
  end
  return out
end

-- Equipment slots: inventory slot ids, and the item types that go there.
-- Weapon slots (mainhand, offhand) take what the spec uses (UP.WeaponLocs).
UP.SLOTS = {
  { key = "head", label = "Head", inv = { 1 }, locs = { INVTYPE_HEAD = true } },
  { key = "neck", label = "Neck", inv = { 2 }, locs = { INVTYPE_NECK = true } },
  { key = "shoulder", label = "Shoulder", inv = { 3 }, locs = { INVTYPE_SHOULDER = true } },
  { key = "back", label = "Back", inv = { 15 }, locs = { INVTYPE_CLOAK = true } },
  { key = "chest", label = "Chest", inv = { 5 }, locs = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
  { key = "wrist", label = "Wrist", inv = { 9 }, locs = { INVTYPE_WRIST = true } },
  { key = "hands", label = "Hands", inv = { 10 }, locs = { INVTYPE_HAND = true } },
  { key = "waist", label = "Waist", inv = { 6 }, locs = { INVTYPE_WAIST = true } },
  { key = "legs", label = "Legs", inv = { 7 }, locs = { INVTYPE_LEGS = true } },
  { key = "feet", label = "Feet", inv = { 8 }, locs = { INVTYPE_FEET = true } },
  { key = "rings", label = "Rings", inv = { 11, 12 }, locs = { INVTYPE_FINGER = true } },
  { key = "trinkets", label = "Trinkets", inv = { 13, 14 }, locs = { INVTYPE_TRINKET = true } },
  { key = "mainhand", label = "Main Hand", inv = { 16 }, weapon = true },
  { key = "offhand", label = "Off Hand", inv = { 17 }, weapon = true },
  {
    key = "ranged",
    label = "Ranged",
    inv = { 18 },
    locs = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true },
  },
}
UP.SLOT = {}
for _, s in ipairs(UP.SLOTS) do
  UP.SLOT[s.key] = s
end

local ONE_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_WEAPON = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true }
local TWO_HAND = { INVTYPE_2HWEAPON = true }
local SHIELD = { INVTYPE_SHIELD = true }
UP.DUAL_WIELD_LEVEL = 20

-- What goes in a weapon slot for this spec and level. nil: the slot isn't used (Arms'
-- off hand: a two-hander takes both).
function UP.WeaponLocs(spec, key, level)
  if key == "mainhand" then
    return spec == "Arms" and TWO_HAND or ONE_HAND
  end
  if spec == "Protection" then
    return SHIELD
  end
  if spec == "Fury" and (level or 1) >= UP.DUAL_WIELD_LEVEL then
    return OFF_WEAPON
  end
  return nil
end

-- What a warrior can use. Weapons (class 2) by subclass: axes, maces, swords (1H and 2H),
-- polearms, staves, fist weapons, daggers, bows, guns, crossbows, thrown. Armor (class 4):
-- miscellaneous (rings, necks, trinkets), cloth, leather, mail, plate, shields.
UP.USABLE = {
  [2] = {
    [0] = true,
    [1] = true,
    [2] = true,
    [3] = true,
    [4] = true,
    [5] = true,
    [6] = true,
    [7] = true,
    [8] = true,
    [10] = true,
    [13] = true,
    [15] = true,
    [16] = true,
    [18] = true,
  },
  [4] = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [6] = true },
}

function UP.Score(stats, spec, slotKey)
  local w = UP.WEIGHTS[spec]
  if not (w and stats) then
    return 0
  end
  local s = 0
  for k, v in pairs(stats) do
    if k == "DPS" then
      local share = (UP.DPS_SHARE[spec] or {})[slotKey] or 0
      s = s + v * (w.DPS or 0) * share
    else
      s = s + v * (w[k] or 0)
    end
  end
  return s
end

-- What BEST adds to a price: an upgrade must be worth this much more than nothing. Grows
-- with level as gold does (10s at 10, 90s at 30, 2g50 at 50, 3g60 at 60).
function UP.BaseCost(level)
  level = math.max(1, level or 1)
  return level * level * 10
end

-- Upgrade per copper, the BEST rule's measure (higher = better)
function UP.Value(gain, price, level)
  return gain / ((price or 0) + UP.BaseCost(level))
end

---------------------------------------------------------------------------
-- Item info and stats (cached for the session)
---------------------------------------------------------------------------
local GetItemInfo = function(...)
  local f = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
  return f(...)
end
local GetItemInfoInstant = function(...)
  local f = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  if not f then
    return nil
  end
  return f(...)
end
local GetItemStats = function(link)
  local f = (C_Item and C_Item.GetItemStats) or _G.GetItemStats
  if not f then
    return nil
  end
  local ok, t = pcall(f, link)
  return ok and t or nil
end

local infoCache, statCache = {}, {}
UP.pending = 0

-- { loc, class, sub, level (required), quality, name, icon } or nil (not gear / not loaded)
function UP.Info(id)
  local c = infoCache[id]
  if c ~= nil then
    return c or nil
  end
  local _, _, _, loc, icon, class, sub = GetItemInfoInstant(id)
  if not class then
    return nil
  end
  if (class ~= 2 and class ~= 4) or not loc or loc == "" then
    infoCache[id] = false
    return nil
  end
  local name, _, quality, _, minLevel = GetItemInfo(id)
  if not name then
    UP.pending = UP.pending + 1
    if C_Item and C_Item.RequestLoadItemDataByID then
      pcall(C_Item.RequestLoadItemDataByID, id)
    end
    return nil
  end
  c = { loc = loc, class = class, sub = sub, level = minLevel or 0, quality = quality or 1, name = name, icon = icon }
  infoCache[id] = c
  return c
end

function UP.Stats(link)
  local c = statCache[link]
  if c == nil then
    local raw = GetItemStats(link)
    c = raw and UP.NormaliseStats(raw) or false
    if raw then
      statCache[link] = c
    end
  end
  return c or nil
end

function UP.Usable(info)
  local subs = UP.USABLE[info.class]
  return subs and subs[info.sub] or false
end

-- the link (item string) for an item, or one of its random suffixes
function UP.LinkFor(id, suffix, stored)
  if stored then
    return stored
  end
  if suffix then
    return ("item:%d:0:0:0:0:0:%d"):format(id, suffix)
  end
  return "item:" .. id
end

---------------------------------------------------------------------------
-- Settings (AuctionXDB.settings.upgrades): spec per character, max price, rich mode
---------------------------------------------------------------------------
function UP.Settings()
  local s = AX.db.settings
  s.upgrades = s.upgrades or {}
  local u = s.upgrades
  u.spec = u.spec or {}
  u.max = u.max or UP.DEFAULT_MAX
  return u
end

-- Talent tab with the most points (1 Arms, 2 Fury, 3 Protection); Arms when none.
function UP.TalentSpec()
  local best, most = 1, 0
  if GetTalentTabInfo then
    for i = 1, 3 do
      local r = { pcall(GetTalentTabInfo, i) }
      if r[1] then
        -- classic returns name, icon, points; newer clients id, name, description, icon, points
        local pts = type(r[4]) == "number" and r[4] or (type(r[6]) == "number" and r[6]) or 0
        if pts > most then
          best, most = i, pts
        end
      end
    end
  end
  return UP.SPECS[best]
end

function UP.Spec()
  return UP.Settings().spec[AX.CharKey()] or UP.TalentSpec()
end

function UP.SetSpec(spec)
  UP.Settings().spec[AX.CharKey()] = spec
end

---------------------------------------------------------------------------
-- The evaluation
---------------------------------------------------------------------------
-- What you wear in a slot now: score (the weaker of two for rings / trinkets), the
-- item ids worn there, and the link of the item the score is for.
function UP.Equipped(slot, spec)
  local scores, ids, links = {}, {}, {}
  for i, inv in ipairs(slot.inv) do
    local link = GetInventoryItemLink and GetInventoryItemLink("player", inv)
    links[i] = link
    if link then
      ids[tonumber(link:match("item:(%d+)")) or 0] = true
      scores[i] = UP.Score(UP.Stats(link), spec, slot.key)
    else
      scores[i] = 0
    end
  end
  -- Arms: a two-hander replaces what is in both hands
  if slot.key == "mainhand" and spec == "Arms" then
    local off = GetInventoryItemLink and GetInventoryItemLink("player", 17)
    if off then
      scores[1] = scores[1] + UP.Score(UP.Stats(off), spec, "offhand")
    end
  end
  local low, which = scores[1], 1
  for i = 2, #scores do
    if scores[i] < low then
      low, which = scores[i], i
    end
  end
  return low or 0, ids, links[which]
end

-- Every listed gear item, once per suffix: { id, suffix, link, price, qty, info }.
-- realm: the terminal's market data (AX.Terminal:Realm()).
function UP.Candidates(realm)
  local list = {}
  if not (realm and realm.items) then
    return list
  end
  UP.pending = 0
  local sfx = realm.sfx or {}
  for id, it in pairs(realm.items) do
    if (it.qty or 0) > 0 and it.min and it.min > 0 then
      local info = UP.Info(id)
      if info and UP.Usable(info) then
        local variants = sfx[id]
        local any = false
        if variants then
          for suffix, v in pairs(variants) do
            if (v.qty or 0) > 0 and v.min and v.min > 0 then
              any = true
              list[#list + 1] =
                { id = id, suffix = suffix, link = UP.LinkFor(id, suffix, v.l), price = v.min, qty = v.qty, info = info, name = v.n }
            end
          end
        end
        if not any then
          list[#list + 1] = { id = id, link = UP.LinkFor(id), price = it.min, qty = it.qty, info = info, name = info.name }
        end
      end
    end
  end
  return list
end

-- Does this item go in the slot (for this spec and level)?
function UP.Fits(slot, info, spec, level)
  local locs = slot.weapon and UP.WeaponLocs(spec, slot.key, level) or slot.locs
  return locs and locs[info.loc] or false
end

-- opts: { spec, level (the level to plan for), max (copper), rich, bought = { [key] = true } }
-- Returns { slots = { [key] = result }, gear = n candidates, upgrades = n, total, count, top }
-- result: { slot, eq, eqLink, best, options = { ... }, over (cheapest upgrade over max),
--           nextLevel (lowest level of an upgrade not wearable yet), unused (slot not used) }
function UP.Evaluate(candidates, opts)
  local spec, level, max = opts.spec, opts.level, opts.max or math.huge
  local out = { slots = {}, gear = #candidates, upgrades = 0, total = 0, count = 0 }
  for _, slot in ipairs(UP.SLOTS) do
    local r = { slot = slot, options = {} }
    out.slots[slot.key] = r
    if slot.weapon and not UP.WeaponLocs(spec, slot.key, level) then
      r.unused = true
    else
      r.eq, r.eqIds, r.eqLink = UP.Equipped(slot, spec)
    end
  end
  for _, c in ipairs(candidates) do
    local key = c.link
    if not (opts.bought and opts.bought[key]) then
      for _, slot in ipairs(UP.SLOTS) do
        local r = out.slots[slot.key]
        if not r.unused and UP.Fits(slot, c.info, spec, UP.MAX_LEVEL) and not r.eqIds[c.id] then
          local stats = UP.Stats(c.link)
          if stats then
            local gain = UP.Score(stats, spec, slot.key) - r.eq
            if gain > 0.05 then
              local e = {
                c = c,
                gain = gain,
                pct = r.eq > 0 and gain / r.eq or nil,
                value = UP.Value(gain, c.price, level),
              }
              if c.info.level > level then
                if c.price <= max and (not r.nextLevel or c.info.level < r.nextLevel) then
                  r.nextLevel = c.info.level
                end
              elseif c.price > max then
                if not r.over or c.price < r.over.c.price then
                  r.over = e
                end
              else
                r.options[#r.options + 1] = e
              end
            end
          end
        end
      end
    end
  end
  local rich = opts.rich
  for _, slot in ipairs(UP.SLOTS) do
    local r = out.slots[slot.key]
    table.sort(r.options, function(a, b)
      local x, y = rich and a.gain or a.value, rich and b.gain or b.value
      if x ~= y then
        return x > y
      end
      if a.c.price ~= b.c.price then
        return a.c.price < b.c.price
      end
      return a.c.link < b.c.link
    end)
    for i = #r.options, UP.OPTIONS + 1, -1 do
      r.options[i] = nil
    end
    r.best = r.options[1]
    out.upgrades = out.upgrades + #r.options
    if r.best then
      out.count = out.count + 1
      out.total = out.total + r.best.c.price
      if not out.top or r.best.value > out.top.value then
        out.top = r.best
      end
    end
  end
  return out
end

-- Everything the page shows, from the terminal's current market
function UP.Run(opts)
  local T = AX.Terminal
  local realm = T and T.Realm and T:Realm()
  local cands = UP.Candidates(realm)
  local res = UP.Evaluate(cands, opts)
  res.lastScan = realm and realm.lastScan
  res.pending = UP.pending
  return res
end

function UP.ClearCache()
  wipe(infoCache)
  wipe(statCache)
end

---------------------------------------------------------------------------
-- Buying: click 1 searches the item, the results are read, click 2 buys
---------------------------------------------------------------------------
local buy = {}
UP.buy = buy
UP.bought = {} -- candidates bought this session: left out until the next scan

local function say(msg)
  buy.msg = msg
  if UP.onBuy then
    UP.onBuy(buy)
  end
end

local function reset(msg)
  buy.phase, buy.cand, buy.plan, buy.at = nil, nil, nil, nil
  say(msg)
end

local function suffixOf(link)
  local T = AX.Terminal
  if T and T.Suffix then
    return (T.Suffix.FromLink(link))
  end
end

-- The cheapest listing of this candidate (same item, same suffix) in the search results.
function UP.PlanBuy(key, cand)
  local best
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(key) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
    if r and r.auctionID and (r.buyoutAmount or 0) > 0 and not r.containsOwnerItem then
      if suffixOf(r.itemLink) == cand.suffix and (not best or r.buyoutAmount < best.price) then
        best = { auctionID = r.auctionID, price = r.buyoutAmount, link = r.itemLink }
      end
    end
  end
  return best
end

function UP.AHOpen()
  return AuctionHouseFrame and AuctionHouseFrame:IsShown() or false
end

-- First click on an item: search it. Returns false and why when it can't.
function UP.StartBuy(cand)
  if not UP.AHOpen() then
    reset("Open the Auction House to buy.")
    return false
  end
  if buy.phase == "buying" then
    say("Waiting for the last purchase...")
    return false
  end
  if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
    say("The Auction House is busy. Click again in a moment.")
    return false
  end
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }
  local ok = pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(cand.id), sorts, true)
  if not ok then
    reset("The Auction House wouldn't search that item.")
    return false
  end
  buy.phase, buy.cand, buy.plan, buy.at = "search", cand, nil, GetTime()
  buy.token = (buy.token or 0) + 1
  local token = buy.token
  say(("Looking for %s..."):format(cand.name or AX.ItemName(cand.id)))
  C_Timer.After(UP.SEARCH_WAIT, function()
    if buy.phase == "search" and buy.token == token then
      reset("No answer from the Auction House. Try again.")
    end
  end)
  return true
end

local function onResults(key)
  if buy.phase ~= "search" or not (key and key.itemID == buy.cand.id) then
    return
  end
  local plan = UP.PlanBuy(key, buy.cand)
  if not plan then
    return -- more results may come (ITEM_SEARCH_RESULTS_ADDED); the timeout says none
  end
  buy.plan, buy.phase, buy.at = plan, "ready", GetTime()
  plan.moved = plan.price > buy.cand.price * UP.PRICE_MOVED
  plan.short = GetMoney and plan.price > GetMoney()
  say(nil)
end
AX.On("ITEM_SEARCH_RESULTS_UPDATED", onResults)
AX.On("ITEM_SEARCH_RESULTS_ADDED", onResults)

-- Second click, on the price: buy. Must come from a click.
function UP.Confirm()
  local p = buy.plan
  if buy.phase ~= "ready" or not p then
    return false
  end
  if GetMoney and p.price > GetMoney() then
    reset("Not enough gold.")
    return false
  end
  buy.phase, buy.at = "buying", GetTime()
  local ok = pcall(C_AuctionHouse.PlaceBid, p.auctionID, p.price)
  if not ok then
    reset("The Auction House refused the purchase.")
    return false
  end
  say(("Buying %s..."):format(buy.cand.name or AX.ItemName(buy.cand.id)))
  return true
end

function UP.Cancel()
  if buy.phase and buy.phase ~= "buying" then
    reset(nil)
  end
end

AX.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  if buy.phase == "buying" and buy.plan and buy.plan.auctionID == auctionID then
    UP.bought[buy.cand.link] = true
    AX.Print(("bought %s for %s."):format(buy.plan.link or buy.cand.name or "?", AX.Money(buy.plan.price)))
    reset("Bought. Equip it, and the page works from your new gear.")
  end
end)
AX.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if buy.phase == "buying" then
    reset("The purchase failed (someone else was faster?).")
  end
end)
AX.On("AUCTION_HOUSE_CLOSED", function()
  if buy.phase then
    reset(nil)
  end
end)
-- a new scan lists what is really there again
AX.On("REPLICATE_ITEM_LIST_UPDATE", function()
  wipe(UP.bought)
end)
