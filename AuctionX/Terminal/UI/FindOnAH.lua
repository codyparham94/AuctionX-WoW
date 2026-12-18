-- AuctionX: open an item at the Auction House (was the Deals page's FindOnAH; the Deals
-- page was removed 2026-12-18). Used by the Disenchanting, Darkmoon, Loot and Looter pages.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal

-- Open the item at the Auction House, when it's open: straight to its buy view (one
-- query), or by typing it into the search when that can't be done.
function FI:FindOnAH(itemID, dealPrice)
  local name, loading = FI:ItemName(itemID)
  if loading then
    FI:Print("Still loading that item's name. Try again in a moment.")
    return false
  end
  local ok = false
  local AHF = _G.AuctionHouseFrame
  local CA = _G.C_AuctionHouse
  if AHF and AHF:IsShown() then
    -- fast: the item's own buy view by its key, skipping search -> click -> second query
    local method = "none"
    if AHF.SelectBrowseResult and CA and CA.MakeItemKey then
      ok = pcall(function()
        if AHF.SetDisplayMode and AuctionHouseFrameDisplayMode then AHF:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
        AHF:SelectBrowseResult({ itemKey = CA.MakeItemKey(itemID), minPrice = dealPrice or 0 })
      end)
      if ok then method = "SelectBrowseResult" end
    end
    if not ok and AHF.SearchBar and AHF.SearchBar.SearchBox then
      ok = pcall(function()
        if AHF.SetDisplayMode and AuctionHouseFrameDisplayMode then AHF:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
        AHF.SearchBar.SearchBox:SetText(name)
        AHF.SearchBar:StartSearch()
      end)
      if ok then method = "SearchBar" end
    end
    if FI.Log then
      FI:Log("FIND", "JUMP id=%s name=%s price=%s method=%s ok=%s",
        tostring(itemID), tostring(name), dealPrice and FI.Money(dealPrice) or "-", method, tostring(ok))
    end
  elseif _G.AuctionFrame and _G.AuctionFrame:IsShown() and _G.BrowseName then
    ok = pcall(function()
      BrowseName:SetText(name)
      AuctionFrameBrowse_Search()
    end)
  end
  if not ok then FI:Print("Open the Auction House to jump to %s.", name) end
  return ok
end
