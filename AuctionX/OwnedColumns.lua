-- AuctionX OwnedColumns: changes the columns of the auction house's own
-- Auctions tab (your listings). Bid Price is gone; next to Buyout Price come
--   Market  TSM market value per unit (else your usual price),
--   Gap     how far your unit price sits above (+) or below (-) the lowest
--           listing of someone else, from your latest search when it is under
--           2 hours old, else TSM's lowest buyout (which may be your own),
--   Total   quantity x unit buyout: what the whole listing sells for.
-- Read only: it sends no auction house queries.
local _, AX = ...

local FRESH = 2 * 3600

local function Commodity(info)
  local ki = C_AuctionHouse.GetItemKeyInfo and info.itemKey and C_AuctionHouse.GetItemKeyInfo(info.itemKey)
  if ki then
    return ki.isCommodity
  end
  -- not cached yet: stackable items are commodities
  local id = info.itemKey and info.itemKey.itemID
  local stack = id and select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
  return (stack or 1) > 1
end

-- Lowest unit price listed by someone else, and where it came from.
function AX.LowestOther(id, now)
  local l = AX.latest[id]
  if l and (now or time()) - l.t < FRESH then
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
  local mn = AX.TSM("dbminbuyout", id)
  if mn then
    return mn, "TSM"
  end
  if l then
    for _, t in ipairs(AX.Decode(l.s)) do
      if t[2] - (t[3] or 0) > 0 then
        return t[1], "scan"
      end
    end
  end
end

-- Figures for one row of the Auctions tab (an OwnedAuctionInfo).
-- commodity: per-unit buyout (nil = work it out). Returns a table.
function AX.OwnedFigures(info, commodity)
  local id = info.itemKey and info.itemKey.itemID
  local q, b = info.quantity or 1, info.buyoutAmount
  if commodity == nil then
    commodity = Commodity(info)
  end
  local r = { id = id, q = q }
  if b then
    -- the game shows commodities per unit and other items per auction
    r.unit = (commodity or q <= 1) and b or b / q
    r.total = (commodity and q > 1) and b * q or b
  end
  if id then
    r.market = AX.TSM("dbmarket", id) or AX.Usual(id)
    r.lowest, r.from = AX.LowestOther(id)
  end
  if r.unit and r.lowest and r.lowest > 0 then
    r.gap = (r.unit - r.lowest) / r.lowest * 100
  end
  return r
end

function AX.GapText(gap)
  if not gap then
    return "|cff555555-|r"
  end
  local pct = math.floor(math.abs(gap) + 0.5)
  if pct == 0 then
    return "|cff66ff660%|r"
  end
  return gap > 0 and ("|cffff6666+%d%%|r"):format(pct) or ("|cff66ff66-%d%%|r"):format(pct)
end

local function MoneyText(c)
  if not c then
    return "|cff555555-|r"
  end
  c = math.floor(c + 0.5)
  return GetMoneyString and GetMoneyString(c, true) or AX.Money(c)
end

---------------------------------------------------------------------------
-- Cells (template in OwnedColumns.xml): kind is "market", "gap" or "total".
---------------------------------------------------------------------------
AuctionXOwnedCellMixin = {}

function AuctionXOwnedCellMixin:Init(_, kind)
  self.kind = kind
end

function AuctionXOwnedCellMixin:Populate(rowData)
  local ok, r = pcall(AX.OwnedFigures, rowData)
  if not ok then
    self.Text:SetText("")
    return
  end
  local sold = Enum.AuctionStatus and rowData.status == Enum.AuctionStatus.Sold
  self.Text:SetFontObject(sold and Number13FontGray or Number13FontWhite)
  if self.kind == "gap" then
    self.Text:SetText(sold and "" or AX.GapText(r.gap))
  else
    self.Text:SetText(MoneyText(self.kind == "market" and r.market or r.total))
  end
end

---------------------------------------------------------------------------
-- The layout: Item | Buyout Price | Market | Gap | Total | time left.
---------------------------------------------------------------------------
local function Build(owner, list, tb)
  local S = Enum.AuctionHouseSortOrder
  tb:SetColumnHeaderOverlap(2)
  tb:SetHeaderContainer(list:GetHeaderContainer())
  tb:AddFillColumn(owner, 0, 1.0, 10, 0, S.Name, "AuctionHouseTableCellAuctionsItemDisplayTemplate")
  tb:AddFixedWidthColumn(owner, 0, 120, 10, 0, S.Buyout, "AuctionHouseTableCellAllAuctionsBuyoutTemplate")
  tb:AddUnsortableFixedWidthColumn(owner, 0, 110, 10, 0, "Market", "AuctionXOwnedCellTemplate", "market")
  tb:AddUnsortableFixedWidthColumn(owner, 0, 60, 6, 0, "Gap", "AuctionXOwnedCellTemplate", "gap")
  tb:AddUnsortableFixedWidthColumn(owner, 0, 120, 10, 0, "Total", "AuctionXOwnedCellTemplate", "total")
  tb:AddFixedWidthColumn(owner, 0, 50, 0, 10, S.TimeRemaining, "AuctionHouseTableCellTimeLeftTemplate")
end

local function Layout(owner, list)
  return function(tb)
    local ok, err = pcall(Build, owner, list, tb)
    if not ok then -- fall back to the game's own columns
      AX.Print("could not change the Auctions tab columns: " .. tostring(err))
      tb:Reset()
      AuctionHouseTableBuilder.GetAllAuctionsLayout(owner, list)(tb)
    end
  end
end

local installed
function AX.InstallOwnedColumns()
  local af = type(AuctionHouseFrame) == "table" and AuctionHouseFrame.AuctionsFrame
  local list = type(af) == "table" and af.AllAuctionsList
  if installed or type(list) ~= "table" or not (list.SetTableBuilderLayout and list.GetHeaderContainer) then
    return installed
  end
  local tb = list.tableBuilder
  if tb and not (tb.AddUnsortableFixedWidthColumn and tb.AddFixedWidthColumn) then
    return false -- a different auction house UI: leave it alone
  end
  installed = true
  list:SetTableBuilderLayout(Layout(af, list))
  return true
end

AX.On("AUCTION_HOUSE_SHOW", function()
  local ok, err = pcall(AX.InstallOwnedColumns)
  if not ok then
    AX.Print("could not change the Auctions tab columns: " .. tostring(err))
  end
end)
