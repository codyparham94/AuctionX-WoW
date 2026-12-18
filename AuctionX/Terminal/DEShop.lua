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
---@field profit number      expected profit on all of them
---@field win number         chance (0-1) one disenchant brings more than `price`
---@field parts AXT.DEPart[]
---@field pace number?       items' worth of materials the AH buys a day (nil = not known)
---@field mats AXT.DEMatSales[]?
---@field oldest integer?    oldest material price behind the value
---@field qtyKnown boolean   false: only the lowest price is known (a guild scan)
---@field blocked boolean    a disenchant of gear this level failed for low skill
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

-- Every piece of gear in the latest scan listed under its disenchant value, best
-- expected profit first. Second value: how many gear items' info is still loading;
-- third: those items' ids (a set).
---@param now integer?
---@return AXT.DERow[] rows
---@return integer pending
---@return table<integer, boolean> pendingIDs
function S:Find(now)
  now = now or time()
  local realm = FI:Realm()
  local DE = FI.Disenchant
  local cut = FI:CutRate()
  local since = (realm.lastScan or 0) - self.SCAN_SLACK
  local skill = self.EnchantingSkill()
  local rows, pending, pendingIDs = {}, 0, {}
  for id, it in pairs(realm.items or {}) do
    if it.min and it.min > 0 and it.seen and it.seen >= since then
      local _, _, _, _, _, classID = FI.GetItemInfoInstant(id)
      if classID == 2 or classID == 4 then
        local band, known = DE:Band(id)
        if not known then pending, pendingIDs[id] = pending + 1, true end
        local value, parts
        if band then value, parts = self.Value(id) end
        if value and value > 0 and parts then
          local worth = value * (1 - cut)
          local levels, qtyKnown = listings(it)
          local price = levels[1]
          if price and worth - price >= self.MIN_PROFIT then
            local units, profit = 0, 0
            for i = 1, #levels, 2 do
              local p, q = levels[i], levels[i + 1] or 1
              if worth - p < self.MIN_PROFIT then break end -- cheapest first
              units, profit = units + q, profit + (worth - p) * q
            end
            local pace, _, mats = DE:ItemsPerDay(parts, value, now)
            local ilvl = select(4, FI.GetItemInfo(id))
            local name, loading = FI:ItemName(id)
            rows[#rows + 1] = {
              id = id, quality = band.quality, level = band.level, ilvl = ilvl, weapon = band.weapon,
              price = price, value = value, worth = worth, perItem = worth - price,
              margin = (worth - price) / price * 100, units = units, profit = profit,
              win = self.WinChance(parts, price, cut), parts = parts, pace = pace, mats = mats,
              oldest = DE:OldestPrice(parts), qtyKnown = qtyKnown,
              blocked = skill ~= nil and self.Blocked(ilvl, skill) or false,
              name = name, loading = loading,
            }
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.id < b.id
  end)
  return rows, pending, pendingIDs
end
