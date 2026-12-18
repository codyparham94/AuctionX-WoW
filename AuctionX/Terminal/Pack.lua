-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-06, 2026-12-18 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: daily prices from Blizzard's auction house data.
-- They come in their own addons, one per market (AuctionXData_US_PvP_Horde ...), built
-- by tools/prices.py. Only yours are loaded: your faction's at login, the neutral one the
-- first time something looks at that market.
--
-- These prices are a layer over your own: nothing here is written to saved data or sent
-- to other players (Blizzard allows keeping its data for 30 days, no longer). What ends up
-- saved or in chat (Ledger, /axt post) asks realm.items instead. Whatever else wants
-- an item's price asks FI:Item or FI:Price, which answer with whichever is newer, your
-- scans (and guildmates') or the pack. Scanning, guild sync, alerts and deals keep
-- reading realm.items.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Pack
local P = {}
FI.Pack = P

local H = FI.History
local STRIDE, DAY = H.STRIDE, H.DAY
-- Pack formats read: 1 = a price a day; 2 = a price per slot (pack.slot seconds: 6 hours)
local FORMATS = { [1] = true, [2] = true }
P.SOURCE = "Blizzard"
P.KEEP = 28 * DAY             -- nothing older is used, however old the installed pack is
P.FULL = 21                   -- days of history a full price pack has
local IMPORT_LOSES = 2 * DAY  -- an imported price must be this much newer to beat the pack's
local NEAR = 12 * 3600        -- a pack point this close to one of yours adds nothing

local function n36(s) return tonumber(s, 36) end

-- ---------------------------------------------------------------------------
-- Which market is this?
-- ---------------------------------------------------------------------------
local REGIONS = { [1] = "US", [2] = "KR", [3] = "EU", [4] = "TW" }
local RULESETS = { pvp = "PvP", normal = "Normal", roleplay = "Roleplay", rppvp = "Roleplay PvP" }

-- "US PvP - Horde" and its addon's name, or nil when it can't be told. Every ruleset is
-- its own economy, so this never guesses: no market, no prices. The game says which one
-- (Markets.lua); /axt data <ruleset> is only for when it doesn't, and only for that character.
function P:Market(which)
  local region = REGIONS[GetCurrentRegion and GetCurrentRegion() or 0]
  local ruleset = FI.Markets.Ruleset()
  if ruleset == "Hardcore" then return nil end -- (there's no data for it)
  local faction = UnitFactionGroup("player")
  if not region or not ruleset or (faction ~= "Alliance" and faction ~= "Horde") then return nil end
  if which == "neutral" then faction = "Neutral"
  elseif which == "other" then faction = faction == "Horde" and "Alliance" or "Horde" end
  return ("%s %s - %s"):format(region, ruleset, faction),
    ("AuctionXData_%s_%s_%s"):format(region, (ruleset:gsub(" ", "")), faction)
end

-- ---------------------------------------------------------------------------
-- Loading
-- ---------------------------------------------------------------------------
-- What's loaded, per market ("home", "neutral"): { data, first, views }
P.packs = {}

-- Takes over a pack's table. Returns true, or nil and why not.
function P:Use(which, pack, market, now)
  self.packs[which] = nil
  if type(pack) ~= "table" or not FORMATS[pack.v] or type(pack.items) ~= "table" or not pack.t or not pack.base then
    return nil, "its format isn't one this version of AuctionX reads: update both addons"
  end
  if pack.market ~= market then return nil, "it's for another market" end
  if now - pack.t > P.KEEP then return nil, "it's over 28 days old: update it" end
  local slot = tonumber(pack.slot) or DAY -- (format 1: a day)
  self.packs[which] = {
    data = pack,
    slot = slot,
    near = math.min(NEAR, slot / 2), -- a pack point this close to one of yours adds nothing
    first = math.floor((now - P.KEEP) / slot) + 1 - pack.base, -- the oldest slot still used
    views = setmetatable({}, { __mode = "v" }),
  }
  return true
end

-- The addon API moved into C_AddOns in newer clients
local function load(name)
  local fn = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
  if not fn then return nil, "MISSING" end
  local ok, loaded, reason = pcall(fn, name)
  if not ok then return nil, "MISSING" end
  return loaded, reason
end

-- Any AuctionX Data at all? (to tell "not installed" from "which ruleset is this?")
local function anyInstalled()
  local api = C_AddOns or _G
  if not api.GetNumAddOns or not api.GetAddOnInfo then return false end
  for i = 1, api.GetNumAddOns() do
    local name = api.GetAddOnInfo(i)
  end
  return false
end
P.Installed = anyInstalled

-- Loads a market's prices. Returns true when there are any.
function P:Load(which)
  local market, name = self:Market(which)
  self.tried[which] = true
  if which == "home" then self.market = market end
  local function no(why)
    if which == "home" then self.why = why end
  end
  if FI.settings.pack == false then return no("turned off (/axt data on)") end
  if not market then
    local home = FI:Market("home")
    if REGIONS[GetCurrentRegion and GetCurrentRegion() or 0] and not FI.Markets.Ruleset() and anyInstalled() then
      if not home.packHint then
        home.packHint = true
        FI:Print("AuctionX Data is installed, but the game doesn't say which ruleset you're on. Set it once: /axt data normal, pvp, rp or rppvp.")
      end
      return no("the game doesn't say which ruleset you're on (/axt data normal, pvp, rp or rppvp)")
    end
    return no("there are none for this market yet")
  end
  local pack = self.packs[which] and self.packs[which].data
  if not pack then
    -- AuctionX: the separate daily-price addons aren't loaded; your scans and the
    -- shipped history are the prices
    do return no("AuctionX uses your own scans and the shipped history") end
  end
  local ok, why = self:Use(which, pack, market, time())
  no(why)
  return ok
end

-- Stops using every loaded price. A pack can't be loaded twice, so the neutral one isn't
-- tried again either: both come back with a /reload.
local function changed()
  H.cache, H.building = nil, nil
  FI:Fire("FI_DATA_MERGED", P.SOURCE)
end
function P:Drop(why)
  self.packs, self.why = {}, why
  self.tried.neutral, self.tried.other = true, true
  changed()
end

-- ---------------------------------------------------------------------------
-- Reading: "price,qty;day,price,qty;day,price,qty" (base36)
-- ---------------------------------------------------------------------------
-- An item's newest price in the pack: price, quantity listed (0 when it wasn't in the
-- latest snapshot), when. nil when it has none from the last 28 days.
local function newest(pk, s)
  local data, first = pk.data, pk.first
  local p, q = s:match("^(%w+),(%w+)")
  p, q = n36(p), n36(q)
  if p > 0 then return p, q, data.t end
  local d
  d, p = s:match(";(%w+),(%w+),%w+$")
  d = d and n36(d)
  if not d or d < first then return nil end
  return n36(p), 0, math.min(data.t, (data.base + d) * pk.slot + pk.slot / 2)
end

-- Your history with the pack's days filled in where you have nothing near them, in time
-- order. `out` is filled (and returned); `from` leaves out older points.
local function fill(out, pk, s, h, from)
  local data, first = pk.data, pk.first
  local n, i, nh = 0, 1, #h
  local now, nowQty = s:match("^(%w+),(%w+)")
  local slot, near = pk.slot, pk.near
  local lastDay = math.floor(data.t / slot) - data.base
  while i <= nh and from and h[i] < from do i = i + STRIDE end
  local prev = h[i - STRIDE] -- time of your newest point before the pack's
  local function own(before)
    while i <= nh and (not before or h[i] <= before) do
      out[n + 1], out[n + 2], out[n + 3], out[n + 4] = h[i], h[i + 1], h[i + 2], h[i + 3]
      n, prev, i = n + STRIDE, h[i], i + STRIDE
    end
  end
  local function add(t, p, q, closeTo)
    if from and t < from then return end
    own(t)
    if (prev and t - prev < (i > nh and closeTo or near)) or (i <= nh and h[i] - t < near) then return end
    -- (marked like a daily import: a snapshot can't see sales, and the time between
    -- two of them isn't time your scans watched the market)
    out[n + 1], out[n + 2], out[n + 3], out[n + 4] = t, p, q, H.DAILY
    n = n + STRIDE
  end
  for day, p, q in s:gmatch(";(%w+),(%w+),(%w+)") do
    local d = n36(day)
    if d >= first and not (d == lastDay and now ~= "0") then
      add(math.min(data.t, (data.base + d) * slot + slot / 2), n36(p), n36(q))
    end
  end
  -- (the latest price goes after your last scan however close: it's the current one)
  if now ~= "0" then add(data.t, n36(now), n36(nowQty), 600) end
  own()
  for k = #out, n + 1, -1 do out[k] = nil end
  H.Changed(out) -- (the walk reuses one table: what was worked out for the last item is not this one's)
  return out
end

P.tried = {}

-- A market's loaded pack, or nil. The neutral one is loaded the first time it's asked for.
local function packOf(realm)
  if realm == FI:Market("home") then return P.packs.home end
  if realm == FI:Market("neutral") then
    if not P.tried.neutral and P.tried.home then P:Load("neutral") end
    return P.packs.neutral
  end
  -- the other faction's (Arbitrage's cross-faction routes), the first time it's asked for
  if FI.OtherMarket and realm == FI:OtherMarket() then
    if not P.tried.other and P.tried.home then P:Load("other") end
    return P.packs.other
  end
  return nil
end

-- The pack, and its string for an item
local function entry(realm, id)
  local pk = packOf(realm)
  local s = pk and pk.data.items[id]
  if s then return pk, s end
end

-- Does the pack's price (from tPack) beat the item's own?
local function packWins(it, tPack)
  if not it or not it.mkt or it.mkt <= 0 then return true end
  local seen, imported = it.seen or 0, it.imported or 0
  -- Auctionator's price is one day's lowest listing: a scan of the whole market is better
  if imported > seen then return tPack > seen and tPack > imported - IMPORT_LOSES end
  return tPack > seen
end

-- ---------------------------------------------------------------------------
-- What the rest of the addon uses
-- ---------------------------------------------------------------------------
-- A view's history is built the first time something reads it
local VIEW = { __index = function(v, k)
  if k ~= "h" then return nil end
  local own = rawget(v, "own")
  local oh = own and own.h -- (unpacks a saved history: see current)
  local h = fill({}, rawget(v, "pack"), rawget(v, "packed"), oh or {})
  v.h = h
  -- built from the history as it is now, unpacked or not: still current
  if own then v.ofH, v.ofHs, v.ofN = rawget(own, "h"), rawget(own, "hs"), oh and #oh or 0 end
  return h
end }

local function build(realm, id, pk, s)
  local own = realm.items[id]
  local p, q, t = newest(pk, s)
  if not p and not own then return nil end
  local v = {}
  if own then for k, x in pairs(own) do if k ~= "h" then v[k] = x end end end
  v.own, v.pack, v.packed = own, pk, s
  if p and packWins(own, t) then
    v.mkt, v.imported, v.src, v.packT = p, t, P.SOURCE, t
    v.shared = nil
  end
  -- The count is from the pack's snapshot even when its last price is older:
  -- a newer snapshot with none listed clears the old count and lowest listing.
  if pk.data.t > H.StockTime(own) then
    v.qty, v.min, v.cnt = q or 0, nil, nil
  end
  return setmetatable(v, VIEW)
end

-- Is a view still the item's? Its history is looked at without reading `h`: a saved
-- history is unpacked the first time `h` is read (History.lua), and most callers only
-- want the price, so this used to unpack every history it was asked about. A history
-- unpacked, replaced or added to since makes a new view.
local function current(v, own)
  if v.own ~= own then return false end
  if not own then return true end
  local h = rawget(own, "h")
  return v.ofH == h and v.ofHs == rawget(own, "hs") and v.ofN == (h and #h or 0)
    and v.ofSeen == own.seen and v.ofImported == own.imported
    and v.ofMkt == own.mkt and v.ofQty == own.qty and v.ofGone == own.goneAt
    and v.ofMin == own.min and v.ofCnt == own.cnt
end

local function remember(v, own)
  local h = rawget(own, "h")
  v.ofH, v.ofHs, v.ofN = h, rawget(own, "hs"), h and #h or 0
  v.ofSeen, v.ofImported, v.ofMkt, v.ofQty = own.seen, own.imported, own.mkt, own.qty
  v.ofGone, v.ofMin, v.ofCnt = own.goneAt, own.min, own.cnt
end

---An item's price data: its own, or (with a price pack) a read-only view of it with the
---pack's newer price and history. Never save it or write to it.
---@param itemID integer
---@param realm AXT.Realm?
---@return AXT.Item?
function FI:Item(itemID, realm)
  realm = realm or self:Realm()
  local pk, s = entry(realm, itemID)
  local own = realm.items[itemID]
  if not pk then return own end
  local v = pk.views[itemID]
  if v and current(v, own) then return v end
  v = build(realm, itemID, pk, s)
  if not v then return own end
  if own then remember(v, own) end
  pk.views[itemID] = v
  return v
end

-- The same for walking the whole market: the history goes into one reused table, so it's
-- only good until the next call, and only reaches back to `from`.
local scratch = {}
function P:Walk(realm, itemID, own, from)
  local pk, s = entry(realm, itemID)
  if not pk then return own end
  local v = build(realm, itemID, pk, s)
  if not v then return own end
  v.h = fill(scratch, pk, s, own and own.h or {}, from)
  return v
end

---Just the price (nil when there's none), cheaper than FI:Item
---@param itemID integer
---@param realm AXT.Realm?
---@return integer? copper
function FI:Price(itemID, realm)
  realm = realm or self:Realm()
  local own = realm.items[itemID]
  local pk, s = entry(realm, itemID)
  if pk then
    local p, _, t = newest(pk, s)
    if p and packWins(own, t) then return p end
  end
  return own and own.mkt
end

---What one is worth when you own it (Net Worth: bags, bank, mail, auctions up). The
---market price is the cheapest listings right now, and on a thin market that can be a
---single listing at ten times what it ever sells for: one such item made a bag "worth"
---hundreds of gold. So it's never above the item's usual price: the median of its last
---3 days (daily averages, troll prices left out), or its 14-day value when there's no
---recent one. A price that has just dropped is used as it is.
---@return number?
-- (worked out once per item until its prices change: Net Worth, the P&L and the bag
-- total ask for the same items over and over)
-- The cache is looked at first, with what it needs to know about the item's history
-- read without unpacking it or building its view: its own history (the saved string
-- while it's packed, else its length and newest time) and the pack in use. Looked at
-- after FI:Item and its history, a cached answer cost a pack view's fill every time.
local valueCache = setmetatable({}, { __mode = "k" })
function FI:ValuePrice(itemID, realm)
  realm = realm or self:Realm()
  local now = self:Price(itemID, realm)
  if not now or now <= 0 then return nil end
  local byRealm = valueCache[realm]
  if not byRealm then byRealm = {}; valueCache[realm] = byRealm end
  local hour = math.floor(time() / 3600) -- (its 3-day window moves on slowly)
  local own = realm.items[itemID]
  local pk = entry(realm, itemID)
  local oh = own and rawget(own, "h")
  local hs = own and rawget(own, "hs")
  local n = type(oh) == "table" and #oh or 0
  local last = n > 0 and oh[n - 3] or nil
  local seen = own and own.seen
  local c = byRealm[itemID]
  if c and c.now == now and c.hour == hour and c.own == own and c.pk == pk and c.hs == hs
    and c.n == n and c.last == last and c.seen == seen then return c.v end
  local it = self:Item(itemID, realm)
  if not it then return now end
  local t = time()
  local usual = FI.History.RecentValue(it, t, 3) or FI.History.FairValue(it, t)
  local v = (usual and usual > 0 and usual < now) and usual or now
  -- (read again: building the view may have unpacked the history)
  oh, hs = own and rawget(own, "h"), own and rawget(own, "hs")
  n = type(oh) == "table" and #oh or 0
  last = n > 0 and oh[n - 3] or nil
  c = c or {}
  c.now, c.hour, c.own, c.pk, c.hs, c.n, c.last, c.seen, c.v = now, hour, own, pk, hs, n, last, seen, v
  byRealm[itemID] = c
  return v
end

---Is the item's price one from the pack? (Then `imported` says when it's from.)
---@param it AXT.Item?
function P.Is(it) return it ~= nil and it.packT ~= nil end

-- Days the pack covers, for "how often is this listed" (same keys as realm.scanDays)
function P:Days(realm)
  local out, pk = {}, packOf(realm)
  if not pk then return out end
  for day in (pk.data.days or ""):gmatch("%w+") do
    local d = n36(day)
    if d >= pk.first then out[math.floor((pk.data.base + d) * pk.slot / DAY)] = true end
  end
  return out
end

-- Every item the market's pack has prices for (nil without one): { [itemID] = ... }
function P:Items(realm)
  local pk = packOf(realm or FI:Realm())
  return pk and pk.data.items or nil
end

-- When a market's pack is from (nil without one)
function P:Time(realm)
  local pk = packOf(realm or FI:Realm())
  return pk and pk.data.t or nil
end

-- ---------------------------------------------------------------------------
-- /axt data
-- ---------------------------------------------------------------------------
function P:Command(arg)
  arg = (arg or ""):lower():gsub("[%s%-]", "")
  if arg == "rp" then arg = "roleplay" elseif arg == "pve" then arg = "normal" end
  if arg == "on" or arg == "off" then
    FI.settings.pack = arg == "on"
  elseif arg == "auto" or RULESETS[arg] then
    local named = FI.Markets.Told()
    if named and RULESETS[arg] and RULESETS[arg] ~= named then
      return FI:Print("You're on %s, so it only shows %s prices.", named, named)
    end
    if not named then
      FI.db.rulesets = FI.db.rulesets or {}
      FI.db.rulesets[FI:Me()] = RULESETS[arg] -- (auto: forgotten)
    end
    if self.packs.home and self:Market() ~= self.market then
      -- the other ruleset's prices go at once, not at the next /reload
      self:Drop("your ruleset changed (/reload loads its prices)")
    end
  elseif arg == "claim" then
    return FI.Markets:Claim()
  elseif arg ~= "" then
    return FI:Print("/axt data  |  on  |  off  |  claim  |  auto, pvp, normal, rp, rppvp (your ruleset)")
  end
  if arg == "off" then
    -- dropped from memory too: /axt data on needs a /reload to bring it back
    self:Drop("turned off (/axt data on)")
  elseif arg ~= "" and not self.packs.home and not (self.why or ""):find("/reload", 1, true) then
    self.tried.neutral, self.tried.other = nil, nil
    if self:Load("home") then changed() end
    if not self.packs.home and arg == "on" then return FI:Print("Daily prices are on. Type /reload to load them.") end
  end
  local any
  for _, which in ipairs({ "home", "neutral" }) do
    local pk = packOf(FI:Market(which))
    if pk then
      any = true
      local n, days = 0, 0
      for _ in pairs(pk.data.items) do n = n + 1 end
      for _ in pairs(self:Days(FI:Market(which))) do days = days + 1 end
      FI:Print("Daily prices for %s: %s items, from %s, with %d %s of history%s.",
        (pk.data.market:gsub("Neutral$", "Neutral AH")), FI.Number(n), FI.Ago(pk.data.t), days, days == 1 and "day" or "days",
        days < P.FULL and (" so far (it grows a day at a time, up to %d)"):format(P.FULL) or "")
    end
  end
  if not any then return FI:Print("No daily prices: %s.", self.why or "not loaded") end
  FI:Print("Source: Blizzard Entertainment's Game Data API. Your own scans count whenever they're newer.")
end

-- ---------------------------------------------------------------------------
-- 0.46.0 saved Blizzard's prices into your history, where they'd have stayed for good.
-- They sit at midday UTC like every imported day, so all of those go from a market it
-- touched; the shipped history comes back at login.
-- ---------------------------------------------------------------------------
function P.Clean(realm)
  if not realm.marketBuilt then return end
  for id, it in pairs(realm.items) do
    local h, out, n, last = it.h or {}, {}, 0, nil
    for i = 1, #h, STRIDE do
      if h[i] % DAY ~= DAY / 2 then
        out[n + 1], out[n + 2], out[n + 3], out[n + 4] = h[i], h[i + 1], h[i + 2], h[i + 3]
        n = n + STRIDE
        if h[i + 1] > 0 then last = h[i + 1] end
      end
    end
    if n < #h then it.h = out end
    if it.imported then
      if it.imported > (it.seen or 0) then it.mkt = last end -- (it was the imported one)
      it.imported, it.src = nil, nil
    end
    if n == 0 and not it.seen then realm.items[id] = nil end
  end
  realm.marketBuilt, realm.seedBuilt, realm.importSeen = nil, nil, nil
  FI.db.importSeen = nil
end

FI:On("PLAYER_LOGIN", function()
  P.Clean(FI:Market("home"))
  P.Clean(FI:Market("neutral"))
  FI.settings.market, FI.settings.marketHint = nil, nil -- 0.46.0's, for every realm at once
  if P:Load("home") then changed() end
  -- (the neutral AH's prices load the first time something asks for them: loading them
  -- after login was a freeze felt while the game was still busy loading)
end)
