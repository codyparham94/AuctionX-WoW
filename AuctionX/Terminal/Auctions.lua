-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-22 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: your own auctions, and the mail they turn into.
-- At the Auction House we read your auctions (the game's "owner" list) and keep a
-- copy per character and auction house, so the Auctions tab shows them anywhere.
-- When one sells, the game says "A buyer has been found for your auction of X": we
-- match that to the copy and say in chat what sold, how many and for how much. The
-- game's line names only the item, and a stack can sell in part, so how many went is
-- a guess until your auction list is read again (see A:Confirm).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Auctions
local A = {}
FI.Auctions = A

local HOUR = 3600
-- AH money mail arrives an hour after the sale on Classic realms, at once on retail
A.MAIL_DELAY = (WOW_PROJECT_ID and WOW_PROJECT_MAINLINE and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE) and 0 or HOUR
-- The owner list says how long an auction has left only as a range (1-4)
A.TIME_LEFT = { { 0, HOUR / 2 }, { HOUR / 2, 2 * HOUR }, { 2 * HOUR, 8 * HOUR }, { 8 * HOUR, 24 * HOUR } }
-- what a just-posted auction in each range was put up for (2, 8 or 24 hours)
local POSTED_FOR = { [2] = 2 * HOUR, [3] = 8 * HOUR, [4] = 24 * HOUR }
local KEEP_MAIL = 3 * 86400 -- forget mail we expected this long ago

---@class AXT.MyAuction
---@field id integer?     item
---@field n string        item name (what the game's sold message names)
---@field q integer       stack size
---@field buy integer     buyout for the whole stack (0 = none)
---@field bid integer     current bid (0 = none yet)
---@field minBid integer
---@field aid integer?    the game's number for it, when it gives one
---@field tl integer?     time-left range (1-4) when last read
---@field expLo integer?  ends no earlier than this
---@field expHi integer?  and no later than this
---@field posted integer? when it went up, if we saw that happen
---@field dep integer?    the deposit paid to post it (nil: posted before we could see)
---@field dur integer?    how long it was put up for, as the game's posting call took it
---@field sold boolean?
---@field guessSold boolean? marked sold by a sale notice, not yet seen sold in the list
---@field soldAt integer? when the game told us (nil: sold while we weren't watching)
---@field m string        "home" or "neutral": which auction house

---@class AXT.IncomingMail
---@field id integer?
---@field n string
---@field q integer?
---@field gross integer?  what the buyer paid (nil = we didn't have its price)
---@field net integer?    what reaches you: the price less the AH cut, plus the deposit back
---@field dep integer?    the deposit paid to post it, when we saw it posted
---@field soldAt integer?
---@field due integer     when the mail arrives (at the latest, when approx)
---@field approx boolean? sold while we weren't watching: due is the latest it can be
---@field expired boolean? item return mail (expired or cancelled)
---@field canceled boolean? the item is on its way back after cancellation
---@field away boolean?   an auction that ended while you were away: the stack, or its money
---@field lo integer?     (away) when that auction ended, at the earliest
---@field hi integer?     (away) and at the latest
---@field guess boolean?  from a sale notice: the whole stack is assumed until the list says
---@field m string?

-- Your auctions and expected mail, per character (kept with your faction's market,
-- like the rest of your own things)
function A:Data(who)
  local realm = FI:Market("home")
  realm.auctions = realm.auctions or {}
  who = who or FI:Me()
  local d = realm.auctions[who]
  if not d then d = {}; realm.auctions[who] = d end
  -- Start the copy afresh when what was saved is priced wrong. Your next visit to
  -- the AH reads it back, sold ones too.
  --   2: 0.36.0 read some prices as a whole auction's and counted the quantity twice
  --   3: sold stacks were read as "amount each" when the game gives the whole amount,
  --      so a sold x32 counted 32 times over in Mail on the way
  if (d.v or 0) < 3 then
    d.lists, d.seen, d.incoming, d.v = {}, {}, {}, 3
  end
  d.lists = d.lists or {}   -- market -> { AXT.MyAuction }
  d.seen = d.seen or {}     -- market -> when we last read that auction house
  d.incoming = d.incoming or {}
  return d
end

-- every auction we know of, both auction houses
function A:All()
  local out = {}
  for _, list in pairs(self:Data().lists) do
    for _, e in ipairs(list) do out[#out + 1] = e end
  end
  return out
end

-- The AH cut taken from a sale: 5% at your faction's AH, 15% at a neutral one
function A.CutRate(market) return FI:CutRate(market or "home") end

-- What a sale would pay before the cut: the buyout, or the current bid
local function grossOf(e)
  if e.buy and e.buy > 0 then return e.buy end
  if e.bid and e.bid > 0 then return e.bid end
  return nil
end

-- The AH cut if it sells at its buyout (or current bid)
function A.Fee(e)
  local g = grossOf(e)
  return g and math.floor(g * A.CutRate(e.m)) or nil
end

local function unitPrice(e)
  local total = (e.buy and e.buy > 0) and e.buy or (e.bid or 0)
  return total / math.max(1, e.q or 1)
end
A.UnitPrice = unitPrice

-- ---------------------------------------------------------------------------
-- Reading your auctions at the Auction House
-- ---------------------------------------------------------------------------
-- Classic AH: the "owner" list. Returns the auctions and whether every one was
-- readable (an item the game hasn't loaded yet comes back without a name).
local function readLegacy()
  local out, complete = {}, true
  local n = GetNumAuctionItems("owner")
  if not n then return out, false end -- (no answer isn't "no auctions")
  for i = 1, n do
    local name, _, count, _, _, _, _, minBid, _, buyout, bidAmount, _, _, _, _, saleStatus, itemID = GetAuctionItemInfo("owner", i)
    if name and itemID then
      out[#out + 1] = {
        id = itemID, n = name, q = count or 1, buy = buyout or 0, bid = bidAmount or 0, minBid = minBid or 0,
        tl = GetAuctionItemTimeLeft and GetAuctionItemTimeLeft("owner", i) or nil,
        sold = saleStatus == 1 or nil,
      }
    else
      complete = false
    end
  end
  return out, complete
end

-- Modern AH (C_AuctionHouse): exact seconds left. For an auction still up, its
-- buyout is per unit for stackable goods, as the game's own Auctions list shows it.
-- For a sold one it is the whole amount coming for it (the list's "Incoming Amount"),
-- and its time left is when that mail arrives.
local function readModern()
  local out, complete = {}, true
  local ok, list = pcall(C_AuctionHouse.GetOwnedAuctions)
  if not ok or type(list) ~= "table" then return out, false end
  for _, a in ipairs(list) do
    local id = a.itemKey and a.itemKey.itemID
    if id then
      local name, loading = FI:ItemName(id)
      -- (gear with a random suffix: the auction's own link has its whole name, which
      -- the game's sale notice and the AH mail use; the item's is the plain one)
      local fromLink = type(a.itemLink) == "string" and a.itemLink:match("%[(.-)%]")
      if fromLink and fromLink ~= "" then name, loading = fromLink, false end
      if loading or not name then complete = false end
      local q = a.quantity or 1
      local sold = a.status == 1
      local amount = a.buyoutAmount or 0
      out[#out + 1] = {
        id = id, n = name, q = q, aid = a.auctionID, buy = sold and amount or amount * q, bid = a.bidAmount or 0, minBid = 0,
        secs = a.timeLeftSeconds, sold = sold or nil, mailAt = sold and a.timeLeftSeconds and true or nil,
      }
    else
      complete = false -- an auction we couldn't read is still yours
    end
  end
  return out, complete
end

local function key(e) return (e.id or e.n) .. ":" .. (e.q or 0) .. ":" .. (e.buy or 0) end

-- A cancellation can reach us on either side of the next owner-list update.
local requested, canceledIDs = {}, {}
local legacyRequests = {}

local function recordCancel(e)
  local m = A:AddIncoming(e, nil, true)
  m.canceled = true
  FI.Ledger:RecordLostDeposit(e)
end

-- The legacy API cancels by row index and its owner list has no auction IDs.
-- Keep the requested row's signature until a complete read confirms it left.
if hooksecurefunc and _G.CancelAuction and GetAuctionItemInfo then
  hooksecurefunc("CancelAuction", function(index)
    local name, _, q, _, _, _, _, _, _, buy, _, _, _, _, _, sold, id = GetAuctionItemInfo("owner", index)
    if id and name and sold ~= 1 then
      local k = key({ id = id, q = q, buy = buy })
      local request = legacyRequests[k]
      local now = time()
      if not request or request.untilTime < now then request = { count = 0 }; legacyRequests[k] = request end
      request.count, request.untilTime = request.count + 1, now + 10
    end
  end)
end

if hooksecurefunc and C_AuctionHouse and C_AuctionHouse.CancelAuction then
  hooksecurefunc(C_AuctionHouse, "CancelAuction", function(aid)
    local list = A:Data().lists[FI.ahMarket or "home"] or {}
    for _, e in ipairs(list) do
      if e.aid == aid and not e.sold then requested[aid] = e; return end
    end
    -- Some clients offer the modern cancel button alongside the legacy owner
    -- list. Identify its unnumbered stack while the server still lists the ID.
    -- (Also one just posted, cancelled before your list was read: it has no number yet.)
    if not C_AuctionHouse.GetOwnedAuctions then return end
    local ok, owned = pcall(C_AuctionHouse.GetOwnedAuctions)
    if not ok or type(owned) ~= "table" then return end
    for _, row in ipairs(owned) do
      if row.auctionID == aid and row.status ~= 1 and row.itemKey then
        local q, buy = row.quantity or 1, row.buyoutAmount or 0
        for _, e in ipairs(list) do
          if not e.aid and not e.sold and e.id == row.itemKey.itemID and e.q == q and (e.buy == buy or e.buy == buy * q) then
            e.aid = aid
            requested[aid] = e
            return
          end
        end
      end
    end
  end)
end

-- A fresh read of one auction house's auctions replaces our copy. What we already
-- knew about each (when it ends, when it sold) carries over. `fresh`: we read this
-- auction house moments ago during this visit, so anything new was just posted.
function A:Update(market, list, fresh)
  local d = self:Data()
  local now = time()
  -- Ignore a stale copy of a confirmed cancellation. Sold parts of a commodity
  -- stack can share its ID and still have their own money mail.
  for i = #list, 1, -1 do
    local e = list[i]
    if canceledIDs[e.aid] and not e.sold then table.remove(list, i) end
  end
  local old = d.lists[market] or {}
  -- each auction read, and what we knew of it before. The modern list numbers every
  -- auction, but a number isn't one line: a stack of commodities that sells in parts
  -- (x20, then x46, then x85...) lists every sold part under the stack's number, next
  -- to what's still up. So: first the same number AND the same line (size, price, sold
  -- or not); then, for what's still up, the same number alone (part of it sold).
  -- (Matching by number alone, every read took those parts for new sales and added
  -- them to Mail on the way again.)
  local prevOf, used = {}, {}
  local exact, live, posted = {}, {}, {}
  for _, p in ipairs(old) do
    if p.aid then
      if p.posted then posted[p.aid] = p.posted end
      local k = p.aid .. "|" .. key(p) .. "|" .. (p.sold and "s" or "u")
      exact[k] = exact[k] or {}
      table.insert(exact[k], p)
      if not p.sold then live[p.aid] = live[p.aid] or {}; table.insert(live[p.aid], p) end
    end
  end
  for _, e in ipairs(list) do
    local same = e.aid and exact[e.aid .. "|" .. key(e) .. "|" .. (e.sold and "s" or "u")]
    local p = same and table.remove(same, 1)
    if p then used[p] = true; prevOf[e] = p end
  end
  for _, e in ipairs(list) do
    if not prevOf[e] and e.aid and not e.sold then
      for i, p in ipairs(live[e.aid] or {}) do
        if not used[p] and (e.q or 0) < (p.q or 0) then
          -- part of it sold: the rest keeps when it was posted and ends, and the
          -- deposit stays with what's still up
          used[p] = true
          table.remove(live[e.aid], i)
          prevOf[e] = { posted = p.posted, expLo = p.expLo, expHi = p.expHi, dep = p.dep, dur = p.dur }
          break
        end
      end
    end
  end
  -- the rest (the classic list has no numbers) by item, size and price
  local pool = {}
  for _, p in ipairs(old) do
    if not used[p] then
      local k = key(p)
      pool[k] = pool[k] or {}
      table.insert(pool[k], p)
    end
  end
  -- Identical stacks (same item, size and price) can't be told apart, so a sold one
  -- is matched to a copy we already have as sold, an unsold one to an unsold copy,
  -- before any other. Pairing them across that (the game's order isn't ours) marked
  -- a stack still up as sold and counted the same sale twice.
  local function sameSold(e, p) return (e.sold and true or false) == (p.sold and true or false) end
  for pass = 1, 2 do
    for _, e in ipairs(list) do
      if not prevOf[e] then
        local same = pool[key(e)] or {}
        for i, p in ipairs(same) do
          -- (two numbered auctions with different numbers are never the same one)
          if not (e.aid and p.aid and e.aid ~= p.aid) and (pass == 2 or sameSold(e, p)) then
            prevOf[e] = table.remove(same, i)
            break
          end
        end
      end
    end
  end
  -- What's left of a stack that sold in part is the same auction, smaller: the same
  -- item at the same price each, fewer of them. It keeps when it was posted and ends.
  for _, e in ipairs(list) do
    if not prevOf[e] and not e.sold and (e.buy or 0) > 0 then
      for _, same in pairs(pool) do
        for i, p in ipairs(same) do
          if not (e.aid and p.aid and e.aid ~= p.aid) and p.id == e.id and p.n == e.n and (p.q or 0) > (e.q or 0) and (p.buy or 0) > 0
            and math.abs(unitPrice(p) - unitPrice(e)) < 0.5 then
            prevOf[e] = { expLo = p.expLo, expHi = p.expHi, posted = p.posted, dep = p.dep, dur = p.dur }
            table.remove(same, i)
            break
          end
        end
        if prevOf[e] then break end
      end
    end
  end
  for _, e in ipairs(list) do
    local prev = prevOf[e]
    if prev then
      e.aid = e.aid or prev.aid
      e.expLo, e.expHi, e.posted, e.soldAt, e.dep, e.due, e.dur = prev.expLo, prev.expHi, prev.posted, prev.soldAt, prev.dep, prev.due, prev.dur
    else
      if fresh and e.tl and POSTED_FOR[e.tl] then
        e.posted = now
        e.expLo, e.expHi = now + POSTED_FOR[e.tl], now + POSTED_FOR[e.tl]
      end
      e.dep = self:TakeDeposit(e)
    end
    -- Every part of this auction went up together, including newly seen sold lines.
    e.posted = e.posted or posted[e.aid]
    if e.secs then
      e.expLo, e.expHi = now + e.secs, now + e.secs
      e.secs = nil
    elseif e.tl and A.TIME_LEFT[e.tl] then
      -- each read narrows when it ends: within this range now, and every earlier one
      local lo, hi = now + A.TIME_LEFT[e.tl][1], now + A.TIME_LEFT[e.tl][2]
      local nlo, nhi = math.max(e.expLo or lo, lo), math.min(e.expHi or hi, hi)
      if nlo > nhi then nlo, nhi = lo, hi end
      e.expLo, e.expHi = nlo, nhi
    end
    e.m = market
    if e.sold and not (prev and prev.sold) then
      -- a sale new to our copy: the one a notice guessed at, or one made while we
      -- weren't watching (offline, or before AuctionX knew the auction)
      self:Confirm(e, market)
    elseif prev and prev.sold then
      -- the stack a notice guessed at: sold whole if the list says so too
      if e.sold and prev.guessSold then self:Confirm(e, market, true) else e.guessSold = prev.guessSold end
      e.sold = true
    end
    if e.aid and requested[e.aid] and not e.sold then requested[e.aid] = e end
  end
  local cancelled = {}
  for k, request in pairs(legacyRequests) do
    local count = now <= request.untilTime and request.count or 0
    for _, e in ipairs(pool[k] or {}) do
      if count > 0 and not e.sold and not e.aid then
        recordCancel(e)
        cancelled[e] = true
        count = count - 1
      end
    end
    request.count = count
    if count == 0 then legacyRequests[k] = nil end
  end
  -- Auctions no longer listed, past their end, that you didn't cancel: they ran out or
  -- sold while you were away, and the stack or its money is in your mailbox now. Until a
  -- mailbox is opened they count as on their way back by mail, as at login (A:Login).
  -- (Dropped, the P&L wrote off their whole cost at the next check before the mailbox,
  -- and a sale read from the mail afterwards counted as farming.)
  -- One not yet at its end, up since before this login and gone with no sale notice, sold
  -- while you were away: the same. (Only those: your list read a moment after you post
  -- can be one asked for before, without the new auction, which is still up.)
  for _, same in pairs(pool) do
    for _, p in ipairs(same) do
      local ended = p.expLo or p.expHi
      ended = ended and ended <= now
      local before = A.loginAt and p.posted and p.posted < A.loginAt
      local partly = p.guessSold and (p.q or 1) > 1
      if (not p.sold or partly) and (ended or before) and not cancelled[p]
        and not (p.aid and (requested[p.aid] or canceledIDs[p.aid])) then
        local m = self:AddIncoming(p, nil, true)
        m.due, m.away = math.min(now, p.expHi or now), true
        m.lo, m.hi = p.expLo, p.expHi -- (when it ended: its expiry mail was sent then)
      end
    end
  end
  d.lists[market] = list
  d.seen[market] = now
  A.DropDoubledMail(d, market, list, now)
  FI:Fire("FI_AUCTIONS_CHANGED")
end

-- The list is the truth about sales whose mail hasn't come yet: each sold line is one
-- mail. Mail on the way holding more of a sale (same item, size and amount) than the
-- list shows sold is doubled: older versions added the parts of a stack that sold
-- in parts again on every read. The extras go (the oldest copy stays).
function A.DropDoubledMail(d, market, list, now)
  local listed = {}
  for _, e in ipairs(list) do
    if e.sold then
      local k = (e.id or e.n) .. ":" .. (e.q or 0) .. ":" .. (grossOf(e) or 0)
      listed[k] = (listed[k] or 0) + 1
    end
  end
  local seenK, keep = {}, {}
  for _, m in ipairs(d.incoming or {}) do
    local drop = false
    if not m.expired and not m.guess and (m.m or market) == market and (m.due or 0) > now then
      local k = (m.id or m.n) .. ":" .. (m.q or 0) .. ":" .. (m.gross or 0)
      if listed[k] then
        seenK[k] = (seenK[k] or 0) + 1
        drop = seenK[k] > listed[k]
      end
    end
    if not drop then keep[#keep + 1] = m end
  end
  if #keep < #(d.incoming or {}) then d.incoming = keep end
end

-- Deposits. The game never lists what you paid to post, so we note it as you post
-- (the same amount the Auction House window shows) and attach it to the new auction
-- the next time we read your list. Auctions posted before that have no deposit known.
A.pending = {}
local PENDING_FOR = 120 -- a post we haven't seen appear in the list by then is dropped

function A:NotePost(q, buy, dep, stacks)
  if not dep or dep <= 0 then return end
  local now = time()
  for i = #self.pending, 1, -1 do
    if now - self.pending[i].t > PENDING_FOR then table.remove(self.pending, i) end
  end
  for _ = 1, math.max(1, stacks or 1) do
    self.pending[#self.pending + 1] = { q = q, buy = buy or 0, dep = dep, t = now }
  end
end

-- What posting one costs, learned from your own posts: the deposit as a share of the
-- item's vendor price (the game prices deposits from it), the median of what we saw.
-- nil until you've posted something with us watching. The deposit comes back when it
-- sells; it's lost if it expires.
-- Each post we see is kept (saved, the last few dozen per auction house) with how long
-- it went up for: the deposit grows with the time, so a rate is per duration. (It used
-- to be learned only from the auctions up right now, so it was forgotten whenever none
-- were, and 2-hour and 24-hour posts were mixed.) Auctions up from before we kept posts
-- still count where no post was seen.
-- The rate is worked out once per market and kept until your auctions change (Deals,
-- Resets and the Lab ask for every item: going over all your auctions each time was slow).
local SEEN_KEEP = 40
local depositRates, depositFrom = {}, nil
local waitingVendor = {} -- items whose vendor price hadn't loaded when the rate was worked out
local function forgetRates() depositRates, waitingVendor = {}, {} end
FI:On("FI_AUCTIONS_CHANGED", forgetRates)
FI:On("GET_ITEM_INFO_RECEIVED", function(_, id, success)
  if success ~= false and waitingVendor[id] then forgetRates() end
end)

-- the posts we've seen on one auction house: { id, q (one stack), dep, dur }, oldest first
local function postsSeen(market)
  local home = FI:Market("home")
  home.depositSeen = home.depositSeen or {}
  local list = home.depositSeen[market]
  if not list then list = {}; home.depositSeen[market] = list end
  return list
end

-- dur: how long it went up for, as the game's posting call takes it (nil: not known)
function A:NoteDeposit(id, q, dep, dur, market)
  if not id or not q or q <= 0 or not dep or dep <= 0 then return end
  local list = postsSeen(market or FI.ahMarket or "home")
  list[#list + 1] = { id = id, q = q, dep = dep, dur = dur }
  while #list > SEEN_KEEP do table.remove(list, 1) end
  forgetRates()
end

local function median(ratios)
  if #ratios == 0 then return false end
  table.sort(ratios)
  return ratios[math.floor((#ratios + 1) / 2)]
end
local function ratio(id, q, dep)
  local v = select(11, FI.GetItemInfo(id))
  if not v then waitingVendor[id] = true; return nil end
  if v > 0 then return dep / (v * q) end
end

-- dur nil: the duration of your latest post there (what the AH window offers next)
local function depositRate(auctions, market, dur)
  local seen = postsSeen(market)
  if dur == nil then
    for i = #seen, 1, -1 do
      if seen[i].dur ~= nil then dur = seen[i].dur break end
    end
  end
  local ratios = {}
  for _, p in ipairs(seen) do
    if type(p) == "table" and p.id and (p.q or 0) > 0 and (p.dep or 0) > 0 and p.dur == dur then
      ratios[#ratios + 1] = ratio(p.id, p.q, p.dep)
    end
  end
  if #ratios > 0 then return median(ratios) end
  -- (nothing seen posted for that long: the auctions you have up, as before)
  for _, d in pairs(auctions or {}) do
    local list = type(d) == "table" and d.lists and d.lists[market]
    for _, e in ipairs(type(list) == "table" and list or {}) do
      if type(e) == "table" and e.dep and e.dep > 0 and e.id and e.q and e.q > 0 and (dur == nil or e.dur == nil or e.dur == dur) then
        ratios[#ratios + 1] = ratio(e.id, e.q, e.dep)
      end
    end
  end
  return median(ratios)
end

-- The deposit to post one of an item: nil when not known yet (no post seen, or the
-- item's vendor price hasn't loaded; it used to say 0 then). dur: as the posting call
-- takes it; nil: what you posted for last.
function A:DepositEach(itemID, market, dur)
  market = market or FI.market or "home"
  local auctions = FI:Market("home").auctions
  if auctions ~= depositFrom then forgetRates(); depositFrom = auctions end
  local k = market .. "|" .. tostring(dur)
  local rate = depositRates[k]
  if rate == nil then
    rate = depositRate(auctions, market, dur)
    depositRates[k] = rate
  end
  if not rate then return nil end
  local v = select(11, FI.GetItemInfo(itemID))
  if v == nil then return nil end
  if v <= 0 then return 0 end
  return math.floor(v * rate + 0.5)
end

-- the deposit noted for a newly seen auction, if we posted it moments ago
function A:TakeDeposit(e)
  local now = time()
  for i, p in ipairs(self.pending) do
    if now - p.t <= PENDING_FOR and p.q == e.q and p.buy == (e.buy or 0) then
      table.remove(self.pending, i)
      return p.dep
    end
  end
  return nil
end

-- An auction you just posted goes into our copy straight away, so a sale minutes
-- later is known (quantity, price) even before we next read your list. The next
-- read matches it and keeps what we noted (when posted, deposit).
-- fullName: the item's name as the posting window has it (gear with a random suffix
-- has one of its own, which the sale notice and the AH mail use)
-- dur: how long it went up for, as the posting call took it
function A:AddPosted(id, q, buy, minBid, dep, stacks, fullName, dur)
  if not id or not q then return end
  local name = (type(fullName) == "string" and fullName ~= "") and fullName or FI:ItemName(id)
  if not name then name = FI.GetItemInfo(id) end
  if not name then return end
  local market = FI.ahMarket or "home"
  local d = self:Data()
  d.lists[market] = d.lists[market] or {}
  local now = time()
  for _ = 1, math.max(1, stacks or 1) do
    table.insert(d.lists[market], {
      id = id, n = name, q = q, buy = buy or 0, bid = 0, minBid = minBid or 0,
      posted = now, dep = dep, m = market, dur = dur,
    })
  end
  self:NotePost(q, buy, dep, stacks)
  self:NoteDeposit(id, q, dep, dur, market)
  FI:Fire("FI_AUCTIONS_CHANGED")
  -- No request for the real list here. The AH takes one request at a time and drops
  -- the rest, so asking right after a post could swallow the search you make next
  -- and leave it on "Searching...". What we noted above is enough until the list is
  -- next read: when you open the game's Auctions tab, or the AH again.
end

-- Classic AH: PostAuction(minBid, buyout, runTime, stackSize, numStacks). The item is
-- still in the sell slot as the call returns, so the game can still price its deposit.
if hooksecurefunc and PostAuction then
  hooksecurefunc("PostAuction", function(minBid, buyout, runTime, stackSize, numStacks)
    local dep
    if CalculateAuctionDeposit then
      local ok, all = pcall(CalculateAuctionDeposit, runTime, stackSize, numStacks)
      dep = ok and all or nil
      -- some clients price all the stacks at once: we want one stack's
      if dep and numStacks and numStacks > 1 then
        local ok1, one = pcall(CalculateAuctionDeposit, runTime, stackSize, 1)
        dep = (ok1 and one) or math.floor(dep / numStacks)
      end
    end
    local id, name
    if GetAuctionSellItemInfo then
      local ok, sellName, _, _, _, _, _, _, itemID = pcall(GetAuctionSellItemInfo)
      id = ok and itemID or nil
      name = ok and sellName or nil
    end
    if id then
      A:AddPosted(id, stackSize or 1, buyout, minBid, dep, numStacks, name, runTime)
    else
      A:NotePost(stackSize or 1, buyout, dep, numStacks)
    end
  end)
end

-- Modern AH: PostCommodity(itemLocation, duration, quantity, unitPrice) and
-- PostItem(itemLocation, duration, quantity, bid, buyout). The hook runs as the call
-- returns, while the item is still in its bag slot waiting on the server.
local CA = C_AuctionHouse
local function locItem(loc)
  if not loc or not C_Item or not C_Item.GetItemID then return nil end
  local ok, id = pcall(C_Item.GetItemID, loc)
  return ok and id or nil
end
if hooksecurefunc and CA and CA.PostCommodity then
  hooksecurefunc(CA, "PostCommodity", function(loc, duration, quantity, unitPrice)
    local id = locItem(loc)
    if not id or not quantity or not unitPrice then return end
    local dep
    if CA.CalculateCommodityDeposit then
      local ok, v = pcall(CA.CalculateCommodityDeposit, id, duration, quantity)
      dep = ok and v or nil
    end
    A:AddPosted(id, quantity, unitPrice * quantity, 0, dep, 1, nil, duration)
  end)
end
-- One PostItem call. Several of an item that doesn't stack go up as that many auctions of
-- one (the game's multisell), each at the buyout given; anything else is one auction.
function A:AddItemPost(id, quantity, buy, bid, dep, name, dur)
  if quantity > 1 and select(8, FI.GetItemInfo(id)) == 1 then
    self:AddPosted(id, 1, buy, bid, dep and math.floor(dep / quantity), quantity, name, dur)
  else
    self:AddPosted(id, quantity, buy, bid, dep, 1, name, dur)
  end
end
if hooksecurefunc and CA and CA.PostItem then
  hooksecurefunc(CA, "PostItem", function(loc, duration, quantity, bid, buyout)
    local id = locItem(loc)
    if not id then return end
    local dep
    if CA.CalculateItemDeposit then
      local ok, v = pcall(CA.CalculateItemDeposit, loc, duration, quantity)
      dep = ok and v or nil
    end
    local link
    if C_Item and C_Item.GetItemLink then
      local ok, l = pcall(C_Item.GetItemLink, loc)
      link = ok and type(l) == "string" and l or nil
    end
    A:AddItemPost(id, quantity or 1, buyout or 0, bid or 0, dep, link and link:match("%[(.-)%]"), duration)
  end)
end
local tries, retry = 0, nil
function A:Read()
  if not FI.ahOpen then return end
  local read
  -- the classic owner list when the client has it: its prices are per auction, as
  -- the game's Auctions tab shows them. (Some clients also have the modern list, but
  -- there its buyout can already be the whole auction's, which counted it twice.)
  if GetNumAuctionItems and GetAuctionItemInfo then
    read = readLegacy
  elseif C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions then
    read = readModern
  else
    return
  end
  -- A few items still loading: read again in a moment. A list that still isn't whole
  -- after that is NOT saved: the auctions it missed would look sold or gone (an empty
  -- answer would have wiped them all). The next update of your list tries again.
  local ok, list, complete = pcall(read)
  if not ok or not complete then
    if retry then return end -- (one retry at a time, however many updates come)
    if tries < 3 then
      tries = tries + 1
      local token = {}
      retry = token
      C_Timer.After(1, function()
        if retry ~= token then return end
        retry = nil
        A:Read()
      end)
    else
      tries = 0
    end
    return
  end
  tries, retry = 0, nil
  self:Update(FI.ahMarket or "home", list, self.readThisVisit)
  self.readThisVisit = true
end

-- Ask the game for your auctions (it answers with AUCTION_OWNED_LIST_UPDATE)
function A:Query(waited)
  if not FI.ahOpen then return false end
  -- not while a buy popup is open or a purchase is on its way: the server fails the
  -- purchase if another request goes in meanwhile. Ask once it's done.
  local Q = FI.QuickBuy
  if Q and Q.Busy and Q:Busy() and (waited or 0) < 30 then
    C_Timer.After(1, function() A:Query((waited or 0) + 1) end)
    return true
  end
  A.queryT = GetTime()
  if GetOwnerAuctionItems then
    return (pcall(GetOwnerAuctionItems, 0))
  elseif C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
    return (pcall(C_AuctionHouse.QueryOwnedAuctions, {}))
  end
  return false
end

FI:On("FI_AH_OPEN", function()
  A.readThisVisit = false
  -- AuctionX: no query by itself; the list is read when the game sends it (your
  -- Auctions tab) or when you click Refresh on the terminal's Auctions page
end)
FI:On("FI_AH_CLOSED", function()
  legacyRequests, requested, canceledIDs = {}, {}, {}
  tries, retry = 0, nil
  A.readThisVisit = false
  A:FlushAwaiting(true) -- the list can't be read any more: say the held lines now
end)
for _, e in ipairs({ "AUCTION_OWNED_LIST_UPDATE", "OWNED_AUCTIONS_UPDATED" }) do
  FI:On(e, function() A.cancelBusy = nil; FI:Debounce("ownedAuctions", 0.3, function() A:Read() end) end)
end

-- Cancel one of your auctions: one click on its Cancel button = one cancel. Works only
-- at the Auction House it's on. Returns true when the cancel was sent, else false and why.
-- Modern list: by the auction's number. Classic list: the owner-list line with the same
-- item, size and buyout (identical stacks are interchangeable); one at a time until the
-- game sends the list again, as the lines renumber after a cancel.
A.CANCEL_WAIT = 3
function A:Cancel(e)
  if not e or e.sold then return false, "That auction has already sold." end
  if not FI.ahOpen then return false, "Open the Auction House to cancel an auction." end
  if (e.m or "home") ~= (FI.ahMarket or "home") then
    return false, "That auction is on the other auction house: cancel it there."
  end
  local CA = C_AuctionHouse
  if e.aid and CA and CA.CancelAuction then
    if CA.CanCancelAuction then
      local okc, can = pcall(CA.CanCancelAuction, e.aid)
      if okc and can == false then return false, "The game won't cancel that auction right now." end
    end
    local ok = pcall(CA.CancelAuction, e.aid)
    if not ok then return false, "The game refused the cancel. Click Refresh and try again." end
    e.cancelAt = GetTime()
    FI:Fire("FI_AUCTIONS_CHANGED")
    return true
  end
  if CancelAuction and GetNumAuctionItems and GetAuctionItemInfo then
    if self.cancelBusy and GetTime() - self.cancelBusy < A.CANCEL_WAIT then
      return false, "One moment: the last cancel is still going through."
    end
    local n = GetNumAuctionItems("owner") or 0
    for i = 1, n do
      local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, saleStatus, itemID = GetAuctionItemInfo("owner", i)
      if itemID == e.id and (count or 1) == (e.q or 1) and (buyout or 0) == (e.buy or 0) and saleStatus ~= 1 then
        local ok = pcall(CancelAuction, i)
        if not ok then return false, "The game refused the cancel. Click Refresh and try again." end
        self.cancelBusy = GetTime()
        e.cancelAt = GetTime()
        FI:Fire("FI_AUCTIONS_CHANGED")
        return true
      end
    end
    self:Query()
    return false, "AuctionX is reading your auctions from the Auction House: click Cancel again in a moment."
  end
  return false, "This game client has no way to cancel auctions from an addon."
end

-- a cancel sent moments ago that the game hasn't answered yet
function A.Cancelling(e)
  return e.cancelAt ~= nil and GetTime() - e.cancelAt < 10
end

-- Cancelled: off the copy at once. Asking for the list again is only the fallback, as the
-- AH drops whatever else is asked in the same moment (see AddPosted).
function A:OnCanceled(aid)
  if aid and canceledIDs[aid] then return end
  local removed
  for _, list in pairs(self:Data().lists) do
    for i = #list, 1, -1 do
      if aid and list[i].aid == aid and not list[i].sold then
        removed = table.remove(list, i)
      end
    end
  end
  removed = removed or requested[aid]
  if removed then
    canceledIDs[aid], requested[aid] = true, nil
    recordCancel(removed)
    FI:Fire("FI_AUCTIONS_CHANGED")
  end -- AuctionX: no requery by itself (the next read is a click or the page's auto refresh)
end
FI:On("AUCTION_CANCELED", function(_, aid) A:OnCanceled(aid) end)

-- Hand the stack over to the mailbox snapshot once its attachment is visible.
-- A repeat read of the same mail cannot acknowledge another identical stack.
local function readReturns() FI.Ledger:SnapshotMail(false) end
local lastReturnRead
FI:On("MAIL_INBOX_UPDATE", function()
  for _, m in ipairs(A:Data().incoming) do
    if m.canceled then
      -- Auto-loot can take the attachment before the debounced invoice read, so the
      -- first update is read at once. An addon emptying the mailbox fires dozens in a
      -- row: those share one read, a moment later.
      local now = GetTime and GetTime()
      if now and lastReturnRead and now - lastReturnRead < 0.3 then
        FI:Debounce("canceledReturns", 0.3, readReturns)
      else
        lastReturnRead = now
        readReturns()
      end
      break
    end
  end
end)
local RETURN_COLLECTED = 3600
function A:ReceiveCanceled(returns, previous, complete)
  local arrived = {}
  for k, count in pairs(returns) do arrived[k] = count - (previous[k] or 0) end
  local incoming = self:Data().incoming
  local changed = false
  for i = #incoming, 1, -1 do
    local m = incoming[i]
    if m.canceled then
      local k = m.n .. "|" .. (m.q or 1)
      if (arrived[k] or 0) > 0 then
        table.remove(incoming, i)
        arrived[k] = arrived[k] - 1
        changed = true
      elseif (complete and (returns[k] or 0) == 0 and time() - m.due > RETURN_COLLECTED)
        or (not complete and time() - m.due > KEEP_MAIL) then
        -- a cancelled stack is mailed back at once. A whole mailbox with no such mail
        -- an hour on: it was collected where we couldn't see (another addon emptied
        -- the mailbox, or it was read on a reload). Kept, it would count as held for good.
        -- A mailbox too full to read whole can't say so: there it's let go after days
        -- (also a stack that came back as several attachments, which no mail matches).
        table.remove(incoming, i)
        changed = true
      end
    end
  end
  if changed then FI:Fire("FI_AUCTIONS_CHANGED") end
end

-- ---------------------------------------------------------------------------
-- Sales and the mail they turn into
-- ---------------------------------------------------------------------------
---@param e table  the auction (or what we know of it)
---@param soldAt integer?  nil: sold at some point before now
---@return AXT.IncomingMail
function A:AddIncoming(e, soldAt, expired)
  local d = self:Data()
  local gross = grossOf(e)
  -- a sale's mail pays the price, less the AH cut, plus the deposit back
  local m = {
    id = e.id, n = e.n, q = e.q, m = e.m, soldAt = soldAt, dep = e.dep,
    gross = not expired and gross or nil,
    net = (not expired and gross) and (gross - A.Fee(e) + (e.dep or 0)) or nil,
    due = expired and time() or ((soldAt or time()) + A.MAIL_DELAY),
    approx = (not expired and soldAt == nil) or nil,
    expired = expired or nil,
  }
  d.incoming[#d.incoming + 1] = m
  return m
end

-- Your unsold auctions of an item, cheapest each first: a buyer takes the cheapest
local function unsoldOf(name)
  local list = {}
  for _, e in ipairs(A:All()) do
    if e.n == name and not e.sold then list[#list + 1] = e end
  end
  table.sort(list, function(a, b) return unitPrice(a) < unitPrice(b) end)
  return list
end

-- Sale notices for a stack, held back at the AH until the list says how many went
A.awaiting = {}  -- { m = the guessed mail, t = GetTime(), fallback = the line if the list never says }
A.HIDE = "\001auctionx-hide" -- in place of a line: show nothing now, ours follows
local CONFIRM_WAIT = 4

-- our own sale line, where the game's would have gone
local function say(text)
  if FI.settings.saleAlerts == false then return end
  local cf = DEFAULT_CHAT_FRAME
  if not (cf and cf.AddMessage) then return end
  local c = ChatTypeInfo and ChatTypeInfo.SYSTEM
  cf:AddMessage(text, c and c.r or 1, c and c.g or 1, c and c.b or 0)
end

local function soldLine(m)
  local link = (m.id and FI:ItemLink(m.id)) or m.n
  local q = m.q or 1
  -- kept short (3.17.1): "Sold [item] 94s96c"; how many only when more than one
  if not m.gross then return q > 1 and ("Sold %s x%d"):format(link, q) or ("Sold %s"):format(link) end
  if q > 1 then return ("Sold %s x%d %s"):format(link, q, FI.Coins(m.gross)) end
  return ("Sold %s %s"):format(link, FI.Coins(m.gross))
end

-- A sold auction in a fresh read of your list. If a sale notice guessed at it, the
-- guess gives way to what the list says: how many went (a stack can sell in part),
-- at the price each we knew, at the time the notice came. `whole`: the very stack the
-- notice marked, now listed as sold.
function A:Confirm(e, market, whole)
  local d = self:Data()
  local guess
  for _, m in ipairs(d.incoming) do
    if m.guess and m.n == e.n and (m.m or market) == market then guess = m break end
  end
  if not guess then
    if not whole then
      local m = self:AddIncoming(e, nil)
      -- where the list says when a sold auction's mail arrives, that's exact
      if e.mailAt and e.expHi then m.due, m.approx = e.expHi, nil end
      e.due = m.due
    end
    return
  end
  guess.guess = nil
  e.soldAt = e.soldAt or guess.soldAt
  e.due = guess.due
  if not whole then
    -- The list knows what went: how many, and what was paid for them. Without an
    -- amount, a part of the stack is its share of the stack's price.
    local q = e.q or guess.q
    local gross = (e.buy and e.buy > 0) and e.buy or guess.gross
    local part = guess.q and q and q < guess.q
    if part and not (e.buy and e.buy > 0) and guess.gross then
      gross = math.floor(guess.gross / guess.q * q + 0.5)
    end
    if gross and (q ~= guess.q or gross ~= guess.gross) then
      guess.q, guess.gross = q, gross
      -- (the deposit comes back with the rest of the stack, not with this mail)
      if part then guess.dep = nil end
      guess.net = gross - math.floor(gross * A.CutRate(market)) + (guess.dep or 0)
    end
  end
  for i, w in ipairs(self.awaiting) do
    if w.m == guess then
      table.remove(self.awaiting, i)
      say(soldLine(guess))
      break
    end
  end
end

-- held lines the list never settled (not read in time): say what we do know
function A:FlushAwaiting(all)
  local now = GetTime()
  local due = {}
  for i = #self.awaiting, 1, -1 do
    local w = self.awaiting[i]
    if all or now - w.t >= CONFIRM_WAIT - 0.1 then
      table.insert(due, 1, w)
      table.remove(self.awaiting, i)
    end
  end
  for _, w in ipairs(due) do say(w.fallback) end
end

-- "A buyer has been found for your auction of X." Records the sale and returns the
-- line that replaces the game's in chat (A.HIDE: nothing now, the line follows once
-- your auction list has said how many went).
function A:OnSold(name, now)
  now = now or time()
  local list = unsoldOf(name)
  local e = list[1]
  local text
  if e then
    e.sold, e.soldAt, e.guessSold = true, now, true
    local m = self:AddIncoming(e, now)
    e.due = m.due
    m.guess = true
    local link = (e.id and FI:ItemLink(e.id)) or name
    -- a stack can sell in part, and the game's line doesn't say how many went, so a
    -- stack shows the price each. Kept short (3.17.1): "Sold [item] 94s96c"; with
    -- several stacks of it up the guess may name the wrong one, the Auctions page has it.
    local stack = (e.q or 1) > 1
    if m.gross and stack then
      text = ("Sold %s %s each"):format(link, FI.Coins(math.floor(m.gross / e.q + 0.5)))
    elseif m.gross then
      text = ("Sold %s %s"):format(link, FI.Coins(m.gross))
    else
      text = ("Sold %s"):format(link)
    end
    -- at the AH your list is about to be read again and says exactly how many went:
    -- hold the line for that, and fall back to this one if it doesn't come
    if stack and FI.ahOpen then
      self.awaiting[#self.awaiting + 1] = { m = m, t = GetTime(), fallback = text }
      C_Timer.After(CONFIRM_WAIT, function() A:FlushAwaiting() end)
      text = A.HIDE
    end
  else
    -- not in our copy: put up before AuctionX last read your auctions
    -- a guess too: when the list is next read, the auction it names fills it in
    -- (how many, the price) instead of counting the sale a second time
    self:AddIncoming({ n = name }, now).guess = true
    text = ("Sold %s"):format(name)
  end
  FI:Fire("FI_AUCTIONS_CHANGED")
  return text
end

-- Expiry mails already accounted for (see A:ReadExpired), so one is never taken twice
local SENT_SLACK = 300 -- seconds: when a mail was sent, worked out from its days left
local DEP_LASTS = 30 * 86400 -- AH mail lasts 30 days
local function sentMails(d, now)
  d.depMails = d.depMails or {}
  for i = #d.depMails, 1, -1 do
    if now - (d.depMails[i].sent or 0) > DEP_LASTS then table.remove(d.depMails, i) end
  end
  return d.depMails
end

-- "Your auction of X has expired." The one that was due to end first goes, and its
-- deposit with it: the AH keeps the deposit of an auction that runs out, as it does
-- one you cancel.
function A:OnExpired(name)
  local best, bestList, bestIdx
  for _, list in pairs(self:Data().lists) do
    for i, e in ipairs(list) do
      if e.n == name and not e.sold and (not best or (e.expHi or math.huge) < (best.expHi or math.huge)) then
        best, bestList, bestIdx = e, list, i
      end
    end
  end
  if best then
    table.remove(bestList, bestIdx)
    if FI.Ledger then FI.Ledger:RecordLostDeposit(best) end
    -- (its expiry mail, sent now, already had its deposit counted)
    if (best.dep or 0) > 0 then
      local now = time()
      table.insert(sentMails(self:Data(), now), { n = name, sent = now })
    end
  end
  self:AddIncoming(best or { n = name }, nil, true)
  FI:Fire("FI_AUCTIONS_CHANGED")
end

-- the game's sentences, as patterns ("%s" becomes the item name)
local function pattern(fmt)
  if not fmt then return nil end
  local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)")
  return "^" .. p .. "$"
end
-- the client's own wording first, then the English text as a fallback
local function patterns(global, english)
  local list = {}
  if global then list[#list + 1] = pattern(global) end
  if global ~= english then list[#list + 1] = pattern(english) end
  return list
end
A.SOLD_ALL = patterns(_G.ERR_AUCTION_SOLD_S, "A buyer has been found for your auction of %s.")
A.EXPIRED_ALL = patterns(_G.ERR_AUCTION_EXPIRED_S, "Your auction of %s has expired.")
A.SOLD, A.EXPIRED = A.SOLD_ALL[1], A.EXPIRED_ALL[1]

-- the item name in one of the game's sentences (colour codes, links and stray spaces aside)
local function clean(msg)
  return (msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h%[?(.-)%]?|h", "%1")
    :gsub("^%s+", ""):gsub("%s+$", ""))
end
local function matchAny(msg, list)
  for _, p in ipairs(list) do
    local name = msg:match(p)
    if name then return name end
  end
end
function A.SoldName(msg) return matchAny(clean(msg), A.SOLD_ALL) end
function A.ExpiredName(msg) return matchAny(clean(msg), A.EXPIRED_ALL) end

-- Every line printed in every chat window comes past here (the combat log too), and
-- nearly none is an auction notice. Each sentence's longest plain stretch of words
-- ("A buyer has been found for your auction of ") is looked for first, as plain text:
-- a line without any of them is let go before any pattern work.
local KEYS = {}
local function addKey(fmt)
  if not fmt then return end
  local best = ""
  for part in (fmt .. "%s"):gmatch("(.-)%%s") do
    part = part:gsub("^%s+", ""):gsub("%s+$", "")
    if #part > #best then best = part end
  end
  if #best >= 6 then KEYS[#KEYS + 1] = best end
end
addKey(_G.ERR_AUCTION_SOLD_S); addKey("A buyer has been found for your auction of %s.")
addKey(_G.ERR_AUCTION_EXPIRED_S); addKey("Your auction of %s has expired.")
local function mayBeNotice(msg)
  if #KEYS == 0 then return true end
  for i = 1, #KEYS do
    if msg:find(KEYS[i], 1, true) then return true end
  end
  return false
end
A.MayBeNotice = mayBeNotice

-- One game line can reach us several ways: the CHAT_MSG_SYSTEM event, the chat filter
-- (once per chat window that shows system messages), and each chat window printing it
-- (some clients print auction notices straight to chat with no event). Each way sees
-- the same lines in the same order within a frame, so "the 2nd copy of this text this
-- frame" names the same sale everywhere: whichever way sees it first records it, and
-- the rest reuse the result. Two sales of the same item at once stay two sales.
local seq, handled, handledOrder = {}, {}, {}
local function lineKey(source, msg)
  local now = GetTime()
  local s = seq[source]
  if not s or s.t ~= now then s = { t = now, n = {} }; seq[source] = s end
  s.n[msg] = (s.n[msg] or 0) + 1
  return msg .. "@" .. now .. "#" .. s.n[msg]
end

-- Records a sold or expired notice once. Returns the line to show instead of the
-- game's for a sale (nil for anything else).
function A:HandleLine(msg, source)
  if not FI.Readable(msg) or not FI.db then return nil end -- (secret lines: see FI.Readable)
  if not mayBeNotice(msg) then return nil end
  local sold = A.SoldName(msg)
  local expired = not sold and A.ExpiredName(msg)
  if not sold and not expired then return nil end
  local k = lineKey(source, msg)
  if handled[k] ~= nil then return handled[k] or nil end
  local text = false
  if sold then text = self:OnSold(sold) else self:OnExpired(expired) end
  handled[k] = text
  handledOrder[#handledOrder + 1] = k
  if #handledOrder > 40 then handled[table.remove(handledOrder, 1)] = nil end
  return text or nil
end

local function alertsOn() return FI.settings.saleAlerts ~= false end

-- What to show instead of a chat line: our sale line, A.HIDE, or nil for the game's own
local function replacement(msg, source)
  local text = A:HandleLine(msg, source)
  if text and alertsOn() then return text end
end

FI:On("CHAT_MSG_SYSTEM", function(_, msg) A:HandleLine(msg, "event") end)

-- The game's "A buyer has been found..." line becomes ours: what sold, how many, for
-- how much. With sale alerts off the game's line shows as it is.
-- The filter and the chat window hook below run inside the game's own chat code,
-- unprotected: an error in them loses the line and pops an error for every system line
-- (a battleground's start prints dozens of "has joined the battle"). So lines we can't
-- read pass untouched, and if reading one fails anyway the game's line still shows.
if ChatFrame_AddMessageEventFilter then
  ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(frame, _, msg, ...)
    if not FI.Readable(msg) then return false end
    if not mayBeNotice(msg) and not (FI.settings and FI.settings.salesDebug) then return false end
    local ok, text = pcall(replacement, msg, "filter:" .. tostring(frame))
    if ok and text then
      if text == A.HIDE then return true end
      return false, text, ...
    end
    return false
  end)
end

-- Chat windows themselves, for notices the client prints without an event.
-- Watched with hooksecurefunc, after the game has printed the line: AuctionX used to
-- put its own function in place of each chat window's AddMessage, and since all of
-- the game's chat goes through it, that tainted the game's own code far beyond chat,
-- and WoW could then blame AuctionX for an action it blocked anywhere (a player
-- placing a sleeping bag got "only available to the Blizzard UI"). A watcher
-- can't change or hold back the line, so on these clients the game's line stays and
-- ours follows it. It still runs inside the game's chat code, so like the filter it
-- skips lines it can't read and never lets an error out.
local hooked = {}
local echoing -- a line we're adding from inside the watcher: not looked at again
local function addOwn(frame, text, ...)
  echoing = true
  pcall(frame.AddMessage, frame, text, ...)
  echoing = false
end
-- what a printed line gets after it: the sales debug echo, and our sale line
local function printed(frame, msg, source, ...)
  if FI.settings.salesDebug and msg:lower():find("auction", 1, true) then
    addOwn(frame, "|cffffd100AuctionX debug:|r " .. msg:gsub("|", "||") .. (A.SoldName(msg) and "  (sold: matched)" or ""))
  end
  local text = replacement(msg, source)
  if text and text ~= A.HIDE then addOwn(frame, text, ...) end
end
function A:HookChatFrames()
  if not hooksecurefunc then return end
  for i = 1, (NUM_CHAT_WINDOWS or 10) do
    local cf = i ~= 2 and _G["ChatFrame" .. i]
    if cf and not cf.isCombatLog and not hooked[cf] and cf.AddMessage then
      hooked[cf] = true
      local source = "print:" .. i
      hooksecurefunc(cf, "AddMessage", function(frame, msg, ...)
        if echoing or not FI.db or not FI.Readable(msg) then return end
        -- (most lines stop here: plain-text checks, no patterns, no pcall)
        if not mayBeNotice(msg) and not FI.settings.salesDebug then return end
        pcall(printed, frame, msg, source, ...)
      end)
    end
  end
end
A:HookChatFrames()
FI:On("PLAYER_LOGIN", function() A:HookChatFrames() end)

-- Mail that has arrived is in your mailbox when you open it: off the list. Very old
-- entries go too (a sale we never heard back about).
FI:On("MAIL_SHOW", function()
  local d = A:Data()
  local now, changed = time(), false
  for i = #d.incoming, 1, -1 do
    local m = d.incoming[i]
    if not m.canceled and m.due <= now then
      table.remove(d.incoming, i); changed = true
      -- one that ended while you were away keeps its deposit until we know: an "Auction
      -- expired" mail for it in this mailbox means the AH kept it (see A:ReadExpired)
      if m.away and (m.dep or 0) > 0 then
        d.awayDeps = d.awayDeps or {}
        table.insert(d.awayDeps, { n = m.n, q = m.q, dep = m.dep, lo = m.lo, hi = m.hi, t = now })
      end
    end
  end
  A.expiredReadWhole = nil
  -- sold auctions whose money has arrived are done (the AH drops them then too).
  -- Not before: the AH still lists them, and the next read would count them again.
  -- A stack only a sale notice marked sold stays until your list is read again: the
  -- notice doesn't say how many went, and a stack often sells in part. Dropped here,
  -- the rest of it, still up, counted nowhere, and the P&L wrote it off as gone.
  for _, list in pairs(d.lists) do
    for i = #list, 1, -1 do
      local e = list[i]
      local partly = e.guessSold and (e.q or 1) > 1
      if e.sold and not partly and (e.due or ((e.soldAt or 0) + A.MAIL_DELAY)) <= now then table.remove(list, i); changed = true end
    end
  end
  if changed then FI:Fire("FI_AUCTIONS_CHANGED") end
  A:ReadExpired()
end)
-- Taking an AH mail: its gold (or the item that came back) is yours now, no longer on
-- the way. Opening the mailbox only clears mail that was due by then, so a sale's gold
-- taken sooner was counted twice on Net Worth (in your gold and as mail) until the
-- mailbox was next opened after its expected time. AuctionX 3.20.0.
-- The inbox is read as it was before the take (the take may already have emptied it).
local inboxSeen = {}
local EXPIRED_SUBJECT = patterns(_G.AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s")
local function mailAt(i)
  local inv, name, _, bid = nil, nil, nil, nil
  if GetInboxInvoiceInfo then
    inv, name, _, bid = GetInboxInvoiceInfo(i)
  end
  local subject = GetInboxHeaderInfo and select(4, GetInboxHeaderInfo(i))
  local item = GetInboxItem and GetInboxItem(i, 1)
  return { inv = inv, name = name, bid = bid, subject = subject, item = item }
end
FI:On("MAIL_INBOX_UPDATE", function()
  inboxSeen = {}
  if not (GetInboxNumItems and GetInboxHeaderInfo) then return end
  for i = 1, (GetInboxNumItems() or 0) do
    inboxSeen[i] = mailAt(i)
  end
end)

function A.ExpiredMailName(subject)
  if type(subject) ~= "string" then return nil end
  for _, p in ipairs(EXPIRED_SUBJECT) do
    local name = subject:match(p)
    if name then return name end
  end
end

-- `mail`: what the mail held ({inv, name, bid, subject, item}). Returns true when an
-- entry on the way was settled by it.
function A:MailTaken(mail)
  if not (FI.db and mail) or mail.done then return false end
  local d = self:Data()
  local pick
  if mail.inv == "seller" and mail.name then
    for i, m in ipairs(d.incoming) do
      if not m.expired and m.n == mail.name then
        -- the very sale (same amount) before any other of that item
        if m.gross and mail.bid and m.gross == mail.bid then
          pick = i
          break
        end
        pick = pick or i
      end
    end
  else
    local name = A.ExpiredMailName(mail.subject)
    if name then
      for i, m in ipairs(d.incoming) do
        if m.expired and m.n == name then
          pick = i
          break
        end
      end
    end
  end
  if not pick then return false end
  mail.done = true -- (the same mail clicked twice settles one entry)
  table.remove(d.incoming, pick)
  FI:Fire("FI_AUCTIONS_CHANGED")
  return true
end

local function taking(index)
  if type(index) ~= "number" then return end
  local mail = inboxSeen[index] or mailAt(index)
  pcall(A.MailTaken, A, mail)
end
if hooksecurefunc then
  for _, fn in ipairs({ "TakeInboxMoney", "TakeInboxItem", "AutoLootMailItem" }) do
    if _G[fn] then hooksecurefunc(fn, taking) end
  end
end


-- The deposits of auctions that ended while you were away. The AH keeps the deposit of
-- one that runs out (online, OnExpired records it from the game's notice) and pays it
-- back with the money of one that sold. So each one's deposit is recorded lost once, when
-- an "Auction expired" mail for it is in the mailbox: the same item and size, sent when
-- that auction ended. A mail taken for one deposit (or whose expiry was seen online) is
-- never taken for another.
function A:ReadExpired()
  local d = self:Data()
  local pending = d.awayDeps
  if not (pending and #pending > 0) or not (GetInboxNumItems and GetInboxHeaderInfo and GetInboxItem) then return end
  local shown, total = GetInboxNumItems()
  shown = shown or 0
  local now = time()
  local taken = sentMails(d, now)
  local fmt = _G.AUCTION_EXPIRED_MAIL_SUBJECT or "Auction expired: %s"
  local changed, whole, absorbed = false, shown > 0 and (total or shown) <= shown, {}
  for i = 1, shown do
    local _, _, _, subject, _, _, daysLeft, items = GetInboxHeaderInfo(i)
    local name, _, _, count = GetInboxItem(i, 1)
    local q = tonumber(count) or 1
    if (tonumber(items) or 0) > 0 and not name then whole = false end -- (not loaded yet)
    if type(name) == "string" and name ~= "" and type(subject) == "string" and type(daysLeft) == "number"
      and (subject == fmt:format(name) or subject == fmt:format(name) .. " (" .. q .. ")") then
      local sent = now - math.max(0, 30 - daysLeft) * 86400
      -- (each mail already accounted for stands for one mail here: two identical
      -- stacks posted together run out together and send two such mails)
      local used = false
      for _, s in ipairs(taken) do
        if not absorbed[s] and s.n == name and math.abs(s.sent - sent) <= SENT_SLACK then absorbed[s], used = true, true break end
      end
      if not used then
        for j, p in ipairs(pending) do
          local hi = p.hi
          local lo = p.lo or (hi and hi - 2 * 86400)
          if p.n == name and (p.q or q) == q and hi and sent >= lo - SENT_SLACK and sent <= hi + SENT_SLACK then
            table.remove(pending, j)
            local mail = { n = name, sent = sent }
            taken[#taken + 1], absorbed[mail] = mail, true
            if FI.Ledger then FI.Ledger:RecordLostDeposit(p, math.min(now, math.floor(sent))) end
            changed = true
            break
          end
        end
      end
    end
  end
  -- a whole mailbox read: what has no expiry mail sold (its deposit came back with the money)
  if whole then A.expiredReadWhole = true end
  if #pending == 0 then d.awayDeps = nil end
  return changed
end
FI:On("MAIL_INBOX_UPDATE", function() A:ReadExpired() end)
FI:On("MAIL_CLOSED", function()
  local d = A:Data()
  local pending = d.awayDeps
  if not pending then return end
  local now = time()
  for i = #pending, 1, -1 do
    if A.expiredReadWhole or now - (pending[i].t or 0) > DEP_LASTS then table.remove(pending, i) end
  end
  if #pending == 0 then d.awayDeps = nil end
  A.expiredReadWhole = nil
end)
-- Mail still expected at login hasn't been seen: no mailbox was opened since it was due
-- (opening one takes it off, above). It's in the mailbox waiting, so it's kept as long
-- as AH mail lasts. (Dropped after 3 days, what it brought - a sale's money, a stack
-- coming back - counted nowhere, and the P&L wrote off what was in it.)
local MAIL_LASTS = 30 * 86400
function A:Login(now)
  local d = self:Data()
  now = now or time()
  A.loginAt = now -- (auctions up since before this are the ones that can have sold unseen)
  for i = #d.incoming, 1, -1 do
    if now - d.incoming[i].due > MAIL_LASTS then table.remove(d.incoming, i) end
  end
  -- auctions long past their end that never came back to us (sold or expired while
  -- you were away): what's in them is in your mailbox now, the stack or its money.
  -- Until a mailbox is opened, it's counted as on its way back by mail.
  for _, list in pairs(d.lists) do
    for i = #list, 1, -1 do
      local e = list[i]
      if e.expHi and now - e.expHi > KEEP_MAIL then
        table.remove(list, i)
        local partly = e.guessSold and (e.q or 1) > 1
        if not e.sold or partly then
          -- (a sold one's money is on its way already)
          local m = self:AddIncoming(e, nil, true)
          m.due, m.away = math.min(now, e.expHi), true
          m.lo, m.hi = e.expLo, e.expHi
        end
      end
    end
  end
end
FI:On("PLAYER_LOGIN", function() A:Login() end)
