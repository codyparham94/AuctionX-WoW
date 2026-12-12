-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: your books. Where your gold comes from and goes, every trade with
-- another player, and the players you want to be careful with.
--   Income    every change in your gold, filed under what you were doing when it
--             happened: quests, loot, vendors, the Auction House, mail, trades, repairs,
--             training, flights. Kept per character, per day.
--   Trades    each trade with a player that went through: the gold and items each way,
--             the items priced at what they're worth on the AH, and a rating (Fair,
--             Check, Lopsided) with the reason. A rating is a private estimate from
--             listing prices, not proof of anything.
--   Players   a watchlist of player names, with a note. Opening a trade with one of them
--             shows a warning. AuctionX never blocks or changes a trade.
--   Week      this week's and last week's totals; the first login of a week prints last
--             week's (/axt report off stops that).
-- Everything stays in your saved data: nothing is sent anywhere.
--
-- Saved in the home market: books[character] = { flow = { [day] = { [source] = { in, out } } },
-- trades = { { t, who, give, take, gave = { id, qty, ... }, got = { id, qty, ... },
-- gaveV, gotV, unpriced, rate, why, gaveP, gotP (each kind's price each then, 0: none;
-- newer trades only) }, ... }, weekSeen }, and bookWatch[lower name] =
-- { name, note, t }.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.Books
local B = {}
FI.Books = B

-- Sources, in the order the Income view lists them
B.SOURCES = {
  { "quest", "Quests" }, { "loot", "Loot" }, { "vendor", "Vendors" }, { "ah", "Auction House" },
  { "mail", "Mail" }, { "trade", "Trades" }, { "repair", "Repairs" }, { "training", "Training" },
  { "flight", "Flights" }, { "other", "Other" },
}
B.WEEK_START = 3      -- weeks start on Tuesday (1 = Sunday), with the weekly reset
B.KEEP_TRADES = 500   -- the newest this many trades are kept
B.KEEP_DAYS = 400     -- days of income kept
-- Rating a trade: how much more you gave than you got, items at their AH worth
B.RATE = {
  CHECK = 0.20, CHECK_MIN = 10000,       -- 20%+ and 1g+ more: Check
  LOPSIDED = 0.50, LOPSIDED_MIN = 100000, -- 50%+ and 10g+ more: Lopsided
}

local function home() return FI:Market("home") end

---This character's books (or another's)
function B:Data(who)
  local m = home()
  m.books = m.books or {}
  who = who or FI:Me()
  local d = m.books[who]
  if not d then
    d = { flow = {}, trades = {} }
    m.books[who] = d
  end
  d.flow, d.trades = d.flow or {}, d.trades or {}
  return d
end

-- Days are counted in local time, so "today" and a week line up with your clock.
-- A day's number is its date's (days since 1 Jan 1970), worked out from the date itself:
-- the same number as before from UTC-11 to UTC+12, where it came from local noon's time.
-- (Further east, local noon falls on the day before in UTC: a day changing to summer
-- time there got the number of the day before it, and dates showed a day late.)
local function civilDay(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
  return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end
local function localDay(t)
  local d = date("*t", t)
  return civilDay(d.year, d.month, d.day)
end
B.LocalDay = localDay

---The date of a day number: year, month, day
function B.DayDate(day)
  local z = day + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  local y = yoe + era * 400
  if m <= 2 then y = y + 1 end
  return y, m, d
end

---The day a week starts on, for the week holding `t` (weeksBack = 1: the week before)
function B:WeekStart(t, weeksBack)
  t = t or time()
  local back = (date("*t", t).wday - B.WEEK_START) % 7
  return localDay(t) - back - 7 * (weeksBack or 0)
end

-- ---------------------------------------------------------------------------
-- Income: gold changes, filed by what was going on
-- ---------------------------------------------------------------------------
local open = {}   -- windows open now: vendor, mail, ah, trade, trainer, taxi, quest, loot
local until_ = {} -- a source that holds for a moment after its event: [source] = time
local lastGold

local function mark(source, seconds) until_[source] = GetTime() + (seconds or 2) end
local function marked(source) return (until_[source] or 0) >= GetTime() end

-- What a change in gold is from. The moment-long marks come first (a repair happens with
-- the vendor window open; AH mail arrives with the mailbox open), then the open windows.
function B:Source(delta)
  if marked("flight") then return "flight" end
  if marked("repair") and delta < 0 then return "repair" end
  if marked("ahmail") then return "ah" end
  if marked("trade") or open.trade then return "trade" end
  if open.mail or marked("mail") then return "mail" end
  if open.ah then return "ah" end
  if open.trainer then return "training" end
  if marked("quest") or open.quest then return "quest" end
  if open.vendor then return "vendor" end
  if marked("loot") or open.loot then return "loot" end
  -- a moment after the window shut (the gold often lands just after): what would
  -- otherwise be "other"
  if marked("ah") then return "ah" end
  if marked("training") then return "training" end
  if marked("vendor") then return "vendor" end
  return "other"
end

function B:Add(source, delta, t)
  if delta == 0 then return end
  t = t or time()
  local d = self:Data()
  local day = localDay(t)
  local f = d.flow[day]
  if not f then
    f = {}
    d.flow[day] = f
    -- a new day: drop what's older than we keep
    for k in pairs(d.flow) do if day - k > B.KEEP_DAYS then d.flow[k] = nil end end
  end
  local e = f[source]
  if not e then e = { 0, 0 }; f[source] = e end
  if delta > 0 then e[1] = e[1] + delta else e[2] = e[2] - delta end
  FI:Fire("FI_BOOKS_CHANGED", "flow") -- (gold in or out: no trade with anyone changed)
end

---Totals from day `from` to day `to` (both counted): { [source] = { in, out } }, in, out
function B:Totals(from, to, who)
  local d = self:Data(who)
  local by, tin, tout = {}, 0, 0
  for day, f in pairs(d.flow) do
    if day >= from and day <= to then
      for source, e in pairs(f) do
        local s = by[source]
        if not s then s = { 0, 0 }; by[source] = s end
        s[1], s[2] = s[1] + e[1], s[2] + e[2]
        tin, tout = tin + e[1], tout + e[2]
      end
    end
  end
  return by, tin, tout
end

local function onMoney()
  if not GetMoney or not FI.db then return end
  local now = GetMoney()
  if lastGold and now ~= lastGold then
    local delta = now - lastGold
    B:Add(B:Source(delta), delta)
  end
  lastGold = now
end

FI:On("PLAYER_LOGIN", function() if GetMoney then lastGold = GetMoney() end end)
FI:On("PLAYER_MONEY", onMoney)

local OPENS = {
  MERCHANT_SHOW = "vendor", MAIL_SHOW = "mail", AUCTION_HOUSE_SHOW = "ah", TRADE_SHOW = "trade",
  TRAINER_SHOW = "trainer", QUEST_COMPLETE = "quest", LOOT_OPENED = "loot",
}
local CLOSES = {
  MERCHANT_CLOSED = "vendor", MAIL_CLOSED = "mail", AUCTION_HOUSE_CLOSED = "ah", TRADE_CLOSED = "trade",
  TRAINER_CLOSED = "trainer", QUEST_FINISHED = "quest", LOOT_CLOSED = "loot",
}
for event, what in pairs(OPENS) do FI:On(event, function() open[what] = true end) end
for event, what in pairs(CLOSES) do
  -- (the gold often lands a moment after the window shuts)
  FI:On(event, function() open[what] = nil; mark(what == "trainer" and "training" or what, 1.5) end)
end
FI:On("QUEST_TURNED_IN", function() mark("quest", 2) end)
FI:On("CHAT_MSG_MONEY", function() mark("loot", 1) end)
if hooksecurefunc then
  if _G.TakeTaxiNode then hooksecurefunc("TakeTaxiNode", function() mark("flight", 3) end) end
  if _G.RepairAllItems then hooksecurefunc("RepairAllItems", function() mark("repair", 2) end) end
  -- gold taken from a letter: an Auction House invoice (a sale, a refund) or plain mail
  local function fromLetter(index)
    local invoice = GetInboxInvoiceInfo and GetInboxInvoiceInfo(index)
    if invoice then mark("ahmail", 2) else until_.ahmail = nil end
  end
  if _G.TakeInboxMoney then hooksecurefunc("TakeInboxMoney", fromLetter) end
  if _G.AutoLootMailItem then hooksecurefunc("AutoLootMailItem", fromLetter) end
end

-- ---------------------------------------------------------------------------
-- Players to be careful with
-- ---------------------------------------------------------------------------
local function key(name) return (name or ""):lower():gsub("^%s+", ""):gsub("%s+$", "") end

function B:Watchlist()
  local m = home()
  m.bookWatch = m.bookWatch or {}
  return m.bookWatch
end

---The watchlist entry for a player: by whole name, or by first name when they gave none
function B:Watched(name)
  local k = key(name)
  if k == "" then return nil end
  local list = self:Watchlist()
  if list[k] then return list[k] end
  local first = k:match("^(%S+)")
  for wk, e in pairs(list) do
    if wk == first or wk:match("^(%S+)") == k then return e end
  end
end

function B:WatchPlayer(name, note)
  local k = key(name)
  if k == "" then return false end
  local list = self:Watchlist()
  local e = list[k]
  if e then
    if note and note ~= "" then e.note = note end
  else
    list[k] = { name = (name:gsub("^%s+", ""):gsub("%s+$", "")), note = (note and note ~= "") and note or nil, t = time() }
  end
  FI:Fire("FI_BOOKS_CHANGED")
  return true
end

function B:UnwatchPlayer(name)
  local list = self:Watchlist()
  local e = self:Watched(name)
  if not e then return false end
  list[key(e.name)] = nil
  FI:Fire("FI_BOOKS_CHANGED")
  return true
end

-- ---------------------------------------------------------------------------
-- Trades with players
-- ---------------------------------------------------------------------------
local TRADE_SLOTS = 6 -- (the 7th slot is "will not be traded")
local trade

local function tradeItems(info, link)
  local out = {}
  for i = 1, TRADE_SLOTS do
    local name, _, qty = info(i)
    if name then
      local id = FI:ItemIDFromLink(link(i))
      if id then out[#out + 1] = id; out[#out + 1] = (qty and qty > 0) and qty or 1 end
    end
  end
  return out
end

local function readTrade()
  if not trade then return end
  trade.give = GetPlayerTradeMoney and tonumber(GetPlayerTradeMoney()) or 0
  trade.take = GetTargetTradeMoney and tonumber(GetTargetTradeMoney()) or 0
  if GetTradePlayerItemInfo and GetTradePlayerItemLink then
    trade.gave = tradeItems(GetTradePlayerItemInfo, GetTradePlayerItemLink)
  end
  if GetTradeTargetItemInfo and GetTradeTargetItemLink then
    trade.got = tradeItems(GetTradeTargetItemInfo, GetTradeTargetItemLink)
  end
end

-- What a list of items is worth on the AH (their usual price); unpriced: how many
-- kinds had no price to go on
-- prices: each kind's price each, in the same order (0: none), kept with the trade
local function worth(items)
  local total, unpriced, prices = 0, 0, {}
  for i = 1, #items, 2 do
    local p = FI:ValuePrice(items[i], home())
    if p then total = total + p * items[i + 1] else unpriced = unpriced + 1 end
    prices[#prices + 1] = p and math.floor(p + 0.5) or 0
  end
  return total, unpriced, prices
end

---Rate a trade: "fair", "check" or "lopsided", and why. gaveV and gotV are everything
---each way (gold plus items at their AH worth).
function B:Rate(gaveV, gotV, unpriced, watched)
  local R = B.RATE
  local diff = gaveV - gotV
  if watched then
    return "lopsided", ("%s is on your watchlist%s."):format(watched.name, watched.note and (": " .. watched.note) or "")
  end
  if diff >= R.LOPSIDED_MIN and diff >= gaveV * R.LOPSIDED then
    return "lopsided", ("You gave %s more than you got back (%d%% of what you gave)."):format(FI.Coins(diff), math.floor(diff / gaveV * 100 + 0.5))
  end
  if unpriced > 0 then
    return "check", ("%d item%s had no AH price, so the two sides can't be compared."):format(unpriced, unpriced == 1 and "" or "s")
  end
  if diff >= R.CHECK_MIN and diff >= gaveV * R.CHECK then
    return "check", ("You gave %s more than you got back (%d%% of what you gave)."):format(FI.Coins(diff), math.floor(diff / gaveV * 100 + 0.5))
  end
  if diff < 0 then return "fair", ("You came out %s ahead."):format(FI.Coins(-diff)) end
  return "fair", "Both sides are worth about the same."
end

function B:RecordTrade(t)
  local gaveItems, gaveUn, gaveP = worth(t.gave or {})
  local gotItems, gotUn, gotP = worth(t.got or {})
  local gaveV, gotV = (t.give or 0) + gaveItems, (t.take or 0) + gotItems
  if gaveV == 0 and gotV == 0 and gaveUn + gotUn == 0 then return end -- nothing changed hands
  local rate, why = self:Rate(gaveV, gotV, gaveUn + gotUn, self:Watched(t.who))
  local d = self:Data()
  local list = d.trades
  list[#list + 1] = {
    t = time(), who = t.who, give = t.give or 0, take = t.take or 0, gave = t.gave or {}, got = t.got or {},
    gaveV = gaveV, gotV = gotV, unpriced = gaveUn + gotUn, rate = rate, why = why,
    -- (each item's price then, for the tooltip: today's would not be what was rated)
    gaveP = gaveP, gotP = gotP,
  }
  while #list > B.KEEP_TRADES do table.remove(list, 1) end
  FI:Fire("FI_BOOKS_CHANGED")
  if rate ~= "fair" then
    FI:Print("Trade with %s noted as |cff%s%s|r: %s", t.who, rate == "lopsided" and "ff7366" or "e8b84a", B.RATE_NAMES[rate], why)
  end
end
B.RATE_NAMES = { fair = "Fair", check = "Check", lopsided = "Lopsided" }

---A unit's name with its surname, as trades are filed
function B.UnitFullName(unit)
  local name, surname
  if UnitNameUnmodified then name, surname = UnitNameUnmodified(unit) end
  name = name or (UnitName and UnitName(unit))
  if type(name) ~= "string" or name == "" then return nil end
  if type(surname) == "string" and surname ~= "" then name = name .. " " .. surname end
  return name
end

FI:On("TRADE_SHOW", function()
  local name = B.UnitFullName("NPC") or "?"
  trade = { who = name, give = 0, take = 0, gave = {}, got = {} }
  local w = B:Watched(name)
  if w then
    local msg = ("%s is on your watchlist%s"):format(w.name, w.note and (": " .. w.note) or ".")
    FI:Print("|cffff7366Careful:|r %s", msg)
    if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage("AuctionX: " .. msg, 1, 0.45, 0.4) end
    if FI.settings and FI.settings.sound and PlaySound then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master") end
  end
end)
for _, event in ipairs({ "TRADE_MONEY_CHANGED", "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED", "TRADE_ACCEPT_UPDATE" }) do
  FI:On(event, readTrade)
end
FI:On("UI_INFO_MESSAGE", function(_, kind, msg)
  if not trade then return end
  local done = (msg ~= nil and msg == _G.ERR_TRADE_COMPLETE)
    or (kind ~= nil and _G.LE_GAME_ERR_TRADE_COMPLETE ~= nil and kind == _G.LE_GAME_ERR_TRADE_COMPLETE)
  if not done then return end
  local t = trade
  trade = nil
  mark("trade", 2)
  B:RecordTrade(t)
  -- (AuctionX Looter counts it: { who, give, take, gave = { id, qty, ... }, got = ... })
  FI:Fire("FI_TRADE_COMPLETE", t)
end)
-- (a cancelled trade never sends the complete message: the next window starts over)

-- ---------------------------------------------------------------------------
-- The week's report
-- ---------------------------------------------------------------------------
---One week, for the Week view and the login report. weeksBack: 0 this week, 1 last week
---@return table  { from, to, tin, tout, net, by (sources, biggest first), trades, flagged }
function B:Week(weeksBack, who)
  local from = self:WeekStart(time(), weeksBack or 0)
  local to = from + 6
  local by, tin, tout = self:Totals(from, to, who)
  local list = {}
  for _, s in ipairs(B.SOURCES) do
    local e = by[s[1]]
    if e and (e[1] > 0 or e[2] > 0) then list[#list + 1] = { key = s[1], name = s[2], tin = e[1], tout = e[2], net = e[1] - e[2] } end
  end
  table.sort(list, function(a, b) return math.max(a.tin, a.tout) > math.max(b.tin, b.tout) end)
  local trades, flagged = 0, 0
  for _, t in ipairs(self:Data(who).trades) do
    local day = localDay(t.t)
    if day >= from and day <= to then
      trades = trades + 1
      if t.rate ~= "fair" then flagged = flagged + 1 end
    end
  end
  return { from = from, to = to, tin = tin, tout = tout, net = tin - tout, by = list, trades = trades, flagged = flagged }
end

---Print a week's report in chat
function B:PrintWeek(weeksBack)
  local w = self:Week(weeksBack)
  local label = weeksBack == 1 and "Last week" or "This week"
  if w.tin == 0 and w.tout == 0 and w.trades == 0 then
    FI:Print("%s: nothing in your books yet.", label)
    return
  end
  FI:Print("%s: %s in, %s out, |cff%s%s%s|r net.", label, FI.Coins(w.tin), FI.Coins(w.tout),
    w.net >= 0 and "66c761" or "ff7366", w.net >= 0 and "+" or "-", FI.Coins(math.abs(w.net)))
  local earn, spend
  for _, s in ipairs(w.by) do
    if s.tin > 0 and (not earn or s.tin > earn.tin) then earn = s end
    if s.tout > 0 and (not spend or s.tout > spend.tout) then spend = s end
  end
  if earn then FI:Print("Most earned from %s (%s).%s", earn.name, FI.Coins(earn.tin), spend and (" Most spent on %s (%s)."):format(spend.name, FI.Coins(spend.tout)) or "") end
  if w.trades > 0 then
    FI:Print("%d trade%s with players%s.", w.trades, w.trades == 1 and "" or "s", w.flagged > 0 and (", %d to look at"):format(w.flagged) or "")
  end
end

-- The first login of a week: last week's report (once per character and week)
FI:On("PLAYER_LOGIN", function()
  if not C_Timer or not C_Timer.After then return end
  C_Timer.After(12, function()
    if not FI.db or FI.settings.weekReport == false then return end
    local d = B:Data()
    local week = B:WeekStart()
    if d.weekSeen == week then return end
    local first = d.weekSeen == nil
    d.weekSeen = week
    if first then return end -- nothing to report before your first week is over
    local last = B:Week(1)
    if last.tin == 0 and last.tout == 0 and last.trades == 0 then return end
    B:PrintWeek(1)
    FI:Print("Your books: |cffffd100/axt income|r. (|cffffd100/axt report off|r stops this weekly report.)")
  end)
end)

-- ---------------------------------------------------------------------------
-- One player: your dealings with them, for their tooltip and the target panel.
-- An addon can't see anyone else's gold: this is only what passed between you.
-- ---------------------------------------------------------------------------
---@return table|nil  { name, n, give, take, gaveV, gotV, net, last, check, lopsided, watched }, nil when there's nothing to say
-- Every trade, summed per player, made once and kept until the trades change: hovering
-- players (in a crowd, a tooltip a moment) used to walk every trade of every character
-- each time. byKey: whole names; byBare: trades filed under a first name alone (before
-- surnames were read); byFirst: everything by first name.
local index
FI:On("FI_BOOKS_CHANGED", function(_, what) if what ~= "flow" then index = nil end end)
local function add(map, k, t)
  local a = map[k]
  if not a then a = { n = 0, give = 0, take = 0, gaveV = 0, gotV = 0, check = 0, lopsided = 0 }; map[k] = a end
  a.n = a.n + 1
  a.give, a.take = a.give + (t.give or 0), a.take + (t.take or 0)
  a.gaveV, a.gotV = a.gaveV + (t.gaveV or 0), a.gotV + (t.gotV or 0)
  if t.rate == "check" then a.check = a.check + 1 elseif t.rate == "lopsided" then a.lopsided = a.lopsided + 1 end
  if not a.last or (t.t or 0) > a.last then a.last = t.t end
end
local function buildIndex()
  local count = 0
  for _, d in pairs(home().books or {}) do count = count + #(d.trades or {}) end
  if index and index.count == count and index.realm == home() then return index end
  index = { count = count, realm = home(), byKey = {}, byBare = {}, byFirst = {} }
  for _, d in pairs(home().books or {}) do
    for _, t in ipairs(d.trades or {}) do
      local tk = key(t.who)
      if tk ~= "" then
        add(index.byKey, tk, t)
        add(index.byFirst, tk:match("^(%S+)"), t)
        if not tk:find(" ") then add(index.byBare, tk, t) end
      end
    end
  end
  return index
end

function B:Player(name)
  local k = key(name)
  if k == "" then return nil end
  local first = k:match("^(%S+)")
  local p = { name = name, n = 0, give = 0, take = 0, gaveV = 0, gotV = 0, check = 0, lopsided = 0, watched = self:Watched(name) }
  local ix = buildIndex()
  -- (a whole name also matches trades filed under its first name alone; a first name
  -- alone matches everyone with it)
  local parts = k:find(" ") and { ix.byKey[k], k ~= first and ix.byBare[first] or nil } or { ix.byFirst[k] }
  for _, a in pairs(parts) do
    p.n = p.n + a.n
    p.give, p.take, p.gaveV, p.gotV = p.give + a.give, p.take + a.take, p.gaveV + a.gaveV, p.gotV + a.gotV
    p.check, p.lopsided = p.check + a.check, p.lopsided + a.lopsided
    if a.last and (not p.last or a.last > p.last) then p.last = a.last end
  end
  p.net = p.gotV - p.gaveV
  if p.n == 0 and not p.watched then return nil end
  return p
end

---The lines shown for a player: { left, right, r, g, b } each
function B:PlayerLines(p)
  local out = {}
  if p.watched then
    out[#out + 1] = { "On your watchlist" .. (p.watched.note and (": " .. p.watched.note) or ""), nil, 1, 0.45, 0.4 }
  end
  if p.n == 0 then
    out[#out + 1] = { "No trades with them yet", nil, 0.6, 0.6, 0.6 }
    return out
  end
  out[#out + 1] = { ("Trades with you: %d"):format(p.n), p.last and ("last " .. FI.Ago(p.last)) or nil, 1, 1, 1 }
  if p.give > 0 or p.take > 0 then
    out[#out + 1] = { "Gold you gave / got", FI.Coins(p.give) .. " / " .. FI.Coins(p.take), 1, 1, 1 }
  end
  out[#out + 1] = { "Worth you gave / got", FI.Coins(p.gaveV) .. " / " .. FI.Coins(p.gotV), 1, 1, 1 }
  if p.net >= 0 then
    out[#out + 1] = { "You're ahead by", FI.Coins(p.net), 0.4, 0.9, 0.4 }
  else
    out[#out + 1] = { "You're behind by", FI.Coins(-p.net), 1, 0.45, 0.4 }
  end
  if p.check + p.lopsided > 0 then
    out[#out + 1] = { ("Rated Check: %d, Lopsided: %d"):format(p.check, p.lopsided), nil, 0.91, 0.72, 0.29 }
  end
  return out
end

local function playerOf(unit)
  if not (UnitExists and UnitExists(unit)) or not (UnitIsPlayer and UnitIsPlayer(unit)) then return nil end
  if UnitIsUnit and UnitIsUnit(unit, "player") then return nil end
  local name = B.UnitFullName(unit)
  return name and B:Player(name)
end

-- Hovering a player: the lines go on their tooltip
local function onUnitTooltip(tip)
  if FI.settings and FI.settings.playerStats == false then return end
  local _, unit = tip:GetUnit()
  local p = unit and playerOf(unit)
  if not p then return end
  tip:AddLine(" ")
  tip:AddLine(FI.Tr("AuctionX"), 1, 0.82, 0)
  for _, l in ipairs(B:PlayerLines(p)) do
    if l[2] then tip:AddDoubleLine(FI.Tr(l[1]), FI.Tr(l[2]), l[3], l[4], l[5], 1, 1, 1) else tip:AddLine(FI.Tr(l[1]), l[3], l[4], l[5], true) end
  end
  -- (no tip:Show() here: the game shows the tooltip after this; showing it from inside
  -- its own update made it lay itself out again, over and over on a crowd of players)
end

-- Targeting a player: a small panel under the target frame
local panel
local function placePanel()
  local pos = FI.settings and FI.settings.playerTargetPos
  panel:ClearAllPoints()
  if pos and pos.moved then
    panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", pos.x, pos.y)
    return true
  end
  if TargetFrame and TargetFrame.IsShown and TargetFrame:IsShown() then
    panel:SetPoint("TOPLEFT", TargetFrame, "BOTTOMLEFT", 10, 4)
    return true
  end
  return false
end
local function showTarget()
  if panel then panel:Hide() end
  if FI.settings and (FI.settings.playerStats == false or FI.settings.playerTargetPanel == false) then return end
  local p = playerOf("target")
  if not p then return end
  local pos = FI.settings and FI.settings.playerTargetPos
  if not (pos and pos.moved) and not (TargetFrame and TargetFrame.IsShown and TargetFrame:IsShown()) then return end
  if not panel then
    panel = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    panel:SetFrameStrata("LOW")
    panel:EnableMouse(true)
    if FI.BankValue and FI.BankValue.AltMovable then
      FI.BankValue.AltMovable(panel, "playerTargetPos")
    end
    -- (how to move it or turn it off, where the player is looking when it's in the way)
    panel:SetScript("OnEnter", function(self)
      if self.dragging then return end
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
      GameTooltip:AddLine(FI.Tr("Your dealings with this player"), 1, 0.82, 0)
      GameTooltip:AddLine(FI.Tr("Alt + drag moves this panel. /axt player target off hides it (or Settings, under Income)."), 1, 1, 1, true)
      GameTooltip:Show()
    end)
    panel:SetScript("OnLeave", GameTooltip_Hide)
    if panel.SetBackdrop then
      panel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
      panel:SetBackdropColor(0, 0, 0, 0.8)
      panel:SetBackdropBorderColor(0.3, 0.3, 0.3, 1)
    end
    panel.rows = {}
  end
  if not placePanel() then return end
  local lines = B:PlayerLines(p)
  local width = 150
  for i, l in ipairs(lines) do
    local row = panel.rows[i]
    if not row then
      row = { left = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"), right = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
      row.left:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 13)
      row.right:SetPoint("TOPRIGHT", -6, -6 - (i - 1) * 13)
      panel.rows[i] = row
    end
    row.left:SetText(FI.Tr(l[1])); row.left:SetTextColor(l[3], l[4], l[5]); row.left:Show()
    row.right:SetText(FI.Tr(l[2] or "")); row.right:Show()
    width = math.max(width, row.left:GetStringWidth() + row.right:GetStringWidth() + 24)
  end
  for i = #lines + 1, #panel.rows do panel.rows[i].left:Hide(); panel.rows[i].right:Hide() end
  panel:SetSize(math.min(width, 320), 12 + #lines * 13)
  panel:Show()
end
function B:RefreshTarget() pcall(showTarget) end
FI:On("PLAYER_TARGET_CHANGED", function() pcall(showTarget) end)
FI:On("FI_BOOKS_CHANGED", function(_, what) if what ~= "flow" then pcall(showTarget) end end)
FI:On("PLAYER_LOGIN", function()
  local function safe(tip) pcall(onUnitTooltip, tip) end
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip) if tip == GameTooltip then safe(tip) end end)
  elseif GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", safe)
  end
end)

-- /axt income | report [last|off|on] | player add <name> [note] | player remove <name> | player
function B:Command(cmd, rest)
  rest = rest or ""
  if cmd == "report" then
    local a = rest:lower()
    if a == "off" or a == "on" then
      FI.settings.weekReport = (a == "on")
      FI:Print("The weekly report at login is %s.", a)
    else
      self:PrintWeek(a == "last" and 1 or 0)
    end
  elseif cmd == "player" then
    local verb, more = rest:match("^(%S*)%s*(.-)%s*$")
    verb = (verb or ""):lower()
    if verb == "add" and more ~= "" then
      -- a note comes after a colon: /axt player add Bob Smith: never paid for the bags
      local name, note = more:match("^(.-)%s*:%s*(.*)$")
      name = name or more
      self:WatchPlayer(name, note)
      FI:Print("%s is on your watchlist: you'll be warned when a trade with them opens.", name)
    elseif (verb == "remove" or verb == "rem" or verb == "delete") and more ~= "" then
      FI:Print(self:UnwatchPlayer(more) and "%s is off your watchlist." or "%s isn't on your watchlist.", more)
    elseif verb == "stats" and (more:lower() == "off" or more:lower() == "on") then
      FI.settings.playerStats = (more:lower() == "on")
      FI:Print("Your dealings with a player on their tooltip and under the target frame: %s.", more:lower())
      self:RefreshTarget()
    elseif verb == "target" and (more:lower() == "off" or more:lower() == "on") then
      FI.settings.playerTargetPanel = (more:lower() == "on")
      FI:Print("Your dealings with a player under the target frame: %s.", more:lower())
      self:RefreshTarget()
    elseif verb == "target" and more:lower() == "reset" then
      FI.settings.playerTargetPos = nil
      FI:Print("The panel is back under the target frame.")
      self:RefreshTarget()
    else
      local n = 0
      for _, e in pairs(self:Watchlist()) do
        n = n + 1
        FI:Print("%s%s", e.name, e.note and (": " .. e.note) or "")
      end
      if n == 0 then FI:Print("Your watchlist is empty. Add a player: |cffffd100/axt player add Name: why|r") end
    end
  else
    if FI.IncomeTab then FI.IncomeTab.view = "Income" end
    FI.UI:Show("income")
  end
end
