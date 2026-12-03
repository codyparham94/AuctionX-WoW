-- AuctionX Post: what you can post from your bags and the one-click post step behind
-- the terminal's "Post from bags" page (Terminal/UI/PostBags.lua draws it). Tick items,
-- pick a duration, and each click of Post posts one ticked item at the lowest price
-- someone else lists it for now (AX.BagPostPrice).
-- Post all (asked for by the player, like other addons): one click posts the first
-- ticked item, then the rest follow one every POST_GAP seconds until done, the AH
-- closes, a post needs a confirm click, or Post is clicked again (Stop). If the game
-- blocks posting outside a click (ADDON_ACTION_BLOCKED/FORBIDDEN, or a post that
-- never lands), the batch stops and each click posts one item again.
local _, AX = ...

local POST_WAIT = 4 -- seconds a post may take before the next click is allowed anyway
local POST_GAP = 2 -- seconds between posts in Post all (the server's own pace is ~1/s)

local P = { items = {}, ticked = {}, msg = "", batch = false, blocked = false } -- items: { id, count, locs = { {bag, slot, count} }, unit, commodity }
AX.Post = P
local posting -- { id, at, confirm = fn } while a post is on its way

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

-- Everything in the bags that can go on the auction house, grouped by item.
function AX.BagItems()
  local byId, list = {}, {}
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = info and info.itemID
      if id and not info.isBound then
        local loc = Loc(bag, slot)
        local ok, valid = true, true
        if loc and C_AuctionHouse.IsSellItemValid then
          ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
        end
        if not ok or valid then
          local e = byId[id]
          if not e then
            if info.hyperlink then
              AX.NoteItem(id, info.hyperlink:match("%[(.-)%]"))
            end
            local stack = select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
            e =
              { id = id, count = 0, locs = {}, unit = AX.BagPostPrice(id), commodity = loc and IsCommodity(loc, stack) or (stack or 1) > 1 }
            byId[id] = e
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
    return AX.ItemName(a.id) < AX.ItemName(b.id)
  end)
  return list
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

-- The page redraws through P.onChange (set by the terminal page).
local function Changed()
  if P.onChange then
    P.onChange()
  end
end

local function Say(text)
  P.msg = text or ""
  Changed()
end

-- The deposit for posting e (what one post of it puts up) for dur: the game's own
-- figure, or nil when the client can't say.
function AX.PostDeposit(e, dur)
  local ca = C_AuctionHouse
  local l = e.locs and e.locs[1]
  local qty = e.commodity and e.count or (l and l.count) or e.count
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

function P.Next()
  for _, e in ipairs(P.items) do
    if P.ticked[e.id] and e.unit then
      return e
    end
  end
end

function P.Confirming()
  return posting and posting.confirm and true or false
end

function P.Rebuild()
  P.items = AX.BagItems()
  local have = {}
  for _, e in ipairs(P.items) do
    have[e.id] = true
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

-- the next post of a running Post all, once the last one has landed
local function BatchNext()
  if not P.batch then
    return
  end
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return StopBatch()
  end
  if P.pending then
    if GetTime() - P.pending < POST_WAIT then
      return C_Timer.After(0.5, BatchNext)
    end
    -- nothing posted from the timer: this client wants a click for each post
    P.blocked = true
    return StopBatch("The game only posts inside a click here: click Post once per item.")
  end
  if posting and not posting.confirm and GetTime() - posting.at < POST_WAIT then
    return C_Timer.After(0.5, BatchNext) -- the bags haven't caught up yet
  end
  if not P.Next() then
    return StopBatch("Post all done.")
  end
  AX.PostStep(true)
end

-- The Post button: Post all (or Stop while it runs); once the game has blocked
-- timed posts, one post per click.
function AX.PostClick()
  if P.batch then
    return StopBatch("Post all stopped.")
  end
  if not P.blocked and P.Next() and not P.Confirming() then
    P.batch = true
  end
  AX.PostStep()
end

local function Blocked(addon)
  if P.batch and (addon == nil or addon == "AuctionX") then
    P.blocked = true
    StopBatch("The game blocked posting outside a click: click Post once per item.")
  end
end
AX.On("ADDON_ACTION_BLOCKED", Blocked)
AX.On("ADDON_ACTION_FORBIDDEN", Blocked)

-- One post step: from the Post button (AX.PostClick), or timed in Post all.
function AX.PostStep(timed)
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return Say("Open the auction house first.")
  end
  local now = GetTime()
  if posting and now - posting.at < POST_WAIT and not posting.confirm then
    return Say("Waiting for the server...")
  end
  if posting and posting.confirm then
    local fn = posting.confirm
    posting = { id = posting.id, at = now }
    local ok = pcall(fn)
    return Say(ok and "Confirmed." or "|cffff6666The confirm did not go through.|r")
  end
  posting = nil
  local e = P.Next()
  if not e then
    P.batch = false
    return Say("Nothing ticked to post.")
  end
  local dur = Settings().postDuration
  local l = e.locs[1]
  local loc = Loc(l.bag, l.slot)
  if not loc then
    return Say("|cffff6666This client has no ItemLocation: cannot post.|r")
  end
  local qty = e.commodity and e.count or l.count
  -- the deposit comes out of your gold when you post: without it the game refuses
  local dep = AX.PostDeposit(e, dur)
  if dep and dep > GetMoney() then
    P.batch = false
    return Say(
      ("|cffff6666Not enough gold for the deposit on %s: %s, you have %s.|r"):format(AX.ItemName(e.id), AX.Money(dep), AX.Money(GetMoney()))
    )
  end
  local ok, res
  if e.commodity then
    ok, res = pcall(C_AuctionHouse.PostCommodity, loc, dur, qty, e.unit)
  else
    -- buyout of the whole stack; no bid
    ok, res = pcall(C_AuctionHouse.PostItem, loc, dur, qty, nil, e.unit * qty)
  end
  if not ok then
    P.batch = false
    if timed then
      P.blocked = true
    end
    return Say("|cffff6666Post failed: " .. tostring(res) .. "|r")
  end
  posting = { id = e.id, at = now, qty = qty, unit = e.unit, dur = dur, untick = e.commodity or #e.locs == 1 }
  if res == true then
    -- the client wants a second click to confirm (price far from the usual one)
    local confirm = e.commodity and C_AuctionHouse.ConfirmPostCommodity or C_AuctionHouse.ConfirmPostItem
    if confirm then
      posting.confirm = function()
        if e.commodity then
          confirm(loc, dur, qty, e.unit)
        else
          confirm(loc, dur, qty, nil, e.unit * qty)
        end
      end
      P.batch = false
      return Say(
        ("The auction house asks to confirm %d x %s at %s. Click again to confirm."):format(qty, AX.ItemName(e.id), AX.Money(e.unit))
      )
    end
  end
  -- counted as posted only when the game says the auction was created (Created below)
  if timed then
    P.pending = now
  end
  Say(("Posting %d x %s..."):format(qty, AX.ItemName(e.id)))
  if P.batch then
    C_Timer.After(POST_GAP, BatchNext)
  end
end

-- /ax post: the terminal's Post from bags page
function AX.TogglePost()
  if AX.Terminal and AX.Terminal.UI then
    AX.Terminal.UI:Show("post")
  end
end

-- the auction is up: now it counts
local function Created()
  P.pending = nil
  local p = posting
  if p and not p.confirm then
    posting = nil
    if p.untick then
      P.ticked[p.id] = nil
    end
    AX.Print(("posted %d x %s at %s each (%s)."):format(p.qty or 0, AX.ItemName(p.id), AX.Money(p.unit or 0), P.DurationLabel(p.dur or 1)))
    Say(
      ("Posted %d x %s.%s"):format(
        p.qty or 0,
        AX.ItemName(p.id),
        P.batch and (" Next in %ds..."):format(POST_GAP) or " Click Post for the next one."
      )
    )
  end
  P.Rebuild()
end

-- the game said no (not enough gold for the deposit, and the like) while a post was on its way
local function Refused(_, msg)
  if posting and not posting.confirm and GetTime() - posting.at < POST_WAIT then
    local id = posting.id
    posting, P.pending, P.batch = nil, nil, false
    Say(("|cffff6666Not posted: %s (%s).|r"):format(AX.ItemName(id), tostring(msg or "the auction house said no")))
  end
end
AX.On("UI_ERROR_MESSAGE", Refused)
AX.On("AUCTION_HOUSE_SHOW_ERROR", Refused)

local function Settle()
  P.Rebuild()
end
AX.On("AUCTION_HOUSE_SHOW", function()
  posting = nil
  P.batch, P.pending = false, nil
  P.Rebuild()
end)
AX.On("BAG_UPDATE_DELAYED", Settle)
AX.On("AUCTION_HOUSE_AUCTION_CREATED", Created)
