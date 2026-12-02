-- AuctionX Post: a window docked to the right of the auction house (or inside the
-- terminal's "Post from bags" tab, see AX.PostDock) listing what is in your bags.
-- Tick items, pick a duration, and each click of "Post next" posts one ticked item
-- at the lowest price someone else lists it for now (AX.BagPostPrice).
-- Ban safety: the client only lets a post happen inside a click, so one click
-- posts one item (all of it for a stackable commodity, one stack otherwise).
-- Nothing posts on its own.
local _, AX = ...
local U = AX.UI

local WIN_W, ROW_H, ROWS = 300, 22, 18
local POST_WAIT = 4 -- seconds a post may take before the next click is allowed anyway

local win
local items = {} -- grouped bag items: { id, count, locs = { {bag, slot, count} }, unit, commodity }
local ticked = {} -- [itemId] = true
local offset = 0
local posting -- { id, at, confirm = fn } while a post is on its way

local function Settings()
  local s = AX.db.settings
  s.postDuration = s.postDuration or 3
  return s
end

-- Post price: market value in whole copper, at least 1c. (2.6.0 rounded to
-- whole silver, which posted a 25c item at 1s; this auction house takes copper.)
function AX.PostAt(id)
  local p = AX.TSM("dbmarket", id) or AX.Usual(id)
  if not p then
    return nil
  end
  return math.max(1, math.floor(p + 0.5))
end

-- What "Post next" asks: the lowest current listing by someone else (a fresh scan,
-- else TSM min buyout, else an older scan), else the market price.
function AX.BagPostPrice(id)
  local p = AX.LowestOther and AX.LowestOther(id)
  if not p then
    return AX.PostAt(id)
  end
  return math.max(1, math.floor(p + 0.5))
end

local function Loc(bag, slot)
  return ItemLocation and ItemLocation:CreateFromBagAndSlot(bag, slot)
end

local function IsCommodity(loc, stack)
  local ok, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc)
  local E = Enum.ItemCommodityStatus
  if ok and status and E and status ~= E.Unknown then
    return status == E.Commodity
  end
  return (stack or 1) > 1
end

-- Everything in the bags that can go on the auction house, grouped by item.
function AX.BagItems()
  local byId, list = {}, {}
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = info and info.itemID
      if id and not info.isBound then
        local loc = Loc(bag, slot)
        local ok, valid = true, true
        if loc and C_AuctionHouse.IsSellItemValid then
          ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
        end
        if not ok or valid then
          local e = byId[id]
          if not e then
            if info.hyperlink then
              AX.NoteItem(id, info.hyperlink:match("%[(.-)%]"))
            end
            local stack = select(8, ((C_Item and C_Item.GetItemInfo) or GetItemInfo or function() end)(id))
            e =
              { id = id, count = 0, locs = {}, unit = AX.BagPostPrice(id), commodity = loc and IsCommodity(loc, stack) or (stack or 1) > 1 }
            byId[id] = e
            list[#list + 1] = e
          end
          e.count = e.count + (info.stackCount or 1)
          e.locs[#e.locs + 1] = { bag = bag, slot = slot, count = info.stackCount or 1 }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local va, vb = (a.unit or 0) * a.count, (b.unit or 0) * b.count
    if va ~= vb then
      return va > vb
    end
    return AX.ItemName(a.id) < AX.ItemName(b.id)
  end)
  return list
end

local DURATIONS = { 1, 2, 3 }
local FALLBACK = { "2h", "8h", "24h" }
local function DurationLabel(i)
  local g = _G["AUCTION_DURATION_" .. ({ "ONE", "TWO", "THREE" })[i]]
  local h = type(g) == "string" and g:match("(%d+)")
  return h and (h .. "h") or FALLBACK[i]
end

local function Say(text)
  if win then
    win.msg:SetText(text or "")
  end
end

local Draw -- below

local function Next()
  for _, e in ipairs(items) do
    if ticked[e.id] and e.unit then
      return e
    end
  end
end

-- The one entry point: called only from the Post next button's click.
function AX.PostStep()
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return Say("Open the auction house first.")
  end
  local now = GetTime()
  if posting and now - posting.at < POST_WAIT and not posting.confirm then
    return Say("Waiting for the server...")
  end
  if posting and posting.confirm then
    local fn = posting.confirm
    posting = { id = posting.id, at = now }
    local ok = pcall(fn)
    return Say(ok and "Confirmed." or "|cffff6666The confirm did not go through.|r")
  end
  posting = nil
  local e = Next()
  if not e then
    return Say("Nothing ticked to post.")
  end
  local dur = Settings().postDuration
  local l = e.locs[1]
  local loc = Loc(l.bag, l.slot)
  if not loc then
    return Say("|cffff6666This client has no ItemLocation: cannot post.|r")
  end
  local qty = e.commodity and e.count or l.count
  local ok, res
  if e.commodity then
    ok, res = pcall(C_AuctionHouse.PostCommodity, loc, dur, qty, e.unit)
  else
    -- buyout of the whole stack; no bid
    ok, res = pcall(C_AuctionHouse.PostItem, loc, dur, qty, nil, e.unit * qty)
  end
  if not ok then
    return Say("|cffff6666Post failed: " .. tostring(res) .. "|r")
  end
  posting = { id = e.id, at = now }
  if res == true then
    -- the client wants a second click to confirm (price far from the usual one)
    local confirm = e.commodity and C_AuctionHouse.ConfirmPostCommodity or C_AuctionHouse.ConfirmPostItem
    if confirm then
      posting.confirm = function()
        if e.commodity then
          confirm(loc, dur, qty, e.unit)
        else
          confirm(loc, dur, qty, nil, e.unit * qty)
        end
      end
      Say(("The auction house asks to confirm %d x %s at %s. Click Post next to confirm."):format(qty, AX.ItemName(e.id), AX.Money(e.unit)))
      return Draw()
    end
  end
  if e.commodity or #e.locs == 1 then
    ticked[e.id] = nil
  end
  AX.Print(("posted %d x %s at %s each (%s)."):format(qty, AX.ItemName(e.id), AX.Money(e.unit), DurationLabel(dur)))
  Say(("Posted %d x %s. Click Post next for the next one."):format(qty, AX.ItemName(e.id)))
  Draw()
end

local function Rebuild()
  if not win or not win:IsShown() then
    return
  end
  items = AX.BagItems()
  local have = {}
  for _, e in ipairs(items) do
    have[e.id] = true
  end
  for id in pairs(ticked) do
    if not have[id] then
      ticked[id] = nil
    end
  end
  Draw()
end

function Draw()
  if not win then
    return
  end
  offset = math.max(0, math.min(offset, #items - ROWS))
  local n, total = 0, 0
  for _, e in ipairs(items) do
    if ticked[e.id] and e.unit then
      n, total = n + 1, total + e.unit * e.count
    end
  end
  for i, row in ipairs(win.rows) do
    local e = items[i + offset]
    row.e = e
    row:SetShown(e ~= nil)
    if e then
      row.icon:SetTexture(U.Icon(e.id))
      row.name:SetText(AX.ItemName(e.id) .. (e.count > 1 and (" |cff999999x" .. e.count .. "|r") or ""))
      row.price:SetText(e.unit and AX.Money(e.unit) or "|cff777777no price|r")
      row.check:SetChecked(ticked[e.id] and true or false)
      row.check:SetEnabled(e.unit ~= nil)
    end
  end
  local dur = Settings().postDuration
  for _, b in ipairs(win.durBtns) do
    local on, A = b.dur == dur, U.ACCENT
    b:SetBackdropBorderColor(unpack(on and A or U.EDGE))
    b:GetFontString():SetTextColor(on and A[1] or 1, on and A[2] or 1, on and A[3] or 1)
  end
  win.sum:SetText(("%d ticked, about %s at the lowest listings"):format(n, AX.Money(total)))
  local nxt = Next()
  win.postBtn:SetText(
    posting and posting.confirm and "|cff66ff66Confirm post|r" or nxt and ("|cff66ff66Post %s|r"):format(AX.ItemName(nxt.id)) or "Post next"
  )
end

local function Create()
  local ah = AuctionHouseFrame
  win = CreateFrame("Frame", "AuctionXPost", ah, "BackdropTemplate")
  win:SetPoint("TOPLEFT", ah, "TOPRIGHT", 4, 0)
  win:SetPoint("BOTTOMLEFT", ah, "BOTTOMRIGHT", 4, 0)
  win:SetWidth(WIN_W)
  U.Flat(win, { 0.06, 0.06, 0.07, 1 }, U.EDGE) -- opaque: no AH text showing through
  win:EnableMouse(true)
  local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 10, -10)
  title:SetText("AuctionX: post from bags")
  local close = U.Button(win, "x", 20, function()
    Settings().postHidden = true
    win:Hide()
  end, 20)
  close:SetPoint("TOPRIGHT", -6, -6)
  win.close = close
  -- all / none
  local all = U.Button(win, "All", 44, function()
    for _, e in ipairs(items) do
      if e.unit then
        ticked[e.id] = true
      end
    end
    Draw()
  end, 20)
  all:SetPoint("TOPLEFT", 10, -32)
  U.Button(win, "None", 44, function()
    wipe(ticked)
    Draw()
  end, 20):SetPoint("LEFT", all, "RIGHT", 4, 0)
  -- durations
  win.durBtns = {}
  for i, d in ipairs(DURATIONS) do
    local b = U.Button(win, DurationLabel(i), 40, function()
      Settings().postDuration = d
      Draw()
    end, 20)
    b:SetPoint("TOPRIGHT", -10 - (3 - i) * 44, -32)
    b.dur = d
    win.durBtns[i] = b
  end
  -- header
  local hdr = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  hdr:SetPoint("TOPLEFT", 10, -60)
  hdr:SetText("Item")
  local hp = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  hp:SetPoint("TOPRIGHT", -12, -60)
  hp:SetText("Each (lowest listing)")
  win.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Button", nil, win)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 6, -74 - (i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -6, -74 - (i - 1) * ROW_H)
    if i % 2 == 0 then
      U.Tex(row, { 1, 1, 1, 0.025 }):SetAllPoints()
    end
    U.Tex(row, { 1, 0.8, 0.3, 0.08 }, "HIGHLIGHT"):SetAllPoints()
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(20, 20)
    row.check:SetPoint("LEFT", 0, 0)
    row.check:SetScript("OnClick", function(self)
      ticked[row.e.id] = self:GetChecked() or nil
      Draw()
    end)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 22, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", 42, 0)
    row.name:SetPoint("RIGHT", -96, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.price = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.price:SetPoint("RIGHT", -6, 0)
    row.price:SetJustifyH("RIGHT")
    row:SetScript("OnClick", function(self)
      if self.e and self.e.unit then
        ticked[self.e.id] = not ticked[self.e.id] or nil
        Draw()
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.e then
        U.ItemTip(self, self.e.id)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    win.rows[i] = row
  end
  win:EnableMouseWheel(true)
  win:SetScript("OnMouseWheel", function(_, delta)
    offset = offset - delta * 3
    Draw()
  end)
  win.sum = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.sum:SetPoint("BOTTOMLEFT", 10, 64)
  win.msg = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  win.msg:SetPoint("BOTTOMLEFT", 10, 40)
  win.msg:SetPoint("RIGHT", -10, 0)
  win.msg:SetJustifyH("LEFT")
  win.postBtn = U.Button(win, "Post next", WIN_W - 20, function()
    AX.PostStep()
  end, 26)
  win.postBtn:SetPoint("BOTTOMLEFT", 10, 10)
  win.postBtn:SetPoint("BOTTOMRIGHT", -10, 10)
  win.postBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Post next")
    GameTooltip:AddLine(
      "Each click posts one ticked item at the lowest price listed now for the chosen duration: "
        .. "all of it for stackable goods, one stack otherwise. Keep clicking until everything is posted.",
      1,
      1,
      1,
      true
    )
    GameTooltip:Show()
  end)
  win.postBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  win:SetScript("OnShow", function()
    Rebuild()
  end)
  -- "Post from bags" button on the AH title bar, left of the close button: toggles the window.
  -- Frame level above Window.lua's drag bar (ah+20) so it gets the clicks.
  win.opener = U.Button(ah, "Post from bags", 110, function()
    AX.TogglePost()
  end, 20)
  win.opener:SetPoint("TOPRIGHT", ah, "TOPRIGHT", -30, -1)
  if ah.GetFrameLevel then
    win.opener:SetFrameLevel(ah:GetFrameLevel() + 25)
  end
  win.opener:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("AuctionX: post from bags")
    GameTooltip:AddLine("Opens or closes the post window (/ax post).", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  win.opener:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
end

function AX.TogglePost()
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
    return AX.Print("open the auction house first.")
  end
  if not win then
    Create()
  end
  local show = not win:IsShown()
  Settings().postHidden = (not show) or nil
  win:SetShown(show)
end

-- The terminal's "Post from bags" tab shows this window inside itself (the auction
-- house is tucked away behind the terminal there); nil puts it back beside the AH.
-- Returns false until the auction house has loaded.
function AX.PostDock(parent)
  local ah = AuctionHouseFrame
  if not ah then
    return false
  end
  if not parent and not (win and win.hosted) then
    return true -- not in the tab: leave the window as it is
  end
  if not win then
    Create()
  end
  win.hosted = parent
  win:ClearAllPoints()
  if parent then
    win:SetParent(parent)
    win:SetAllPoints(parent)
    win:SetFrameLevel(parent:GetFrameLevel() + 5)
    win.close:Hide()
    win:Show()
    Rebuild()
  else
    win:SetParent(ah)
    win:SetPoint("TOPLEFT", ah, "TOPRIGHT", 4, 0)
    win:SetPoint("BOTTOMLEFT", ah, "BOTTOMRIGHT", 4, 0)
    win:SetWidth(WIN_W)
    win.close:Show()
    win:SetShown(not Settings().postHidden)
  end
  return true
end

AX.On("AUCTION_HOUSE_SHOW", function()
  if not AuctionHouseFrame then
    return
  end
  if not win then
    Create()
  end
  posting = nil
  win:SetShown(win.hosted ~= nil or not Settings().postHidden)
  Rebuild()
end)

AX.On("BAG_UPDATE_DELAYED", function()
  if posting and not posting.confirm then
    posting = nil
  end
  Rebuild()
end)

AX.On("AUCTION_HOUSE_AUCTION_CREATED", function()
  if posting and not posting.confirm then
    posting = nil
  end
  Rebuild()
end)
