-- Modified for AuctionX on 2026-12-07 (GPL-2.0, see LICENSE in the AuctionX folder).
-- AuctionX: text shown by the terminal goes through FI.Tr. AuctionX is English only,
-- so FI.Tr gives the text back as it is (the upstream language packs aren't ported).
---@type string, AuctionXTerminal
local FI = select(2, ...).Terminal
FI.Locale = { LIST = { { "auto", "English" } }, CJK = {}, HAVE = {} }

---@param s any
---@return any
function FI.Tr(s)
  return s
end

function FI:Language()
  return "enUS"
end

function FI:SetLanguage()
  self:Print("AuctionX is in English only.")
end
