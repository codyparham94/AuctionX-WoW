-- AuctionX: the Disenchanting page's finder (sidebar: Buy & Sell > Disenchanting).
-- Gear on the auction house that is listed under what disenchanting it should bring:
-- every possible result's chance x average amount x what that material sells for
-- (FI.Disenchant:Value: your own scans first, TSM only as a fallback), less the AH's
-- cut when you sell the materials. Ranked by expected profit. AuctionX's own code.
--
-- A disenchant is luck, so each row also says how often ONE disenchant beats what you
-- paid ("Win"), and how many items' worth of materials the AH buys a day.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.DEShop
local S = {}
FI.DEShop = S

S.MAT_AGE = 7 * 24 * 3600 -- material prices seen in the last 7 days
S.SCAN_SLACK = 3600       -- listings from the latest scan (an item seen within an hour of it)
S.MIN_PROFIT = 10         -- 10c per item: ignore crumbs

---One row of the page: a piece of gear listed under its disenchant value. Copper.
---@class AXT.DERow
---@field id integer
---@field quality integer
---@field level integer      required level (what the disenchanting table goes by)
---@field ilvl integer?
---@field weapon boolean
---@field price integer      the cheapest listing
---@field value number       expected disenchant value, before the AH cut
---@field worth number       the same after the cut on the materials
---@field perItem number     worth - price
---@field margin number      perItem / price, percent
---@field units integer      units listed under `worth`
---@field levels number[]   those listings: price, quantity pairs, cheapest first
---@field profit number      expected profit on all of them
---@field win number         chance (0-1) one disenchant brings more than `price`
---@field parts AXT.DEPart[]
---@field pace number?       items' worth of materials the AH buys a day (nil = not known)
---@field mats AXT.DEMatSales[]?
---@field oldest integer?    oldest material price behind the value
---@field qtyKnown boolean   false: only the lowest price is known (a guild scan)
---@field blocked boolean    a disenchant of gear this level failed for low skill
---@field vendor number?    what a vendor pays for one
---@field name string
---@field loading boolean?

-- Listings to judge: the scan's depth when it's current, else just the lowest price
local function listings(it)
  if it.d and it.d[1] and it.dt and it.dt == it.seen then return it.d, true end
  return { it.min, 1 }, false
end

-- How often one disenchant brings more than `price` (after the cut). Each disenchant
-- gives one kind of material, in about its average amount.
---@param parts AXT.DEPart[]
---@param price number
---@param cut number
---@return number
function S.WinChance(parts, price, cut)
  local p = 0
  for _, part in ipairs(parts) do
    if part.price and part.qty * part.price * (1 - cut) > price then p = p + part.chance end
  end
  return math.min(1, p)
end

-- Your Enchanting skill (nil = you don't have Enchanting). Read from the skill list,
-- by the profession's name in the game's language.
function S.EnchantingSkill()
  local name = FI.SpellName and FI.SpellName(7411) or "Enchanting" -- the Enchanting apprentice spell
  if not name or name == "" then name = "Enchanting" end
  if GetProfessions and GetProfessionInfo then
    for _, slot in pairs({ GetProfessions() }) do
      local n, _, rank = GetProfessionInfo(slot)
      if n == name or n == "Enchanting" then return rank end
    end
  end
  if GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local n, isHeader, _, rank = GetSkillLineInfo(i)
      if not isHeader and (n == name or n == "Enchanting") then return rank end
    end
  end
  return nil
end

-- WoW Forever lets any Enchanting skill disenchant any item. If the game ever says
-- otherwise ("not high enough" on a disenchant), Disenchant.lua notes the item level
-- and the skill you had: gear at that level or above counts as blocked until your
-- skill is higher than it was.
---@param ilvl integer?
---@param skill integer?
---@return boolean
function S.Blocked(ilvl, skill)
  local list = FI.db and FI.db.deSkillBlock
  if not (list and ilvl) then return false end
  for level, atSkill in pairs(list) do
    if ilvl >= level and (skill or 0) <= atSkill then return true end
  end
  return false
end

-- Expected disenchant value (before the AH cut) and its parts. Your own prices first
-- (FI.Disenchant:Value); a material with no price of yours in MAT_AGE takes TSM's
-- value when TSM is there (part.tsm = true). nil when nothing is priced.
---@param id integer
---@return number? value
---@return AXT.DEPart[]? parts
function S.Value(id)
  local _, _, parts = FI.Disenchant:Value(id, S.MAT_AGE)
  if not parts then return nil end
  local value = 0
  for _, p in ipairs(parts) do
    if not p.price and FI.TSM and FI.TSM.Price then
      local v = FI.TSM:Price(p.id)
      if v then p.price, p.tsm = v, true end
    end
    if p.price then value = value + p.chance * p.qty * p.price end
  end
  if value <= 0 then return nil end
  return value, parts
end

-- What every row of one search shares: the AH cut, the latest scan, your skill.
---@param now integer?
function S:Context(now)
  now = now or time()
  local realm = FI:Realm()
  return {
    now = now, realm = realm, cut = FI:CutRate(),
    since = (realm.lastScan or 0) - self.SCAN_SLACK, skill = self.EnchantingSkill(),
  }
end

-- One item's row, or nil when it isn't gear in the latest scan listed under its
-- disenchant value. Second value: false while the item's info is still loading.
---@param id integer
---@param ctx table  S:Context()
---@return AXT.DERow? row
---@return boolean known
function S:Row(id, ctx)
  local it = ctx.realm.items and ctx.realm.items[id]
  if not (it and it.min and it.min > 0 and it.seen and it.seen >= ctx.since) then return nil, true end
  local _, _, _, _, _, classID = FI.GetItemInfoInstant(id)
  if classID ~= 2 and classID ~= 4 then return nil, true end
  local DE = FI.Disenchant
  local band, known = DE:Band(id)
  if not band then return nil, known end
  local value, parts = self.Value(id)
  if not (value and value > 0 and parts) then return nil, true end
  local cut = ctx.cut
  local worth = value * (1 - cut)
  local levels, qtyKnown = listings(it)
  local price = levels[1]
  if not price or worth - price < self.MIN_PROFIT then return nil, true end
  -- every listing under the value, cheapest first (price, quantity pairs): the page
  -- counts units and total profit from them for the margin you pick
  local under = {}
  for i = 1, #levels, 2 do
    local p, q = levels[i], levels[i + 1] or 1
    if worth - p < self.MIN_PROFIT then break end
    under[#under + 1] = p
    under[#under + 1] = q
  end
  local units, profit = S.Units(under, worth, 0)
  local pace, _, mats = DE:ItemsPerDay(parts, value, ctx.now)
  local ilvl, vendor = select(4, FI.GetItemInfo(id)), select(11, FI.GetItemInfo(id))
  local name, loading = FI:ItemName(id)
  return {
    id = id, quality = band.quality, level = band.level, ilvl = ilvl, weapon = band.weapon,
    price = price, value = value, worth = worth, perItem = worth - price,
    margin = (worth - price) / price * 100, units = units, profit = profit, levels = under,
    win = self.WinChance(parts, price, cut), parts = parts, pace = pace, mats = mats,
    oldest = DE:OldestPrice(parts), qtyKnown = qtyKnown, vendor = vendor,
    blocked = ctx.skill ~= nil and self.Blocked(ilvl, ctx.skill) or false,
    name = name, loading = loading,
  }, true
end

-- Units and expected profit on the listings that still clear `minMargin` (0.25 = 25%
-- over the price) once bought: deeper, dearer listings that don't are left out.
---@param levels number[]  price, quantity pairs, cheapest first
---@param worth number
---@param minMargin number
---@return integer units
---@return number profit
function S.Units(levels, worth, minMargin)
  local units, profit = 0, 0
  for i = 1, #levels, 2 do
    local p, q = levels[i], levels[i + 1] or 1
    if (worth - p) / p < (minMargin or 0) then break end
    units, profit = units + q, profit + (worth - p) * q
  end
  return units, profit
end

-- Every piece of gear in the latest scan listed under its disenchant value, best
-- expected profit first. Second value: how many gear items' info is still loading;
-- third: those items' ids (a set). skip: items not to wait for (they never loaded).
---@param now integer?
---@param skip table<integer, boolean>?
---@return AXT.DERow[] rows
---@return integer pending
---@return table<integer, boolean> pendingIDs
function S:Find(now, skip)
  local ctx = self:Context(now)
  local rows, pending, pendingIDs = {}, 0, {}
  for id in pairs(ctx.realm.items or {}) do
    local row, known = self:Row(id, ctx)
    if row then
      rows[#rows + 1] = row
    elseif not known and not (skip and skip[id]) then
      pending, pendingIDs[id] = pending + 1, true
    end
  end
  table.sort(rows, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.id < b.id
  end)
  return rows, pending, pendingIDs
end

-- What's listed right now (the page's Refresh asks the AH): the cheapest live price and
-- how many are up. Listings cheaper than that price are gone (bought); the rest of the
-- scan's ladder is kept, no more units than the AH lists, and the row is worked out
-- again. false when nothing's left or it no longer pays (the page drops the row).
---@param row AXT.DERow
---@param minPrice number?
---@param qty integer?
---@param cut number
---@return boolean
function S.ApplyLive(row, minPrice, qty, cut)
  row.live = time()
  if not minPrice or minPrice <= 0 or (qty or 0) <= 0 then
    row.gone = true
    return false
  end
  local worth = row.worth
  if worth - minPrice < S.MIN_PROFIT then
    row.gone = true
    return false
  end
  local left, levels = qty, {}
  local old = row.levels or {}
  if old[1] ~= minPrice then
    levels[1], levels[2] = minPrice, 1
    left = left - 1
  end
  for i = 1, #old, 2 do
    local p, q = old[i], old[i + 1] or 1
    if left <= 0 or worth - p < S.MIN_PROFIT then break end
    if p >= minPrice then
      q = math.min(q, left)
      levels[#levels + 1], levels[#levels + 2] = p, q
      left = left - q
    end
  end
  row.price, row.levels = minPrice, levels
  row.perItem = worth - minPrice
  row.margin = (worth - minPrice) / minPrice * 100
  row.units, row.profit = S.Units(levels, worth, 0)
  row.win = S.WinChance(row.parts, minPrice, cut)
  row.gone = nil
  return true
end
