-- AuctionX Cart: items ticked on any list, bought at or below their market
-- price (the usual price: our own history, else TSM) until each quantity is filled.
-- Ban safety: the client only lets a buy happen inside a click, so nothing
-- here runs on its own. Every click of "Buy next" does exactly one step:
-- search one item, start one purchase, or confirm it. No loops, no timers
-- that send anything to the server.
local _, AX = ...
local U = AX.UI
local K = AX.PanelKit
local M, N, ROW = K.M, K.N, K.ROW

local SEARCH_GAP = 1 -- seconds between two cart searches (or direct price asks), at least
local WAIT_MAX = 15 -- a step with no answer after this long is dropped
local WAIT_SEARCH = 8 -- a search with no results after this long counts as nothing listed
local WAIT_PRICE = 4 -- Buy all: an automatic purchase start with no price after this long falls back to a press
local MAX_FAILS = 3 -- Buy all stops after this many failed purchases in a row
-- Over market: an item whose cheapest listing is over the max is still bought, at up to
-- OVER_CAP x that listing (cheapest first), and the step says how far over it is: the
-- press that buys it is the go-ahead. A direct price ask (no search) over OVER_DIRECT x
-- market is dropped as a mistake.
local OVER_CAP, OVER_DIRECT = 1.5, 3

---------------------------------------------------------------------------
-- Cart data: per auction house, { [itemId] = { q = wanted, got = bought } }
---------------------------------------------------------------------------
function AX.CartItems()
  local h = AX.House()
  h.cart = h.cart or {}
  return h.cart
end

function AX.CartAdd(id, q)
  q = math.floor(q or 1)
  if not id or q <= 0 then
    return
  end
  local cart = AX.CartItems()
  local c = cart[id] or { q = 0, got = 0 }
  cart[id] = c
  c.q = c.q + q
end

-- Highest unit price the cart pays: the usual price (our own history first, then TSM).
function AX.CartMax(id)
  return AX.Usual(id)
end

---------------------------------------------------------------------------
-- Ticks on the lists (not saved): key -> { id, q }
---------------------------------------------------------------------------
local picks = {}
function AX.SetPick(key, id, q, on)
  if not key or not id then
    return
  end
  picks[key] = on and { id = id, q = q or 1 } or nil
end

-- Is the row ticked? Keeps the tick's quantity in step with the row's.
function AX.IsPicked(key, id, q)
  local p = key and picks[key]
  if p and id and q then
    p.id, p.q = id, q
  end
  return p ~= nil
end

function AX.PickCount()
  local n = 0
  for _ in pairs(picks) do
    n = n + 1
  end
  return n
end

function AX.AddPicksToCart()
  local sum, n = {}, 0
  for _, p in pairs(picks) do
    sum[p.id] = (sum[p.id] or 0) + p.q
  end
  for id, q in pairs(sum) do
    AX.CartAdd(id, q)
    n = n + 1
  end
  wipe(picks)
  if n == 0 then
    return AX.Print("tick the box on the left of an item or material first.")
  end
  AX.Print(("%d item%s added to the cart."):format(n, n == 1 and "" or "s"))
  AX.RefreshCrafts()
end

-- Materials the tracked crafts are short of (the old Shopping list) into the cart.
function AX.CartAddTracked()
  local rows, crafts = AX.ShoppingList()
  local cart, n = AX.CartItems(), 0
  for _, r in ipairs(rows) do
    if r.short > 0 and not AX.VendorPrice(r.id) then
      local c = cart[r.id] or { q = 0, got = 0 }
      cart[r.id] = c
      local want = c.got + r.short
      if c.q < want then
        c.q, n = want, n + 1
      end
    end
  end
  AX.Print(
    crafts == 0 and "no tracked crafts: tick Track on the Crafts tab first."
      or ("%d material%s of the tracked crafts added to the cart."):format(n, n == 1 and "" or "s")
  )
  AX.RefreshCrafts()
end

---------------------------------------------------------------------------
-- Buying, one click = one step.
-- buy.phase: nil (idle), "search" (waiting for results), "ready" (results
-- in, buy planned), "price" (purchase started, waiting for the server's
-- price), "confirm" (price ok, next click confirms), "buying" (waiting for
-- the purchase to complete).
---------------------------------------------------------------------------
local buy = { skip = {} }
AX.cartBuy = buy

local function AHOpen()
  return AuctionHouseFrame and AuctionHouseFrame:IsShown()
end

local function Left(id)
  local c = AX.CartItems()[id]
  return c and math.max(0, c.q - c.got) or 0
end

local function Say(text)
  buy.msg = text
  AX.RefreshCrafts()
end

local function Reset(msg)
  buy.phase, buy.id, buy.plan, buy.at = nil, nil, nil, nil
  Say(msg)
end

-- Next cart item that still needs buying and was not skipped this round.
local function NextItem()
  local list = {}
  for id, c in pairs(AX.CartItems()) do
    if c.q > c.got and not buy.skip[id] then
      list[#list + 1] = id
    end
  end
  table.sort(list)
  return list[1]
end

local function Got(id, n)
  local c = AX.CartItems()[id]
  if c then
    c.got = c.got + n
  end
  AX.Print(("bought %d x %s."):format(n, AX.ItemName(id)))
end

-- Commodities: the cheapest units at or below the max, up to what is left and
-- what the gold covers. Returns units, their total, or nil + why not.
function AX.CartPlanCommodity(id, max, left, money)
  local n, total, lowest = 0, 0, nil
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(id) or 0 do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
    if r and r.unitPrice then
      local avail = (r.quantity or 0) - (r.numOwnerItems or 0)
      if avail > 0 then
        lowest = lowest or r.unitPrice
        if r.unitPrice > max or n >= left then
          break
        end
        local take = math.min(avail, left - n, math.floor((money - total) / r.unitPrice))
        if take <= 0 then
          break
        end
        n, total = n + take, total + take * r.unitPrice
      end
    end
  end
  if n == 0 then
    if lowest and lowest <= max then
      return nil, "not enough gold"
    end
    return nil, lowest and ("lowest is " .. AX.Money(lowest) .. ", over market") or "none listed", lowest
  end
  return n, total
end

-- Other items (stacks): the cheapest stack at or below the max per unit that
-- fits in what is left. Returns { auctionID, q, unit, total } or nil + why not.
function AX.CartPlanItem(key, max, left, money)
  local best, lowest, bigger
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(key) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
    if r and r.auctionID and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem then
      local q = math.max(1, r.quantity or 1)
      local unit = r.buyoutAmount -- per unit on this client (see Scan.lua)
      lowest = math.min(lowest or unit, unit)
      if unit <= max then
        if q > left then
          bigger = math.min(bigger or q, q)
        elseif unit * q <= money and (not best or unit < best.unit) then
          best = { auctionID = r.auctionID, q = q, unit = unit, total = unit * q }
        end
      end
    end
  end
  if best then
    return best
  end
  if bigger then
    return nil, ("only stacks of %d+ at market"):format(bigger)
  end
  if lowest and lowest <= max then
    return nil, "not enough gold"
  end
  return nil, lowest and ("lowest is " .. AX.Money(lowest) .. ", over market") or "none listed", lowest
end

local Prep -- Buy all: finds the next buy (below)
local function Continue()
  if buy.auto then
    C_Timer.After(0, Prep)
  end
end

local function Skip(id, why)
  buy.skip[id] = why
  local c = AX.CartItems()[id]
  if c then
    c.why = why
  end
  Reset(("%s skipped: %s."):format(AX.ItemName(id), why))
  Continue()
end

-- Is this item a commodity (bought by quantity, no search needed to price it)?
local function IsCommodity(id)
  local f = C_AuctionHouse.GetItemCommodityStatus
  local E = Enum.ItemCommodityStatus
  if not (f and E) then
    return false
  end
  local ok, st = pcall(f, id)
  return ok and st == E.Commodity
end

local Search
-- A commodity: ask the server's price for everything that is left, straight away.
-- Falls back to a search when the gold doesn't cover it or no price comes.
local function AskPrice(id, now)
  local left = Left(id)
  buy.phase, buy.id, buy.at, buy.lastSearch = "price", id, now, now
  buy.plan = { commodity = true, q = left, direct = true }
  buy.token = (buy.token or 0) + 1
  local token = buy.token
  if not pcall(C_AuctionHouse.StartCommoditiesPurchase, id, left) then
    buy.noDirect = true
    return Search(id, now)
  end
  Say(("Asking the price of %d x %s..."):format(left, AX.ItemName(id)))
  C_Timer.After(WAIT_PRICE, function()
    if buy.phase == "price" and buy.token == token then
      Search(id, GetTime())
    end
  end)
end

function Search(id, now)
  if not buy.noDirect and buy.directFor ~= id and IsCommodity(id) then
    buy.directFor = id -- once per item: a fallback search comes back here
    return AskPrice(id, now)
  end
  buy.phase, buy.id, buy.at, buy.lastSearch = "search", id, now, now
  buy.token = (buy.token or 0) + 1
  local token = buy.token
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }
  C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), sorts, true)
  Say(("Searching %s..."):format(AX.ItemName(id)))
  C_Timer.After(WAIT_SEARCH, function()
    if buy.phase == "search" and buy.token == token then
      Skip(id, "no answer from the server")
    end
  end)
end

-- " (12% over market)" for a step over market, the only warning it gets
local function Over(p)
  return p and p.over and p.over > 0 and (" |cffff9933(%d%% over market)|r"):format(p.over * 100 + 0.5) or ""
end

-- Search results for the item being bought: plan the buy.
local function OnResults(id, commodity, key)
  if buy.phase ~= "search" or buy.id ~= id then
    return
  end
  local max, left = AX.CartMax(id), Left(id)
  if left <= 0 then
    return Reset()
  end
  if not max then
    return Skip(id, "no market price")
  end
  local money = GetMoney()
  if commodity then
    local n, total, lowest = AX.CartPlanCommodity(id, max, left, money)
    local cap = max
    if not n and lowest and lowest > max then
      cap = math.floor(lowest * OVER_CAP)
      n, total = AX.CartPlanCommodity(id, cap, left, money)
    end
    if not n then
      return Skip(id, total)
    end
    buy.plan = { commodity = true, q = n, total = total, cap = cap, over = lowest and lowest > max and lowest / max - 1 or nil }
  else
    local plan, why, lowest = AX.CartPlanItem(key, max, left, money)
    if not plan and lowest and lowest > max then
      plan, why = AX.CartPlanItem(key, math.floor(lowest * OVER_CAP), left, money)
      if plan then
        plan.over = lowest / max - 1
      end
    end
    if not plan then
      return Skip(id, why)
    end
    buy.plan = plan
  end
  buy.phase, buy.at = "ready", GetTime()
  local c = AX.CartItems()[id]
  if c then
    c.why = nil
  end
  if commodity then
    -- ask the server's price now, so the next press confirms
    buy.phase = "price"
    local token = buy.token
    local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, id, buy.plan.q)
    if ok then
      Say(("Asking the price of %d x %s..."):format(buy.plan.q, AX.ItemName(id)))
      C_Timer.After(WAIT_PRICE, function()
        if buy.phase == "price" and buy.token == token then
          buy.phase = "ready"
          Say(("Ready: %d x %s for %s%s. Press to buy."):format(buy.plan.q, AX.ItemName(id), AX.Money(buy.plan.total), Over(buy.plan)))
        end
      end)
      return
    end
    buy.phase = "ready"
  end
  Say(("Ready: %d x %s for %s%s. Press to buy."):format(buy.plan.q, AX.ItemName(id), AX.Money(buy.plan.total), Over(buy.plan)))
end

AX.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(id)
  OnResults(id, true)
end)
AX.On("ITEM_SEARCH_RESULTS_UPDATED", function(key)
  if key and key.itemID then
    OnResults(key.itemID, false, key)
  end
end)

AX.On("COMMODITY_PRICE_UPDATED", function(unit, total)
  if buy.phase ~= "price" then
    return
  end
  local p, max = buy.plan, AX.CartMax(buy.id) or 0
  if p.direct then
    -- priced without a search: fine unless the gold doesn't cover it or it's absurd
    if not total or total > GetMoney() or max <= 0 or (unit or 0) > max * OVER_DIRECT then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      return Search(buy.id, GetTime()) -- the search plans what fits
    end
    p.total, p.over = total, unit and unit > max and unit / max - 1 or nil
    buy.phase, buy.at = "confirm", GetTime()
    return Say(("Confirm: %d x %s for %s%s. Press to confirm."):format(p.q, AX.ItemName(buy.id), AX.Money(total), Over(p)))
  end
  -- the server's price for these units; never more than planned or the plan's cap
  if not total or total > p.total or (unit and unit > (p.cap or max)) then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    Reset(("%s: price went up to %s, cancelled."):format(AX.ItemName(buy.id), AX.Money(total)))
    return Continue()
  end
  p.total = total
  buy.phase, buy.at = "confirm", GetTime()
  Say(("Confirm: %d x %s for %s%s. Press to confirm."):format(p.q, AX.ItemName(buy.id), AX.Money(total), Over(p)))
end)

AX.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  if buy.phase == "buying" and buy.plan and buy.plan.commodity then
    Got(buy.id, buy.plan.q)
    buy.fails = 0
    Reset("Bought.")
    Continue()
  end
end)

local function Failed()
  buy.fails = (buy.fails or 0) + 1
  if buy.auto and buy.fails >= MAX_FAILS then
    buy.auto = false
    return Say("Buy all stopped: " .. MAX_FAILS .. " purchases in a row failed. Press it again to retry.")
  end
  Continue()
end

AX.On("COMMODITY_PURCHASE_FAILED", function()
  if buy.phase == "buying" or buy.phase == "price" or buy.phase == "confirm" then
    Reset("Purchase failed (someone else was faster?).")
    Failed()
  end
end)

AX.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  if buy.phase == "buying" and buy.plan and buy.plan.auctionID == auctionID then
    Got(buy.id, buy.plan.q)
    buy.fails = 0
    Reset("Bought.")
    Continue()
  end
end)

AX.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if buy.phase then
    Reset("The auction house said no.")
    Failed()
  end
end)

AX.On("AUCTION_HOUSE_CLOSED", function()
  buy.auto = false
  buy.directFor = nil
  if buy.phase == "price" or buy.phase == "confirm" then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  Reset()
end)

-- The one entry point: called only from the Buy next button's click.
function AX.CartStep()
  if not AHOpen() then
    return Say("Open the auction house first.")
  end
  if AX.IsWatchRunning and AX.IsWatchRunning() then
    return Say("A watch scan is running. Wait for it or Stop it, then Buy next.")
  end
  local now = GetTime()
  if buy.phase and buy.at and now - buy.at > WAIT_MAX then
    if buy.phase == "price" or buy.phase == "confirm" then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    end
    Reset()
  end
  local phase, id = buy.phase, buy.id
  if phase == "search" or phase == "price" or phase == "buying" then
    return Say("Waiting for the server...")
  end
  if phase == "confirm" then
    local p = buy.plan
    if p.total > GetMoney() then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      return Reset("Not enough gold any more.")
    end
    buy.phase, buy.at = "buying", now
    C_AuctionHouse.ConfirmCommoditiesPurchase(id, p.q)
    return Say(("Buying %d x %s..."):format(p.q, AX.ItemName(id)))
  end
  if phase == "ready" then
    local p = buy.plan
    if Left(id) < p.q then
      return Reset()
    end
    if p.commodity then
      buy.phase, buy.at = "price", now
      C_AuctionHouse.StartCommoditiesPurchase(id, p.q)
      return Say(("Asking the price of %d x %s..."):format(p.q, AX.ItemName(id)))
    end
    buy.phase, buy.at = "buying", now
    C_AuctionHouse.PlaceBid(p.auctionID, p.total)
    return Say(("Buying %d x %s for %s..."):format(p.q, AX.ItemName(id), AX.Money(p.total)))
  end
  -- idle: search the next item
  id = NextItem()
  if not id then
    local skipped = next(buy.skip) ~= nil
    wipe(buy.skip)
    return Say(skipped and "Done for now: what is left is over market or not listed. Press again to look again." or "The cart is filled.")
  end
  if buy.lastSearch and now - buy.lastSearch < SEARCH_GAP then
    return Say("Slow down: one search per " .. SEARCH_GAP .. "s. Click again.")
  end
  if not C_AuctionHouse.IsThrottledMessageSystemReady() then
    return Say("The server is busy. Click again in a moment.")
  end
  Search(id, now)
end

-- Buy all: search the cart's items one by one (one search per SEARCH_GAP
-- seconds, only when the client's throttle is free) until one has something
-- at or below market, then stop there and wait for the next press, which
-- buys it. Started only by a press; ends when the cart is done, the auction
-- house closes, or purchases keep failing.
function Prep()
  if not buy.auto or buy.phase or buy.prepWaiting then
    return
  end
  if not AHOpen() then
    buy.auto = false
    return
  end
  if AX.IsWatchRunning and AX.IsWatchRunning() then
    buy.auto = false
    return Say("A watch scan is running. Wait for it or Stop it, then Buy all.")
  end
  local id = NextItem()
  if not id then
    buy.auto = false
    local skipped = next(buy.skip) ~= nil
    wipe(buy.skip)
    return Say(
      skipped and "Buy all done: what is left is over market or not listed. Press it again to look again." or "The cart is filled."
    )
  end
  local now = GetTime()
  local wait = buy.lastSearch and SEARCH_GAP - (now - buy.lastSearch) or 0
  if wait > 0 or not C_AuctionHouse.IsThrottledMessageSystemReady() then
    buy.prepWaiting = true
    return C_Timer.After(math.max(wait, 0.5), function()
      buy.prepWaiting = false
      Prep()
    end)
  end
  Search(id, now)
end

-- The Buy all button, its key binding and /ax buy: each press does the one
-- purchase step that needs a press (buy or confirm) and, between presses,
-- searches ahead for the next item to buy.
function AX.CartBuyAll()
  if not AHOpen() then
    return Say("Open the auction house first.")
  end
  buy.auto, buy.fails = true, 0
  local now = GetTime()
  if buy.phase and buy.at and now - buy.at > WAIT_MAX then
    if buy.phase == "price" or buy.phase == "confirm" then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    end
    Reset()
  end
  if buy.phase == "ready" or buy.phase == "confirm" then
    return AX.CartStep()
  end
  if buy.phase then
    return Say("Working on it: waiting for the server...")
  end
  Prep()
end

-- key binding (Bindings.xml): Key Bindings > AddOns > AuctionX
BINDING_HEADER_AUCTIONX = "AuctionX"
BINDING_NAME_AUCTIONX_BUYALL = "Cart: Buy all (one step per press)"
function AuctionX_BuyAll()
  AX.CartBuyAll()
end

local function BuyAllText()
  local p = buy.phase
  if p == "ready" then
    return ("|cff66ff66Buy all: buy %d x %s|r"):format(buy.plan.q, AX.ItemName(buy.id))
  elseif p == "confirm" then
    return ("|cff66ff66Buy all: confirm %s|r"):format(AX.Money(buy.plan.total))
  elseif p or buy.auto then
    return "|cffffd100Buy all: searching...|r"
  end
  return "Buy all"
end

local function ButtonText()
  local p = buy.phase
  if p == "ready" then
    return ("|cff66ff66Buy %d x %s|r"):format(buy.plan.q, AX.ItemName(buy.id))
  elseif p == "confirm" then
    return ("|cff66ff66Confirm %s|r"):format(AX.Money(buy.plan.total))
  elseif p then
    return "|cff999999Waiting...|r"
  end
  return "Buy next"
end

---------------------------------------------------------------------------
-- Cart tab
---------------------------------------------------------------------------
local CART = {
  { "Item", 230, "LEFT", "name" },
  { "Want", 56, nil, "q" },
  { "Bought", 56, nil, "got" },
  { "Left", 56, nil, "left" },
  { "Max (market)", 100, nil, "max" },
  { "Lowest now", 100, nil, "now" },
  { "Est. cost", 100, nil, "cost" },
  { "Status", 168, "LEFT", "why" },
  { "", 40 }, -- the row's x (and the table's "?")
}

function AX.CartRows()
  local rows, total = {}, 0
  for id, c in pairs(AX.CartItems()) do
    local left = math.max(0, c.q - c.got)
    local tiers = AX.Current(id)
    local r = { id = id, q = c.q, got = c.got, left = left, max = AX.CartMax(id), now = tiers[1] and tiers[1][1] }
    if left > 0 and r.max then
      local n, cost = 0, 0
      for _, t in ipairs(tiers) do
        if t[1] > r.max or n >= left then
          break
        end
        local take = math.min(left - n, t[2] - (t[3] or 0)) -- not your own listings
        n, cost = n + take, cost + take * t[1]
      end
      r.cost, r.atMarket = cost, n
      total = total + cost
    end
    if left == 0 then
      r.why = "|cff66ff66filled|r"
    elseif buy.id == id and buy.phase then
      r.why = "|cffffd100" .. buy.phase .. "|r"
    elseif c.why then
      r.why = "|cffff9933" .. c.why .. "|r"
    elseif not r.max then
      r.why = "|cffff6666no market price|r"
    else
      r.why = ("|cff999999~%d at market or below|r"):format(r.atMarket or 0)
    end
    rows[#rows + 1] = r
  end
  table.sort(rows, function(a, b)
    if (a.left > 0) ~= (b.left > 0) then
      return a.left > 0
    end
    return AX.ItemName(a.id) < AX.ItemName(b.id)
  end)
  return rows, total
end

local function CreateCart(parent, top)
  local p = K.Panel(parent)
  p.boxes = K.Boxes(p, top, { "Items in cart", "Still to buy", "Est. cost at market or below", "Your gold" })
  p.title = K.Title(p, top - 70, "Cart")
  p.buyBtn = U.Button(p, "Buy next", 200, function()
    AX.CartStep()
  end, 22)
  p.buyBtn:SetPoint("TOPRIGHT", -U.PAD, top - 64)
  p.buyBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Buy next")
    GameTooltip:AddLine(
      "Each click does one step: search an item, buy the units at or below its market price, confirm. "
        .. "Keep clicking until the cart is filled. Needs the auction house open.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  p.buyBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local clear = U.Button(p, "Clear cart", 80, function()
    wipe(AX.CartItems())
    wipe(buy.skip)
    Reset("Cart cleared.")
  end, 22)
  clear:SetPoint("RIGHT", p.buyBtn, "LEFT", -6, 0)
  local done = U.Button(p, "Remove filled", 96, function()
    local cart = AX.CartItems()
    for id, c in pairs(cart) do
      if c.got >= c.q then
        cart[id] = nil
      end
    end
    AX.RefreshCrafts()
  end, 22)
  done:SetPoint("RIGHT", clear, "LEFT", -6, 0)
  local tracked = U.Button(p, "Add tracked", 90, AX.CartAddTracked, 22)
  tracked:SetPoint("RIGHT", done, "LEFT", -6, 0)
  tracked:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Add tracked")
    GameTooltip:AddLine(
      "Adds the AH materials the tracked crafts (Crafts tab, Track box) are short of, after bags, bank and mail of every character.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  tracked:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  p.buyAll = U.Button(p, "Buy all", 260, function()
    AX.CartBuyAll()
  end, 28)
  p.buyAll:SetPoint("BOTTOMRIGHT", -U.PAD, 32)
  p.buyAll:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Buy all")
    GameTooltip:AddLine(
      "Buys everything in the cart at or below market while the auction house is open. The game allows one purchase "
        .. "per click or key press, so press it once per purchase: between presses it searches ahead and lines up the next "
        .. "buy, and the button says what the next press does. Bind a key: Key Bindings > AddOns > AuctionX, or macro /ax buy.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  p.buyAll:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local n = U.Fit(18, ROW)
  p.msg = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  p.msg:SetPoint("TOPLEFT", U.PAD, top - 92 - 22 - n * ROW - 6)
  p.msg:SetWidth(U.W - 2 * U.PAD)
  p.msg:SetJustifyH("LEFT")
  p.tbl = K.Table(p, top - 92, CART, n)
  p.tbl.click = function(e, button)
    local c = AX.CartItems()[e.id]
    if not c then
      return
    end
    if button == "RightButton" then
      if IsShiftKeyDown() then
        c.q = math.max(c.got, c.q - 1)
      else
        AX.CartItems()[e.id] = nil
      end
      AX.RefreshCrafts()
      return true
    end
    if IsShiftKeyDown() then
      c.q = c.q + (IsControlKeyDown() and 10 or 1)
      AX.RefreshCrafts()
      return true
    end
  end
  -- x: take the row's item out of the cart
  for _, row in ipairs(p.tbl.rows) do
    local x = CreateFrame("Button", nil, row)
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", -20, 0)
    x:SetNormalFontObject("GameFontRedSmall")
    x:SetHighlightFontObject("GameFontHighlightSmall")
    x:SetText("x")
    x:SetScript("OnClick", function()
      if row.e and row.e.id then
        AX.CartItems()[row.e.id] = nil
        AX.RefreshCrafts()
      end
    end)
    x:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("Remove from the cart")
      GameTooltip:Show()
    end)
    x:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end
  K.Scrolls(p, p.tbl)
  K.Foot(
    p,
    top - 92 - 22 - n * ROW - 26,
    "Tick items or materials on any list, then Add to cart. Buy all buys everything at or below its usual price "
      .. "(your price history, else TSM's market value): one purchase per press (key binding or /ax buy works too). Buy next steps one item by hand. Click a row: its chart. "
      .. "Shift-click: +1 (Ctrl-Shift +10), Shift-right-click: -1, right-click or x: remove."
  )
  return p
end

local function RefreshCart(p)
  local rows, total = AX.CartRows()
  local left = 0
  for _, r in ipairs(rows) do
    if r.left > 0 then
      left = left + 1
    end
  end
  p.boxes[1].value:SetText(#rows)
  p.boxes[2].value:SetText(left)
  p.boxes[3].value:SetText(M(total))
  p.boxes[4].value:SetText(M(GetMoney()))
  p.title:SetText(#rows == 0 and "Cart  |cff999999empty: tick items on any list, then Add to cart|r" or "Cart")
  p.buyBtn:SetText(ButtonText())
  p.buyAll:SetText(BuyAllText())
  p.msg:SetText(buy.msg and ("|cffffd100" .. buy.msg .. "|r") or "")
  K.Fill(p.tbl, rows, function(e)
    return { K.Name(e), N(e.q), N(e.got), N(e.left), M(e.max), M(e.now), M(e.cost), e.why, "" }
  end)
end

AX.PANELS[#AX.PANELS + 1] = { key = "cart", label = "Cart", create = CreateCart, refresh = RefreshCart }
