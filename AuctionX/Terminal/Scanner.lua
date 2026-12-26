-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-06, 2026-12-07, 2026-12-18, 2026-12-21, 2026-12-22, 2026-12-26 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: full Auction House scans
-- Uses C_AuctionHouse.ReplicateItems (modern AH: one full dump, Blizzard allows one
-- every 15 minutes per account). Falls back to the classic "getAll" query if the
-- client only has the old AH API.
local AX = select(2, ...)
---@type AuctionXTerminal
local FI = AX.Terminal
---@class AXT.Scanner
local S = { state = "idle" }
FI.Scanner = S

S.COOLDOWN = 15 * 60
-- (3.24.3) A full-scan request sent too soon after the AH opens is dropped by the server
-- without an answer, and the 15 minutes don't start. While no answer has come, the request
-- is sent again every RESEND_EVERY seconds: a repeat inside a window the server did start
-- is dropped the same way, so it costs nothing. It stops after GIVE_UP seconds.
S.RESEND_EVERY = 20
S.GIVE_UP = 180
-- seconds after the AH opens before the automatic scan asks (was 1: with the static Home
-- page the window opens at once and the request went out before the AH could take it)
S.OPEN_DELAY = 4
local H -- History, set on first use

-- AuctionX 3.20.25: SCAN lines in /axt log
local function log(fmt, ...)
  if FI.Log then FI:Log("SCAN", fmt, ...) end
end

function S:Mode()
  if C_AuctionHouse and C_AuctionHouse.ReplicateItems then return "replicate" end
  if QueryAuctionItems then return "legacy" end
end

function S:CooldownLeft()
  if self:Mode() == "legacy" and CanSendAuctionQuery then
    local _, canAll = CanSendAuctionQuery()
    if canAll then return 0 end
  end
  -- Blizzard's 15 minutes start when the scan is asked for, not when it arrives
  local last = math.max(FI.db and FI.db.lastFullScan or 0, FI.db and FI.db.lastScanRequest or 0)
  -- (3.20.25) AuctionX's own full scan and other addons' share the same 15 minutes: a
  -- request inside them is dropped by the server without an answer
  if AX.LastReplicate and AX.db then last = math.max(last, (AX.LastReplicate())) end
  return math.max(0, last + self.COOLDOWN - time())
end

function S:Progress()
  if self.state ~= "processing" or not self.total or self.total == 0 then return nil end
  return (self.done or 0) / self.total
end

local function setState(state)
  if S.state ~= state then log("STATE %s -> %s", tostring(S.state), state) end
  S.state = state
  FI:Fire("FI_SCAN_STATE", state)
end

local function sendReplicate()
  local ok, err = pcall(C_AuctionHouse.ReplicateItems)
  if ok then
    FI.db.lastScanRequest = time() -- (a refused request doesn't start the 15 minutes)
    if AX.db then AX.ReplicateSent() end
  end
  return ok, err
end

-- While a request waits for its answer: send it again every RESEND_EVERY s, give up
-- after GIVE_UP. The answer is read whenever it arrives.
local function watchAnswer(token, sends)
  C_Timer.After(S.RESEND_EVERY, function()
    if S.state ~= "waiting" or S.requested ~= token then return end
    local waited = GetTime() - token
    if waited >= S.GIVE_UP then
      log("NO_ANSWER after %d s, %d requests", waited, sends)
      -- (3.25.1) the 15 minutes may run since a request an earlier visit left unanswered
      if AX.db then
        AX.ReplicateGaveUp()
        FI.db.lastScanRequest = AX.db.lastReplicate
      end
      setState("idle")
      FI:Print("The Auction House hasn't sent the scan yet. If it arrives while the AH is open it will still be read.")
      return
    end
    if S.mode == "replicate" and FI.ahOpen then
      local ready = C_AuctionHouse.IsThrottledMessageSystemReady
      if not ready or ready() then
        local ok = sendReplicate()
        sends = sends + 1
        log("RESEND #%d after %d s without an answer ok=%s", sends, waited, tostring(ok))
      end
    end
    watchAnswer(token, sends)
  end)
end

---Starts a full scan. manual: say why when it can't start.
---@param manual boolean?
function S:Start(manual)
  if self.state ~= "idle" then
    if manual then FI:Print("A scan is already running.") end
    return
  end
  if not FI.ahOpen then
    if manual then FI:Print("Open the Auction House to scan.") end
    return
  end
  local mode = self:Mode()
  if not mode then
    return FI:Print("This client has no Auction House scan API AuctionX knows about.")
  end
  local left = self:CooldownLeft()
  if left > 0 then
    if manual then
      FI:Print("Next full scan in %s. Blizzard allows one every 15 minutes.", FI.Duration(left))
    end
    return
  end

  -- (3.20.25) a request sent while the AH's message system is still busy (just opened) is
  -- dropped without an answer: wait for it, up to 30 s, once per Start
  if mode == "replicate" and C_AuctionHouse.IsThrottledMessageSystemReady
    and not C_AuctionHouse.IsThrottledMessageSystemReady() then
    self.readyWait = (self.readyWait or 0) + 1
    if self.readyWait <= 30 then
      if self.readyWait == 1 then log("REQUEST_WAIT the AH is busy, waiting to send") end
      self.state = "starting"
      C_Timer.After(1, function()
        if S.state == "starting" then
          S.state = "idle"
          S:Start(manual)
        end
      end)
      return
    end
    log("REQUEST_BUSY the AH stayed busy for 30 s, sending anyway")
  end
  self.readyWait = nil

  self.mode = mode
  self.requested = GetTime()
  -- the auction house asked: the answer is only read as that market's (see below)
  self.requestMarket = FI.ahMarket or FI.market or "home"
  self.requestBefore = FI.db.lastScanRequest or 0 -- given back if the AH closes unanswered
  setState("waiting")
  local ok, err
  if mode == "replicate" then
    ok, err = sendReplicate()
  else
    ok, err = pcall(QueryAuctionItems, "", nil, nil, 0, nil, nil, true, false, nil)
  end
  log("REQUEST mode=%s market=%s ok=%s", mode, tostring(self.requestMarket), tostring(ok))
  if not ok then
    self.requestMarket = nil
    setState("idle")
    return FI:Print("The Auction House refused the scan request (%s).", tostring(err))
  end
  local token = self.requested
  if mode == "replicate" then
    watchAnswer(token, 1)
  else
    -- busy realms can take a few minutes to send everything
    C_Timer.After(S.GIVE_UP, function()
      if S.state == "waiting" and S.requested == token then
        log("NO_ANSWER after %d s", S.GIVE_UP)
        setState("idle")
        FI:Print("The Auction House hasn't sent the scan yet. If it arrives while the AH is open it will still be read.")
      end
    end)
  end
end

-- Reads one auction: count, buyout (total), itemID
local function readReplicate(i)
  local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
  return count, buyout, itemID
end
local function readLegacy(i)
  local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetAuctionItemInfo("list", i)
  return count, buyout, itemID
end
-- How long an auction has left, as a band: 0 under 30 minutes, 1 up to 2 hours, 2 and 3
-- longer. nil when the client can't say. Listings about to run out that are gone by the
-- next scan most likely expired, so they aren't counted as sold (History.lua).
local function leftReplicate(i)
  local f = C_AuctionHouse.GetReplicateItemTimeLeft
  return f and f(i)
end
local function leftLegacy(i)
  local v = GetAuctionItemTimeLeft and GetAuctionItemTimeLeft("list", i)
  return v and v - 1 -- (1 to 4 here)
end
-- an auction's link, for gear: its random suffix ("of the Owl") is only in the link
local function linkReplicate(i) return C_AuctionHouse.GetReplicateItemLink and C_AuctionHouse.GetReplicateItemLink(i) end
local function linkLegacy(i) return GetAuctionItemLink and GetAuctionItemLink("list", i) end

local worker = CreateFrame("Frame")
S.worker = worker
worker:Hide()

local function stop(why)
  worker:Hide()
  S.acc, S.soon, S.sacc, S.snames, S.fin = nil, nil, nil, nil, nil
  setState("idle")
  log("STOP %s", tostring(why))
  FI:Print("Scan stopped: %s. Try /axt scan again.", tostring(why))
end

-- Reading and saving a scan both work in slices of at most BUDGET_MS per frame. A
-- big AH is tens of thousands of auctions and thousands of items: done in one go,
-- that froze the game for a moment at the end of every scan.
local BUDGET_MS = 8
local clock = debugprofilestop

-- After the last auction is read, the job that saves the scan; its first slice (the next
-- frame: on top of a full slice of reading, this frame was twice as long) is one quick
-- pass to learn what we have as listed and this scan doesn't. Not only what the last
-- scan saw: a guildmate's scan in between brings just the items that changed, and the
-- rest keep an older time.
local function startFinish()
  H = H or FI.History
  -- the market of the auction house this scan was read at (not whatever is on screen now)
  local market = S.market or FI.ahMarket or "home"
  local realm = FI:Market(market)
  -- An item's price "at the previous scan" (the AuctionX Index) is its price when last
  -- seen, if that was at our last full scan or since. A guildmate's scan in between
  -- brings only the items that changed and moves lastScan: the unchanged ones, still
  -- last seen at our full scan, used to drop out of this scan's index step.
  local since = realm.lastScan
  if since and realm.lastFull and realm.lastFull < since then since = realm.lastFull end
  S.fin = { realm = realm, market = market, now = S.snapshotTime, lastScan = realm.lastScan, since = since, acc = S.acc,
    sacc = S.sacc or {}, snames = S.snames or {}, soon = S.soon or {},
    ids = {}, gone = {}, prev = {}, candidates = {}, suffixIDs = {}, i = 0, auctions = 0, phase = "record" }
  S.acc, S.soon, S.sacc, S.snames = nil, nil, nil, nil
end

local function prepare(job)
  local realm, acc = job.realm, job.acc
  for id in pairs(job.sacc) do job.suffixIDs[#job.suffixIDs + 1] = id end
  for id in pairs(realm.sfx or {}) do
    if not job.sacc[id] then job.suffixIDs[#job.suffixIDs + 1] = id end
  end
  local lately = 0 -- (saved data from before fullItems existed)
  for itemID, it in pairs(realm.items) do
    if it.seen and (it.qty or 0) > 0 then
      if job.lastScan and job.lastScan - it.seen < 86400 then lately = lately + 1 end
      if not acc[itemID] then job.gone[#job.gone + 1] = itemID end
    end
  end
  job.lastCount = realm.fullItems or lately
  for itemID in pairs(acc) do job.ids[#job.ids + 1] = itemID end
  job.ready = true
end

-- One item's listings: sorted by unit price, then into the history. Sorting their
-- positions avoids a table per auction (the listings are a flat unit, count array).
local sortList
local function byPrice(a, b) return sortList[a] < sortList[b] end
local function recordItem(job, itemID)
  local e = job.acc[itemID]
  local k = #e / 2
  local soon = job.soon[itemID]
  job.acc[itemID], job.soon[itemID] = nil, nil
  job.auctions = job.auctions + k
  -- A guildmate may have seen this item listed or sold out since our snapshot.
  local it = job.realm.items[itemID]
  if H.StockTime(it) > job.now then return end

  local flat = e
  if k > 1 then
    local order = {}
    for i = 1, k do order[i] = i * 2 - 1 end
    sortList = e
    table.sort(order, byPrice)
    sortList = nil
    flat = {}
    for i = 1, k do
      local pos = order[i]
      flat[i * 2 - 1], flat[i * 2] = e[pos], e[pos + 1]
    end
  end
  local qty = 0
  for i = 2, #flat, 2 do qty = qty + flat[i] end
  -- its price in the previous scan, for the AuctionX Index
  if it and it.mkt and (it.seen == job.lastScan or (it.seen and job.since and it.seen >= job.since)) then job.prev[itemID] = it.mkt end
  -- (its usual price, from before this scan: only asked for when a few cheap listings
  -- sit under a jump, to tell bait from the market)
  local function usual() return it and (H.RecentValue(it, job.now, 3) or H.FairValue(it, job.now)) end
  H.Record(job.realm, itemID, job.now, H.MarketPrice(flat, qty, usual), flat[1], qty, k, H.Depth(flat, 10), soon)
end

local function finishStep()
  local job = S.fin
  local stopAt = FI:WorkUntil(BUDGET_MS)
  local realm = job.realm
  if not job.ready then prepare(job); return end
  if job.phase == "record" then
    while job.i < #job.ids do
      job.i = job.i + 1
      recordItem(job, job.ids[job.i])
      if clock() >= stopAt then return end
    end
    -- Items listed before and gone now: everything sold, expired or was cancelled.
    -- Skipped when this scan looks incomplete (far fewer items than the last full one),
    -- so a cut-off scan can't mark the whole AH as sold out.
    local items = #job.ids
    if not (job.lastCount < 200 or items >= job.lastCount * 0.5) then
      job.gone, job.cutOff = {}, true
      FI:Print("This scan only had %s of the %s items seen last time; items missing from it aren't counted as sold.",
        FI.Number(items), FI.Number(job.lastCount))
    end
    job.acc, job.soon = nil, nil
    job.phase, job.i = "gone", 0
  end
  if job.phase == "gone" then
    while job.i < #job.gone do
      job.i = job.i + 1
      local itemID = job.gone[job.i]
      H.RecordGone(realm, itemID, job.now)
      -- (the clock every item: one can unpack and thin a long history)
      if clock() >= stopAt then return end
    end
    job.phase, job.i = "suffixes", 0
  end
  if job.phase == "suffixes" then
    while job.i < #job.suffixIDs do
      job.i = job.i + 1
      local id = job.suffixIDs[job.i]
      FI.Suffix:SaveItem(realm, id, job.sacc[id], job.snames, job.now, not job.cutOff)
      job.sacc[id] = nil
      if clock() >= stopAt then return end
    end
    job.sacc, job.snames = nil, nil
    job.phase = "index"
  end
  if job.phase == "index" then
    job.cursor = H.IndexCandidates(realm, job.prev, job.now, job.candidates, job.cursor, stopAt)
    if job.cursor then return end
    job.phase = "publish"
    return
  end

  local now = job.now
  -- A newer guild scan may have completed between slices.
  if now > (realm.lastScan or 0) then
    H.SaveIndex(realm, job.candidates, now)
    realm.lastScan = now
  end
  -- (3.20.25) not when AuctionX's copy of this same scan was counted already (AXHistory)
  if not (FI.AXHistory and FI.AXHistory.Counted(now, FI.db)) then realm.scans = (realm.scans or 0) + 1 end
  -- (a cut-off scan barely lowers what the next one is measured against)
  realm.fullItems = job.cutOff and math.floor(job.lastCount * 0.9) or #job.ids
  -- our last full view of this market (a cut-off scan isn't one)
  if not job.cutOff and now > (realm.lastFull or 0) then realm.lastFull = now end
  realm.scanDays = realm.scanDays or {}
  realm.scanDays[math.floor(now / 86400)] = true
  FI.db.lastFullScan = (S.mode == "replicate") and now or FI.db.lastFullScan
  H.cache = nil
  S.fin = nil
  worker:Hide()

  S.lastFinished = now
  setState("idle")
  log("DONE auctions=%d items=%d", job.auctions or 0, #job.ids)
  FI:Print("Scan done: %s auctions, %s items in %.1fs.", FI.Number(job.auctions), FI.Number(#job.ids), GetTime() - (S.requested or GetTime()))
  FI:Fire("FI_SCAN_DONE", now, nil, job.market)
end

-- (3.25.1) The AH closed and took the list with it before it was all read: what's left
-- reads as nothing, and used to be saved as a finished scan with few or no items.
local function lostList()
  worker:Hide()
  S.acc, S.soon, S.sacc, S.snames = nil, nil, nil, nil
  log("LOST the AH closed at %d of %d", S.done or 0, S.total or 0)
  setState("idle")
  FI:Print("Scan stopped because the Auction House closed.")
end

local function step()
  if S.mode == "replicate" and not FI.ahOpen and (C_AuctionHouse.GetNumReplicateItems() or 0) < S.total then
    return lostList()
  end
  local read = S.mode == "replicate" and readReplicate or readLegacy
  local linkOf = S.mode == "replicate" and linkReplicate or linkLegacy
  local leftOf = S.mode == "replicate" and leftReplicate or leftLegacy
  local soon = S.soon
  local SX = FI.Suffix
  local sacc, snames = S.sacc, S.snames
  local acc = S.acc
  local total = S.total
  local n = S.done
  local offset = S.mode == "replicate" and -1 or 0 -- replicate indexes are 0-based
  local stopAt = FI:WorkUntil(BUDGET_MS)
  while n < total do
    n = n + 1
    -- one auction the client can't read is skipped, not the whole scan
    local ok, count, buyout, itemID = pcall(read, n + offset)
    if not FI.ahOpen and S.mode == "replicate" and not (ok and itemID) then return lostList() end
    if ok and type(itemID) == "number" and count and count > 0 and buyout and buyout > 0 then
      local e = acc[itemID]
      if not e then e = {}; acc[itemID] = e end
      local unit = math.floor(buyout / count + 0.5)
      e[#e + 1] = unit
      e[#e + 1] = count
      -- units running out soon: { under 30 minutes, 30 minutes to 2 hours }
      local okT, band = pcall(leftOf, n + offset)
      if okT and (band == 0 or band == 1) then
        local x = soon[itemID]
        if not x then x = { 0, 0 }; soon[itemID] = x end
        x[band + 1] = x[band + 1] + count
      end
      if SX.CanHave(itemID) then
        local okL, link = pcall(linkOf, n + offset)
        if okL then SX.Read(sacc, snames, itemID, link, unit, count) end
      end
    end
    if n % 200 == 0 and clock() > stopAt then break end
  end
  S.done = n
  FI:Fire("FI_SCAN_PROGRESS", S.done, S.total)
  if S.done >= S.total then startFinish() end
end

worker:SetScript("OnUpdate", function()
  local fn = (S.fin and finishStep) or (S.acc and step)
  if not fn then worker:Hide(); return end
  local ok, err = pcall(fn)
  if not ok then
    stop(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) end
  end
end)

local function begin(total, market)
  S.total = total or 0
  S.done = 0
  S.acc, S.soon = {}, {}
  S.sacc, S.snames = {}, {}
  S.snapshotTime = time() -- the listing snapshot arrived before the sliced reads and writes
  S.market = market -- which auction house this scan belongs to
  log("READING total=%d market=%s", S.total, tostring(market))
  setState("processing")
  if S.total == 0 then
    local ok, err = pcall(startFinish)
    if not ok then stop(err); return end
  end
  worker:Show()
end

FI:On("REPLICATE_ITEM_LIST_UPDATE", function()
  local total = C_AuctionHouse.GetNumReplicateItems() or 0
  -- an empty list is the AH still getting ready (a real AH always has auctions):
  -- keep waiting for the next update instead of recording "everything sold out"
  if total == 0 then
    if S.state == "waiting" and S.emptyFor ~= S.requested then
      S.emptyFor = S.requested -- (one line per request)
      log("EMPTY list while waiting")
    end
    return
  end
  -- The answer says nothing of which AH it's from. It's read only at the auction house
  -- it was asked at: walked from Orgrimmar's to Booty Bay's (or closed it) while it came,
  -- it's not saved as the wrong market's prices.
  local here = FI.ahMarket or FI.market or "home"
  -- (3.24.3) not while reading: the event repeats hundreds of times as items load, and
  -- those lines pushed the REQUEST and AH_OPEN lines out of the 600-line log
  if S.state == "processing" then return end
  log("LIST total=%d state=%s here=%s asked=%s", total, S.state, here, tostring(S.requestMarket))
  if S.state == "waiting" and S.mode == "replicate" then
    if FI.ahOpen and S.requestMarket == here then begin(total, here) end
  elseif S.state == "idle" and FI.ahOpen and time() - (FI.db.lastScanRequest or 0) < S.COOLDOWN
    and (FI.db.lastFullScan or 0) < (FI.db.lastScanRequest or 0) then
    -- our own scan, arriving after we stopped waiting for it (after a /reload we can't
    -- tell where it was asked, so it's left alone)
    if S.requestMarket ~= here then return end
    S.mode = "replicate"
    S.requested = GetTime()
    FI:Print("The scan arrived, reading it now.")
    begin(total, here)
  elseif S.state == "idle" and FI.ahOpen and time() - (FI.db.lastFullScan or 0) > 600 then
    -- Another addon (e.g. Auctionator's Full Scan) asked for the full AH. Blizzard's
    -- 15-minute limit is shared, so read the same results instead of missing out.
    -- (Within 10 minutes of a scan we processed, these events are just the tail of it.)
    S.mode = "replicate"
    S.requested = GetTime()
    FI:Print("Reading the full scan another addon just requested.")
    begin(total, here)
  end
end)

FI:On("AUCTION_ITEM_LIST_UPDATE", function()
  if S.state == "waiting" and S.mode == "legacy" then
    -- With getAll, the "batch" is every auction on the AH
    local batch = GetNumAuctionItems("list")
    local here = FI.ahMarket or FI.market or "home"
    if FI.ahOpen and S.requestMarket == here then begin(batch, here) end
  end
end)

-- AuctionX: automatic full scans, by the user's choice (2026-12-02): one when the AH
-- opens and again each time Blizzard's 15-minute limit allows while it stays open.
-- /axt autoscan off goes back to clicking "Full scan ready".
local auto = FI:OnlyAtAH(CreateFrame("Frame"))
S.auto = auto
auto.acc = 0
function S:Opened()
  auto.acc = 0 -- left over from the last visit, it could ask before OPEN_DELAY
  local visit = {}
  S.visit = visit
  if FI.settings.autoScan then
    -- Give the AH a moment to finish opening
    -- (3.25.1: only this visit's; closed and reopened, the first visit's timer asked too soon)
    C_Timer.After(S.OPEN_DELAY, function()
      if S.visit == visit then S:Start(false) end
    end)
  end
end
FI:On("FI_AH_OPEN", function() S:Opened() end)

auto:SetScript("OnUpdate", function(self, e)
  self.acc = self.acc + e
  if self.acc < 5 then return end
  self.acc = 0
  if FI.ahOpen and FI.settings and FI.settings.autoScan and S.state == "idle" and S:CooldownLeft() == 0 then
    S:Start(false)
  end
end)

function S:Closed()
  S.visit = nil
  -- (3.25.1) closed before the answer: nothing was scanned, so the 15 minutes aren't
  -- counted and the next visit asks again (AX.ReplicateClosed)
  if S.state == "waiting" and S.mode == "replicate" then
    log("CLOSED before the answer, asking again next visit")
    FI.db.lastScanRequest = S.requestBefore or 0
    if AX.db then AX.ReplicateClosed() end
  end
  if S.state == "waiting" or S.state == "starting" then setState("idle") end
  S.readyWait = nil
  -- Data already received is processed even if the AH closes, except the
  -- legacy API, which drops results on close (once read, it's saved regardless).
  if S.state == "processing" and S.mode == "legacy" and S.acc then
    worker:Hide()
    S.acc, S.soon, S.sacc, S.snames = nil, nil, nil, nil
    setState("idle")
    FI:Print("Scan stopped because the Auction House closed.")
  end
end
FI:On("FI_AH_CLOSED", function() S:Closed() end)
