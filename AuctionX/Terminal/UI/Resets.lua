-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: the Deals tab's Resets view. Thin markets that could be bought
-- out and relisted higher (Resets.lua finds them during each full scan).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local D = FI.DealsTab
local W = FI.Widgets
local C = FI.colors

D.resetSpend, D.resetDays = "Any", "7 days"
D.resetSort = { sort = "profit", dir = -1 }
local ROWS, ROW_H = 40, 30
local COLS = {
  { key = "units", label = "Buy", r = -620 },
  { key = "top", label = "Up to", r = -526 },
  { key = "cost", label = "Cost", r = -424 },
  { key = "relist", label = "Relist at", r = -322 },
  { key = "profit", label = "Est. profit", r = -206 },
  { key = "days", label = "Sells back", r = -100 },
  { key = "sold", label = "Sold/Day", r = -16 },
}
local NAME_RIGHT = -710
local MONEY = { top = W.MoneyColumn(), cost = W.MoneyColumn(), relist = W.MoneyColumn(), profit = W.MoneyColumn() }
local SPEND = { Any = math.huge, ["10g"] = 100000, ["50g"] = 500000, ["200g"] = 2000000, ["1000g"] = 10000000 }
local DAYS = { Any = math.huge, ["1 day"] = 1, ["3 days"] = 3, ["7 days"] = 7 }
local SORT_GET = {
  name = function(x) return x.name end,
  sold = function(x) return x.soldPerDay end,
}

local function setColor(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function perDay(n)
  if not n then return "-" end
  if n < 10 then return (("%.1f"):format(n):gsub("%.0$", "")) end
  return FI.Number(n)
end
local function daysText(d)
  if not d then return "?" end
  if d < 1 then return "< 1 day" end
  return ("~%s day%s"):format(d < 10 and (("%.1f"):format(d):gsub("%.0$", "")) or FI.Number(d), d < 1.5 and "" or "s")
end

local function makeRow(parent)
  local r = CreateFrame("Button", nil, parent)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local line = W.Tex(r, C.border, 0.6, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20)
  r.icon:SetPoint("LEFT", 12, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = W.Text(r, 12, C.text)
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", NAME_RIGHT, 0)
  r.cells = {}
  for _, col in ipairs(COLS) do
    if MONEY[col.key] then
      r.cells[col.key] = W.MoneyCell(r, col.r, MONEY[col.key])
    else
      local fs = W.Text(r, W.SIZE.cell, C.text, true)
      fs:SetPoint("RIGHT", r, "RIGHT", col.r, 0)
      fs:SetJustifyH("RIGHT")
      r.cells[col.key] = fs
    end
  end
  r:SetScript("OnEnter", function(self)
    local x = self.row
    if not x then return end
    local m = C.soft
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetItemByID(x.id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Reset: buy it out, relist higher", 1, 0.82, 0)
    GameTooltip:AddDoubleLine(("Buy every listing under %s"):format(FI.Coins(math.floor(x.fair * FI.Resets.BUY_UNDER))),
      ("%s for %s"):format(FI.Number(x.units), FI.Coins(x.cost)), m[1], m[2], m[3], 1, 1, 1)
    if x.wall then
      GameTooltip:AddDoubleLine("Then the cheapest left", FI.Coins(x.wall), m[1], m[2], m[3], 1, 1, 1)
    else
      GameTooltip:AddDoubleLine("Then the cheapest left", "none: you set the price", m[1], m[2], m[3], 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("Relist at", FI.Coins(x.relist) .. " each", m[1], m[2], m[3], 1, 1, 1)
    if x.profit then
      local pc = x.profit > 0 and C.up or C.down
      GameTooltip:AddDoubleLine(("Est. profit in %d days"):format(FI.Resets.HORIZON), (x.profit > 0 and "+" or "") .. FI.Coins(math.floor(x.profit + 0.5)), m[1], m[2], m[3], pc[1], pc[2], pc[3])
    else
      GameTooltip:AddDoubleLine("Est. profit", "? (no sales seen yet)", m[1], m[2], m[3], C.muted[1], C.muted[2], C.muted[3])
    end
    GameTooltip:AddDoubleLine("Best case, if every unit sells", "+" .. FI.Coins(math.floor(x.best + 0.5)), m[1], m[2], m[3], 1, 1, 1)
    local dep = x.deposit
    if dep then
      GameTooltip:AddDoubleLine("Deposit to relist them all", FI.Coins(dep * x.units) .. " (back as they sell)", m[1], m[2], m[3], 1, 1, 1)
      GameTooltip:AddLine("|cffe8b84aLost on any that expire unsold: relisting slow sellers costs it again each time.|r", 1, 1, 1, true)
    else
      GameTooltip:AddLine("|cff9e998fDeposit: known once you've posted something with AuctionX watching (it's back when they sell, lost if they expire).|r", 1, 1, 1, true)
    end
    GameTooltip:AddDoubleLine("Sold a day (est.)", perDay(x.soldPerDay), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddDoubleLine("Listed in total", FI.Number(x.listed), m[1], m[2], m[3], 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(("|cff9e998fEst. profit: what sells back in %d days at its est. sales a day, after the %s cut, minus deposits lost relisting the rest daily; units left over count at what they cost. Relist price: its usual 14-day price, or just under the cheapest listing left. Est. sold can still count cancelled listings, so selling back can take longer than shown. Others may relist cheap: only spend what you can hold.|r"):format(FI.Resets.HORIZON, FI:CutText()), 1, 1, 1, true)
    GameTooltip:AddLine("|cff9e998fClick: find it on the AH. Right-click: its profile.|r")
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:SetScript("OnClick", function(self, button)
    local x = self.row
    if not x then return end
    if IsModifiedClick("CHATLINK") then
      local link = FI:ItemLink(x.id)
      if link then ChatEdit_InsertLink(link) end
    elseif button == "RightButton" then
      FI.ChartTab.view = "Profile"
      FI.UI:ShowItem(x.id)
    else
      D:FindOnAH(x.id)
    end
  end)
  return r
end

local function updateRow(r, i)
  local x = D.resetRows[i]
  r.row = x
  r.icon:SetTexture(FI:ItemIcon(x.id))
  r.name:SetText(x.name)
  r.name:SetTextColor(FI:ItemQualityColor(x.id))
  r.cells.units:SetText(FI.Number(x.units))
  setColor(r.cells.units, C.text)
  r.cells.top:SetMoney(x.top)
  setColor(r.cells.top, C.soft)
  r.cells.cost:SetMoney(x.cost)
  setColor(r.cells.cost, C.text)
  r.cells.relist:SetMoney(x.relist)
  setColor(r.cells.relist, C.soft)
  r.cells.profit:SetMoney(x.profit, true)
  setColor(r.cells.profit, not x.profit and C.muted or x.profit > 0 and C.up or C.down)
  r.cells.days:SetText(daysText(x.days))
  setColor(r.cells.days, not x.days and C.muted or x.days > 3 and C.down or C.text)
  r.cells.sold:SetText(perDay(x.soldPerDay))
  setColor(r.cells.sold, C.text)
end

function D:BuildResets(outer)
  local f = CreateFrame("Frame", nil, outer)
  f:SetAllPoints()
  f:Hide()
  self.resetsFrame = f

  local spend = W.Dropdown(f, { "Any", "10g", "50g", "200g", "1000g" }, function(v) D.resetSpend = v; D:Refresh() end, 80, "Spend up to")
  spend:SetPoint("LEFT", self.viewChoice, "RIGHT", 20, 0)
  spend:Select(self.resetSpend)
  local days = W.Dropdown(f, { "Any", "1 day", "3 days", "7 days" }, function(v) D.resetDays = v; D:Refresh() end, 90, "Sells back in")
  days:SetPoint("LEFT", spend, "RIGHT", 16, 0)
  days:Select(self.resetDays)

  local tbl = W.Box(f, C.panel, C.border)
  tbl:SetPoint("TOPLEFT", 16, -54)
  tbl:SetPoint("BOTTOMRIGHT", -16, 16)
  local head = W.TableHeader(tbl, 30)
  local cols = { { key = "name", label = "Item", x = 12, dir = 1 } }
  for _, col in ipairs(COLS) do cols[#cols + 1] = { key = col.key, label = col.label, r = col.r, dir = col.key == "days" and 1 or -1 } end
  W.SortHeaders(head, cols, self.resetSort, function() D:Refresh() end)
  local holder = CreateFrame("Frame", nil, tbl)
  holder:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
  holder:SetPoint("BOTTOMRIGHT", tbl, "BOTTOMRIGHT", -1, 26)
  self.resetList = W.List(holder, ROWS, ROW_H, makeRow, updateRow)
  self.resetList:SetAllPoints(holder)
  self.resetEmpty = W.Text(tbl, 13, C.muted)
  self.resetEmpty:SetPoint("CENTER", holder, "CENTER")
  self.resetEmpty:SetJustifyH("CENTER")
  self.resetEmpty:SetWidth(600)
  self.resetEmpty:SetWordWrap(true)
  self.resetFooter = W.Text(tbl, 10, C.muted)
  self.resetFooter:SetPoint("BOTTOMLEFT", 12, 8)
  self.resetFooter:SetPoint("RIGHT", -12, 0)
  self.resetRows = {}
end

function D:RefreshResets()
  local all, t = FI.Resets:Rows()
  local maxCost, maxDays = SPEND[self.resetSpend] or math.huge, DAYS[self.resetDays] or math.huge
  local rows = {}
  for _, x in ipairs(all) do
    local ok = x.cost <= maxCost
    if ok and maxDays < math.huge then ok = x.days ~= nil and x.days <= maxDays end
    if ok then
      x.name = x.name or FI:ItemName(x.id)
      rows[#rows + 1] = x
    end
  end
  local st = self.resetSort
  W.SortRows(rows, st.sort, st.dir, SORT_GET[st.sort])
  self.resetRows = rows
  for k, col in pairs(MONEY) do col:Fit(rows, k) end
  local fkey = self.resetSpend .. self.resetDays .. st.sort .. st.dir
  if fkey ~= self.lastResetFilter then self.resetList.offset = 0; self.lastResetFilter = fkey end
  self.resetList:SetCount(#rows)
  if not t then
    self.resetEmpty:SetText("Resets are found during a full scan of the Auction House. Open the AH to run one.")
    self.resetEmpty:Show()
  elseif #rows == 0 then
    self.resetEmpty:SetText(#all == 0 and "No market in the latest scan could be bought out and relisted for a profit."
      or "No reset fits these limits. Try spending more, or allow more days to sell back.")
    self.resetEmpty:Show()
  else
    self.resetEmpty:Hide()
  end
  self.resetFooter:SetText(t and ("%d reset%s from your full scan %s  ·  buys everything under 80%% of the usual price  ·  est. profit: what sells in %d days, after the %s cut and lost deposits"):format(
    #rows, #rows == 1 and "" or "s", FI.Ago(t), FI.Resets.HORIZON, FI:CutText()) or "")
end
