"""Builds app/web/items.json: item class, subclass, slot and levels for every WoW Forever item,
from the game tables on wago.tools (product wowf). The desktop app's Auction House filters use it.
Run again after a game patch (delete tools/db2cache/Item*.csv first).

    python tools/gen_items.py
"""
import json
import os

from gen_recipes import table  # downloads into tools/db2cache

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "app", "web", "items.json")


def main():
    sparse = {r["ID"]: r for r in table("ItemSparse")}
    items = {}
    for r in table("Item"):
        s = sparse.get(r["ID"], {})
        # [class, subclass, inventory type, required level, item level]
        items[r["ID"]] = [int(r["ClassID"]), int(r["SubclassID"]), int(r["InventoryType"]),
                          int(s.get("RequiredLevel") or 0), int(s.get("ItemLevel") or 0)]
    subs = {}
    for r in table("ItemSubClass"):
        subs.setdefault(r["ClassID"], {})[r["SubClassID"]] = r["VerboseName_lang"] or r["DisplayName_lang"]
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"items": items, "subs": subs}, f, separators=(",", ":"))
    print(f"{len(items)} items -> {OUT}")


if __name__ == "__main__":
    main()
