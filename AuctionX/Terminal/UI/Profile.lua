-- Modified for AuctionX on 2026-12-02 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: an item's profile, the Chart tab's second view.
-- One page per item, like a terminal's description screen: price, trading, the week's
-- pattern, what it's made from and into, and what you hold. Everything here is read
-- from data AuctionX already has; nothing new is saved.
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
local T = FI.ChartTab
local W = FI.Widgets
local C = FI.colors
local ROW_GAP = 19

-- A panel: a heading and label/value rows
local function panel(parent, title, rows)
  local p = W.Box(parent, C.panel, C.border)
  p.title = W.Heading(p, title)
  p.title:SetPoint("TOPLEFT", 12, -10)
  p.rows = {}
  for i = 1, rows do
    local l = W.Text(p, 11, C.soft)
    l:SetPoint("TOPLEFT", 12, -12 - i * ROW_GAP)
    local v = W.Text(p, 12, C.text, true)
    v:SetPoint("TOPRIGHT", -12, -12 - i * ROW_GAP)
    v:SetJustifyH("RIGHT")
    l:SetPoint("RIGHT", v, "LEFT", -8, 0)
    l:SetWordWrap(false)
    p.rows[i] = { l = l, v = v }
  end
  function p:Set(i, label, value, color)
    local r = self.rows[i]
    if not r then return end
    r.l:SetText(FI.Tr(label or ""))
    r.v:SetText(FI.Tr(value or ""))
    local c = color or C.text
    r.v:SetTextColor(c[1], c[2], c[3])
  end
  function p:Clear(from)
    for i = from or 1, #self.rows do self:Set(i, "", "") end
  end
  return p
end

-- the weekly pattern: a bar per weekday, above or below the week's average
local function weekPanel(parent)
  local p = panel(parent, "Week Pattern", 0)
  p.bars = {}
  for k = 1, 7 do
    local b = {}
    b.bar = W.Tex(p, C.up, 0.75, "ARTWORK")
    b.bar:SetWidth(14)
    b.day = W.Text(p, 10, C.muted)
    b.pct = W.Text(p, 9, C.soft, true)
    p.bars[k] = b
  end
  p.mid = W.Tex(p, C.border, 1, "BORDER")
  p.mid:SetHeight(1)
  p.note = W.Text(p, 11, C.soft)
  p.note:SetPoint("BOTTOMLEFT", 12, 30)
  p.note:SetPoint("RIGHT", -12, 0)
  p.note:SetWordWrap(true)
  p.flip = W.Text(p, 11, C.text)
  p.flip:SetPoint("BOTTOMLEFT", 12, 10)
  p.flip:SetPoint("RIGHT", -12, 0)
  p.flip:SetWordWrap(false)
  p:SetScript("OnSizeChanged", function(self, w)
    local step = (w - 24) / 7
    self.mid:ClearAllPoints()
    self.mid:SetPoint("TOPLEFT", 12, -78)
    self.mid:SetPoint("TOPRIGHT", -12, -78)
    for k, b in ipairs(self.bars) do
      local x = 12 + step * (k - 0.5)
      b.day:ClearAllPoints()
      b.day:SetPoint("TOP", self, "TOPLEFT", x, -124)
      b.pct:ClearAllPoints()
      b.pct:SetPoint("TOP", self, "TOPLEFT", x, -136)
      b.x = x
    end
    self:Layout()
  end)
  function p:Layout()
    local pct, top = self.pct or {}, 0
    for k = 1, 7 do if pct[k] then top = math.max(top, math.abs(pct[k])) end end
    top = math.max(top, 2)
    for k, b in ipairs(self.bars) do
      local v = pct[k]
      b.bar:ClearAllPoints()
      if v and b.x then
        local h = math.max(1, math.abs(v) / top * 38)
        if v >= 0 then
          b.bar:SetPoint("BOTTOM", self, "TOPLEFT", b.x, -78)
          b.bar:SetColorTexture(C.down[1], C.down[2], C.down[3], 0.75) -- dear: a day to sell
        else
          b.bar:SetPoint("TOP", self, "TOPLEFT", b.x, -78)
          b.bar:SetColorTexture(C.up[1], C.up[2], C.up[3], 0.75) -- cheap: a day to buy
        end
        b.bar:SetHeight(h)
        b.bar:Show()
        b.pct:SetText(FI.Tr(math.abs(v) < 0.5 and "0%" or ("%+.0f%%"):format(v)))
      else
        b.bar:Hide()
        b.pct:SetText("")
      end
      b.day:SetText(FI.Tr(FI.Lab.DAY_NAMES[k]))
    end
  end
  return p
end

function T:BuildProfile(tab)
  local prof = CreateFrame("Frame", nil, tab)
  prof:SetPoint("TOPLEFT", tab.center, "TOPLEFT", 18, -96)
  prof:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -18, 18)
  prof:Hide()
  tab.profile = prof
  prof.price = panel(prof, "Price", 7)
  prof.trade = panel(prof, "Trading", 7)
  prof.week = weekPanel(prof)
  prof.make = panel(prof, "Making It", 7)
  prof.used = panel(prof, "Used In", 7)
  prof.you = panel(prof, "You", 7)
  local grid = { prof.price, prof.trade, prof.week, prof.make, prof.used, prof.you }
  prof:SetScript("OnSizeChanged", function(self, w, h)
    local gap = 10
    local cw, rh = (w - gap * 2) / 3, (h - gap) / 2
    for i, p in ipairs(grid) do
      local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
      p:ClearAllPoints()
      p:SetPoint("TOPLEFT", col * (cw + gap), -row * (rh + gap))
      p:SetSize(cw, rh)
    end
  end)
end

-- every recipe on this market: who knows it, what it makes, what it takes
local function eachRecipe(fn)
  for who, profs in pairs(FI:Realm().recipes or {}) do
    for prof, recipes in pairs(profs) do
      for spell, rec in pairs(recipes) do
        if type(rec) == "table" and rec.o and rec.r then fn(who, prof, spell, rec) end
      end
    end
  end
end

local function pctColor(v) return v and FI.ChangeColor(v) or C.muted end

function T:DrawProfile(id)
  local prof = self.frame.profile
  if not prof then return end
  local now = time()
  local it = id and FI:Item(id)
  local H = FI.History
  local st = it and it.mkt and H.Stats(it, now)
  local lt = it and H.LongTerm(it, now)
  local LB = FI.Lab
  local s = id and LB:Series(id, now)

  -- Price
  local p = prof.price
  p:Clear()
  if st then
    p:Set(1, "Market", FI.Coins(it.mkt))
    -- (listed, but no lowest price known, as from a guildmate's scan: "-", not "none listed")
    local low = FI.LowestNow(it)
    p:Set(2, "Lowest now", low and FI.Coins(low) or low == false and "none listed" or "-")
    p:Set(3, "Change 24h", FI.Percent(st.c24), pctColor(st.c24))
    p:Set(4, "Change 7d", FI.Percent(st.c7), pctColor(st.c7))
    p:Set(5, "Usual (60-day median)", lt and lt.historical and FI.Coins(lt.historical) or "-")
    p:Set(6, "Typical low", lt and lt.typicalLow and FI.Coins(lt.typicalLow) or "-")
    local fair = H.FairValue(it, now)
    p:Set(7, "Market value (14-day)", fair and FI.Coins(fair) or "-")
  else
    p:Set(1, "Market", "not seen yet", C.muted)
  end

  -- Trading
  local t = prof.trade
  t:Clear()
  if st then
    t:Set(1, "Listed now", FI.Number(st.qty))
    t:Set(2, "Sold a day (est.)", st.soldPerDay and (st.soldPerDay < 10 and ("%.1f"):format(st.soldPerDay) or FI.Number(st.soldPerDay)) or "-")
    local cover = st.soldPerDay and st.soldPerDay > 0 and st.qty / st.soldPerDay
    t:Set(3, "Days to sell what's listed", cover and (cover < 10 and ("%.1f"):format(cover) or FI.Number(cover)) or "-",
      cover and cover > 14 and C.down or nil)
    if s and #s.days > 0 then
      local hi, lo, moves, prev = 0, math.huge, {}, nil
      for _, d in ipairs(s.days) do
        local v = s.price[d]
        if v > hi then hi = v end
        if v < lo then lo = v end
        if prev and s.price[d - 1] then moves[#moves + 1] = math.abs(v / prev - 1) * 100 end
        prev = v
      end
      t:Set(4, ("High (%d days)"):format(#s.days), FI.Coins(hi))
      t:Set(5, ("Low (%d days)"):format(#s.days), FI.Coins(lo))
      local avg = 0
      for _, m in ipairs(moves) do avg = avg + m end
      t:Set(6, "Moves a day (average)", #moves > 0 and ("%.1f%%"):format(avg / #moves) or "-")
      t:Set(7, "Days of prices", FI.Number(#s.days))
    end
  end

  -- Week pattern, and the best weekly flip on it
  local w = prof.week
  w.pct = nil
  if s and #s.days >= LB.MIN_DAYS then
    local pct, _, weeks = LB:WeeklyPattern(s)
    if weeks > 0 then
      w.pct = pct
      local lowK, highK
      for k = 1, 7 do
        if pct[k] and (not lowK or pct[k] < pct[lowK]) then lowK = k end
        if pct[k] and (not highK or pct[k] > pct[highK]) then highK = k end
      end
      w.note:SetText(FI.Tr(("Cheapest on %s, dearest on %s (%d week%s)."):format(LB.DAY_FULL[lowK], LB.DAY_FULL[highK], weeks, weeks == 1 and "" or "s")))
    else
      w.note:SetText(FI.Tr("Not a full week of prices yet."))
    end
    local best = LB:BestWeekly(s)
    -- the Lab's rule: only a flip that made money on average is a best flip
    if best and (best.pct < LB.MIN_EDGE or best.profit <= 0) then
      w.flip:SetText(FI.Tr("|cff9e998fNo weekly flip that paid on average yet.|r"))
    elseif best then
      local c = best.pct >= 0 and "|cff66c761" or "|cffff7366"
      w.flip:SetText(FI.Tr(("Best flip: %s > %s  %s%+.1f%%|r (%d/%d)"):format(LB.DAY_NAMES[best.buyDow], LB.DAY_NAMES[best.sellDow], c, best.pct, best.wins, best.n)))
    else
      w.flip:SetText(FI.Tr("|cff9e998fNo weekly flip with 3+ weeks yet.|r"))
    end
  else
    w.note:SetText(FI.Tr(("Needs %d days of prices."):format(LB.MIN_DAYS)))
    w.flip:SetText("")
  end
  w:Layout()

  -- Making it: crafting cost, who can, vendor and disenchant values
  local m = prof.make
  m:Clear()
  local row = 0
  local crafters, rec = {}, nil
  if id then
    eachRecipe(function(who, _, _, r)
      if r.o == id then
        crafters[#crafters + 1] = who
        rec = rec or r
      end
    end)
  end
  if rec then
    local e = FI.Crafting:Evaluate(rec)
    local each = e.cost and e.complete and e.cost / (rec.n or 1)
    row = row + 1; m:Set(row, "Craft cost each", each and FI.Coins(each) or "missing prices")
    -- the Crafting tab's own margin: it sells at the lower of the market price and the
    -- lowest listing now (the market price alone showed losing recipes as profitable)
    if e.complete and e.margin then
      row = row + 1; m:Set(row, "Crafting margin (after cut)", FI.Percent(e.margin), pctColor(e.margin))
    end
    table.sort(crafters)
    row = row + 1; m:Set(row, "Crafted by", table.concat(crafters, ", "))
  else
    row = row + 1; m:Set(row, "Crafted by", "nobody you know", C.muted)
  end
  local sellPrice = id and select(11, FI.GetItemInfo(id))
  row = row + 1; m:Set(row, "Vendor pays", sellPrice and sellPrice > 0 and FI.Coins(sellPrice) or "-")
  if id and FI.Disenchant:CanDisenchant(id) then
    local v = FI.Disenchant:Value(id)
    row = row + 1; m:Set(row, "Disenchants into (est.)", v and FI.Coins(v) or "-")
  end

  -- Used in: recipes that take it, by what they make
  local u = prof.used
  u:Clear()
  local outs, seen = {}, {}
  if id then
    eachRecipe(function(_, _, _, r)
      for i = 1, #r.r, 2 do
        if r.r[i] == id and not seen[r.o] then
          seen[r.o] = true
          local o = FI:Item(r.o)
          outs[#outs + 1] = { id = r.o, qty = r.r[i + 1], price = o and o.mkt or 0 }
        end
      end
    end)
  end
  table.sort(outs, function(a, b) return a.price > b.price end)
  for i = 1, math.min(7, #outs) do
    local o = outs[i]
    u:Set(i, ("%s (x%d)"):format(FI:ItemName(o.id), o.qty), o.price > 0 and FI.Coins(o.price) or "-")
  end
  if #outs == 0 then u:Set(1, "No recipe you know uses it.", "") end
  if #outs > 7 then u.title:SetText(FI.Tr(("Used In (%d)"):format(#outs))) else u.title:SetText(FI.Tr("Used In")) end

  -- You
  local y = prof.you
  y:Clear()
  if id then
    local bags = FI.GetItemCount(id) or 0
    local all = FI.GetItemCount(id, true) or bags
    y:Set(1, "In your bags", FI.Number(bags))
    y:Set(2, "In your bank", FI.Number(all - bags))
    -- at its usual price (one odd listing isn't what yours are worth). Not Net Worth's
    -- figure: this is before the AH cut and counts soulbound copies too.
    local value = it and it.mkt and all > 0 and FI:ValuePrice(id)
    y:Set(3, "Worth (usual price)", value and FI.Coins(value * all) or "-")
    local wv = FI:Realm().watch[id]
    y:Set(4, "Watching", FI.Alerts:IsWatched(id) and "yes" or "no")
    y:Set(5, "Alert below", wv and wv.below and FI.Coins(wv.below) or "-")
    y:Set(6, "Alert above", wv and wv.above and FI.Coins(wv.above) or "-")
  end
end
