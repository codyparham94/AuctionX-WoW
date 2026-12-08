-- Modified for AuctionX on 2026-12-02, 2026-12-04, 2026-12-07, 2026-12-08 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: profit and loss from Auction House mail invoices
-- Every AH sale and purchase arrives as mail with an invoice. When the mailbox is
-- open we read those invoices once each and keep a ledger per character.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Ledger
local L = {}
FI.Ledger = L
local DAY = 86400
local MAIL_DAYS = 30 -- AH mail lasts 30 days, so daysLeft tells us roughly when it was sent

-- who: another of your characters (the Net Worth tab reads every character's
-- positions); nil means the one you're playing
function L:Data(who)
  local realm = FI:Realm()
  who = who or FI:Me()
  realm.ledger = realm.ledger or {}
  local d = realm.ledger[who]
  if not d then
    d = { entries = {}, seen = {} }
    realm.ledger[who] = d
  end
  return d
end

-- entries: flat list of { t, kind ("sale"|"buy"|"craft"|"use"|"de"), item, qty, gross, fee, deal }
-- (also "sent"/"got": bought units mailed to, or from, another of your characters;
-- see "Mailed to your own characters" below)
-- deal = true: a purchase of something you'd just opened from the Deals tab
local DEAL_WINDOW = 3 * DAY
function L:TagDeal(d, e)
  local picked = e.k == "buy" and d.dealPicks and d.dealPicks[e.i]
  if picked and e.t >= picked - 300 and e.t - picked <= DEAL_WINDOW then e.deal = true end
end

local function add(d, t, kind, item, qty, gross, fee)
  local e = { t = t, k = kind, i = item, q = qty or 1, g = gross or 0, f = fee or 0, v = 2 }
  L:TagDeal(d, e)
  d.entries[#d.entries + 1] = e
end

-- t: when it was lost, if not now (an auction that ran out while you were away)
function L:RecordLostDeposit(e, t)
  if not e.dep or e.dep <= 0 then return end
  add(self:Data(), t or time(), "deposit", e.n, e.q, 0, e.dep)
  FI:Fire("FI_LEDGER_CHANGED")
end

-- The Deals tab calls this when you open a deal on the AH, so buying it afterwards
-- counts as a Deals-tab flip in the P&L.
function L:MarkDeal(itemName)
  if not itemName then return end
  local d = self:Data()
  d.dealPicks = d.dealPicks or {}
  local now = time()
  for name, t in pairs(d.dealPicks) do
    if now - t > DEAL_WINDOW then d.dealPicks[name] = nil end
  end
  d.dealPicks[itemName] = now
end

-- How many items an AH invoice was for. The invoice says (its 11th value); if a
-- client leaves it out, the item attached to a purchase or "(20)" in a sale's subject does.
local function invoiceCount(i, invoiceType, count)
  if type(count) == "number" and count > 0 then return count, true end
  if invoiceType == "buyer" and GetInboxItem then
    local _, _, _, n = GetInboxItem(i, 1)
    if type(n) == "number" and n > 0 then return n, true end
  end
  local _, _, _, subject = GetInboxHeaderInfo(i)
  local n = type(subject) == "string" and tonumber(subject:match("%((%d+)%)%s*$"))
  if n and n > 0 then return n, true end
  return 1, false
end

-- Reading the mailbox. Each AH mail is recognised by what it's for (buyer/seller,
-- item, price, AH cut) plus when it was sent, so reading the same mail again - every
-- time the mailbox opens, or before WoW has finished loading it - never counts it twice.
-- Identical mails sent together (someone buying three of your identical stacks) are
-- counted by how many there are.
local SAME_MAIL = 180 -- seconds: the same mail's send time, worked out on two reads, can drift a little
-- Each mail booked since 0.69 also keeps its own send time (rec.ts). A saved mail
-- whose time no mail in the box has any more was collected: it no longer stands for
-- one in the box. (Without that, a second identical sale or purchase within three
-- minutes of one already collected was taken for it and never booked.)
-- Those saved times aren't tied to a group of mails: every saved time of the same
-- kind, item, price, cut and quantity is pooled, and each mail in the box takes the
-- nearest free one. Only a mail that takes none is new. (Tied to the group their first
-- mail was in, identical mails sent minutes apart and collected newest first split
-- that group on a later read, and part of it was booked again.)
-- Whether daysLeft is precise enough for a smaller margin isn't known yet: until it is,
-- an identical mail sent within this long of one already collected is still taken for it.
local SAME_SEND = 30 -- seconds: one mail's send time, worked out on two reads
local function near(groups, sent)
  for _, group in ipairs(groups or {}) do
    if math.abs(group.t - sent) <= SAME_MAIL then return group end
  end
end

local function mailKey(kind, item, gross, fee)
  return table.concat({kind, item, gross, fee}, "|")
end

-- Keep the saved quantity buckets compatible with older ledgers and market merges.
local function bucket(d, group, qty)
  local rec = group.saved[qty]
  if not rec then
    local key = group.key .. "|" .. qty
    local seen = d.seen[key] or {}
    d.seen[key] = seen
    rec = {t = group.t, n = 0, ts = {}}
    seen[#seen + 1] = rec
    group.saved[qty] = rec
  end
  return rec
end

-- Does a saved record know each of its mails' send times? (Older ones only know the
-- group's: they're matched as before, by count.)
local function timed(rec) return rec.ts ~= nil and #rec.ts == rec.n end

-- Older records linked to a group stand for as many of its mails as they counted.
-- eff[qty]: how many of a record's mails are still in the box.
local function present(g)
  g.eff = {}
  for qty, rec in pairs(g.saved) do g.eff[qty] = rec.n end
end

-- Mails in the box take saved send times (slots): each takes the nearest free one it
-- fits within SAME_SEND, the nearest pairs first, so a mail never takes another mail's
-- time while its own is free. Returns the pairs made.
local function claimNearest(mails, slots, fits)
  local cand = {}
  for mi, m in ipairs(mails) do
    if not m.claimed then
      for si, s in ipairs(slots) do
        local gap = math.abs(m.sent - s.t)
        if not s.used and gap <= SAME_SEND and fits(m, s) then cand[#cand + 1] = { gap = gap, mi = mi, si = si } end
      end
    end
  end
  table.sort(cand, function(a, b)
    if a.gap ~= b.gap then return a.gap < b.gap end
    if a.mi ~= b.mi then return a.mi < b.mi end
    return a.si < b.si
  end)
  local made = {}
  for _, c in ipairs(cand) do
    local m, s = mails[c.mi], slots[c.si]
    if not m.claimed and not s.used then
      m.claimed, s.used = true, true
      made[#made + 1] = { m = m, s = s }
    end
  end
  return made
end

-- The mails of one kind, item, price and cut that records with their own send times
-- already stand for. First a mail of a known quantity takes a time saved under that
-- quantity. Then one whose quantity was only guessed before (saved as a single) but
-- shows now has its entry corrected and its time moved. Last a mail whose quantity
-- doesn't show takes a time under any quantity. Returns true when an entry changed.
local function claimSaved(d, key, b)
  claimNearest(b.mails, b.slots, function(m, s) return m.qty == s.qty end)
  local changed = false
  local made = claimNearest(b.mails, b.slots, function(m, s) return s.qty == 1 and m.qty and m.qty ~= 1 end)
  for _, c in ipairs(made) do
    local e, best
    for _, g in ipairs(b.guesses) do
      local gap = math.abs(g.t - c.s.t)
      if g.qGuess and gap <= SAME_MAIL and (not best or gap < best) then e, best = g, gap end
    end
    if e then
      e.q, e.qGuess = c.m.qty, nil
      if e.sn then d.pairEpoch = nil end -- resend corrected entries to a linked partner
      local from = c.s.rec
      for i, t in ipairs(from.ts) do
        if t == c.s.t then table.remove(from.ts, i); break end
      end
      from.n = from.n - 1
      local to = key .. "|" .. c.m.qty
      d.seen[to] = d.seen[to] or {}
      table.insert(d.seen[to], { t = c.s.t, n = 1, ts = { c.s.t } })
      changed = true
    else
      c.m.claimed, c.s.used = nil, nil -- (a real single: this mail is another one)
    end
  end
  claimNearest(b.mails, b.slots, function(m) return m.qty == nil end)
  return changed
end

-- a mail in the box no saved record stands for, of this quantity if there is one
local function newSent(g, qty)
  local pick
  for pass = 1, 2 do
    for _, m in ipairs(g.mails) do
      if not m.claimed and (pass == 2 or m.qty == qty) then pick = m break end
    end
    if pick then break end
  end
  if pick then pick.claimed, pick.ts = true, pick.sent end
  return pick
end

local function book(d, group, qty, count, guessed)
  if count <= 0 then return end
  local rec = bucket(d, group, qty)
  if timed(rec) then
    for _ = 1, count do
      local m = newSent(group, (not guessed) and qty or nil)
      if m then m.from = qty end
      rec.ts[#rec.ts + 1] = m and m.sent or group.t
    end
  end
  rec.n = rec.n + count
  group.eff[qty] = (group.eff[qty] or 0) + count
  -- Pre-0.25 mail was counted under a different key and often lacked the quantity.
  for key, oldCount in pairs(d.inbox or {}) do
    local kind, item, _, gross, _, fee = key:match("^([^|]*)|(.-)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if kind == group.kind and item == group.item and tonumber(gross) == group.gross and tonumber(fee) == group.fee then
      local take = math.min(count, oldCount)
      L:RepairQuantity({kind, item, group.gross, group.fee, qty}, take)
      count, d.inbox[key] = count - take, oldCount - take
    end
  end
  local sale = group.kind == "seller"
  for _ = 1, count do
    add(d, group.t, sale and "sale" or "buy", group.item, qty, group.gross, sale and group.fee or 0)
    if guessed then d.entries[#d.entries].qGuess = true end
  end
end

local function reconcileInvoices(d, g)
  local changed = false
  -- Match confirmed singletons first. Previously unknown quantities share the
  -- saved singleton bucket but can still be upgraded to any confirmed quantity.
  local function confirm(qty, count)
    local rec = bucket(d, g, qty)
    local known = g.eff[qty] or rec.n
    if qty == 1 then known = known - #g.guesses end
    local missing = count - known
    while missing > 0 and #g.guesses > 0 do
      local e = table.remove(g.guesses)
      e.q, e.qGuess = qty, nil
      if e.sn then d.pairEpoch = nil end -- resend corrected entries to a linked partner
      if qty ~= 1 then
        local from = g.saved[1]
        -- its send time moves with it (when we can tell which it was; if not, both
        -- records go back to being matched by count, as before 0.69)
        local wasTimed, toTimed = timed(from), timed(rec)
        from.n, rec.n = from.n - 1, rec.n + 1
        g.eff[1], g.eff[qty] = (g.eff[1] or 0) - 1, (g.eff[qty] or 0) + 1
        for _, m in ipairs(g.mails) do
          if wasTimed and toTimed and m.from == 1 and m.qty == qty then
            for i, t in ipairs(from.ts) do
              if t == m.ts then table.remove(from.ts, i); rec.ts[#rec.ts + 1] = t; m.from = qty; break end
            end
            break
          end
        end
      end
      missing, changed = missing - 1, true
    end
    if missing > 0 then book(d, g, qty, missing); changed = true end
  end
  if g.known[1] then confirm(1, g.known[1]) end
  for qty, count in pairs(g.known) do
    if qty ~= 1 then confirm(qty, count) end
  end
  -- An unreadable attachment can be any previously counted mail in this group.
  local booked = 0
  for qty, rec in pairs(g.saved) do booked = booked + (g.eff[qty] or rec.n) end
  if g.total > booked then book(d, g, 1, g.total - booked, true); changed = true end
  return changed
end

-- A mail's days left may be a number the game took when it last loaded the mailbox,
-- not one that counts down while the mailbox stays open. Worked out from the time of
-- each read, a mail's send time would then move later by as long as the mailbox has
-- been open, and past SAME_SEND the mail reads as another one and is booked again.
-- The sign of it: every mail in the box shows exactly the days left an earlier read
-- saw (nothing was loaded since; mails only left). Then the send times count from that
-- earlier read. If days left does count down, every read sees new numbers and this
-- changes nothing.
local loadedAt, loadedDays
local function inboxAsOf(n, now)
  local days, all = {}, loadedDays ~= nil
  for i = 1, n do
    local _, _, _, _, _, _, daysLeft = GetInboxHeaderInfo(i)
    if daysLeft then
      days[daysLeft] = true
      if all and not loadedDays[daysLeft] then all = false end
    end
  end
  if not next(days) then return now end
  if all and loadedAt <= now then return loadedAt end
  loadedAt, loadedDays = now, days
  return now
end

function L:ReadInbox()
  if not GetInboxNumItems or not GetInboxInvoiceInfo then return end
  local n = GetInboxNumItems() or 0
  if n == 0 then
    self:SnapshotMail(time() - (self.mailShownAt or time()) >= 2)
    return
  end
  local d, now, box, found = self:Data(), time(), {}, {}
  local asOf = inboxAsOf(n, now)
  -- the AH mails in the box, by kind, item, price and cut
  for i = 1, n do
    local kind, item, _, bid, _, _, cut, _, _, _, count = GetInboxInvoiceInfo(i)
    if (kind == "seller" or kind == "buyer") and item then
      local _, _, _, _, _, _, daysLeft = GetInboxHeaderInfo(i)
      local sent = asOf - math.max(0, MAIL_DAYS - (daysLeft or MAIL_DAYS)) * DAY
      local key = mailKey(kind, item, bid or 0, cut or 0)
      local b = box[key]
      if not b then
        b = {kind=kind, item=item, gross=bid or 0, fee=cut or 0, mails={}, slots={}, older={}, guesses={}}
        box[key] = b
      end
      local qty, known = invoiceCount(i, kind, count)
      b.mails[#b.mails + 1] = { sent = sent, qty = known and qty or nil }
    end
  end
  d.seen = d.seen or {}
  for key, recs in pairs(d.seen) do
    local base, qty = key:match("^(.*)|(%d+)$")
    local b = base and box[base]
    if b then
      qty = tonumber(qty)
      for _, rec in ipairs(recs) do
        if timed(rec) then
          for _, t in ipairs(rec.ts) do b.slots[#b.slots + 1] = { t = t, rec = rec, qty = qty } end
        else
          b.older[#b.older + 1] = { qty = qty, rec = rec }
        end
      end
    end
  end
  local guesses = {}
  for _, e in ipairs(d.entries) do
    if e.qGuess then
      local b = box[mailKey(e.k == "sale" and "seller" or "buyer", e.i, e.g, e.f)]
      if b then b.guesses[#b.guesses + 1] = e; guesses[#guesses + 1] = e end
    end
  end
  local changed = false
  for key, b in pairs(box) do
    if claimSaved(d, key, b) then changed = true end
    -- What's left is new, or stood for by an older record (counted, as before 0.69):
    -- grouped as mails sent together.
    local groups = {}
    for _, m in ipairs(b.mails) do
      if not m.claimed then
        local g = near(groups, m.sent)
        if not g then
          g = {key=key, kind=b.kind, item=b.item, gross=b.gross, fee=b.fee, t=m.sent,
            known={}, saved={}, guesses={}, total=0, mails={}}
          groups[#groups + 1] = g
        end
        if m.qty then g.known[m.qty] = (g.known[m.qty] or 0) + 1 end
        g.total = g.total + 1
        g.mails[#g.mails + 1] = { sent = m.sent, qty = m.qty }
      end
    end
    for _, o in ipairs(b.older) do
      local g = near(groups, o.rec.t)
      if g then g.saved[o.qty] = o.rec end
    end
    for _, g in ipairs(groups) do present(g) end
    if groups[1] then found[key] = groups end
  end
  -- Resolve guesses from saved entries too, even after a reload or market merge.
  for _, e in ipairs(guesses) do
    if e.qGuess then
      local kind = e.k == "sale" and "seller" or "buyer"
      local g = near(found[mailKey(kind, e.i, e.g, e.f)], e.t)
      if g and g.saved[1] and #g.guesses < (g.eff[1] or g.saved[1].n) then g.guesses[#g.guesses + 1] = e end
    end
  end
  for _, groups in pairs(found) do
    for _, g in ipairs(groups) do
      if reconcileInvoices(d, g) then changed = true end
    end
  end
  if next(box) then d.inbox = nil end
  -- forget mail long gone (AH mail lasts 30 days; a record is as old as its newest mail)
  for key, seen in pairs(d.seen) do
    for i = #seen, 1, -1 do
      local last = seen[i].t
      if seen[i].ts then for _, t in ipairs(seen[i].ts) do if t > last then last = t end end end
      if now - last > (MAIL_DAYS + 2) * DAY then table.remove(seen, i) end
    end
    if #seen == 0 then d.seen[key] = nil end
  end
  d.lastInbox = now
  self:SnapshotMail(false)
  if changed then FI:Fire("FI_LEDGER_CHANGED") end
end

-- Entries saved before 0.25 have the wrong quantity (they read the wrong invoice field).
-- When their mail is still in the mailbox we learn the right one.
function L:RepairQuantity(inv, howMany)
  local d = self:Data()
  local k = inv[1] == "seller" and "sale" or "buy"
  for _, e in ipairs(d.entries) do
    if howMany <= 0 then break end
    if not e.v and e.k == k and e.i == inv[2] and e.g == inv[3] and (k == "buy" or e.f == inv[4]) then
      e.q, e.v = inv[5], 2
      howMany = howMany - 1
    end
  end
end

-- ---------------------------------------------------------------------------
-- Crafting: "You create: [item]" in chat. The recipe (from the Crafting tab's scan)
-- says what went in; the P&L then moves the cost of those materials onto what you
-- made, so selling it counts as a crafted flip, not a farmed sale.
-- ---------------------------------------------------------------------------
local function toPattern(fmt)
  if type(fmt) ~= "string" then return nil end
  fmt = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
  fmt = fmt:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  return "^" .. fmt .. "$"
end

-- recipe that makes this item (any profession this character knows)
function L:RecipeFor(itemID)
  local known = FI.Crafting and FI.Crafting:CharData() or {}
  for _, list in pairs(known) do
    for _, rec in pairs(list) do
      if rec.o == itemID then return rec end
    end
  end
end

-- An item's real name, for the P&L (which matches things up by name, so a stand-in
-- like "Item 1234" must never be saved): the game's, else the one in its link, else
-- the one in your bags (bag links always carry it). nil when none of them know it yet.
local function knownName(id, link)
  if id then
    local name, loading = FI:ItemName(id)
    if not loading then return name end
  end
  local fromLink = link and link:match("%[(.-)%]")
  if fromLink then return fromLink end
  local c = id and L.carried
  if c then
    for name, i in pairs(c.ids) do if i == id then return name end end
  end
end

-- The name of a thing you hold, as its AH mail names it: the one in its link. Gear
-- with a random suffix is "Ivycloth Gloves of the Owl" in its link and on the invoice,
-- but plain "Ivycloth Gloves" to the game's item info, so counting it by the latter,
-- the P&L never saw it held and wrote it off while it was in your bags.
-- Returns the name, and the plain one when that's different.
local function heldName(id, link)
  local fromLink = type(link) == "string" and link:match("%[(.-)%]")
  local plain = knownName(id)
  if fromLink and fromLink ~= "" then
    return fromLink, (plain and plain ~= fromLink) and plain or nil
  end
  return plain or knownName(id, link)
end

-- One "You create" message is one craft, however many it made (1-3 for some recipes).
-- tries: how many times it waited for the game to load a material's name
function L:RecordCraft(itemID, qty, t, linkName, tries)
  local rec = self:RecipeFor(itemID)
  if not rec or not rec.r then return false end
  -- (named as its link names it: a crafted piece with a random suffix sells, and
  -- sits in your bags, under that name)
  local name = linkName or knownName(itemID)
  if not name then return false end
  t = t or time()
  qty = math.max(1, qty or 1)
  local used = {}
  for i = 1, #rec.r, 2 do
    local id, n = rec.r[i], rec.r[i + 1]
    local price, source = FI.Crafting:ReagentPrice(id, n, true) -- (saved, so never Blizzard's)
    local mat = knownName(id)
    if not mat then
      -- can't tell what went in yet: better not guess. Asking for the name (above)
      -- makes the game load it, so look again shortly.
      if (tries or 0) < 3 then
        C_Timer.After(0.5, function() L:RecordCraft(itemID, qty, t, linkName, (tries or 0) + 1) end)
      end
      return false
    end
    -- { name, count, unit price at the time, bought from a vendor }
    used[#used + 1] = { mat, n, price or 0, source == "vendor" or nil }
  end
  local d = self:Data()
  d.entries[#d.entries + 1] = { t = t, k = "craft", i = name, q = qty, r = used, v = 2 }
  -- the materials leaving your bags were this craft, not "used"
  self.craftCredit, self.craftCreditAt = self.craftCredit or {}, time()
  for _, m in ipairs(used) do self.craftCredit[m[1]] = (self.craftCredit[m[1]] or 0) + m[2] end
  FI:Fire("FI_LEDGER_CHANGED")
  return true
end

local CREATED_ONE = toPattern(_G.LOOT_ITEM_CREATED_SELF or "You create: %s.")
local CREATED_MANY = toPattern(_G.LOOT_ITEM_CREATED_SELF_MULTIPLE or "You create: %sx%d.")
FI:On("CHAT_MSG_LOOT", function(_, msg)
  if not FI.Readable(msg) then return end
  local link, n = msg:match(CREATED_MANY)
  if not link then link = msg:match(CREATED_ONE) end
  local id = link and tonumber(link:match("item:(%d+)"))
  if id then L:RecordCraft(id, tonumber(n) or 1, nil, link:match("%[(.-)%]")) end
end)

-- ---------------------------------------------------------------------------
-- Used: things you bought on the AH and then used yourself (drank, ate, equipped,
-- used up in an enchant, disenchanted, destroyed). We watch your bags and worn gear:
-- when a bought item goes away while no vendor, bank, mailbox, trade or AH window is
-- open (and it wasn't a craft's materials), it was used. It stops counting as unsold
-- "holding" and shows as Used in the P&L instead. Equipping counts as using; taking
-- gear off and on again doesn't count twice.
-- ---------------------------------------------------------------------------
local busy = {}
local OPENS = { MERCHANT_SHOW = "vendor", BANKFRAME_OPENED = "bank", MAIL_SHOW = "mail", TRADE_SHOW = "trade",
  AUCTION_HOUSE_SHOW = "ah", GUILDBANKFRAME_OPENED = "gbank" }
local CLOSES = { MERCHANT_CLOSED = "vendor", BANKFRAME_CLOSED = "bank", MAIL_CLOSED = "mail", TRADE_CLOSED = "trade",
  AUCTION_HOUSE_CLOSED = "ah", GUILDBANKFRAME_CLOSED = "gbank" }
local USE_DELAY = 2 -- seconds: lets a craft's "You create" message arrive first


-- what you're carrying and wearing, by item name (as its link and AH mail name it)
function L:Carried()
  local c = { bag = {}, worn = {}, ids = {} }
  if C_Container and C_Container.GetContainerNumSlots then
    for bag = 0, FI.LastBag() do
      for slot = 1, C_Container.GetContainerNumSlots(bag) do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        local name = info and heldName(info.itemID, info.hyperlink)
        if name then
          c.bag[name] = (c.bag[name] or 0) + (info.stackCount or 1)
          c.ids[name] = info.itemID
        end
      end
    end
  end
  if GetInventoryItemID then
    for slot = 1, 19 do
      local id = GetInventoryItemID("player", slot)
      local name = id and heldName(id, GetInventoryItemLink and GetInventoryItemLink("player", slot))
      if name then c.worn[name] = (c.worn[name] or 0) + 1 end
    end
  end
  return c
end

-- names that can have units from the AH in them: bought, crafted, disenchanted into,
-- or mailed to you by another of your characters
function L:Bought()
  local d = self:Data()
  if not self.boughtSet or self.boughtN ~= #d.entries then
    local set = {}
    for _, e in ipairs(d.entries) do
      if e.k == "buy" or e.k == "craft" or e.k == "got" then set[e.i] = true end
      if e.k == "de" then for _, o in ipairs(e.out or {}) do set[o[1]] = true end end
    end
    self.boughtSet, self.boughtN = set, #d.entries
  end
  return self.boughtSet
end

-- Disenchanting: the spell goes off, the item leaves your bags, the dust lands in
-- them. We note the cast and what you loot right after, and when the bag watcher sees
-- the item gone it's logged as a disenchant (its cost moves onto the dust) instead of "used".
local DISENCHANT = 13262
local LOOT_ONE = toPattern(_G.LOOT_ITEM_SELF or "You receive loot: %s.")
local LOOT_MANY = toPattern(_G.LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.")
local PUSH_ONE = toPattern(_G.LOOT_ITEM_PUSHED_SELF or "You receive item: %s.")
local PUSH_MANY = toPattern(_G.LOOT_ITEM_PUSHED_SELF_MULTIPLE or "You receive item: %sx%d.")
local function isDisenchant(spellID)
  if spellID == DISENCHANT then return true end
  local n = spellID and FI.SpellName(spellID)
  return n ~= nil and n == FI.SpellName(DISENCHANT)
end

-- The one bag item a cast has locked (a disenchant holds its item while casting), by
-- name; nil when none or more than one is locked
local function lockedItem()
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then return nil end
  local found
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.isLocked then
        if found then return nil end
        found = heldName(info.itemID, info.hyperlink) or false
      end
    end
  end
  return found or nil
end

-- A disenchant is logged the moment the cast goes off, from the item it locked when it
-- started: watching the bags for it to vanish missed most of them (the dust was slow,
-- or the AH or mailbox was open, or several went at once). The dust is added to the
-- entry as it's looted, until the loot window closes.
FI:On("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
  if unit ~= "player" or not isDisenchant(spellID) then return end
  local ok, name = pcall(lockedItem)
  L.deCast = ok and name and { t = time(), item = name } or nil
end)
FI:On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" or not isDisenchant(spellID) then return end
  local de = { t = time(), out = {} }
  L.de = de
  local cast = L.deCast
  L.deCast = nil
  if not (cast and de.t - cast.t <= 15 and FI.db) then return end
  -- only something with units from the AH in it: a farmed copy's dust is farmed too
  local open = L:OpenCounts()
  -- (and that copy is known: nothing for the bag watcher to pin it on. Left set, the
  -- next bought item to leave your bags within seconds was logged as disenchanted.)
  if (open[cast.item] or 0) <= 0 then L.de = nil; return end
  local d = L:Data()
  local e = { t = de.t, k = "de", i = cast.item, q = 1, out = de.out, v = 3 }
  d.entries[#d.entries + 1] = e
  de.entry = e
  -- the bag watcher will see the item leave: it was this disenchant, not "used"
  L.deCredit = L.deCredit or {}
  L.deCredit[cast.item] = { n = ((L.deCredit[cast.item] or {}).n or 0) + 1, t = de.t }
  FI:Fire("FI_LEDGER_CHANGED")
end)
FI:On("LOOT_CLOSED", function()
  if L.de and #L.de.out > 0 then L.de.closed = true end
end)
-- The item and amount in one of your own loot messages ("You receive loot: [X]x3."),
-- or nil. Disenchant.lua uses it too.
---@param msg any
---@return integer? itemID
---@return integer qty
---@return string? link
function L.LootFromChat(msg)
  if not FI.Readable(msg) then return nil, 0 end -- (secret lines in instances: see FI.Readable)
  local link, n = msg:match(LOOT_MANY)
  if not link then link, n = msg:match(PUSH_MANY) end
  if not link then link = msg:match(LOOT_ONE) or msg:match(PUSH_ONE) end
  local id = link and tonumber(link:match("item:(%d+)"))
  return id, tonumber(n) or 1, link
end
FI:On("CHAT_MSG_LOOT", function(_, msg)
  local de = L.de
  if not de or de.closed or not FI.Readable(msg) or time() - de.t > 10 then return end
  local id, n, link = L.LootFromChat(msg)
  if not id then return end
  local name = knownName(id, link)
  if not name then return end
  local mkt = L:PriceByName(name, true) -- (saved, so never Blizzard's)
  de.out[#de.out + 1] = { name, n, mkt or 0 }
  if de.entry then FI:Fire("FI_LEDGER_CHANGED") end
end)

-- What a vendor pays for an item (GetItemInfo's 11th value)
local function vendorPrice(id)
  if not id then return 0 end
  local p = select(11, FI.GetItemInfo(id))
  return tonumber(p) or 0
end

-- At a vendor: things you sold to it. Buying something back undoes the sale.
function L:CheckVendor()
  local now, before = self:Carried(), self.carried
  self.carried = now
  if not before then return end
  local bought, d, changed = self:Bought(), self:Data(), false
  local visit = self.vendorVisit or {}
  self.vendorVisit = visit
  local open
  for name in pairs(bought) do
    local diff = (now.bag[name] or 0) - (before.bag[name] or 0)
    if diff < 0 then
      open = open or self:OpenCounts()
      local q = math.min(-diff, open[name] or 0)
      if q > 0 then
        local unit = vendorPrice(before.ids[name])
        local e = visit[name]
        if e then
          e.q, e.g = e.q + q, e.g + unit * q
        else
          e = { t = time(), k = "vendor", i = name, q = q, g = unit * q, f = 0, v = 2 }
          d.entries[#d.entries + 1] = e
          visit[name] = e
        end
        open[name] = open[name] - q
        changed = true
      end
    elseif diff > 0 and visit[name] then
      -- bought back
      local e = visit[name]
      local back = math.min(diff, e.q)
      e.g = e.g - e.g / e.q * back
      e.q = e.q - back
      if e.q <= 0 then
        for i = #d.entries, 1, -1 do if d.entries[i] == e then table.remove(d.entries, i) break end end
        visit[name] = nil
      end
      changed = true
    end
  end
  if changed then FI:Fire("FI_LEDGER_CHANGED") end
end

function L:CheckUsed()
  if busy.vendor and not next(busy, next(busy)) and next(busy) == "vendor" then
    if CursorHasItem and CursorHasItem() then
      FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end)
      return
    end
    return self:CheckVendor()
  end
  if next(busy) then self.carried = nil; return end -- moving things around: start fresh after
  -- a disenchant whose dust hasn't landed yet: give it a moment
  if self.de and #self.de.out == 0 and time() - self.de.t < 4 then
    FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end)
    return
  end
  -- in combat: once, when it ends (it used to try again every 2 seconds all fight long)
  if InCombatLockdown and InCombatLockdown() then self.checkAfterCombat = true; return end
  if CursorHasItem and CursorHasItem() then
    FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end) -- try again shortly
    return
  end
  -- nothing bought: nothing to look for (and no copy of your bags to compare with
  -- later: it would be from before whatever happens next)
  if not next(self:Bought()) then self.carried = nil; return end
  local now, before = self:Carried(), self.carried
  self.carried = now
  if not before then return end
  local credit = self.craftCredit or {}
  if self.craftCreditAt and time() - self.craftCreditAt > 15 then credit = {}; self.craftCredit = nil end
  -- disenchants already logged from their cast (kept until their item is seen leaving)
  local deCredit = self.deCredit or {}
  for name, c in pairs(deCredit) do
    if time() - c.t > 60 then deCredit[name] = nil end
  end
  local bought, gone = self:Bought(), {}
  for name in pairs(bought) do
    local b, n = before.bag[name] or 0, now.bag[name] or 0
    local bw, nw = before.worn[name] or 0, now.worn[name] or 0
    local drop = (b + bw) - (n + nw)                 -- left you entirely
    if drop > 0 and credit[name] then
      local c = math.min(drop, credit[name])
      drop, credit[name] = drop - c, credit[name] - c
    end
    local dc = deCredit[name]
    if drop > 0 and dc then
      local c = math.min(drop, dc.n)
      drop, dc.n = drop - c, dc.n - c
      if dc.n <= 0 then deCredit[name] = nil end
    end
    local use = math.max(0, drop) + math.max(0, nw - bw) -- plus newly put on
    if use > 0 then gone[name] = use end
  end
  if not next(gone) then return end
  -- only units you still had from the AH (not farmed copies)
  local open = self:OpenCounts()
  local d, added = self:Data(), 0
  -- the item you just disenchanted, when its cast couldn't tell us (logged already otherwise)
  local de = self.de
  if de and not de.entry and time() - de.t <= 10 and #de.out > 0 then
    local target
    for name, use in pairs(gone) do
      if (open[name] or 0) > 0 and use > 0 and not target then target = name end
    end
    if target then
      d.entries[#d.entries + 1] = { t = time(), k = "de", i = target, q = 1, out = de.out }
      gone[target] = gone[target] - 1
      open[target] = open[target] - 1
      added = added + 1
    end
    self.de = nil
  end
  for name, use in pairs(gone) do
    local q = math.min(use, open[name] or 0)
    if q > 0 then
      d.entries[#d.entries + 1] = { t = time(), k = "use", i = name, q = q }
      added = added + 1
    end
  end
  if added > 0 then FI:Fire("FI_LEDGER_CHANGED") end
end

for ev, key in pairs(OPENS) do
  FI:On(ev, function()
    if not next(busy) and not L.wornAtOpen then L.wornAtOpen = L:Carried().worn end
    busy[key] = true
    if key == "vendor" then L.vendorVisit = {} else L.carried = nil end
  end)
end
for ev, key in pairs(CLOSES) do
  FI:On(ev, function()
    busy[key] = nil
    -- what came out of the mail or bank is yours now: take stock once it has landed
    C_Timer.After(1, function()
      if next(busy) then return end
      local now = L:Carried()
      L.carried = now
      local atOpen = L.wornAtOpen
      L.wornAtOpen = nil
      if not atOpen then return end
      local bought, open, d, added = L:Bought(), nil, L:Data(), 0
      for name in pairs(bought) do
        local inc = (now.worn[name] or 0) - (atOpen[name] or 0)
        if inc > 0 then
          open = open or L:OpenCounts()
          local n = math.min(inc, open[name] or 0)
          if n > 0 then
            d.entries[#d.entries + 1] = { t = time(), k = "use", i = name, q = n, worn = true }
            open[name] = open[name] - n
            added = added + 1
          end
        end
      end
      if added > 0 then FI:Fire("FI_LEDGER_CHANGED") end
    end)
  end)
end

-- Mark an open position as kept/used yourself (not a loss). Accepts an item name or link.
function L:MarkUsed(name, qty)
  local text = type(name) == "string" and (name:match("%[(.-)%]") or name) or ""
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return false, "No item given." end
  local open = self:Summary(0).open
  local matched
  if (open[text] or 0) > 0 then
    matched = text
  else
    local needle = text:lower()
    for k, n in pairs(open) do
      if n > 0 and k:lower() == needle then matched = k; break end
    end
  end
  local avail = matched and open[matched] or 0
  if not matched or avail <= 0 then
    return false, ("No open position for %s."):format(text)
  end
  if qty == nil then
    qty = avail
  else
    qty = tonumber(qty)
    if not qty or qty < 1 or qty ~= math.floor(qty) then
      return false, "Count must be a whole number of 1 or more."
    end
    qty = math.min(qty, avail)
  end
  local d = self:Data()
  d.entries[#d.entries + 1] = { t = time(), k = "use", i = matched, q = qty, manual = true }
  FI:Fire("FI_LEDGER_CHANGED")
  return true, matched, qty
end

-- Undo a manual "used yourself" entry.
function L:UndoUsed(entry)
  if type(entry) ~= "table" or entry.k ~= "use" or not entry.manual then return false end
  local d = self:Data()
  for i = #d.entries, 1, -1 do
    if d.entries[i] == entry then
      table.remove(d.entries, i)
      FI:Fire("FI_LEDGER_CHANGED")
      return true
    end
  end
  return false
end
FI:On("BAG_UPDATE_DELAYED", function() FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end) end)
FI:On("PLAYER_EQUIPMENT_CHANGED", function() FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end) end)
FI:On("PLAYER_REGEN_ENABLED", function()
  if not L.checkAfterCombat then return end
  L.checkAfterCombat = nil
  FI:Debounce("ledgerUse", USE_DELAY, function() L:CheckUsed() end)
end)
FI:On("PLAYER_ENTERING_WORLD", function() C_Timer.After(3, function() L.carried = L:Carried() end) end)

-- The first update with mail in it is read at once: an invoice collected straight away
-- (Open All, a mail addon) would be gone by a read half a second later, and never
-- counted. Later updates share one read, a moment later.
FI:On("MAIL_INBOX_UPDATE", function()
  if L.mailFresh and GetInboxNumItems and (GetInboxNumItems() or 0) > 0 then
    L.mailFresh = nil
    L:ReadInbox()
    return
  end
  FI:Debounce("ledger", 0.5, function() L:ReadInbox() end)
end)
-- Taking a mail's money or items: read the box at once, while that mail is still in
-- it (only reads; the take itself is the player's or their mail addon's).
for _, take in ipairs({ "TakeInboxMoney", "AutoLootMailItem", "TakeInboxItem" }) do
  if hooksecurefunc and _G[take] then hooksecurefunc(take, function() L:ReadInbox() end) end
end
FI:On("MAIL_SHOW", function()
  L.mailShownAt = time()
  L.mailFresh = true
  -- Returned-auction mails counted on a partly loaded mailbox are a floor only while
  -- that visit lasts (a mail can scroll out of what the game shows). Carried into the
  -- next visit, a return collected since would hide the next identical one for good.
  local box = L:Data().mailbox
  if box and not box.complete then box.returns = nil end
  L:ReadInbox()
end)

-- ---------------------------------------------------------------------------
-- Mailed to your own characters. A bank alt buys, mails it all to your main, and the
-- main sells it: the alt used to write the goods off as a loss (they'd left it) and the
-- main's sale was all "farming" (it never bought them). Now bought units mailed to one
-- of your characters move with their cost: they leave the sender's ledger ("sent": not
-- a loss, no gold) and join the recipient's at what the sender paid ("got"), so a sale
-- there is a flip against that cost. Units the sender never bought (farmed) aren't
-- recorded. Only from now on: old write-offs stay as they were.
-- We only look at a mail after SendMail (a hook that runs after it and changes nothing)
-- and book the move when the game says it went (MAIL_SEND_SUCCESS).
-- ---------------------------------------------------------------------------
local MAIL_LATE = 60 -- seconds: a send the game never answered is forgotten
L.TRANSIT = 3600 -- mail between accounts takes up to an hour
L.sending = {} -- sends waiting for the game's answer, oldest first (mail addons send several in a row)

-- a name as typed in the To: field, to compare: no "-Realm", no spaces around, any case
local function plainName(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("%-.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then return nil end
  return name:lower()
end

-- Your characters on this realm and side: the ones AuctionX keeps anything for
function L:OwnCharacters()
  local home = FI:Market("home") or {}
  local seen, out = {}, {}
  for _, key in ipairs({ "ledger", "wealth", "bank", "auctions" }) do
    local t = home[key]
    for who in pairs(type(t) == "table" and t or {}) do
      if type(who) == "string" and who ~= "?" and not seen[who] then seen[who] = true; out[#out + 1] = who end
    end
  end
  return out
end

-- Which of your other characters a mail to `to` goes to, or nil when it isn't surely
-- one of them. WoW Forever characters have a first name and a surname (FI:Me), and the
-- To: field may take either, so: the whole name, or a first name only one of your
-- other characters has. Two of yours sharing it, or a name we don't know: nil.
function L:OwnRecipient(to)
  local want = plainName(to)
  if not want then return nil end
  local me = FI:Me()
  local exact, byFirst = {}, {}
  for _, who in ipairs(self:OwnCharacters()) do
    if who ~= me then
      local n = plainName(who)
      if n == want then exact[#exact + 1] = who end
      if n and n:match("^(%S+)") == want then byFirst[#byFirst + 1] = who end
    end
  end
  if #byFirst == 1 then return byFirst[1] end
  if #byFirst == 0 and #exact == 1 then return exact[1] end
  return nil
end

-- What's in the Send Mail slots: { name, plain, q } each, named as the ledger names it
-- (gear with a random suffix by the whole name in its link; `plain` is the game's
-- name when that's different)
local function sendSlots()
  local list = {}
  if not GetSendMailItem then return list end
  for i = 1, (_G.ATTACHMENTS_MAX_SEND or 12) do
    local ok, name, id, third, fourth = pcall(GetSendMailItem, i)
    if ok and type(name) == "string" and name ~= "" then
      local okL, link = false, nil
      if GetSendMailItemLink then okL, link = pcall(GetSendMailItemLink, i) end
      link = okL and type(link) == "string" and link or nil
      local linkID = link and tonumber(link:match("item:(%d+)")) or nil
      -- name, itemID, texture, count, quality; older clients: name, texture, count, quality
      local count
      if type(id) == "number" and (not linkID or linkID == id) then count = fourth
      else id, count = linkID, third end
      count = (type(count) == "number" and count > 0) and count or 1
      local named, plain = heldName(id, link)
      named = named or name
      if not plain and name ~= named then plain = name end
      list[#list + 1] = { name = named, plain = plain, q = count }
    end
  end
  return list
end

-- After SendMail (every send waits for the game's answer, attachments or not, so each
-- answer goes with its own send)
function L:OnSendMail(to)
  local okTo, who = false, nil
  if FI.db then okTo, who = pcall(self.OwnRecipient, self, to) end
  who = okTo and who or nil
  local ok, items = false, nil
  if who then ok, items = pcall(sendSlots) end
  self.sending[#self.sending + 1] = { t = time(), to = who, items = ok and items or nil }
end

-- the oldest send still waiting (those the game never answered are forgotten)
local function nextSend()
  local now = time()
  while L.sending[1] and now - L.sending[1].t > MAIL_LATE do table.remove(L.sending, 1) end
  return table.remove(L.sending, 1)
end
function L:SendsPending()
  local now = time()
  for _, p in ipairs(self.sending) do if now - p.t <= MAIL_LATE then return true end end
  return false
end

-- A mail that went: the bought units in it move to the recipient's ledger. Returns how
-- many items moved.
function L:RecordSent(p, now)
  if not (p and p.to and p.items and #p.items > 0) then return 0 end
  now = now or time()
  local d = self:Data()
  local open = self:OpenCounts()
  local sent = {}
  for _, it in ipairs(p.items) do
    -- (a craft of suffix gear may be kept by its plain name)
    local name = it.name
    if (open[name] or 0) <= 0 and it.plain and (open[it.plain] or 0) > 0 then name = it.plain end
    local q = math.min(it.q or 1, open[name] or 0)
    if q > 0 then
      open[name] = open[name] - q
      local e = { t = now, k = "sent", i = name, q = q, to = p.to, g = 0, f = 0, v = 3 }
      d.entries[#d.entries + 1] = e
      sent[#sent + 1] = e
    end
  end
  if #sent == 0 then return 0 end
  -- what exactly those units cost (oldest first), worked out while still the sender:
  -- they join the recipient's at that, with their Deals-tab, crafted and own-materials marks
  local s = self:Summary(0)
  local into = self:Data(p.to)
  for _, e in ipairs(sent) do
    local got = s.sentOf[e] or 0
    if got > 0 then
      local parts = {}
      for _, x in ipairs(s.sentPartsOf[e] or {}) do
        parts[#parts + 1] = { n = x.n, c = x.c, deal = x.deal, made = x.made, own = (x.own or 0) > 0 and x.own or nil }
      end
      -- (g and f are 0 on both: an older AuctionX, which doesn't know these kinds, lists
      -- them as purchases of nothing and leaves them out of its sums)
      into.entries[#into.entries + 1] = { t = now, k = "got", i = e.i, q = got, c = s.sentCostOf[e] or 0,
        p = parts, from = FI:Me(), g = 0, f = 0, v = 3 }
    end
  end
  FI:Fire("FI_LEDGER_CHANGED")
  return #sent
end

if hooksecurefunc and SendMail then
  hooksecurefunc("SendMail", function(to) L:OnSendMail(to) end)
end
FI:On("MAIL_SEND_SUCCESS", function()
  local p = nextSend()
  if p and p.to then L:RecordSent(p, time()) end
end)
FI:On("MAIL_FAILED", function() nextSend() end)

-- ---------------------------------------------------------------------------
-- Keeping "held" honest. The P&L holds what you bought until it sees it sold, used or
-- disenchanted; anything it missed stayed "held" forever, a position that never
-- closed and an unrealized gain on things you no longer have. So every so often we
-- count what this character really has (bags, what it's wearing, the bank as last
-- seen, the mailbox as last seen, auctions up or on their way back) and write off
-- what the P&L holds beyond that: its cost becomes a loss, as it really was.
-- ---------------------------------------------------------------------------

-- What's in the mailbox (attachments, by name), each time it's read.
-- allowEmpty: an empty mailbox counts (when it's surely loaded, not still loading)
function L:SnapshotMail(allowEmpty)
  if not (GetInboxNumItems and GetInboxItem and GetInboxHeaderInfo) then return end
  local shown, total = GetInboxNumItems()
  shown = shown or 0
  if shown == 0 and not allowEmpty then return end
  local box, returns = {}, {}
  local complete = (total or shown) <= shown
  for i = 1, shown do
    local _, _, _, subject, _, _, _, attachments = GetInboxHeaderInfo(i)
    local counted = 0
    for a = 1, (_G.ATTACHMENTS_MAX_RECEIVE or 16) do
      local name, _, _, count = GetInboxItem(i, a)
      if type(name) == "string" and name ~= "" then
        counted = counted + 1
        local q = tonumber(count) or 1
        box[name] = (box[name] or 0) + q
        local title = (_G.AUCTION_REMOVED_MAIL_SUBJECT or "Auction cancelled: %s"):format(name)
        if subject == title or subject == title .. " (" .. q .. ")" then
          local key = name .. "|" .. q
          returns[key] = (returns[key] or 0) + 1
        end
      end
    end
    if not subject or (type(attachments) == "number" and counted < attachments) then complete = false end
  end
  -- more mail than the game shows at once: what's past it is unknown
  local d = self:Data()
  local previous = d.mailbox and d.mailbox.returns or {}
  -- A partial inbox can prove that a return arrived, even when another stack
  -- is offscreen. Only a complete read can lower the count already observed.
  if not complete then
    for key, count in pairs(previous) do returns[key] = math.max(returns[key] or 0, count) end
  end
  d.mailbox = { t = time(), items = box, complete = complete, returns = returns }
  if FI.Auctions then FI.Auctions:ReceiveCanceled(returns, previous, complete) end
end
FI:On("MAIL_CLOSED", function()
  -- only when this visit didn't already record it (after closing, the game may no
  -- longer show what's in the mailbox)
  local box = L:Data().mailbox
  if box and box.t >= (L.mailShownAt or 0) then return end
  L:SnapshotMail(time() - (L.mailShownAt or time()) >= 1.5)
end)

-- Old disenchants, logged as "used" by older versions (before disenchants were logged): an enchanter "using" a piece of gear
-- bought on the AH (often dozens of the same) was disenchanting it, so its cost is a
-- loss, not something you used up. Done once per character, for enchanters only.
function L:RepairDisenchants()
  local d = self:Data()
  if d.deRepaired then return end
  local enchanter = (IsPlayerSpell and IsPlayerSpell(DISENCHANT)) or (IsSpellKnown and IsSpellKnown(DISENCHANT))
  if not enchanter then d.deRepaired = true; return end
  local unknown, fixed = 0, 0
  for _, e in ipairs(d.entries) do
    if e.k == "use" and not e.manual and not e.worn then
      local _, id = self:PriceByName(e.i)
      id = id or (FI.GetItemInfoInstant and FI.GetItemInfoInstant(e.i))
      local classID = id and select(6, FI.GetItemInfoInstant(id))
      if not classID then
        unknown = unknown + 1
      elseif classID == 2 or classID == 4 then -- a weapon or armor
        e.k, e.g, e.f, e.wasUse, e.v = "gone", 0, 0, true, 3
        fixed = fixed + 1
      end
    end
  end
  if unknown == 0 then d.deRepaired = true end -- (else look again next time)
  if fixed > 0 then FI:Fire("FI_LEDGER_CHANGED") end
  return fixed
end

-- What this character has, by name; nil when any of it can't be counted yet
local function onHand(who)
  if not (C_Container and C_Container.GetContainerNumSlots) or (C_Container.GetContainerNumSlots(0) or 0) == 0 then return nil, "your bags haven't loaded yet" end
  local home = FI:Market("home")
  local d = L:Data()
  local bank = home.bank and home.bank[who]
  local mail = d.mailbox
  if not bank then return nil, "open your bank once, so AuctionX knows what's in it" end
  -- (it changed just as it closed, after the last copy: that copy is out of date)
  if bank.changed then return nil, "your bank changed as it closed: open it once more" end
  if not mail then return nil, "open your mailbox once (and close it), so AuctionX knows what's in it" end
  if not mail.complete then return nil, "your mailbox is only partly loaded: let it finish, or collect some mail and open it again" end
  local have = {}
  local function add(name, n)
    if not name then return false end
    have[name] = (have[name] or 0) + (n or 1)
    return true
  end
  local function byID(id, n)
    local name, loading = FI:ItemName(id)
    return not loading and add(name, n)
  end
  -- (by the name in its link, as the AH mail names it, and by its plain name too where
  -- that's different: gear with a random suffix, and crafts of it saved by the plain one)
  local function held(id, link, n)
    local name, plain = heldName(id, link)
    if plain then add(plain, n) end
    return add(name, n)
  end
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not held(info.itemID, info.hyperlink, info.stackCount or 1) then return nil, "an item in your bags hasn't loaded yet: try again in a moment" end
    end
  end
  for slot = 1, 19 do
    local id = GetInventoryItemID and GetInventoryItemID("player", slot)
    if id and not held(id, GetInventoryItemLink and GetInventoryItemLink("player", slot), 1) then return nil, "your gear hasn't loaded yet: try again in a moment" end
  end
  -- the bank by the names in its links (kept since 0.69), and by plain name what
  -- those don't already cover; an older copy, by plain name only
  local names = bank.names or {}
  for name, n in pairs(names) do add(name, n) end
  for id, n in pairs(bank.items or {}) do
    local name, loading = FI:ItemName(id)
    if loading then return nil, "an item in your bank hasn't loaded yet: try again in a moment" end
    if not names[name] then add(name, n) end
  end
  for name, n in pairs(mail.items) do add(name, n) end
  -- what your other characters mailed you: on its way until this mailbox is read an
  -- hour or more after it was sent (mail between accounts takes up to an hour, and the
  -- saved copy of the mailbox may be from before it came). Counted twice meanwhile, in
  -- your bags and here, only puts off noticing a real loss.
  for _, e in ipairs(d.entries) do
    if e.k == "got" and e.i and (mail.t or 0) < (e.t or 0) + L.TRANSIT then add(e.i, e.q or 1) end
  end
  local a = home.auctions and home.auctions[who]
  if type(a) == "table" then
    -- every listing (sold ones too, until their money mail is read) and every mail on its way
    for _, list in pairs(a.lists or {}) do
      for _, e in ipairs(list) do
        if not (e.n and add(e.n, e.q or 1)) and not (e.id and byID(e.id, e.q or 1)) then return nil, "one of your auctions hasn't loaded yet: try again in a moment" end
      end
    end
    for _, m in ipairs(a.incoming or {}) do
      if not (m.n and add(m.n, m.q or 1)) and not (m.id and byID(m.id, m.q or 1)) then return nil, "an item on its way by mail hasn't loaded yet: try again in a moment" end
    end
  end
  return have
end

-- A window where things move in or out of your bags (asked of the game itself: our
-- own open/closed notes can miss a close, and then the check would never run)
-- (The mailbox isn't one: it's counted as it is, right then.)
local WINDOWS = { BankFrame = "bank", MerchantFrame = "vendor", TradeFrame = "trade", GuildBankFrame = "guild bank",
  AuctionHouseFrame = "auction house", AuctionFrame = "auction house" }
local function windowOpen()
  for name, what in pairs(WINDOWS) do
    local w = _G[name]
    if w and w.IsVisible and w:IsVisible() then return what end
  end
end

-- Returns how many items were written off, or nil and why it couldn't check
local function reconcile(self)
  if not FI.db then return nil, "not loaded yet" end
  local open = windowOpen()
  if open then return nil, "close the " .. open .. " first" end
  if CursorHasItem and CursorHasItem() then return nil, "put down the item on your cursor first" end
  if InCombatLockdown and InCombatLockdown() then return nil, "not in combat" end
  -- (what it carried may be moving to another of your characters)
  if self:SendsPending() then return nil, "a mail you sent hasn't gone through yet" end
  local d = self:Data()
  local mailFrame = _G.MailFrame
  if mailFrame and mailFrame.IsVisible and mailFrame:IsVisible() then
    -- the mailbox is open: count it as it is now
    self:SnapshotMail(time() - (self.mailShownAt or time()) >= 2)
    if not (d.mailbox and d.mailbox.t >= (self.mailShownAt or 0)) then return nil, "your mailbox is still loading: try again in a moment" end
  end
  self:RepairDisenchants()
  local who = FI:Me()
  local ok, have, why = pcall(onHand, who)
  if not ok then return nil, "error: " .. tostring(have) end
  if not have then return nil, why end
  open = self:Summary(0).open
  -- each write-off goes just after the last thing that happened to that item, so it
  -- can't take units a later sale or craft used
  local last = {}
  local function seen(name, t) if name and t > (last[name] or 0) then last[name] = t end end
  for _, e in ipairs(d.entries) do
    seen(e.i, e.t)
    for _, m in ipairs(e.r or {}) do seen(m[1], e.t) end
    for _, o in ipairs(e.out or {}) do seen(o[1], e.t) end
  end
  local now, added = time(), 0
  for name, n in pairs(open) do
    local gone = n - (have[name] or 0)
    if gone > 0 then
      d.entries[#d.entries + 1] = { t = math.min(now, (last[name] or now) + 1), k = "gone", i = name, q = gone, g = 0, f = 0, v = 3 }
      added = added + 1
    end
  end
  d.reconciled = now
  if added > 0 then FI:Fire("FI_LEDGER_CHANGED") end
  return added
end
-- (the last reason it couldn't run is kept, so it can be read back from the saved file)
function L:Reconcile(announce)
  local added, why = reconcile(self)
  local d = FI.db and self:Data()
  if d then d.reconcileWhy = (not added) and { t = time(), why = why } or nil end
  if added and added > 0 and announce then
    FI:Print("P&L: wrote off %d item%s you no longer have (not in your bags, bank, mail or auctions).", added, added == 1 and "" or "s")
  end
  return added, why
end
local function reconcileSoon() FI:Debounce("ledgerReconcile", 3, function() L:Reconcile(true) end) end
FI:On("MAIL_CLOSED", reconcileSoon)
FI:On("BANKFRAME_CLOSED", reconcileSoon)
FI:On("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
  if (isLogin ~= nil or isReload ~= nil) and not (isLogin or isReload) then return end
  C_Timer.After(15, reconcileSoon)
end)

-- Totals since `since` (a time), for this character.
--
-- Only items you bought on the AH and sold again count as flips.
-- Each sale is matched against your earlier AH purchases of the same item, oldest
-- first, and its profit is what you got (after the AH cut) minus what those units
-- cost. Units you never bought on the AH (farmed, crafted, looted) aren't counted,
-- and neither are purchases you haven't sold yet ("holding").
-- Worked out again only when something it depends on changes: the trades or the
-- own-materials setting. (It reads only the ledger's rows, prices included as they
-- were saved: a scan, AuctionX Data, the market on screen can't change it.)
-- Callers only read the result.
-- Positions also read today's prices, so they're worked out again on those too.
local summaryCache, summaryVersion, openCache = {}, 0, {}
local positionsCache, positionsVersion = nil, 0
local function pricesChanged()
  positionsVersion = positionsVersion + 1; positionsCache = {}
end
local function summaryChanged()
  summaryVersion = summaryVersion + 1; summaryCache = {}; openCache = {}
  pricesChanged()
  -- (it used to be worked out again out of sight a few seconds later: a long frame
  -- per character, felt in busy places. The first look after a change works it out.)
end
FI:On("FI_LEDGER_CHANGED", summaryChanged)
for _, ev in ipairs({ "FI_SCAN_DONE", "FI_DATA_MERGED", "FI_MARKET_CHANGED", "FI_PARTNER_CHANGED" }) do
  FI:On(ev, pricesChanged)
end
local function summaryKey(d, since)
  local last = d.entries[#d.entries]
  return table.concat({ tostring(d), since or 0, #d.entries, last and last.t or 0, last and (last.k or "") or "",
    tostring(FI.settings and FI.settings.ownMats), summaryVersion }, "|")
end
function L:Summary(since, who)
  local d = self:Data(who)
  local key = summaryKey(d, since)
  local hit = summaryCache[key]
  if hit then return hit end
  local s = self:SummaryNow(since, who)
  summaryCache[key] = s
  return s
end

-- every trade in time order (purchases first on the same timestamp), whatever
-- the period: a sale this week can use stock bought last month
-- (a lost deposit before a sale in the same second: it was paid listing the units
-- that sale may close, and belongs to their position)
local ORDER = { buy = 1, got = 1, craft = 2, de = 2, use = 3, sent = 3, deposit = 3, sale = 4, vendor = 4, gone = 5 }
local function inOrder(d)
  local list = {}
  for _, e in ipairs(d.entries) do
    if e.i then list[#list + 1] = e end
  end
  local function before(x, y)
    if x.t ~= y.t then return x.t < y.t end
    return (ORDER[x.k] or 4) < (ORDER[y.k] or 4)
  end
  -- (trades are written in time order: only sort when some aren't)
  local sorted = true
  for i = 2, #list do if before(list[i], list[i - 1]) then sorted = false; break end end
  if not sorted then
    -- (one number per trade: time, then the kind's order; ties keep their place)
    local key, pos = {}, {}
    for i, e in ipairs(list) do key[e] = e.t * 8 + (ORDER[e.k] or 4); pos[e] = i end
    table.sort(list, function(x, y)
      local a, b = key[x], key[y]
      if a ~= b then return a < b end
      return pos[x] < pos[y]
    end)
  end
  return list
end

-- How many of each thing bought (or made from what was bought) you still have:
-- Summary(0).open, without the costs, positions and totals. For the checks that run
-- as you cast and as your bags change. A fresh table each time (callers count it down).
function L:OpenCounts(who)
  local d = self:Data(who)
  local key = summaryKey(d, 0)
  local open = openCache[key]
  if not open then
    local hit = summaryCache[key]
    if hit then
      open = {}
      for name, n in pairs(hit.open) do if n > 0 then open[name] = n end end
    else
      open = {}
      local function take(name, need)
        local have = open[name] or 0
        local got = math.min(have, need)
        open[name] = have - got
        return got
      end
      for _, e in ipairs(inOrder(d)) do
        local q = math.max(1, e.q or 1)
        local k = e.k
        if k == "buy" or k == "got" then
          open[e.i] = (open[e.i] or 0) + q
        elseif k == "craft" then
          for _, m in ipairs(e.r or {}) do take(m[1], m[2]) end
          open[e.i] = (open[e.i] or 0) + q
        elseif k == "de" then
          if take(e.i, q) > 0 then
            for _, o in ipairs(e.out or {}) do open[o[1]] = (open[o[1]] or 0) + o[2] end
          end
        elseif k == "gone" or k == "use" or k == "sale" or k == "vendor" or k == "sent" then
          take(e.i, q)
        end
      end
      for name, n in pairs(open) do if n <= 0 then open[name] = nil end end
    end
    openCache[key] = open
  end
  local copy = {}
  for name, n in pairs(open) do copy[name] = n end
  return copy
end

function L:SummaryNow(since, who)
  local d = self:Data(who)
  local s = { income = 0, fees = 0, spent = 0, sales = 0, buys = 0, items = {},
    farmed = 0, farmedSales = 0, holding = 0, holdingUnits = 0, flipOf = {} }
  local list = inOrder(d)
  -- your own materials (not bought on the AH): at market price, or free
  local ownAtMarket = (FI.settings and FI.settings.ownMats or "market") ~= "free"
  -- lots: item -> { { qty, unitCost, fromDeal, crafted, root, ownPerUnit }, ... } oldest first.
  -- ownPerUnit: how much of the cost is your own materials at market price (gold you
  -- never spent: it's added back to Farming, so the total is the gold you really made)
  -- root: the entry that started the position these units belong to. A craft, a
  -- disenchant or a sale that uses units from several positions joins them into one
  -- (like a stock position: it stays one position until you're flat).
  local lots, heads = {}, {}
  local parent = {}
  local function find(x)
    while parent[x] and parent[x] ~= x do x = parent[x] end
    return x
  end
  local function join(roots, fallback)
    local r
    for _, x in ipairs(roots) do
      x = find(x)
      if not r then r = x elseif x ~= r then parent[x] = r end
    end
    r = r or fallback
    parent[r] = parent[r] or r
    return r
  end
  s.steps, s.find, s.lots, s.depositRoots = {}, find, lots, {}
  local function step(t) s.steps[#s.steps + 1] = t; return t end
  local farmItems = {}
  s.farmGross, s.farmFees, s.dealSales, s.dealNet, s.dealCost = 0, 0, 0, 0, 0
  s.farmDeposits = 0 -- deposits lost listing farmed things (Farming pays them)
  s.mixedSales = 0
  s.craftSales, s.craftNet, s.craftCost, s.crafts, s.craftCostOf, s.craftOf = 0, 0, 0, 0, {}, {}
  s.used, s.uses, s.usedUnits, s.usedOf, s.usedCostOf = 0, 0, 0, {}, {}
  s.deCostOf, s.goneCostOf, s.written, s.writtenUnits = {}, {}, 0, 0
  -- mailed to (sent) or from (got) your other characters: moves no gold
  s.sent, s.sends, s.sentUnits, s.sentOf, s.sentCostOf, s.sentPartsOf, s.gotCostOf = 0, 0, 0, {}, {}, {}, {}
  -- take `need` units of an item from the oldest lots
  -- parts (optional): each run of lots taken alike, { n, c (cost), deal, made, own }
  local function take(name, need, parts)
    local r = { cost = 0, got = 0, own = 0, dealGot = 0, dealCost = 0, craftGot = 0, craftCost = 0, roots = {} }
    local queue = lots[name]
    local head = heads[name] or 1
    while need > 0 and queue and queue[head] do
      local lot = queue[head]
      local n = math.min(need, lot[1])
      local c = n * lot[2]
      r.cost, r.got, need = r.cost + c, r.got + n, need - n
      r.own = r.own + n * (lot[6] or 0)
      if lot[3] then r.dealGot, r.dealCost = r.dealGot + n, r.dealCost + c end
      if lot[4] then r.craftGot, r.craftCost = r.craftGot + n, r.craftCost + c end
      r.roots[#r.roots + 1] = lot[5]
      if parts then
        -- (one part per run at the same cost each: lots at different costs merged into
        -- one averaged the recipient's per-sale profit)
        local own, last = n * (lot[6] or 0), parts[#parts]
        if last and last.deal == lot[3] and last.made == lot[4] and last.u == lot[2] and last.ou == (lot[6] or 0) then
          last.n, last.c, last.own = last.n + n, last.c + c, (last.own or 0) + own
        else
          parts[#parts + 1] = { n = n, c = c, deal = lot[3], made = lot[4], own = own, u = lot[2], ou = lot[6] or 0 }
        end
      end
      lot[1] = lot[1] - n
      if lot[1] <= 0 then
        queue[head] = false -- release the lot while preserving the array length for appends
        head = head + 1
      end
    end
    if queue and head > #queue then
      lots[name], heads[name] = {}, nil
    elseif queue then
      heads[name] = head
    end
    return r
  end
  local function put(name, q, unit, deal, crafted, root, ownUnit)
    lots[name] = lots[name] or {}
    table.insert(lots[name], { q, unit, deal, crafted, root, ownUnit or 0 })
  end
  -- Units that left with nothing to show for them (gone from everywhere you keep
  -- things, or disenchanted into dust we never saw): what they cost is a loss. It
  -- closes their position like a sale for nothing.
  local function writeOff(e, r, item)
    if r.got <= 0 then return end
    s.goneCostOf[e] = r.cost
    step({ e = e, root = join(r.roots, e), kind = "sale", gone = true, vendor = false, q = r.got, of = r.got,
      cost = r.cost, gross = 0, fee = 0, net = 0 })
    if e.t >= since then
      s.written, s.writtenUnits = s.written + r.cost, s.writtenUnits + r.got
      s.spent = s.spent + r.cost
      -- your own materials in it (at market) were never gold you spent: they go back to
      -- Farming, as when such a craft sells, so the total is the gold really lost
      s.ownLost = s.ownLost + r.own
      local per = s.items[item] or { net = 0 }
      s.items[item] = per
      per.net = per.net - r.cost
    end
  end
  s.ownSold, s.ownLost = 0, 0
  for _, e in ipairs(list) do
    local q = math.max(1, e.q or 1)
    if e.k == "buy" then
      parent[e] = e
      put(e.i, q, e.g / q, e.deal, nil, e)
      step({ e = e, root = e, kind = "buy", q = q, cost = e.g })
    elseif e.k == "got" then
      -- mailed to you by another of your characters: their units, at what they cost
      -- them (in the lots they came from, marks and all). No gold changed hands.
      parent[e] = e
      local parts, n, cost, deal = type(e.p) == "table" and e.p or {}, 0, 0, nil
      for _, x in ipairs(parts) do n, cost = n + (tonumber(x.n) or 0), cost + (tonumber(x.c) or 0) end
      if #parts > 0 and n == q then
        for _, x in ipairs(parts) do
          local xn = tonumber(x.n) or 0
          if xn > 0 then put(e.i, xn, (tonumber(x.c) or 0) / xn, x.deal, x.made, e, (tonumber(x.own) or 0) / xn) end
          if x.deal then deal = true end
        end
      else
        cost = tonumber(e.c) or 0
        put(e.i, q, cost / q, nil, nil, e)
      end
      s.gotCostOf[e] = cost
      step({ e = e, root = e, kind = "got", q = q, cost = cost, deal = deal })
    elseif e.k == "craft" then
      -- bought materials at what they cost you; your own at market (or free);
      -- vendor materials always at the vendor price
      local cost, own, ownMkt, roots, mats = 0, 0, 0, {}, {}
      for _, m in ipairs(e.r or {}) do
        local r = take(m[1], m[2])
        local mine = m[2] - r.got
        local c = (mine > 0) and mine * ((m[4] or ownAtMarket) and (m[3] or 0) or 0) or 0
        own = own + c
        if not m[4] then ownMkt = ownMkt + c end -- vendor mats are gold you really spent
        ownMkt = ownMkt + r.own
        cost = cost + c + r.cost
        for _, x in ipairs(r.roots) do roots[#roots + 1] = x end
        mats[#mats + 1] = { name = m[1], n = m[2], bought = r.got, vendor = m[4], cost = c + r.cost }
      end
      local root = join(roots, e)
      put(e.i, q, cost / q, nil, true, root, ownMkt / q)
      s.craftCostOf[e] = cost
      step({ e = e, root = root, kind = "craft", q = q, cost = cost, own = own, mats = mats })
      if e.t >= since then s.crafts = s.crafts + 1 end
    elseif e.k == "de" then
      -- disenchanted something you bought: its cost moves onto the dust and shards,
      -- shared out by what each was worth at the time
      local r = take(e.i, q)
      if r.got > 0 and #(e.out or {}) == 0 then
        writeOff(e, r, e.i) -- (no dust seen: nothing to carry its cost)
      elseif r.got > 0 then
        local root = join(r.roots, e)
        local total, outs = 0, e.out or {}
        for _, o in ipairs(outs) do total = total + math.max(1, o[3] or 0) * o[2] end
        for _, o in ipairs(outs) do
          local share = (total > 0) and (math.max(1, o[3] or 0) * o[2] / total) or (1 / #outs)
          put(o[1], o[2], r.cost * share / o[2], nil, true, root, r.own * share / o[2])
        end
        s.deCostOf[e] = r.cost
        step({ e = e, root = root, kind = "de", q = r.got, cost = r.cost, outs = outs })
      end
    elseif e.k == "deposit" then
      -- a lost deposit belongs to the position of the units it was posting (those
      -- still held), so Positions count it as the Summary does
      local queue = lots[e.i]
      local lot = queue and queue[heads[e.i] or 1]
      if lot and lot[5] then s.depositRoots[#s.depositRoots + 1] = { e = e, root = lot[5] } end
      if e.t >= since and lot then
        s.fees = s.fees + e.f
        local per = s.items[e.i] or { net = 0 }
        s.items[e.i] = per
        per.net = per.net - e.f
      elseif e.t >= since then
        -- nothing bought of it held: it was farmed, and so is what its listing cost
        -- (Flipping took it, though no position had it)
        s.farmed, s.farmDeposits = s.farmed - e.f, s.farmDeposits + e.f
      end
    elseif e.k == "gone" then
      writeOff(e, take(e.i, q), e.i)
    elseif e.k == "use" then
      -- used it yourself: what it cost leaves "holding", but it isn't a loss on a flip
      local r = take(e.i, q)
      s.usedOf[e], s.usedCostOf[e] = r.got, r.cost
      if r.got > 0 then
        step({ e = e, root = join(r.roots, e), kind = "use", q = r.got, cost = r.cost })
        if e.t >= since then
          s.used, s.uses, s.usedUnits = s.used + r.cost, s.uses + 1, s.usedUnits + r.got
        end
      end
    elseif e.k == "sent" then
      -- mailed to another of your characters: they leave "holding" here, and their
      -- cost goes with them (it isn't a loss, and no gold changed hands)
      local parts = {}
      local r = take(e.i, q, parts)
      s.sentOf[e], s.sentCostOf[e], s.sentPartsOf[e] = r.got, r.cost, parts
      if r.got > 0 then
        step({ e = e, root = join(r.roots, e), kind = "sent", q = r.got, cost = r.cost })
        if e.t >= since then
          s.sent, s.sends, s.sentUnits = s.sent + r.cost, s.sends + 1, s.sentUnits + r.got
        end
      end
    elseif e.k == "sale" or e.k == "vendor" then
      local r = take(e.i, q)
      local got, cost = r.got, r.cost
      local vendor = e.k == "vendor"
      s.flipOf[e] = got
      s.saleCostOf = s.saleCostOf or {}
      s.saleCostOf[e] = cost
      s.craftOf[e] = r.craftGot
      local share = got / q
      if got > 0 then
        step({ e = e, root = join(r.roots, e), kind = "sale", vendor = vendor, q = got, of = q, cost = cost,
          gross = e.g * share, fee = e.f * share, net = (e.g - e.f) * share })
      end
      if e.t >= since then
        if r.craftGot > 0 then
          s.craftSales = s.craftSales + 1
          s.craftCost = s.craftCost + r.craftCost
          s.craftNet = s.craftNet + (e.g - e.f) * r.craftGot / q - r.craftCost
        end
        if got > 0 then
          s.ownSold = s.ownSold + r.own
          local income, fee = e.g * share, e.f * share
          s.income = s.income + income
          s.fees = s.fees + fee
          s.spent = s.spent + cost
          s.sales = s.sales + 1
          local per = s.items[e.i] or { net = 0 }
          s.items[e.i] = per
          per.net = per.net + income - fee - cost
        end
        if r.dealGot > 0 then
          s.dealSales = s.dealSales + 1
          s.dealCost = s.dealCost + r.dealCost
          s.dealNet = s.dealNet + (e.g - e.f) * r.dealGot / q - r.dealCost
        end
        if got < q and not vendor then -- (only AH sales count as farming)
          -- (one sale, part bought and part farmed, is in both counts: once here)
          if got > 0 then s.mixedSales = s.mixedSales + 1 end
          local fs = 1 - share
          s.farmed = s.farmed + (e.g - e.f) * fs
          s.farmGross = s.farmGross + e.g * fs
          s.farmFees = s.farmFees + e.f * fs
          s.farmedSales = s.farmedSales + 1
          farmItems[e.i] = (farmItems[e.i] or 0) + (e.g - e.f) * fs
        end
      end
    end
  end
  for name, v in pairs(farmItems) do
    if not s.farmTop or v > s.farmTop.net then s.farmTop = { name = name, net = v } end
  end
  -- bought and not sold yet (any time): their cost
  s.open = {}
  for name, queue in pairs(lots) do
    local first = heads[name] or 1
    -- Expose only open lots, densely indexed in purchase order.
    if first > 1 then lots[name] = {} end
    for i = first, #queue do
      local lot = queue[i]
      if first > 1 then lots[name][i - first + 1] = lot end
      s.holding = s.holding + lot[1] * lot[2]
      s.holdingUnits = s.holdingUnits + lot[1]
      s.open[name] = (s.open[name] or 0) + lot[1]
    end
  end
  for _, e in ipairs(d.entries) do
    if e.k == "buy" and e.t >= since then s.buys = s.buys + 1 end
  end
  s.net = s.income - s.fees - s.spent
  if s.spent > 0 then s.roi = s.net / s.spent * 100 end
  if s.dealCost > 0 then s.dealRoi = s.dealNet / s.dealCost * 100 end
  if s.craftCost > 0 then s.craftRoi = s.craftNet / s.craftCost * 100 end
  -- Your own materials at market price were counted as a cost of the crafts that
  -- sold, but you never spent that gold: it's what your farmed mats earned, so it
  -- goes to Farming. Flipping + Farming = the gold you really made.
  -- (and the same for such crafts written off)
  s.farmed = s.farmed + s.ownSold + s.ownLost
  s.ownMatsSold = s.ownSold + s.ownLost
  s.total = s.net + s.farmed
  for name, per in pairs(s.items) do
    if not s.best or per.net > s.best.net then s.best = { name = name, net = per.net } end
  end
  return s
end

-- Market price by item name (the ledger knows names, the price data knows IDs)
-- The index is built from names we already keep. It used to ask the game about every
-- item without one, after every scan (a guildmate's too): for items the game hadn't
-- loaded, that's a server request each, thousands at once.
-- own: leave out Blizzard's prices (for what gets saved: they may not be kept)
function L:PriceByName(name, own)
  local realm = FI:Realm()
  if not self.nameIndex or self.nameIndexAt ~= realm then
    self.nameIndex, self.nameIndexAt = {}, realm
    for id, it in pairs(realm.items) do
      if it.n then self.nameIndex[it.n] = id end
    end
  end
  local id = self.nameIndex[name]
  -- gear with a random suffix ("... of the Owl"): priced by its own suffix, what full
  -- scans keep for it (not the item's, which mixes every suffix). It used to have no price.
  if not id then
    if not self.sfxIndex or self.sfxIndexAt ~= realm then
      self.sfxIndex, self.sfxIndexAt = {}, realm
      for sid, variants in pairs(realm.sfx or {}) do
        for suffix, v in pairs(type(variants) == "table" and variants or {}) do
          if type(v) == "table" and v.n and not self.sfxIndex[v.n] then self.sfxIndex[v.n] = { id = sid, s = suffix, v = v } end
        end
      end
    end
    local x = self.sfxIndex[name]
    if x then
      if own then
        local home = FI:Market("home").sfx
        local hv = home and home[x.id] and home[x.id][x.s]
        return hv and hv.mkt, x.id
      end
      -- (its usual price over the last days, never above what it's listed at now)
      local usual = FI.Suffix and FI.Suffix.Value and FI.Suffix:Value(x.v, time())
      return usual and ((x.v.mkt or 0) > 0 and math.min(x.v.mkt, usual) or usual) or nil, x.id
    end
  end
  if id == nil then
    -- not indexed: the game knows it by name if it's loaded (in your bags, just
    -- looted). Remember a miss until the next scan.
    local _, link = FI.GetItemInfo(name)
    id = FI:ItemIDFromLink(link)
    if id and not FI:Price(id, realm) then id = nil end
    self.nameIndex[name] = id or false
  end
  if own then
    -- (saved: your faction's AH, whichever market is on screen)
    local it = id and (FI:Market("home").items or {})[id]
    return it and it.mkt, id or nil
  end
  -- (what it's worth held: never above its usual price, see FI:ValuePrice)
  return id and FI:ValuePrice(id, realm) or nil, id or nil
end

-- names learned later go straight in (FI:ItemName); a new scan can price a miss
function L:NoteName(name, id)
  if self.nameIndex and self.nameIndexAt == FI:Realm() then self.nameIndex[name] = id end
end
local function forgetMisses()
  L.sfxIndex = nil -- (a scan can bring new suffixes)
  local idx = L.nameIndex
  if not idx then return end
  for name, id in pairs(idx) do if id == false then idx[name] = nil end end
end
FI:On("FI_SCAN_DONE", forgetMisses)
FI:On("FI_DATA_MERGED", forgetMisses)

-- Positions: each chain from buying to selling, like a broker's trade history.
-- Bought 20 Light Leather -> crafted 4 gloves -> sold 2, sold 2 = one position.
-- Units from different purchases that end up in the same craft or sale join into
-- one position; a position is closed once none of its units are left.
-- Returns a list of { steps, cost, proceeds, soldCost, usedCost, deposits, realized, roi,
-- openUnits, openCost, openValue, opened, closed, last, status, name, deal,
-- sentCost, sentTo (mailed to another of your characters), from (mailed by one) }
-- unrealized: worth now less cost, of the units that have a price. Units with none
-- (unpriced, their cost unpricedCost) are left out of both sides: counted as worth
-- nothing, they showed their whole cost as a loss.
-- (cached like the summary it's made from)
positionsCache = {}
function L:Positions(since, who)
  since = since or 0
  local d = self:Data(who)
  local last = d.entries[#d.entries]
  local key = table.concat({ tostring(d), since, #d.entries, last and last.t or 0, last and (last.k or "") or "",
    tostring(FI.settings and FI.settings.ownMats), summaryVersion, positionsVersion }, "|")
  local c = positionsCache[key]
  if c then return c[1], c[2] end
  local a, b = self:PositionsNow(since, who)
  positionsCache[key] = { a, b }
  return a, b
end

function L:PositionsNow(since, who)
  since = since or 0
  local s = self:Summary(0, who)
  local find, groups, order = s.find, {}, {}
  for _, st in ipairs(s.steps) do
    local r = find(st.root)
    local g = groups[r]
    if not g then
      g = { steps = {}, cost = 0, own = 0, realizedIn = 0, salesIn = 0, proceeds = 0, gross = 0, fees = 0, soldCost = 0, usedCost = 0, sentCost = 0,
        openUnits = 0, openCost = 0, openValue = 0, unpriced = 0, unpricedCost = 0, openCostPriced = 0, deposits = 0, opened = st.e.t, last = st.e.t, ins = {}, outs = {} }
      groups[r] = g
      order[#order + 1] = g
    end
    g.steps[#g.steps + 1] = st
    if not st.e.v and (st.kind == "buy" or st.kind == "sale") then g.legacy = true end
    g.last = math.max(g.last, st.e.t)
    g.opened = math.min(g.opened, st.e.t)
    if st.kind == "buy" then
      g.cost = g.cost + st.cost
      g.ins[st.e.i] = true
      if st.e.deal then g.deal = true end
    elseif st.kind == "got" then
      -- mailed by another of your characters: what it cost them is this position's cost
      g.cost = g.cost + st.cost
      g.ins[st.e.i] = true
      g.from = st.e.from
      if st.deal then g.deal = true end
    elseif st.kind == "sent" then
      g.sentCost = g.sentCost + st.cost
      g.sentTo = st.e.to
    elseif st.kind == "craft" then
      g.own = g.own + st.own
      g.cost = g.cost + st.own -- your own and vendor materials join the cost
      g.ownMats = g.ownMats or {}
      for _, m in ipairs(st.mats or {}) do if m.bought < m.n then g.ownMats[m.name] = true end end
      g.crafted = true
    elseif st.kind == "de" then
      g.disenchanted = true
    elseif st.kind == "use" then
      g.usedCost = g.usedCost + st.cost
    elseif st.kind == "sale" then
      g.proceeds = g.proceeds + st.net
      g.gross = g.gross + st.gross
      g.fees = g.fees + st.fee
      g.soldCost = g.soldCost + st.cost
      if st.e.t >= since then
        g.realizedIn = g.realizedIn + st.net - st.cost
        if not st.gone then g.salesIn = g.salesIn + 1 end -- (a write-off isn't a sale)
      end
      g.outs[st.e.i] = true
      g.closed = st.e.t
    end
  end
  -- deposits lost listing a position's units: part of what it made or lost
  for _, x in ipairs(s.depositRoots or {}) do
    local g = groups[find(x.root)]
    if g then
      g.deposits = g.deposits + x.e.f
      g.last = math.max(g.last, x.e.t)
      g.steps[#g.steps + 1] = { e = x.e, root = x.root, kind = "deposit", q = x.e.q or 1, cost = x.e.f }
      if x.e.t >= since then g.realizedIn = g.realizedIn - x.e.f end
    end
  end
  -- what's still held, and what it's worth now (after the AH cut)
  for name, queue in pairs(s.lots) do
    for _, lot in ipairs(queue) do
      local g = lot[5] and groups[find(lot[5])]
      if g and lot[1] > 0 then
        g.openUnits = g.openUnits + lot[1]
        g.openCost = g.openCost + lot[1] * lot[2]
        local mkt = self:PriceByName(name)
        if mkt then
          g.openValue = g.openValue + lot[1] * mkt * (1 - FI:CutRate())
          g.openCostPriced = g.openCostPriced + lot[1] * lot[2]
        else
          g.unpriced, g.unpricedCost = g.unpriced + lot[1], g.unpricedCost + lot[1] * lot[2]
        end
        g.held = g.held or {}
        g.held[name] = (g.held[name] or 0) + lot[1]
      end
    end
  end
  local out = {}
  -- (made once, not in every comparison: that was a new table per comparison)
  local O = { buy = 1, got = 1, craft = 2, de = 2, use = 3, sent = 3, deposit = 3, sale = 4, gone = 5 }
  local function byTime(a, b)
    if a.e.t ~= b.e.t then return a.e.t < b.e.t end
    return (O[a.kind] or 4) < (O[b.kind] or 4)
  end
  for _, g in ipairs(order) do
    table.sort(g.steps, byTime)
    g.realized = g.proceeds - g.soldCost - g.deposits
    if g.soldCost > 0 then g.roi = g.realized / g.soldCost * 100 end
    g.status = g.openUnits > 0 and "open" or "closed"
    if g.status == "open" then
      g.closed = nil
      g.unrealized = g.openValue - g.openCostPriced
    end
    -- a name: what went in -> what came out. AuctionX: the full lists are kept too
    -- (g.inList, g.outList, sorted) for the Gains page (UI/Gains.lua)
    local function list(set, skip)
      local l = {}
      for n in pairs(set) do if not (skip and skip[n]) then l[#l + 1] = n end end
      table.sort(l)
      return l
    end
    local function names(l)
      if #l > 2 then return l[1] .. " +" .. (#l - 1) end
      return table.concat(l, " + ")
    end
    -- (made only from your own materials: those are what went in)
    g.inList = list(next(g.ins) and g.ins or (g.ownMats or {}))
    g.outList = list(g.outs, g.ins)
    if #g.outList == 0 and g.held then g.outList = list(g.held, g.ins) end
    local ins, outs = names(g.inList), names(g.outList)
    g.name = (ins ~= "" and outs ~= "") and (ins .. " > " .. outs) or (ins ~= "" and ins or outs)
    -- only positions that did something in the period (a sale only counts when it
    -- closed a position, an open one counts while it's open)
    if g.last >= since or g.status == "open" then
      -- positions with nothing bought or sold (a craft from your own mats, not sold) aren't trades
      if g.cost > 0 or g.proceeds > 0 then out[#out + 1] = g end
    end
  end
  return out, s
end

-- A position closed by using it all up (nothing sold), or by mailing it all to
-- another of your characters (it goes on there, so the Gains page leaves it out).
-- AuctionX: moved here from UI/Positions.lua so the Gains page shares them.
function L.UsedOnly(g)
  return g.status == "closed" and (g.usedCost or 0) > 0 and (g.proceeds or 0) == 0 and (g.soldCost or 0) == 0
end
function L.SentOnly(g)
  return g.status == "closed" and (g.sentCost or 0) > 0 and (g.usedCost or 0) == 0 and (g.proceeds or 0) == 0 and (g.soldCost or 0) == 0
end

-- What your bags would fetch at market price right now (not yet sold, so "unrealized")
-- ---------------------------------------------------------------------------
-- Your bank. The game only shows it while you're at a banker, so we keep a copy of
-- what's in it (per character) each time it's open and anything in it changes, and
-- value that copy at today's prices. Like bags: only things you could sell (not
-- soulbound). Kept with your own things (it's the same in both markets).
-- ---------------------------------------------------------------------------
local BANK = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or _G.BANK_CONTAINER or -1
local function bankBags()
  -- bank bags come after all your carried bags (after the reagent bag, where there is one)
  local first = (Enum and Enum.BagIndex and Enum.BagIndex.BankBag_1) or (FI.LastBag() + 1)
  local list = { BANK }
  for b = first, first + (_G.NUM_BANKBAGSLOTS or 6) - 1 do list[#list + 1] = b end
  return list
end
L.bankOpen = false

function L:SnapshotBank()
  if not self.bankOpen or not C_Container or not C_Container.GetContainerNumSlots then return end
  -- names: everything in it by the name in its link (what the P&L counts by: gear
  -- with a random suffix has its own), soulbound too
  local items, names, bound, slots = {}, {}, 0, 0
  for _, bag in ipairs(bankBags()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      slots = slots + 1
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID then
        if info.isBound then bound = bound + 1
        else items[info.itemID] = (items[info.itemID] or 0) + (info.stackCount or 1) end
        local name = type(info.hyperlink) == "string" and info.hyperlink:match("%[(.-)%]")
        if name and name ~= "" then names[name] = (names[name] or 0) + (info.stackCount or 1) end
      end
    end
  end
  if slots == 0 then return end -- not loaded: keep the last copy
  local realm = FI:Market("home")
  realm.bank = realm.bank or {}
  realm.bank[FI:Me()] = { t = time(), items = items, names = names, bound = bound }
  self.bankDirty = nil
  FI:Fire("FI_BANK_CHANGED")
end

FI:On("BANKFRAME_OPENED", function()
  L.bankOpen = true
  C_Timer.After(0.3, function() L:SnapshotBank() end) -- (its slots fill in a moment after)
end)
-- A change waiting for its (debounced) copy is copied as the bank closes: the bank can
-- still be read then, but not half a second later, so taking things out and walking off
-- left them in the saved bank and Net Worth counted them twice (bank and bags). 3.20.0.
-- The copy is also marked changed (as upstream does), so the P&L check writes nothing
-- off by it until the next visit: a copy read as the bank closes can come back empty.
FI:On("BANKFRAME_CLOSED", function()
  if L.bankOpen and L.bankDirty then
    L.bankDirty = nil
    L:SnapshotBank()
    local banks = FI:Market("home").bank
    local mine = banks and banks[FI:Me()]
    if mine then mine.changed = time() end
  end
  L.bankOpen = false
end)
for _, e in ipairs({ "PLAYERBANKSLOTS_CHANGED", "PLAYERBANKBAGSLOTS_CHANGED", "BAG_UPDATE_DELAYED" }) do
  FI:On(e, function()
    if not L.bankOpen then return end
    L.bankDirty = true
    FI:Debounce("bankSnapshot", 0.5, function()
      if L.bankOpen then
        L.bankDirty = nil
        L:SnapshotBank()
      end
    end)
  end)
end

-- What a character's bank would fetch at market prices (the market you're viewing).
-- Returns total, { {id, count, value}... } most valuable first, last seen time,
-- unpriced count (items with no price yet) — or nil if that bank was never seen.
function L:BankValue(who)
  local banks = FI:Market("home").bank
  local b = banks and banks[who or FI:Me()]
  if not b then return nil end
  local realm = FI:Realm()
  local total, list, unpriced = 0, {}, 0
  for id, n in pairs(b.items or {}) do
    local price = FI:ValuePrice(id, realm)
    if price and price > 0 then
      local v = price * n
      total = total + v
      list[#list + 1] = { id = id, n = n, value = v }
    else
      unpriced = unpriced + 1
    end
  end
  table.sort(list, function(a, c) return a.value > c.value end)
  return total, list, b.t, unpriced, b.bound or 0
end

-- every character's bank you've opened on this realm
function L:Banks()
  local banks = FI:Market("home").bank or {}
  local out = {}
  for who in pairs(banks) do
    local total, _, t = self:BankValue(who)
    out[#out + 1] = { who = who, total = total or 0, t = t }
  end
  table.sort(out, function(a, c) return a.total > c.total end)
  return out
end

function L:BagValue()
  if not C_Container or not C_Container.GetContainerNumSlots then return 0 end
  local realm = FI:Realm()
  -- counted by item first, then each item priced once (not once per stack)
  local counts = {}
  for bag = 0, FI.LastBag() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isBound then
        counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
      end
    end
  end
  local total = 0
  for id, n in pairs(counts) do total = total + (FI:ValuePrice(id, realm) or 0) * n end
  return total
end

-- ---------------------------------------------------------------------------
-- Sold by trade. Items handed over in the trade window for gold are a sale, the same as
-- one on the AH (no AH cut): without this, what you bought and then sold to a player
-- vanished from your bags and was written off as a loss. A trade counts as a sale when
-- you give items, get gold and no items back (a swap isn't one). Trades with your
-- ledger partner are your shared business, not a sale, and aren't counted.
-- When several items go for one sum, it's split by what each is usually worth (its
-- usual price: spikes and troll listings left out, as everywhere). A price far off the
-- market (over 3x or under a third of it) is still what you got, but it's marked, since
-- other gold may have changed hands in the same trade. Trades never touch market prices.
-- ---------------------------------------------------------------------------
L.TRADE_ODD = 3
local tw -- the open trade window, as last read
local function tradeList(getInfo, getLink)
  local list = {}
  if not getInfo then return list end
  for i = 1, (_G.MAX_TRADABLE_ITEMS or 6) do
    local ok, name, _, n = pcall(getInfo, i)
    if ok and type(name) == "string" and name ~= "" then
      local okL, link = pcall(getLink or function() end, i)
      list[#list + 1] = { name = name, q = (type(n) == "number" and n > 0) and n or 1, id = okL and link and FI:ItemIDFromLink(link) or nil }
    end
  end
  return list
end
local function readTrade()
  if not tw then return end
  tw.give = tradeList(_G.GetTradePlayerItemInfo, _G.GetTradePlayerItemLink)
  tw.get = tradeList(_G.GetTradeTargetItemInfo, _G.GetTradeTargetItemLink)
  tw.goldOut = GetPlayerTradeMoney and GetPlayerTradeMoney() or 0
  tw.goldIn = GetTargetTradeMoney and GetTargetTradeMoney() or 0
end
FI:On("TRADE_SHOW", function()
  -- (with the surname: a first name alone took a namesake for your partner)
  local B = FI.Books
  local who = (B and B.UnitFullName and B.UnitFullName("NPC")) or (UnitName and UnitName("NPC")) or "?"
  tw = { who = who, give = {}, get = {}, goldIn = 0, goldOut = 0 }
  readTrade()
end)
FI:On("TRADE_MONEY_CHANGED", readTrade)
FI:On("TRADE_PLAYER_ITEM_CHANGED", readTrade)
FI:On("TRADE_TARGET_ITEM_CHANGED", readTrade)
FI:On("TRADE_ACCEPT_UPDATE", readTrade)
FI:On("UI_INFO_MESSAGE", function(_, kind, msg)
  if not tw then return end
  local done = (msg ~= nil and msg == _G.ERR_TRADE_COMPLETE)
    or (kind ~= nil and _G.LE_GAME_ERR_TRADE_COMPLETE ~= nil and kind == _G.LE_GAME_ERR_TRADE_COMPLETE)
  if not done then return end
  local t = tw
  tw = nil
  L:RecordTrade(t, time())
end)
-- (a cancelled trade never says it's complete; the next window starts over)

---A completed trade: the sales it makes (nil when it isn't one). Returns the entries.
function L:RecordTrade(t, now)
  if not t or #(t.give or {}) == 0 or #(t.get or {}) > 0 then return nil end
  local gold = (t.goldIn or 0) - (t.goldOut or 0)
  if gold <= 0 then return nil end
  if FI.Partner and FI.Partner.IsPartner and FI.Partner:IsPartner(t.who) then return nil end
  -- the items, by name (two stacks of one item are one sale)
  local byName, order = {}, {}
  for _, x in ipairs(t.give) do
    local e = byName[x.name]
    if not e then e = { name = x.name, q = 0, id = x.id }; byName[x.name] = e; order[#order + 1] = e end
    e.q = e.q + x.q
    e.id = e.id or x.id
  end
  -- what each is usually worth: the share of the gold it gets
  local total = 0
  for _, e in ipairs(order) do
    -- (your faction's AH, whichever market is on screen: this is saved)
    local usual = e.id and FI:ValuePrice(e.id, FI:Market("home")) or nil
    local vendor = e.id and select(11, FI.GetItemInfo(e.id)) or nil
    e.usual = usual
    e.weight = (usual or (vendor and vendor > 0 and vendor) or 1) * e.q
    total = total + e.weight
  end
  local d = self:Data()
  local out, left = {}, gold
  for i, e in ipairs(order) do
    local g = (i == #order) and left or math.floor(gold * e.weight / total + 0.5)
    left = left - g
    local entry = { t = now, k = "sale", i = e.name, q = e.q, g = g, f = 0, v = 2, via = "trade", to = t.who }
    if e.usual and e.usual > 0 then
      local ratio = (g / e.q) / e.usual
      if ratio > L.TRADE_ODD or ratio < 1 / L.TRADE_ODD then entry.odd = math.floor(ratio * 100 + 0.5) / 100 end
    end
    d.entries[#d.entries + 1] = entry
    out[#out + 1] = entry
    FI:Print("Sold by trade: %s x%s to %s for %s.%s", e.name, FI.Number(e.q), t.who, FI.Coins(g),
      entry.odd and (" |cffe8b84a(%sx its usual price: marked in the P&L)|r"):format(entry.odd) or "")
  end
  FI:Fire("FI_LEDGER_CHANGED")
  return out
end

