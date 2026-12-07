-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: copyable diagnostic log viewer (/axt log).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
---@class AXT.LogUI
local U = {}
FI.LogUI = U

local frame, editBox, scroll, statusText
local activeFilter = nil -- nil = ALL, or "QB", "AH", "ERR"
local filterBtns = {}

local function refreshText(selectAll)
  if not (frame and editBox) then return end
  local text = FI.Log:Dump(activeFilter)
  editBox:SetText(text)
  editBox:SetCursorPosition(#text)
  if statusText then
    statusText:SetText(FI.Tr(("Showing %s  ·  %d total entries saved  ·  Ctrl+A then Ctrl+C to copy"):format(
      activeFilter or "All", #FI.Log:Entries())))
  end
  if selectAll then
    editBox:SetFocus()
    editBox:HighlightText()
  end
end

local function styleBtn(btn, active)
  if not btn or not btn.bg then return end
  if active then
    btn.bg:SetColorTexture(0.95, 0.72, 0.12, 0.25)
    btn.label:SetTextColor(1, 0.85, 0.25)
  else
    btn.bg:SetColorTexture(0.16, 0.17, 0.20, 0.9)
    btn.label:SetTextColor(0.82, 0.82, 0.85)
  end
end

local function makeBtn(parent, text, w, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 24)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(0.16, 0.17, 0.20, 0.9)
  local border = b:CreateTexture(nil, "BORDER")
  border:SetPoint("TOPLEFT", -1, 1)
  border:SetPoint("BOTTOMRIGHT", 1, -1)
  border:SetColorTexture(0.32, 0.30, 0.26, 0.8)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("CENTER")
  b.label:SetText(FI.Tr(text))
  b:SetScript("OnClick", onClick)
  b:SetScript("OnEnter", function(self) self.bg:SetAlpha(1) end)
  b:SetScript("OnLeave", function(self) self.bg:SetAlpha(0.9) end)
  return b
end

local function build()
  if frame then return frame end
  frame = CreateFrame("Frame", "AuctionXLogFrame", UIParent, "BackdropTemplate")
  frame:SetSize(780, 480)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetClampedToScreen(true)
  if frame.SetBackdrop then
    frame:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8x8",
      edgeFile = "Interface\\Buttons\\WHITE8x8",
      edgeSize = 1,
    })
    frame:SetBackdropColor(0.06, 0.08, 0.11, 0.96)
    frame:SetBackdropBorderColor(0.30, 0.28, 0.24, 1)
  end

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText(FI.Tr("|cffffd100AuctionX Diagnostic Log|r"))

  local close = makeBtn(frame, "Close", 56, function() frame:Hide() end)
  close:SetPoint("TOPRIGHT", -12, -10)

  local clear = makeBtn(frame, "Clear", 56, function()
    FI.Log:Clear()
    refreshText(false)
  end)
  clear:SetPoint("RIGHT", close, "LEFT", -8, 0)

  local liveBtn
  liveBtn = makeBtn(frame, "Live: Off", 72, function()
    FI.Log:SetLive()
    liveBtn.label:SetText(FI.Tr(FI.settings.logLive and "Live: On" or "Live: Off"))
    styleBtn(liveBtn, FI.settings.logLive)
  end)
  liveBtn:SetPoint("RIGHT", clear, "LEFT", -8, 0)

  local selectAllBtn = makeBtn(frame, "Select All", 78, function()
    refreshText(true)
  end)
  selectAllBtn:SetPoint("RIGHT", liveBtn, "LEFT", -8, 0)

  -- Filter tabs
  local filters = {
    { label = "All", tag = nil, w = 44 },
    { label = "QuickBuy", tag = "QB", w = 72 },
    { label = "Auctions", tag = "AH", w = 68 },
    { label = "Errors", tag = "ERR", w = 56 },
  }
  local prev
  for _, spec in ipairs(filters) do
    local b = makeBtn(frame, spec.label, spec.w, function()
      activeFilter = spec.tag
      for _, fb in ipairs(filterBtns) do
        styleBtn(fb.btn, fb.tag == activeFilter)
      end
      refreshText(false)
    end)
    if prev then
      b:SetPoint("LEFT", prev, "RIGHT", 6, 0)
    else
      b:SetPoint("TOPLEFT", 14, -40)
    end
    prev = b
    filterBtns[#filterBtns + 1] = { btn = b, tag = spec.tag }
    styleBtn(b, spec.tag == activeFilter)
  end

  statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusText:SetPoint("LEFT", prev, "RIGHT", 14, 0)
  statusText:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
  statusText:SetJustifyH("RIGHT")
  statusText:SetTextColor(0.65, 0.65, 0.70)

  -- Scrollable EditBox
  local boxBg = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  boxBg:SetPoint("TOPLEFT", 14, -72)
  boxBg:SetPoint("BOTTOMRIGHT", -14, 14)
  if boxBg.SetBackdrop then
    boxBg:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8x8",
      edgeFile = "Interface\\Buttons\\WHITE8x8",
      edgeSize = 1,
    })
    boxBg:SetBackdropColor(0.03, 0.04, 0.06, 0.98)
    boxBg:SetBackdropBorderColor(0.22, 0.24, 0.28, 1)
  end

  scroll = CreateFrame("ScrollFrame", "AuctionXLogScroll", boxBg, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 8, -8)
  scroll:SetPoint("BOTTOMRIGHT", -28, 8)

  editBox = CreateFrame("EditBox", "AuctionXLogEditBox", scroll)
  editBox:SetMultiLine(true)
  editBox:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
  editBox:SetWidth(710)
  editBox:SetAutoFocus(false)
  editBox:SetScript("OnEscapePressed", function() frame:Hide() end)
  editBox:SetScript("OnTextChanged", function(self)
    scroll:UpdateScrollChildRect()
  end)
  scroll:SetScrollChild(editBox)

  frame:SetScript("OnShow", function()
    liveBtn.label:SetText(FI.Tr(FI.settings.logLive and "Live: On" or "Live: Off"))
    styleBtn(liveBtn, FI.settings.logLive)
    refreshText(true)
  end)

  if UISpecialFrames then
    table.insert(UISpecialFrames, "AuctionXLogFrame")
  end
  frame:Hide()
  return frame
end

function U:Show(filterTag)
  if filterTag == "qb" or filterTag == "quickbuy" then
    activeFilter = "QB"
  elseif filterTag == "ah" or filterTag == "auctions" then
    activeFilter = "AH"
  elseif filterTag == "err" or filterTag == "errors" then
    activeFilter = "ERR"
  elseif filterTag == "all" then
    activeFilter = nil
  end
  local f = build()
  for _, fb in ipairs(filterBtns) do
    styleBtn(fb.btn, fb.tag == activeFilter)
  end
  f:Show()
  refreshText(true)
end

FI:On("FI_LOG_ADDED", function()
  if frame and frame:IsShown() then
    FI:Debounce("logRefresh", 0.2, function() refreshText(false) end)
  end
end)
