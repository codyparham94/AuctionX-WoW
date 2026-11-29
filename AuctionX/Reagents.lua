-- Profession window: each reagent's unit price on the auction house and at a
-- vendor, the cheaper one in green. Read-only, display only.
local _, AX = ...

local GREEN, GREY = "|cff66ff66", "|cff999999"

-- Text for one reagent: "AH 1s 20c  vendor 50c", cheaper source in green.
function AX.ReagentPriceText(id)
  if not id then
    return ""
  end
  local tiers = AX.Current(id)
  local ah = tiers[1] and tiers[1][1] or AX.Usual(id)
  local vendor = AX.VendorPrice(id)
  if not ah and not vendor then
    return GREY .. "no price yet|r"
  end
  local function Part(label, v, best)
    if not v then
      return nil
    end
    return (best and GREEN or GREY) .. label .. " " .. AX.Money(math.floor(v + 0.5)) .. "|r"
  end
  local ahBest = ah and (not vendor or ah < vendor)
  local parts = {}
  parts[#parts + 1] = Part("AH", ah, ahBest)
  parts[#parts + 1] = Part("vendor", vendor, not ahBest)
  return table.concat(parts, "  ")
end

local function Label(slot)
  if not slot.axPrice then
    slot.axPrice = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    slot.axPrice:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 44, 14)
    slot.axPrice:SetJustifyH("LEFT")
  end
  return slot.axPrice
end

-- Modern profession window (ProfessionsFrame): one line under each reagent slot.
local function UpdateModern(form)
  for _, slots in pairs(form.reagentSlots or {}) do
    for _, slot in ipairs(slots) do
      local sch = slot.GetReagentSlotSchematic and slot:GetReagentSlotSchematic()
      local first = sch and sch.reagents and sch.reagents[1]
      Label(slot):SetText(first and first.itemID and AX.ReagentPriceText(first.itemID) or "")
    end
  end
end

-- Classic window (TradeSkillFrame): reagent buttons TradeSkillReagent1..8.
local function UpdateClassic(index)
  if not (index and GetTradeSkillNumReagents) then
    return
  end
  for j = 1, 8 do
    local b = _G["TradeSkillReagent" .. j]
    if b then
      local id = j <= GetTradeSkillNumReagents(index) and GetTradeSkillReagentItemLink(index, j)
      id = id and tonumber(id:match("item:(%d+)"))
      Label(b):SetText(id and AX.ReagentPriceText(id) or "")
    end
  end
end

local hookedModern, hookedClassic
local function Hook()
  local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
  if form and not hookedModern and form.Init then
    hookedModern = true
    hooksecurefunc(form, "Init", function(self)
      pcall(UpdateModern, self)
    end)
    pcall(UpdateModern, form)
  end
  if TradeSkillFrame_SetSelection and not hookedClassic then
    hookedClassic = true
    hooksecurefunc("TradeSkillFrame_SetSelection", function(i)
      pcall(UpdateClassic, i)
    end)
  end
end

AX.On("TRADE_SKILL_SHOW", function()
  C_Timer.After(0.2, Hook)
end)
