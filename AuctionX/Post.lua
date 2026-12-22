-- AuctionX Post: what you can post from your bags and the one-click post step behind
-- the terminal's "Post from bags" page (Terminal/UI/PostBags.lua draws it). Tick items,
-- pick a duration and click Post: ticked items go up at the lowest price someone else
-- lists them for now (AX.BagPostPrice).
-- Post all (asked for by the player, like other addons): one click posts the first
-- ticked item, then the rest follow one every POST_GAP seconds until done, the AH
-- closes, a post needs a confirm click, or Post is clicked again (Stop). If the game
-- blocks posting outside a click (ADDON_ACTION_BLOCKED/FORBIDDEN, or a post that
-- never lands), the batch stops and each click posts the next item at once, without
-- waiting for the last one to land (3.8.0). That is saved (settings.postClickOnly), so
-- later sessions skip the timer attempt. The mouse wheel over Post and the "Post next"
-- key binding post one item per notch / press too.
local _, AX = ...

local POST_WAIT = 4 -- seconds a timed post may take to land before Post all gives up on timers
local POST_GAP = 2 -- seconds between posts in Post all (the server's own pace is ~1/s)

local P = { items = {}, ticked = {}, msg = "", batch = false, blocked = false } -- items: { id, count, locs = { {bag, slot, count} }, unit, commodity }
AX.Post = P

local function Settings()
  local s = AX.db.settings
  s.postDuration = s.postDuration or 3
  return s
end

-- Post price: the usual price (our own history, else TSM market) in whole copper, at least 1c. (2.6.0 rounded to
-- whole silver, which posted a 25c item at 1s; this auction house takes copper.)
function AX.PostAt(id)
  local p = AX.Usual(id)
  if not p then
    return nil
  end
  return math.max(1, math.floor(p + 0.5))
end

-- What "Post next" asks: the lowest current listing by someone else (a fresh scan,
local FRESH = 2 * 3600 -- a search is "now" for 2 hours

-- Lowest unit price listed by someone else, and where it came from.
function AX.LowestOther(id, now)
  local l = AX.latest[id]
  if l and (now or time()) - l.t < FRESH then
    if l.gone then
      return nil -- just looked: none listed
    end
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
  local mn = AX.TSM("dbminbuyout", id)
  if mn then
    return mn, "TSM"
  end
  if l then
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
end

-- else TSM min buyout, else an older scan), else the market price.
function AX.BagPostPrice(id)
  local p = AX.LowestOther and AX.LowestOther(id)
  if not p then
    return AX.PostAt(id)
  end
  return math.max(1, math.floor(p + 0.5))
end

-- Gear with a random suffix is priced by its own suffix: the lowest someone else asks for
-- that suffix (a search or full scan of the last 2 hours), else what the suffix usually goes
-- for (its daily median, else its last scan price). An item id's price mixes every suffix,
-- so it's only used for a suffix never seen before.
-- Returns the price each and the suffix's usual price (nil when not known).
function AX.SuffixPrice(id, suffix, now)
  now = now or time()
  local T = AX.Terminal
  local realm = T and T.db and T.Suffix and T:Market(T.ahMarket or "home")
  local variants = realm and T.Suffix:Variants(realm, id)
  local v = variants and variants[suffix]
  local usual = v and (T.Suffix:Value(v, now) or v.mkt)
  local live, low = AX.suffixLive[id], nil
  if live and now - live.t < FRESH and live.t >= (v and v.seen or 0) then
    low = live.by[suffix]
  elseif v and (v.qty or 0) > 0 and now - (v.seen or 0) < FRESH then
    low = v.min
  end
  local unit = low or usual
  if not unit then
    return AX.BagPostPrice(id), nil
  end
  return math.max(1, math.floor(unit + 0.5)), usual
end

-- What a bag entry is ticked and posted by: its item id, or "id:suffix" for suffixed gear.
local function EntryKey(e)
  return e.key or e.id
end
function P.Name(e)
  return e.name or AX.ItemName(e.id)
end

local function Loc(bag, slot)
  return ItemLocation and ItemLocation:CreateFromBagAndSlot(bag, slot)
end

local function IsCommodity(loc, stack)
  local ok, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc)
  local E = Enum.ItemCommodityStatus
  if ok and status and E and status ~= E.Unknown then
    return status == E.Commodity
  end
  return (stack or 1) > 1
end

-- Items left out because the client hadn't loaded them yet: IsSellItemValid says no
-- until it has, which dropped items from Post from bags until a few refreshes later
-- (3.20.28). Their data is asked for once and the list rebuilt when it arrives.
P.loading = {}
P.damaged = {} -- left out until repaired: [itemID] = count (AX.BagItems)
local function NotLoaded(id)
  local C = C_Item
  if not (C and C.IsItemDataCachedByID) then
    return false
  end
  if C.IsItemDataCachedByID(id) then
    return false
  end
  if not P.loading[id] and C.RequestLoadItemDataByID then
    P.loading[id] = true
    C.RequestLoadItemDataByID(id)
  end
  return true
end

-- the last bag: the backpack, the bag slots and (on clients with one) the reagent bag
function AX.LastBag()
  return (NUM_BAG_SLOTS or 4) + (_G.NUM_REAGENTBAG_SLOTS or 0)
end

-- below full durability: the game won't auction it until it's repaired
local function Damaged(bag, slot)
  local get = C_Container.GetContainerItemDurability
  if not get then
    return false
  end
  local cur, max = get(bag, slot)
  return cur ~= nil and max ~= nil and cur < max
end

-- Everything in the bags that can go on the auction house, grouped by item. Second value:
-- how many of each item were left out for being damaged ({ [itemID] = count }).
function AX.BagItems()
  local byId, list, damaged = {}, {}, {}
  for bag = 0, AX.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = info and info.itemID
      -- (3.20.29, the user's ask: junk, poor quality grey items, is left out)
      if id and not info.isBound and info.quality ~= 0 then
        local loc = Loc(bag, slot)
        local ok, valid = true, true
        if loc and C_AuctionHouse.IsSellItemValid then
          ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
        end
        -- (not loaded yet: kept for now, checked again once it is)
        if ok and not valid and NotLoaded(id) then
          valid = true
        end
        if ok and not valid and Damaged(bag, slot) then
          damaged[id] = (damaged[id] or 0) + (info.stackCount or 1)
        end
        if not ok or valid then
          local T = AX.Terminal
          local suffix = T and T.Suffix and T.Suffix.SuffixOf(info.hyperlink)
          local key = suffix and (id .. ":" .. suffix) or id
          local e = byId[key]
          if not e then
            local name = info.hyperlink and info.hyperlink:match("%[(.-)%]")
            if name and not suffix then
              AX.NoteItem(id, name)
            end
            local stack = select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
            e =
              { id = id, count = 0, locs = {}, unit = AX.BagPostPrice(id), commodity = loc and IsCommodity(loc, stack) or (stack or 1) > 1 }
            e.key = key
            if suffix then
              e.suffix, e.link, e.name = suffix, info.hyperlink, name
              e.unit, e.usual = AX.SuffixPrice(id, suffix)
            end
            byId[key] = e
            list[#list + 1] = e
          end
          e.count = e.count + (info.stackCount or 1)
          e.locs[#e.locs + 1] = { bag = bag, slot = slot, count = info.stackCount or 1 }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local va, vb = (a.unit or 0) * a.count, (b.unit or 0) * b.count
    if va ~= vb then
      return va > vb
    end
    return P.Name(a) < P.Name(b)
  end)
  return list, damaged
end

local FALLBACK = { "2h", "8h", "24h" }
function P.DurationLabel(i)
  local g = _G["AUCTION_DURATION_" .. ({ "ONE", "TWO", "THREE" })[i]]
  local h = type(g) == "string" and g:match("(%d+)")
  return h and (h .. "h") or FALLBACK[i]
end

function P.Duration(d)
  if d then
    Settings().postDuration = d
  end
  return Settings().postDuration
end

-- The page redraws through P.onChange (set by the terminal page), the Chart's Sell panel
-- through P.onSellChange.
local function Changed()
  if P.onChange then
    P.onChange()
  end
  if P.onSellChange then
    P.onSellChange() -- the Chart page's Sell panel
  end
end

local function Say(text)
  P.msg = text or ""
  Changed()
end

-- Items that don't stack, more than one of them: the game posts them all from one call
-- (PostItem with quantity n, one auction each at the buyout given, "multisell").
local function Singles(e)
  if e.commodity or #e.locs < 2 then
    return false
  end
  for _, l in ipairs(e.locs) do
    if (l.count or 1) ~= 1 then
      return false
    end
  end
  return true
end

-- How many of e's single items one call from slot l can post: the bags can hold the same
-- item with different suffixes, and one call only takes copies of the one in the slot.
local function MultiCount(e, l)
  local n, loc = #e.locs, Loc(l.bag, l.slot)
  if loc and C_AuctionHouse.GetAvailablePostCount then
    local ok, have = pcall(C_AuctionHouse.GetAvailablePostCount, loc)
    if ok and type(have) == "number" and have >= 1 then
      n = math.min(n, have)
    end
  end
  return n
end

-- The deposit for posting e (what one post of it puts up, or qty of it) for dur: the
-- game's own figure, or nil when the client can't say.
function AX.PostDeposit(e, dur, qty)
  local ca = C_AuctionHouse
  local l = e.locs and e.locs[1]
  qty = qty or (e.commodity or Singles(e)) and e.count or (l and l.count) or e.count
  local ok, dep
  if e.commodity and ca.CalculateCommodityDeposit then
    ok, dep = pcall(ca.CalculateCommodityDeposit, e.id, dur, qty)
  elseif not e.commodity and ca.CalculateItemDeposit and l then
    local loc = Loc(l.bag, l.slot)
    if loc then
      ok, dep = pcall(ca.CalculateItemDeposit, loc, dur, qty)
    end
  end
  return ok and type(dep) == "number" and dep or nil
end

-- Posts sent and not yet answered, oldest first: { id, item = EntryKey, name, key = bag slot,
-- qty, unit, dur, at, untick }.
-- Each click posts the next ticked stack that isn't already on its way, so clicks never
-- wait for the server (2.x waited up to POST_WAIT between clicks).
local inflight = {}
P.inflight = inflight
local POST_LOST = 10 -- seconds: a post with no answer by then is dropped, so the item can be posted again

local function Key(l)
  return l.bag .. ":" .. l.slot
end

local function Prune(now)
  now = now or GetTime()
  for i = #inflight, 1, -1 do
    local f = inflight[i]
    -- a multisell still creating auctions gets 2 s per auction to go
    if now - f.at > POST_LOST + (f.left or 0) * 2 then
      table.remove(inflight, i)
    end
  end
end

local function Sent(id, key)
  for _, f in ipairs(inflight) do
    if f.item == id and (key == nil or f.key == nil or f.key == key) then
      return true
    end
  end
  return false
end

-- The next ticked item with a price and the bag slot to post from, skipping posts on their
-- way; third value true when all of it goes up in one multisell call.
function P.Next()
  Prune()
  for _, e in ipairs(P.items) do
    if P.ticked[EntryKey(e)] and e.unit then
      if e.commodity or Singles(e) then
        if not Sent(EntryKey(e)) and e.locs[1] then
          return e, e.locs[1], not e.commodity
        end
      else
        for _, l in ipairs(e.locs) do
          if not Sent(EntryKey(e), Key(l)) then
            return e, l
          end
        end
      end
    end
  end
end

-- ticked items (with a price) still to post
function P.Left()
  local n = 0
  for _, e in ipairs(P.items) do
    if P.ticked[EntryKey(e)] and e.unit then
      for _, l in ipairs(e.locs) do
        if not Sent(EntryKey(e), not e.commodity and Key(l) or nil) then
          n = n + 1
          break
        end
      end
    end
  end
  return n
end

function P.Confirming()
  return P.confirm and true or false
end

-- Posting from timers works on this client unless the game has said otherwise (saved, so
-- a later session doesn't spend its first click finding out again).
function P.ClickOnly()
  return P.blocked or Settings().postClickOnly or false
end

function P.Rebuild()
  P.stale, P.built = nil, true
  P.items, P.damaged = AX.BagItems()
  local have = {}
  for _, e in ipairs(P.items) do
    have[EntryKey(e)] = true
  end
  for id in pairs(P.ticked) do
    if not have[id] then
      P.ticked[id] = nil
    end
  end
  Changed()
end

local function StopBatch(why)
  P.batch, P.pending = false, nil
  if why then
    Say(why)
  else
    Changed()
  end
end

-- from now on (and in later sessions) each click posts one
local function ClickOnly(why, sure)
  P.blocked = true
  local s = Settings()
  s.postTimerMisses = (s.postTimerMisses or 0) + 1
  if sure or s.postTimerMisses >= 2 then
    s.postClickOnly = true
  end
  StopBatch(why)
end

-- the next post of a running Post all, once the last one has landed. Each Post all has its
-- own number, so a timer left from one that was stopped does nothing in the next.
local BatchNext
local function BatchIn(delay)
  local run = P.run
  C_Timer.After(delay, function()
    if P.run == run then
      BatchNext()
    end
  end)
end
function BatchNext()
  if not P.batch then
    return
  end
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return StopBatch()
  end
  if P.pending then
    if GetTime() - P.pending < POST_WAIT then
      return BatchIn(0.5)
    end
    -- nothing posted from the timer: this client wants a click for each post
    return ClickOnly("The game only posts inside a click here: each click on Post posts the next item.")
  end
  if not P.Next() then
    -- part of an item is going up (see MultiCount): the rest follows once it has landed
    for _, f in ipairs(inflight) do
      if f.part then
        return BatchIn(0.5)
      end
    end
    return StopBatch("Post all done.")
  end
  AX.PostStep(true)
end

-- The Post button. Where the game posts from a timer: Post all (Stop while it runs).
-- Where it doesn't: every click posts the next ticked item straight away.
function AX.PostClick()
  if P.batch then
    return StopBatch("Post all stopped.")
  end
  if not P.ClickOnly() and P.Next() and not P.Confirming() then
    P.batch = true
    P.run = (P.run or 0) + 1
  end
  AX.PostStep()
end

-- The mouse wheel over Post and the "Post next" key binding: one post, never a batch.
function AX.PostNext()
  if P.batch then
    return
  end
  AX.PostStep()
end

local function Blocked(addon)
  if P.batch and (addon == nil or addon == "AuctionX") then
    ClickOnly("The game blocked posting outside a click: each click on Post posts the next item.", true)
  end
end
AX.On("ADDON_ACTION_BLOCKED", Blocked)
AX.On("ADDON_ACTION_FORBIDDEN", Blocked)

-- Sends one post of qty from bag slot l of entry e at unit each: the deposit check, the
-- call, a confirm request (parked in P.confirm) or the post put in flight. custom posts
-- (Custom sell) never untick. multi: qty single items in one PostItem call (buyout is per
-- auction, so unit). True when the post went out.
local function Send(e, l, qty, unit, dur, timed, custom, multi)
  local loc = Loc(l.bag, l.slot)
  if not loc then
    Say("|cffff6666This client has no ItemLocation: cannot post.|r")
    return false
  end
  -- the deposit comes out of your gold when you post: without it the game refuses
  local dep = AX.PostDeposit(e, dur, qty)
  if dep and dep > GetMoney() then
    P.batch = false
    Say(("|cffff6666Not enough gold for the deposit on %s: %s, you have %s.|r"):format(P.Name(e), AX.Money(dep), AX.Money(GetMoney())))
    return false
  end
  local ok, res
  if e.commodity then
    ok, res = pcall(C_AuctionHouse.PostCommodity, loc, dur, qty, unit)
  else
    -- buyout of the whole stack; no bid
    ok, res = pcall(C_AuctionHouse.PostItem, loc, dur, qty, nil, multi and unit or unit * qty)
  end
  if not ok then
    P.batch = false
    if timed then
      P.blocked = true
    end
    Say("|cffff6666Post failed: " .. tostring(res) .. "|r")
    return false
  end
  local f = { id = e.id, item = EntryKey(e), name = P.Name(e), at = GetTime(), qty = qty, unit = unit, dur = dur }
  f.key = not (e.commodity or multi) and Key(l) or nil
  if multi and qty > 1 then
    f.left = qty -- auctions still to be created by this one call
  end
  -- the item comes off the list once its last stack is on its way
  f.part = not custom and multi and qty < #e.locs
  f.untick = not custom and (e.commodity or multi and not f.part)
  if not custom and not f.untick and not f.part then
    f.untick = true
    for _, o in ipairs(e.locs) do
      if o ~= l and not Sent(EntryKey(e), Key(o)) then
        f.untick = false
      end
    end
  end
  if res == true then
    -- the client wants a second click to confirm (price far from the usual one)
    local confirm = e.commodity and C_AuctionHouse.ConfirmPostCommodity or C_AuctionHouse.ConfirmPostItem
    if confirm then
      f.fn = function()
        if e.commodity then
          confirm(loc, dur, qty, unit)
        else
          confirm(loc, dur, qty, nil, multi and unit or unit * qty)
        end
      end
      P.confirm = f
      P.batch = false
      Say(("The auction house asks to confirm %d x %s at %s. Click again to confirm."):format(qty, P.Name(e), AX.Money(unit)))
      return true
    end
  end
  -- counted as posted only when the game says the auction was created (Created below)
  inflight[#inflight + 1] = f
  if timed then
    P.pending = f.at
  end
  Say(("Posting %d x %s..."):format(qty, P.Name(e)))
  if P.batch then
    BatchIn(POST_GAP)
  end
  return true
end

-- One post step: from the Post button (AX.PostClick), or timed in Post all.
function AX.PostStep(timed)
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return Say("Open the auction house first.")
  end
  local now = GetTime()
  local c = P.confirm
  if c then
    P.confirm = nil
    local ok = pcall(c.fn)
    if ok then
      c.fn, c.at = nil, now
      inflight[#inflight + 1] = c
    end
    return Say(ok and "Confirmed." or "|cffff6666The confirm did not go through.|r")
  end
  local e, l, multi = P.Next()
  if not e then
    P.batch = false
    return Say(#inflight > 0 and "All ticked items sent, waiting for the auction house..." or "Nothing ticked to post.")
  end
  local dur = Settings().postDuration
  Send(e, l, e.commodity and e.count or multi and MultiCount(e, l) or l.count, e.unit, dur, timed, false, multi)
end

-- Custom sell (a row's Sell button on Post from bags): post qty of an entry (its e.key: the
-- item id, or "id:suffix") at unit each
-- for dur. Commodities go up in one post; other items one stack per press (a stack
-- bigger than what is left posts only what is left). Returns how many went out (0 if
-- none); a pending confirm is confirmed instead.
function AX.PostCustom(id, qty, unit, dur)
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    Say("Open the auction house first.")
    return 0
  end
  if P.confirm then
    AX.PostStep()
    return 0
  end
  P.batch = false
  unit = math.max(1, math.floor((unit or 0) + 0.5))
  qty = math.floor(qty or 0)
  local e
  for _, o in ipairs(P.items) do
    if EntryKey(o) == id then
      e = o
    end
  end
  if not e or qty < 1 then
    Say(e and "Pick a quantity of at least 1." or "That item isn't in your bags any more.")
    return 0
  end
  dur = dur or Settings().postDuration
  if e.commodity then
    if Sent(EntryKey(e)) then
      Say("Still waiting for the last post of this item...")
      return 0
    end
    qty = math.min(qty, e.count)
    return Send(e, e.locs[1], qty, unit, dur, false, true) and qty or 0
  end
  if Singles(e) then
    if Sent(EntryKey(e)) then
      Say("Still waiting for the last post of this item...")
      return 0
    end
    qty = math.min(qty, MultiCount(e, e.locs[1]))
    return Send(e, e.locs[1], qty, unit, dur, false, true, qty > 1) and qty or 0
  end
  for _, l in ipairs(e.locs) do
    if not Sent(EntryKey(e), Key(l)) then
      local q = math.min(qty, l.count)
      return Send(e, l, q, unit, dur, false, true) and q or 0
    end
  end
  Say("Every stack of this item is already on its way.")
  return 0
end

BINDING_NAME_AUCTIONX_POSTNEXT = "Post from bags: post next (one per press)"
function AuctionX_PostNext()
  AX.PostNext()
end

-- /ax post: the terminal's Post from bags page
function AX.TogglePost()
  if AX.Terminal and AX.Terminal.UI then
    AX.Terminal.UI:Show("post")
  end
end

-- the auction is up: now it counts (the oldest post on its way)
local function Finish()
  local p = table.remove(inflight, 1)
  if p then
    if p.untick then
      P.ticked[p.item or p.id] = nil
    end
    AX.Print(("posted %d x %s at %s each (%s)."):format(p.qty or 0, P.Name(p), AX.Money(p.unit or 0), P.DurationLabel(p.dur or 1)))
    local left = P.Left()
    Say(
      ("Posted %d x %s.%s"):format(
        p.qty or 0,
        P.Name(p),
        P.batch and (" Next in %ds..."):format(POST_GAP) or left > 0 and (" %d left: click Post."):format(left) or " All done."
      )
    )
  end
  P.Rebuild()
end

local function Created()
  P.pending = nil
  local p = inflight[1]
  -- a multisell: each auction it creates may say so; it is done when the last one is up
  if p and p.left then
    p.at = GetTime()
    if not p.ms then
      p.left = p.left - 1
    end
    if p.left > 0 then
      return P.Rebuild()
    end
  end
  Finish()
end

-- multisell progress (created of total); the absolute count wins over counting Created
AX.On("AUCTION_MULTISELL_UPDATE", function(created, total)
  local p = inflight[1]
  if p and p.left and created and total then
    p.ms, p.at = true, GetTime()
    p.left = total - created
    if p.left <= 0 then
      Finish()
    end
  end
end)

-- the game said no (not enough gold for the deposit, and the like) while a post was on its way
local function Refused(_, msg)
  local p = inflight[1]
  if p and GetTime() - p.at < POST_WAIT then
    table.remove(inflight, 1)
    P.pending, P.batch = nil, false
    Say(("|cffff6666Not posted: %s (%s).|r"):format(P.Name(p), tostring(msg or "the auction house said no")))
  end
end
AX.On("UI_ERROR_MESSAGE", Refused)
AX.On("AUCTION_HOUSE_SHOW_ERROR", Refused)
AX.On("AUCTION_MULTISELL_FAILURE", function()
  Refused(nil, "the auction house stopped part way")
end)

-- Bags change all the time out in the world (loot, quests, vendors) and pricing every
-- bag item each time was work for nothing: the list is only used at the AH or on the Post
-- from bags page, and both rebuild it when they open. Away from them it's just marked
-- stale (AuctionX 3.18.0).
local function AtAH()
  local T = AX.Terminal
  return (T and T.ahOpen) or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or false
end
local function Settle()
  if AtAH() or P.watching then
    P.Rebuild()
  else
    P.stale = true
  end
end
AX.On("AUCTION_HOUSE_SHOW", function()
  wipe(inflight)
  P.confirm, P.batch, P.pending = nil, false, nil
  P.Rebuild()
  -- the game can still be setting the AH up at SHOW (sell checks and commodity status
  -- not answering yet): one more look a moment later, so the list is right the first time
  C_Timer.After(1, function()
    if AtAH() then
      P.Rebuild()
    end
  end)
end)
AX.On("BAG_UPDATE_DELAYED", Settle)
-- an item the list was waiting on has loaded: list it properly (one rebuild per burst)
local reloadQueued = false
AX.On("ITEM_DATA_LOAD_RESULT", function(id)
  if not (id and P.loading[id]) then
    return
  end
  P.loading[id] = nil
  if reloadQueued then
    return
  end
  reloadQueued = true
  C_Timer.After(0.3, function()
    reloadQueued = false
    Settle()
  end)
end)
AX.On("AUCTION_HOUSE_AUCTION_CREATED", Created)
