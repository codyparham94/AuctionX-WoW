-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the price ladder. The Chart tab's Market Depth, made tradable
-- while the Auction House is open:
--   live listings: every price level of the item, with yours marked, refreshed as you go
--   click a level        -> buy everything listed up to that price
--   right-click a level  -> post yours 1c under it (at it, when the level is all yours)
-- Buying takes two clicks of your own. The first asks the game to price the purchase;
-- the game answers with its own quote (the listings may have moved since), and only a
-- second click, on that quote, buys. Nothing is bought without it.
-- Commodities only (stackable goods: cloth, herbs, flasks...). Gear is listed one
-- auction at a time and bought at the AH itself.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Ladder
local L = {}
FI.Ladder = L

L.LIVE = 120          -- seconds live listings count as current
L.QUOTE_TIMEOUT = 20  -- a quote not confirmed by then is let go
L.AUTO_EVERY = 30     -- seconds between automatic loads of one item's listings
L.MOVED = 1.02        -- a quote this much over what the ladder showed is flagged
L.ANSWER = 3          -- seconds a request may go unanswered before the next load sends a new search

L.live = {}           -- itemID -> { t = GetTime(), levels = { { price, qty, own }, ... }, listed }
L.order = nil         -- the purchase being priced or confirmed (see L:Buy)
L.asked = {}          -- itemID -> GetTime() its listings were last asked for
L.sent = {}           -- itemID -> GetTime() of a request the AH hasn't answered yet
L.current = nil       -- the item the AH's last commodity results were for (what a refresh refreshes)

local function CA() return _G.C_AuctionHouse end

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
    local ok, key = pcall(ca.MakeItemKey, id)
    sent = ok and key ~= nil and pcall(ca.SendSearchQuery, key, {}, false) or false
  end
  if sent then self.asked[id], self.sent[id] = now, now end
  return sent
end

-- another search's results: the AH's current search is no longer a commodity's
FI:On("ITEM_SEARCH_RESULTS_UPDATED", function() L.current = nil end)

-- AuctionX: a full set of live listings is a scan of that one item: it goes into the item's
-- history (price, listed, depth, est. sold), so the Chart's price, candles, stats and depth
-- show what is listed now, not the last full scan (listings that sold since stay gone).
-- Partial results (the AH sends more on request) and empty reads are left out.
function L.Record(id, levels, listed, rows)
  if not (levels and levels[1] and listed and listed > 0) then return false end
  local ca = CA()
  if ca and ca.HasFullCommoditySearchResults then
    local ok, full = pcall(ca.HasFullCommoditySearchResults, id)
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
  if levels then
    L.live[id] = { t = GetTime(), levels = levels, listed = listed }
    L.Record(id, levels, listed, rows)
  else
    L.live[id] = { t = GetTime(), levels = {}, listed = 0 }
  end
  FI:Fire("FI_LADDER", id)
end)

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
  if o.state ~= "buying" and ca and ca.CancelCommoditiesPurchase then pcall(ca.CancelCommoditiesPurchase) end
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
function L:Buy(id, i, n)
  local ca = CA()
  if not FI.ahOpen then return false, "Open the Auction House to buy from the ladder." end
  if not (ca and ca.StartCommoditiesPurchase and ca.ConfirmCommoditiesPurchase) then
    return false, "This client can't buy from an addon's list. Buy at the Auction House itself."
  end
  local levels, live = self:BuyLevels(id)
  local qty, cost, upTo
  if n then
    qty, cost, upTo = L.ForQty(levels, n)
    if qty < n then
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
  local ok = pcall(ca.StartCommoditiesPurchase, id, qty)
  if not ok then return false, "The game wouldn't price that purchase. Try again." end
  local o = { id = id, qty = qty, upTo = upTo, est = cost, t = GetTime(), state = "pricing" }
  self.order = o
  FI:Fire("FI_LADDER", "pricing")
  -- a quote that sits unconfirmed is let go, so a later click can't buy at it
  C_Timer.After(self.QUOTE_TIMEOUT, function()
    if self.order == o and o.state ~= "buying" then self:Cancel() end
  end)
  return true
end

-- Second click, on the game's quote: buy. Must come from your own click.
function L:Confirm()
  local o = self.order
  if not (o and o.state == "ready") then return false end
  local ca = CA()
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
  if not o or o.state == "buying" or type(unit) ~= "number" then return end
  o.quote = { unit = unit, total = type(total) == "number" and total or unit * o.qty }
  o.state = "ready"
  FI:Fire("FI_LADDER", "quote")
end)
FI:On("COMMODITY_PRICE_UNAVAILABLE", function()
  local o = L.order
  if not o or o.state == "buying" then return end
  FI:Print("%s: those listings are gone. The ladder is refreshing.", FI:ItemLink(o.id) or FI:ItemName(o.id))
  clear("gone")
  L:Load(o.id)
end)

local function done(event)
  local o = L.order
  if not o or o.state ~= "buying" then return end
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

FI:On("FI_AH_CLOSED", function()
  L.order = nil
  L.current = nil
  wipe(L.live)
  wipe(L.asked)
  wipe(L.sent)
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
