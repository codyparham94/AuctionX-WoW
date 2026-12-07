-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: dungeon loot worth selling.
--
-- Loot tables ship with the addon (Loot\Data.lua: Dungeon Codex's WoW Forever data,
-- with drop chances), so the tab is full from the start. On top of that AuctionX keeps
-- learning: every boss corpse you loot in a dungeon is one kill and what it dropped is
-- counted; guildmates' kills arrive through guild sync, each kill counted once however
-- many people looted it. A listed drop chance counts like 20 kills, so real kills move
-- it more and more. The game's Adventure Guide adds anything the tables miss.
--
-- Only what can be sold on the AH is shown: Bind on Equip and unbound items
-- (recipes, materials). Bind on Pickup and quest items are never listed.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Loot
local LT = {}
FI.Loot = LT

local KEEP_SEEN = 3 * 86400 -- corpse GUIDs remembered for de-duplication
local PEER_LABEL_MAX = 100  -- well above the longest boss and dungeon names
LT.PEER_ITEMS_MAX = 64      -- no boss drops this many different items in one kill

-- Boss and dungeon names from a guildmate arrive in an addon message. Ones holding the
-- message's separator, UI markup (|) or control characters are not saved.
function LT.ValidPeerLabel(value)
  return type(value) == "string" and #value <= PEER_LABEL_MAX
    and not value:find("%c") and not value:find("|", 1, true) and not value:find("^", 1, true)
end

-- Names saved before that check still show as plain text: the game draws a doubled
-- pipe as one visible pipe, and no markup.
function LT.LiteralText(value)
  if type(value) ~= "string" then return "" end
  return (value:gsub("%c", " "):gsub("|", "||"))
end
local BOSS_WINDOW = 300     -- a boss corpse is looted within 5 minutes of the kill
local MIN_QUALITY = 2       -- green and up

-- ---------------------------------------------------------------------------
-- Bundled loot tables
-- ---------------------------------------------------------------------------
local PRIOR = 20 -- a listed drop chance weighs as much as 20 kills
local UNLISTED_PRIOR = 0.05 -- a drop with no listed chance starts from 5% (also worth PRIOR kills)
local MIN_KILLS = 5 -- an unlisted drop's chance from fewer kills is a guess: not in a run's worth
LT.PRIOR, LT.UNLISTED_PRIOR, LT.MIN_KILLS = PRIOR, UNLISTED_PRIOR, MIN_KILLS
-- An AH price older than this is shown as old and left out of a run's worth. Longer than
-- the Darkmoon and Crates week: rare dungeon gear is listed now and then, not daily.
LT.MAX_PRICE_AGE = 14 * 86400
LT.bosses = {}   -- creature ID -> source
LT.sources = {}  -- every boss, rare spawn and chest: { key, name, instance, items, listed = { [item] = 0..1 }, rare, object }
LT.trash = {}    -- dungeon trash tables: { instance, items, listed }
LT.dungeonInfo = {} -- dungeon name -> { min, max, order } (level range, place in the list)

local function invalidate()
  LT.cache, LT.job, LT.missing = nil, nil, nil
end

function LT:IndexBundled()
  local data = FI.LootData
  if not data then return end
  wipe(self.bosses)
  wipe(self.sources)
  wipe(self.trash)
  wipe(self.dungeonInfo)
  -- wings (Scarlet Monastery, Dire Maul) share one instance: keep their own names
  local perInstance = {}
  for _, dg in ipairs(data.dungeons) do perInstance[dg.instance] = (perInstance[dg.instance] or 0) + 1 end
  for idx, dg in ipairs(data.dungeons) do
    local name = dg.name
    if perInstance[dg.instance] == 1 and GetRealZoneText then
      local real = GetRealZoneText(dg.instance) -- the client's own (localized) name
      if type(real) == "string" and real ~= "" then name = real end
    end
    dg.display = name
    self.dungeonInfo[name] = { min = dg.levels and dg.levels[1], max = dg.levels and dg.levels[2], order = idx }
    for _, b in ipairs(dg.bosses) do
      local npc, bossName, items, drops, rare, object = b[1], b[2], b[3], b[4], b[5], b[6]
      local listed = {}
      for id, pct in pairs(drops or {}) do listed[id] = pct / 100 end
      local src = { key = npc > 0 and ("n" .. npc) or ("x" .. dg.key .. ":" .. bossName), npc = npc > 0 and npc or nil,
        name = bossName, instance = name, levels = dg.levels, items = items, listed = listed,
        rare = rare and true or false, object = object and true or false }
      self.sources[#self.sources + 1] = src
      if src.npc then self.bosses[npc] = src end
    end
    if dg.trash then
      local listed = {}
      for id, pct in pairs(dg.trash[2] or {}) do listed[id] = pct / 100 end
      self.trash[#self.trash + 1] = { instance = name, items = dg.trash[1], listed = listed }
    end
  end
  invalidate()
end

local function db()
  local d = FI.db.loot
  if not d then
    d = { enc = {}, trash = {}, seen = {}, bossNpc = {} }
    FI.db.loot = d
  end
  d.enc, d.trash, d.seen, d.bossNpc = d.enc or {}, d.trash or {}, d.seen or {}, d.bossNpc or {}
  return d
end
LT.DB = db

local function npcFromGUID(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, npc = strsplit("-", guid)
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(npc)
end
LT.NpcFromGUID = npcFromGUID

local function instanceName()
  local name, kind = GetInstanceInfo()
  if kind ~= "party" and kind ~= "raid" then return nil end
  return name
end

local function itemFromLink(link)
  return link and tonumber(link:match("item:(%d+)"))
end

-- ---------------------------------------------------------------------------
-- Recording
-- ---------------------------------------------------------------------------
-- Adds one looted corpse. `items` is a list of item IDs (green and up).
-- Returns true when it was new (not already counted, by us or a guildmate).
function LT:Record(guid, instance, bossKey, bossName, items, t)
  local d = db()
  if not guid or d.seen[guid] then return false end
  t = t or time()
  d.seen[guid] = t
  -- each item once per corpse: the chance is of it dropping at all. Two of one item in
  -- two loot slots (or a guildmate's message naming it 64 times) counted as that many
  -- drops in one kill: more drops than kills, and chances over 100%.
  local once, seenID = {}, {}
  for _, id in ipairs(items) do
    if not seenID[id] then seenID[id] = true; once[#once + 1] = id end
  end
  items = once
  if bossKey then
    local e = d.enc[bossKey]
    if not e then
      e = { n = bossName, i = instance, k = 0, d = {} }
      d.enc[bossKey] = e
    end
    e.n, e.i = bossName or e.n, instance or e.i
    e.k = e.k + 1
    e.last = t
    for _, id in ipairs(items) do e.d[id] = (e.d[id] or 0) + 1 end
  elseif instance then
    local tr = d.trash[instance]
    if not tr then tr = { k = 0, d = {} }; d.trash[instance] = tr end
    tr.k = tr.k + 1
    for _, id in ipairs(items) do tr.d[id] = (tr.d[id] or 0) + 1 end
  end
  invalidate()
  FI:Debounce("lootChanged", 1, function() FI:Fire("FI_LOOT_CHANGED") end)
  return true
end

-- the boss we just killed (ENCOUNTER_END) waits for its corpse to be looted
LT.pending = nil

FI:On("ENCOUNTER_END", function(_, encounterID, name, _, _, success)
  if success ~= 1 and success ~= true then return end
  local inst = instanceName()
  if not inst then return end
  LT.pending = { key = "e" .. tostring(encounterID), name = name, instance = inst, t = time() }
end)

-- boss frames during a fight name the boss's creature too (when there's no encounter event)
FI:On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function()
  local inst = instanceName()
  if not inst then return end
  local d = db()
  for i = 1, 5 do
    local unit = "boss" .. i
    if UnitExists and UnitExists(unit) then
      local npc = npcFromGUID(UnitGUID(unit))
      if npc and not d.bossNpc[npc] then
        d.bossNpc[npc] = { key = "n" .. npc, name = UnitName(unit), instance = inst }
      end
    end
  end
end)

local function readLoot()
  local inst = instanceName()
  if not inst or not GetNumLootItems then return end
  local d = db()
  local byCorpse = {}
  for slot = 1, GetNumLootItems() do
    local link = GetLootSlotLink and GetLootSlotLink(slot)
    local id = itemFromLink(link)
    local quality = id and select(3, FI.GetItemInfo(id))
    if not quality and GetLootSlotInfo then quality = select(5, GetLootSlotInfo(slot)) end
    local guid = GetLootSourceInfo and GetLootSourceInfo(slot)
    if guid and npcFromGUID(guid) then
      byCorpse[guid] = byCorpse[guid] or {}
      if id and (quality or 0) >= MIN_QUALITY then table.insert(byCorpse[guid], { id, quality or 0 }) end
    end
  end
  local now = time()
  for guid, list in pairs(byCorpse) do
    if not d.seen[guid] then
      local npc = npcFromGUID(guid) ---@cast npc integer (byCorpse only holds NPC corpses)
      local bundled = LT.bosses[npc]
      local boss = bundled and { key = bundled.key, name = bundled.name, instance = inst } or d.bossNpc[npc]
      local p = nil
      if not bundled then p = LT.pending end
      if bundled and LT.pending and LT.pending.instance == inst then LT.pending = nil end
      -- first loot after a kill in the same dungeon with a blue or better: the boss
      -- (in Forever every boss drops a guaranteed blue)
      local best = 0
      for _, it in ipairs(list) do best = math.max(best, it[2]) end
      if p and p.instance == inst and now - p.t <= BOSS_WINDOW and best >= 3
        and (not boss or boss.key:sub(1, 1) == "n") then
        -- the encounter's ID beats the boss-frame guess
        boss = { key = p.key, name = p.name, instance = inst }
        d.bossNpc[npc] = boss
        LT.pending = nil
      elseif boss and p and p.key == boss.key then
        LT.pending = nil
      end
      local items = {}
      for _, it in ipairs(list) do items[#items + 1] = it[1] end
      if LT:Record(guid, inst, boss and boss.key, boss and boss.name, items, now) and boss and FI.Sync and FI.Sync.ShareKill then
        FI.Sync:ShareKill(guid, inst, boss.key, boss.name, items)
      end
    end
  end
end

FI:On("LOOT_OPENED", function() readLoot() end)
FI:On("LOOT_READY", function() readLoot() end)

local function gameBuild()
  if GetBuildInfo then return (select(2, GetBuildInfo())) end
end

-- forget old corpse IDs at login
FI:On("PLAYER_LOGIN", function()
  LT:IndexBundled()
  local d = db()
  local now = time()
  for guid, t in pairs(d.seen) do
    if now - t > KEEP_SEEN then d.seen[guid] = nil end
  end
  local j = d.journal
  -- (walking the whole Adventure Guide is one long frame: not at every login)
  local fresh = j and j.dungeons and #j.dungeons > 0 and j.settled
    and j.built and now - j.built < 7 * 86400
    and j.build == gameBuild()
  if not fresh then
    -- (a few encounters a frame, out of combat: LT:ImportJournalAsync)
    C_Timer.After(25, function() LT:ImportJournalAsync() end)
  end
end)

-- ---------------------------------------------------------------------------
-- Adventure Guide: dungeons, bosses and (if the game lists it) their loot
-- ---------------------------------------------------------------------------
local function journalAPI()
  return EJ_GetNumTiers and EJ_SelectTier and EJ_GetInstanceByIndex and EJ_GetEncounterInfoByIndex
end

-- Every tier, dungeon and raid, boss and loot entry the guide lists. pause(): called
-- after each boss and each instance; true when the walk was paused (a frame went by),
-- and then the guide's tier and instance are chosen again: what the guide shows is the
-- game's, and something else may have moved it meanwhile.
local function walkJournal(pause)
  local journal = { built = time(), build = gameBuild(), dungeons = {} }
  for tier = 1, EJ_GetNumTiers() do
    EJ_SelectTier(tier)
    for _, raid in ipairs({ false, true }) do
      local i = 1
      while true do
        local instID, instName = EJ_GetInstanceByIndex(i, raid)
        if not instID then break end
        local inst = { name = instName, raid = raid, bosses = {} }
        if EJ_SelectInstance then EJ_SelectInstance(instID) end
        local j = 1
        while true do
          local bossName, _, encID, _, _, _, dungeonEncID = EJ_GetEncounterInfoByIndex(j, instID)
          if not bossName then break end
          local boss = { name = bossName, key = "e" .. tostring(dungeonEncID or encID), items = {} }
          if EJ_SelectEncounter and EJ_GetNumLoot then
            EJ_SelectEncounter(encID)
            for k = 1, EJ_GetNumLoot() do
              local info = C_EncounterJournal and C_EncounterJournal.GetLootInfoByIndex and C_EncounterJournal.GetLootInfoByIndex(k)
              local itemID = type(info) == "table" and info.itemID or (EJ_GetLootInfoByIndex and select(1, EJ_GetLootInfoByIndex(k)))
              if itemID then boss.items[#boss.items + 1] = itemID end
            end
          end
          inst.bosses[#inst.bosses + 1] = boss
          j = j + 1
          if pause and pause() then
            EJ_SelectTier(tier)
            if EJ_SelectInstance then EJ_SelectInstance(instID) end
          end
        end
        if #inst.bosses > 0 then journal.dungeons[#journal.dungeons + 1] = inst end
        i = i + 1
        if pause and pause() then EJ_SelectTier(tier) end
      end
    end
  end
  return journal
end

-- Keeps a finished read (two in a row that agree make it settled)
local function keepJournal(journal)
  local d = db()
  if #journal.dungeons > 0 then
    -- (the guide can answer short while the game is still loading its items: a read only
    -- counts as settled, and the login read is only skipped, once two in a row agree)
    local count = 0
    for _, inst in ipairs(journal.dungeons) do
      for _, boss in ipairs(inst.bosses) do count = count + 1 + #boss.items end
    end
    journal.count = count
    journal.settled = d.journal ~= nil and d.journal.count == count
    d.journal = journal
    invalidate()
    FI:Fire("FI_LOOT_CHANGED")
    return true
  end
  return false
end

---Reads the whole Adventure Guide at once (one long frame). true when it was kept.
function LT:ImportJournal()
  if not journalAPI() then return false end
  local ok, journal = pcall(walkJournal)
  return ok and keepJournal(journal) or false
end

-- The same a few milliseconds a frame (at login it used to be one long frame, in combat
-- too). Waits out combat, and while the Adventure Guide is open (the walk moves its page).
local journalWorker = CreateFrame("Frame")
journalWorker:Hide()
journalWorker:SetScript("OnUpdate", function(frame)
  local job = LT.journalJob
  if not job then frame:Hide(); return end
  if (InCombatLockdown and InCombatLockdown()) or (EncounterJournal and EncounterJournal:IsShown()) then return end
  job.stopAt = FI:WorkUntil(4)
  local ok, journal = coroutine.resume(job.thread)
  if not ok then
    LT.journalJob = nil
    frame:Hide()
    return -- (a read that fails is dropped, as the whole read always was)
  end
  if coroutine.status(job.thread) == "dead" then
    LT.journalJob = nil
    frame:Hide()
    keepJournal(journal)
  end
end)

function LT:ImportJournalAsync()
  if not journalAPI() or self.journalJob then return end
  local job = {}
  job.thread = coroutine.create(function()
    return walkJournal(function()
      if debugprofilestop() < job.stopAt then return false end
      coroutine.yield()
      return true
    end)
  end)
  self.journalJob = job
  journalWorker:Show()
end

-- ---------------------------------------------------------------------------
-- What it's all worth
-- ---------------------------------------------------------------------------
-- bindType: 0 none, 1 on pickup, 2 on equip, 3 on use, 4 quest
local function itemInfo(id)
  local name, _, quality, _, reqLevel, _, _, _, equipLoc, _, vendor, classID, _, bindType = FI.GetItemInfo(id)
  if not name then return nil end
  return {
    name = name, quality = quality or 1, req = reqLevel or 0, equipLoc = equipLoc or "",
    vendor = vendor or 0, classID = classID, bind = bindType or 0,
  }
end

local function sellable(info)
  return info and info.bind ~= 1 and info.bind ~= 4
end

local function isGear(info)
  return info.equipLoc ~= "" and info.equipLoc ~= "INVTYPE_NON_EQUIP" and info.equipLoc ~= "INVTYPE_BAG"
    and info.equipLoc ~= "INVTYPE_AMMO" and info.equipLoc ~= "INVTYPE_QUIVER"
end

-- twink brackets: 10-19, 20-29, 30-39, 40-49 (the classic battleground brackets)
local function bracket(req)
  if req < 10 or req > 49 then return nil end
  return math.floor(req / 10) * 10 + 9
end

-- Yield only from the UI worker. Synchronous readers use the same calculation.
local function checkpoint(job)
  if job.stopAt and debugprofilestop() >= job.stopAt then coroutine.yield() end
end

local function buildRows(job)
  local d = db()
  local rows, pending, details = {}, 0, {}
  local function add(id, src)
    checkpoint(job)
    local info = details[id]
    if info == nil then
      info = itemInfo(id)
      details[id] = info or false
      if not info then
        pending = pending + 1
        job.missing[id] = true
        FI:ItemName(id)
      elseif sellable(info) then
        local it = FI:Item(id, job.realm)
        local mkt = it and it.mkt
        -- what it's usually worth, as Net Worth counts it (FI:ValuePrice): one troll
        -- listing on a thin BoE was its "AH value", Per Kill and "Rare drop"
        -- (when it has none, nor does the item: the raw market price let a troll price
        -- through; it stands in only where there's no FI:ValuePrice at all)
        local price = mkt and mkt > 0 and mkt or nil
        if price and FI.ValuePrice then price = FI:ValuePrice(id, job.realm) end
        info.price = price
        info.onAH = it and it.qty or 0
        -- a price from over MAX_PRICE_AGE ago is shown as old and left out of a run's worth
        local t = it and math.max(it.seen or 0, it.imported or 0) or 0
        info.priceT = t > 0 and t or nil
        info.priceOld = t > 0 and time() - t > LT.MAX_PRICE_AGE or nil
      end
    end
    if not sellable(info) then return end
    local price = info.price
    local r = {
      id = id, name = info.name, quality = info.quality, req = info.req, bind = info.bind,
      gear = isGear(info), bracket = isGear(info) and info.bind == 2 and bracket(info.req) or nil,
      boss = src.boss, instance = src.instance, trash = src.trash,
      kills = src.kills or 0, drops = src.drops or 0, price = price, priceT = info.priceT, priceOld = info.priceOld,
      onAH = info.onAH, listedChance = src.listed, rareSpawn = src.rareSpawn, object = src.object,
    }
    if r.trash and r.listedChance then
      r.chance = r.listedChance -- per trash mob
      if price then r.perKill = r.chance * price end
    end
    if not r.trash then
      -- (never over 1: kills saved before an item counted once per corpse can hold more
      -- drops than kills)
      if r.listedChance then
        r.chance = math.min(1, (r.listedChance * PRIOR + r.drops) / (PRIOR + r.kills))
      elseif r.kills > 0 and r.drops > 0 then
        -- no listed chance: a weak one stands in (UNLISTED_PRIOR, worth PRIOR kills), so
        -- one lucky drop in one kill reads about 10%, not 100%; and under MIN_KILLS
        -- kills it's a guess, shown as "1 of 1" and left out of a run's worth
        r.chance = math.min(1, (r.drops + UNLISTED_PRIOR * PRIOR) / (r.kills + PRIOR))
        r.uncertain = r.kills < MIN_KILLS or nil
      elseif r.kills > 0 then
        r.chance = 0
      end
      if r.chance and price then r.perKill = r.chance * price end
    end
    rows[#rows + 1] = r
  end
  local known = {}
  -- Adventure Guide items join the bundled boss of the same name
  local guideItems = {}
  if d.journal then
    for _, inst in ipairs(d.journal.dungeons) do
      for _, b in ipairs(inst.bosses) do
        checkpoint(job)
        guideItems[(b.name or ""):lower()] = b.items
      end
    end
  end
  -- kills recorded under another key for the same boss (0.18.0 keyed by encounter)
  local byName = {}
  for key, e in pairs(d.enc) do
    if e.n then
      local n = e.n:lower()
      byName[n] = byName[n] or {}
      table.insert(byName[n], key)
    end
  end
  -- ...in the same dungeon: two dungeons' bosses (or chests) of the same name are two
  -- bosses. The dungeon a kill was saved under is the game's instance name, which for a
  -- wing is the whole instance's ("Scarlet Monastery" for its Graveyard): so a kill
  -- with no dungeon, or one whose dungeon's name is part of this one's, is this boss's.
  local function sameDungeon(x, inst)
    if not x.i or not inst or x.i == inst then return true end
    local a, b = x.i:lower(), inst:lower()
    return a:find(b, 1, true) ~= nil or b:find(a, 1, true) ~= nil
  end
  for _, b in ipairs(LT.sources) do
    local e = d.enc[b.key]
    local mine = {}
    if e then mine[1] = b.key end
    for _, key in ipairs(byName[b.name:lower()] or {}) do
      if key ~= b.key and sameDungeon(d.enc[key], b.instance) then mine[#mine + 1] = key end
    end
    if #mine > 1 or (mine[1] and mine[1] ~= b.key) then
      local merged = { k = 0, d = {} }
      for _, key in ipairs(mine) do
        local x = d.enc[key]
        merged.k = merged.k + x.k
        for id, n in pairs(x.d) do merged.d[id] = (merged.d[id] or 0) + n end
      end
      e = merged
    end
    for _, key in ipairs(mine) do known[key] = true end
    local items, seen = {}, {}
    local function push(id) if not seen[id] then seen[id] = true; items[#items + 1] = id end end
    for _, id in ipairs(b.items) do push(id) end
    if e then for id in pairs(e.d) do push(id) end end
    for _, id in ipairs(guideItems[b.name:lower()] or {}) do push(id) end
    for _, id in ipairs(items) do
      add(id, { boss = b.name, instance = b.instance, kills = e and e.k or 0, drops = e and e.d[id] or 0,
        listed = b.listed[id], rareSpawn = b.rare, object = b.object })
    end
    known[b.key] = true
    known["name:" .. b.name:lower()] = true
  end
  -- (kills merged into a bundled boss above are known; one of the same name in another
  -- dungeon is its own boss)
  for key, e in pairs(d.enc) do
    if not known[key] then
      for id, n in pairs(e.d) do
        -- (a kill can come without a boss or a dungeon name, from a guildmate too: a row
        -- without either broke the tab, for good, as kills are saved)
        add(id, { boss = e.n or "Unknown", instance = e.i or "Unknown", kills = e.k, drops = n })
        known[key .. ":" .. id] = true
      end
    end
  end
  local bundledTrash = {}
  for _, t in ipairs(LT.trash) do
    local rec = d.trash[t.instance]
    bundledTrash[t.instance] = {}
    for _, id in ipairs(t.items) do
      bundledTrash[t.instance][id] = true
      add(id, { boss = "Trash", instance = t.instance, trash = true, kills = rec and rec.k or 0,
        drops = rec and rec.d[id] or 0, listed = t.listed[id] })
    end
  end
  for inst, tr in pairs(d.trash) do
    for id, n in pairs(tr.d) do
      if not (bundledTrash[inst] and bundledTrash[inst][id]) then
        add(id, { boss = "Trash", instance = inst, trash = true, kills = tr.k, drops = n })
      end
    end
  end
  -- Adventure Guide loot not seen drop yet
  if d.journal then
    for _, inst in ipairs(d.journal.dungeons) do
      for _, b in ipairs(inst.bosses) do
        checkpoint(job)
        local e = d.enc[b.key]
        for _, id in ipairs(known["name:" .. (b.name or ""):lower()] and {} or b.items) do
          if not known[b.key .. ":" .. id] then
            add(id, { boss = b.name, instance = inst.name, kills = e and e.k or 0, drops = 0 })
          end
        end
      end
    end
  end

  -- What counts as worth something. Twink gear: Bind on Equip gear for a level
  -- bracket that sells for real money there, either over the bracket's floor below
  -- or in the top quarter of what drops for that bracket (and 1g+). Rare drops: 5% or
  -- less over 20+ kills and 5g+, or any epic with an AH price.
  -- (a price over MAX_PRICE_AGE old counts for neither: it's greyed and out of a run's
  -- worth, and it made a 60-day-old 500g listing the dungeon's "Twink" and "Rare drop")
  local byBracket = {}
  for _, r in ipairs(rows) do
    checkpoint(job)
    if r.bracket and r.price and not r.priceOld then
      byBracket[r.bracket] = byBracket[r.bracket] or {}
      table.insert(byBracket[r.bracket], r.price)
    end
  end
  local cut = {}
  for b, list in pairs(byBracket) do
    table.sort(list)
    cut[b] = list[math.max(1, math.ceil(#list * 0.75))]
  end
  local FLOOR = { [19] = 50000, [29] = 100000, [39] = 150000, [49] = 250000 }
  for _, r in ipairs(rows) do
    checkpoint(job)
    local price = not r.priceOld and r.price or nil
    r.twink = r.bracket and price and (price >= FLOOR[r.bracket]
      or (#(byBracket[r.bracket] or {}) >= 4 and price >= math.max(10000, cut[r.bracket] or 0))) or false
    r.rare = (r.chance and (r.kills >= 20 or r.listedChance) and r.chance <= 0.05 and (price or 0) >= 50000)
      or (r.quality >= 4 and (price or 0) > 0) or false
  end
  return rows, pending
end

local function retryLoadedItems()
  FI:Debounce("lootItems", 0.5, function()
    local missing = LT.missing
    if not missing then return end
    for id, state in pairs(missing) do
      if state == "received" then
        -- The notification can precede usable item data. A lookup can itself
        -- deliver another notification, so ignore it while checking this ID.
        missing[id] = false
        local cached = not (C_Item and C_Item.IsItemDataCachedByID) or C_Item.IsItemDataCachedByID(id)
        local ready = cached and FI.GetItemInfo(id)
        missing[id] = true
        if ready then
          invalidate()
          FI:Fire("FI_LOOT_CHANGED")
          return
        end
      end
    end
  end)
end

local function publish(job, rows, pending)
  LT.cache, LT.cacheRealm, LT.cacheScan = rows, job.realm, job.scan
  LT.pendingItems, LT.missing = pending, job.missing
  if job.checkItems then retryLoadedItems() end
  return rows
end

local function cached(realm)
  if LT.cacheRealm == realm and LT.cacheScan == realm.lastScan then return LT.cache end
end

function LT:Rows()
  local realm = FI:Realm()
  local rows = cached(realm)
  if rows then return rows end
  local job = { realm = realm, scan = realm.lastScan, missing = {} }
  self.job = job
  local ready, pending = buildRows(job)
  if self.job ~= job then return ready end
  self.job = nil
  return publish(job, ready, pending)
end

local lootWorker = CreateFrame("Frame")
lootWorker:Hide()
function LT:RowsAsync()
  local realm = FI:Realm()
  local rows = cached(realm)
  if rows then return rows end
  local job = self.job
  if not job or job.realm ~= realm or job.scan ~= realm.lastScan then
    self.job = { realm = realm, scan = realm.lastScan, missing = {}, thread = coroutine.create(buildRows) }
    lootWorker:Show()
  end
end

lootWorker:SetScript("OnUpdate", function(frame)
  local job = LT.job
  if not job or job.realm ~= FI:Realm() or job.scan ~= job.realm.lastScan then
    LT.job = nil
    frame:Hide()
    return
  end
  job.stopAt = FI:WorkUntil(3)
  local ok, rows, pending = coroutine.resume(job.thread, job)
  if not ok then
    LT.job = nil
    frame:Hide()
    error(rows)
  end
  if rows and LT.job == job then
    LT.job = nil
    frame:Hide()
    publish(job, rows, pending)
    FI:Fire("FI_LOOT_CHANGED")
  end
end)

---Does a drop count in a run's worth? Bosses' and chests' drops, not trash (its chances
---are per mob), not a chance guessed from under MIN_KILLS kills, and not a rare spawn's
---(it isn't up every run, and how often isn't known: its drops are counted on their own,
---LT.RareSpawnWorth), and not at a price over MAX_PRICE_AGE old.
function LT.CountsPerRun(r)
  return r.perKill ~= nil and not r.trash and not r.uncertain and not r.rareSpawn and not r.priceOld
end
---What a rare spawn's drop adds to a run when the rare is up (0 otherwise).
function LT.RareSpawnWorth(r)
  return (r.perKill and r.rareSpawn and not r.trash and not r.uncertain and not r.priceOld) and r.perKill or 0
end

-- Dungeons: gold a full clear is worth on average (sellable boss drops only)
function LT:Dungeons(rows)
  rows = rows or self:Rows()
  local by = {}
  for _, r in ipairs(rows) do
    if r.instance then
      local dg = by[r.instance]
      if not dg then
        local info = self.dungeonInfo[r.instance] or {}
        dg = { name = r.instance, bosses = {}, perClear = 0, perRare = 0, items = 0, kills = 0,
          minLevel = info.min, maxLevel = info.max, order = info.order }
        by[r.instance] = dg
      end
      dg.items = dg.items + 1
      if not r.trash then dg.bosses[r.boss] = math.max(dg.bosses[r.boss] or 0, r.kills) end
      -- per clear: bosses and chests (once a run); trash chances are per mob, so not here
      if LT.CountsPerRun(r) then dg.perClear = dg.perClear + r.perKill end
      dg.perRare = dg.perRare + LT.RareSpawnWorth(r)
      -- (its most valuable drop: at a price that still counts)
      if r.price and not r.priceOld and (not dg.best or r.price > dg.best.price) then dg.best = r end
    end
  end
  local list = {}
  for _, dg in pairs(by) do
    dg.bossCount = 0
    -- runs: the most kills of any of its bosses (the last bosses get skipped sometimes)
    for _, k in pairs(dg.bosses) do dg.bossCount = dg.bossCount + 1; dg.kills = math.max(dg.kills, k) end
    list[#list + 1] = dg
  end
  return list
end

FI:On("FI_SCAN_DONE", invalidate)
FI:On("FI_DATA_MERGED", invalidate)
FI:On("FI_MARKET_CHANGED", invalidate)

local function itemLoaded(_, id, success)
  local job = LT.job
  local missing = job and job.missing or LT.missing
  if success == false or not missing or missing[id] ~= true then return end
  missing[id] = "received"
  if job then job.checkItems = true else retryLoadedItems() end
end
FI:On("FI_ITEM_LOADED", itemLoaded)
FI:On("GET_ITEM_INFO_RECEIVED", itemLoaded)
