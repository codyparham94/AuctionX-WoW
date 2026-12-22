-- AuctionX ledger: auction sales, purchases, expiries and cancels, read from
-- the mailbox when the player opens it, plus what is waiting in the mail.
-- Read-only: nothing is taken from, returned or deleted in the mailbox.
local _, AX = ...
local DAY = 86400
local KEEP = 90 * DAY
local MAIL_DAYS = 30 -- auction house mail lasts 30 days
local SLOT_EDGE = 30 -- seconds a mail's worked-out arrival may move between reads (ReadMail)

-- Characters of the current auction house (alts included).
function AX.HouseChars()
  local out, house = {}, AX.HouseKey()
  for key, c in pairs(AX.db.chars) do
    if c.house == nil or c.house == house then
      out[#out + 1] = { key = key, c = c }
    end
  end
  return out
end

local byName
function AX.IdByName(name)
  if not name then
    return nil
  end
  if not byName then
    byName = {}
    for id, it in pairs(AX.db.items) do
      if it.n then
        byName[it.n] = id
      end
    end
  end
  local id = byName[name]
  if not id and C_Item and C_Item.GetItemInfoInstant then
    id = C_Item.GetItemInfoInstant(name)
  end
  return id
end

local function Ledger()
  local l = AX.db.ledger or { list = {}, seen = {} }
  AX.db.ledger = l
  return l
end

-- "Auction expired: %s" -> "^Auction expired: (.+)$"
local function SubjectPattern(fmt)
  if not fmt then
    return nil
  end
  return "^" .. fmt:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
end

-- One pass over the inbox. A mail is identified by kind, item, count,
-- amount and its arrival (to 10 minutes); seen[key] holds how many such
-- mails were recorded, so identical sales in one batch each count.
-- ponytail: an identical mail arriving in the same 10 minutes after the first ones were taken is missed.
local function ReadMail()
  if not (GetInboxNumItems and GetInboxHeaderInfo) then
    return
  end
  byName = nil
  local now, l, me = time(), Ledger(), AX.CharKey()
  local expired = SubjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT)
  local cancelled = SubjectPattern(AUCTION_REMOVED_MAIL_SUBJECT)
  local counts, mail, found = {}, {}, {}
  for i = 1, GetInboxNumItems() do
    local _, _, _, subject, _, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
    local arrived = now - (MAIL_DAYS - (daysLeft or MAIL_DAYS)) * DAY
    local firstId, firstQty
    for j = 1, (itemCount or 0) > 0 and (ATTACHMENTS_MAX_RECEIVE or 16) or 0 do
      local name, id, _, qty = GetInboxItem(i, j)
      if id then
        AX.NoteItem(id, name)
        mail[id] = (mail[id] or 0) + (qty or 1)
        firstId, firstQty = firstId or id, firstQty or qty
      end
    end
    local kind, name, id, qty, amount
    local invoice, iname, bid, consignment, icount, _
    if GetInboxInvoiceInfo then
      invoice, iname, _, bid, _, _, consignment, _, _, _, icount = GetInboxInvoiceInfo(i)
    end
    if invoice == "seller" then
      kind, name, qty, amount = "sold", iname, icount or 1, (bid or 0) - (consignment or 0)
    elseif invoice == "buyer" then
      kind, name, qty, amount = "bought", iname, icount or 1, bid or 0
    elseif subject and expired and subject:match(expired) then
      kind, name, id, qty, amount = "expired", subject:match(expired), firstId, firstQty or 1, 0
    elseif subject and cancelled and subject:match(cancelled) then
      kind, name, id, qty, amount = "cancelled", subject:match(cancelled), firstId, firstQty or 1, 0
    end
    if kind and name then
      name = name:gsub(" %(%d+%)$", "") -- "Tin Ore (20)" in some subjects
      -- the arrival time is worked out from the days left and moves by some seconds between
      -- reads: next to the edge of a 10-minute slot, the mail may be stored under the one beside it
      local head, slot = table.concat({ kind, name, qty, amount }, "|") .. "|", math.floor(arrived / 600)
      local key = head .. slot
      if not (l.seen[key] or counts[key]) then
        local into = arrived - slot * 600
        local beside = into < SLOT_EDGE and slot - 1 or into > 600 - SLOT_EDGE and slot + 1
        local other = beside and head .. beside
        if other and (l.seen[other] or counts[other]) then
          key = other
        end
      end
      counts[key] = (counts[key] or 0) + 1
      found[key] = { t = math.floor(arrived), k = kind, name = name, id = id or AX.IdByName(name), q = qty, g = amount, ch = me }
    end
  end
  local added = 0
  for key, n in pairs(counts) do
    for _ = (l.seen[key] or 0) + 1, n do
      local e = {}
      for k, v in pairs(found[key]) do
        e[k] = v
      end
      l.list[#l.list + 1] = e
      added = added + 1
    end
    l.seen[key] = math.max(l.seen[key] or 0, n)
  end
  local c = AX.Char()
  c.mail, c.mailAt = mail, now
  if added > 0 then
    table.sort(l.list, function(a, b)
      return a.t < b.t
    end)
    AX.Print(("ledger: %d new auction mail%s recorded."):format(added, added == 1 and "" or "s"))
  end
  if AX.Refresh then
    AX.Refresh()
  end
end

function AX.PruneLedger(now)
  now = now or time()
  local l = Ledger()
  local kept = {}
  for _, e in ipairs(l.list) do
    if now - e.t <= KEEP then
      kept[#kept + 1] = e
    end
  end
  l.list = kept
  for key in pairs(l.seen) do
    local bucket = tonumber(key:match("(%d+)$"))
    if not bucket or now - bucket * 600 > (MAIL_DAYS + 1) * DAY then
      l.seen[key] = nil
    end
  end
end

-- Entries of the last `days` days, totalled per item.
function AX.LedgerSummary(days, now)
  now = now or time()
  local rows, byKey, total = {}, {}, { sold = 0, revenue = 0, bought = 0, spent = 0, expired = 0, cancelled = 0, sales = 0 }
  for _, e in ipairs(Ledger().list) do
    if now - e.t <= days * DAY then
      local k = e.id or e.name
      local r = byKey[k]
      if not r then
        r = { id = e.id, name = e.name, sold = 0, revenue = 0, bought = 0, spent = 0, expired = 0, cancelled = 0, sales = 0 }
        byKey[k] = r
        rows[#rows + 1] = r
      end
      if e.k == "sold" then
        r.sold, r.revenue, r.sales = r.sold + e.q, r.revenue + e.g, r.sales + 1
      elseif e.k == "bought" then
        r.bought, r.spent = r.bought + e.q, r.spent + e.g
      elseif e.k == "expired" then
        r.expired = r.expired + (e.q or 1) -- units, like Sold
      elseif e.k == "cancelled" then
        r.cancelled = r.cancelled + 1
      end
    end
  end
  for _, r in ipairs(rows) do
    r.net = r.revenue - r.spent
    -- share of the units you listed that came back unsold (units, so it matches Sold and Expired)
    r.expirePct = (r.sold + r.expired) > 0 and r.expired / (r.sold + r.expired) or nil
    for k in pairs(total) do
      total[k] = total[k] + r[k]
    end
  end
  total.net = total.revenue - total.spent
  total.expirePct = (total.sold + total.expired) > 0 and total.expired / (total.sold + total.expired) or nil
  table.sort(rows, function(a, b)
    return a.net > b.net
  end)
  return rows, total
end

local pending
local function ReadSoon()
  if pending then
    return
  end
  pending = true
  C_Timer.After(1, function()
    pending = false
    pcall(ReadMail)
  end)
end
AX.On("MAIL_SHOW", ReadSoon)
AX.On("MAIL_INBOX_UPDATE", ReadSoon)
AX.On("PLAYER_ENTERING_WORLD", function()
  if AX.db then
    AX.PruneLedger()
  end
end)
