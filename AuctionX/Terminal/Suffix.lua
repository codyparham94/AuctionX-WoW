-- Modified for AuctionX on 2026-12-02 and 2026-12-03 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: prices per random suffix.
-- Gear like "Bloodwoven Wraps of the Owl" / "...of the Monkey" is one item ID with a
-- random suffix, and the suffix decides most of what it's worth. Prices keyed by item
-- ID alone mix them all: a cheap "of the Owl" looked like a deal against the average of
-- every suffix. So each full scan also keeps each suffix's own listings and a short
-- daily history, and deals and tooltips judge a suffixed item by its own suffix.
--
-- Saved in realm.sfx[itemID][suffixID] = {
--   n = "Bloodwoven Wraps of the Owl", l = its item string (for its stats: Gear Upgrades),
--   seen, mkt, min, qty, d = depth (flat price,
--   quantity pairs, cheapest first), h = { day, market price, ... } one point per day }
-- (only for items that have shown a suffix; only full scans fill it, guild sync doesn't)
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Suffix
local SX = {}
FI.Suffix = SX

local DAY = 86400
SX.KEEP_DAYS = 45      -- daily points kept per suffix
SX.VALUE_DAYS = 14     -- its value: the median of these last days...
SX.MIN_DAYS = 3        -- ...when it was listed on at least this many of them

-- Can this item have a random suffix? Only weapons and armor do.
local canCache = {}
function SX.CanHave(itemID)
  local c = canCache[itemID]
  if c == nil then
    local _, _, _, _, _, classID = FI.GetItemInfoInstant(itemID)
    if classID == nil then return false end -- not cached by the client yet: ask again later
    c = classID == 2 or classID == 4
    canCache[itemID] = c
  end
  return c
end

-- The suffix in an item link ("item:ID:enchant:gem1:gem2:gem3:gem4:suffix:..."), or nil
-- when there's none. The name in the link comes back too.
---@param link any
---@return integer? suffix
---@return string? name
-- Read once per gear auction of a full scan, so it makes no strings but the suffix's:
-- the first "item:" followed by its numbers, then the 7th field straight from there.
-- (It used to copy all the fields, split them into a string each and copy the name
-- too: some 0.7 KB of garbage per auction, tens of MB a scan.)
local SEVENTH = "^item:[%-%d]*:[%-%d]*:[%-%d]*:[%-%d]*:[%-%d]*:[%-%d]*:([%-%d]*)"
local function suffixOf(link)
  if type(link) ~= "string" then return nil end
  local at = link:find("item:[%-%d:]")
  if not at then return nil end
  local field = link:match(SEVENTH, at) -- (nil: fewer than 7 fields)
  local suffix = field and tonumber(field)
  if not suffix or suffix == 0 then return nil end
  return suffix
end
SX.SuffixOf = suffixOf

function SX.FromLink(link)
  local suffix = suffixOf(link)
  if not suffix then return nil end
  return suffix, link:match("%[(.-)%]")
end

---@param realm table
---@param itemID integer
---@return table? variants  suffixID -> entry, for an item that has shown suffixes
function SX:Variants(realm, itemID)
  return realm and realm.sfx and realm.sfx[itemID]
end

-- The suffix's part of its name: "of the Owl"
function SX:Label(itemID, v)
  local full = v and v.n
  if not full then return nil end
  local base = FI.GetItemInfo(itemID)
  if base and full:sub(1, #base) == base then
    local rest = full:sub(#base + 1):gsub("^%s+", "")
    if rest ~= "" then return rest end
  end
  return full
end

-- What one of this suffix is worth: the median of its daily market prices over the
-- last VALUE_DAYS days, when it was listed on at least MIN_DAYS of them. nil otherwise.
function SX:Value(v, now)
  if not v or not v.h then return nil end
  local from = math.floor((now or time()) / DAY) - SX.VALUE_DAYS
  local list = {}
  for i = 1, #v.h, 2 do
    if v.h[i] > from and v.h[i + 1] > 0 then list[#list + 1] = v.h[i + 1] end
  end
  if #list < SX.MIN_DAYS then return nil end
  table.sort(list)
  local m = #list
  if m % 2 == 1 then return list[(m + 1) / 2] end
  return math.floor((list[m / 2] + list[m / 2 + 1]) / 2 + 0.5)
end

-- ---------------------------------------------------------------------------
-- Full scans: one auction at a time, then each suffix's listings saved at the end
-- ---------------------------------------------------------------------------
-- acc: { [itemID] = { [suffix] = { unit price, count, ... } } },
-- names: { [itemID] = { [suffix] = its name } }, read from the first link that has one
-- (every auction of an item and suffix has the same name: reading it off each one, and
-- building an "item:suffix" key for it, was most of the garbage a scan's gear made)
function SX.Read(acc, names, itemID, link, unit, count)
  local suffix = suffixOf(link)
  if not suffix then return end
  local byItem = acc[itemID]
  if not byItem then byItem = {}; acc[itemID] = byItem end
  local e = byItem[suffix]
  if not e then e = {}; byItem[suffix] = e end
  e[#e + 1] = unit
  e[#e + 1] = count
  local named = names[itemID]
  if not named then named = {}; names[itemID] = named end
  if named[suffix] == nil then
    named[suffix] = link:match("%[(.-)%]")
    -- AuctionX: the item string too, so Gear Upgrades can read this suffix's stats
    named["l" .. suffix] = link:match("item:[%-%d:]+")
  end
end

local function byPrice(a, b) return a[1] < b[1] end
-- Update and prune one item's variants so saving the book can span frames.
function SX:SaveItem(realm, itemID, bySuffix, names, now, markGone)
  realm.sfx = realm.sfx or {}
  local item = realm.sfx[itemID] or {}
  local H = FI.History
  local today = math.floor(now / DAY)
  local keepFrom = today - SX.KEEP_DAYS
  if bySuffix then
    realm.sfx[itemID] = item
    for suffix, e in pairs(bySuffix) do
      local pairsList = {}
      for i = 1, #e, 2 do pairsList[#pairsList + 1] = { e[i], e[i + 1] } end
      table.sort(pairsList, byPrice)
      local flat, qty = {}, 0
      for i, p in ipairs(pairsList) do flat[i * 2 - 1], flat[i * 2] = p[1], p[2]; qty = qty + p[2] end
      local v = item[suffix]
      if not v then v = { h = {} }; item[suffix] = v end
      v.n = (names[itemID] and names[itemID][suffix]) or v.n
      v.l = (names[itemID] and names[itemID]["l" .. suffix]) or v.l
      v.mkt, v.min, v.qty, v.seen = H.MarketPrice(flat, qty), flat[1], qty, now
      v.d = H.Depth(flat, 10)
      -- one point a day: the day's latest market price
      local h = v.h
      if h[#h - 1] == today then h[#h] = v.mkt
      else h[#h + 1] = today; h[#h + 1] = v.mkt end
      -- older than KEEP_DAYS goes
      local cut = 0
      while h[cut + 1] and h[cut + 1] <= keepFrom do cut = cut + 2 end
      if cut > 0 then
        local kept = {}
        for i = cut + 1, #h do kept[#kept + 1] = h[i] end
        v.h = kept
      end
    end
  end
  -- Suffixes absent from a complete scan are no longer listed.
  for suffix, v in pairs(item) do
    if markGone and v.seen ~= now and (v.qty or 0) > 0 then
      v.qty, v.d = 0, nil
    end
    -- a suffix not listed in KEEP_DAYS days goes
    if not v.h or not v.h[#v.h - 1] or v.h[#v.h - 1] <= keepFrom then item[suffix] = nil end
  end
  if not next(item) then realm.sfx[itemID] = nil end
end
