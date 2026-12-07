-- Modified for AuctionX on 2026-12-02, 2026-12-04 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: which market this character trades on.
-- Every ruleset (Normal, PvP, Roleplay, Roleplay PvP) is its own economy, so each one's
-- prices are saved apart: "US PvP - Horde", "US PvP - Neutral AH". The realm's name used
-- to tell them apart, but since the Nov 20, 2026 patch the game hides it from addons; its
-- own rules say the ruleset instead.
--
-- At login, what's saved under a realm's name moves to its market. What was saved under
-- no name (Nov 20 until this version) could be any ruleset's, so its prices only move
-- when every character in it is known to play on this one.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Markets
local M = {}
FI.Markets = M

local H = FI.History
local STRIDE = H.STRIDE
local SAME_SCAN = 600 -- points this close, from two saved copies, are one scan
local SAME_MAIL = 180 -- (see Ledger.lua)
local REGIONS = { [1] = "US", [2] = "KR", [3] = "EU", [4] = "TW", [5] = "CN" }
local MIXED = "mixed"

-- ---------------------------------------------------------------------------
-- The ruleset
-- ---------------------------------------------------------------------------
-- "CAMWOW US2 Realm 6 PvP" -> "PvP". Whole words only: "rp" is part of other names.
function M.RulesetFrom(text)
  local rp, pvp, normal
  for word in (text or ""):lower():gmatch("%a+") do
    if word == "hardcore" then return "Hardcore" end
    if word == "rppvp" or word == "rpvp" or word == "roleplayingpvp" or word == "roleplaypvp" then rp, pvp = true, true
    elseif word == "rp" or word == "roleplay" or word == "roleplaying" then rp = true
    elseif word == "pvp" then pvp = true
    elseif word == "normal" or word == "pve" then normal = true end
  end
  if rp then return pvp and "Roleplay PvP" or "Roleplay" end
  return pvp and "PvP" or (normal and "Normal" or nil)
end

-- What the game's rules say, or nil on a client that doesn't have them
local function fromRules()
  local rules, active = Enum and Enum.GameRule, C_GameRules and C_GameRules.IsGameRuleActive
  if not active or not rules or rules.PvPRuleset == nil or rules.RPRuleset == nil then return nil end
  local okP, pvp = pcall(active, rules.PvPRuleset)
  local okR, rp = pcall(active, rules.RPRuleset)
  if not okP or not okR then return nil end
  if rules.HardcoreRuleset ~= nil then
    local ok, hardcore = pcall(active, rules.HardcoreRuleset)
    if ok and hardcore then return "Hardcore" end
  end
  if rp then return pvp and "Roleplay PvP" or "Roleplay" end
  return pvp and "PvP" or "Normal"
end

-- What the game itself says: its rules, or the realm's name where there is one
function M.Told() return fromRules() or M.RulesetFrom(GetRealmName()) end

local function me() return FI:Me() end

-- This character's ruleset, or nil when it can't be told. When the game doesn't say, it's
-- what it said last time (or what /axt data <ruleset> set) for this character.
function M.Ruleset()
  local told = M.Told()
  if told then return told end
  local known = FI.db and FI.db.rulesets and FI.db.rulesets[me()]
  return known ~= MIXED and known or nil
end

function M.Region() return REGIONS[GetCurrentRegion and GetCurrentRegion() or 0] end

-- "US PvP"; nil when the ruleset can't be told
function M.Name()
  local ruleset, region = M.Ruleset(), M.Region()
  return ruleset and (region and (region .. " " .. ruleset) or ruleset)
end

-- The keys of this character's markets in FI.db.realms: your faction's, and the neutral AH's
function M.Keys()
  local name = M.Name() or GetRealmName() or "Unknown"
  return name .. " - " .. (UnitFactionGroup("player") or "Neutral"), name .. " - Neutral AH"
end

-- ---------------------------------------------------------------------------
-- Two saved copies of a market into one
-- ---------------------------------------------------------------------------
local function mergeHistory(a, b)
  if not b or #b == 0 then return a or {} end
  if not a or #a == 0 then return b end
  local out, n, i, j, last, from = {}, 0, 1, 1, nil, nil
  while i <= #a or j <= #b do
    local src, k
    if j > #b or (i <= #a and a[i] <= b[j]) then src, k, i = a, i, i + STRIDE else src, k, j = b, j, j + STRIDE end
    if not (last and from ~= src and src[k] - last < SAME_SCAN) then
      out[n + 1], out[n + 2], out[n + 3], out[n + 4] = src[k], src[k + 1], src[k + 2], src[k + 3]
      n, last, from = n + STRIDE, src[k], src
    end
  end
  return out
end

local function mergeItem(a, b)
  local function age(it) return math.max(it.seen or 0, it.imported or 0) end
  local cur, old = a, b
  if age(b) > age(a) then cur, old = b, a end
  cur.h = mergeHistory(a.h, b.h)
  cur.n = cur.n or old.n
  return cur
end

-- The index is a level that starts at 100, so the older line is scaled to meet the newer
local function mergeIndex(a, b)
  if not b or #b < 2 then return a or {} end
  if not a or #a < 2 then return b end
  local old, new = a, b
  if a[#a - 1] > b[#b - 1] then old, new = b, a end
  local out, lastLevel = {}, nil
  for i = 1, #old, 2 do
    if old[i] >= new[1] then break end
    out[#out + 1], out[#out + 2], lastLevel = old[i], old[i + 1], old[i + 1]
  end
  if lastLevel and lastLevel > 0 then
    for i = 2, #out, 2 do out[i] = out[i] * new[2] / lastLevel end
  end
  for i = 1, #new do out[#out + 1] = new[i] end
  return out
end

-- `dst` keeps what it has, and gains what it doesn't
local function fill(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then dst[k] = v
    elseif type(v) == "table" and type(dst[k]) == "table" then fill(dst[k], v) end
  end
  return dst
end

-- (a record of AH mails that knows when each was sent, Ledger.lua)
local function timed(x) return x.ts ~= nil and #x.ts == x.n end

-- A trade's mail read into both copies is in both ledgers: it counts once
local function mergeLedger(new, old)
  local byKind = {}
  local function kind(e) return table.concat({ tostring(e.k), tostring(e.i), tostring(e.q), tostring(e.g), tostring(e.f) }, "|") end
  for _, e in ipairs(new.entries or {}) do
    local k = kind(e)
    byKind[k] = byKind[k] or {}
    table.insert(byKind[k], e)
  end
  local out, added, used = {}, 0, {}
  for _, e in ipairs(new.entries or {}) do out[#out + 1] = e end
  for _, e in ipairs(old.entries or {}) do
    local mail, twin = e.k == "sale" or e.k == "buy", nil
    for _, o in ipairs(byKind[kind(e)] or {}) do
      if not used[o] and math.abs((o.t or 0) - (e.t or 0)) <= (mail and SAME_MAIL or 0) then twin = o; break end
    end
    if twin then used[twin] = true
    else out[#out + 1] = e; added = added + 1 end
  end
  if added > 0 then
    local at = {} -- (table.sort alone would shuffle entries of the same second)
    for i, e in ipairs(out) do at[e] = i end
    table.sort(out, function(x, y)
      if (x.t or 0) ~= (y.t or 0) then return (x.t or 0) < (y.t or 0) end
      return at[x] < at[y]
    end)
    new.pairEpoch, new.pairSeq = nil, nil -- a partner's copy starts over (Partner.lua)
    for _, e in ipairs(out) do e.sn = nil end
  end
  new.entries = out
  new.seen = new.seen or {}
  for key, recs in pairs(old.seen or {}) do
    local have = new.seen[key] or {}
    new.seen[key] = have
    for _, r in ipairs(recs) do
      local twin
      for _, o in ipairs(have) do if math.abs(o.t - r.t) <= SAME_MAIL then twin = o end end
      if twin and timed(twin) and timed(r) then
        -- both know when each of their mails was sent: one time per mail, a mail read
        -- into both copies once (counted by number, the record lost its times and its
        -- mails were matched by count again, Ledger.lua)
        local left = {}
        for i, t in ipairs(twin.ts) do left[i] = t end
        for _, t in ipairs(r.ts) do
          local same
          for i, o in ipairs(left) do
            if math.abs(o - t) <= 30 then same = i; break end
          end
          if same then table.remove(left, same) else twin.ts[#twin.ts + 1] = t end
        end
        twin.n = #twin.ts
      elseif twin then twin.n = math.max(twin.n or 0, r.n or 0) else have[#have + 1] = r end
    end
  end
  new.dealPicks = fill(new.dealPicks or {}, old.dealPicks or {})
  new.inbox = new.inbox or old.inbox
  new.lastInbox = math.max(new.lastInbox or 0, old.lastInbox or 0)
  if new.lastInbox == 0 then new.lastInbox = nil end
  return new
end

M.MergeLedger = mergeLedger -- (for the tests)

-- One character's own things, newer copy and older
local MINE = {
  ledger = mergeLedger,
  recipes = fill,
  auctions = function(new) return new end,
  bank = function(new, old) return (old.t or 0) > (new.t or 0) and old or new end,
  partner = function(new, old)
    if not new.link then new.link = old.link end
    new.only = new.only or old.only
    return new
  end,
}

local function mergeCharacter(dst, src, who, srcNewer)
  for name, merge in pairs(MINE) do
    local from = src[name]
    local theirs = type(from) == "table" and from[who]
    if theirs then
      dst[name] = dst[name] or {}
      local ours = dst[name][who]
      if not ours then dst[name][who] = theirs
      elseif srcNewer then dst[name][who] = merge(theirs, ours)
      else dst[name][who] = merge(ours, theirs) end
      from[who] = nil
    end
  end
end

local function newest(a, b) return (a or b) and math.max(a or 0, b or 0) or nil end
local function used(r) return math.max(r.lastScan or 0, r.lastOnline or 0) end

-- Everything in `src` goes into `dst` (in place: others hold on to it)
local function mergeMarket(dst, src)
  -- what 0.46.0 saved goes first, or cleaning it later would take good days with it
  FI.Pack.Clean(src)
  FI.Pack.Clean(dst)
  local srcNewer = used(src) > used(dst)
  for who in pairs(M.Characters(src)) do mergeCharacter(dst, src, who, srcNewer) end
  dst.items = dst.items or {}
  for id, it in pairs(src.items or {}) do
    local have = dst.items[id]
    dst.items[id] = have and mergeItem(have, it) or it
  end
  dst.index, dst.indexAdds = mergeIndex(dst.index, src.index), 0
  for _, k in ipairs({ "lastScan", "liveScan", "lastOnline" }) do dst[k] = newest(dst[k], src[k]) end
  dst.scans = (dst.scans or 0) + (src.scans or 0)
  if src.lastShared and src.lastShared.t > (dst.lastShared and dst.lastShared.t or 0) then dst.lastShared = src.lastShared end
  for _, k in ipairs({ "watch", "scanDays", "buyCaps", "sellPresets", "board", "syncPeers" }) do
    if type(src[k]) == "table" then
      if srcNewer then dst[k] = fill(src[k], dst[k] or {}) else dst[k] = fill(dst[k] or {}, src[k]) end
    end
  end
  if dst.seedBuilt ~= src.seedBuilt then dst.seedBuilt = nil end -- (merging it again adds nothing twice)
end

-- ---------------------------------------------------------------------------
-- Moving what's saved to its market
-- ---------------------------------------------------------------------------
-- The characters with something of their own in a market
function M.Characters(realm)
  local out = {}
  for name in pairs(MINE) do
    if type(realm[name]) == "table" then
      for who in pairs(realm[name]) do out[who] = true end
    end
  end
  for who in pairs(realm.had or {}) do out[who] = true end -- moved out since (see Gather)
  return out
end

-- The ruleset a character is known to play on, MIXED for two of the same name on two
-- rulesets, or nil
local function knownRuleset(who)
  local known = FI.db.rulesets and FI.db.rulesets[who]
  if known == MIXED then return MIXED end
  for key, realm in pairs(FI.db.realms) do
    local ruleset = M.RulesetFrom(key:match("^(.*) %- .-$"))
    if ruleset and M.Characters(realm)[who] then
      if known and known ~= ruleset then return MIXED end
      known = ruleset
    end
  end
  return known
end

-- Are all a market's characters known to play on this ruleset? (`any`: one is enough,
-- as long as none plays on another)
local function allOn(realms, ruleset, any)
  local yes, unknown = false, false
  for _, realm in ipairs(realms) do
    for who in pairs(M.Characters(realm)) do
      local known = knownRuleset(who)
      if known == ruleset then yes = true
      elseif known then return false
      else unknown = true end
    end
  end
  return yes and (any or not unknown)
end

-- What could be this market's: name, kind ("Horde", "Neutral AH") and the saved copy
local function others(ours)
  local out = {}
  for key, realm in pairs(FI.db.realms) do
    local name, kind = key:match("^(.*) %- (.-)$")
    if name and not ours[key] and (kind == "Neutral AH" or kind == UnitFactionGroup("player")) then
      out[#out + 1] = { key = key, name = name, kind = kind, realm = realm }
    end
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end

-- Moves what belongs to this character's market into it. `claim`: the player says what
-- was saved without a realm's name is all this ruleset's. Returns how many items with
-- history came along, and what was left because its ruleset isn't known (or nil).
function M:Gather(claim)
  local ruleset, region = M.Ruleset(), M.Region()
  if not ruleset or not FI.db then return 0 end
  local faction = UnitFactionGroup("player")
  if faction ~= "Horde" and faction ~= "Alliance" then return 0 end
  local homeKey, neutralKey = M.Keys()
  if FI.realmKey ~= homeKey then return 0 end -- (the kind was just set: after a /reload)
  local found = others({ [homeKey] = true, [neutralKey] = true })
  local moved, left, counted = 0, nil, {}

  -- decided before anything moves: moving takes the characters away
  local noName = {}
  for _, f in ipairs({ "Horde", "Alliance" }) do noName[#noName + 1] = FI.db.realms[" - " .. f] end
  local noNameAH = FI.db.realms[" - Neutral AH"]
  if noNameAH then -- both factions scanned it: it remembers who, as they move out one by one
    noNameAH.had = noNameAH.had or {}
    for _, r in ipairs(noName) do
      for who in pairs(M.Characters(r)) do noNameAH.had[who] = true end
    end
  end
  local take = {}
  for _, o in ipairs(found) do
    local named = M.RulesetFrom(o.name)
    if named then
      local at = region
      for _, r in pairs(REGIONS) do
        if o.name:find("%f[%w]" .. r .. "%d*%f[%W]") then at = r end
      end
      take[o] = named == ruleset and at == region
    elseif o.name == "" then
      take[o] = claim or allOn({ o.realm }, ruleset)
      if not take[o] and next(o.realm.items or {}) then left = o end
    elseif o.kind == "Neutral AH" then
      local home = FI.db.realms[o.name .. " - " .. faction]
      take[o] = home ~= nil and allOn({ home }, ruleset, true)
    else
      -- a realm is one ruleset's, so one of its characters tells
      take[o] = allOn({ o.realm }, ruleset, true)
    end
  end

  for _, o in ipairs(found) do
    local dst = FI:Market(o.kind == "Neutral AH" and "neutral" or "home")
    if take[o] then
      for id, it in pairs(o.realm.items or {}) do
        if not counted[id] and it.h and #it.h > 0 then counted[id], moved = true, moved + 1 end
      end
      mergeMarket(dst, o.realm)
      FI.db.realms[o.key] = nil
    elseif o.name == "" and o.kind ~= "Neutral AH" then
      -- its prices may be another ruleset's, but this character's own things are theirs
      if M.Characters(o.realm)[me()] then
        o.realm.had = o.realm.had or {}
        o.realm.had[me()] = true
        mergeCharacter(dst, o.realm, me(), used(o.realm) > used(dst))
      end
    end
  end
  return moved, left
end

-- Older versions kept your things under your first name alone, so two characters with
-- the same first name (different surnames) shared one P&L, net worth, bank and so on.
-- At login, what's under this character's first name moves to its whole name (the first
-- of them to log in after the update takes it: what was shared can't be told apart).
local RENAMED = { "wealth" }
for name in pairs(MINE) do RENAMED[#RENAMED + 1] = name end
function M.MoveToFullName()
  local full, first = FI:Me(), FI:FirstName()
  if full == first or full == "?" then return 0 end
  local moved = 0
  for _, realm in pairs(FI.db.realms or {}) do
    if type(realm) == "table" then
      for _, name in ipairs(RENAMED) do
        local t = realm[name]
        if type(t) == "table" and t[first] ~= nil and t[full] == nil then
          t[full], t[first] = t[first], nil
          moved = moved + 1
        end
      end
      if realm.had and realm.had[first] and not realm.had[full] then realm.had[full], realm.had[first] = true, nil end
    end
  end
  local rs = FI.db.rulesets
  if rs and rs[first] ~= nil and rs[full] == nil then rs[full], rs[first] = rs[first], nil end
  return moved
end

-- At login, before anything else reads saved data
function M:Open()
  FI.db.rulesets = FI.db.rulesets or {}
  M.MoveToFullName()
  local told, who = M.Told(), me()
  if told then
    local known = knownRuleset(who)
    FI.db.rulesets[who] = (known == nil or known == told) and told or MIXED
  end
  FI.realmKey, FI.neutralKey = M.Keys()
  local moved, left = self:Gather()
  if moved > 0 then
    FI:Print("Your saved prices for %s items are now kept as %s.", FI.Number(moved), M.Name())
  end
  if left and not left.realm.claimHint then
    left.realm.claimHint = true
    FI:Print("Prices saved since the Nov 20 patch could be from more than one ruleset, so they're set aside. If every %s character you've used since is on %s, type /axt data claim.",
      UnitFactionGroup("player"), M.Ruleset())
  end
end

-- /axt data claim
function M:Claim()
  if not M.Ruleset() then return FI:Print("Your ruleset isn't known yet. Set it first: /axt data normal, pvp, rp or rppvp.") end
  if FI.realmKey ~= M.Keys() then return FI:Print("Type /reload first, then /axt data claim.") end
  local moved = self:Gather(true)
  if moved == 0 then return FI:Print("There are no prices set aside.") end
  H.cache, H.building = nil, nil
  FI:Print("Your saved prices for %s items are now kept as %s.", FI.Number(moved), M.Name())
  FI:Fire("FI_DATA_MERGED", "AuctionX")
end
