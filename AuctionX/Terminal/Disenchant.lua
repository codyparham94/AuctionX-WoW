-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-05 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: estimated disenchant value
-- Expected value of disenchanting a piece of gear: each possible result's chance x
-- average quantity x what that material sells for. The game doesn't tell addons what
-- an item disenchants into, so this starts from tables:
--  - classic items: the game's own disenchant tables, from the cMaNGOS classic-db
--    (Disenchant/Tables.lua, built by tools/build_disenchant.py). Which table an item
--    uses follows from its quality, ITEM level and whether it's a weapon (item class 2).
--    Shields and held-in-off-hand items are armor (3.24.2: they were counted as weapons,
--    which priced them at 75% essence; in game they give armor's 75% dust, and a player
--    lost gold buying off-hand scepters on that estimate).
--  - WoW Forever's own items (IDs past the classic ones): the WoW Forever disenchanting
--    table, bands by the item's REQUIRED level (the "Requires Level" line).
--    Source: wow-professions.com/forever/disenchanting-guide (checked November 2026).
-- Every disenchant you do is recorded (which table row went in, what came out), and
-- that row's chances and amounts move toward what you actually get.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Disenchant
local D = {}
FI.Disenchant = D

-- Materials
local DUST = { strange = 10940, soul = 11083, vision = 11137, dream = 11176, illusion = 16204 }
local ESS = {
  lmagic = 10938, gmagic = 10939, lastral = 10998, gastral = 11082, lmystic = 11134,
  gmystic = 11135, lnether = 11174, gnether = 11175, leternal = 16202, geternal = 16203,
}
local SHARD = {
  sglim = 10978, lglim = 11084, sglow = 11138, lglow = 11139, srad = 11177,
  lrad = 11178, sbril = 14343, lbril = 14344,
}
local NEXUS = 20725
local IS_SHARD = {}
for _, id in pairs(SHARD) do IS_SHARD[id] = true end
local IS_MATERIAL = { [NEXUS] = true }
for _, t in ipairs({ DUST, ESS, SHARD }) do for _, id in pairs(t) do IS_MATERIAL[id] = true end end
-- a dust, essence, shard or Nexus Crystal (what a disenchant can give)
function D.IsMaterial(id) return IS_MATERIAL[id] == true end

-- Uncommon (green) gear by REQUIRED level:
-- { maxRequiredLevel, dust, avgDust, essence, avgEssence, shard }
-- Quantities are the averages of the table's ranges (1-2 -> 1.5, 2-5 -> 3.5...).
local GREEN = {
  { 10, DUST.strange, 1.5, ESS.lmagic, 1.5, nil },
  { 15, DUST.strange, 2.5, ESS.gmagic, 1.5, SHARD.sglim },
  { 20, DUST.strange, 5, ESS.lastral, 1.5, SHARD.sglim },
  { 25, DUST.soul, 1.5, ESS.gastral, 1.5, SHARD.lglim },
  { 30, DUST.soul, 3.5, ESS.lmystic, 1.5, SHARD.sglow },
  { 35, DUST.vision, 1.5, ESS.gmystic, 1.5, SHARD.lglow },
  { 40, DUST.vision, 3.5, ESS.lnether, 1.5, SHARD.srad },
  { 45, DUST.dream, 1.5, ESS.gnether, 1.5, SHARD.lrad },
  { 50, DUST.dream, 3.5, ESS.leternal, 1.5, SHARD.sbril },
  { 55, DUST.illusion, 1.5, ESS.geternal, 1.5, SHARD.lbril },
  { 999, DUST.illusion, 3.5, ESS.geternal, 2.5, SHARD.lbril },
}
-- Rare (blue) and low-level epic gear: the band's shard
local SHARD_BY_LEVEL = {
  { 20, SHARD.sglim }, { 25, SHARD.lglim }, { 30, SHARD.sglow }, { 35, SHARD.lglow },
  { 40, SHARD.srad }, { 45, SHARD.lrad }, { 50, SHARD.sbril }, { 999, SHARD.lbril },
}
-- Uncommon chances: armor 75% dust / 20% essence; weapons swap dust and essence.
-- The guide gives the shard as 3-5%: 4% is the middle, so the estimate doesn't lean
-- on luck (the 1% left over is simply not counted).
local MAIN, SIDE, SHARD_CHANCE = 0.75, 0.20, 0.04

-- Where WoW Forever gives something other than the classic table: green WEAPONS of item
-- level 26-30 (classic table 24; Forever greens of required level 21-25) give Greater
-- MAGIC Essence, not Greater Astral (a player's 24 disenchants, 2026-12-21: 35 Greater
-- Magic, 0 Greater Astral; another Forever DE addon's table agrees). Astral sells for
-- about 11 times as much, so these weapons looked like profit and lost it.
-- FOREVER_SWAP[classic table] = { [table's material] = what Forever gives }
local FOREVER_SWAP = { [24] = { [ESS.gastral] = ESS.gmagic } }
-- Amounts WoW Forever gives where they differ from the classic table: green gear of item
-- level 61+ gives 2-3 Greater Eternal Essence, not always 2 (two Forever disenchant tables
-- that list their source as observed in game agree). FOREVER_QTY[table][material] = {min, max}
local FOREVER_QTY = { [11] = { [ESS.geternal] = { 2, 3 } }, [31] = { [ESS.geternal] = { 2, 3 } } }
local NEXUS_FROM_BLUE = 0.005 -- "extremely rarely (about 0.5%)", level 51+

-- Each lesser essence can be combined 3 -> 1 greater (and split back), so an
-- essence is worth whichever way sells for more.
local ESSENCE_PAIRS = {
  { ESS.lmagic, ESS.gmagic }, { ESS.lastral, ESS.gastral }, { ESS.lmystic, ESS.gmystic },
  { ESS.lnether, ESS.gnether }, { ESS.leternal, ESS.geternal },
}
local lesserOf, greaterOf = {}, {}
for _, p in ipairs(ESSENCE_PAIRS) do greaterOf[p[1]] = p[2]; lesserOf[p[2]] = p[1] end

-- Slots that can't be disenchanted even though they're "armor"
local NOT_DISENCHANTABLE = { INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true }

-- Some gear can't be disenchanted at all (Greater Magic Wand, PvP rewards, ...):
-- FI.NoDisenchant (Disenchant/NoDE.lua) lists them from the classic item data.
-- WoW Forever can differ, so what you find out in game wins: a disenchant that works
-- clears an item, "Item cannot be disenchanted" blocks it (saved in FI.db.deLearned).
function D:Learned(itemID)
  local l = FI.db and FI.db.deLearned
  return l and l[itemID]
end

function D:CanDisenchant(itemID)
  local learned = self:Learned(itemID)
  if learned ~= nil then return learned end
  return not (FI.NoDisenchant and FI.NoDisenchant[itemID])
end

local function band(list, level)
  for _, row in ipairs(list) do if level <= row[1] then return row end end
end

---Where a piece of gear sits in the disenchanting table.
---@class AXT.DEBand
---@field key string       the table row: "t<table>" for classic items; else quality, level band, and weapon or armor for greens
---@field quality integer
---@field level integer    required level
---@field weapon boolean
---@field table integer?   the classic disenchant table (FI.DisenchantData.loot), when known


---The classic disenchant table an item uses (FI.DisenchantData), or nil for items that
---aren't classic ones (WoW Forever's own) or have no item level yet.
---@return integer?
function D:ClassicTable(itemID, quality, classID, equipLoc, ilvl)
  local data = FI.DisenchantData
  if not data or not itemID then return nil end
  local listed = data.items and data.items[itemID]
  if listed then return listed end
  -- (3.25.0: WoW Forever's own items too. The server picks the table by item level for
  -- every item; they went by required level before, which is off for the few whose item
  -- level isn't 5 above it.)
  local byKind = data.rules and data.rules[quality]
  if not byKind or not ilvl or ilvl <= 0 then return nil end
  local ranges = byKind[classID == 2 and "w" or "a"]
  if not ranges or #ranges == 0 then return nil end
  for _, r in ipairs(ranges) do
    if ilvl <= r[1] then return r[2] end
  end
  return ranges[#ranges][2]
end

-- Items in the same row disenchant the same way, so what you learn from one counts
-- for all of them. nil when the item can't be disenchanted; known = false while its
-- info is still loading.
---@param itemID integer
---@return AXT.DEBand? band
---@return boolean known
function D:Band(itemID)
  if not self:CanDisenchant(itemID) then return nil, true end
  local _, _, _, equipLoc, _, classID = FI.GetItemInfoInstant(itemID)
  if classID ~= 2 and classID ~= 4 then return nil, true end -- not gear: never
  if equipLoc and NOT_DISENCHANTABLE[equipLoc] then return nil, true end
  local _, _, quality, ilvl, reqLevel = FI.GetItemInfo(itemID)
  if not quality then return nil, false end -- not loaded yet: ask again later
  if quality < 2 or quality > 4 then return nil, true end
  -- The table uses the required level. A few items have none; item level runs
  -- about 5 above required level, so use that as the stand-in.
  local level = (reqLevel and reqLevel > 0) and reqLevel or math.max(1, (ilvl or 1) - 5)
  local weapon = classID == 2
  -- a classic item: the game's own table, by item level
  local t = self:ClassicTable(itemID, quality, classID, equipLoc, ilvl)
  if t then
    return { key = "t" .. t, quality = quality, level = level, weapon = weapon, table = t }, true
  end
  local key
  if quality == 2 then
    key = ("2-%d-%s"):format(band(GREEN, level)[1], weapon and "w" or "a")
  elseif quality == 4 and level > 50 then
    key = level >= 56 and "4-56" or "4-51"
  else
    key = ("%d-%d"):format(quality, band(SHARD_BY_LEVEL, level)[1])
  end
  return { key = key, quality = quality, level = level, weapon = weapon }, true
end

-- What an item can turn into: list of { itemID, chance, avgQty }, or nil.
-- These only change when you disenchant something, so they're worked out once and
-- cached (false = "can't be disenchanted"; items still loading aren't cached).
---@alias AXT.DEResult { [1]: integer, [2]: number, [3]: number }  material itemID, chance (0-1), average quantity

---@class AXT.DEPart
---@field id integer
---@field chance number
---@field qty number      average quantity
---@field price number?   what one sells for (nil = no recent price)
---@field converted boolean?  priced as the other essence size (3 lesser = 1 greater)
---@field sellAs integer?     the essence it's sold as when converted
---@field t integer?          when that price was seen (scan or import)
---@field tsm boolean?        priced from TSM (the Disenchanting page, when you have no price of your own)

-- maxAge for D:Value that takes every material's last known price, however old
D.LAST_KNOWN = math.huge

local resultsCache, salesCache = {}, {}
function D:ForgetCache() resultsCache = {} end
-- mats cost something else there, and sell at another pace
FI:On("FI_MARKET_CHANGED", function() resultsCache, salesCache = {}, {} end)
---@param itemID integer
---@return AXT.DEResult[]?
function D:Results(itemID)
  local c = resultsCache[itemID]
  if c ~= nil then return c or nil end
  local r, known = self:ComputeResults(itemID)
  if known then resultsCache[itemID] = r or false end
  return r
end

-- Your own disenchants, blended into the table's numbers. The table counts as PRIOR
-- disenchants for the chances and QTY_PRIOR for the amounts, so a handful of your own
-- can't swing a row: three dusts in a row from a weapon (75% essence) happen one time in
-- 64 and used to drop its essence to 50% (3.25.0: PRIOR was 6, QTY_PRIOR 5 since 3.24.4).
-- When your disenchants plainly contradict the table (its main result, 50%+, never came
-- in DE_CONTRADICT or more), the table is wrong for that row and yours are used alone:
-- that is how WoW Forever's Greater Magic Essence from item level 26-30 weapons showed.
local PRIOR, QTY_PRIOR, DE_CONTRADICT = 30, 20, 8
D.PRIOR, D.QTY_PRIOR = PRIOR, QTY_PRIOR
---@param results AXT.DEResult[]
---@param seen {n: integer, out: table<integer, {h: integer, q: integer, qh: integer?, qq: integer?}>}?
---@return AXT.DEResult[]
local function blend(results, seen)
  if not seen or (seen.n or 0) == 0 then return results end
  local prior = PRIOR
  if seen.n >= DE_CONTRADICT then
    for _, r in ipairs(results) do
      local s = seen.out[r[1]]
      if r[2] >= 0.5 and not (s and s.h > 0) then prior = 0 end
    end
  end
  local out, done = {}, {}
  for _, r in ipairs(results) do
    local s = seen.out[r[1]]
    local hits = s and s.h or 0
    -- amounts: only disenchants away from a Salvager (qh, qq; 3.25.0). Before, every
    -- disenchant's amount counted, Salvager ones too, and the Salvager's extra was then
    -- added on top a second time.
    local qh, qq = s and s.qh or 0, s and s.qq or 0
    local chance = (r[2] * prior + hits) / (prior + seen.n)
    if chance > 0 then
      out[#out + 1] = { r[1], chance, (r[3] * QTY_PRIOR + qq) / (QTY_PRIOR + qh) }
    end
    done[r[1]] = true
  end
  -- something you got that the table doesn't list for this row
  for id, s in pairs(seen.out) do
    if not done[id] and s.h > 0 then
      local qty = (s.qh or 0) > 0 and s.qq / s.qh or s.q / s.h
      out[#out + 1] = { id, s.h / (prior + seen.n), qty }
    end
  end
  return out
end

---@param itemID integer
---@return AXT.DEResult[]? results
---@return boolean known  false while the item's info is still loading
function D:ComputeResults(itemID)
  local b, known = self:Band(itemID)
  if not b then return nil, known end
  local level = b.level
  local r ---@type AXT.DEResult[]
  local loot = b.table and FI.DisenchantData and FI.DisenchantData.loot[b.table]
  if loot then
    -- the classic table: chance, and the average of its min-max amount
    local swap, qty = FOREVER_SWAP[b.table], FOREVER_QTY[b.table]
    r = {}
    for i, x in ipairs(loot) do
      local range = qty and qty[x[1]]
      local lo, hi = range and range[1] or x[3], range and range[2] or x[4]
      r[i] = { swap and swap[x[1]] or x[1], x[2], (lo + hi) / 2 }
    end
  elseif b.quality == 2 then
    local row = band(GREEN, level)
    local dust, ess = b.weapon and SIDE or MAIN, b.weapon and MAIN or SIDE
    local essence = row[4]
    if b.weapon and row[1] == 25 then essence = ESS.gmagic end -- (see FOREVER_SWAP)
    if not row[6] then
      -- no shard at this level: dust and essence share all the chances
      local total = dust + ess
      r = { { row[2], dust / total, row[3] }, { essence, ess / total, row[5] } }
    else
      r = { { row[2], dust, row[3] }, { essence, ess, row[5] }, { row[6], SHARD_CHANCE, 1 } }
    end
  elseif b.quality == 3 then
    local shard = band(SHARD_BY_LEVEL, level)[2]
    if level >= 51 then
      r = { { shard, 1 - NEXUS_FROM_BLUE, 1 }, { NEXUS, NEXUS_FROM_BLUE, 1 } }
    else
      r = { { shard, 1, 1 } }
    end
  elseif level <= 50 then
    -- "Level 50 and below always gives a shard; high-level epics always give a crystal."
    -- The guide gives no amounts: the classic epic tables give 2-4 shards (3 on average;
    -- 3.24.2, it was 1) and 1-2 crystals at 56+.
    r = { { band(SHARD_BY_LEVEL, level)[2], 1, 3 } }
  else
    r = { { NEXUS, 1, level >= 56 and 1.5 or 1 } }
  end
  local yields = FI.db and FI.db.deYields
  r = blend(r, yields and yields[b.key])
  -- at an Arcane Salvager (Options): the "Boosted Disenchanting" buff adds one to the top of
  -- each dust and essence range, half the time on average; shards and Nexus Crystals don't
  -- change. Your own disenchants there refine that half (D:SalvagerExtra).
  if FI.settings and FI.settings.deSalvager then
    local extra = self:SalvagerExtra()
    local scaled = {}
    for i, x in ipairs(r) do
      local q = x[3]
      if not IS_SHARD[x[1]] and x[1] ~= NEXUS then q = q + extra end
      scaled[i] = { x[1], x[2], q }
    end
    r = scaled
  end
  return r, true
end

-- ---------------------------------------------------------------------------
-- Arcane Salvager (WoW Forever): a campsite station; standing near one gives the buff
-- "Boosted Disenchanting". Disenchants done with it are recorded with what a normal one
-- of that item gives, and the extra they brought refines D:SalvagerExtra. Only used for
-- disenchant values when you turn it on in Options (you disenchant there).
-- ---------------------------------------------------------------------------
-- Dust or essence per disenchant over a normal one, before your own disenchants there say
-- otherwise. Players who logged about 1000 disenchants under "Boosted Disenchanting"
-- report it raises the top of each dust and essence range by 1 (1-2 becomes 1-3, evenly):
-- +0.5 on average; shards and Nexus Crystals don't change. It counts as SALVAGER_PRIOR of
-- your own disenchants: after that many of yours there it's half yours. (3.25.0: a
-- measured boost used to multiply every amount, shards too; the extra is now measured
-- per dust or essence disenchant, the way the buff works.)
D.SALVAGER_EXTRA = 0.5
D.SALVAGER_PRIOR = 20

---The extra dust or essence a disenchant at a Salvager gives (blended with your own), and
---how many of your Salvager disenchants measured it.
---@return number extra
---@return integer n
function D:SalvagerExtra()
  local s = FI.db and FI.db.deSalvagerExtra
  local n, sum = s and s.n or 0, s and s.x or 0
  return (D.SALVAGER_EXTRA * D.SALVAGER_PRIOR + sum) / (D.SALVAGER_PRIOR + n), n
end

-- At a Salvager now? Its aura: "Boosted Disenchanting" (what standing near one gives,
-- 3.24.5), or any with "salvag" in its name, any case; or /axt salvager here. (It
-- looked for "Salvager" only, so a player's disenchants there were never noticed.)
function D:AtSalvager()
  if FI.db and FI.db.salvagerUntil and time() < FI.db.salvagerUntil then return true end
  for i = 1, 40 do
    local name
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
      local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
      name = a and a.name
    elseif UnitBuff then
      name = UnitBuff("player", i)
    end
    if not name then break end
    local low = name:lower()
    if low:find("salvag", 1, true) or low:find("boosted disenchant", 1, true) then return true end
  end
  return false
end

-- How many of your own disenchants back an item's numbers (0 = the table alone)
---@param itemID integer
---@return integer
function D:Samples(itemID)
  local b = self:Band(itemID)
  local row = b and FI.db and FI.db.deYields and FI.db.deYields[b.key]
  return row and row.n or 0
end

-- What one unit of a material sells for: the lower of its market price and the
-- cheapest listing now (what you'd have to match), only if seen within maxAge
-- (7 days by default). Essences take the better of selling as-is or converting
-- (3 lesser = 1 greater); sellAs is then the essence you'd sell.
---@param id integer
---@param maxAge integer?  seconds
---@return number? price
---@return integer? sellAs
-- A material's price: what it sells for (the lower of the market and the cheapest
-- listing), but never more than its usual price, so one troll listing of a dust or an
-- essence can't make every item that disenchants into it look valuable.
local function matSell(id, maxAge)
  local p = FI.Crafting:SellPrice(id, maxAge)
  if not p then return nil end
  local usual = FI.ValuePrice and FI:ValuePrice(id)
  if usual and usual > 0 and usual < p then return usual end
  return p
end
---@param memo table?  prices already worked out this search (one maxAge per memo)
function D:MaterialPrice(id, maxAge, memo)
  local m = memo and memo[id]
  if m then return m[1], m[2] end
  local best, as = matSell(id, maxAge), nil
  if greaterOf[id] then
    local g = matSell(greaterOf[id], maxAge)
    if g and (not best or g / 3 > best) then best, as = g / 3, greaterOf[id] end
  elseif lesserOf[id] then
    local l = matSell(lesserOf[id], maxAge)
    if l and (not best or l * 3 > best) then best, as = l * 3, lesserOf[id] end
  end
  if memo then memo[id] = { best, as } end
  return best, as
end

-- When a material's price was seen (your scan, a guild scan or an import)
local function priceTime(id)
  local it = FI:Item(id)
  local t = it and math.max(it.seen or 0, it.imported or 0)
  return t and t > 0 and t or nil
end

-- A rare extra (like a Nexus Crystal from a blue) with no recent price counts as
-- nothing rather than blocking the whole estimate.
local MINOR = 0.02

-- The oldest price behind a value (ignoring rare extras), for "mat prices 3 days ago"
---@param parts AXT.DEPart[]
---@return integer?
function D:OldestPrice(parts)
  local oldest
  for _, p in ipairs(parts) do
    if p.t and p.chance >= MINOR and (not oldest or p.t < oldest) then oldest = p.t end
  end
  return oldest
end

-- Expected value in copper (before the AH's cut on the materials);
-- complete = every result that matters has a price. parts lists each result.
---@param itemID integer
---@param maxAge integer?  only material prices seen this recently (seconds; default 7 days)
---@param memo table?  for a search valuing many items: material prices kept between
---calls (the same maxAge every time; a fresh table each search)
---@return number? value  copper, before the AH cut
---@return boolean? complete
---@return AXT.DEPart[]? parts
function D:Value(itemID, maxAge, memo)
  local results = self:Results(itemID)
  if not results then return nil end
  local value, complete = 0, true
  local parts = {}
  for _, r in ipairs(results) do
    local price, as = self:MaterialPrice(r[1], maxAge, memo)
    if price then
      value = value + r[2] * r[3] * price
    elseif r[2] >= MINOR then
      complete = false
    end
    parts[#parts + 1] = {
      id = r[1], chance = r[2], qty = r[3], price = price, converted = as ~= nil, sellAs = as,
      t = price and priceTime(as or r[1]) or nil,
    }
  end
  if value == 0 and not complete then return nil, false, parts end
  return value, complete, parts
end

-- How far one disenchant's value swings from the average (standard deviation in
-- copper, before the AH cut). Each disenchant gives one kind of material, and an
-- amount like "2-5" varies about 30% around its average.
local QTY_SPREAD = 0.3
---@param parts AXT.DEPart[]
---@return number
function D:Spread(parts)
  local mean, sq = 0, 0
  for _, p in ipairs(parts) do
    if p.price then
      local v = p.qty * p.price
      local s = p.qty > 1 and QTY_SPREAD or 0
      mean = mean + p.chance * v
      sq = sq + p.chance * v * v * (1 + s * s)
    end
  end
  return math.sqrt(math.max(0, sq - mean * mean))
end

-- Estimated sales a day of one material (the whole AH), cached for 10 minutes
local function soldPerDay(id, now)
  local c = salesCache[id]
  if c and now - c.t < 600 then return c.v end
  local it = FI:Item(id)
  local v = it and FI.History.Stats(it, now).soldPerDay or nil
  salesCache[id] = { t = now, v = v }
  return v
end

---One material of a disenchant and how fast it sells (for the Deals tooltip)
---@class AXT.DEMatSales
---@field id integer        the material as sold (the other essence size when converted)
---@field converted boolean?
---@field chance number
---@field share number      part of the disenchant's value, 0-1
---@field sold number?      sold a day on the AH (nil = not known yet)
---@field counts boolean    carries enough value (10%+) to set the pace

-- How many items' worth of materials the AH takes a day. For each material that
-- carries real value (10%+ of it): its sales a day / how many one item gives.
-- The slowest one sets the pace. nil while a material's sales aren't known.
-- Third value: every priced material and its sales, most valuable first.
---@param parts AXT.DEPart[]
---@param value number  what D:Value returned
---@param now integer?
---@return number? itemsPerDay
---@return integer? slowest  the material that sets the pace
---@return AXT.DEMatSales[] mats
function D:ItemsPerDay(parts, value, now)
  now = now or time()
  local pace, slowest, unknown = nil, nil, false
  local mats = {}
  for _, p in ipairs(parts) do
    if p.price and value > 0 then
      local id, per = p.id, p.chance * p.qty
      if p.sellAs then
        -- sold as the other essence size: 3 lesser make 1 greater
        per = greaterOf[p.id] == p.sellAs and per / 3 or per * 3
        id = p.sellAs
      end
      local share = p.chance * p.qty * p.price / value
      local sold = soldPerDay(id, now)
      local counts = share >= 0.10
      mats[#mats + 1] = { id = id, converted = p.sellAs ~= nil, chance = p.chance, share = share, sold = sold, counts = counts }
      if counts then
        if not sold then
          unknown = true
        elseif not pace or sold / per < pace then
          pace, slowest = sold / per, id
        end
      end
    end
  end
  table.sort(mats, function(a, b) return a.share > b.share end)
  if unknown then return nil, nil, mats end
  return pace, slowest, mats
end

-- Materials to watch so disenchant values stay priced (used by "/axt de watch")
function D:Materials()
  local list = {}
  for _, t in ipairs({ DUST, ESS, SHARD }) do for _, id in pairs(t) do list[#list + 1] = id end end
  list[#list + 1] = NEXUS
  return list
end

-- ---------------------------------------------------------------------------
-- Learning from the game. Disenchant is cast, then you click the item: we note
-- which item you clicked while a spell was waiting for a target, then see whether
-- the disenchant went through or the game said it can't be disenchanted, and what
-- landed in your bags right after.
--
-- This only watches. It used to hook the game's UseContainerItem and
-- PickupContainerItem, which sit on the path of every item you use from your bags,
-- and a player placing WoW Forever's sleeping bag got AuctionX blamed for "an action
-- only available to the Blizzard UI". Now nothing of AuctionX's runs when you use
-- an item: we look at what's under the mouse when you click while a spell waits for
-- a target, and at which bag item the cast locks.
-- ---------------------------------------------------------------------------
local DISENCHANT = 13262
local LOOT_WINDOW = 10 -- seconds after the cast that its materials can arrive
local target

local function itemAt(bag, slot)
  if type(bag) ~= "number" or type(slot) ~= "number" or slot < 1 then return nil end
  if C_Container and C_Container.GetContainerItemID then return C_Container.GetContainerItemID(bag, slot) end
  return GetContainerItemID and GetContainerItemID(bag, slot)
end

-- The item under the mouse: from a bag button (the game's own say their bag with
-- GetBagID; most bag addons' keep the old layout, the bag's number on the parent and
-- the slot's on the button), else from the tooltip that button opened. Only reads.
local function itemUnderMouse()
  local focus
  if GetMouseFoci then
    local list = GetMouseFoci()
    focus = list and list[1]
  elseif GetMouseFocus then
    focus = GetMouseFocus()
  end
  if type(focus) ~= "table" or not focus.GetID then return nil end
  local bag
  if focus.GetBagID then bag = focus:GetBagID()
  elseif focus.GetParent and focus:GetParent() and focus:GetParent().GetID then bag = focus:GetParent():GetID() end
  local id = itemAt(bag, focus:GetID())
  if id then return id end
  if GameTooltip:IsShown() and GameTooltip:GetOwner() == focus and GameTooltip.GetItem then
    local _, link = GameTooltip:GetItem()
    return FI:ItemIDFromLink(link)
  end
end

local function noteFromMouse()
  local ok, id = pcall(itemUnderMouse)
  if ok and id then target = { id = id, t = GetTime() } end
end

-- the one bag item a cast has locked (a disenchant holds its item until it's done);
-- nil when none or more than one is locked
local function lockedItem()
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then return nil end
  local found
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.isLocked then
        if found then return nil end
        found = info.itemID
      end
    end
  end
  return found
end

-- the click that picks a spell's target: the button goes down before the game acts
-- on the click, so the spell is still waiting for its target here
FI:On("GLOBAL_MOUSE_DOWN", function()
  if SpellIsTargeting and SpellIsTargeting() then noteFromMouse() end
end)

local function isDisenchant(spellID)
  if spellID == DISENCHANT then return true end
  local name = FI.SpellName(spellID)
  return name ~= nil and name == FI.SpellName(DISENCHANT)
end

-- a disenchant has started: the bag item it locked is the one being disenchanted
-- (surer than the click, which a bag addon's button can hide from us)
-- Gear in your bags by item id (for the fallback below)
local function gearCounts()
  local counts = {}
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then return counts end
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = info and info.itemID
      if id then
        local _, _, _, _, _, classID = FI.GetItemInfoInstant(id)
        if classID == 2 or classID == 4 then counts[id] = (counts[id] or 0) + (info.stackCount or 1) end
      end
    end
  end
  return counts
end
D.GearCounts = gearCounts

-- The gear item that left your bags between two counts (one id, or nil)
function D.Gone(before, after)
  local found
  for id, n in pairs(before or {}) do
    if (after[id] or 0) < n then
      if found then return nil end
      found = id
    end
  end
  return found
end

local castBags -- gear counts when the disenchant started (when its item wasn't seen)
FI:On("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
  if unit ~= "player" or not isDisenchant(spellID) then return end
  local ok, id = pcall(lockedItem)
  if ok and id then
    target, castBags = { id = id, t = GetTime() }, nil
  else
    -- (another addon's disenchant button, or more than one item locked: 3.24.4, most of a
    -- player's disenchants from a disenchant queue went unrecorded)
    local okC, counts = pcall(gearCounts)
    castBags = okC and counts or nil
  end
end)

function D:Learn(itemID, can)
  if not itemID or not FI.db then return end
  FI.db.deLearned = FI.db.deLearned or {}
  if FI.db.deLearned[itemID] == can then return end
  FI.db.deLearned[itemID] = can
  self:ForgetCache()
  FI:Fire("FI_DISENCHANT_LEARNED", itemID, can)
end

-- One disenchant's materials, added to its table row in FI.db.deYields
-- (account-wide: disenchanting works the same on every realm). Which material came counts
-- always (the Salvager doesn't change it); how many only away from a Salvager (qh, qq).
-- At a Salvager (base = what a normal disenchant of it gives, material -> amount), each
-- dust or essence's amount over that goes to FI.db.deSalvagerExtra instead.
---@param key string  AXT.DEBand.key
---@param got table<integer, integer>  material itemID -> quantity
---@param base table<integer, number>?  at a Salvager: a normal disenchant's amounts
function D:Record(key, got, base)
  if not FI.db or not next(got) then return end
  FI.db.deYields = FI.db.deYields or {}
  local row = FI.db.deYields[key] or { n = 0, out = {} }
  FI.db.deYields[key] = row
  row.n = row.n + 1
  for id, q in pairs(got) do
    local s = row.out[id] or { h = 0, q = 0 }
    row.out[id] = s
    s.h = s.h + 1
    s.q = s.q + q
    if not base then
      s.qh, s.qq = (s.qh or 0) + 1, (s.qq or 0) + q
    elseif base[id] and not IS_SHARD[id] and id ~= NEXUS then
      local x = FI.db.deSalvagerExtra or { n = 0, x = 0 }
      FI.db.deSalvagerExtra = x
      x.n, x.x = x.n + 1, x.x + (q - base[id])
    end
  end
  self:ForgetCache()
end

local current -- the disenchant whose materials are arriving: { key, got, t }
local function finishCurrent()
  if current and current.key then D:Record(current.key, current.got, current.base) end
  current = nil
end

-- A disenchant's row (its band key) and, at a Salvager, what a normal disenchant of it
-- gives (material -> average amount)
local function startRecord(itemID)
  local b = D:Band(itemID)
  if not b then return nil end
  local base
  if D:AtSalvager() then
    local was = FI.settings.deSalvager
    FI.settings.deSalvager = false
    local normal = D:ComputeResults(itemID)
    FI.settings.deSalvager = was
    base = {}
    for _, x in ipairs(normal or {}) do base[x[1]] = x[3] end
  end
  return b.key, base
end

FI:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" or not isDisenchant(spellID) then return end
  finishCurrent()
  -- tell the rest of the addon (AuctionX Looter swaps the item for its materials);
  -- the item is nil when we couldn't see which one it was
  local known = target and GetTime() - target.t < 30
  FI:Fire("FI_DISENCHANTED", known and target.id or nil)
  if known then
    D:Learn(target.id, true)
    local key, base = startRecord(target.id)
    if key then
      local mine = { key = key, base = base, got = {}, t = GetTime() }
      current = mine
      C_Timer.After(LOOT_WINDOW, function() if current == mine then finishCurrent() end end)
    end
  elseif castBags then
    -- the item wasn't seen: collect the materials now, and find which gear left the bags
    local before = castBags
    local mine = { got = {}, t = GetTime() }
    current = mine
    C_Timer.After(0.5, function()
      local ok, after = pcall(gearCounts)
      local id = ok and D.Gone(before, after) or nil
      if id and current == mine then
        D:Learn(id, true)
        mine.key, mine.base = startRecord(id)
      end
    end)
    C_Timer.After(LOOT_WINDOW, function() if current == mine then finishCurrent() end end)
  end
  target, castBags = nil, nil
end)
FI:On("CHAT_MSG_LOOT", function(_, msg)
  if not current or GetTime() - current.t > LOOT_WINDOW then return end
  local id, n = FI.Ledger.LootFromChat(msg)
  if id and IS_MATERIAL[id] then current.got[id] = (current.got[id] or 0) + n end
end)
-- WoW Forever lets any Enchanting skill disenchant anything. Should the game still say
-- your skill is too low, the item's level and your skill are noted (FI.db.deSkillBlock:
-- item level -> skill then): the Disenchanting page flags gear from that level up.
local function skillTooLow(msg)
  local low = _G.SPELL_FAILED_LOW_CASTLEVEL or "Skill not high enough"
  return msg == low or (type(msg) == "string" and msg:find("not high enough") ~= nil)
end
function D:LearnSkillBlock(itemID)
  if not (itemID and FI.db) then return end
  local ilvl = select(4, FI.GetItemInfo(itemID))
  local skill = FI.DEShop and FI.DEShop.EnchantingSkill()
  if not (ilvl and skill) then return end
  FI.db.deSkillBlock = FI.db.deSkillBlock or {}
  local was = FI.db.deSkillBlock[ilvl]
  FI.db.deSkillBlock[ilvl] = math.max(was or 0, skill)
  FI:Fire("FI_DISENCHANT_LEARNED", itemID, true)
end

FI:On("UI_ERROR_MESSAGE", function(_, _, msg)
  if skillTooLow(msg) then
    -- (only right after picking an item for a spell: other "not high enough"s are ignored)
    if target and GetTime() - target.t < 5 then
      D:LearnSkillBlock(target.id)
      target = nil
    end
    return
  end
  local cant = _G.SPELL_FAILED_CANT_BE_DISENCHANTED or "Item cannot be disenchanted"
  if msg ~= cant then return end
  -- (the mouse is still on the item you tried)
  if not (target and GetTime() - target.t < 5) then noteFromMouse() end
  if target and GetTime() - target.t < 5 then
    D:Learn(target.id, false)
    target = nil
  end
end)
