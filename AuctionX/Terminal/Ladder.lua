-- Modified for AuctionX on 2026-12-02, 2026-12-07, 2026-12-18, 2026-12-22 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the price ladder. The Chart tab's Market Depth, made tradable
-- while the Auction House is open:
--   live listings: every price level of the item, with yours marked, refreshed as you go
--   click a level        -> buy everything listed up to that price
--   right-click a level  -> post yours 1c under it (at it, when the level is all yours)
-- Buying takes two clicks of your own. The first asks the game to price the purchase;
-- the game answers with its own quote (the listings may have moved since), and only a
-- second click, on that quote, buys. Nothing is bought without it.
-- Commodities (stackable goods: cloth, herbs, flasks...) are priced by the game's quote.
-- Other items (recipes, gear...) are listed one auction each: the first click searches
-- the item, and each Buy click on the result buys one listing, cheapest first.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Ladder
local L = {}
FI.Ladder = L

L.LIVE = 120          -- seconds live listings count as current
L.QUOTE_TIMEOUT = 20  -- a quote not confirmed by then is let go
L.AUTO_EVERY = 5      -- seconds between automatic loads of the Chart item's listings (chartLive)
L.RECORD_EVERY = 60   -- an automatic load goes into the item's history at most this often
L.MORE_PAGES = 20     -- "more results" requests per load, so every listing shows
L.MOVED = 1.02        -- a quote this much over what the ladder showed is flagged
L.ANSWER = 3          -- seconds a request may go unanswered before the next load sends a new search
L.SEARCH_WAIT = 10    -- seconds a non-commodity buy waits for its search results

L.live = {}           -- itemID -> { t = GetTime(), levels = { { price, qty, own }, ... }, listed }
L.order = nil         -- the purchase being priced or confirmed (see L:Buy)
L.asked = {}          -- itemID -> GetTime() its listings were last asked for
L.sent = {}           -- itemID -> GetTime() of a request the AH hasn't answered yet
L.current = nil       -- the item the AH's last commodity results were for (what a refresh refreshes)
L.auto = {}           -- itemID -> true while its last request was an automatic one
L.recorded = {}       -- itemID -> GetTime() live listings last went into its history
L.more = {}           -- itemID -> "more results" requests sent for its last load

local function CA() return _G.C_AuctionHouse end

-- Is the item a commodity (bought by quantity at the game's quote)? Recipes, gear and
-- other things that don't stack are sold one auction at a time, and the game never
-- quotes them (it answers COMMODITY_PRICE_UNAVAILABLE every time).
function L.IsCommodity(id)
  local ca, E = CA(), _G.Enum and _G.Enum.ItemCommodityStatus
  if ca and ca.GetItemCommodityStatus and E then
    local ok, st = pcall(ca.GetItemCommodityStatus, id)
    if ok and st == E.Commodity then return true end
    if ok and st == E.Item then return false end
  end
  -- not known yet: stackable items are commodities
  local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
  local stack = info and select(8, info(id))
  if stack then return stack > 1 end
  return true
end

-- Listings grouped into price levels, cheapest first. rows: the game's commodity
-- results ({ unitPrice, quantity, numOwnerItems }). own = how many at that price are yours.
function L.Group(rows)
  local by, levels, listed = {}, {}, 0
  for _, r in ipairs(rows) do
    local p, q = r.unitPrice, r.quantity or 0
    if p and p > 0 and q > 0 then
      local lv = by[p]
      if not lv then
        lv = { price = p, qty = 0, own = 0 }
        by[p] = lv
        levels[#levels + 1] = lv
      end
      lv.qty = lv.qty + q
      lv.own = lv.own + math.min(r.numOwnerItems or 0, q)
      listed = listed + q
    end
  end
  table.sort(levels, function(a, b) return a.price < b.price end)
  return levels, listed
end

-- What buying up to level i takes: how many (others' listings only: you can't buy
-- your own) and what they cost, cheapest first.
function L.UpTo(levels, i)
  local qty, cost = 0, 0
  for k = 1, math.min(i, #levels) do
    local lv = levels[k]
    local n = lv.qty - lv.own
    qty, cost = qty + n, cost + n * lv.price
  end
  return qty, cost
end

-- What buying n takes, cheapest first (others' listings only): how many there are
-- (at most n), what they cost, and the highest price paid.
function L.ForQty(levels, n)
  local qty, cost, top = 0, 0, nil
  for _, lv in ipairs(levels) do
    if qty >= n then break end
    local k = math.min(lv.qty - lv.own, n - qty)
    if k > 0 then qty, cost, top = qty + k, cost + k * lv.price, lv.price end
  end
  return qty, cost, top
end

-- AuctionX 3.20.30: a limit order buys only from levels at or under limit (nil: all)
function L.UnderLimit(levels, limit)
  if not limit then return levels end
  local out = {}
  for _, lv in ipairs(levels) do
    if lv.price <= limit then out[#out + 1] = lv end
  end
  return out
end

-- How many you can buy with gold, cheapest first (others' listings, at or under limit)
function L.MaxAffordable(levels, gold, limit)
  local qty, left = 0, gold or 0
  for _, lv in ipairs(L.UnderLimit(levels, limit)) do
    local avail = lv.qty - lv.own
    if avail > 0 and lv.price > 0 then
      local k = math.min(avail, math.floor(left / lv.price))
      qty, left = qty + k, left - k * lv.price
      if k < avail then break end
    end
  end
  return qty
end

-- The price to post at for level i: 1c under it, or at it when every listing there
-- is yours already (undercutting yourself only loses money).
function L.PostPrice(levels, i)
  local lv = levels[i]
  if not lv then return nil end
  if lv.own >= lv.qty then return lv.price end
  return math.max(1, lv.price - 1)
end

-- this item's live listings, if they're current
function L:Live(id, now)
  local lv = id and self.live[id]
  if not lv or not FI.ahOpen then return nil end
  if (now or GetTime()) - lv.t > self.LIVE then return nil end
  return lv
end

-- The ladder to show: live listings when there are current ones, otherwise the last
-- scan's depth (it.d: price, qty pairs; whose they are isn't known there).
-- Returns levels, how many are listed, and whether they're live.
function L:Levels(id, it)
  local live = self:Live(id)
  if live then return live.levels, live.listed, true end
  local d, levels = it and it.d, {}
  if d then
    for i = 1, #d - 1, 2 do levels[#levels + 1] = { price = d[i], qty = d[i + 1], own = 0 } end
  end
  -- (the depth is from your last full scan: a guildmate's newer price may have come since,
  -- and then the quantity listed now isn't the depth's; the 4th value says when it's from)
  local stale = it and it.dt and it.seen and it.dt < it.seen
  return levels, (not stale) and it and it.qty or nil, false, it and it.dt
end

-- read the game's current results for this item
function L:Read(id)
  local ca = CA()
  if not (ca and ca.GetNumCommoditySearchResults and ca.GetCommoditySearchResultInfo) then return nil end
  local ok, n = pcall(ca.GetNumCommoditySearchResults, id)
  if not ok or not n or n == 0 then return nil end
  local rows = {}
  for i = 1, n do
    local ok2, info = pcall(ca.GetCommoditySearchResultInfo, id, i)
    if ok2 and info and info.unitPrice then rows[#rows + 1] = info end
  end
  local levels, listed = L.Group(rows)
  return levels, listed, #rows
end

local function searchReady()
  local ca = CA()
  if ca and ca.IsThrottledMessageSystemReady then
    local ok, ready = pcall(ca.IsThrottledMessageSystemReady)
    return not ok or ready
  end
  return true
end

-- Send a new search for the item. A plain search matches one item key exactly, and the key
-- made from an item id has no random suffix: gear listed as "... of the Whale" isn't in it.
-- For gear that can have one, the by-item search (the game's own Sell tab uses it) lists
-- every suffix and item level; its key must have both cleared.
local function sendSearch(id, sorts, separateOwner)
  local ca = CA()
  local ok, key = pcall(ca.MakeItemKey, id)
  if not (ok and key) then return false end
  if ca.SendSellSearchQuery and FI.Suffix.CanHave(id) and not L.IsCommodity(id) then
    key.itemLevel, key.itemSuffix = 0, 0
    return (pcall(ca.SendSellSearchQuery, key, sorts, separateOwner))
  end
  return (pcall(ca.SendSearchQuery, key, sorts, separateOwner))
end

-- Ask the AH for this item's listings (they arrive as COMMODITY_SEARCH_RESULTS_UPDATED).
-- auto: only if they haven't been asked for in the last AUTO_EVERY seconds.
-- Returns true when a request is on its way, or false and "busy" while the AH throttles.
function L:Load(id, auto)
  local ca = CA()
  if not (id and FI.ahOpen and ca) then return false end
  local now = GetTime()
  if auto and self.asked[id] and now - self.asked[id] < self.AUTO_EVERY then return false end
  -- one already on its way: don't stack another on it
  if self.sent[id] and now - self.sent[id] < self.ANSWER then return true end
  if not searchReady() then return false, "busy" end
  local sent = false
  -- A refresh only refreshes the AH's current search. Once anything else searched since
  -- (a scan, the cart, another item) it does nothing and no answer comes, so then (or when
  -- the last request went unanswered) this sends a new search for the item instead.
  if self.current == id and not self.sent[id] and ca.RefreshCommoditySearchResults then
    sent = pcall(ca.RefreshCommoditySearchResults, id)
  end
  if not sent and ca.SendSearchQuery and ca.MakeItemKey then
    sent = sendSearch(id, {}, false)
  end
  if sent then
    self.asked[id], self.sent[id] = now, now
    self.auto[id], self.more[id] = auto and true or nil, 0
  end
  return sent
end

-- AuctionX 3.23.0: the Chart page keeps its item's listings live while it shows at the
-- AH (the user's choice, 2026-12-18; off with /axt chartlive off): one load every
-- AUTO_EVERY s at most, only when the AH isn't throttling, no full scan is running, no
-- purchase is being priced or confirmed and the last request was answered.
function L.AutoOn()
  return FI.ahOpen and not (FI.settings and FI.settings.chartLive == false) and true or false
end
function L:AutoLoad(id)
  if not (id and self.AutoOn()) or self.order then return false end
  local S = FI.Scanner
  if S and S.state and S.state ~= "idle" then return false end
  return self:Load(id, true)
end

-- Every listing, not just the first page: the AH sends results in pages, so while it
-- says it has more, ask for the next (part of the same load, MORE_PAGES at most).
local function askMore(id, key)
  local ca = CA()
  if not ca then return false end
  local hasFull = key and ca.HasFullItemSearchResults or not key and ca.HasFullCommoditySearchResults
  local more = key and ca.RequestMoreItemSearchResults or not key and ca.RequestMoreCommoditySearchResults
  if not (hasFull and more) then return false end
  local ok, full = pcall(hasFull, key or id)
  if not ok or full ~= false then return false end
  local n = L.more[id] or 0
  if n >= L.MORE_PAGES then return false end
  if pcall(more, key or id) then
    L.more[id] = n + 1
    return true
  end
  return false
end
L.AskMore = askMore

-- Should these live listings go into the item's history? A click's always do; an
-- automatic load's at most every RECORD_EVERY s, so a minute of live refreshes is one
-- point in the chart, not twelve.
local function shouldRecord(id)
  if not L.auto[id] then return true end
  local last = L.recorded[id]
  return not last or GetTime() - last >= L.RECORD_EVERY
end


-- AuctionX: a full set of live listings is a scan of that one item: it goes into the item's
-- history (price, listed, depth, est. sold), so the Chart's price, candles, stats and depth
-- show what is listed now, not the last full scan (listings that sold since stay gone).
-- Partial results (the AH sends more on request) and empty reads are left out.
function L.Record(id, levels, listed, rows, key)
  if not (levels and levels[1] and listed and listed > 0) then return false end
  local ca = CA()
  local hasFull = ca and (key and ca.HasFullItemSearchResults or not key and ca.HasFullCommoditySearchResults)
  if hasFull then
    local ok, full = pcall(hasFull, key or id)
    if ok and full == false then return false end
  end
  local H = FI.History
  local realm = FI.db and FI:Market(FI.ahMarket or "home")
  if not (H and realm) then return false end
  local now = time()
  local it = realm.items[id]
  local h = it and it.h
  if h and #h > 0 and h[#h - 3] and h[#h - 3] >= now then return false end -- history stays in time order
  local flat = {}
  for _, lv in ipairs(levels) do
    flat[#flat + 1], flat[#flat + 2] = lv.price, lv.qty
  end
  H.Record(realm, id, now, H.MarketPrice(flat, listed), flat[1], listed, rows or #levels, H.Depth(flat, 10), nil, true)
  H.cache = nil
  return true
end

FI:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, id)
  if not id then return end
  L.current, L.sent[id] = id, nil
  local levels, listed, rows = L:Read(id)
  local recorded = false
  if levels then
    L.live[id] = { t = GetTime(), levels = levels, listed = listed }
    -- (a partial page: ask for the rest; the full set is what's recorded)
    if not askMore(id) and shouldRecord(id) and L.Record(id, levels, listed, rows) then
      L.recorded[id], recorded = GetTime(), true
    end
  else
    L.live[id] = { t = GetTime(), levels = {}, listed = 0 }
  end
  FI:Fire("FI_LADDER", id, recorded)
end)

-- Non-commodity results (recipes, gear...): one row per auction. buyoutAmount is per
-- unit on this client (see Scan.lua). Returns levels, listed, rows and the auctions that
-- can be bought (not yours), cheapest first: { auctionID, unit, q, link }.
function L:ReadItems(key)
  local ca = CA()
  if not (ca and ca.GetNumItemSearchResults and ca.GetItemSearchResultInfo) then return nil end
  local ok, n = pcall(ca.GetNumItemSearchResults, key)
  if not ok or not n or n == 0 then return nil end
  local rows, auctions = {}, {}
  for i = 1, n do
    local ok2, r = pcall(ca.GetItemSearchResultInfo, key, i)
    if ok2 and r and (r.buyoutAmount or 0) > 0 then
      local q = math.max(1, r.quantity or 1)
      rows[#rows + 1] = { unitPrice = r.buyoutAmount, quantity = q, numOwnerItems = r.containsOwnerItem and q or 0 }
      if r.auctionID and not r.containsOwnerItem then
        auctions[#auctions + 1] = { auctionID = r.auctionID, unit = r.buyoutAmount, q = q, link = r.itemLink }
      end
    end
  end
  table.sort(auctions, function(a, b) return a.unit < b.unit end)
  local levels, listed = L.Group(rows)
  return levels, listed, #rows, auctions
end

local planItem
local function onItemResults(_, key)
  -- the AH's current search is no longer a commodity's
  L.current = nil
  local id = type(key) == "table" and key.itemID
  if not id then return end
  L.sent[id] = nil
  local levels, listed, rows, auctions = L:ReadItems(key)
  local recorded = false
  if levels then
    L.live[id] = { t = GetTime(), levels = levels, listed = listed, auctions = auctions }
    if not askMore(id, key) and shouldRecord(id) and L.Record(id, levels, listed, rows, key) then
      L.recorded[id], recorded = GetTime(), true
    end
  else
    L.live[id] = { t = GetTime(), levels = {}, listed = 0, auctions = {} }
  end
  local o = L.order
  if o and o.item and o.id == id and o.state == "pricing" then planItem(o, auctions or {}, key) end
  FI:Fire("FI_LADDER", id, recorded)
end
FI:On("ITEM_SEARCH_RESULTS_UPDATED", onItemResults)
FI:On("ITEM_SEARCH_RESULTS_ADDED", onItemResults)

-- ---------------------------------------------------------------------------
-- Buying: click a level (L:Buy), the game quotes, click Buy (L:Confirm)
-- ---------------------------------------------------------------------------
local function clear(why)
  L.order = nil
  FI:Fire("FI_LADDER", why)
end

function L:Cancel()
  local o = self.order
  if not o then return end
  local ca = CA()
  if not o.item and o.state ~= "buying" and ca and ca.CancelCommoditiesPurchase then pcall(ca.CancelCommoditiesPurchase) end
  clear("cancelled")
end

-- The ladder a purchase is planned on: live listings when current, else the last ones
-- seen this AH visit, else the last scan's depth. Returns levels and whether they're live.
function L:BuyLevels(id)
  local live = self:Live(id)
  if live then return live.levels, true end
  if self.live[id] then return self.live[id].levels, false end
  local levels = self:Levels(id, FI:Item(id))
  return levels, false
end

-- First click: ask the game to price n at the cheapest listings, or (no n) everything
-- up to ladder level i. Returns false and a reason it can't.
-- The ladder only plans the purchase: the game's quote is the price, and nothing is
-- bought until you click Buy on it. So an older ladder (live listings are current for
-- LIVE seconds) is still fine to start from, and a Buy needs no reload first.
function L:Buy(id, i, n, limit)
  local ca = CA()
  if not FI.ahOpen then return false, "Open the Auction House to buy from the ladder." end
  local commodity = L.IsCommodity(id)
  if commodity and not (ca and ca.StartCommoditiesPurchase and ca.ConfirmCommoditiesPurchase)
    or not commodity and not (ca and ca.PlaceBid and ca.SendSearchQuery and ca.MakeItemKey) then
    return false, "This client can't buy from an addon's list. Buy at the Auction House itself."
  end
  local levels, live = self:BuyLevels(id)
  local qty, cost, upTo
  if n then
    qty, cost, upTo = L.ForQty(L.UnderLimit(levels, limit), n)
    if limit and qty == 0 and live then
      return false, ("Nothing listed at or under %s right now."):format(FI.Money(limit))
    end
    if qty < n and limit and qty > 0 then
      -- a limit order buys what is listed at or under the limit (the quote checks it)
      n = qty
    elseif qty < n then
      if live then return false, ("Only %s listed by others right now."):format(FI.Number(qty)) end
      -- an older ladder: the game knows what's listed now, and its quote says
      qty, cost, upTo = n, nil, nil
    end
  else
    local lv = levels[i]
    if not lv then return false, nil end
    qty, cost = L.UpTo(levels, i)
    upTo = lv.price
    if qty <= 0 then return false, "Everything up to that price is yours." end
  end
  if cost and GetMoney and GetMoney() < cost then
    return false, ("That's %s for %s, more than you have (%s)."):format(FI.Money(cost), FI.Number(qty), FI.Money(GetMoney()))
  end
  if self.order then self:Cancel() end
  if not commodity then return self:BuyItem(id, n, n == nil and upTo or limit, qty, cost) end
  local ok = pcall(ca.StartCommoditiesPurchase, id, qty)
  if not ok then return false, "The game wouldn't price that purchase. Try again." end
  local o = { id = id, qty = qty, upTo = upTo, est = cost, limit = limit, t = GetTime(), state = "pricing" }
  self.order = o
  FI:Fire("FI_LADDER", "pricing")
  -- a quote that sits unconfirmed is let go, so a later click can't buy at it
  C_Timer.After(self.QUOTE_TIMEOUT, function()
    if self.order == o and o.state ~= "buying" then self:Cancel() end
  end)
  return true
end

-- A quote (or the next listing of an item) waiting on your click is let go after
-- QUOTE_TIMEOUT, so a later click can't buy at it.
local function expireReady(o)
  local at = GetTime()
  o.readyAt = at
  C_Timer.After(L.QUOTE_TIMEOUT, function()
    if L.order == o and o.state == "ready" and o.readyAt == at then L:Cancel() end
  end)
end

-- Non-commodities: search the item (one request, from your click); its results are
-- planned into listings to buy (planItem), and each Buy click buys one of them.
-- n: how many to buy, or upTo: everything up to that price. qty, cost: the ladder's plan.
function L:BuyItem(id, n, upTo, qty, cost)
  if not searchReady() then return false, "The Auction House is busy: click again in a moment." end
  local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
  local sorts = { { sortOrder = E and E.Price or 0, reverseSort = false } }
  if not sendSearch(id, sorts, true) then
    return false, "The Auction House wouldn't search that item. Try again."
  end
  local now = GetTime()
  self.asked[id], self.sent[id] = now, now
  local o = { id = id, item = true, want = n, upTo = upTo, qty = qty, est = cost, t = now, state = "pricing" }
  self.order = o
  FI:Fire("FI_LADDER", "pricing")
  C_Timer.After(self.SEARCH_WAIT, function()
    if self.order == o and o.state == "pricing" then
      FI:Print("No answer from the Auction House for %s. Try again.", FI:ItemLink(id) or FI:ItemName(id))
      clear("gone")
    end
  end)
  return true
end

-- what is left to buy of an item order: its quantity and quote
local function itemQuote(o)
  local qty, total = 0, 0
  for _, a in ipairs(o.list) do
    qty, total = qty + a.q, total + a.unit * a.q
  end
  o.qty = qty
  o.quote = { unit = o.list[1].unit, total = total }
end

-- an item's stack size (nil when the game hasn't loaded it)
local function stackSize(id)
  local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
  return info and select(8, info(id)) or nil
end
L.StackSize = stackSize

-- the listings an item order buys: cheapest first, others' only, up to its price or count.
-- AuctionX 3.20.2: the game groups same-priced listings of an item that doesn't stack (cards,
-- gear) into one result of quantity N. Such a row is N listings: one Buy click buys one
-- (`each`, at its unit price), so a row bigger than what is left to buy is fine. A real
-- stack (an item that stacks) is bought whole; when only stacks bigger than wanted are
-- left, the cheapest is offered whole and the quote says so (`whole`).
function planItem(o, auctions, key)
  local pick, qty, bigger = {}, 0, nil
  local singles = L.StackSize(o.id) == 1
  for _, a in ipairs(auctions) do
    if o.want and qty >= o.want then break end
    if o.upTo and a.unit > o.upTo then break end
    if singles and a.q > 1 then
      local k = o.want and math.min(a.q, o.want - qty) or a.q
      pick[#pick + 1] = { auctionID = a.auctionID, unit = a.unit, q = k, each = true, link = a.link }
      qty = qty + k
    elseif not o.want or qty + a.q <= o.want then
      pick[#pick + 1] = a
      qty = qty + a.q
    elseif not bigger then
      bigger = a
    end
  end
  if #pick == 0 and bigger then
    pick[1] = { auctionID = bigger.auctionID, unit = bigger.unit, q = bigger.q, whole = true, link = bigger.link }
  end
  if #pick == 0 then
    -- more results may still come (ITEM_SEARCH_RESULTS_ADDED); else they're gone
    local ca = CA()
    if key and ca and ca.HasFullItemSearchResults then
      local ok, full = pcall(ca.HasFullItemSearchResults, key)
      if ok and full == false then return end
    end
    FI:Print("%s: those listings are gone.", FI:ItemLink(o.id) or FI:ItemName(o.id))
    return clear("gone")
  end
  o.list = pick
  itemQuote(o)
  o.state = "ready"
  expireReady(o)
  FI:Fire("FI_LADDER", "quote")
end

-- Second click, on the game's quote: buy. Must come from your own click.
-- An item order buys its cheapest listing; the next waits for another click.
function L:Confirm()
  local o = self.order
  if not (o and o.state == "ready") then return false end
  local ca = CA()
  if o.item then
    local a = o.list[1]
    -- one listing out of a grouped row, or the whole auction
    local q = a.each and 1 or a.q
    local price = a.unit * q
    if GetMoney and GetMoney() < price then
      FI:Print("That's %s, more than you have (%s).", FI.Money(price), FI.Money(GetMoney()))
      clear("failed")
      return false
    end
    local ok = pcall(ca.PlaceBid, a.auctionID, price)
    if not ok then
      clear("failed")
      return false
    end
    o.state, o.buying, o.buyingQ = "buying", a.auctionID, q
    FI:Fire("FI_LADDER", "buying")
    return true
  end
  local ok = pcall(ca.ConfirmCommoditiesPurchase, o.id, o.qty)
  if not ok then
    clear("failed")
    return false
  end
  o.state = "buying"
  FI:Fire("FI_LADDER", "buying")
  return true
end

-- has the price moved up since the ladder showed it?
function L.Moved(o)
  return o and o.quote and o.est and o.est > 0 and o.quote.total > o.est * L.MOVED or false
end

FI:On("COMMODITY_PRICE_UPDATED", function(_, unit, total)
  local o = L.order
  if not o or o.item or o.state == "buying" or type(unit) ~= "number" then return end
  -- a limit order: the game's price each over the limit is refused, nothing is bought
  if o.limit and unit > o.limit then
    FI:Print("%s: the game quotes %s each, over your limit of %s. Nothing bought.", FI:ItemLink(o.id) or FI:ItemName(o.id),
      FI.Money(unit), FI.Money(o.limit))
    return L:Cancel()
  end
  o.quote = { unit = unit, total = type(total) == "number" and total or unit * o.qty }
  o.state = "ready"
  FI:Fire("FI_LADDER", "quote")
end)
FI:On("COMMODITY_PRICE_UNAVAILABLE", function()
  local o = L.order
  if not o or o.item or o.state == "buying" then return end
  FI:Print("%s: those listings are gone. The ladder is refreshing.", FI:ItemLink(o.id) or FI:ItemName(o.id))
  clear("gone")
  L:Load(o.id)
end)

local function done(event)
  local o = L.order
  if not o or o.item or o.state ~= "buying" then return end
  if event == "COMMODITY_PURCHASE_SUCCEEDED" then
    FI:Print("Bought %s x%s for %s.", FI:ItemLink(o.id) or FI:ItemName(o.id), FI.Number(o.qty),
      FI.Money(o.quote and o.quote.total or o.est))
  else
    FI:Print("Couldn't buy %s: the listings changed. The ladder is refreshing.", FI:ItemLink(o.id) or FI:ItemName(o.id))
  end
  clear(event == "COMMODITY_PURCHASE_SUCCEEDED" and "bought" or "failed")
  -- the list on screen is out of date now
  C_Timer.After(0.5, function() L:Load(o.id) end)
end
FI:On("COMMODITY_PURCHASE_SUCCEEDED", done)
FI:On("COMMODITY_PURCHASE_FAILED", done)

-- an item order's listing bought: the next one waits for another click
FI:On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
  local o = L.order
  if not (o and o.item and o.state == "buying" and o.buying == auctionID) then return end
  local a = o.list[1]
  local q = o.buyingQ or a.q
  FI:Print("Bought %s x%s for %s.", a.link or FI:ItemLink(o.id) or FI:ItemName(o.id), FI.Number(q), FI.Money(a.unit * q))
  o.buying, o.buyingQ = nil, nil
  if o.want then o.want = o.want - q end
  a.q = a.q - q
  if a.q <= 0 then table.remove(o.list, 1) end
  if a.q > 0 and (not o.want or o.want > 0) then
    -- more of a grouped row: its next listing has another id, so look them up again (the
    -- next Buy click waits on that, like the first)
    local id, want, upTo = o.id, o.want, o.upTo -- (with a count, upTo is its limit)
    clear("bought")
    local ok, why = L:BuyItem(id, want, upTo)
    if not ok then FI:Print("%s Click Buy again for the rest.", why or "The Auction House is busy.") end
    return
  end
  if #o.list > 0 and (not o.want or o.want > 0) then
    itemQuote(o)
    o.est = nil -- the quote is the search's, nothing to compare it with
    o.state = "ready"
    expireReady(o)
    FI:Fire("FI_LADDER", "quote")
    return
  end
  clear("bought")
  C_Timer.After(0.5, function() L:Load(o.id) end)
end)
FI:On("AUCTION_HOUSE_SHOW_ERROR", function()
  local o = L.order
  if not (o and o.item and o.state == "buying") then return end
  FI:Print("Couldn't buy %s: the listings changed. The ladder is refreshing.", FI:ItemLink(o.id) or FI:ItemName(o.id))
  clear("failed")
  C_Timer.After(0.5, function() L:Load(o.id) end)
end)

FI:On("FI_AH_CLOSED", function()
  L.order = nil
  L.current = nil
  wipe(L.live)
  wipe(L.asked)
  wipe(L.sent)
  wipe(L.auto)
  wipe(L.recorded)
  wipe(L.more)
  FI:Fire("FI_LADDER", "closed")
end)

-- ---------------------------------------------------------------------------
-- Posting: right-click a level
-- ---------------------------------------------------------------------------
-- Posts your stack of the item just under level i, with its sell preset's stack size
-- and duration if it has one (all of it, medium, otherwise). A price far under the
-- market price needs a second right-click, like /axt sell.
function L:Post(id, i)
  if not FI.ahOpen then return FI:Print("Open the Auction House to post from the ladder.") end
  local levels = self:Levels(id, FI:Item(id))
  local price = L.PostPrice(levels, i)
  if not price then return end
  local preset = FI.Sell:Presets()[id]
  local n = FI.Sell:PostNow(id, price, preset and preset.qty, preset and preset.dur or 2, true)
  if n then C_Timer.After(1, function() L:Load(id) end) end
end

-- /axt ladder debug: what the ladder can do on this client
function L:Debug()
  local ca = CA() or {}
  local function has(name) return ca[name] and "yes" or "no" end
  FI:Print("Ladder: AH %s; live results %s; buy %s/%s; refresh %s; search %s.", FI.ahOpen and "open" or "closed",
    has("GetCommoditySearchResultInfo"), has("StartCommoditiesPurchase"), has("ConfirmCommoditiesPurchase"),
    has("RefreshCommoditySearchResults"), has("SendSearchQuery"))
  local o = self.order
  if o then
    FI:Print("Order: %s x%s up to %s, %s%s.", FI:ItemName(o.id) or o.id, o.qty, FI.Money(o.upTo), o.state,
      o.quote and (", quoted " .. FI.Money(o.quote.total)) or "")
  end
end
