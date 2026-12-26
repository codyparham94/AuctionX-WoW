-- AuctionX scans. Every server request here starts from a click (Full Scan,
-- Watch Scan). Results of searches made by the player or by other addons are
-- recorded passively, which costs nothing.
local _, AX = ...

local THROTTLE = 15 * 60 -- one ReplicateItems per 15 minutes, account-wide, shared by every addon
local SLICE_MS = 4
local WATCH_ITEM_TIMEOUT = 6
-- Watch scan pacing, kept well under what the Blizzard UI itself sends while browsing:
local WATCH_GAP = 2 -- seconds at least between two searches
local WATCH_GAP_MAX = 20 -- backoff ceiling after the server drops a message
local WATCH_MAX_DROPS = 3 -- stop the scan after this many drops
local WATCH_MAX_ITEMS = 150 -- per click

local ahOpen = false
AX.On("AUCTION_HOUSE_SHOW", function()
  ahOpen = true
end)

---------------------------------------------------------------------------
-- Full scan (ReplicateItems)
---------------------------------------------------------------------------
-- The newest ReplicateItems call any addon we know of has made. A call inside
-- the throttle is silently dropped by the server but still restarts nothing,
-- so we never send one while any of these says the window is closed.
function AX.LastReplicate()
  local t, by = AX.db.lastReplicate or 0, "AuctionX"
  local am = type(AuctionMasterDB) == "table"
    and type(AuctionMasterDB.global) == "table"
    and type(AuctionMasterDB.global.scan) == "table"
    and AuctionMasterDB.global.scan.data
  if type(am) == "table" and tonumber(am.lastScan) and am.lastScan > t then
    t, by = am.lastScan, "AuctionMaster"
  end
  return t, by
end

-- (3.25.1) A request counts as a full scan only once the auction house answers. Closing
-- the window first gives back the stamps from before it, so the next visit asks again
-- instead of counting down 15 minutes for a scan that never came. The server may still
-- have started its own 15 minutes at that request: db.replicateUnanswered keeps when it
-- was sent, and a next request that isn't answered either waits from there.
local pending -- the request waiting for its answer: { before = lastReplicate, at = first sent }

function AX.ReplicateSent()
  pending = pending or { before = AX.db.lastReplicate or 0, at = time() }
  AX.db.lastReplicate = time()
end

function AX.ReplicateAnswered()
  pending, AX.db.replicateUnanswered = nil, nil
end

-- The auction house closed with the request unanswered.
function AX.ReplicateClosed()
  if not pending then
    return
  end
  local first = AX.db.replicateUnanswered
  if not first or time() - first >= THROTTLE then
    AX.db.replicateUnanswered = pending.at
  end
  AX.db.lastReplicate = pending.before
  pending = nil
end

-- No answer with the auction house open the whole time.
function AX.ReplicateGaveUp()
  local first = AX.db.replicateUnanswered
  if first and time() - first < THROTTLE then
    AX.db.lastReplicate = first
  end
  pending, AX.db.replicateUnanswered = nil, nil
end

function AX.FullScanWait()
  return math.max(0, THROTTLE - (time() - AX.LastReplicate()))
end

-- One line for the Crafts window, whose ribbon redraws it every second. No
-- Refresh here: full-scan reading sets it every frame, and a Refresh re-prices tabs.
AX.status = ""
local function Status(s)
  AX.status = s
end

local reading, requested, capturedAt, readId = false, false, nil, 0

local function ReadReplicate(byUs)
  local n = C_AuctionHouse.GetNumReplicateItems()
  if not n or n == 0 then
    return
  end
  reading = true
  readId = readId + 1
  local id, i, ladders = readId, 0, {}
  local started = time()
  Status(("Reading full scan: 0 / %d"):format(n))
  local finish
  local function slice()
    if id ~= readId then
      return
    end
    local t0 = debugprofilestop()
    while i < n do
      local name, _, count, quality, _, _, _, _, _, buyout, _, _, _, _, _, _, itemId = C_AuctionHouse.GetReplicateItemInfo(i)
      i = i + 1
      if itemId and itemId > 0 and buyout and buyout > 0 and count and count > 0 then
        local unit = math.floor(buyout / count + 0.5)
        local l = ladders[itemId]
        if not l then
          l = {}
          ladders[itemId] = l
        end
        l[unit] = (l[unit] or 0) + count
        if name then
          AX.NoteItem(itemId, name, quality)
        end
      end
      if i % 200 == 0 and debugprofilestop() - t0 > SLICE_MS then
        Status(("Reading full scan: %d / %d"):format(i, n))
        C_Timer.After(0, slice)
        return
      end
    end
    -- (3.23.0) the ladders are written out in slices too: thousands of items in one
    -- go was the longest frame of a full scan
    local ids = {}
    for itemId in pairs(ladders) do
      ids[#ids + 1] = itemId
    end
    local items, count, k = {}, 0, 0
    local function encode()
      if id ~= readId then
        return
      end
      local e0 = debugprofilestop()
      while k < #ids do
        k = k + 1
        local itemId = ids[k]
        items[itemId] = AX.Encode(ladders[itemId])
        count = count + 1
        if k % 50 == 0 and debugprofilestop() - e0 > SLICE_MS then
          C_Timer.After(0, encode)
          return
        end
      end
      C_Timer.After(0, function()
        if id == readId then
          finish(items, count)
        end
      end)
    end
    encode()
  end
  finish = function(items, count)
    reading = false
    AX.StoreScan({ t = started, kind = "full", items = items, n = n, by = byUs and "AuctionX" or "other addon" })
    AX.LoadNames(items)
    Status(("Full scan done: %d auctions, %d items"):format(n, count))
    AX.Print(
      ("full scan stored: %d auctions, %d items%s. /reload to hand it to the parser."):format(
        n,
        count,
        byUs and "" or " (from another addon's scan)"
      )
    )
  end
  slice()
end

-- The replicate list leaves many names empty until the client caches the item.
-- Item data loads can go to the server, so they are paced gently (NAMES_PER_SEC)
-- and only one loader runs at a time; names are noted as they arrive.
local NAMES_PER_SEC = 10
local nameWanted, nameQueue, nameLoading = {}, {}, false
function AX.LoadNames(items)
  for id in pairs(items) do
    local it = AX.db.items[id]
    if not (it and it.n) and not nameWanted[id] then
      nameWanted[id] = true
      nameQueue[#nameQueue + 1] = id
    end
  end
  if nameLoading then
    return
  end
  nameLoading = true
  local function batch()
    for _ = 1, NAMES_PER_SEC do
      local id = table.remove(nameQueue)
      if not id then
        nameLoading = false
        return
      end
      C_Item.RequestLoadItemDataByID(id)
    end
    C_Timer.After(1, batch)
  end
  batch()
end
AX.On("ITEM_DATA_LOAD_RESULT", function(id, ok)
  if not nameWanted[id] then
    return
  end
  nameWanted[id] = nil
  if ok then
    AX.NoteItem(id, C_Item.GetItemNameByID(id))
  end
end)

-- Fires for our call and for any other addon's; the event repeats while the
-- client caches items, so one capture per throttle window.
AX.On("REPLICATE_ITEM_LIST_UPDATE", function()
  if reading or (C_AuctionHouse.GetNumReplicateItems() or 0) == 0 then
    return
  end
  AX.ReplicateAnswered()
  if capturedAt and time() - capturedAt < THROTTLE - 60 then
    return
  end
  capturedAt = time()
  local byUs = requested ~= false
  requested = false
  if not byUs and (AX.db.lastReplicate or 0) < capturedAt - 60 then
    AX.db.lastReplicate = capturedAt -- someone spent the window; remember it
  end
  ReadReplicate(byUs)
end)

function AX.StartFullScan()
  if not ahOpen then
    return AX.Print("open the auction house first.")
  end
  if reading then
    return AX.Print("a full scan is being read already.")
  end
  local wait = AX.FullScanWait()
  if wait > 0 then
    local _, by = AX.LastReplicate()
    return AX.Print(("full scan is on cooldown for %dm %02ds (last one by %s)."):format(wait / 60, wait % 60, by))
  end
  Status("Full scan: waiting for the server...")
  local waited = 0
  local function send()
    if not ahOpen then
      return Status("")
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
      -- never send into a busy message system; give up rather than push
      if waited >= 30 then
        return Status("Full scan: the server stayed busy, nothing was sent. Try again later.")
      end
      waited = waited + 1
      return C_Timer.After(1, send)
    end
    AX.ReplicateSent()
    local token = {}
    requested = token
    capturedAt = nil
    C_AuctionHouse.ReplicateItems()
    C_Timer.After(30, function()
      if requested == token then
        requested = false
        AX.ReplicateGaveUp()
        Status("Full scan: no answer from the server. The 15-minute window is still used up.")
      end
    end)
  end
  send()
end

---------------------------------------------------------------------------
-- Search results: recorded whenever they arrive (player's own browsing,
-- other addons, our watch scan).
---------------------------------------------------------------------------
local watch -- running watch scan: { queue, i, rec, waitingFor, token }
local browse -- the record of passively seen results, one per hour

-- none: the search was complete, so no tiers means nobody lists the item
local function Record(itemId, tiers, own, none)
  if not next(tiers) then
    if none then
      AX.SoldOut(itemId)
      if AX.PricesChanged then
        AX.PricesChanged()
      end
      if AX.Refresh then
        AX.Refresh()
      end
      if watch and watch.waitingFor == itemId then
        AX.WatchNext()
      end
    end
    return
  end
  local s = AX.Encode(tiers, own)
  local rec
  if watch then
    rec = watch.rec
  else
    local hour = math.floor(time() / 3600) * 3600
    if not browse or browse.t ~= hour then
      browse = { t = hour, kind = "browse", items = {} }
      table.insert(AX.House().scans, browse)
    end
    rec = browse
  end
  rec.items[itemId] = s
  AX.latest[itemId] = { t = time(), s = s }
  local house = AX.House()
  if house.gone then
    house.gone[itemId] = nil
  end
  if AX.PricesChanged then
    AX.PricesChanged()
  end
  if AX.Refresh then
    AX.Refresh()
  end
  if watch and watch.waitingFor == itemId then
    AX.WatchNext()
  end
end

AX.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemId)
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemId) or 0
  if watch and watch.waitingFor == itemId and not watch.more and not C_AuctionHouse.HasFullCommoditySearchResults(itemId) then
    -- part of the watch scan the player clicked: one request for the rest of the ladder
    watch.more = true
    C_AuctionHouse.RequestMoreCommoditySearchResults(itemId)
    return
  end
  local tiers, own = {}, {}
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemId, i)
    if r and r.quantity and r.quantity > 0 and r.unitPrice then
      tiers[r.unitPrice] = (tiers[r.unitPrice] or 0) + r.quantity
      if r.numOwnerItems and r.numOwnerItems > 0 then
        own[r.unitPrice] = (own[r.unitPrice] or 0) + r.numOwnerItems
      end
    end
  end
  Record(itemId, tiers, own, n == 0 and C_AuctionHouse.HasFullCommoditySearchResults(itemId))
end)

local searched = {} -- [itemID] = GetTime() of our last search for every suffix of it (AX.SearchItem)
local SEARCH_WAIT = 30 -- seconds its answer may take

-- Every listing of the item came back: the results aren't one page of more, and for gear the
-- search was ours for every suffix (the game's own pages search one suffix at a time).
local function Whole(itemKey)
  local ca, T, id = C_AuctionHouse, AX.Terminal, itemKey.itemID
  if ca.HasFullItemSearchResults then
    local ok, full = pcall(ca.HasFullItemSearchResults, itemKey)
    if ok and full == false then
      return false
    end
  end
  if T and T.Suffix and T.Suffix.CanHave(id) then
    return (itemKey.itemSuffix or 0) == 0 and searched[id] ~= nil and GetTime() - searched[id] < SEARCH_WAIT
  end
  return true
end

-- Gear with random suffixes, per suffix: [itemID] = { t, by = { [suffix] = lowest price each
-- by someone else } } from the last whole search (AX.SuffixLow).
AX.suffixLive = {}

AX.On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey)
  if not itemKey or not itemKey.itemID then
    return
  end
  local tiers, own, by = {}, {}, {}
  local suffixOf = AX.Terminal and AX.Terminal.Suffix and AX.Terminal.Suffix.SuffixOf
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    local qty = r and math.max(r.quantity or 1, 1)
    if r and r.buyoutAmount and r.buyoutAmount > 0 then
      -- ponytail: keyed by item id only, so item levels / suffixes of gear share a ladder
      -- buyoutAmount is already per unit here: the AH page shows it as the price
      -- next to the grouped count (2.4.0 fix; it was divided by quantity before)
      local unit = r.buyoutAmount
      tiers[unit] = (tiers[unit] or 0) + qty
      if r.containsOwnerItem then
        own[unit] = (own[unit] or 0) + qty
      end
      local suffix = suffixOf and not r.containsOwnerItem and suffixOf(r.itemLink)
      if suffix then
        by[suffix] = math.min(by[suffix] or unit, unit)
      end
    end
  end
  local whole = Whole(itemKey)
  if whole then
    AX.suffixLive[itemKey.itemID] = { t = time(), by = by }
  end
  Record(itemKey.itemID, tiers, own, whole)
end)

---------------------------------------------------------------------------
-- Watch scan: one search per item, paced by the client's message throttle.
---------------------------------------------------------------------------
-- Manual watchlist + import plan + (optionally) reagents and products of known recipes.
function AX.WatchItems()
  local set = {}
  for id in pairs(AX.db.watch) do
    set[id] = true
  end
  if AX.db.plan then
    for _, e in ipairs(AX.db.plan.list) do
      set[e.id] = true
    end
  end
  if AX.db.settings.watchRecipes then
    for _, prof in pairs(AX.Char().recipes or {}) do
      for _, r in pairs(prof) do
        if r.out then
          set[r.out] = true
        end
        for id in (r.r or ""):gmatch("(%d+):%d+") do
          set[tonumber(id)] = true
        end
      end
    end
  end
  local list = {}
  for id in pairs(set) do
    list[#list + 1] = id
  end
  table.sort(list)
  return list
end

local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }

-- Sends a search for the item's listings (Chart, Cart and Watch scan). A plain search matches
-- one item key exactly, and the key made from an item id has no random suffix: gear listed as
-- "... of the Whale" isn't in it. For gear that can have one, the by-item search (the game's
-- own Sell tab uses it) lists every suffix and item level; its key must have both cleared.
-- True when the search went out.
function AX.SearchItem(id, sorts, separateOwner)
  local ca, T = C_AuctionHouse, AX.Terminal
  local ok, key = pcall(ca.MakeItemKey, id)
  if not (ok and key) then
    return false
  end
  if ca.SendSellSearchQuery and T and T.Suffix and T.Suffix.CanHave(id) and not T.Ladder.IsCommodity(id) then
    key.itemLevel, key.itemSuffix = 0, 0
    searched[id] = GetTime()
    return (pcall(ca.SendSellSearchQuery, key, sorts, separateOwner))
  end
  return (pcall(ca.SendSearchQuery, key, sorts, separateOwner))
end

function AX.WatchNext(retry)
  if not watch then
    return
  end
  if not retry then
    watch.i = watch.i + 1
  end
  watch.token = (watch.token or 0) + 1
  watch.more = false
  local itemId = watch.queue[watch.i]
  if not itemId then
    local rec, done = watch.rec, watch.i - 1
    watch = nil
    AX.StoreScan(rec)
    local got = 0
    for _ in pairs(rec.items) do
      got = got + 1
    end
    Status(("Watch scan done: %d of %d items listed"):format(got, done))
    return
  end
  watch.waitingFor = itemId
  Status(("Watch scan: %d / %d  %s"):format(watch.i, #watch.queue, AX.ItemName(itemId)))
  local token = watch.token
  local function send()
    if not watch or watch.token ~= token then
      return
    end
    local since = GetTime() - (watch.lastSend or 0)
    if since < watch.gap or not C_AuctionHouse.IsThrottledMessageSystemReady() then
      return C_Timer.After(math.max(0.5, watch.gap - since), send)
    end
    watch.lastSend = GetTime()
    AX.SearchItem(itemId, SORTS, true)
    C_Timer.After(WATCH_ITEM_TIMEOUT, function()
      -- nothing listed (or no answer): move on
      if watch and watch.token == token then
        AX.WatchNext()
      end
    end)
  end
  send()
end

-- list: item ids to search (default: the watchlist). Called only from a click.
function AX.StartWatchScan(list)
  if not ahOpen then
    return AX.Print("open the auction house first.")
  end
  if watch then
    return AX.Print("a watch scan is running already.")
  end
  list = type(list) == "table" and list or AX.WatchItems()
  if #list == 0 then
    return AX.Print("the watchlist is empty. /ax watch add <item link or id>")
  end
  if #list > WATCH_MAX_ITEMS then
    AX.Print(("%d items to search; this click scans %d. Click again for the rest."):format(#list, WATCH_MAX_ITEMS))
    for i = #list, WATCH_MAX_ITEMS + 1, -1 do
      list[i] = nil
    end
  end
  watch = { queue = list, i = 0, gap = WATCH_GAP, drops = 0, rec = { t = time(), kind = "watch", items = {} } }
  AX.WatchNext()
end

-- The server dropped a message: slow down, retry the item once, stop if it keeps happening.
AX.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
  if not watch then
    return
  end
  watch.drops = watch.drops + 1
  watch.gap = math.min(watch.gap * 2, WATCH_GAP_MAX)
  if watch.drops >= WATCH_MAX_DROPS then
    AX.StopScans()
    return AX.Print("the server is throttling searches; watch scan stopped. Try again in a few minutes.")
  end
  AX.Print(("server throttle: slowing watch scan to one search per %ds."):format(watch.gap))
  watch.lastSend = GetTime()
  AX.WatchNext(true)
end)

function AX.StopScans()
  if watch then
    local rec = watch.rec
    watch = nil
    if next(rec.items) then
      AX.StoreScan(rec)
    end
    Status("Watch scan stopped.")
  end
end

function AX.IsWatchRunning()
  return watch ~= nil
end

AX.On("AUCTION_HOUSE_CLOSED", function()
  ahOpen = false
  wipe(searched)
  if watch then
    AX.StopScans()
  end
  AX.ReplicateClosed()
  if requested then
    requested = false
    Status("Full scan: the auction house closed before it arrived.")
  end
  if reading then
    readId = readId + 1
    reading = false
    capturedAt = nil
    Status("Full scan reading stopped: the auction house was closed.")
  end
  AX.Prune()
end)

---------------------------------------------------------------------------
-- Own auctions: refreshed whenever the game (or our scan click) loads them.
---------------------------------------------------------------------------
AX.On("OWNED_AUCTIONS_UPDATED", function()
  local list = {}
  local sold = Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
  for _, a in ipairs(C_AuctionHouse.GetOwnedAuctions() or {}) do
    local id = a.itemKey and a.itemKey.itemID
    if id then
      if a.itemLink then
        AX.NoteItem(id, a.itemLink:match("%[(.-)%]"))
      end
      local info = C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(a.itemKey)
      local q, b = a.quantity or 1, a.buyoutAmount
      local commodity = info and info.isCommodity
      if not info then -- not cached yet: stackable items are commodities
        local stack = select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
        commodity = (stack or 1) > 1
      end
      list[#list + 1] = {
        id = id,
        q = q,
        b = b, -- per unit for commodities, per auction otherwise
        u = b and ((commodity or q <= 1) and b or math.floor(b / q)), -- per unit
        left = a.timeLeftSeconds,
        sold = a.status == sold or nil,
      }
    end
  end
  local c = AX.Char()
  c.auctions, c.auctionsAt = list, time()
  if AX.Refresh then
    AX.Refresh()
  end
end)

-- names still missing from earlier scans
AX.On("PLAYER_ENTERING_WORLD", function()
  C_Timer.After(5, function()
    AX.LoadNames(AX.latest)
  end)
end)
