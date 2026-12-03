-- Writs tab: WoW Forever Craftsman's Writs. A writ ("Craftsman's Writ: <item>")
-- is a one-item delivery order: bring that item to the writ's customer in the
-- open world for supply reputation (Azeroth Commerce Authority, Alliance;
-- Durotar Supply and Logistics, Horde) and a coin pouch. Writs drop from mobs
-- and chests, come out of Sealed Writs, and trade on the auction house. For
-- every writ: its lowest ask and the cheapest way to fill it, buying the item
-- on the AH or crafting it (same rules as Crates). Writs pay no Merchant's
-- Favor. Read-only like every tab.
local _, AX = ...
local U, K = AX.UI, AX.PanelKit
local M, N, Name, ROW = K.M, K.N, K.Name, K.ROW
local DASH = "|cff555555-|r"
-- signed money: a negative cost is a gain (the coin pouch pays more than it cost)
local function SM(v)
  if v and v < 0 then
    return "|cff66ff66+" .. M(-v) .. "|r"
  end
  return M(v)
end

-- Writ ids, items and customers from conquestcapped.com, wow.gg and
-- halfbakedwarcraft.com (Nov 2026); not every writ is listed anywhere yet, so
-- writs seen in scans are added by name (AX.WritRows). Silver Skeleton Key is
-- disputed (one source says the order wants a Battered Trunk): flagged unsure.
-- [writ id] = { item name, tier, item id, qty, customer }
AX.WRITS = {
  [264011] = { "Elixir of Ogre Strength", 1, 3391, 1, "Sos'mol" },
  [264012] = { "Elixir of Wisdom", 1, 3383, 1, "Muggol Breezebeard" },
  [264013] = { "Lesser Mana Potion", 1, 3385, 1, "Ash'alari" },
  [264014] = { "Shadow Protection Potion", 1, 6048, 1, "Kzixx" },
  [264015] = { "Free Action Potion", 1, 5634, 1, "Webbed Mudsnout Gnoll" },
  [264016] = { "Elixir of Lesser Agility", 1, 3390, 1, "Ziz Fizziks" },
  [264017] = { "Lesser Troll's Blood Elixir", 1, 3388, 1, "Short John Mithril" },
  [264018] = { "Elixir of Defense", 1, 8951, 1, "Rizzle Brassbolts" },
  [264019] = { "Draught of Water Breathing", 1, 5996, 1, "Kixxle" },
  [264020] = { "Pearl-handled Dagger", 1, 5540, 1, "Alan Sneeks" },
  [264021] = { "Golden Rod", 1, 11128, 1, "Muggol Breezebeard" },
  [264022] = { "Iridescent Hammer", 1, 5541, 1, "Cowardly Peon" },
  [264023] = { "Silver Skeleton Key", 1, 15869, 1, nil, unsure = true },
  [264024] = { "Heavy Bronze Mace", 1, 3491, 1, "Gorgrash" },
  [264025] = { "Rough Bronze Leggings", 1, 2865, 1, "Ziz Fizziks" },
  [264026] = { "Green Iron Gauntlets", 1, 3485, 1, '"Sea Wolf" MacKinley' },
  [264027] = { "Big Bronze Knife", 1, 3848, 1, '"Plucky" Johnson' },
  [264028] = { "Green Iron Boots", 1, 3484, 1, "Kixxle" },
  [264029] = { "Ornate Spyglass", 1, 5507, 1, "Alan Sneeks" },
  [264030] = { "Explosive Sheep", 1, 4384, 1, "Alyce" },
  [264031] = { "Moonsight Rifle", 1, 4383, 1, "Grembly" },
  [264032] = { "Minor Recombobulator", 1, 4381, 1, "Kzixx" },
  [264033] = { "Practice Lock", 1, 6712, 1, "Gorgrash" },
  [264034] = { "Shadow Goggles", 1, 4373, 1, "Ziz Fizziks" },
  [264035] = { "Gnomish Universal Remote", 1, 7506, 1, "Scooty" },
  [264036] = { "Big Bronze Bomb", 1, 4380, 1, "Razzeric" },
  [264037] = { "Crafted Solid Shot", 1, 8069, 200, "Kixxle" },
  [264038] = { "Heavy Leather Ball", 1, 18662, 1, "Sos'mol" },
  [264039] = { "Fine Leather Pants", 1, 5958, 1, "Alyce" },
  [264040] = { "Herbalist's Gloves", 1, 7349, 1, "Murache" },
  [264041] = { "Dark Leather Tunic", 1, 2317, 1, "Kzixx" },
  [264042] = { "Pilferer's Gloves", 1, 7358, 1, "Kris Legace" },
  [264043] = { "Heavy Quiver", 1, 7371, 1, "Ziz Fizziks" },
  [264044] = { "Dark Leather Shoulders", 1, 4252, 1, "Narkk" },
  [264045] = { "Barbaric Gloves", 1, 4254, 1, "Goblin Pit Boss" },
  [264046] = { "Red Whelp Gloves", 1, 7284, 1, "Kixxle" },
  [264047] = { "Lesser Wizard's Robe", 1, 5766, 1, "Alan Sneeks" },
  [264048] = { "Blue Overalls", 1, 6263, 1, "Alyce" },
  [264049] = { "Azure Silk Hood", 1, 7048, 1, "Cowardly Peon" },
  [264050] = { "Small Silk Pack", 1, 4245, 1, "Kzixx" },
  [264051] = { "Phoenix Pants", 1, 4317, 1, "Bath'rah the Windwatcher" },
  [264052] = { "Red Woolen Boots", 1, 4313, 1, "Ziz Fizziks" },
  [264053] = { "Colorful Kilt", 1, 10048, 1, "Hekshi" },
  [264054] = { "Greater Adept's Robe", 1, 6264, 1, "Magus Tirth" },
  [264055] = { "Spider Silk Slippers", 1, 4321, 1, "Kixxle" },
  [264056] = { "Frost Protection Potion", 2, 6050, 1, nil },
  [264057] = { "Lesser Invisibility Potion", 2, 3823, 1, "Centaur Pariah" },
  [264058] = { "Lesser Stoneshield Potion", 2, 4623, 1, "Mudcrush Durtfeet" },
  [264059] = { "Nature Protection Potion", 2, 6052, 1, "Greta Mosshoof" },
  [264060] = { "Catseye Draught", 2, 10592, 1, nil },
  [264061] = { "Great Rage Potion", 2, 5633, 1, "Dendrite Starblaze" },
  [264062] = { "Mana Potion", 2, 3827, 1, "Spek" },
  [264063] = { "Fire Protection Potion", 2, 6049, 1, "Durganon" },
  [264064] = { "Shadow Oil", 2, 3824, 1, "Mukomonji" },
  [264065] = { "Goblin Rocket Fuel", 2, 9061, 1, "Alchemist Pestlezugg" },
  [264066] = { "Elixir of Agility", 2, 8949, 1, nil },
  [264067] = { "Wildvine Potion", 2, 9144, 1, nil },
  [264069] = { "Inlaid Mithril Cylinder", 2, 9060, 1, "Bibbly F'utzbuckle" },
  [264070] = { "Steel Weapon Chain", 2, 6041, 1, "Ugbert" },
  [264071] = { "Ornate Mithril Shoulders", 2, 7928, 1, "Taronn Redfeather" },
  [264073] = { "Moonsteel Broadsword", 2, 3853, 1, "Meliri" },
  [264074] = { "Golden Scale Coif", 2, 3837, 1, "Spek" },
  [264075] = { "Solid Sharpening Stone", 2, 7964, 1, "Master Smith Burninate" },
  [264077] = { "Truesilver Rod", 2, 11144, 1, "Spigot Operator Luglunket" },
  [264081] = { "Advanced Target Dummy", 2, 4392, 1, "Bibbly F'utzbuckle" },
  [264082] = { "Craftsman's Monocle", 2, 4393, 1, "The Ravenous" },
  [264083] = { "Goblin Land Mine", 2, 4395, 1, "Jessir Moonbow" },
  [264085] = { "Unstable Trigger", 2, 10560, 1, "Narianna" },
  [264086] = { "Flash Bomb", 2, 4852, 1, "Spek" },
  [264087] = { "Fire Goggles", 2, 10500, 1, "Durganon" },
  [264089] = { "Gyromatic Micro-Adjustor", 2, 10498, 1, "Jhordy Lapforge" },
  [264093] = { "Guardian Cloak", 2, 5965, 1, "Azore Aldamort" },
  [264094] = { "Dusky Bracers", 2, 7378, 1, "The Ravenous" },
  [264095] = { "Wild Leather Helmet", 2, 8214, 1, "Ivy Leafrunner" },
  [264097] = { "Quickdraw Quiver", 2, 8217, 1, "Narianna" },
  [264098] = { "Swift Boots", 2, 7391, 1, "Spek" },
  [264099] = { "Nightscape Shoulders", 2, 8192, 1, "Evonice Sootsmoker" },
  [264101] = { "Big Voodoo Robe", 2, 8200, 1, "Yeh'kinya" },
  [264105] = { "Shadoweave Gloves", 2, 10023, 1, "Willow" },
  [264106] = { "Crimson Silk Robe", 2, 7063, 1, "Tabetha" },
  [264107] = { "Shadoweave Robe", 2, 10004, 1, "Eridan Bluewind" },
  [264109] = { "Star Belt", 2, 4329, 1, "Mylentha Riverbend" },
  [264110] = { "Black Mageweave Vest", 2, 9998, 1, "Spek" },
  [264111] = { "Red Mageweave Pants", 2, 10009, 1, "Lookout Captain Lolo Longstriker" },
  [264113] = { "White Bandit Mask", 2, 10008, 1, nil },
  [264116] = { "Potion of Demon Slaying", 3, 9224, 1, nil },
  [264117] = { "Dreamless Sleep Potion", 3, 12190, 1, nil },
  [264118] = { "Greater Fire Protection Potion", 3, 13457, 1, nil },
  [264119] = { "Draught of Detect Demon", 3, 9233, 1, nil },
  [264120] = { "Gift of Arthas", 3, 9088, 1, nil },
  [264121] = { "Flask of Chromatic Resistance", 3, 13513, 1, nil },
  [264122] = { "Limited Invulnerability Potion", 3, 3387, 1, nil },
  [264123] = { "Major Rejuvenation Potion", 3, 18253, 1, nil },
  [264124] = { "Distilled Firewater", 3, 246948, 1, nil },
}
-- name, rep, coin pouch (copper, typical), sealed writ id. Pouches vary
-- (Journeyman about 20-45s, Expert 50s-1g, Artisan about 75s).
AX.WRIT_TIERS = { { "Journeyman", 75, 3000, 262888 }, { "Expert", 125, 7000, 262889 }, { "Artisan", 200, 7500, 262890 } }
local FIRST, LAST = 264011, 264160 -- Forever writ id range: 45 Journeyman, 60 Expert, 45 Artisan
local function TierOf(id)
  return id <= 264055 and 1 or id <= 264115 and 2 or 3
end

-- Writs seen in scans but not listed above: match "Craftsman's Writ: X" to the
-- recipe that makes X.
local byName
local function ProductByName(name)
  if not byName then
    byName = {}
    for _, prof in pairs(AX.RECIPES or {}) do
      for _, rec in pairs(prof.recipes) do
        local key = rec[1]:lower()
        if not byName[key] or rec[2] < byName[key] then
          byName[key] = rec[2]
        end
      end
    end
  end
  return byName[name:lower()]
end

function AX.WritList()
  local list = {}
  for id, w in pairs(AX.WRITS) do
    list[id] = w
  end
  for id, it in pairs(AX.db.items or {}) do
    local what = not list[id] and type(it) == "table" and it.n and it.n:match("^Craftsman's Writ: (.+)$")
    if what and id >= FIRST and id <= LAST then
      local pid = ProductByName(what)
      if pid then
        list[id] = { what, TierOf(id), pid, 1, nil, found = true }
      end
    end
  end
  return list
end

-- One row per writ (and one per Sealed Writ): writ ask (0 if you hold one),
-- cheapest fill, coin pouch, net cost per reputation.
function AX.WritRows()
  local mine, alts = AX.KnownSets()
  local held = AX.Holdings()
  local function Have(id)
    local h = held[id]
    return h and (h.bags + h.bank + h.mail) or 0
  end
  local rows, tierFills = {}, { {}, {}, {} }
  for id, w in pairs(AX.WritList()) do
    local tier = AX.WRIT_TIERS[w[2]]
    local e = {
      id = id,
      name = "Craftsman's Writ: " .. w[1],
      item = w[3],
      qty = w[4],
      customer = w[5],
      unsure = w.unsure,
      found = w.found,
      tier = w[2],
      tierName = tier[1],
      rep = tier[2],
      coin = tier[3],
    }
    local tiers, src = AX.Current(id)
    e.now, e.src = tiers[1] and tiers[1][1], src
    local listed = 0
    for _, t in ipairs(tiers) do
      listed = listed + t[2]
    end
    e.listed = e.now and listed < math.huge and listed or (e.now and nil or 0)
    e.have = Have(id)
    e.writCost = e.have > 0 and 0 or e.now
    e.fillInfo = AX.CheapestFill(w[3], w[4], 0, nil, mine, alts)
    e.itemHave = Have(w[3])
    e.needs = ("%s%s"):format(w[4] > 1 and (w[4] .. "x ") or "", w[1])
    if e.fillInfo.ok then
      e.fill = e.fillInfo.cost
      if not e.unsure then
        table.insert(tierFills[w[2]], e.fill)
      end
      if e.writCost then
        e.total = e.writCost + e.fill
        e.net = e.total - e.coin
        e.perRep = e.net / e.rep * 100
      end
    end
    rows[#rows + 1] = e
  end
  -- Sealed Writs open into a random order of their tier: priced with the
  -- average fill of the priced writs of that tier.
  for t, tier in ipairs(AX.WRIT_TIERS) do
    local id = tier[4]
    local e = {
      id = id,
      name = "Sealed " .. tier[1] .. "'s Writ",
      sealed = true,
      tier = t,
      tierName = tier[1],
      rep = tier[2],
      coin = tier[3],
      needs = "random " .. tier[1] .. " order",
    }
    local tiers, src = AX.Current(id)
    e.now, e.src = tiers[1] and tiers[1][1], src
    local listed = 0
    for _, x in ipairs(tiers) do
      listed = listed + x[2]
    end
    e.listed = e.now and listed < math.huge and listed or (e.now and nil or 0)
    e.have = Have(id)
    e.writCost = e.have > 0 and 0 or e.now
    local f = tierFills[t]
    if #f > 0 then
      local sum = 0
      for _, v in ipairs(f) do
        sum = sum + v
      end
      e.fill, e.fillCount = sum / #f, #f
      if e.writCost then
        e.total = e.writCost + e.fill
        e.net = e.total - e.coin
        e.perRep = e.net / e.rep * 100
      end
    end
    rows[#rows + 1] = e
  end
  -- priced first, cheapest reputation first
  table.sort(rows, function(a, b)
    local ka, kb = a.perRep or math.huge, b.perRep or math.huge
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
  { "Writ", 214, "LEFT", "name" },
  { "Tier", 70, "LEFT", "tier" },
  { "Writ price", 76, nil, "now" },
  { "Listed", 44, nil, "listed" },
  { "Needs", 144, "LEFT", "needs" },
  { "Fill cost", 76, nil, "fill" },
  { "Total", 76, nil, "total" },
  { "Coin", 64, nil, "coin" },
  { "Rep", 36, nil, "rep" },
  { "Per 100 rep", 78, nil, "perRep" },
}

local open = {}
AX.writOpen = open -- expanded writs (tests open one)
local filter = false -- only writs you hold or can buy

local function HowText(f, qty)
  local parts = {}
  local b = f.buy
  if b.ok then
    parts[#parts + 1] = (f.how == "buy" and "|cff66ff66" or "|cffcccccc") .. "buy " .. M(b.cost) .. "|r"
  elseif b.short and b.short < qty then
    parts[#parts + 1] = ("|cffff6666only %d listed|r"):format(qty - b.short)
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

local function CreateWrits(parent, top)
  local p = K.Panel(parent)
  p.boxes = K.Boxes(p, top, { "Writs listed", "Cheapest rep", "Best writ", "Writs you hold" })
  p.title = K.Title(p, top - 70, "")
  p.filterBtn = U.Button(p, "Buyable only", 96, function()
    filter = not filter
    AX.RefreshCrafts()
  end, 20)
  p.filterBtn:SetPoint("TOPRIGHT", -U.PAD - 104 - 104, top - 68)
  p.watchBtn = U.Button(p, "Watch writs", 100, function()
    local n = 0
    local function add(id)
      if not AX.db.watch[id] then
        AX.db.watch[id] = true
        n = n + 1
      end
    end
    for id, w in pairs(AX.WritList()) do
      add(id)
      add(w[3])
    end
    for _, t in ipairs(AX.WRIT_TIERS) do
      add(t[4])
    end
    AX.Print(
      ("%d writ items added to the watchlist. A watch scan at the auction house prices them (paced, one search at a time)."):format(n)
    )
  end, 20)
  p.watchBtn:SetPoint("TOPRIGHT", -U.PAD - 104, top - 68)
  p.watchBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Watch writs")
    GameTooltip:AddLine(
      "Adds every known writ, the items they ask for and the Sealed Writs to your watchlist, so a "
        .. "watch scan prices them between full scans. Nothing runs until you start a scan.",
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
      if open[e.id] and e.fillInfo and e.fillInfo.ok then
        local mats = {}
        for _, m in ipairs(e.fillInfo.mats) do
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
      return AX.Print("open the writs you want (click them), then Shop open.")
    end
    AX.StockUp(rows, true)
    AX.OpenTab("cart")
  end, 20)
  shop:SetPoint("TOPRIGHT", -U.PAD, top - 68)
  local n = U.Fit(18, ROW)
  p.tbl = K.Table(p, top - 92, COLS, n)
  p.tbl.pick = "writs"
  p.tbl.click = function(e, button)
    if button ~= "LeftButton" then
      return
    end
    if e.writ then
      open[e.id] = not open[e.id]
      AX.RefreshCrafts()
      return true
    end
  end
  K.Scrolls(p, p.tbl)
  K.Foot(
    p,
    top - 92 - 22 - n * ROW - 8,
    "Craftsman's Writs drop from mobs and chests and sell on the AH; each asks "
      .. "for one item, delivered to its customer. Click a writ: buy the item or craft it (recipes you or an alt know; "
      .. "green = cheapest). Total = writ (free if you hold it) + fill; Net = Total - typical coin pouch; Per 100 rep = "
      .. "Net per 100 supply reputation (ACA). Writs pay no Merchant's Favor. Sealed Writs use the average fill of their "
      .. "tier. Shop open adds the writ and its fill to the plan. Buy by hand."
  )
  return p
end

local function RefreshWrits(p)
  local rows = AX.Cached("writs", AX.WritRows)
  p.rows = rows
  p.filterBtn:SetBackdropBorderColor(unpack(filter and U.ACCENT or U.EDGE))
  local listed, best, cheapest, held = 0, nil, nil, 0
  for _, e in ipairs(rows) do
    if e.now and not e.sealed then
      listed = listed + 1
      if not cheapest or e.now < cheapest.now then
        cheapest = e
      end
    end
    if e.perRep and not e.sealed and (not best or e.perRep < best.perRep) then
      best = e
    end
    if not e.sealed then
      held = held + e.have
    end
  end
  p.boxes[1].value:SetText(listed .. " of " .. (#rows - #AX.WRIT_TIERS))
  p.boxes[1].note:SetText(cheapest and ("cheapest " .. AX.Money(math.floor(cheapest.now + 0.5))) or "")
  p.boxes[2].value:SetText(best and SM(best.perRep) or "-")
  p.boxes[2].note:SetText(best and "per 100 rep" or "")
  p.boxes[3].value:SetText(best and best.name:gsub("^Craftsman's Writ: ", "") or "-")
  p.boxes[3].note:SetText(best and ("%s net, %d rep"):format(SM(best.net), best.rep) or "")
  p.boxes[4].value:SetText(tostring(held))
  p.title:SetText(("Craftsman's Writs  |cff999999%d writs; cheapest reputation first|r"):format(#rows - #AX.WRIT_TIERS))
  local list = {}
  for _, e in ipairs(AX.SortRows(rows, p.tbl.s)) do
    if not filter or e.now or e.have > 0 then
      e.writ, e.open = not e.sealed or nil, open[e.id] or nil
      list[#list + 1] = e
      if open[e.id] and not e.sealed then
        list[#list + 1] = {
          id = e.item,
          parent = e.id,
          cartQty = e.qty,
          child = true,
          fillOf = e,
          spell = e.fillInfo.how == "craft" and e.fillInfo.craft.spell or nil,
        }
        list[#list + 1] = { child = true, name = "Turn in: " .. (e.customer or "customer not listed yet (see the writ)") }
      end
    end
  end
  K.Fill(p.tbl, list, function(e)
    if e.fillOf then
      local w = e.fillOf
      local name = ("%dx %s"):format(w.qty, Name(e))
        .. (w.unsure and " |cffff9933(item unsure)|r" or "")
        .. (w.itemHave > 0 and (" |cff66ccff(have " .. w.itemHave .. ")|r") or "")
      return {
        "|cff66ff66" .. name .. "|r",
        "",
        "",
        N(w.fillInfo.buy.listed),
        HowText(w.fillInfo, w.qty),
        w.fillInfo.ok and M(w.fillInfo.cost) or DASH,
        "",
        "",
        "",
        "",
      }
    end
    if not e.tierName then
      return { "|cffcccccc" .. e.name .. "|r" }
    end
    local mark = e.sealed and "  " or (open[e.id] and "|cffffd100-|r " or "|cffffd100+|r ")
    local tier = ({ "|cff1eff00", "|cff0070dd", "|cffa335ee" })[e.tier] .. e.tierName .. "|r"
    local title = e.sealed and e.name or e.name:gsub("^Craftsman's Writ: ", "")
    return {
      mark .. title .. (e.have > 0 and (" |cff66ccff(have " .. e.have .. ")|r") or "") .. (e.found and " |cff999999(seen)|r" or ""),
      tier,
      e.now and (M(e.now) .. (e.src == "TSM" and " |cff66ccffT|r" or "")) or "|cff777777not listed|r",
      e.now and N(e.listed) or "",
      e.sealed and ("|cff999999" .. e.needs .. "|r") or e.needs,
      e.fill and (M(e.fill) .. (e.sealed and " |cff999999avg|r" or "")) or DASH,
      M(e.total),
      "~" .. M(e.coin),
      tostring(e.rep),
      e.perRep and (e.perRep < 0 and SM(e.perRep) or ("|cffffd100" .. M(e.perRep) .. "|r")) or DASH,
    }
  end, true)
end

AX.PANELS[#AX.PANELS + 1] = { key = "writs", label = "Writs", create = CreateWrits, refresh = RefreshWrits }
