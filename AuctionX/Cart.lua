-- AuctionX Cart: items ticked on any list, bought at or below their market
-- price (the usual price: our own history, else TSM) until each quantity is filled.
-- Ban safety: the client only lets a buy happen inside a click, so every purchase step
-- (and, on this client, a commodity's price ask) comes from a click or key press. Buy next
-- does one step per click. Buy all checks every price first (searches only, paced and
-- throttle-checked), asks once for the whole cart, then does one purchase step per press.
-- No loops or timers that buy anything.
local _, AX = ...
local U = AX.UI
local K = AX.PanelKit
local M, N, ROW = K.M, K.N, K.ROW

local SEARCH_GAP = 1 -- Buy next: seconds between two searches (or direct price asks), at least
local CHECK_GAP = 0.5 -- Buy all's price check: seconds between two searches, at least (doubles after a drop)
local CHECK_GAP_MAX = 8 -- ... up to this
local YES_DELAY = 0.5 -- a Buy all press this soon after the prompt shows isn't taken as Yes
local RUN_IDLE = 120 -- Buy all: a press this long after the last one checks the prices again
local WAIT_MAX = 15 -- a step with no answer after this long is dropped
local WAIT_SEARCH = 8 -- a search with no results after this long counts as nothing listed
local WAIT_PRICE = 4 -- Buy next: a direct price ask with no answer after this long falls back to a search
local MAX_FAILS = 3 -- Buy all's price check stops after the server drops this many searches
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

-- Sets how many more of an item the cart buys (what is already bought stays counted).
function AX.CartSet(id, q)
  q = math.floor(q or 0)
  if not id then
    return
  end
  local cart = AX.CartItems()
  local c = cart[id] or { q = 0, got = 0 }
  cart[id] = c
  c.q = (c.got or 0) + math.max(0, q)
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
          best = { auctionID = r.auctionID, q = q, unit = unit, total = unit * q, link = r.itemLink }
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

-- an item's stack size (nil when the game hasn't loaded it)
local function StackSize(id)
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not info then
    return nil
  end
  local ok, size = pcall(function()
    return select(8, info(id))
  end)
  return ok and size or nil
end

-- Other items, every listing Buy all can take from one search: cheapest first, at or
-- below the max per unit, stacks that fit in what is left, within the gold. An item that
-- doesn't stack (cards, gear) comes back grouped: same-priced listings in one row of
-- quantity N. Such a row is N listings with their own ids, so only its first is taken
-- (one listing at its unit price); the rest wait for the next check.
-- Returns { { auctionID, q, unit, total } ... }, their total, or nil + why not (+ lowest).
function AX.CartPlanItems(key, max, left, money)
  local list, n, total, lowest, bigger = {}, 0, 0, nil, nil
  local singles = StackSize(key and key.itemID) == 1
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(key) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
    if r and r.auctionID and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem then
      local q = math.max(1, r.quantity or 1)
      local unit = r.buyoutAmount -- per unit on this client (see Scan.lua)
      lowest = math.min(lowest or unit, unit)
      if singles then
        q = 1
      end
      if unit <= max and n < left then
        if n + q > left then
          bigger = math.min(bigger or q, q)
        elseif total + unit * q <= money then
          list[#list + 1] = { auctionID = r.auctionID, q = q, unit = unit, total = unit * q, link = r.itemLink }
          n, total = n + q, total + unit * q
        end
      end
    end
  end
  table.sort(list, function(x, y)
    return x.unit < y.unit
  end)
  if #list > 0 then
    return list, total
  end
  if bigger then
    return nil, ("only stacks of %d+ at market"):format(bigger)
  end
  if lowest and lowest <= max then
    return nil, "not enough gold"
  end
  return nil, lowest and ("lowest is " .. AX.Money(lowest) .. ", over market") or "none listed", lowest
end

-- What a planned purchase is called: a listing with a random suffix by its full name (its
-- suffix decides its stats), anything else by the item's. Second value: true for a suffix.
local function PlanName(id, p)
  local T = AX.Terminal
  if p and p.link and T and T.Suffix and T.Suffix.SuffixOf(p.link) then
    return p.link, true
  end
  return AX.ItemName(id), false
end

local function Skip(id, why)
  buy.skip[id] = why
  local c = AX.CartItems()[id]
  if c then
    c.why = why
  end
  Reset(("%s skipped: %s."):format(AX.ItemName(id), why))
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

local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }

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
  AX.SearchItem(id, SORTS, true)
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

-- The buy that search results allow for an item: what is left, at or below its max, or
-- (when the cheapest listing is over it) at up to OVER_CAP x that listing, marked `over`.
-- many: other items as a list of listings (Buy all) instead of one stack (Buy next).
-- Returns the plan (commodity: { commodity, q, total, cap, over }; item: one
-- { auctionID, q, unit, total, over } or, with many, a list of them) or nil + why not.
local function PlanFrom(id, commodity, key, money, many)
  local max, left = AX.CartMax(id), Left(id)
  if left <= 0 then
    return nil, "filled"
  end
  if not max then
    return nil, "no market price"
  end
  if commodity then
    local n, total, lowest = AX.CartPlanCommodity(id, max, left, money)
    local cap = max
    if not n and lowest and lowest > max then
      cap = math.floor(lowest * OVER_CAP)
      n, total = AX.CartPlanCommodity(id, cap, left, money)
    end
    if not n then
      return nil, total
    end
    return { commodity = true, q = n, total = total, cap = cap, over = lowest and lowest > max and lowest / max - 1 or nil }
  end
  local planFn = many and AX.CartPlanItems or AX.CartPlanItem
  local plan, why, lowest = planFn(key, max, left, money)
  if not plan and lowest and lowest > max then
    plan, why = planFn(key, math.floor(lowest * OVER_CAP), left, money)
    if plan then
      for _, a in ipairs(many and plan or { plan }) do
        a.over = lowest / max - 1
      end
    end
  end
  if not plan then
    return nil, why
  end
  return plan
end

-- Buy next: search results for the item being bought, plan the buy.
local function OnResults(id, commodity, key)
  if buy.phase ~= "search" or buy.id ~= id then
    return
  end
  if Left(id) <= 0 then
    return Reset()
  end
  local plan, why = PlanFrom(id, commodity, key, GetMoney())
  if not plan then
    return Skip(id, why)
  end
  buy.plan = plan
  buy.phase, buy.at = "ready", GetTime()
  local c = AX.CartItems()[id]
  if c then
    c.why = nil
  end
  Say(("Ready: %d x %s for %s%s. Press to buy."):format(plan.q, PlanName(id, plan), AX.Money(plan.total), Over(plan)))
end

---------------------------------------------------------------------------
-- Buy all: check every price first, one Yes for the whole cart, then one press per
-- purchase. The game only takes a purchase (and, on this client, a commodity's price
-- ask: StartCommoditiesPurchase) inside a click or key press, so after Yes each press
-- does the next step at once: ask a commodity's price, confirm it, or buy a listing.
-- Presses never wait for the last purchase to land; one that comes while the server is
-- still answering does nothing. The mouse wheel over Buy all counts as a press.
-- run.mode: nil, "check" (searching every item, paced), "ask" (Yes/No prompt up),
-- "buy" (pressing through run.list).
---------------------------------------------------------------------------
local run = { list = {}, todo = {} }
AX.cartRun = run

local function RunEnd(msg)
  if run.cur and (run.cur.state == "price" or run.cur.state == "confirm") then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  run.mode, run.cur, run.searching = nil, nil, nil
  run.token = (run.token or 0) + 1
  if StaticPopup_Hide then
    StaticPopup_Hide("AUCTIONX_CART_BUY")
  end
  Say(msg)
end

-- the row's status while Buy all runs (nil: no entry for it)
local function RunStatus(id)
  if not run.mode then
    return nil
  end
  if run.mode == "check" then
    return run.searching == id and "|cffffd100checking price...|r" or nil
  end
  local q, total, state, why = 0, 0, nil, nil
  for _, e in ipairs(run.list) do
    if e.id == id then
      q, total = q + e.q, total + (e.quote or e.total)
      if not e.state or e.state == "price" or e.state == "confirm" or e.state == "buying" then
        state = state or e.state or "ready"
      elseif e.state == "failed" then
        why = e.why
      elseif e.state == "dropped" then
        q, total = q - e.q, total - (e.quote or e.total)
      end
    end
  end
  if q == 0 then
    return nil
  end
  if state then
    return ("|cff66ff66%s: %d for %s|r"):format(state == "ready" and "to buy" or state, q, AX.Money(total))
  end
  return why and ("|cffff9933" .. why .. "|r") or nil
end

local CheckNext
-- one item checked: its buys go on the list (their cost comes off the gold left to plan with)
local function Checked(id, plan, why)
  if run.todo[1] == id then
    table.remove(run.todo, 1)
  end
  run.searching = nil
  run.token = (run.token or 0) + 1
  local c = AX.CartItems()[id]
  if plan then
    for _, a in ipairs(plan.commodity and { plan } or plan) do
      a.id, a.commodity = id, plan.commodity
      run.list[#run.list + 1] = a
      run.money = run.money - a.total
    end
    if c then
      c.why = nil
    end
  elseif c then
    c.why = why
  end
  CheckNext()
end

local function RunTotal()
  local total, over, n = 0, 0, 0
  for _, e in ipairs(run.list) do
    total, n = total + e.total, n + 1
    if e.over and e.over > 0 then
      over = over + 1
    end
  end
  return total, n, over
end

-- every price checked: one prompt for the whole cart
local function Ask()
  if #run.list == 0 then
    return RunEnd("Nothing in the cart is at or below market right now (see Status). Press Buy all to check again.")
  end
  local total, n, over = RunTotal()
  run.mode, run.askAt, run.total = "ask", GetTime(), total
  local overText = over > 0 and (" (%d over market)"):format(over) or ""
  Say(("Checked: %d purchase%s for %s%s. Press Yes (or Buy all) to buy."):format(n, n == 1 and "" or "s", AX.Money(total), overText))
  local suffixed = {} -- gear with a random suffix, named so you know what Yes buys
  for _, e in ipairs(run.list) do
    local name, suffix = PlanName(e.id, e)
    if suffix then
      suffixed[#suffixed + 1] = name
    end
  end
  local names = #suffixed > 0 and ("\n" .. table.concat(suffixed, ", ", 1, math.min(#suffixed, 5)) .. (#suffixed > 5 and ", ..." or ""))
    or ""
  if StaticPopup_Show and StaticPopupDialogs then
    StaticPopupDialogs.AUCTIONX_CART_BUY = {
      text = "%s",
      button1 = YES or "Yes",
      button2 = NO or "No",
      timeout = 0,
      whileDead = true,
      hideOnEscape = true,
      OnAccept = function()
        AX.CartYes(true)
      end,
      OnCancel = function()
        if run.mode == "ask" then
          RunEnd("Buy all cancelled.")
        end
      end,
    }
    StaticPopup_Show(
      "AUCTIONX_CART_BUY",
      ("Buy the cart for %s?\n%d purchase%s%s, at the prices just checked.%s\n\nYes buys the first; then each press of Buy all (or its key, or a mouse wheel notch over it) buys the next."):format(
        AX.Money(total),
        n,
        n == 1 and "" or "s",
        overText,
        names
      )
    )
  end
end

-- the price check: one search per item, CHECK_GAP apart (more after the server drops one),
-- only when the client's throttle is free
function CheckNext()
  if run.mode ~= "check" or run.waiting or run.searching then
    return
  end
  if not AHOpen() then
    return RunEnd()
  end
  local id = run.todo[1]
  if not id then
    return Ask()
  end
  local now = GetTime()
  local wait = run.lastSearch and run.gap - (now - run.lastSearch) or 0
  if wait > 0 or not C_AuctionHouse.IsThrottledMessageSystemReady() then
    run.waiting = true
    return C_Timer.After(math.max(wait, 0.25), function()
      run.waiting = false
      CheckNext()
    end)
  end
  run.lastSearch, run.searching = now, id
  run.token = (run.token or 0) + 1
  local token = run.token
  AX.SearchItem(id, SORTS, true)
  Say(("Checking prices: %s (%d of %d)..."):format(AX.ItemName(id), run.n - #run.todo + 1, run.n))
  C_Timer.After(WAIT_SEARCH, function()
    if run.mode == "check" and run.token == token then
      Checked(id, nil, "no answer from the server")
    end
  end)
end

local function CheckResults(id, commodity, key)
  if run.mode ~= "check" or run.searching ~= id then
    return
  end
  Checked(id, PlanFrom(id, commodity, key, run.money, true))
end

AX.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(id)
  OnResults(id, true)
  CheckResults(id, true)
end)
AX.On("ITEM_SEARCH_RESULTS_UPDATED", function(key)
  if key and key.itemID then
    OnResults(key.itemID, false, key)
    CheckResults(key.itemID, false, key)
  end
end)

-- the server dropped the check's search: wait longer, then ask again
AX.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
  if run.mode ~= "check" or not run.searching then
    return
  end
  run.drops = (run.drops or 0) + 1
  if run.drops >= MAX_FAILS then
    return RunEnd("The auction house is busy: price check stopped. Press Buy all in a moment.")
  end
  run.gap = math.min(run.gap * 2, CHECK_GAP_MAX)
  run.searching = nil
  run.token = (run.token or 0) + 1
  CheckNext()
end)

local function StartCheck()
  wipe(run.list)
  wipe(run.todo)
  wipe(buy.skip)
  for id, c in pairs(AX.CartItems()) do
    if c.q > c.got then
      run.todo[#run.todo + 1] = id
    end
  end
  if #run.todo == 0 then
    return Say("The cart is filled.")
  end
  table.sort(run.todo)
  run.mode, run.n, run.money, run.gap, run.drops, run.cur = "check", #run.todo, GetMoney(), CHECK_GAP, 0, nil
  CheckNext()
end

local function Pending()
  for _, e in ipairs(run.list) do
    if not e.state or e.state == "price" or e.state == "confirm" or e.state == "buying" then
      return true
    end
  end
  return false
end

-- after each answer: the next step's message, or the summary when nothing is left
local function Progress()
  if run.mode ~= "buy" then
    return
  end
  if Pending() then
    local left = 0
    for _, e in ipairs(run.list) do
      if not e.state then
        left = left + 1
      end
    end
    local cur = run.cur
    if cur and cur.state == "confirm" then
      return Say(("Press: buy %d x %s for %s%s."):format(cur.q, AX.ItemName(cur.id), AX.Money(cur.quote), Over(cur)))
    end
    if left > 0 then
      return Say(("%d to go: press Buy all (or its key, or the mouse wheel over it) for the next."):format(left))
    end
    return Say("Waiting for the server...")
  end
  local bought, spent, failed = 0, 0, 0
  for _, e in ipairs(run.list) do
    if e.state == "done" then
      bought, spent = bought + 1, spent + (e.quote or e.total)
    elseif e.state ~= "dropped" then
      failed = failed + 1
    end
  end
  local filled = true
  for _, c in pairs(AX.CartItems()) do
    if c.q > c.got then
      filled = false
    end
  end
  local msg = ("Buy all done: %d purchase%s for %s."):format(bought, bought == 1 and "" or "s", AX.Money(spent))
  if failed > 0 then
    msg = msg .. (" %d didn't go through (see Status)."):format(failed)
  end
  if not filled then
    msg = msg .. " Some is still to buy: press Buy all to check again."
  end
  run.mode, run.cur = nil, nil
  Say(msg)
end

local function Fail(e, why)
  e.state, e.why = "failed", why
  local c = AX.CartItems()[e.id]
  if c then
    c.why = why
  end
  if run.cur == e then
    run.cur = nil
  end
end

-- a listing of another item: buy it (from a press)
local function Bid(e, now)
  if e.total > GetMoney() then
    Fail(e, "not enough gold")
    return Progress()
  end
  e.state, e.at = "buying", now
  if not pcall(C_AuctionHouse.PlaceBid, e.auctionID, e.total) then
    Fail(e, "the game refused the purchase")
    return Progress()
  end
  Say(("Buying %d x %s for %s%s..."):format(e.q, PlanName(e.id, e), AX.Money(e.total), Over(e)))
end

-- The cart no longer wants all of e (taken out, quantity lowered, bought another way since
-- the check): units of the item already on their way count as bought.
local function Unwanted(e)
  local left = Left(e.id)
  for _, x in ipairs(run.list) do
    if x ~= e and x.id == e.id and x.state == "buying" then
      left = left - x.q
    end
  end
  return left < e.q
end

-- A purchase is being checked, priced or made: the Chart's automatic loads wait for it.
-- (A step nobody pressed on for WAIT_MAX s no longer counts.)
function AX.CartBusy()
  local now = GetTime()
  if run.mode == "check" or (buy.phase and now - (buy.at or 0) <= WAIT_MAX) then
    return true
  end
  for _, e in ipairs(run.mode == "buy" and run.list or {}) do
    if (e.state == "price" or e.state == "confirm" or e.state == "buying") and now - e.at <= WAIT_MAX then
      return true
    end
  end
  return false
end

-- One press while Buy all runs: the next step, straight away.
local function Fire()
  if not AHOpen() then
    return RunEnd("Open the auction house first.")
  end
  local now = GetTime()
  -- answers that never came: drop them so the run can go on
  for _, e in ipairs(run.list) do
    if (e.state == "price" or e.state == "buying") and now - e.at > WAIT_MAX then
      Fail(e, "no answer from the server")
    end
  end
  local cur = run.cur
  if cur and cur.state == "confirm" then
    if Unwanted(cur) then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      cur.state, run.cur = "dropped", nil
    elseif now - cur.at > WAIT_MAX then
      -- the quote is old: ask again (this press)
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      cur.state = nil
      run.cur = nil
    elseif cur.quote > GetMoney() then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      Fail(cur, "not enough gold")
      return Progress()
    else
      cur.state, cur.at = "buying", now
      if not pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, cur.id, cur.q) then
        Fail(cur, "the game refused the purchase")
        return Progress()
      end
      return Say(("Buying %d x %s..."):format(cur.q, AX.ItemName(cur.id)))
    end
  end
  local busy = run.cur ~= nil -- a commodity's price or purchase is on its way
  for _, e in ipairs(run.list) do
    if not e.state then
      if Unwanted(e) then
        e.state = "dropped"
      elseif not e.commodity then
        return Bid(e, now)
      elseif not busy then
        e.state, e.at, run.cur = "price", now, e
        if not pcall(C_AuctionHouse.StartCommoditiesPurchase, e.id, e.q) then
          Fail(e, "the game refused the price ask")
          return Progress()
        end
        return Say(("Asking the price of %d x %s..."):format(e.q, AX.ItemName(e.id)))
      end
    end
  end
  if not Pending() then
    return Progress()
  end
  Say("Waiting for the server...")
end

-- Yes on the prompt (popup: true), or a press of Buy all while it shows.
function AX.CartYes(popup)
  if run.mode ~= "ask" then
    return
  end
  -- a press that only kept going from the check isn't a yes
  if not popup and GetTime() - run.askAt < YES_DELAY then
    return
  end
  run.mode = "buy"
  if not popup and StaticPopup_Hide then
    StaticPopup_Hide("AUCTIONX_CART_BUY")
  end
  Fire()
end

AX.On("COMMODITY_PRICE_UPDATED", function(unit, total)
  local e = run.mode == "buy" and run.cur
  if not (e and e.state == "price") then
    return
  end
  -- the server's price for these units: never more than checked, nor over the plan's cap
  if not total or total > e.total or (unit and unit > (e.cap or 0)) then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    Fail(e, ("price went up to %s"):format(AX.Money(total)))
    return Progress()
  end
  e.quote, e.state, e.at = total, "confirm", GetTime()
  Progress()
end)

AX.On("COMMODITY_PRICE_UNAVAILABLE", function()
  local e = run.mode == "buy" and run.cur
  if e and e.state == "price" then
    Fail(e, "those listings are gone")
    Progress()
  end
end)

local function Bought(e)
  e.state = "done"
  e.quote = e.quote or e.total
  Got(e.id, e.q)
  if run.cur == e then
    run.cur = nil
  end
  Progress()
end

AX.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  local e = run.mode == "buy" and run.cur
  if e and e.state == "buying" then
    Bought(e)
  end
end)

AX.On("COMMODITY_PURCHASE_FAILED", function()
  local e = run.mode == "buy" and run.cur
  if e and (e.state == "buying" or e.state == "price" or e.state == "confirm") then
    Fail(e, "purchase failed (someone was faster?)")
    Progress()
  end
end)

AX.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  if run.mode ~= "buy" then
    return
  end
  for _, e in ipairs(run.list) do
    if not e.commodity and e.state == "buying" and e.auctionID == auctionID then
      return Bought(e)
    end
  end
end)

-- the game said no to something: the commodity on its way, else the oldest listing bought
AX.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if run.mode ~= "buy" then
    return
  end
  local e = run.cur and (run.cur.state == "price" or run.cur.state == "buying") and run.cur
  if not e then
    for _, x in ipairs(run.list) do
      if not x.commodity and x.state == "buying" and (not e or x.at < e.at) then
        e = x
      end
    end
  end
  if e then
    Fail(e, "the auction house said no")
    Progress()
  end
end)

---------------------------------------------------------------------------
-- Buy next (one item, one step per click) and its events
---------------------------------------------------------------------------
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
    return Reset(("%s: price went up to %s, cancelled."):format(AX.ItemName(buy.id), AX.Money(total)))
  end
  p.total = total
  buy.phase, buy.at = "confirm", GetTime()
  Say(("Confirm: %d x %s for %s%s. Press to confirm."):format(p.q, AX.ItemName(buy.id), AX.Money(total), Over(p)))
end)

AX.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  if buy.phase == "buying" and buy.plan and buy.plan.commodity then
    Got(buy.id, buy.plan.q)
    Reset("Bought.")
  end
end)

AX.On("COMMODITY_PURCHASE_FAILED", function()
  if buy.phase == "buying" or buy.phase == "price" or buy.phase == "confirm" then
    Reset("Purchase failed (someone else was faster?).")
  end
end)

AX.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  if buy.phase == "buying" and buy.plan and buy.plan.auctionID == auctionID then
    Got(buy.id, buy.plan.q)
    Reset("Bought.")
  end
end)

AX.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if buy.phase then
    Reset("The auction house said no.")
  end
end)

AX.On("AUCTION_HOUSE_CLOSED", function()
  buy.directFor = nil
  if buy.phase == "price" or buy.phase == "confirm" then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  Reset()
  if run.mode then
    RunEnd()
  end
end)

-- Buy next's button: one step of one item per click.
function AX.CartStep()
  if not AHOpen() then
    return Say("Open the auction house first.")
  end
  if run.mode then
    return Say("Buy all is running: press Buy all for its next step.")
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
    return Say(("Buying %d x %s for %s..."):format(p.q, PlanName(id, p), AX.Money(p.total)))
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

-- The Buy all button, its key binding and /ax buy. First press: check every price
-- (searches only, paced). Then Yes (the prompt, or this press again) and one press per
-- purchase step after that.
function AX.CartBuyAll()
  if not AHOpen() then
    return Say("Open the auction house first.")
  end
  if run.mode == "check" then
    return Say("Checking prices... the prompt comes when every item is checked.")
  end
  if run.mode == "ask" then
    return AX.CartYes()
  end
  if run.mode == "buy" then
    if run.at and GetTime() - run.at > RUN_IDLE then
      RunEnd() -- prices checked too long ago: check again
    else
      run.at = GetTime()
      return Fire()
    end
  end
  if AX.IsWatchRunning and AX.IsWatchRunning() then
    return Say("A watch scan is running. Wait for it or Stop it, then Buy all.")
  end
  if buy.phase then
    if buy.phase == "price" or buy.phase == "confirm" then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    end
    Reset()
  end
  run.at = GetTime()
  StartCheck()
end

-- The mouse wheel over Buy all: a press, but only once Yes was given (never a yes itself).
function AX.CartWheel()
  if run.mode == "buy" then
    return AX.CartBuyAll()
  end
end

-- key binding (Bindings.xml): Key Bindings > AddOns > AuctionX
BINDING_HEADER_AUCTIONX = "AuctionX"
BINDING_NAME_AUCTIONX_BUYALL = "Cart: Buy all (check, Yes, then one purchase per press)"
function AuctionX_BuyAll()
  AX.CartBuyAll()
end

local function BuyAllText()
  local m = run.mode
  if m == "check" then
    return ("|cffffd100Checking prices (%d of %d)...|r"):format(math.min(run.n, run.n - #run.todo + 1), run.n)
  elseif m == "ask" then
    return ("|cff66ff66Yes: buy all for %s|r"):format(AX.Money(run.total))
  elseif m == "buy" then
    local cur = run.cur
    if cur and cur.state == "confirm" then
      return ("|cff66ff66Buy %d x %s|r"):format(cur.q, AX.ItemName(cur.id))
    end
    for _, e in ipairs(run.list) do
      if not e.state and (not e.commodity or not cur) then
        return ("|cff66ff66Next: %s|r"):format(AX.ItemName(e.id))
      end
    end
    return "|cffffd100Waiting for the server...|r"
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
    if left > 0 then
      -- What filling it costs: every unit left, cheapest listings first, over market too (Buy all
      -- buys those as well, a round at a time). Units the ladder doesn't cover (fewer listed, or a
      -- TSM fallback that only knows the auction count) are priced at the dearest unit seen, else market.
      local n, cost, at, last = 0, 0, 0, nil
      for _, t in ipairs(tiers) do
        if n >= left then
          break
        end
        local take = math.max(0, math.min(left - n, t[2] - (t[3] or 0))) -- not your own listings
        if take > 0 then
          n, cost, last = n + take, cost + take * t[1], t[1]
          if r.max and t[1] <= r.max then
            at = at + take
          end
        end
      end
      local p = last or r.max
      if n < left and p then
        cost = cost + (left - n) * p
      end
      if n > 0 or p then
        r.cost, r.atMarket, r.overMarket, r.listed = cost, at, n - at, n
        total = total + cost
      end
    end
    local runWhy = RunStatus(id)
    if left == 0 then
      r.why = "|cff66ff66filled|r"
    elseif runWhy then
      r.why = runWhy
    elseif buy.id == id and buy.phase then
      r.why = "|cffffd100" .. buy.phase .. "|r"
    elseif c.why then
      r.why = "|cffff9933" .. c.why .. "|r"
    elseif not r.max then
      r.why = "|cffff6666no market price|r"
    elseif (r.overMarket or 0) > 0 then
      r.why = ("|cffff9933~%d at market, %d over|r"):format(r.atMarket, r.overMarket)
    elseif r.listed and r.listed < left then
      r.why = ("|cffff9933only ~%d listed|r"):format(r.listed)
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
  p.boxes = K.Boxes(p, top, { "Items in cart", "Still to buy", "Est. cost to fill", "Your gold" })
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
    if run.mode then
      RunEnd()
    end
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
      "First press: checks the price of everything in the cart, then asks once: buy it all for this total? "
        .. "Yes buys the first purchase. The game takes one purchase step per click or key press, so after that each press "
        .. "(or mouse wheel notch over this button) does the next one at once, without waiting for the last to land. "
        .. "Bind a key: Key Bindings > AddOns > AuctionX, or macro /ax buy.",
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
  -- a wheel notch counts as a press: after Yes, spin it to buy one purchase per notch
  p.buyAll:EnableMouseWheel(true)
  p.buyAll:SetScript("OnMouseWheel", function()
    AX.CartWheel()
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
    "Tick items or materials on any list, then Add to cart. Buy all checks every price, asks once for the total, then buys "
      .. "everything at or below its usual price (your price history, else TSM's market value): one purchase per press or wheel notch "
      .. "(key binding or /ax buy works too). Buy next steps one item by hand. Click a row: its chart. "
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
