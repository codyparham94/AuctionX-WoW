"""Counts vendor recipes in AuctionX/Sources.lua that the addon shows as "price unknown" (no price, no cost item)."""
import os, re
src = open(os.path.join(os.path.dirname(__file__), "..", "AuctionX", "Sources.lua"), encoding="utf-8").read()
vendor = unknown = 0
for line in src.splitlines():
    m = re.match(r'\s*\[\d+\] = \{ \d+, [-\d]+, [-\d]+, [-\d]+, [-\d]+, "vendor", (\d+)(.*)\},?$', line)
    if m:
        vendor += 1
        unknown += m.group(1) == "0" and not re.search(r"(}|nil), {", m.group(2))
print(f"vendor recipes {vendor}, price unknown {unknown}")
