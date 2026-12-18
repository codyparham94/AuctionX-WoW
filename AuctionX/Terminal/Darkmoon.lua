-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Darkmoon Faire (Opportunities). Two ways to make or use gold:
--   Card decks: the eight cards of a deck (Ace to Eight, all tradeable) combine into the
--   deck, which sells on the AH or turns in at the Faire for a Darkmoon Card trinket (bind
--   on pickup). What the cards cost against what the deck sells for is the profit.
--   Ticket turn-ins: what each Faire quest takes, and how many prize tickets it gives,
--   with what the items cost on the AH, so the cheapest tickets show first.
--   Ticket prizes: what Gelvas Grimegate gives for tickets, and the cheapest set of
--   turn-ins that earns them (or the prize's own AH price, when that's less).
-- Item and quest data from Wowhead Classic (1.15 era).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Darkmoon
local DM = {}
FI.Darkmoon = DM

DM.TICKET = 19182 -- Darkmoon Faire Prize Ticket

-- each deck: its item, its eight cards (Ace .. Eight), and the trinket it turns in for
DM.DECKS = {
  { id = 19228, name = "Beasts Deck", quest = 7907,
    cards = { 19227, 19230, 19231, 19232, 19233, 19234, 19235, 19236 },
    trinket = 19288, trinketName = "Darkmoon Card: Blue Dragon" },
  { id = 19277, name = "Portals Deck", quest = 7927,
    cards = { 19276, 19278, 19279, 19280, 19281, 19282, 19283, 19284 },
    trinket = 19290, trinketName = "Darkmoon Card: Twisting Nether" },
  { id = 19267, name = "Elementals Deck", quest = 7929,
    cards = { 19268, 19269, 19270, 19271, 19272, 19273, 19274, 19275 },
    trinket = 19289, trinketName = "Darkmoon Card: Maelstrom" },
  { id = 19257, name = "Warlords Deck", quest = 7928,
    cards = { 19258, 19259, 19260, 19261, 19262, 19263, 19264, 19265 },
    trinket = 19287, trinketName = "Darkmoon Card: Heroism" },
}
DM.CARD_RANKS = { "Ace", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight" }

-- each turn-in: the item, how many, the tickets it gives, the level it needs, the
-- quest, what kind of work it is; repeatable: it can be turned in again and again
DM.TURNINS = {
  { id = 5134,  name = "Small Furry Paw",        qty = 5,  tickets = 1,  level = 1,  quest = "Small Furry Paws",       kind = "Hunting" },
  { id = 11407, name = "Torn Bear Pelt",         qty = 5,  tickets = 4,  level = 10, quest = "Torn Bear Pelts",        kind = "Hunting" },
  { id = 4582,  name = "Soft Bushy Tail",        qty = 5,  tickets = 8,  level = 20, quest = "Soft Bushy Tails",       kind = "Hunting" },
  { id = 5117,  name = "Vibrant Plume",          qty = 5,  tickets = 12, level = 30, quest = "Vibrant Plumes",         kind = "Hunting" },
  { id = 11404, name = "Evil Bat Eye",           qty = 10, tickets = 20, level = 40, quest = "Evil Bat Eyes",          kind = "Hunting", repeatable = true },
  { id = 19933, name = "Glowing Scorpid Blood",  qty = 10, tickets = 20, level = 40, quest = "Glowing Scorpid Blood",  kind = "Hunting", repeatable = true },
  { id = 2309,  name = "Embossed Leather Boots", qty = 3,  tickets = 1,  level = 1,  quest = "Carnival Boots",         kind = "Leatherworking" },
  { id = 2314,  name = "Toughened Leather Armor", qty = 3, tickets = 4,  level = 10, quest = "Carnival Jerkins",       kind = "Leatherworking" },
  { id = 5739,  name = "Barbaric Harness",       qty = 3,  tickets = 8,  level = 20, quest = "The World's Largest Gnome!", kind = "Leatherworking" },
  { id = 8185,  name = "Turtle Scale Leggings",  qty = 1,  tickets = 12, level = 30, quest = "Crocolisk Boy and the Bearded Murloc", kind = "Leatherworking" },
  { id = 15564, name = "Rugged Armor Kit",       qty = 8,  tickets = 20, level = 40, quest = "Armor Kits",             kind = "Leatherworking", repeatable = true },
  { id = 3240,  name = "Coarse Weightstone",     qty = 10, tickets = 1,  level = 1,  quest = "Coarse Weightstone",     kind = "Blacksmithing" },
  { id = 3486,  name = "Heavy Grinding Stone",   qty = 7,  tickets = 4,  level = 10, quest = "Heavy Grinding Stone",   kind = "Blacksmithing" },
  { id = 3835,  name = "Green Iron Bracers",     qty = 3,  tickets = 8,  level = 20, quest = "Green Iron Bracers",     kind = "Blacksmithing" },
  { id = 7945,  name = "Big Black Mace",         qty = 1,  tickets = 12, level = 30, quest = "Big Black Mace",         kind = "Blacksmithing" },
  { id = 12644, name = "Dense Grinding Stone",   qty = 8,  tickets = 20, level = 40, quest = "Rituals of Strength",    kind = "Blacksmithing", repeatable = true },
  { id = 4363,  name = "Copper Modulator",       qty = 5,  tickets = 1,  level = 1,  quest = "Copper Modulator",       kind = "Engineering" },
  { id = 4375,  name = "Whirring Bronze Gizmo",  qty = 7,  tickets = 4,  level = 10, quest = "Whirring Bronze Gizmo",  kind = "Engineering" },
  { id = 9313,  name = "Green Firework",         qty = 36, tickets = 8,  level = 20, quest = "Green Fireworks",        kind = "Engineering" },
  { id = 11590, name = "Mechanical Repair Kit",  qty = 6,  tickets = 12, level = 30, quest = "Mechanical Repair Kits", kind = "Engineering" },
  { id = 15994, name = "Thorium Widget",         qty = 6,  tickets = 20, level = 40, quest = "Thorium Widget",         kind = "Engineering", repeatable = true },
}

-- An AH price is only used while it's recent: the last price of a card nobody has
-- listed for weeks isn't what it costs today (FI:Price keeps it however old).
DM.MAX_PRICE_AGE = 7 * 86400 -- (as Crafting's)

-- An item's AH price, when it can be used: price, when it's from. With none listed in
-- the latest scan (toBuy: there's nothing to buy) or a price older than MAX_PRICE_AGE,
-- the price is nil and the last one comes back as `last`, with why ("unlisted", "old").
-- Only Auctionator's price (no scan of yours ever saw it), and a full scan of yours since
-- didn't see it either: none listed now. (The scan has nothing to mark gone: it never
-- had a count.)
local function importGone(it)
  local realm = FI.Realm and FI:Realm()
  return it.qty == nil and not it.seen and not it.packT and it.imported ~= nil
    and realm ~= nil and (realm.lastFull or 0) > it.imported
end
local function price(id, toBuy)
  local p = FI:Price(id)
  if not p or p <= 0 then return nil end
  local it = FI.Item and FI:Item(id)
  if not it then return p end
  local t = math.max(it.seen or 0, it.imported or 0)
  if toBuy and (((it.qty or 1) == 0 and (it.packT or not (it.imported and it.imported > FI.History.StockTime(it))))
      or importGone(it)) then
    return nil, t, p, "unlisted"
  end
  if t > 0 and time() - t > DM.MAX_PRICE_AGE then return nil, t, p, "old" end
  return p, t
end

-- What buying `qty` of an item costs on the AH now (p, t: its price and when it's from,
-- as price() gives them). Its price is the cheapest 15%'s average, and a bundle can take
-- far more than that: 2 listed at 10s and 50 at 50s made 45 cost 4g 50s, when buying
-- them costs 21g 70s. So the listings of the scan the price is from are walked, cheapest
-- first (as Crafting's reagents are), while they're under 6 hours old; never under the
-- price times qty. Returns the cost and short: true when fewer than qty are listed.
local LISTINGS_FRESH = 6 * 3600
local function bundleCost(it, p, t, qty)
  local cost = p * qty
  if not it then return cost end
  local listed = it.qty
  local short = listed ~= nil and listed < qty or nil
  local d = it.d
  if d and #d >= 2 and it.dt and it.dt == t and time() - it.dt < LISTINGS_FRESH and (listed or 0) > 0 then
    local got, sum, last = 0, 0, nil
    for i = 1, #d, 2 do
      local take = math.min(d[i + 1], qty - got)
      sum, got, last = sum + take * d[i], got + take, d[i]
      if got >= qty then break end
    end
    -- past the levels kept: no cheaper than the last one or the price
    if got < qty then sum = sum + (qty - got) * math.max(last or p, p) end
    if sum > cost then cost = sum end
  end
  return cost, short
end

---The decks as rows: { deck, name, cards = { { id, rank, price, t, last, why } }, cost (the
---cards with a price), missing (cards with none), sell (the deck's price), after (less the
---AH cut), profit, margin (% of cost) }. Profit is nil while any card or the deck has no
---price. A card none are listed of, or priced over a week ago, has none (last: its old one).
function DM:Decks()
  local cut = FI:CutRate()
  local rows = {}
  for _, d in ipairs(self.DECKS) do
    local x = { deck = d, id = d.id, name = FI:ItemName(d.id) or d.name, cards = {}, cost = 0, missing = 0 }
    for i, cid in ipairs(d.cards) do
      local p, t, last, why = price(cid, true)
      x.cards[i] = { id = cid, rank = self.CARD_RANKS[i], price = p, t = t, last = last, why = why }
      if p then x.cost = x.cost + p else x.missing = x.missing + 1 end
    end
    x.sell, x.sellT, x.sellLast, x.sellWhy = price(d.id)
    -- never over what a deck usually goes for (FI:ValuePrice, as Net Worth and the
    -- tooltip use): one deck listed at ten times that isn't what yours would sell for
    local usual = x.sell and FI.ValuePrice and FI:ValuePrice(d.id)
    if usual and usual > 0 and usual < x.sell then x.sellListed, x.sell, x.sellCapped = x.sell, usual, true end
    x.after = x.sell and math.floor(x.sell * (1 - cut) + 0.5)
    if x.after and x.missing == 0 then
      x.profit = x.after - x.cost
      x.margin = x.cost > 0 and x.profit / x.cost * 100 or nil
    end
    rows[#rows + 1] = x
  end
  return rows
end

---The ticket turn-ins as rows: the turn-in's fields plus cost (all it takes, at AH
---prices) and perTicket. Both nil when the item has no price, none are listed, or its
---price is over a week old (last, t, why: as for a card). short: fewer are listed than
---it takes.
function DM:TurnIns()
  local rows = {}
  for _, t in ipairs(self.TURNINS) do
    local p, pt, last, why = price(t.id, true)
    local x = setmetatable({ name = FI:ItemName(t.id) or t.name, price = p, t = pt, last = last, why = why }, { __index = t })
    if p then
      x.cost, x.short = bundleCost(FI.Item and FI:Item(t.id), p, pt, t.qty)
      x.perTicket = x.cost / t.tickets
    end
    rows[#rows + 1] = x
  end
  return rows
end

-- ---------------------------------------------------------------------------
-- Prizes: what Gelvas Grimegate gives for prize tickets (WoW Forever, Wowhead NPC 14828:
-- his "N Tickets - ..." quests, and the Steam Tonk schematic he sells for tickets)
-- ---------------------------------------------------------------------------
DM.PRIZES = {
  { id = 19295, name = "Darkmoon Flower",                  tickets = 5,    level = 6 },
  { id = 19298, name = "Minor Darkmoon Prize",             tickets = 5,    level = 15 },
  { id = 19292, name = "Last Month's Mutton",              tickets = 10,   level = 25 },
  { id = 19297, name = "Lesser Darkmoon Prize",            tickets = 12,   level = 30 },
  { id = 19296, name = "Greater Darkmoon Prize",           tickets = 40,   level = 45 },
  { id = 22729, name = "Schematic: Steam Tonk Controller", tickets = 40,   level = 10 },
  { id = 19291, name = "Darkmoon Storage Box",             tickets = 50,   level = 6 },
  { id = 19293, name = "Last Year's Mutton",               tickets = 50,   level = 45 },
  { id = 19426, name = "Orb of the Darkmoon",              tickets = 1200, level = 55 },
  { id = 19491, name = "Amulet of the Darkmoon",           tickets = 1200, level = 55 },
}

---The cheapest way to earn at least n tickets from the priced turn-ins (DM:TurnIns()
---rows): the repeatable ones as often as it takes, the others once (once a Faire visit).
---Returns cost, plan ({ { turnin row, times } }, most tickets first), tickets earned;
---nil when no turn-in has a price. Exact (a small knapsack), not tickets x the best rate:
---turn-ins come in fixed lots, so a few tickets can be cheaper from a pricier small lot.
function DM:CheapestTickets(n, turnins)
  turnins = turnins or self:TurnIns()
  local INF = math.huge
  local cost, plan = { [0] = 0 }, { [0] = false }
  for t = 1, n do cost[t] = INF end
  for _, x in ipairs(turnins) do
    if x.cost and x.tickets > 0 then
      if x.repeatable then
        for t = 0, n - 1 do
          if cost[t] < INF then
            local nt = math.min(n, t + x.tickets)
            if cost[t] + x.cost < cost[nt] then cost[nt], plan[nt] = cost[t] + x.cost, { x = x, prev = plan[t] } end
          end
        end
      else
        local c2, p2 = {}, {}
        for t = 0, n do c2[t], p2[t] = cost[t], plan[t] end
        for t = 0, n - 1 do
          if cost[t] < INF then
            local nt = math.min(n, t + x.tickets)
            if cost[t] + x.cost < c2[nt] then c2[nt], p2[nt] = cost[t] + x.cost, { x = x, prev = plan[t] } end
          end
        end
        cost, plan = c2, p2
      end
    end
  end
  if n <= 0 then return 0, {}, 0 end
  if cost[n] == INF then return nil end
  local times, order, earned = {}, {}, 0
  local node = plan[n]
  while node do
    if not times[node.x] then times[node.x] = 0; order[#order + 1] = node.x end
    times[node.x] = times[node.x] + 1
    earned = earned + node.x.tickets
    node = node.prev
  end
  local out = {}
  for _, x in ipairs(order) do out[#out + 1] = { turnin = x, times = times[x] } end
  table.sort(out, function(a, b) return a.turnin.tickets * a.times > b.turnin.tickets * b.times end)
  return cost[n], out, earned
end

---The prizes as rows: the prize's fields plus viaTickets (the cheapest turn-ins for its
---tickets), plan and earned (what those turn-ins are, the tickets they give), ah (its own
---AH price, if listed), cost (the cheaper of the two) and how ("tickets" or "ah").
function DM:Prizes()
  local turnins = self:TurnIns()
  local memo, rows = {}, {}
  for _, p in ipairs(self.PRIZES) do
    local m = memo[p.tickets]
    if not m then
      local c, plan, earned = self:CheapestTickets(p.tickets, turnins)
      m = { c = c, plan = plan, earned = earned }
      memo[p.tickets] = m
    end
    local ah, ahT, ahLast, ahWhy = price(p.id, true)
    local name, pending = FI:ItemName(p.id)
    local x = { id = p.id, name = (not pending and name) or p.name, tickets = p.tickets, level = p.level,
      viaTickets = m.c and math.floor(m.c + 0.5), plan = m.plan, earned = m.earned,
      ah = ah, ahT = ahT, ahLast = ahLast, ahWhy = ahWhy }
    if x.ah and (not x.viaTickets or x.ah < x.viaTickets) then x.cost, x.how = x.ah, "ah"
    elseif x.viaTickets then x.cost, x.how = x.viaTickets, "tickets" end
    rows[#rows + 1] = x
  end
  return rows
end
