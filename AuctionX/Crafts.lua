-- AuctionX crafting: prices every recipe of a profession from the last scans
-- (materials bought off the cheapest listings or a vendor, product sold at the
-- post price) and ranks them by profit. Read-only: it only reads scans and
-- writes the plan you then act on by hand.
local _, AX = ...

local DAY = 86400
local AH_CUT = 0.95 -- auction house keeps 5%
local SPIKE = 1.5 -- post price this far above usual = spike, priced at usual
local DEPOSIT = 0.6 -- 24 h deposit = 60% of vendor sell price per unit (2 h: 1/12 of that)
local SALE_RATE = 0.5 -- chance a listing sells, when TSM has no region sale rate
local DEAL = 0.8 -- reagent at or below 80% of usual = deal
local SLOW = 0.1 -- products selling fewer units a day than this are never a Buy signal

-- Vendor prices (copper per item) that hold everywhere. Merchant windows you
-- open add to and override these (db.vendor).
local VENDOR_SEED = {
  [2320] = 10,
  [2321] = 100,
  [4291] = 500,
  [8343] = 2000,
  [14341] = 5000, -- threads
  [2678] = 10,
  [159] = 25, -- mild spices, spring water
}

-- Skill needed to learn a recipe. From its recipe item in the game data first
-- (Forever changed many of these), then Wowhead Forever. Profession skill caps
-- at 300 on Forever, so nothing needs more. With neither, the yellow skill
-- (an upper bound) is returned with estimated = true.
local SKILL_CAP = 300
function AX.LearnSkill(spell, rec)
  local learn = rec and rec[7] or 0
  if learn <= 0 then
    local src = AX.SOURCES and AX.SOURCES[spell]
    learn = src and src[1] or 0
  end
  if learn > 0 then
    return math.min(learn, SKILL_CAP), false
  end
  local yellow = rec and rec[5] or 0
  if yellow > 0 then
    return math.min(yellow, SKILL_CAP), true
  end
  return nil
end

function AX.VendorPrice(id)
  return (AX.db.vendor and AX.db.vendor[id]) or VENDOR_SEED[id]
end

-- Merchant capture: unlimited stock, plain gold price only.
local reagentSet
local function IsReagent(id)
  if not reagentSet then
    reagentSet = {}
    for _, prof in pairs(AX.RECIPES or {}) do
      for _, r in pairs(prof.recipes) do
        for rid in r[4]:gmatch("(%d+):%d+") do
          reagentSet[tonumber(rid)] = true
        end
      end
    end
  end
  return reagentSet[id]
end

local function ReadMerchant()
  if not GetMerchantNumItems or not GetMerchantItemID then
    return
  end
  AX.db.vendor = AX.db.vendor or {}
  for i = 1, GetMerchantNumItems() do
    local id = GetMerchantItemID(i)
    local price, stack, avail, extended
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
      local info = C_MerchantFrame.GetItemInfo(i)
      if info then
        price, stack, avail, extended = info.price, info.stackCount, info.numAvailable, info.hasExtendedCost
      end
    else
      local _
      _, _, price, stack, avail, _, _, extended = GetMerchantItemInfo(i)
    end
    if id and IsReagent(id) and price and price > 0 and avail == -1 and not extended then
      AX.db.vendor[id] = price / math.max(1, stack or 1)
    end
  end
end
AX.On("MERCHANT_SHOW", function()
  pcall(ReadMerchant)
end)
AX.On("MERCHANT_UPDATE", function()
  pcall(ReadMerchant)
end)

---------------------------------------------------------------------------
-- History: usual price (median of the lowest ask per scan, last 7 days) and
-- units gone per day (between consecutive full scans up to 48h apart).
-- Built for a set of ids at a time and cached until a new scan is stored.
---------------------------------------------------------------------------
local hist = { key = nil, usual = {}, gone = {} }

local function Gone(before, after)
  local b, a = AX.Decode(before), AX.Decode(after)
  if #b == 0 or #a == 0 then -- a summary: total quantity drop
    local _, qb = AX.Stats(before)
    local _, qa = AX.Stats(after)
    return math.max(0, (qb or 0) - (qa or 0))
  end
  local left = {}
  for _, t in ipairs(a) do
    left[t[1]] = t[2]
  end
  local n = 0
  for _, t in ipairs(b) do
    n = n + math.max(0, t[2] - (left[t[1]] or 0))
  end
  return n
end

-- The game does not report other players' purchases, so sales are inferred:
-- between two detailed scans of an item, units gone from tiers priced at or
-- below something still listed were bought (buyers take the cheapest first;
-- a cheaper new listing does not hide them).
-- ponytail: a cancel of the cheapest listing reads as a sale; summaries (scans older than 3 days) are skipped.
local function MarketSales(scans, id, n)
  local prev, events = nil, {}
  for _, scan in ipairs(scans) do -- oldest first
    local tiers = AX.Decode(scan.items[id])
    if #tiers > 0 then
      if prev and scan.t - prev.t <= 2 * DAY then
        local left = {}
        for _, t in ipairs(tiers) do
          left[t[1]] = t[2]
        end
        local top = tiers[#tiers][1]
        for _, t in ipairs(prev.tiers) do
          local gone = t[2] - (left[t[1]] or 0)
          if t[1] <= top and gone > 0 then
            events[#events + 1] = { t = scan.t, from = prev.t, p = t[1], q = gone }
          end
        end
      end
      prev = { t = scan.t, tiers = tiers }
    end
  end
  local st = { n = 0, units = 0, list = {} }
  local sum = 0
  for i = #events, math.max(1, #events - n + 1), -1 do
    local e = events[i]
    st.n, st.units, sum = st.n + 1, st.units + e.q, sum + e.p * e.q
    st.low, st.high = math.min(st.low or e.p, e.p), math.max(st.high or e.p, e.p)
    st.last = st.last or e.t
    st.list[st.n] = e
  end
  if st.n == 0 then
    return nil
  end
  st.avg = sum / st.units
  return st
end

local salesCache = { key = nil }
function AX.MarketSales(id, n)
  local scans = AX.House().scans
  local key = #scans .. ":" .. (scans[#scans] and scans[#scans].t or 0)
  if salesCache.key ~= key then
    salesCache = { key = key }
  end
  local k = id .. ":" .. n
  if salesCache[k] == nil then
    salesCache[k] = MarketSales(scans, id, n) or false
  end
  return salesCache[k] or nil
end

local function BuildHistory(ids, now)
  local house = AX.House()
  local scans = house.scans
  local key = #scans .. ":" .. (scans[#scans] and scans[#scans].t or 0)
  if hist.key == key and hist.ids == ids then
    return
  end
  hist.key, hist.ids, hist.usual, hist.gone = key, ids, {}, {}
  now = now or time()
  local mins, fulls = {}, {}
  for _, scan in ipairs(scans) do
    if now - scan.t <= 7 * DAY then
      for id in pairs(ids) do
        local s = scan.items[id]
        local mn = s and tonumber(s:match("^S?(%d+)"))
        if mn then
          mins[id] = mins[id] or {}
          table.insert(mins[id], { scan.t, mn })
        end
      end
      if scan.kind == "full" then
        fulls[#fulls + 1] = scan
      end
    end
  end
  hist.mins, hist.now = mins, now
  for id in pairs(mins) do
    hist.usual[id] = AX.ScanUsual(id, 7)
  end
  -- scans are sorted oldest first (RebuildLatest / Prune)
  local span = {}
  for i = 2, #fulls do
    local a, b = fulls[i - 1], fulls[i]
    local dt = b.t - a.t
    if dt > 0 and dt <= 2 * DAY then
      for id in pairs(ids) do
        local sa, sb = a.items[id], b.items[id]
        if sa or sb then
          hist.gone[id] = (hist.gone[id] or 0) + (sa and (sb and Gone(sa, sb) or select(2, AX.Stats(sa)) or 0) or 0)
          span[id] = (span[id] or 0) + dt
        end
      end
    end
  end
  for id, n in pairs(hist.gone) do
    hist.gone[id] = n / span[id] * DAY
  end
end

---------------------------------------------------------------------------
-- TradeSkillMaster: when TSM is installed (its desktop app keeps AuctionDB
-- prices synced), its market value is the usual price, its region sold per
-- day the sales rate, and its min buyout stands in for a ladder we have not
-- searched in the last FRESH seconds. Read through the public TSM_API only.
---------------------------------------------------------------------------
local FRESH = 2 * 3600
local tsmCache, tsmAt = {}, 0
function AX.TSM(key, id)
  if not (TSM_API and TSM_API.GetCustomPriceValue) then
    return nil
  end
  if time() - tsmAt > 60 then
    wipe(tsmCache)
    tsmAt = time()
  end
  local k = key .. id
  local v = tsmCache[k]
  if v == nil then
    local ok, res = pcall(TSM_API.GetCustomPriceValue, key, "i:" .. id)
    v = ok and type(res) == "number" and res > 0 and res or false
    tsmCache[k] = v
  end
  return v or nil
end

-- Median of the lowest ask per scan over the last `days` days, from our own scans.
function AX.ScanUsual(id, days)
  local list = {}
  for _, e in ipairs(hist.mins and hist.mins[id] or {}) do
    if hist.now - e[1] <= days * DAY then
      list[#list + 1] = e[2]
    end
  end
  table.sort(list)
  return list[math.floor((#list + 1) / 2)]
end

function AX.Usual(id)
  return AX.TSM("dbmarket", id) or hist.usual[id] or AX.TSM("dbregionmarketavg", id)
end
function AX.GonePerDay(id)
  return AX.TSM("dbregionsoldperday", id) or hist.gone[id]
end

-- Current listings of an item: tiers { {unit, qty}, ... }, where they came
-- from ("scan" or "TSM") and when (scan only). The decoded tiers are kept on
-- the latest entry (a new ladder is a new entry); callers must not change them.
function AX.Current(id)
  local l = AX.latest[id]
  local tiers = l and l.tiers
  if l and not tiers then
    tiers = AX.Decode(l.s)
    if #tiers == 0 then -- an old summary: its lowest price for what was listed
      local mn, qty = AX.Stats(l.s)
      if mn then
        tiers = { { mn, qty } }
      end
    end
    l.tiers = tiers
  end
  tiers = tiers or {}
  if #tiers > 0 and time() - l.t < FRESH then
    return tiers, "scan", l.t
  end
  local mn = AX.TSM("dbminbuyout", id)
  if mn then
    return { { mn, AX.TSM("dbnumauctions", id) or math.huge } }, "TSM"
  end
  if #tiers > 0 then
    return tiers, "scan", l.t
  end
  return tiers
end

---------------------------------------------------------------------------
-- Pricing
---------------------------------------------------------------------------
-- Cost of `need` units: walk the cheapest listings, a vendor caps the price.
-- Returns total, top unit price paid on the AH (for the plan), units the AH
-- and vendor could not cover, units from the AH.
function AX.UnitCost(id, need)
  local vendor = AX.VendorPrice(id)
  local total, top, left = 0, nil, need
  for _, t in ipairs((AX.Current(id))) do
    if left <= 0 or (vendor and t[1] >= vendor) then
      break
    end
    local take = math.min(left, t[2])
    total, left, top = total + take * t[1], left - take, t[1]
  end
  local ah = need - left
  if left > 0 and vendor then
    total, left = total + left * vendor, 0
  end
  return total, top, left, ah
end

-- rec = { name, out, count, "id:qty,..." }. Returns a table or nil when the
-- product has no price at all.
function AX.PriceRecipe(rec, crafts)
  crafts = crafts or 1
  local out, count = rec[2], rec[3]
  local r = { name = rec[1], out = out, units = count * crafts, cost = 0, usualCost = 0, mats = {} }
  for id, qty in rec[4]:gmatch("(%d+):(%d+)") do
    id, qty = tonumber(id), tonumber(qty) * crafts
    local total, top, missing, ah = AX.UnitCost(id, qty)
    r.cost = r.cost + total
    r.usualCost = r.usualCost + qty * (AX.VendorPrice(id) or AX.Usual(id) or (qty > 0 and total / qty) or 0)
    if missing > 0 then
      r.missing = true
    end
    local _, src, t = AX.Current(id)
    r.mats[#r.mats + 1] =
      { id = id, qty = qty, cost = total, top = top, missing = missing, ah = ah, vendor = AX.VendorPrice(id), src = src, seen = t }
  end
  local tiers, src, t = AX.Current(out)
  local usual = AX.Usual(out)
  local post
  if src == "scan" then
    post = AX.PostPrice(AX.latest[out].s)
  elseif src == "TSM" then
    post = math.max(1, tiers[1][1] - 1)
  end
  local unit = post or usual
  if not unit then
    return nil
  end
  if post and usual and post > usual * SPIKE then
    r.spike, unit = true, usual
  end
  r.post, r.unit, r.src = post, unit, src
  r.yellow, r.grey = rec[5], rec[6]
  local listed = 0
  for _, tier in ipairs(tiers) do
    listed = listed + tier[2]
  end
  r.listed = listed < math.huge and listed or nil
  r.seen = t
  r.sale = unit * r.units * AH_CUT
  -- the deposit comes back when the auction sells, so it costs deposit x the
  -- chance it doesn't (TSM region sale rate)
  local sell = AX.SellPrice(out)
  r.deposit = sell and sell * DEPOSIT * r.units or 0
  r.depositCost = r.deposit * (1 - (AX.TSM("dbregionsalerate", out) or SALE_RATE))
  r.profit = r.sale - r.cost - r.depositCost
  r.pct = r.cost > 0 and r.profit / r.cost or nil
  r.sold = AX.GonePerDay(out)
  return r
end

-- Recipe spell ids and names this character (mine) and any alt knows.
local function KnownSets()
  local mine, alts = {}, {}
  local me = AX.CharKey()
  for key, c in pairs(AX.db.chars) do
    local into = key == me and mine or alts
    for _, prof in pairs(c.recipes or {}) do
      for k, r in pairs(prof) do
        into[k] = true
        if r.name then
          into[r.name] = true
        end
      end
    end
  end
  return mine, alts
end
AX.KnownSets = KnownSets

function AX.ProfessionItems(skill)
  local ids = {}
  for _, rec in pairs(AX.RECIPES[skill].recipes) do
    ids[rec[2]] = true
    for id in rec[4]:gmatch("(%d+):%d+") do
      ids[tonumber(id)] = true
    end
  end
  return ids
end

local idCache = {}
-- Buy: materials at or under their usual cost and a real profit. Wait: no
-- profit, a spiked sale price, materials 20%+ over usual or not enough listed.
function AX.Signal(r)
  if r.missing or r.profit <= 0 or r.spike or (r.usualCost > 0 and r.cost > r.usualCost * 1.2) then
    return "Wait"
  end
  if r.sold and r.sold < SLOW then
    return "Fair" -- profitable on paper, but it hardly sells
  end
  if r.usualCost <= 0 or r.cost <= r.usualCost * 1.05 then
    return "Buy"
  end
  return "Fair"
end

-- Ranked rows for a profession. crafts: a number, or { [spell] = qty } (default 1).
function AX.RankProfession(skill, crafts, knownOnly)
  idCache[skill] = idCache[skill] or AX.ProfessionItems(skill)
  BuildHistory(idCache[skill])
  local mine, alts = KnownSets()
  local rows = {}
  for spell, rec in pairs(AX.RECIPES[skill].recipes) do
    local known = (mine[spell] or mine[rec[1]]) and "me" or ((alts[spell] or alts[rec[1]]) and "alt") or nil
    if known or not knownOnly then
      local n = type(crafts) == "table" and (crafts[spell] or 1) or crafts or 1
      local r = AX.PriceRecipe(rec, n)
      if r then
        r.spell, r.known, r.crafts = spell, known, n
        r.learn, r.learnEst = AX.LearnSkill(spell, rec)
        r.signal = AX.Signal(r)
        local ms = AX.MarketSales(rec[2], 1)
        r.lastSold = ms and ms.last
        rows[#rows + 1] = r
      end
    end
  end
  table.sort(rows, function(a, b)
    if (a.missing or false) ~= (b.missing or false) then
      return not a.missing
    end
    return a.profit > b.profit
  end)
  return rows
end

-- Reagents of the profession now listed at or below DEAL x their usual price
-- over the last `days` days (our own scans; TSM market value if we have none).
function AX.Deals(skill, days)
  days = days or 7
  idCache[skill] = idCache[skill] or AX.ProfessionItems(skill)
  BuildHistory(idCache[skill])
  local out = {}
  for id in pairs(idCache[skill]) do
    -- only reagents of this profession (its own products are in idCache too)
    local used = 0
    for _, rec in pairs(AX.RECIPES[skill].recipes) do
      if rec[4]:find("%f[%d]" .. id .. ":") then
        used = used + 1
      end
    end
    local tiers, src, t = AX.Current(id)
    local usual = AX.ScanUsual(id, days) or AX.TSM("dbmarket", id)
    -- your own units are not a deal: skip them (tier[3] = own units in that tier)
    local mn
    for _, tier in ipairs(tiers) do
      if tier[2] - (tier[3] or 0) > 0 then
        mn = tier[1]
        break
      end
    end
    if used > 0 and mn and usual and mn <= usual * DEAL and not AX.VendorPrice(id) then
      local n, cost, qty = 0, 0, 0
      for _, tier in ipairs(tiers) do
        local others = tier[2] - (tier[3] or 0)
        qty = qty + others
        if tier[1] <= usual * DEAL then
          n, cost = n + others, cost + tier[1] * others
        end
      end
      if qty == math.huge then
        n, cost, qty = nil, nil, nil
      end -- TSM gives a price, not a ladder
      out[#out + 1] = {
        id = id,
        now = mn,
        usual = usual,
        off = 1 - mn / usual,
        n = n,
        cost = cost,
        listed = qty,
        seen = t,
        src = src,
        used = used,
      }
    end
  end
  table.sort(out, function(a, b)
    return a.off > b.off
  end)
  return out
end

---------------------------------------------------------------------------
-- Plan: stock up for a recipe. Appends to the current plan (same item and
-- action is replaced). Vendor mats go to chat.
---------------------------------------------------------------------------
local function PlanText(list)
  local parts = { "AX1" }
  for _, e in ipairs(list) do
    if e.a == "W" then
      parts[#parts + 1] = "W:" .. e.id
    else
      parts[#parts + 1] = ("%s:%d:%.0f:%d"):format(e.a, e.id, e.p or 0, e.q or 0)
    end
  end
  return table.concat(parts, ";")
end

-- rows: priced recipes (each with its own crafts count).
function AX.StockUp(rows, buyOnly)
  local list = {}
  for _, e in ipairs(AX.db.plan and AX.db.plan.list or {}) do
    list[#list + 1] = e
  end
  local function put(a, id, p, q)
    for _, e in ipairs(list) do
      if e.a == a and e.id == id then
        e.p, e.q = p, (a == "B" and (e.q or 0) + q or q)
        return
      end
    end
    list[#list + 1] = { a = a, id = id, p = p, q = q }
  end
  local vendor, names = {}, {}
  for _, r in ipairs(rows) do
    for _, m in ipairs(r.mats) do
      if m.ah > 0 then
        put("B", m.id, m.top, m.ah)
        if AX.CartAdd then
          AX.CartAdd(m.id, m.ah)
        end
      end
      if m.vendor and m.ah < m.qty then
        vendor[#vendor + 1] = ("%dx %s"):format(m.qty - m.ah, AX.ItemName(m.id))
      end
    end
    if not buyOnly then
      put("S", r.out, math.floor(r.unit), r.units)
    end
    names[#names + 1] = r.name
  end
  local ok, res = AX.SetPlan(PlanText(list))
  if not ok then
    return AX.Print("|cffff6666" .. res .. "|r")
  end
  AX.Print(("stock-up for %s added to the plan (%d entries) and its AH materials to the Cart."):format(table.concat(names, ", "), res))
  if #vendor > 0 then
    AX.Print("from a vendor: " .. table.concat(vendor, ", "))
  end
  if AX.Refresh then
    AX.Refresh()
  end
end

---------------------------------------------------------------------------
-- Window: crafts ranked by profit, expandable to their materials. Flat dark style with
-- row lines; every column header sorts (descending, ascending, off).
---------------------------------------------------------------------------
local win
local LIST_ROWS, DEAL_ROWS, ROW_H, DEAL_H, PAD = 14, 5, 22, 20, 16
local W = 942
local state = {
  skill = nil,
  offset = 0,
  tab = "crafts",
  trackedOnly = false,
  knownOnly = false,
  profitOnly = false,
  search = "",
  expanded = {},
  expandAll = false,
  dirty = true,
  sort = {},
  dsort = {},
  dealDays = 7,
}
local ranked, flat, deals = {}, {}, {}
-- title, width, justify, sort key
local COLS = {
  { "", 58 },
  { "Craft", 170, "LEFT", "name" },
  { "Qty", 76, "CENTER", "crafts" },
  { "Cost", 82, nil, "cost" },
  { "Sells for", 82, nil, "sale" },
  { "Profit", 94, nil, "profit" },
  { "Profit %", 58, nil, "pct" },
  { "Sold/d", 52, nil, "sold" },
  { "Last sold", 64, nil, "lastSold" },
  { "Learn", 40, nil, "learn" },
  { "Signal", 52, "CENTER", "signal" },
  { "", 20 },
  { "", 20 },
  { "", 20 },
  { "", 20 },
}
local DCOLS = {
  { "Item", 230, "LEFT", "name" },
  { "Price now", 90, nil, "now" },
  { "Usual", 90, nil, "usual" },
  { "Discount", 70, nil, "off" },
  { "Save/unit", 86, nil, "save" },
  { "Units", 60, nil, "n" },
  { "Total cost", 96, nil, "cost" },
  { "Used by", 56, nil, "used" },
  { "Avail", 42, nil, "listed" },
}
local SIGNAL_COLOR = { Buy = "|cff66ff66", Fair = "|cffffd100", Wait = "|cffff6666" }
local SIGNAL_RANK = { Buy = 3, Fair = 2, Wait = 1 }

-- palette: these tables are filled in place by AX.ApplyTheme (Theme.lua), so every
-- reference keeps working when the theme changes. Values here are the default theme.
local BG = { 0.06, 0.06, 0.07, 0.97 }
local BAR = { 0.11, 0.11, 0.13, 1 }
local LINE = { 1, 1, 1, 0.07 }
local EDGE = { 0.28, 0.28, 0.32, 1 }
local ACCENT = { 1, 0.78, 0.2, 1 }
local TABBG = { 0.16, 0.16, 0.19, 1 } -- inactive tab fill
local HEAD = { 1, 0.82, 0, 1 } -- title, column header and box label text
local ACCENT_FILL = { 1, 0.78, 0.2, 0.3 } -- active tab fill
local ACCENT_BAR = { 1, 0.78, 0.2, 0.55 } -- gold bars (Gold tab)
local ACCENT_HL = { 1, 0.8, 0.3, 0.12 } -- tab hover
local ACCENT_ROW = { 1, 0.8, 0.3, 0.08 } -- row hover
local PALETTE = {
  bg = BG,
  bar = BAR,
  line = LINE,
  edge = EDGE,
  accent = ACCENT,
  tab = TABBG,
  head = HEAD,
  accentFill = ACCENT_FILL,
  accentBar = ACCENT_BAR,
  accentHL = ACCENT_HL,
  accentRow = ACCENT_ROW,
}
local IS_PALETTE = {}
for _, c in pairs(PALETTE) do
  IS_PALETTE[c] = true
end
-- textures, backdrops and font strings drawn with a palette color: object -> {kind, color, color2}
local painted = setmetatable({}, { __mode = "k" })
local FLAT = "Interface\\Buttons\\WHITE8X8"
local TIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"

-- Does the client have this Blizzard template / interface art? The window uses the game's
-- own frame, buttons and panels where it can, and the flat look where it can't.
local function HasTemplate(name)
  if C_XMLUtil and C_XMLUtil.GetTemplateInfo then
    return C_XMLUtil.GetTemplateInfo(name) ~= nil
  end
  return DoesTemplateExist and DoesTemplateExist(name) and true or false
end
local function HasAtlas(name)
  return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil or false
end
local NATIVE = HasTemplate("UIPanelButtonTemplate") and HasTemplate("PortraitFrameTemplate") and HasTemplate("InsetFrameTemplate")

local function Prefs()
  local p = AX.db.settings.crafts or { qty = {}, tracked = {}, hidden = {} }
  p.fav = p.fav or {}
  AX.db.settings.crafts = p
  return p
end

local function Skills()
  local list = {}
  for skill in pairs(AX.RECIPES) do
    list[#list + 1] = skill
  end
  table.sort(list, function(a, b)
    return AX.RECIPES[a].name < AX.RECIPES[b].name
  end)
  return list
end

-- The character's profession with the most recipes, else the first.
local function DefaultSkill()
  local mine = AX.Char().skills or {}
  local best, most = nil, -1
  for skill, p in pairs(AX.RECIPES) do
    local n = 0
    for _ in pairs(p.recipes) do
      n = n + 1
    end
    if mine[p.name] and n > most then
      best, most = skill, n
    end
  end
  return best or Skills()[1]
end

local function Money(c)
  return c and AX.Money(c) or "?"
end
local function Color(v, text)
  return (v >= 0 and "|cff66ff66" or "|cffff6666") .. text .. "|r"
end
local function Icon(id)
  return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id))
    or (GetItemIcon and GetItemIcon(id))
    or "Interface\\Icons\\INV_Misc_QuestionMark"
end

---------------------------------------------------------------------------
-- Sorting: a click cycles descending -> ascending -> off (default order).
-- Text columns start A-Z.
---------------------------------------------------------------------------
local TEXT_KEYS = { name = true }
local function CycleSort(s, key)
  if s.key ~= key then
    s.key, s.desc = key, not TEXT_KEYS[key]
  elseif s.desc == not TEXT_KEYS[key] then
    s.desc = not s.desc
  else
    s.key, s.desc = nil, nil
  end
end

-- value of a row for a sort key; nil sorts last either way
local function Value(row, key)
  if key == "name" then
    return (row.name or AX.ItemName(row.id)):lower()
  end
  if key == "save" then
    return row.usual - row.now
  end
  if key == "signal" then
    return SIGNAL_RANK[row.signal]
  end
  return row[key]
end

function AX.SortRows(list, s)
  if not s.key then
    return list
  end
  local out, pos = {}, {}
  for i, r in ipairs(list) do
    out[i], pos[r] = r, i
  end
  -- ties keep their original order (table.sort is not stable), so rows don't
  -- swap places between refreshes
  table.sort(out, function(a, b)
    -- crafts missing materials have no real cost or profit: always last
    if (a.missing or false) ~= (b.missing or false) then
      return not a.missing
    end
    local va, vb = Value(a, s.key), Value(b, s.key)
    if va == nil or vb == nil then
      if va == vb then
        return pos[a] < pos[b]
      end
      return vb == nil
    end
    if va == vb then
      return pos[a] < pos[b]
    end
    if s.desc then
      return va > vb
    end
    return va < vb
  end)
  return out
end

---------------------------------------------------------------------------
-- Where a recipe comes from. The game tables don't say, so: who knows it, a
-- recipe item seen in scans (and its price), else most likely a trainer.
---------------------------------------------------------------------------
local PREFIXES = { Recipe = true, Pattern = true, Plans = true, Schematic = true, Formula = true, Manual = true, Design = true }
local recipeItems
local function RecipeItem(name)
  if not recipeItems then
    recipeItems = {}
    for id, it in pairs(AX.db.items) do
      local kind, rest = (it.n or ""):match("^(%a+): (.+)$")
      if kind and PREFIXES[kind] then
        recipeItems[rest] = id
      end
    end
  end
  return recipeItems[name]
end

local function SourceLines(r)
  local lines = {}
  lines[#lines + 1] = r.known == "me" and "|cff66ff66You know this recipe.|r"
    or r.known == "alt" and "|cffffd100An alt knows this recipe.|r"
    or "|cffff6666Not known yet.|r"
  local src = AX.SOURCES and AX.SOURCES[r.spell]
  local how = src and src[6]
  if how == "vendor" then
    local v = AX.RecipeVendor(src[10])
    local cost = AX.RecipeCostText(src[7], src[11], "an unknown price")
    lines[#lines + 1] = "Sold by " .. (v and v[1] or src[9] or "a vendor") .. " for " .. cost .. "."
    if v and v[2] then
      lines[#lines + 1] = ("|cffffd100%s %.1f, %.1f|r  (click for a map pin)"):format(v[3], v[4], v[5])
    end
  elseif how == "trainer" then
    lines[#lines + 1] = "Taught by a "
      .. AX.RECIPES[state.skill].name
      .. " trainer"
      .. (src[7] > 0 and (" for " .. Money(src[7])) or "")
      .. (src[1] > 0 and (" at skill " .. src[1]) or "")
      .. "."
  elseif how == "fishing" then
    lines[#lines + 1] = "Fished up; no vendor sells it."
  elseif how then
    lines[#lines + 1] = "Source: " .. how .. " (Wowhead)."
  end
  local item = src and src[8] or RecipeItem(r.name)
  if item then
    local l = AX.latest[item]
    lines[#lines + 1] = "Recipe item: "
      .. AX.ItemName(item)
      .. ". "
      .. (l and ("On the auction house from " .. Money(AX.Stats(l.s)) .. " (" .. AX.Ago(l.t) .. ").") or "Not in your AH scans.")
  elseif not how then
    lines[#lines + 1] = "Source unknown: not on Wowhead WoW Forever, and no recipe item in your scans."
  end
  return lines
end

---------------------------------------------------------------------------
-- Style helpers
---------------------------------------------------------------------------
local function Tex(parent, color, layer)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetColorTexture(color[1], color[2], color[3], color[4])
  if IS_PALETTE[color] then
    painted[t] = { "tex", color }
  end
  return t
end

-- Color a font string with a palette color (followed by theme changes).
local function Ink(fs, color)
  fs:SetTextColor(color[1], color[2], color[3], color[4])
  painted[fs] = { "text", color }
  return fs
end

-- 1px horizontal line across `parent` at y (from its top)
local function HLine(parent, y, color, x, w)
  local t = Tex(parent, color or LINE, "ARTWORK")
  t:SetHeight(1)
  t:SetPoint("TOPLEFT", x or PAD, y)
  t:SetWidth(w or (W - 2 * PAD))
  return t
end

-- round = the game's tooltip edge (panels and cards) where the client has its art
local function Flat(frame, bg, edge, round)
  if round and NATIVE then
    frame:SetBackdrop({ bgFile = FLAT, edgeFile = TIP_EDGE, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  else
    frame:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
  end
  frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
  frame:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4])
  if IS_PALETTE[bg] or IS_PALETTE[edge] then
    painted[frame] = { "flat", bg, edge }
  end
end

-- Redraw everything painted with a palette color (after AX.ApplyTheme filled the tables).
local function Repaint()
  for obj, p in pairs(painted) do
    local a, b = p[2], p[3]
    if p[1] == "tex" then
      obj:SetColorTexture(a[1], a[2], a[3], a[4])
    elseif p[1] == "text" then
      obj:SetTextColor(a[1], a[2], a[3], a[4])
    else
      obj:SetBackdropColor(a[1], a[2], a[3], a[4])
      obj:SetBackdropBorderColor(b[1], b[2], b[3], b[4])
    end
  end
end

-- The game's own red button where the client has it, else a flat one.
local function Button(parent, text, width, onClick, height)
  local b
  if NATIVE then
    b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b.native = true
    b:SetSize(width, height or 24)
    b:SetNormalFontObject("GameFontNormalSmall")
    b:SetHighlightFontObject("GameFontHighlightSmall")
    b:SetDisabledFontObject("GameFontDisableSmall")
  else
    b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width, height or 24)
    Flat(b, BAR, EDGE)
    local hl = Tex(b, { 1, 1, 1, 0.08 }, "HIGHLIGHT")
    hl:SetAllPoints()
    b:SetNormalFontObject("GameFontHighlightSmall")
  end
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

-- A toggle or one-of-several button on (lit, white label) or off.
local function Select(b, on)
  if b.native then
    if on then
      b:LockHighlight()
    else
      b:UnlockHighlight()
    end
    b:SetNormalFontObject(on and "GameFontHighlightSmall" or "GameFontNormalSmall")
    return
  end
  b:SetBackdropBorderColor(unpack(on and ACCENT or EDGE))
  local fs = b:GetFontString()
  if fs then
    fs:SetTextColor(on and ACCENT[1] or 1, on and ACCENT[2] or 1, on and ACCENT[3] or 1)
  end
end

local function SmallButton(parent, text, x, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(18, 18)
  b:SetPoint("LEFT", x, 0)
  b:SetNormalFontObject("GameFontNormal")
  b:SetHighlightFontObject("GameFontHighlight")
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

-- Sidebar tab: the auction house's own category button art where the client has it,
-- else a flat box. Gold label; the open tab is lit with a white label (b:SetOn).
local NAV_W, NAV_H = 132, 24
local function Tab(parent, text, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(NAV_W, NAV_H)
  local sel, hl
  if HasAtlas("auctionhouse-nav-button") then
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("auctionhouse-nav-button", false)
    bg:SetPoint("TOPLEFT", -2, 0)
    bg:SetSize(NAV_W + 4, NAV_H * 32 / 21) -- the art's shadow hangs below the button
    sel = b:CreateTexture(nil, "BORDER")
    sel:SetAtlas("auctionhouse-nav-button-select", false)
    sel:SetBlendMode("ADD")
    hl = b:CreateTexture(nil, "BORDER")
    hl:SetAtlas("auctionhouse-nav-button-highlight", false)
  else
    Tex(b, TABBG):SetAllPoints()
    sel = Tex(b, ACCENT_FILL, "BORDER")
    hl = Tex(b, ACCENT_HL, "BORDER")
  end
  sel:SetAllPoints()
  hl:SetAllPoints()
  sel:Hide()
  hl:Hide()
  -- shown by hand: the HIGHLIGHT layer would draw over the label
  b:SetScript("OnEnter", function()
    hl:Show()
  end)
  b:SetScript("OnLeave", function()
    hl:Hide()
  end)
  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("LEFT", 10, 0)
  fs:SetPoint("RIGHT", -6, 0)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  function b.SetOn(_, on)
    sel:SetShown(on)
    local c = on and { 1, 1, 1 } or HEAD
    fs:SetTextColor(c[1], c[2], c[3])
  end
  b:SetOn(false)
  b:SetScript("OnClick", onClick)
  return b
end

local function Cells(parent, cols)
  local cells, x = {}, 0
  for i, c in ipairs(cols) do
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", x + 4, 0)
    fs:SetWidth(c[2] - 8)
    fs:SetJustifyH(c[3] or "RIGHT")
    fs:SetWordWrap(false)
    cells[i] = fs
    x = x + c[2]
  end
  return cells
end

local function ColX(i)
  local x = 0
  for j = 1, i - 1 do
    x = x + COLS[j][2]
  end
  return x
end

-- Header bar whose labelled columns sort on click.
local function Header(parent, y, cols, s)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetSize(W - 2 * PAD, 22)
  bar:SetPoint("TOPLEFT", PAD, y)
  Tex(bar, BAR):SetAllPoints()
  bar.arrows = {}
  local x = 0
  for i, c in ipairs(cols) do
    if c[1] ~= "" then
      local b = CreateFrame("Button", nil, bar)
      b:SetSize(c[2], 22)
      b:SetPoint("LEFT", x, 0)
      local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      fs:SetPoint("LEFT", 4, 0)
      fs:SetPoint("RIGHT", -4, 0)
      fs:SetJustifyH(c[3] or "RIGHT")
      fs:SetText(c[1])
      Ink(fs, HEAD)
      local hl = Tex(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT")
      hl:SetAllPoints()
      local arrow = b:CreateTexture(nil, "OVERLAY")
      arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
      arrow:SetSize(9, 8)
      if (c[3] or "RIGHT") == "RIGHT" then
        arrow:SetPoint("LEFT", 4, 0)
      else
        arrow:SetPoint("RIGHT", -4, 0)
      end
      arrow.key = c[4]
      bar.arrows[#bar.arrows + 1] = arrow
      if c[4] then
        b:SetScript("OnClick", function()
          CycleSort(s, c[4])
          state.offset = 0
          AX.RefreshCrafts()
        end)
      end
    end
    x = x + c[2]
  end
  HLine(parent, y - 22, EDGE)
  return bar
end

local function DrawArrows(bar, s)
  for _, a in ipairs(bar.arrows) do
    a:SetShown(s.key ~= nil and a.key == s.key)
    if s.desc then
      a:SetTexCoord(0, 0.5625, 0, 1)
    else
      a:SetTexCoord(0, 0.5625, 1, 0)
    end
  end
end

---------------------------------------------------------------------------
-- Data for the window
---------------------------------------------------------------------------

local function Rerank()
  ranked = AX.RankProfession(state.skill, Prefs().qty, state.knownOnly)
  deals = AX.Deals(state.skill, state.dealDays)
  recipeItems = nil
  state.dirty = false
end

local function Visible()
  local p, q, out = Prefs(), state.search:lower(), {}
  for _, r in ipairs(ranked) do
    local show = not p.hidden[r.spell]
      and (not state.trackedOnly or p.tracked[r.spell])
      and (not state.profitOnly or (r.profit > 0 and not r.missing))
      and (state.tab ~= "favorites" or p.fav[r.spell])
      and (q == "" or r.name:lower():find(q, 1, true))
    if show then
      out[#out + 1] = r
    end
  end
  return AX.SortRows(out, state.sort)
end

local function Flatten(list)
  wipe(flat)
  for _, r in ipairs(list) do
    flat[#flat + 1] = { r = r }
    if state.expandAll or state.expanded[r.spell] then
      for _, m in ipairs(r.mats) do
        flat[#flat + 1] = { r = r, m = m }
      end
      flat[#flat + 1] = { r = r, stats = true }
    end
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function DrawRow(row, e)
  row.e = e
  row:SetShown(e ~= nil)
  if not e then
    return
  end
  local r, m, c, p = e.r, e.m, row.cells, Prefs()
  local child = m or e.stats
  for _, w in ipairs(row.recipeOnly) do
    w:SetShown(not child)
  end
  row.icon:ClearAllPoints()
  row.sub:SetShown(child and true or false)
  -- cart tick: the crafted item (r.units of it) or one material (its qty for these crafts)
  row.pick:ClearAllPoints()
  row.pick:SetShown(not e.stats)
  if m then
    row.pickKey, row.pickId, row.pickQty = "m:" .. r.spell .. ":" .. m.id, m.id, m.qty
    row.pick:SetPoint("LEFT", 34, 0)
  elseif not e.stats then
    row.pickKey, row.pickId, row.pickQty = "c:" .. r.spell, r.out, r.units
    row.pick:SetPoint("LEFT", 0, 0)
  end
  if not e.stats then
    row.pick:SetChecked(AX.IsPicked(row.pickKey, row.pickId, row.pickQty))
  end
  c[2]:SetWidth((e.stats and 760 or COLS[2][2]) - 8)
  if e.stats then
    row.icon:SetTexture(Icon(r.out))
    row.icon:SetPoint("LEFT", 56, 0)
    local st = AX.MarketSales(r.out, 10)
    c[2]:SetText(
      "          "
        .. (
          st
            and (
              "|cffcccccc"
              .. "Last %d sales seen: avg %s each, low %s, high %s, %d units, latest %s|r  |cff777777hover for times, click to search the AH|r"
            ):format(st.n, Money(st.avg), Money(st.low), Money(st.high), st.units, AX.Ago(st.last))
          or "|cff777777No sales seen yet: needs two scans of this item with some bought in between.|r"
        )
    )
    for i = 3, 11 do
      c[i]:SetText("")
    end
  elseif not m then
    row.arrow:SetText((state.expandAll or state.expanded[r.spell]) and "-" or "+")
    row.icon:SetTexture(Icon(r.out))
    row.icon:SetPoint("LEFT", 38, 0)
    local mark = r.known == "me" and "" or r.known == "alt" and " |cffffd100(alt)|r" or " |cff777777(unknown)|r"
    c[2]:SetText(r.name .. (r.units > r.crafts and (" |cff999999x" .. r.units / r.crafts .. "|r") or "") .. mark)
    c[3]:SetText(tostring(r.crafts))
    c[5]:SetText(Money(r.sale) .. (r.spike and " |cffff9933!|r" or ""))
    if r.missing then -- not enough materials priced: no honest cost or profit
      c[4]:SetText("|cffff6666no price|r")
      c[6]:SetText("|cff777777?|r")
      c[7]:SetText("|cff777777?|r")
    else
      c[4]:SetText(Money(r.cost))
      c[6]:SetText(Color(r.profit, (r.profit < 0 and "-" or "+") .. Money(math.abs(r.profit))))
      c[7]:SetText(r.pct and Color(r.pct, ("%+d%%"):format(r.pct * 100)) or "")
    end
    c[8]:SetText(r.sold and (r.sold >= 10 and ("%d"):format(r.sold) or ("%.1f"):format(r.sold)) or "|cff777777?|r")
    -- Learn: skill needed to learn it ("~" = not known, at most this). Red when
    -- your skill is below it, else the recipe's colour at your skill.
    local rank = (AX.Char().skills or {})[AX.RECIPES[state.skill].name]
    rank = rank and rank.r
    local lc = not rank and "|cffffffff"
      or r.learn and rank < r.learn and "|cffff4040"
      or rank >= (r.grey or 0) and "|cff888888"
      or rank >= (r.yellow or 0) and "|cffffff00"
      or "|cffff8040"
    c[9]:SetText(r.lastSold and ("|cffcccccc" .. AX.Ago(r.lastSold) .. "|r") or "|cff777777?|r")
    c[10]:SetText(r.learn and (lc .. (r.learnEst and "~" or "") .. r.learn .. "|r") or "")
    c[11]:SetText((SIGNAL_COLOR[r.signal] or "") .. r.signal .. "|r")
    row.track:SetChecked(p.tracked[r.spell] and true or false)
    local fav = p.fav[r.spell]
    row.fav.tex:SetDesaturated(not fav)
    row.fav.tex:SetAlpha(fav and 1 or 0.3)
  else
    row.icon:SetTexture(Icon(m.id))
    row.icon:SetPoint("LEFT", 56, 0)
    local usual = AX.Usual(m.id)
    c[2]:SetText("          |cffcccccc" .. m.qty .. "x " .. AX.ItemName(m.id) .. "|r")
    c[3]:SetText("")
    c[4]:SetText("|cffcccccc" .. Money(m.cost) .. "|r")
    c[5]:SetText(
      m.missing > 0 and ("|cffff6666short " .. m.missing .. "|r")
        or (m.ah > 0 and (m.src == "TSM" and "|cff66ccffTSM|r" or "|cff999999AH|r") or "|cff999999vendor|r")
    )
    local old = m.src == "scan" and m.ah > 0 and time() - m.seen > 86400 and (" |cffff9933" .. AX.Ago(m.seen) .. "|r") or ""
    c[6]:SetText((usual and ("|cff999999usual " .. Money(usual) .. "|r") or "") .. old)
    for i = 7, 11 do
      c[i]:SetText("")
    end
  end
end

local function DrawDeal(row, d)
  row.d = d
  row:SetShown(d ~= nil)
  if not d then
    return
  end
  local c = row.cells
  row.icon:SetTexture(Icon(d.id))
  c[1]:SetText("      " .. AX.ItemName(d.id))
  c[2]:SetText(Money(d.now) .. (d.src == "TSM" and " |cff66ccffT|r" or ""))
  c[3]:SetText("|cff999999" .. Money(d.usual) .. "|r")
  c[4]:SetText(("|cff66ff66-%d%%|r"):format(d.off * 100))
  c[5]:SetText("|cff66ff66" .. Money(d.usual - d.now) .. "|r")
  c[6]:SetText(d.n and tostring(d.n) or "?")
  c[7]:SetText(d.cost and Money(d.cost) or "?")
  c[8]:SetText(tostring(d.used))
  c[9]:SetText(d.listed and tostring(d.listed) or "?")
end

local MarkProfIcons -- defined below
function AX.RefreshCrafts()
  if not win or not win:IsShown() then
    return
  end
  state.skill = state.skill or DefaultSkill()
  if state.dirty then
    Rerank()
  end
  win.gold:SetText(Money(GetMoney()))
  local picks = AX.PickCount()
  win.cartBtn:SetText(picks > 0 and ("|cffffd100Add to cart (%d)|r"):format(picks) or "Add to cart")
  win.prof:SetText(AX.RECIPES[state.skill].name)
  MarkProfIcons()
  win.trackBtn:SetText(state.trackedOnly and "All crafts" or "Track crafts")
  win.knownBtn:SetText(state.knownOnly and "All recipes" or "Known only")
  Select(win.profitBtn, state.profitOnly)
  win.expandBtn:SetText(state.expandAll and "Collapse all" or "Expand all")
  local list = Visible()
  win.tabCrafts:SetOn(state.tab == "crafts")
  win.tabFav:SetOn(state.tab == "favorites")
  local panel = win.panels[state.tab]
  win.body:SetShown(panel == nil)
  -- craft-list filters only where they act: Known only also filters Skill Up
  local listTab = panel == nil
  for _, b in ipairs({ win.expandBtn, win.trackBtn, win.profitBtn, win.sbox }) do
    b:SetShown(listTab)
  end
  win.knownBtn:SetShown(listTab or state.tab == "skillup")
  for key, f in pairs(win.panels) do
    f:SetShown(key == state.tab)
    f.tab:SetOn(key == state.tab)
  end
  if panel then
    return panel.def.refresh(panel)
  end -- the crafts list is hidden: don't draw it
  Flatten(list)
  state.offset = math.max(0, math.min(state.offset, #flat - LIST_ROWS))
  for i, row in ipairs(win.rows) do
    DrawRow(row, flat[i + state.offset])
  end
  DrawArrows(win.header, state.sort)
  win.empty:SetShown(#flat == 0)
  win.empty:SetText(
    state.tab == "favorites" and "No favorites in this profession. Click the star on a craft to add it."
      or "Nothing here. Run a Scan at the auction house, or change the filters."
  )
  local shown = math.min(#flat, state.offset + LIST_ROWS)
  local sortedDeals = AX.SortRows(deals, state.dsort)
  for i, row in ipairs(win.deals) do
    DrawDeal(row, sortedDeals[i])
  end
  DrawArrows(win.dealHeader, state.dsort)
  win.dealTitle:SetText(
    ("Deals  |cff999999%s reagents 20%%+ under their %d-day usual (%d). T = TSM price, click to search|r"):format(
      AX.RECIPES[state.skill].name,
      state.dealDays,
      #deals
    )
  )
  for _, b in ipairs(win.dayBtns) do
    Select(b, b.days == state.dealDays)
  end
  win.count:SetText(
    ("%d crafts  |cff777777rows %d-%d of %d, mouse wheel scrolls|r"):format(#list, #flat > 0 and state.offset + 1 or 0, shown, #flat)
  )
end

-- A search result came in: re-price on the next draw.
function AX.PricesChanged()
  state.dirty = true
end

local function Redraw(rerank)
  if rerank then
    state.dirty = true
  end
  AX.RefreshCrafts()
end

-- Profession shortcuts in the title bar: icon per profession, click to open it.
local PROF_SPELL = {
  [171] = 2259,
  [164] = 2018,
  [165] = 2108,
  [197] = 3908,
  [202] = 4036,
  [333] = 7411,
  [185] = 2550,
  [129] = 3273,
  [186] = 2575,
  [182] = 2366,
  [356] = 7620,
  [393] = 8613,
  [40] = 2842,
}
local PROF_ICON = {
  [171] = "Trade_Alchemy",
  [164] = "Trade_BlackSmithing",
  [165] = "Trade_LeatherWorking",
  [197] = "Trade_Tailoring",
  [202] = "Trade_Engineering",
  [333] = "Trade_Engraving",
  [185] = "INV_Misc_Food_15",
  [129] = "Spell_Holy_SealOfSacrifice",
  [186] = "Trade_Mining",
  [182] = "Spell_Nature_NatureTouchGrow",
  [356] = "Trade_Fishing",
  [393] = "INV_Misc_Pelt_Wolf_01",
  [40] = "Trade_BrewPoison",
}
function AX.ProfessionIcon(skill)
  local tex = PROF_SPELL[skill] and GetSpellTexture and GetSpellTexture(PROF_SPELL[skill])
  return tex or ("Interface\\Icons\\" .. (PROF_ICON[skill] or "INV_Misc_QuestionMark"))
end

local function ProfShortcuts(after, parent)
  win.profIcons = {}
  local prev = after
  for _, skill in ipairs(Skills()) do
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(22, 22)
    b:SetPoint("LEFT", prev, "RIGHT", prev == after and 14 or 3, 0)
    Flat(b, BAR, EDGE)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2)
    b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.icon:SetTexture(AX.ProfessionIcon(skill))
    Tex(b, { 1, 1, 1, 0.15 }, "HIGHLIGHT"):SetAllPoints()
    b.skill = skill
    b:SetScript("OnClick", function()
      state.skill, state.offset = skill, 0
      Redraw(true)
    end)
    b:SetScript("OnEnter", function(self)
      local name = AX.RECIPES[skill].name
      local sk = (AX.Char().skills or {})[name]
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetText(name)
      GameTooltip:AddLine(sk and ("Your skill: %d/%d"):format(sk.r or 0, sk.m or 0) or "Not one of your professions", 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    win.profIcons[#win.profIcons + 1] = b
    prev = b
  end
end

-- Selected profession: gold border; professions you don't have: dimmed.
function MarkProfIcons()
  local mine = AX.Char().skills or {}
  for _, b in ipairs(win.profIcons or {}) do
    local on = b.skill == state.skill
    b:SetBackdropBorderColor(unpack(on and ACCENT or EDGE))
    b.icon:SetDesaturated(not (on or mine[AX.RECIPES[b.skill].name]))
    b.icon:SetAlpha((on or mine[AX.RECIPES[b.skill].name]) and 1 or 0.45)
  end
end

local function CycleSkill(step)
  local list = Skills()
  for i, s in ipairs(list) do
    if s == state.skill then
      state.skill = list[(i - 1 + step) % #list + 1]
      break
    end
  end
  state.offset = 0
  Redraw(true)
end

local function ScanProfession()
  if not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then
    return AX.Print("open the auction house first.")
  end
  local list = {}
  for id in pairs(AX.ProfessionItems(state.skill)) do
    if not AX.VendorPrice(id) then
      list[#list + 1] = id
    end
  end
  table.sort(list, function(a, b)
    local ta, tb = AX.latest[a] and AX.latest[a].t or 0, AX.latest[b] and AX.latest[b].t or 0
    if ta ~= tb then
      return ta < tb
    end
    return a < b
  end)
  AX.StartWatchScan(list) -- paced and capped in Scan.lua; stalest first
end

local function SearchAH(id)
  local bar = AuctionHouseFrame and AuctionHouseFrame:IsShown() and AuctionHouseFrame.SearchBar
  if bar and bar.SearchBox then
    bar.SearchBox:SetText(AX.ItemName(id))
    pcall(bar.StartSearch, bar)
  end
end

local function ItemTip(owner, id)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if not pcall(GameTooltip.SetItemByID, GameTooltip, id) then
    GameTooltip:SetText(AX.ItemName(id))
  end
  GameTooltip:Show()
end

local LIST_TOP = -130
local function CreateListRow(i)
  local row = CreateFrame("Button", nil, win.body)
  row:SetSize(W - 2 * PAD, ROW_H)
  row:SetPoint("TOPLEFT", PAD, LIST_TOP - (i - 1) * ROW_H)
  if i % 2 == 0 then
    Tex(row, { 1, 1, 1, 0.025 }):SetAllPoints()
  end
  row.sub = Tex(row, { 0, 0, 0, 0.35 })
  row.sub:SetAllPoints()
  local hl = Tex(row, ACCENT_ROW, "HIGHLIGHT")
  hl:SetAllPoints()
  local line = Tex(row, LINE, "ARTWORK")
  line:SetHeight(1)
  line:SetPoint("BOTTOMLEFT")
  line:SetPoint("BOTTOMRIGHT")
  row.cells = Cells(row, COLS)
  row.arrow = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  row.arrow:SetPoint("LEFT", 24, 0)
  row.pick = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  row.pick:SetSize(20, 20)
  row.pick:SetScript("OnClick", function(self)
    AX.SetPick(row.pickKey, row.pickId, row.pickQty, self:GetChecked())
    AX.RefreshCrafts()
  end)
  row.pick:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Pick for the cart")
    GameTooltip:AddLine(
      ("%d x %s. Add to cart (bottom right) puts every ticked row in the Cart."):format(row.pickQty or 1, AX.ItemName(row.pickId)),
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  row.pick:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  -- qty stepper
  local function step(d)
    local r, p = row.e.r, Prefs()
    local n = r.crafts
    if d > 0 then
      n = n >= 5 and math.min(200, n + 5) or n + 1
    else
      n = n > 5 and n - 5 or math.max(1, n - 1)
    end
    p.qty[r.spell] = n > 1 and n or nil
    Redraw(true)
  end
  local qx = ColX(3)
  local qbox = CreateFrame("Frame", nil, row, "BackdropTemplate")
  qbox:SetSize(COLS[3][2] - 16, 18)
  qbox:SetPoint("LEFT", qx + 8, 0)
  Flat(qbox, { 0, 0, 0, 0.5 }, EDGE)
  SmallButton(qbox, "-", 1, function()
    step(-1)
  end)
  SmallButton(qbox, "+", COLS[3][2] - 35, function()
    step(1)
  end)
  row.cells[3]:ClearAllPoints()
  row.cells[3]:SetPoint("CENTER", qbox, "CENTER", 0, 0)
  row.cells[3]:SetWidth(30)
  -- favorite
  row.fav = CreateFrame("Button", nil, row)
  row.fav:SetSize(16, 16)
  row.fav:SetPoint("LEFT", ColX(12) + 2, 0)
  row.fav.tex = row.fav:CreateTexture(nil, "ARTWORK")
  row.fav.tex:SetAllPoints()
  if not pcall(row.fav.tex.SetAtlas, row.fav.tex, "PetJournal-FavoritesIcon") then
    row.fav.tex:SetTexture("Interface\\Common\\FavoritesIcon")
  end
  row.fav:SetScript("OnClick", function()
    local f = Prefs().fav
    f[row.e.r.spell] = not f[row.e.r.spell] or nil
    Redraw()
  end)
  row.fav:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(Prefs().fav[row.e.r.spell] and "Remove from Favorites" or "Add to Favorites")
    GameTooltip:Show()
  end)
  row.fav:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local src = SmallButton(row, "?", ColX(13) + 1, function()
    AX.ShowRecipeInfo(row.e.r.spell)
  end)
  src:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Where to get " .. row.e.r.name)
    for _, l in ipairs(SourceLines(row.e.r)) do
      GameTooltip:AddLine(l, 1, 1, 1, true)
    end
    GameTooltip:AddLine("Click for every vendor, trainer and the auction house.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  src:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  -- track
  row.track = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  row.track:SetSize(20, 20)
  row.track:SetPoint("LEFT", ColX(14), 0)
  row.track:SetScript("OnClick", function(self)
    Prefs().tracked[row.e.r.spell] = self:GetChecked() and true or nil
    Redraw()
  end)
  row.track:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Track")
    GameTooltip:AddLine(
      "Tracked crafts show with Track crafts, go into Stock up, and their missing materials into the Cart's Add tracked.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  row.track:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  -- hide
  local x = SmallButton(row, "x", ColX(15) + 1, function()
    Prefs().hidden[row.e.r.spell] = true
    AX.Print(row.e.r.name .. " hidden. Clear brings hidden crafts back.")
    Redraw()
  end)
  row.recipeOnly = { row.arrow, qbox, src, row.track, x, row.fav }
  row:SetScript("OnClick", function(self)
    local e = self.e
    if not e then
      return
    end
    if e.m then
      return SearchAH(e.m.id)
    end
    if e.stats then
      return SearchAH(e.r.out)
    end
    state.expanded[e.r.spell] = not state.expanded[e.r.spell] or nil
    Redraw()
  end)
  row:SetScript("OnEnter", function(self)
    local e = self.e
    if not e then
      return
    end
    local st = e.stats and AX.MarketSales(e.r.out, 10)
    if not st then
      return ItemTip(self, e.m and e.m.id or e.r.out)
    end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Last " .. st.n .. " sales of " .. AX.ItemName(e.r.out))
    for _, s in ipairs(st.list) do
      GameTooltip:AddDoubleLine(
        ("%s  |cff999999(after %s)|r"):format(date("%b %d %H:%M", s.t), date("%H:%M", s.from)),
        s.q .. " x " .. Money(s.p),
        1,
        1,
        1,
        1,
        1,
        1
      )
    end
    GameTooltip:AddLine(
      "Estimated: units gone from the cheapest listings between two of your scans, so each sold some time between the two times shown. A cancel looks the same.",
      0.6,
      0.6,
      0.6,
      true
    )
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  return row
end

---------------------------------------------------------------------------
-- Gold tab: every character's gold, account change over time, and the
-- game's gold statistics for the logged-in character.
---------------------------------------------------------------------------
local GOLD_ROWS, STAT_ROWS = 10, 8
AX.PANELS = {}
local GCOLS = { { "Character", 220, "LEFT" }, { "Level", 50 }, { "Gold", 150 }, { "", 260, "LEFT" }, { "Last seen", 120 } }

local function Box(parent, x, y, w, label)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(w, 56)
  f:SetPoint("TOPLEFT", x, y)
  Flat(f, BAR, EDGE, true)
  local l = Ink(f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"), HEAD)
  l:SetPoint("TOPLEFT", 10, -8)
  l:SetText(label)
  f.value = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  f.value:SetPoint("TOPLEFT", 10, -26)
  f.note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.note:SetPoint("TOPRIGHT", -10, -8)
  return f
end

function AX.CreateGoldPanel(parent, top)
  local p = CreateFrame("Frame", nil, parent)
  p:SetAllPoints()
  local bw = math.floor((W - 2 * PAD - 16) / 3)
  p.total = Box(p, PAD, top, bw, "Gold, all characters")
  p.day = Box(p, PAD + bw + 8, top, bw, "Change since yesterday")
  p.week = Box(p, PAD + 2 * (bw + 8), top, bw, "Change over 7 days")
  local y = top - 70
  local t = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  t:SetPoint("TOPLEFT", PAD, y)
  t:SetText("Characters")
  local hdr = CreateFrame("Frame", nil, p)
  hdr:SetSize(W - 2 * PAD, 20)
  hdr:SetPoint("TOPLEFT", PAD, y - 18)
  Tex(hdr, BAR):SetAllPoints()
  for i, fs in ipairs(Cells(hdr, GCOLS)) do
    fs:SetFontObject("GameFontNormalSmall")
    fs:SetText(GCOLS[i][1])
  end
  p.rows = {}
  for i = 1, GOLD_ROWS do
    local row = CreateFrame("Frame", nil, p)
    row:SetSize(W - 2 * PAD, 20)
    row:SetPoint("TOPLEFT", PAD, y - 38 - (i - 1) * 20)
    if i % 2 == 0 then
      Tex(row, { 1, 1, 1, 0.025 }):SetAllPoints()
    end
    local line = Tex(row, LINE, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    row.cells = Cells(row, GCOLS)
    row.bar = Tex(row, ACCENT_BAR, "ARTWORK")
    row.bar:SetHeight(8)
    row.bar:SetPoint("LEFT", 220 + 50 + 150 + 12, 0)
    p.rows[i] = row
  end
  y = y - 38 - GOLD_ROWS * 20 - 16
  p.statTitle = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  p.statTitle:SetPoint("TOPLEFT", PAD, y)
  p.stats = {}
  local colW = (W - 2 * PAD - 16) / 2
  for i = 1, STAT_ROWS * 2 do
    local col, r = math.floor((i - 1) / STAT_ROWS), (i - 1) % STAT_ROWS
    local row = CreateFrame("Frame", nil, p)
    row:SetSize(colW, 18)
    row:SetPoint("TOPLEFT", PAD + col * (colW + 16), y - 20 - r * 18)
    local line = Tex(row, LINE, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", 4, 0)
    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.value:SetPoint("RIGHT", -4, 0)
    p.stats[i] = row
  end
  p.foot = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  p.foot:SetPoint("TOPLEFT", PAD, y - 26 - STAT_ROWS * 18)
  p.foot:SetText(
    "Gold of other characters is from their last login. Statistics come from the game's statistics API where this client has them; missing ones are not shown."
  )
  p:Hide()
  return p
end

local function Change(box, now, before, day)
  box.note:SetText(day and ("vs " .. day) or "")
  if not before then
    box.value:SetText("|cff777777not enough history yet|r")
    return
  end
  local d = now - before
  box.value:SetText(Color(d, (d < 0 and "-" or "+") .. Money(math.abs(d))))
end

function AX.RefreshGold(p)
  local chars, total = {}, 0
  for key, c in pairs(AX.db.chars) do
    if c.gold then
      chars[#chars + 1] = { key = key, c = c }
      total = total + c.gold
    end
  end
  table.sort(chars, function(a, b)
    return a.c.gold > b.c.gold
  end)
  p.total.value:SetText(Money(total))
  p.total.note:SetText(#chars .. " characters")
  local log = AX.db.goldLog or {}
  -- newest logged total on or before the day `daysAgo` days back (days without a login have no entry)
  local function on(daysAgo)
    local want, best = date("%Y-%m-%d", time() - daysAgo * 86400), nil
    for day in pairs(log) do
      if day <= want and (not best or day > best) then
        best = day
      end
    end
    return best and log[best], best
  end
  local dayTotal, dayKey = on(1)
  local weekTotal, weekKey = on(7)
  if weekKey and dayKey == weekKey then
    dayTotal, dayKey = nil, nil -- the only entry is a week old: no day-on-day change to show
  end
  Change(p.day, total, dayTotal, dayKey)
  Change(p.week, total, weekTotal, weekKey)
  local top = chars[1] and chars[1].c.gold or 1
  local me = AX.CharKey()
  for i, row in ipairs(p.rows) do
    local e = chars[i]
    row:SetShown(e ~= nil)
    if e then
      local name, realm = e.key:match("^(.-)%-(.*)$")
      local color = e.c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[e.c.class]
      local hex = color and color.colorStr or "ffffffff"
      row.cells[1]:SetText(
        ("|c%s%s|r |cff777777%s|r%s"):format(hex, name or e.key, realm or "", e.key == me and " |cffffd100(you)|r" or "")
      )
      row.cells[2]:SetText(tostring(e.c.level or ""))
      row.cells[3]:SetText(Money(e.c.gold))
      row.bar:SetWidth(math.max(1, 240 * e.c.gold / math.max(1, top)))
      row.cells[5]:SetText(e.key == me and "now" or (e.c.t and AX.Ago(e.c.t) or "?"))
    end
  end
  local c = AX.Char()
  local names = {}
  for n in pairs(c.stats or {}) do
    names[#names + 1] = n
  end
  table.sort(names)
  p.statTitle:SetText(
    ("Gold statistics  |cff999999%s%s|r"):format(UnitName("player") or "", #names == 0 and ": none readable on this client" or "")
  )
  for i, row in ipairs(p.stats) do
    local n = names[i]
    row:SetShown(n ~= nil)
    if n then
      row.name:SetText(n)
      row.value:SetText(c.stats[n])
    end
  end
end

-- Sidebar groups, top to bottom, in the tab order the user picked. A tab not listed goes
-- under the last heading.
local NAV_GROUPS = {
  { "Crafting", { "crafts", "raid" } },
  { "Opportunities", { "finds", "crates", "writs" } },
  { "Planning", { "skillup", "favorites" } },
  { "Portfolio", { "auctions", "ledger", "gold", "inventory", "cart" } },
}
local TAB_ORDER = {}
for _, g in ipairs(NAV_GROUPS) do
  for _, key in ipairs(g[2]) do
    TAB_ORDER[#TAB_ORDER + 1] = key
  end
end
AX.TAB_ORDER = TAB_ORDER

-- Layout: the game's portrait frame (title strip, round portrait, close button), a header
-- row, the sidebar down the left and the body (an inset panel) beside it. Tab content
-- keeps its own coordinates on `c`, a frame laid over the body so that the toolbar row
-- (y -74) sits just inside the body's top edge.
local HEAD_H, SIDE_W, BODY_W = 60, NAV_W + 14, W - 12
local WIN_W = 4 + SIDE_W + 4 + BODY_W + 6

local function CreateWindow()
  AX.ApplyTheme(nil, true) -- fill the palette from the saved theme before drawing
  if NATIVE then
    win = CreateFrame("Frame", "AuctionXCrafts", UIParent, "PortraitFrameTemplate")
    if win.SetTitle then
      win:SetTitle("AuctionX")
    end
    if win.SetPortraitToAsset then
      win:SetPortraitToAsset("Interface\\AddOns\\AuctionX\\Media\\Logo")
    end
  else
    win = CreateFrame("Frame", "AuctionXCrafts", UIParent, "BackdropTemplate")
    Flat(win, BG, EDGE)
    -- solid underlay: the slightly see-through backdrop let windows behind show through
    local under = win:CreateTexture(nil, "BACKGROUND", nil, -8)
    under:SetColorTexture(0, 0, 0, 1)
    under:SetPoint("TOPLEFT", 1, -1)
    under:SetPoint("BOTTOMRIGHT", -1, 1)
    local title = Ink(win:CreateFontString(nil, "OVERLAY", "GameFontNormal"), HEAD)
    title:SetPoint("TOP", 0, -6)
    title:SetText("AuctionX")
    HLine(win, -24, EDGE, 1, WIN_W - 2)
    Button(win, "x", 22, function()
      win:Hide()
    end, 20):SetPoint("TOPRIGHT", -3, -2)
  end
  win:SetPoint("CENTER")
  win:SetFrameStrata("HIGH")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "AuctionXCrafts")

  -- sidebar and body panels
  local side = CreateFrame("Frame", nil, win, NATIVE and "InsetFrameTemplate" or "BackdropTemplate")
  side:SetPoint("TOPLEFT", 4, -HEAD_H)
  side:SetPoint("BOTTOMLEFT", 4, 4)
  side:SetWidth(SIDE_W)
  local panel = CreateFrame("Frame", nil, win, NATIVE and "InsetFrameTemplate" or "BackdropTemplate")
  panel:SetPoint("TOPLEFT", side, "TOPRIGHT", 4, 0)
  panel:SetPoint("BOTTOMRIGHT", -6, 4)
  if NATIVE then
    if HasAtlas("auctionhouse-background-categories") then
      local art = side:CreateTexture(nil, "BACKGROUND", nil, 2)
      art:SetAtlas("auctionhouse-background-categories", false)
      art:SetPoint("TOPLEFT", 3, -3)
      art:SetPoint("BOTTOMRIGHT", -3, 3)
    end
  else
    Flat(side, BAR, EDGE)
    Flat(panel, { 0, 0, 0, 0.25 }, EDGE)
  end
  local c = CreateFrame("Frame", nil, win)
  c:SetPoint("TOPLEFT", panel, "TOPLEFT", -6, 66)
  c:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 6, 2)
  c:SetFrameLevel(panel:GetFrameLevel() + 10)
  win.content, win.side = c, side

  -- header row (and the title strip's Theme button): above the game frame's border
  -- pieces, which have frame levels of their own
  local head = CreateFrame("Frame", nil, win)
  head:SetAllPoints()
  local top = win:GetFrameLevel() + 2
  for _, key in ipairs({ "NineSlice", "TitleContainer", "CloseButton", "PortraitContainer" }) do
    local part = win[key]
    if type(part) == "table" and part.GetFrameLevel then
      top = math.max(top, part:GetFrameLevel() + 1)
    end
  end
  head:SetFrameLevel(top)
  -- profession shortcuts, after the portrait
  local pin = head:CreateTexture(nil, "ARTWORK")
  pin:SetSize(1, 1)
  pin:SetPoint("TOPLEFT", NATIVE and 46 or -6, -42)
  ProfShortcuts(pin, head)
  -- full scan countdown, top right
  local pill = CreateFrame("Frame", nil, head, "BackdropTemplate")
  pill:SetSize(132, 22)
  pill:SetPoint("TOPRIGHT", -10, -31)
  Flat(pill, { 0, 0, 0, 0.5 }, EDGE, true)
  pill.text = pill:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pill.text:SetPoint("CENTER")
  local elapsed = 1
  head:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 1 then
      return
    end
    elapsed = 0
    local wait = AX.FullScanWait()
    pill.text:SetText(wait > 0 and ("|cff999999Full scan in %d:%02d|r"):format(wait / 60, wait % 60) or "|cff66ff66Full scan ready|r")
    win.status:SetText("|cff999999" .. (AX.status or "") .. "|r")
  end)
  pill:EnableMouse(true)
  pill:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Full scan")
    GameTooltip:AddLine("The server allows one full scan per 15 minutes per account. Full Scan is in the toolbar.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  pill:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  -- send the window behind other windows (the auction house, bags) or bring it to the front
  local layer = Button(head, "back", 44, nil, 22)
  layer:SetPoint("RIGHT", pill, "LEFT", -8, 0)
  local function SetLayer(back)
    AX.db.settings.back = back or nil
    win:SetFrameStrata(back and "LOW" or "HIGH")
    layer:SetText(back and "front" or "back")
  end
  layer:SetScript("OnClick", function()
    SetLayer(not AX.db.settings.back)
  end)
  layer:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText(AX.db.settings.back and "Bring AuctionX to the front" or "Send AuctionX behind other windows")
    GameTooltip:Show()
  end)
  layer:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  SetLayer(AX.db.settings.back)
  -- reread bags, gold and skills now and recompute every tab (prices from the latest scans)
  local refresh = Button(head, "Refresh", 64, function()
    AX.Snapshot()
    AX.RebuildLatest()
    AX.PricesChanged()
    AX.RefreshCrafts()
    AX.Print("refreshed: bags, gold and skills reread, every tab recomputed.")
  end, 22)
  refresh:SetPoint("RIGHT", layer, "LEFT", -4, 0)
  refresh:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Refresh")
    GameTooltip:AddLine("Reread bags, gold and skills and recompute every tab.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  refresh:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local nxt = Button(head, ">", 24, function()
    CycleSkill(1)
  end, 22)
  nxt:SetPoint("RIGHT", refresh, "LEFT", -12, 0)
  win.prof = Ink(head:CreateFontString(nil, "OVERLAY", "GameFontNormal"), HEAD)
  win.prof:SetPoint("RIGHT", nxt, "LEFT", -4, 0)
  win.prof:SetWidth(110)
  Button(head, "<", 24, function()
    CycleSkill(-1)
  end, 22):SetPoint("RIGHT", win.prof, "LEFT", -4, 0)
  -- theme picker (Theme.lua), in the title strip
  local gear = Button(head, "Theme", 64, function(self)
    AX.ToggleThemeMenu(self)
  end, 20)
  gear:SetPoint("TOPLEFT", NATIVE and 60 or 6, -1)
  gear:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Theme")
    GameTooltip:AddLine("Pick a color theme for this window. Saved for every character on the account.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  gear:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  win.gear = gear

  -- bottom ribbon: gold, scan status, Add to cart
  local ribbon = Tex(c, BAR, "BORDER")
  ribbon:SetPoint("BOTTOMLEFT", 9, 1)
  ribbon:SetPoint("BOTTOMRIGHT", -9, 1)
  ribbon:SetHeight(24)
  local rline = Tex(c, EDGE, "ARTWORK")
  rline:SetHeight(1)
  rline:SetPoint("BOTTOMLEFT", ribbon, "TOPLEFT")
  rline:SetPoint("BOTTOMRIGHT", ribbon, "TOPRIGHT")
  win.gold = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  win.gold:SetPoint("LEFT", ribbon, "LEFT", 8, 0)
  win.status = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.status:SetPoint("LEFT", win.gold, "RIGHT", 24, 0)
  win.status:SetWidth(W - 400)
  win.status:SetJustifyH("LEFT")
  win.status:SetWordWrap(false)
  win.cartBtn = Button(c, "Add to cart", 130, function()
    AX.AddPicksToCart()
  end, 20)
  win.cartBtn:SetPoint("RIGHT", ribbon, "RIGHT", -2, 0)
  win.cartBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Add to cart")
    GameTooltip:AddLine("Puts every ticked item and material, on any tab, in the Cart, then clears the ticks.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  win.cartBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)

  -- toolbar
  local full = Button(c, "Full Scan", 76, function()
    AX.StartFullScan()
  end)
  full:SetPoint("TOPLEFT", PAD, -74)
  full:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Full Scan")
    GameTooltip:AddLine("Every auction at once. The server allows one per 15 minutes per account.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  full:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local scan = Button(c, "Scan profession", 108, ScanProfession)
  scan:SetPoint("LEFT", full, "RIGHT", 6, 0)
  scan:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Scan profession")
    GameTooltip:AddLine(
      "Searches this profession's reagents and products one at a time, slowly, stalest first. Up to 150 per click.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  scan:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local stop = Button(c, "Stop", 50, function()
    AX.StopScans()
  end)
  stop:SetPoint("LEFT", scan, "RIGHT", 6, 0)
  win.expandBtn = Button(c, "Expand all", 86, function()
    state.expandAll = not state.expandAll
    wipe(state.expanded)
    Redraw()
  end)
  win.expandBtn:SetPoint("LEFT", stop, "RIGHT", 16, 0)
  win.trackBtn = Button(c, "Track crafts", 90, function()
    state.trackedOnly = not state.trackedOnly
    state.offset = 0
    Redraw()
  end)
  win.trackBtn:SetPoint("LEFT", win.expandBtn, "RIGHT", 6, 0)
  win.knownBtn = Button(c, "Known only", 86, function()
    state.knownOnly = not state.knownOnly
    state.offset = 0
    Redraw(true)
  end)
  win.knownBtn:SetPoint("LEFT", win.trackBtn, "RIGHT", 6, 0)
  win.profitBtn = Button(c, "Profitable", 80, function()
    state.profitOnly = not state.profitOnly
    state.offset = 0
    Redraw()
  end)
  win.profitBtn:SetPoint("LEFT", win.knownBtn, "RIGHT", 6, 0)
  local sbox = CreateFrame("Frame", nil, c, "BackdropTemplate")
  win.sbox = sbox
  sbox:SetSize(150, 24)
  sbox:SetPoint("TOPRIGHT", -PAD, -74)
  Flat(sbox, { 0, 0, 0, 0.6 }, EDGE, true)
  local search = CreateFrame("EditBox", nil, sbox)
  search:SetPoint("TOPLEFT", 8, 0)
  search:SetPoint("BOTTOMRIGHT", -8, 0)
  search:SetFontObject("ChatFontNormal")
  search:SetAutoFocus(false)
  local hint = sbox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", 8, 0)
  hint:SetText("Search")
  search:SetScript("OnTextChanged", function(self)
    state.search = self:GetText() or ""
    hint:SetShown(state.search == "")
    state.offset = 0
    Redraw()
  end)
  search:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  search:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)

  -- Crafts and Favorites tabs (the rest come with their panels)
  win.tabCrafts = Tab(side, "Crafts", function()
    state.tab = "crafts"
    state.offset = 0
    Redraw()
  end)
  win.tabFav = Tab(side, "Favorites", function()
    state.tab = "favorites"
    state.offset = 0
    Redraw()
  end)
  HLine(c, -102, EDGE)

  local body = CreateFrame("Frame", nil, c) -- everything of the Crafts and Favorites tabs
  body:SetAllPoints()
  win.body = body
  -- list
  win.header = Header(body, -108, COLS, state.sort)
  win.rows = {}
  for i = 1, LIST_ROWS do
    win.rows[i] = CreateListRow(i)
  end
  win.empty = body:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  win.empty:SetPoint("TOP", 0, LIST_TOP - 60)
  win:EnableMouseWheel(true)
  win:SetScript("OnMouseWheel", function(_, delta)
    local panel = win.panels[state.tab]
    if panel then
      if panel.Scroll then
        panel:Scroll(delta)
        Redraw()
      end
      return
    end
    state.offset = state.offset - delta * 3
    Redraw()
  end)

  -- footer
  local listBottom = LIST_TOP - LIST_ROWS * ROW_H
  win.count = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.count:SetPoint("TOPLEFT", PAD + 4, listBottom - 6)
  local stock = Button(body, "Stock up", 96, function()
    local p, rows = Prefs(), {}
    for _, r in ipairs(ranked) do
      if p.tracked[r.spell] then
        rows[#rows + 1] = r
      end
    end
    if #rows == 0 then
      return AX.Print("tick the box on the crafts you want, then Stock up.")
    end
    AX.StockUp(rows)
  end)
  stock:SetPoint("TOPLEFT", PAD, listBottom - 26)
  local clear = Button(body, "Clear", 70, function()
    local fav = Prefs().fav
    AX.db.settings.crafts = { qty = {}, tracked = {}, hidden = {}, fav = fav } -- favorites stay
    AX.Print("tracked crafts, quantities and hidden crafts cleared.")
    Redraw(true)
  end)
  clear:SetPoint("LEFT", stock, "RIGHT", 6, 0)
  -- deals
  local dealTop = listBottom - 62
  HLine(body, dealTop, EDGE, 1, W - 2)
  win.dealTitle = body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  win.dealTitle:SetPoint("TOPLEFT", PAD, dealTop - 12)
  win.dealHeader = Header(body, dealTop - 32, DCOLS, state.dsort)
  win.dayBtns = {}
  for i, days in ipairs({ 7, 3, 1 }) do
    local b = Button(body, days .. " day", 52, function()
      state.dealDays = days
      Redraw(true)
    end, 20)
    b:SetPoint("TOPRIGHT", -PAD - (i - 1) * 56, dealTop - 8)
    b.days = days
    win.dayBtns[i] = b
  end
  win.deals = {}
  for i = 1, DEAL_ROWS do
    local row = CreateFrame("Button", nil, body)
    row:SetSize(W - 2 * PAD, DEAL_H)
    row:SetPoint("TOPLEFT", PAD, dealTop - 54 - (i - 1) * DEAL_H)
    if i % 2 == 0 then
      Tex(row, { 1, 1, 1, 0.025 }):SetAllPoints()
    end
    local hl = Tex(row, ACCENT_ROW, "HIGHLIGHT")
    hl:SetAllPoints()
    local line = Tex(row, LINE, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    row.cells = Cells(row, DCOLS)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row:SetScript("OnClick", function(self)
      if self.d then
        SearchAH(self.d.id)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.d then
        ItemTip(self, self.d.id)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    win.deals[i] = row
  end
  win:SetSize(WIN_W, -(dealTop - 54 - DEAL_ROWS * DEAL_H) + PAD + 26 - 4)

  -- other tabs: each a panel registered in AX.PANELS
  win.panels = {}
  local tabs = { crafts = win.tabCrafts, favorites = win.tabFav }
  for _, def in ipairs(AX.PANELS) do
    local f = def.create(c, -110)
    f.def = def
    f.tab = Tab(side, def.label, function()
      AX.OpenTab(def.key)
    end)
    tabs[def.key] = f.tab
    win.panels[def.key] = f
  end
  -- sidebar: headings with their tabs; tabs not named in NAV_GROUPS go under the last one
  local placed, order, y = {}, {}, -10
  for gi, g in ipairs(NAV_GROUPS) do
    local keys = {}
    for _, key in ipairs(g[2]) do
      keys[#keys + 1] = key
      placed[key] = true
    end
    if gi == #NAV_GROUPS then
      for _, def in ipairs(AX.PANELS) do
        if not placed[def.key] then
          keys[#keys + 1] = def.key
        end
      end
    end
    local h = Ink(side:CreateFontString(nil, "OVERLAY", "GameFontNormal"), HEAD)
    h:SetPoint("TOPLEFT", 9, y)
    h:SetText(g[1])
    y = y - 19
    for _, key in ipairs(keys) do
      local b = tabs[key]
      if b then
        b:SetPoint("TOPLEFT", 7, y)
        y = y - NAV_H - 2
        order[#order + 1] = b
      end
    end
    y = y - 12
  end
  AX.tabOrder = order
  win:SetScript("OnShow", function()
    Redraw(true)
  end)
  win:Hide()
end

function AX.OpenTab(key)
  if not win then
    CreateWindow()
  end
  state.tab, state.offset = key, 0
  for _, def in ipairs(AX.PANELS) do
    if def.key == key and def.onShow then
      def.onShow()
    end
  end
  win:Show()
  Redraw()
end

function AX.ToggleCrafts()
  if not AX.RECIPES then
    return AX.Print("recipe data missing (Recipes.lua).")
  end
  if not win then
    CreateWindow()
  end
  win:SetShown(not win:IsShown())
end

-- A button on the profession window; opening a profession also selects it.
local hooked
AX.On("TRADE_SKILL_SHOW", function()
  C_Timer.After(0.5, function()
    local name = GetTradeSkillLine and GetTradeSkillLine()
    local base = C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
    name = (base and base.professionName ~= "" and base.professionName) or name
    if name and name ~= "UNKNOWN" then
      for skill, p in pairs(AX.RECIPES or {}) do
        if p.name == name then
          state.skill, state.offset, state.dirty = skill, 0, true
        end
      end
    end
    local parent = ProfessionsFrame or TradeSkillFrame
    if parent and not hooked then
      hooked = true
      local b = Button(parent, "AuctionX", 80, AX.ToggleCrafts)
      b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -60, -2)
    end
    AX.RefreshCrafts()
  end)
end)

AX.PANELS[#AX.PANELS + 1] = { key = "gold", label = "Gold", create = AX.CreateGoldPanel, refresh = AX.RefreshGold, onShow = AX.ReadStats }

-- Shared with Panels.lua.
AX.UI = {
  W = W,
  PAD = PAD,
  LINE = LINE,
  EDGE = EDGE,
  ACCENT = ACCENT,
  ACCENT_ROW = ACCENT_ROW,
  PALETTE = PALETTE,
  Repaint = Repaint,
  Ink = Ink,
  Tex = Tex,
  Flat = Flat,
  Button = Button,
  Select = Select,
  NATIVE = NATIVE,
  Cells = Cells,
  Header = Header,
  DrawArrows = DrawArrows,
  Box = Box,
  Color = Color,
  Icon = Icon,
  SearchAH = SearchAH,
  ItemTip = ItemTip,
  Prefs = Prefs,
  Skill = function()
    return state.skill or DefaultSkill()
  end,
  RecipeItem = RecipeItem,
  KnownOnly = function()
    return state.knownOnly
  end,
}
