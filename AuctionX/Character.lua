-- AuctionX character snapshot: gold, skills, known recipes, bag and bank counts.
local _, AX = ...

local function ReadSkills()
  local out = {}
  if GetProfessions then
    for _, slot in pairs({ GetProfessions() }) do
      local name, _, rank, max = GetProfessionInfo(slot)
      if name then
        out[name] = { r = rank, m = max }
      end
    end
  end
  if not next(out) and GetNumSkillLines then
    local header = ""
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, max = GetSkillLineInfo(i)
      if isHeader then
        header = name or ""
      elseif name then
        out[name] = { r = rank, m = max, h = header }
      end
    end
  end
  return out
end

-- Bag ids from Enum.BagIndex: carried bags, or anything named *Bank*.
local function BagIds(bank)
  local ids = {}
  if Enum and Enum.BagIndex then
    for name, id in pairs(Enum.BagIndex) do
      local isBank = name:find("Bank") ~= nil
      local isBag = name == "Backpack" or name == "ReagentBag" or name:find("^Bag_") ~= nil
      if (bank and isBank) or (not bank and isBag) then
        ids[#ids + 1] = id
      end
    end
  else
    local bags = NUM_BAG_SLOTS or 4
    if bank then
      ids[1] = -1
      for b = bags + 1, bags + (NUM_BANKBAGSLOTS or 7) do
        ids[#ids + 1] = b
      end
    else
      for b = 0, bags do
        ids[#ids + 1] = b
      end
    end
  end
  return ids
end

local function CountBags(bank)
  local counts = {}
  for _, bag in ipairs(BagIds(bank)) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID then
        counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
        if info.hyperlink then
          AX.NoteItem(info.itemID, info.hyperlink:match("%[(.-)%]"), info.quality)
        end
      end
    end
  end
  return counts
end

-- Blizzard statistics about gold and auctions, by name (ids differ between
-- clients). Values are the game's own strings (money with coin icons).
local STAT_WORDS = { "gold", "money", "auction", "vendor", "postage", "travel", "barber", "respec", "quest reward", "looted" }
local function ReadStats()
  if not (GetStatisticsCategoryList and GetCategoryNumAchievements and GetStatistic) then
    return
  end
  local out = {}
  for _, cat in ipairs(GetStatisticsCategoryList() or {}) do
    for i = 1, GetCategoryNumAchievements(cat) or 0 do
      local id, name = GetAchievementInfo(cat, i)
      local lname = name and name:lower() or ""
      for _, w in ipairs(STAT_WORDS) do
        if lname:find(w, 1, true) then
          local v = GetStatistic(id)
          if v and v ~= "" and v ~= "--" and v ~= "0" then
            out[name] = v
          end
          break
        end
      end
    end
  end
  return out
end
function AX.ReadStats()
  local ok, stats = pcall(ReadStats)
  if ok and stats then
    AX.Char().stats, AX.Char().statsAt = stats, time()
  end
end

-- Account gold per day (the last total seen that day), for change over time.
local function LogGold()
  local total = 0
  for _, c in pairs(AX.db.chars) do
    total = total + (c.gold or 0)
  end
  AX.db.goldLog = AX.db.goldLog or {}
  AX.db.goldLog[date("%Y-%m-%d")] = total
end

local function Snapshot(logout)
  if not AX.db then
    return
  end
  local c = AX.Char()
  local _, class = UnitClass("player")
  c.house = AX.HouseKey()
  c.class = class
  c.level = UnitLevel("player")
  if not logout then
    c.gold = GetMoney()
  end -- GetMoney reads 0 while logging out
  c.skills = ReadSkills()
  c.bags = CountBags(false)
  c.t = time()
  if not logout then
    LogGold()
  end
end

AX.Snapshot = Snapshot

local pending = false
local function SnapshotSoon()
  if pending then
    return
  end
  pending = true
  C_Timer.After(2, function()
    pending = false
    Snapshot()
  end)
end

AX.On("PLAYER_ENTERING_WORLD", SnapshotSoon)
AX.On("PLAYER_ENTERING_WORLD", function()
  C_Timer.After(5, AX.ReadStats)
end)
AX.On("PLAYER_MONEY", SnapshotSoon)
AX.On("BAG_UPDATE_DELAYED", SnapshotSoon)
AX.On("SKILL_LINES_CHANGED", SnapshotSoon)
AX.On("PLAYER_LOGOUT", function()
  Snapshot(true)
end)

local bankOpen = false
local function ReadBank()
  if not bankOpen then
    return
  end
  local c = AX.Char()
  c.bank, c.bankAt = CountBags(true), time()
end
AX.On("BANKFRAME_OPENED", function()
  bankOpen = true
  ReadBank()
end)
AX.On("BANKFRAME_CLOSED", function()
  ReadBank()
  bankOpen = false
end)
AX.On("PLAYERBANKSLOTS_CHANGED", ReadBank)

---------------------------------------------------------------------------
-- Recipes: read when a profession window opens. Stored per profession as
-- key -> { name, out = item id, n = made per craft, r = "id:qty,...", d = difficulty }.
-- Merged, not replaced: classic windows only list what the filters show.
---------------------------------------------------------------------------
local function Link2Id(link)
  return link and tonumber(link:match("item:(%d+)"))
end

local function ReadModern()
  local T = C_TradeSkillUI
  if
    (T.IsTradeSkillLinked and T.IsTradeSkillLinked())
    or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
    or (T.IsNPCCrafting and T.IsNPCCrafting())
  then
    return
  end
  local base = T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
  local prof = base and base.professionName
  if not prof or prof == "" then
    prof = base and base.parentProfessionName
  end
  if (not prof or prof == "") and GetTradeSkillLine then
    prof = GetTradeSkillLine()
  end
  if not prof or prof == "" or prof == "UNKNOWN" then
    return
  end
  local list = {}
  for _, rid in ipairs(T.GetAllRecipeIDs() or {}) do
    local info = T.GetRecipeInfo(rid)
    if info and info.learned then
      local sch = T.GetRecipeSchematic(rid, false)
      local reagents = {}
      for _, slot in ipairs(sch and sch.reagentSlotSchematics or {}) do
        local first = slot.reagents and slot.reagents[1]
        local basic = not Enum.CraftingReagentType or slot.reagentType == Enum.CraftingReagentType.Basic
        if basic and first and first.itemID then
          reagents[#reagents + 1] = first.itemID .. ":" .. (slot.quantityRequired or 1)
        end
      end
      list[rid] = {
        name = info.name,
        out = sch and sch.outputItemID,
        n = sch and ((sch.quantityMin or 1) + (sch.quantityMax or 1)) / 2 or 1,
        r = table.concat(reagents, ","),
        d = info.relativeDifficulty,
      }
    end
  end
  return prof, list
end

-- Classic-style API, for both trade skills and crafts (Enchanting on old clients).
local function ReadClassic(api)
  local prof = api.line and api.line()
  if not prof or prof == "UNKNOWN" then
    return
  end
  local list = {}
  for i = 1, api.num() do
    local name, kind = api.info(i)
    if name and kind ~= "header" and kind ~= "subheader" then
      local reagents = {}
      for j = 1, api.numReagents(i) do
        local id = Link2Id(api.reagentLink(i, j))
        local qty = select(3, api.reagentInfo(i, j))
        if id then
          reagents[#reagents + 1] = id .. ":" .. (qty or 1)
        end
      end
      local lo, hi = 1, 1
      if api.numMade then
        lo, hi = api.numMade(i)
      end
      list[name] = {
        name = name,
        out = Link2Id(api.itemLink and api.itemLink(i)),
        n = ((lo or 1) + (hi or 1)) / 2,
        r = table.concat(reagents, ","),
        d = kind,
      }
    end
  end
  return prof, list
end

local TRADE = {
  line = GetTradeSkillLine,
  num = GetNumTradeSkills,
  info = GetTradeSkillInfo,
  numReagents = GetTradeSkillNumReagents,
  reagentLink = GetTradeSkillReagentItemLink,
  reagentInfo = GetTradeSkillReagentInfo,
  itemLink = GetTradeSkillItemLink,
  numMade = GetTradeSkillNumMade,
}
local CRAFT = {
  line = GetCraftDisplaySkillLine,
  num = GetNumCrafts,
  info = GetCraftInfo and function(i)
    local n, _, kind = GetCraftInfo(i)
    return n, kind
  end,
  numReagents = GetCraftNumReagents,
  reagentLink = GetCraftReagentItemLink,
  reagentInfo = GetCraftReagentInfo,
  itemLink = GetCraftItemLink,
}

local function Merge(prof, list)
  if not prof or not list then
    return
  end
  local c = AX.Char()
  c.recipes = c.recipes or {}
  local into = c.recipes[prof] or {}
  c.recipes[prof] = into
  for k, r in pairs(list) do
    into[k] = r
    if r.out then
      AX.NoteItem(r.out)
    end
  end
end

local function ReadRecipes(useCraft)
  if useCraft then
    if CRAFT.num then
      Merge(ReadClassic(CRAFT))
    end
  elseif C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeSchematic then
    Merge(ReadModern())
  elseif TRADE.num then
    Merge(ReadClassic(TRADE))
  end
end

local queued = {}
local function Soon(useCraft)
  return function()
    if queued[useCraft] then
      return
    end
    queued[useCraft] = true
    C_Timer.After(1, function()
      queued[useCraft] = false
      pcall(ReadRecipes, useCraft)
    end)
  end
end
AX.On("TRADE_SKILL_SHOW", Soon(false))
AX.On("TRADE_SKILL_LIST_UPDATE", Soon(false))
AX.On("TRADE_SKILL_UPDATE", Soon(false))
AX.On("CRAFT_SHOW", Soon(true))
AX.On("CRAFT_UPDATE", Soon(true))
