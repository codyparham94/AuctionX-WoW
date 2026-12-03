-- Crates tab: WoW Forever Waylaid Crates. Empty crates drop from mobs and
-- trade on the auction house; each takes ONE of its listed bundles and turns
-- in for Merchant's Favor (Marcy Baker, Three Corners, Redridge, Alliance;
-- Dokimi near the Crossroads, Horde). For every crate: its lowest ask and the
-- cheapest way to fill it, buying the bundle on the AH or crafting it from
-- materials with a recipe you or an alt know. Read-only like every tab.
local _, AX = ...
local U, K = AX.UI, AX.PanelKit
local M, N, Name, ROW = K.M, K.N, K.Name, K.ROW
local DASH = "|cff555555-|r"

-- Contents from foreverdiff.com/waylaid-crates (Forever item ids); Merchant's
-- Favor per crate from foreverspec.com / Wowhead Forever's ACA guide: white
-- (common) crates pay half of green (uncommon) ones. Artisan Favor is not
-- confirmed anywhere yet (Wowhead's guide says 40 for a green one).
-- [id] = { name, tier, green?, { { item, qty, unsure? }, ... } }
AX.CRATES = {
  [248685] = { "Apprentice Curiosities", 1, false, { { 10940, 20 }, { 10939, 4 }, { 10978, 6 }, { 11084, 2 } } },
  [248702] = { "Apprentice Fabrics", 1, true, { { 4231, 2 }, { 2996, 20 } } },
  [248682] = { "Apprentice Herbs", 1, false, { { 2447, 20 }, { 765, 20 }, { 2449, 10 }, { 785, 10 }, { 2450, 10 } } },
  [248703] = { "Apprentice Ingots", 1, true, { { 2840, 20 }, { 3576, 20 }, { 2841, 10 } } },
  [248683] = { "Apprentice Ore", 1, false, { { 2770, 20 }, { 2771, 20 } } },
  [248704] = { "Apprentice Parts", 1, true, { { 4359, 16 }, { 4361, 16 }, { 4363, 4 } } },
  [248684] = { "Apprentice Textiles", 1, false, { { 2589, 40 }, { 2318, 20 } } },
  [248689] = { "Journeyman Curiosities", 2, false, { { 11083, 20 }, { 11082, 4 }, { 11138, 6 }, { 11139, 2 } } },
  [248705] = { "Journeyman Fabrics", 2, true, { { 2997, 6 }, { 4305, 10 }, { 4233, 2 } } },
  [248686] = { "Journeyman Herbs", 2, false, { { 3820, 10 }, { 2453, 10 }, { 3355, 10 }, { 3369, 10 }, { 3356, 10 } } },
  [248706] = { "Journeyman Ingots", 2, true, { { 2842, 10 }, { 3575, 20 } } },
  [248687] = { "Journeyman Ore", 2, false, { { 2775, 10 }, { 2772, 20 } } },
  -- the source lists 45 Gold Power Cores, which looks like a typo: flagged unsure
  [248707] = { "Journeyman Parts", 2, true, { { 4371, 8 }, { 4375, 7 }, { 4382, 4 }, { 10558, 45, true } } },
  [248688] = { "Journeyman Textiles", 2, false, { { 2592, 20 }, { 4306, 40 }, { 2319, 20 } } },
  [248690] = { "Earthly Expert Herbs", 3, false, { { 3357, 20 }, { 3818, 10 }, { 3821, 10 }, { 3358, 10 } } },
  [248694] = { "Expert Curiosities", 3, false, { { 11137, 20 }, { 11135, 4 }, { 11177, 6 }, { 11178, 2 } } },
  [248708] = { "Expert Fabrics", 3, true, { { 4339, 8 }, { 4236, 2 } } },
  [248709] = { "Expert Ingots", 3, true, { { 3860, 20 }, { 3859, 15 }, { 3577, 10 } } },
  [248692] = { "Expert Ore", 3, false, { { 2776, 10 }, { 3858, 20 } } },
  [248710] = { "Expert Parts", 3, true, { { 4387, 8 }, { 10559, 5 }, { 10560, 12 }, { 10561, 5 } } },
  [248693] = { "Expert Textiles", 3, false, { { 4338, 40 }, { 4234, 20 } } },
  [248691] = { "Flowering Expert Herbs", 3, false, { { 3819, 10 }, { 4625, 10 }, { 8831, 20 }, { 8836, 10 } } },
  [248699] = { "Artisan Curiosities", 4, false, { { 11176, 20 }, { 11175, 4 }, { 14343, 6 }, { 14344, 2 } } },
  [248711] = { "Artisan Fabrics", 4, true, { { 14048, 8 }, { 8172, 2 } } },
  [248712] = { "Artisan Ingots", 4, true, { { 11371, 2 }, { 6037, 10 }, { 12359, 20 } } },
  [248697] = { "Artisan Ore", 4, false, { { 7911, 10 }, { 10620, 20 }, { 11370, 20 } } },
  [248713] = { "Artisan Parts", 4, true, { { 15994, 5 }, { 18631, 5 }, { 16000, 2 } } },
  [248698] = { "Artisan Textiles", 4, false, { { 14047, 40 }, { 4304, 20 }, { 8170, 20 } } },
  [248695] = { "Earthly Artisan Herbs", 4, false, { { 13464, 10 }, { 8838, 20 }, { 8839, 10 }, { 8845, 10 }, { 8846, 10 } } },
  [248696] = { "Flowering Artisan Herbs", 4, false, { { 13463, 20 }, { 13465, 20 }, { 13466, 20 }, { 13467, 20 } } },
}
AX.CRATE_TIERS =
  { { "Apprentice", 10, 5, 10 }, { "Journeyman", 10, 10, 20 }, { "Expert", 20, 15, 30 }, { "Artisan", 35, 20, 40, unsure = true } } -- name, level, Favor white, Favor green

---------------------------------------------------------------------------
-- Cheapest way to get n of an item: buy on the AH (or a vendor), or craft it
-- from the cheapest materials (themselves bought or crafted, two levels deep).
-- Only recipes you or an alt know count as a craft option; a cheaper recipe
-- nobody knows is reported as `learn`.
---------------------------------------------------------------------------
local producers
local function Producers(id)
  if not producers then
    producers = {}
    for skill, prof in pairs(AX.RECIPES or {}) do
      for spell, rec in pairs(prof.recipes) do
        local out = rec[2]
        producers[out] = producers[out] or {}
        table.insert(producers[out], { spell = spell, rec = rec, skill = skill })
      end
    end
  end
  return producers[id] or {}
end
AX.CrateProducers = Producers

local function KnownBy(p, mine, alts)
  local spell, name = p.spell, p.rec[1]
  if mine[spell] or mine[name] then
    return "me"
  end
  if alts[spell] or alts[name] then
    return "alt"
  end
end

local Cheapest
-- Crafting n of `id` with recipe p: { cost, ok, crafts, mats } (mats as for AX.StockUp).
local function CraftCost(p, n, depth, seen, mine, alts)
  local crafts = math.ceil(n / math.max(1, p.rec[3]))
  local c = { cost = 0, ok = true, crafts = crafts, mats = {}, spell = p.spell, name = p.rec[1], known = KnownBy(p, mine, alts) }
  for mid, q in p.rec[4]:gmatch("(%d+):(%d+)") do
    mid, q = tonumber(mid), tonumber(q) * crafts
    local best = Cheapest(mid, q, depth + 1, seen, mine, alts)
    if not best.ok then
      c.ok = false
    end
    c.cost = c.cost + (best.cost or 0)
    for _, m in ipairs(best.mats) do
      c.mats[#c.mats + 1] = m
    end
  end
  return c
end

-- { ok, cost, how = "buy"|"craft", mats, buy = {...}, craft = {...}, learn = {...} }
function Cheapest(id, n, depth, seen, mine, alts)
  depth, seen = depth or 0, seen or {}
  if not mine then
    mine, alts = AX.KnownSets()
  end
  local total, top, left, ah = AX.UnitCost(id, n)
  local listed = 0
  for _, t in ipairs((AX.Current(id))) do
    listed = listed + t[2]
  end
  local buy = {
    ok = left == 0 and n > 0,
    cost = total,
    short = left,
    listed = listed < math.huge and listed or nil,
    mats = { { id = id, qty = n, cost = total, top = top, missing = left, ah = ah, vendor = AX.VendorPrice(id) } },
  }
  local res = { ok = buy.ok, cost = buy.ok and buy.cost or nil, how = buy.ok and "buy" or nil, mats = buy.mats, buy = buy }
  if depth < 3 and not seen[id] then
    seen[id] = true
    for _, p in ipairs(Producers(id)) do
      local c = CraftCost(p, n, depth, seen, mine, alts)
      if c.ok then
        if c.known and (not res.craft or c.cost < res.craft.cost) then
          res.craft = c
        end
        if not c.known and (not res.learn or c.cost < res.learn.cost) then
          res.learn = c
        end
      end
    end
    seen[id] = nil
  end
  local craft = res.craft
  if craft and (not res.ok or craft.cost < res.cost) then
    res.ok, res.cost, res.how, res.mats = true, craft.cost, "craft", craft.mats
  end
  if res.learn and res.ok and res.learn.cost >= res.cost then
    res.learn = nil
  end
  return res
end
AX.CheapestFill = Cheapest

-- One row per crate: its lowest ask, every bundle priced, the cheapest one.
function AX.CrateRows()
  local mine, alts = AX.KnownSets()
  local held = AX.Holdings()
  local rows = {}
  for id, c in pairs(AX.CRATES) do
    local tier = AX.CRATE_TIERS[c[2]]
    local e = {
      id = id,
      name = "Waylaid Crate: " .. c[1],
      tier = c[2],
      tierName = tier[1],
      green = c[3],
      favor = c[3] and tier[4] or tier[3],
      favorUnsure = tier.unsure,
      options = {},
    }
    local tiers, src, seen = AX.Current(id)
    e.now, e.src, e.seen = tiers[1] and tiers[1][1], src, seen
    local listed = 0
    for _, t in ipairs(tiers) do
      listed = listed + t[2]
    end
    e.listed = e.now and listed < math.huge and listed or (e.now and nil or 0)
    e.usual = AX.Usual(id)
    if e.now and e.usual and e.usual > 0 then
      e.vs = e.now / e.usual - 1
    end
    local h = held[id]
    e.have = h and (h.bags + h.bank + h.mail) or 0
    for i, b in ipairs(c[4]) do
      local f = Cheapest(b[1], b[2], 0, nil, mine, alts)
      local hb = held[b[1]]
      local o = { id = b[1], qty = b[2], unsure = b[3], fill = f, have = hb and (hb.bags + hb.bank + hb.mail) or 0, i = i }
      e.options[#e.options + 1] = o
      if f.ok and not b[3] and (not e.best or f.cost < e.best.fill.cost) then
        e.best = o
      end
    end
    if e.best then
      e.fill = e.best.fill.cost
      e.bestName = ("%dx %s"):format(e.best.qty, AX.ItemName(e.best.id))
      if e.now then
        e.total = e.now + e.fill
        e.perFavor = e.total / e.favor
      end
    end
    rows[#rows + 1] = e
  end
  -- listed and fillable first, then cheapest Favor
  table.sort(rows, function(a, b)
    local ka, kb = a.perFavor or math.huge, b.perFavor or math.huge
    if ka ~= kb then
      return ka < kb
    end
    if (a.fill ~= nil) ~= (b.fill ~= nil) then
      return a.fill ~= nil
    end
    return a.name < b.name
  end)
  return rows
end

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
local COLS = {
  { "Crate", 214, "LEFT", "name" },
  { "Tier", 84, "LEFT", "tier" },
  { "Crate price", 78, nil, "now" },
  { "Listed", 46, nil, "listed" },
  { "vs usual", 54, nil, "vs" },
  { "Cheapest fill", 160, "LEFT", "bestName" },
  { "Fill cost", 76, nil, "fill" },
  { "Total", 76, nil, "total" },
  { "Favor", 44, nil, "favor" },
  { "Per Favor", 74, nil, "perFavor" },
}

local open = {}
AX.crateOpen = open -- expanded crates (tests open one)
local listedOnly = false

local function HowText(o)
  local f = o.fill
  local parts = {}
  local b = f.buy
  if b.ok then
    parts[#parts + 1] = (f.how == "buy" and "|cff66ff66" or "|cffcccccc") .. "buy " .. M(b.cost) .. "|r"
  elseif b.short and b.short < o.qty then
    parts[#parts + 1] = ("|cffff6666only %d listed|r"):format(o.qty - b.short)
  else
    parts[#parts + 1] = "|cffff6666none listed|r"
  end
  if f.craft then
    parts[#parts + 1] = (f.how == "craft" and "|cff66ff66" or "|cffcccccc")
      .. "craft "
      .. M(f.craft.cost)
      .. "|r"
      .. " |cff999999("
      .. f.craft.name
      .. (f.craft.known == "alt" and ", alt" or "")
      .. ")|r"
  end
  if f.learn then
    parts[#parts + 1] = "|cffffd100" .. M(f.learn.cost) .. " if you learn " .. f.learn.name .. "|r"
  end
  return table.concat(parts, "  ")
end

local function CreateCrates(parent, top)
  local p = K.Panel(parent)
  p.boxes = K.Boxes(p, top, { "Crates listed", "Cheapest Favor", "Best crate", "Crates you hold" })
  p.title = K.Title(p, top - 70, "")
  p.listedBtn = U.Button(p, "Listed only", 96, function()
    listedOnly = not listedOnly
    AX.RefreshCrafts()
  end, 20)
  p.listedBtn:SetPoint("TOPRIGHT", -U.PAD - 104 - 104, top - 68)
  p.watchBtn = U.Button(p, "Watch crates", 100, function()
    local n = 0
    for id, c in pairs(AX.CRATES) do
      if not AX.db.watch[id] then
        AX.db.watch[id] = true
        n = n + 1
      end
      for _, b in ipairs(c[4]) do
        if not AX.db.watch[b[1]] then
          AX.db.watch[b[1]] = true
          n = n + 1
        end
      end
    end
    AX.Print(
      ("%d crate items added to the watchlist. A watch scan at the auction house prices them (paced, one search at a time)."):format(n)
    )
  end, 20)
  p.watchBtn:SetPoint("TOPRIGHT", -U.PAD - 104, top - 68)
  p.watchBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Watch crates")
    GameTooltip:AddLine(
      "Adds every crate and every item they take to your watchlist, so a watch scan prices them "
        .. "between full scans. Nothing runs until you start a scan.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  p.watchBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local shop = U.Button(p, "Shop open", 100, function()
    local rows = {}
    for _, e in ipairs(p.rows or {}) do
      if open[e.id] and e.best then
        local mats = {}
        for _, m in ipairs(e.best.fill.mats) do
          mats[#mats + 1] = m
        end
        if e.now and e.have == 0 then
          local total, topP, left, ah = AX.UnitCost(e.id, 1)
          mats[#mats + 1] = { id = e.id, qty = 1, cost = total, top = topP, missing = left, ah = ah }
        end
        rows[#rows + 1] = { name = e.name, mats = mats }
      end
    end
    if #rows == 0 then
      return AX.Print("open the crates you want (click them), then Shop open.")
    end
    AX.StockUp(rows, true)
    AX.OpenTab("cart")
  end, 20)
  shop:SetPoint("TOPRIGHT", -U.PAD, top - 68)
  local n = U.Fit(18, ROW)
  p.tbl = K.Table(p, top - 92, COLS, n)
  p.tbl.pick = "crates"
  p.tbl.click = function(e, button)
    if button ~= "LeftButton" then
      return
    end
    if e.crate then
      open[e.id] = not open[e.id]
      AX.RefreshCrafts()
      return true
    end
  end
  K.Scrolls(p, p.tbl)
  K.Foot(
    p,
    top - 92 - 22 - n * ROW - 8,
    "Waylaid Crates drop from mobs and sell on the AH; each takes ONE of its bundles. "
      .. "Click a crate for every bundle: buy it on the AH or craft it (recipes you or an alt know; green = cheapest). "
      .. "Total = crate + cheapest fill; Per Favor = Total / Merchant's Favor it pays (white crates half of green; Artisan "
      .. "amounts unconfirmed, marked ?). Turn in: Marcy Baker, Three Corners (Redridge). Shop open adds the crate and its "
      .. "fill to the plan. Buy by hand."
  )
  return p
end

local function RefreshCrates(p)
  local rows = AX.Cached("crates", AX.CrateRows)
  p.rows = rows
  p.listedBtn:SetBackdropBorderColor(unpack(listedOnly and U.ACCENT or U.EDGE))
  local listed, best, cheapest, held = 0, nil, nil, 0
  for _, e in ipairs(rows) do
    if e.now then
      listed = listed + 1
      if not cheapest or e.now < cheapest.now then
        cheapest = e
      end
    end
    if e.perFavor and (not best or e.perFavor < best.perFavor) then
      best = e
    end
    held = held + e.have
  end
  p.boxes[1].value:SetText(listed .. " of " .. #rows)
  p.boxes[1].note:SetText(cheapest and ("cheapest " .. AX.Money(math.floor(cheapest.now + 0.5))) or "")
  p.boxes[2].value:SetText(best and M(best.perFavor) or "-")
  p.boxes[2].note:SetText(best and "per Favor" or "")
  p.boxes[3].value:SetText(best and best.name:gsub("^Waylaid Crate: ", "") or "-")
  p.boxes[3].note:SetText(best and ("%s total, %d Favor"):format(AX.Money(math.floor(best.total + 0.5)), best.favor) or "")
  p.boxes[4].value:SetText(tostring(held))
  p.title:SetText(("Waylaid Crates  |cff999999%d crates; cheapest Merchant's Favor first|r"):format(#rows))
  local list = {}
  for _, e in ipairs(AX.SortRows(rows, p.tbl.s)) do
    if not listedOnly or e.now then
      e.crate, e.open = true, open[e.id] or nil
      list[#list + 1] = e
      if open[e.id] then
        for _, o in ipairs(e.options) do
          list[#list + 1] = {
            id = o.id,
            parent = e.id,
            cartQty = o.qty,
            opt = o,
            child = true,
            best = e.best == o,
            spell = o.fill.how == "craft" and o.fill.craft.spell or nil,
          }
        end
      end
    end
  end
  K.Fill(p.tbl, list, function(e)
    if e.opt then
      local o = e.opt
      local name = ("%dx %s"):format(o.qty, Name(e))
        .. (o.unsure and " |cffff9933(qty unsure)|r" or "")
        .. (o.have > 0 and (" |cff66ccff(have " .. o.have .. ")|r") or "")
      return {
        (e.best and "|cff66ff66" or "|cffcccccc") .. name .. "|r",
        "",
        "",
        N(o.fill.buy.listed),
        "",
        HowText(o),
        o.fill.ok and ((e.best and "|cff66ff66" or "") .. M(o.fill.cost) .. (e.best and "|r" or "")) or DASH,
        "",
        "",
        "",
      }
    end
    local mark = open[e.id] and "|cffffd100-|r " or "|cffffd100+|r "
    local tier = (e.green and "|cff1eff00" or "|cffffffff") .. e.tierName .. "|r"
    return {
      mark .. e.name:gsub("^Waylaid Crate: ", "") .. (e.have > 0 and (" |cff66ccff(have " .. e.have .. ")|r") or ""),
      tier,
      e.now and (M(e.now) .. (e.src == "TSM" and " |cff66ccffT|r" or "")) or "|cff777777not listed|r",
      e.now and N(e.listed) or "",
      e.vs and U.Color(-e.vs, ("%+d%%"):format(e.vs * 100)) or DASH,
      e.bestName or "|cffff6666no priced bundle|r",
      M(e.fill),
      M(e.total),
      tostring(e.favor) .. (e.favorUnsure and "?" or ""),
      e.perFavor and ("|cffffd100" .. M(e.perFavor) .. "|r") or DASH,
    }
  end, true)
end

AX.PANELS[#AX.PANELS + 1] = { key = "crates", label = "Crates", create = CreateCrates, refresh = RefreshCrates }
