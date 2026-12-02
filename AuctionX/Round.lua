-- Rounded rectangles for the /ax window. The game has no corner radius, so a rounded
-- rectangle is built from textures: four quarter-circle corners (Media/Round.tga) plus
-- three plain strips for the fill, and four quarter-ring corners (Media/Ring<r>.tga)
-- plus four 1px lines for the edge. Fill and edge are tinted separately with
-- SetVertexColor, so alpha (translucency) works and pieces never overlap.
local _, AX = ...

local MEDIA = "Interface\\AddOns\\AuctionX\\Media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local MIN_R, MAX_R = 4, 12 -- Ring4..Ring12 exist

AX.ROUND_TEX = MEDIA .. "Round"

-- quadrant texcoords and anchor points for the four corners: TL, TR, BL, BR
local QUAD = { { 0, 0.5, 0, 0.5 }, { 0.5, 1, 0, 0.5 }, { 0, 0.5, 0.5, 1 }, { 0.5, 1, 0.5, 1 } }
local CORNER = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }

-- Corner radius clamped to the textures we ship and to half the frame's size.
function AX.RoundRadius(r, w, h)
  r = math.floor((r or 6) + 0.5)
  local half = math.min(w or 0, h or 0) / 2
  if half > 0 and r > half then
    r = math.floor(half)
  end
  return math.max(MIN_R, math.min(MAX_R, r))
end

local Round = {}
Round.__index = Round

local function Tint(list, r, g, b, a)
  for _, t in ipairs(list) do
    t:SetVertexColor(r, g, b, a or 1)
  end
end

function Round:SetFill(r, g, b, a)
  Tint(self.fill, r, g, b, a)
end

function Round:SetEdge(r, g, b, a)
  Tint(self.edge, r, g, b, a)
end

function Round:SetShown(on)
  for _, t in ipairs(self.fill) do
    t:SetShown(on)
  end
  for _, t in ipairs(self.edge) do
    t:SetShown(on)
  end
end

local function Piece(f, layer, sub, file)
  local t = f:CreateTexture(nil, layer, nil, sub)
  t:SetTexture(file)
  return t
end

-- Corners: four r x r textures cut from `file`.
local function Corners(f, layer, sub, file, r, out)
  local c = {}
  for i, pt in ipairs(CORNER) do
    local t = Piece(f, layer, sub, file)
    t:SetSize(r, r)
    t:SetPoint(pt)
    t:SetTexCoord(QUAD[i][1], QUAD[i][2], QUAD[i][3], QUAD[i][4])
    c[i] = t
    out[#out + 1] = t
  end
  return c
end

-- Add a rounded rectangle to frame `f` (drawn under everything else on its layer).
-- layer: "BACKGROUND" (default) or "HIGHLIGHT" for a hover shape. noEdge: fill only.
-- Returns an object with :SetFill(r,g,b,a), :SetEdge(r,g,b,a), :SetShown(on).
function AX.RoundRect(f, radius, layer, noEdge)
  layer = layer or "BACKGROUND"
  local w, h = f:GetSize()
  local r = AX.RoundRadius(radius, tonumber(w), tonumber(h))
  local o = setmetatable({ fill = {}, edge = {}, r = r }, Round)
  local c = Corners(f, layer, -7, AX.ROUND_TEX, r, o.fill)
  local top = Piece(f, layer, -7, WHITE)
  top:SetPoint("TOPLEFT", c[1], "TOPRIGHT")
  top:SetPoint("BOTTOMRIGHT", c[2], "BOTTOMLEFT")
  local bottom = Piece(f, layer, -7, WHITE)
  bottom:SetPoint("TOPLEFT", c[3], "TOPRIGHT")
  bottom:SetPoint("BOTTOMRIGHT", c[4], "BOTTOMLEFT")
  local mid = Piece(f, layer, -7, WHITE)
  mid:SetPoint("TOPLEFT", c[1], "BOTTOMLEFT")
  mid:SetPoint("BOTTOMRIGHT", c[4], "TOPRIGHT")
  o.fill[#o.fill + 1], o.fill[#o.fill + 2], o.fill[#o.fill + 3] = top, bottom, mid
  if noEdge then
    return o
  end
  local e = Corners(f, layer, -6, MEDIA .. "Ring" .. r, r, o.edge)
  local lines = {
    { "TOPLEFT", e[1], "TOPRIGHT", "TOPRIGHT", e[2], "TOPLEFT", "h" },
    { "BOTTOMLEFT", e[3], "BOTTOMRIGHT", "BOTTOMRIGHT", e[4], "BOTTOMLEFT", "h" },
    { "TOPLEFT", e[1], "BOTTOMLEFT", "BOTTOMLEFT", e[3], "TOPLEFT", "v" },
    { "TOPRIGHT", e[2], "BOTTOMRIGHT", "BOTTOMRIGHT", e[4], "TOPRIGHT", "v" },
  }
  for _, l in ipairs(lines) do
    local t = Piece(f, layer, -6, WHITE)
    t:SetPoint(l[1], l[2], l[3])
    t:SetPoint(l[4], l[5], l[6])
    if l[7] == "h" then
      t:SetHeight(1)
    else
      t:SetWidth(1)
    end
    o.edge[#o.edge + 1] = t
  end
  return o
end

-- Soft drop shadow around frame `f`: a 12px fade outside its edge (Media/Shadow.tga, whose
-- corner circle matches a 12px window radius). Drawn on a child frame one level below.
function AX.RoundShadow(f, alpha)
  local s = CreateFrame("Frame", nil, f)
  s:SetPoint("TOPLEFT", -12, 12)
  s:SetPoint("BOTTOMRIGHT", 12, -12)
  s:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
  local file, size, pieces = MEDIA .. "Shadow", 24, {}
  local c = Corners(s, "BACKGROUND", -8, file, size, pieces)
  -- straight edges: the texture's middle column/row stretched between the corners
  local strips = {
    { c[1], "TOPRIGHT", c[2], "BOTTOMLEFT", 0.49, 0.51, 0, 0.5 },
    { c[3], "TOPRIGHT", c[4], "BOTTOMLEFT", 0.49, 0.51, 0.5, 1 },
    { c[1], "BOTTOMLEFT", c[3], "TOPRIGHT", 0, 0.5, 0.49, 0.51 },
    { c[2], "BOTTOMLEFT", c[4], "TOPRIGHT", 0.5, 1, 0.49, 0.51 },
  }
  for _, st in ipairs(strips) do
    local t = Piece(s, "BACKGROUND", -8, file)
    t:SetPoint("TOPLEFT", st[1], st[2])
    t:SetPoint("BOTTOMRIGHT", st[3], st[4])
    t:SetTexCoord(st[5], st[6], st[7], st[8])
    pieces[#pieces + 1] = t
  end
  Tint(pieces, 0, 0, 0, alpha or 1)
  return s
end
