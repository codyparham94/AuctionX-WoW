-- Modified for AuctionX on 2026-12-04, 2026-12-06, 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: net worth across your characters
-- Gold, bags, bank, auctions you have up and mail on the way, for every character
-- you play on this faction, valued at today's market prices. Gold and bag contents
-- are saved per character as you play (the bank is already saved by Ledger.lua and
-- auctions by Auctions.lua), so an alt's worth shows while you're on another.
-- Unrealized gains come from the P&L ledger: open positions (bought or crafted, not
-- sold yet) at today's price against what they cost.
-- A net worth line over time is kept too: one point an hour, one a day after two weeks.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Portfolio
local P = {}
FI.Portfolio = P

local DAY = 86400
local LOG_EVERY = 3600     -- at most one point an hour (a newer one replaces it)
local LOG_FINE_DAYS = 14   -- after that, one point a day

---@class AXT.Wealth
---@field gold integer?     copper on hand, last we saw
---@field goldT integer?
---@field bags table<integer, integer>?  itemID -> count, things you could sell
---@field bagsT integer?
---@field bagsBound integer? soulbound stacks (not counted)

local function me() return FI:Me() end

-- Kept with your faction's market, like the bank copy and your auctions
local function store()
  local home = FI:Market("home")
  home.wealth = home.wealth or {}
  return home.wealth
end

local function mine()
  local w = store()
  local who = me()
  w[who] = w[who] or {}
  return w[who]
end

-- ---------------------------------------------------------------------------
-- Saving what the game only shows for the character you're on
-- ---------------------------------------------------------------------------
-- Around login and logout the game can say 0 while your gold isn't loaded (or is
-- already gone), so a 0 is only believed when it comes with a change of money
-- (`changed`, PLAYER_MONEY); otherwise it never replaces gold we've seen. The same rule
-- as the gold list's (Gold.lua): without it, logging out left the character at 0 here.
function P:SaveGold(changed)
  if not FI.db or not GetMoney then return end
  local money = GetMoney()
  if type(money) ~= "number" then return end
  if me() == "?" then return end -- name not known yet
  local d = mine()
  if money == 0 and not changed and (d.gold or 0) > 0 then return end
  d.gold, d.goldT = money, time()
end

-- The gold list (Gold.lua) knows every character's gold, on every realm, from before
-- Net Worth kept its own. A character's entry there: the one of that name on your side
-- (your faction), or of those, the one on your realm. nil when that's still not one.
local function listed(who)
  if not FI.db or type(FI.db.gold) ~= "table" then return nil end
  local faction, realm = UnitFactionGroup and UnitFactionGroup("player"), GetRealmName and GetRealmName()
  local found, here, nFound, nHere = nil, nil, 0, 0
  for _, c in pairs(FI.db.gold) do
    if type(c) == "table" and c.name == who and type(c.money) == "number"
      and (c.faction == nil or faction == nil or c.faction == faction) then
      found, nFound = c, nFound + 1
      if c.realm == realm then here, nHere = c, nHere + 1 end
    end
  end
  if nFound == 1 then return found end
  if nHere == 1 then return here end
end
P.Listed = listed

-- Characters left at 0 by a logout before that rule: the gold list kept what they
-- really had (a true 0 is a 0 there too), so theirs is taken from it.
function P:RepairGold()
  if not FI.db or type(FI.db.gold) ~= "table" then return end
  local fixed = false
  for who, d in pairs(store()) do
    local c = type(d) == "table" and d.gold == 0 and listed(who)
    if c and c.money > 0 then
      d.gold, fixed = c.money, true
    end
  end
  return fixed
end

function P:SaveBags()
  if not FI.db or not C_Container or not C_Container.GetContainerNumSlots then return end
  local items, bound, slots = {}, 0, 0
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      slots = slots + 1
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID then
        if info.isBound then bound = bound + 1
        else items[info.itemID] = (items[info.itemID] or 0) + (info.stackCount or 1) end
      end
    end
  end
  if slots == 0 then return end -- bags not loaded yet: keep the last copy
  local d = mine()
  d.bags, d.bagsT, d.bagsBound = items, time(), bound
end

-- ---------------------------------------------------------------------------
-- Valuing
-- ---------------------------------------------------------------------------
-- What n of an item would bring at a market's price, after that AH's cut.
-- nil when it has no price there.
local function worth(id, n, which)
  if not id then return nil end
  local price = FI:ValuePrice(id, FI:Market(which))
  if not price or price <= 0 then return nil end
  return price * n * (1 - FI:CutRate(which))
end
P.Worth = worth

-- Every character we know anything about: gold, bags, bank or auctions
function P:Characters()
  local home = FI:Market("home")
  local seen, out = {}, {}
  local function add(who) if who and not seen[who] then seen[who] = true; out[#out + 1] = who end end
  add(me())
  for who in pairs(home.wealth or {}) do add(who) end
  for who in pairs(home.bank or {}) do add(who) end
  for who, d in pairs(home.auctions or {}) do
    if type(d) == "table" and (next(d.lists or {}) or next(d.incoming or {})) then add(who) end
  end
  -- and the gold list's characters on this realm and side, though not played since
  -- Net Worth began: their gold is all we know, but it's theirs
  local realm, faction = GetRealmName and GetRealmName(), UnitFactionGroup and UnitFactionGroup("player")
  for _, c in pairs(type(FI.db.gold) == "table" and FI.db.gold or {}) do
    if realm and type(c) == "table" and type(c.name) == "string" and c.name ~= "?" and c.realm == realm
      and c.faction == faction and type(c.money) == "number" then add(c.name) end
  end
  table.sort(out)
  return out
end

-- One character's worth. `which`: the market whose prices value bags, bank and mail
-- (nil: the market you're viewing). Auctions are always valued at their own
-- auction house's price, since that's where they'll sell.
-- Returns { who, gold, goldT, bags, bagsT, bank, bankT, ah, ahCount, ahAtBuyout,
--   mailGold, mailItems, mail, total, unpriced,
--   held = { [itemID] = {bags, bank, ah, mail, value} } }
-- (value: what those units are worth, counted as above, each auction at its own AH;
-- nil when none of them has a price)
-- `lean`: just the sums, no `held` table (the net worth log only needs the total, and
-- builds it after every loot: AuctionX 3.18.0)
function P:Character(who, which, lean)
  which = which or FI.market
  local home = FI:Market("home")
  local w = (home.wealth or {})[who] or {}
  local c = { who = who, gold = w.gold, goldT = w.goldT, bags = 0, bagsT = w.bagsT, bank = 0, ah = 0,
    ahCount = 0, ahAtBuyout = 0, mailGold = 0, mailItems = 0, unpriced = 0, held = {} }
  if c.gold == nil then
    -- never saved here (a character from before Net Worth): the gold list's amount
    local g = listed(who)
    if g then c.gold, c.goldT = g.money, g.t end
  end
  local function hold(id, where, n, v)
    if lean or not id then return end
    local h = c.held[id]
    if not h then h = { bags = 0, bank = 0, ah = 0, mail = 0 }; c.held[id] = h end
    h[where] = h[where] + n
    if v then h.value = (h.value or 0) + v end
  end

  for id, n in pairs(w.bags or {}) do
    local v = worth(id, n, which)
    if v then c.bags = c.bags + v else c.unpriced = c.unpriced + 1 end
    hold(id, "bags", n, v)
  end

  local b = (home.bank or {})[who]
  if b then
    c.bankT = b.t
    for id, n in pairs(b.items or {}) do
      local v = worth(id, n, which)
      if v then c.bank = c.bank + v else c.unpriced = c.unpriced + 1 end
      hold(id, "bank", n, v)
    end
  end

  -- auctions up, at the market price of the AH they're on (not your asking price).
  -- One with no market price there counts at its buyout, less the cut.
  local a = home.auctions and home.auctions[who]
  if type(a) == "table" then
    for _, list in pairs(a.lists or {}) do
      for _, e in ipairs(list) do
        if not e.sold then
          local m = e.m or "home"
          local q = e.q or 1
          local v = worth(e.id, q, m)
          if not v and (e.buy or 0) > 0 then
            v = e.buy * (1 - FI:CutRate(m))
            c.ahAtBuyout = c.ahAtBuyout + 1
          end
          if v then c.ah = c.ah + v else c.unpriced = c.unpriced + 1 end
          c.ahCount = c.ahCount + 1
          hold(e.id, "ah", q, v)
        end
      end
    end
    -- mail on the way: gold from sales, and items coming back from auctions that ran out
    for _, m in ipairs(a.incoming or {}) do
      if m.expired then
        local v = worth(m.id, m.q or 1, which)
        if v then c.mailItems = c.mailItems + v else c.unpriced = c.unpriced + 1 end
        hold(m.id, "mail", m.q or 1, v)
      else
        c.mailGold = c.mailGold + (m.net or 0)
      end
    end
  end
  c.mail = c.mailGold + c.mailItems
  c.total = (c.gold or 0) + c.bags + c.bank + c.ah + c.mail
  return c
end

-- Every character added up. Returns the total (same fields, summed) and the list of
-- characters, richest first.
function P:All(which, lean)
  local list = {}
  local t = { who = "All characters", gold = 0, bags = 0, bank = 0, ah = 0, ahCount = 0, ahAtBuyout = 0,
    mailGold = 0, mailItems = 0, mail = 0, total = 0, unpriced = 0, held = {}, noGold = 0 }
  for _, who in ipairs(self:Characters()) do
    local c = self:Character(who, which, lean)
    list[#list + 1] = c
    if c.gold then t.gold = t.gold + c.gold else t.noGold = t.noGold + 1 end
    for _, k in ipairs({ "bags", "bank", "ah", "ahCount", "ahAtBuyout", "mailGold", "mailItems", "mail", "total", "unpriced" }) do
      t[k] = t[k] + c[k]
    end
    for id, h in pairs(c.held) do
      local s = t.held[id]
      if not s then s = { bags = 0, bank = 0, ah = 0, mail = 0 }; t.held[id] = s end
      for k, n in pairs(h) do s[k] = (s[k] or 0) + n end
    end
  end
  table.sort(list, function(a, b) return a.total > b.total end)
  return t, list
end

-- ---------------------------------------------------------------------------
-- Unrealized gains, from the P&L ledger
-- ---------------------------------------------------------------------------
-- For the characters in `whos`: what's still held from purchases and crafts, worth
-- today against what it cost (each character's own ledger: an item bought on one
-- and mailed to another moves to the other's with its cost; one mailed before AuctionX
-- watched the mail wasn't moved). Also what you hold that the ledger
-- has no cost for (looted, farmed, or from before AuctionX): its "farmed" value.
-- held: itemID -> {bags, bank, ah, mail} for the same characters (from P:Character).
-- Returns { gain, cost, value, positions = { {name, who, units, cost, value, gain, unpriced,
--   unpricedCost, mats, product, held, crafted, opened} },
--   farmed, farmedUnits, unpriced, unpricedCost }
-- cost and gain are of what has a price; units with none (unpriced, which cost
-- unpricedCost) are apart: worth nothing, they read as a loss of all they cost.
function P:Gains(whos, held, which)
  which = which or FI.market
  local L = FI.Ledger
  local out = { gain = 0, cost = 0, value = 0, positions = {}, farmed = 0, farmedUnits = 0, unpriced = 0, unpricedCost = 0 }
  local openByName = {}
  local ledgers = FI:Market("home").ledger or {}
  for _, who in ipairs(whos) do
    -- (only characters with a ledger: asking for one would make an empty one)
    local ok, positions = false, nil
    if ledgers[who] then ok, positions = pcall(L.Positions, L, 0, who) end
    if ok and positions then
      for _, g in ipairs(positions) do
        if g.status == "open" and g.openUnits > 0 then
          out.cost = out.cost + (g.openCostPriced or g.openCost)
          out.unpricedCost = out.unpricedCost + (g.unpricedCost or 0)
          out.value = out.value + g.openValue
          out.gain = out.gain + (g.unrealized or 0)
          out.unpriced = out.unpriced + (g.unpriced or 0)
          out.positions[#out.positions + 1] = { name = g.name, who = who, units = g.openUnits,
            cost = g.openCost, value = g.openValue, gain = g.unrealized or 0, unpriced = g.unpriced or 0,
            unpricedCost = g.unpricedCost or 0,
            -- AuctionX: for the Gains page (UI/Gains.lua)
            mats = g.inList, product = g.outList, held = g.held, crafted = g.crafted, opened = g.opened }
          -- (the units of the positions listed: a craft that cost nothing, from your own
          -- materials taken as free, isn't one, and was counted nowhere)
          for name, n in pairs(g.held or {}) do openByName[name] = (openByName[name] or 0) + n end
        end
      end
    end
  end
  table.sort(out.positions, function(a, b) return math.abs(a.gain) > math.abs(b.gain) end)
  -- what you hold beyond the ledger's open units: no cost known. (Held things are
  -- known by item, the ledger's by name: gear with a random suffix, "X of the Owl",
  -- is item X. Its open units count as X's.)
  local openOf = {}
  for name, n in pairs(openByName) do
    openOf[name] = (openOf[name] or 0) + n
    local plain = name:match("^(.*) of .+$")
    while plain do
      if plain ~= name then openOf[plain] = (openOf[plain] or 0) + n end
      plain = plain:match("^(.*) of .+$")
    end
  end
  for id, h in pairs(held or {}) do
    local units = h.bags + h.bank + h.ah + h.mail
    local name = FI:ItemName(id)
    local covered = math.min(units, openOf[name] or 0)
    local free = units - covered
    if free > 0 then
      local v = worth(id, free, which)
      if v then
        out.farmed = out.farmed + v
        out.farmedUnits = out.farmedUnits + free
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Net worth over time: every character added up, at your faction's prices (so
-- looking at the neutral market doesn't make the line jump)
-- ---------------------------------------------------------------------------
local function log()
  local home = FI:Market("home")
  home.worthLog = home.worthLog or {}
  return home.worthLog
end
P.Log = log

-- After two weeks, keep the last point of each day
local function compact(h, now)
  local out, lastDay = {}, nil
  for i = 1, #h, 2 do
    local t = h[i]
    if now - t > LOG_FINE_DAYS * DAY then
      local day = math.floor(t / DAY)
      if day == lastDay then
        out[#out - 1], out[#out] = t, h[i + 1]
      else
        out[#out + 1], out[#out + 2] = t, h[i + 1]
        lastDay = day
      end
    else
      out[#out + 1], out[#out + 2] = t, h[i + 1]
      lastDay = nil
    end
  end
  return out
end

-- Each character's own line too, so picking one in Net Worth shows theirs, not the
-- account's (who -> the same flat list: time, value, ...)
local function logs()
  local home = FI:Market("home")
  home.worthLogBy = home.worthLogBy or {}
  return home.worthLogBy
end
P.Logs = logs

-- The newest point follows you (moved to now) until an hour has passed since the one
-- before it; then a new one starts. (Measured from the newest point itself, the hour
-- never passed while you played: a whole session left one point.)
local function addPoint(h, now, v)
  local n = #h
  if n >= 4 and now - h[n - 3] < LOG_EVERY then
    h[n - 1], h[n] = now, v
  else
    h[n + 1], h[n + 2] = now, v
  end
end

function P:Record()
  if not FI.db then return end
  local w = store()[me()]
  if not (w and w.gold) then return end -- not saved yet this session
  local all, list = self:All("home", true)
  local total = all.total
  if total <= 0 then return end
  local h, now = log(), time()
  addPoint(h, now, total)
  local by = logs()
  for _, c in ipairs(list) do
    if c.who and c.total then
      by[c.who] = by[c.who] or {}
      addPoint(by[c.who], now, c.total)
    end
  end
  local home = FI:Market("home")
  home.worthAdds = (home.worthAdds or 0) + 1
  if home.worthAdds >= 24 then
    home.worthLog = compact(h, now)
    for who, l in pairs(by) do by[who] = compact(l, now) end
    home.worthAdds = 0
  end
  FI:Fire("FI_WORTH_CHANGED")
end

-- The points from `since` on: { {t, v}, ... } oldest first
-- (who: one character's line; none: every character added up. Only one character:
-- theirs is the account's, saved since before each character had its own.)
local function lineOf(who)
  if not who then return log() end
  local own = logs()[who]
  if (not own or #own == 0) and #P:Characters() == 1 then return log() end
  return own or {}
end
function P:History(since, who)
  local h, out = lineOf(who), {}
  for i = 1, #h, 2 do
    if h[i] >= (since or 0) then out[#out + 1] = { h[i], h[i + 1] } end
  end
  return out
end

-- Net worth at about `t` (the last point at or before it), for "this week" changes
function P:WorthAt(t, who)
  local h, v = lineOf(who), nil
  for i = 1, #h, 2 do
    if h[i] <= t then v = h[i + 1] else break end
  end
  return v
end

-- ---------------------------------------------------------------------------
-- Keeping it current
-- ---------------------------------------------------------------------------
-- (a record values every character: every 5 seconds while you watch the window, once
-- a minute otherwise, so looting and vendoring don't redo it all the time)
-- Not in a fight: reading every bag and valuing every character can cost a frame.
-- What comes up in one waits for it to end (and logging out still saves it all).
local function inCombat() return InCombatLockdown and InCombatLockdown() end
local function recordNow()
  if inCombat() then P.recordAfterCombat = true; return end
  P:Record()
end
local function recordSoon()
  local open = FI.UI and FI.UI.frame and FI.UI.frame:IsShown()
  FI:Debounce("worthRecord", open and 5 or 60, recordNow)
end

FI:On("PLAYER_LOGIN", function()
  C_Timer.After(5, function()
    P:SaveGold()
    P:SaveBags()
    P:RepairGold()
    recordSoon()
  end)
end)
FI:On("PLAYER_MONEY", function()
  P:SaveGold(true)
  recordSoon()
end)
FI:On("BAG_UPDATE_DELAYED", function()
  FI:Debounce("worthBags", 2, function()
    if inCombat() then P.bagsAfterCombat = true; return end
    P:SaveBags()
    recordSoon()
  end)
end)
FI:On("PLAYER_REGEN_ENABLED", function()
  local bags, record = P.bagsAfterCombat, P.recordAfterCombat
  P.bagsAfterCombat, P.recordAfterCombat = nil, nil
  if bags then P:SaveBags() end
  if bags or record then recordSoon() end
end)
for _, e in ipairs({ "FI_BANK_CHANGED", "FI_AUCTIONS_CHANGED" }) do
  FI:On(e, recordSoon)
end
FI:On("PLAYER_LOGOUT", function()
  -- (not the gold: GetMoney reads 0 while logging out, which showed every alt as
  -- broke. PLAYER_MONEY has kept it current. AuctionX 3.19.0)
  P:SaveBags()
  P:Record()
end)
