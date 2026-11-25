"""Builds AuctionX/Sources.lua: how each recipe is learned (trainer, vendor, drop, fishing...),
the skill it is learned at, its colour thresholds and what learning it costs.

Source: Wowhead WoW Forever (www.wowhead.com/forever/). Its CDN answers 403 to scripts, so the
Forever data is read in a browser with tools/forever_collect.js and saved as tools/forever_lists.json:
  spells: [spell, skill line, learned at, [orange, yellow, green, grey], [source codes], training cost]
  items:  [recipe item, skill line, spell taught (0 = not matched by name), required skill, [source codes], name?]
Vendor NPC lists, prices, trainers, drop mobs and NPC locations are not on those list pages; until the
item/NPC pages are collected they come from the old Wowhead Classic build (Sources.lua.classic.bak),
and only where the Forever recipe item is the same item.
Run: python tools/gen_sources.py
"""
import json
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISTS = os.path.join(ROOT, "tools", "forever_lists.json")
CLASSIC = os.path.join(ROOT, "AuctionX", "Sources.lua.classic.bak")
RECIPES = os.path.join(ROOT, "AuctionX", "Recipes.lua")
OUT = os.path.join(ROOT, "AuctionX", "Sources.lua")
TARGETS = os.path.join(ROOT, "tools", "forever_vendor_targets.txt")
# Wowhead source codes, in the order a recipe's "how" is picked when it has several
SOURCE = {5: "vendor", 6: "trainer", 4: "quest", 2: "drop", 16: "fishing", 21: "pickpocket", 1: "crafted",
          7: "discovery", 3: "pvp", 10: "starter", 11: "event", 12: "achievement"}
ORDER = [5, 6, 4, 2, 16, 21, 1, 7, 3, 10, 11, 12]


def how_of(codes):
    """The main way to get a recipe; no source at all means a starting / trainer recipe (as on Classic)."""
    for c in ORDER:
        if c in codes:
            return SOURCE[c]
    return "other" if codes else "trainer"


def lua_table(text):
    """A Lua table constructor of numbers, strings, nil and nested tables -> Python list / dict."""
    toks = re.findall(r'"(?:\\.|[^"\\])*"|\[\d+\] =|[{}]|nil|-?[\d.]+', text)
    pos = 0

    def value():
        nonlocal pos
        t = toks[pos]
        pos += 1
        if t != "{":
            return None if t == "nil" else json.loads(t) if t[0] == '"' else float(t) if "." in t else int(t)
        keyed = toks[pos].startswith("[")
        out = {} if keyed else []
        while toks[pos] != "}":
            if keyed:
                k = int(toks[pos][1:-3])
                pos += 1
                out[k] = value()
            else:
                out.append(value())
        pos += 1
        return out
    return value()


def classic():
    """AX.SOURCES / VENDORS / TRAINERS / DROPS of the Classic build."""
    text = open(CLASSIC, encoding="utf-8").read()
    t = {}
    for name in ("SOURCES", "VENDORS", "TRAINERS", "DROPS"):
        body = re.search(r"^AX\.%s = (\{.*?^\})" % name, text, re.S | re.M).group(1)
        t[name] = lua_table(body)
    return t


def recipe_names():
    """(skill line, recipe name) -> spell, and spell -> (name, yellow, grey) from Recipes.lua (Forever game data)."""
    by_name, info, skill = {}, {}, None
    for line in open(RECIPES, encoding="utf-8"):
        m = re.match(r"  \[(\d+)\] = \{ name = ", line)
        if m:
            skill = int(m.group(1))
        m = re.match(r'    \[(\d+)\] = \{ "((?:\\.|[^"\\])*)", \d+, \d+, "[^"]*", (\d+), (\d+) \}', line)
        if m:
            sid = int(m.group(1))
            by_name[(skill, m.group(2))] = sid
            info[sid] = (skill, m.group(2), int(m.group(3)), int(m.group(4)))
    return by_name, info


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def build():
    lists = json.load(open(LISTS, encoding="utf-8"))
    old = classic()
    by_name, info = recipe_names()
    spells = {}
    for sid, skill, learn, colors, src, cost in lists["spells"]:
        spells[sid] = {"skill": skill, "learn": learn, "colors": colors, "src": src, "cost": cost}
    # recipe items: the spell they teach (by name; Recipes.lua names cover spells missing from the spell lists)
    for row in lists["items"]:
        item, skill, sid, req, src = row[:5]
        if not sid:
            sid = by_name.get((skill, re.sub(r"^[\w ]+: ", "", row[5])))
            if not sid:
                continue
        v = spells.get(sid)
        if v is None:  # Forever lists leave some recipes out (e.g. 11447): learn level from the item, colours from game data
            _, _, yellow, grey = info[sid]
            v = spells[sid] = {"skill": skill, "learn": req, "src": [], "cost": 0,
                               "colors": [req, yellow, (yellow + grey) // 2, grey]}
        if "item" not in v or 5 in src:  # several items teach one spell: prefer the one a vendor sells
            v["item"], v["isrc"] = item, src
    # renamed recipes: the Classic recipe item, when Forever still lists it
    rows = {row[0]: row for row in lists["items"]}
    for sid, v in spells.items():
        o = old["SOURCES"].get(sid)
        if "item" not in v and o and o[7] in rows:
            v["item"], v["isrc"] = o[7], rows[o[7]][4]
    for sid, v in spells.items():
        codes = v.get("isrc") or v["src"]
        o = old["SOURCES"].get(sid)
        if 6 in v["src"] and v["cost"]:  # on trainers for a known fee: the easy way
            v["how"] = "trainer"
        elif codes:
            v["how"] = how_of(codes)
        elif o and o[5] != "trainer":  # Forever gives no source: keep Classic's, with its recipe item
            v["how"] = o[5]
            v.setdefault("item", o[7])
        else:  # taught by an item of unknown source, or a starting / trainer recipe
            v["how"] = "unknown" if v.get("item") else "trainer"
    # Classic vendor / drop details, only for the same recipe item
    for sid, v in spells.items():
        o = old["SOURCES"].get(sid)
        if not o or o[7] != v.get("item"):
            continue
        if v["how"] == "vendor" and o[5] == "vendor":
            v["price"], v["npc"] = o[6], o[8]
            v["npcs"] = o[9] if len(o) > 9 and o[9] else []
            if len(o) > 10 and o[10]:
                v["costitem"] = o[10]
        if v["how"] == "drop" and sid in old["DROPS"]:
            v["drops"] = old["DROPS"][sid]
    trainers = old["TRAINERS"]
    drops = {sid: v["drops"] for sid, v in spells.items() if v.get("drops")}
    npcs = sorted({n for v in spells.values() for n in v.get("npcs", [])}
                  | {n for r in trainers.values() for ids in r for n in ids}
                  | {n for ids in drops.values() for n in ids})
    lines = ["-- Generated by tools/gen_sources.py from Wowhead WoW Forever. Do not edit by hand.",
             "-- [spell] = { learn, orange, yellow, green, grey, how, cost, recipe item, sold by, { vendor npc ids }, { cost item, count } }",
             "-- AX.VENDORS[npc] = { name, uiMapId, zone, x, y, alliance react, horde react } (1 friendly, 0 neutral, -1 hostile)",
             "-- how: trainer / vendor / drop / quest / fishing / pickpocket / crafted / ...; cost: training or vendor price",
             "-- in copper (0 for a vendor recipe = price not known yet).",
             "local _, AX = ...", "AX.SOURCES = {"]
    for sid in sorted(spells):
        v = spells[sid]
        cost = v.get("price", 0) if v["how"] == "vendor" else (v["cost"] if v["how"] == "trainer" else 0)
        c = v["colors"]
        lines.append("  [%d] = { %d, %d, %d, %d, %d, %s, %d, %s, %s%s }," % (
            sid, v["learn"], c[0], c[1], c[2], c[3], lua_str(v["how"]), cost,
            v.get("item") or "nil", lua_str(v["npc"]) if v.get("npc") else "nil",
            (", { %s }" % ", ".join(map(str, v["npcs"])) if v.get("npcs") else (", nil" if v.get("costitem") else ""))
            + (", { %d, %d }" % tuple(v["costitem"]) if v.get("costitem") else "")))
    lines.append("}")
    lines.append("AX.VENDORS = {")
    for n in npcs:
        name, ui, zone, x, y, a, h = (old["VENDORS"][n] + [None] * 7)[:7]
        r = ", ".join("nil" if z is None else str(z) for z in (a, h))
        if ui:
            lines.append("  [%d] = { %s, %d, %s, %.1f, %.1f, %s }," % (n, lua_str(name), ui, lua_str(zone), x, y, r))
        else:
            lines.append("  [%d] = { %s, nil, nil, nil, nil, %s }," % (n, lua_str(name), r))
    lines.append("}")
    lines.append("-- AX.TRAINERS[skill line] = { apprentice, journeyman, expert, artisan } npc id lists (see AX.VENDORS)")
    lines.append("AX.TRAINERS = {")
    for skill in sorted(trainers):
        lines.append("  [%d] = { %s }," % (skill, ", ".join("{ %s }" % ", ".join(map(str, ids)) for ids in trainers[skill])))
    lines.append("}")
    lines.append("-- AX.DROPS[spell] = { npc ids } for recipes that only drop (see AX.VENDORS)")
    lines.append("AX.DROPS = {")
    for sid in sorted(drops):
        lines.append("  [%d] = { %s }," % (sid, ", ".join(map(str, drops[sid]))))
    lines.append("}")
    open(OUT, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    # vendor recipes: the item pages to collect for their vendors and prices
    with open(TARGETS, "w", encoding="utf-8", newline="\r\n") as f:
        f.write("# spell\trecipe item\thas vendor data (from Classic)\n")
        for sid in sorted(spells):
            v = spells[sid]
            if v["how"] == "vendor":
                f.write("%d\t%s\t%s\n" % (sid, v.get("item"), "yes" if v.get("npcs") else "no"))
    counts = {}
    for v in spells.values():
        counts[v["how"]] = counts.get(v["how"], 0) + 1
    print(f"{len(spells)} recipes {dict(sorted(counts.items(), key=lambda x: -x[1]))} -> {OUT}")
    return spells


if __name__ == "__main__":
    build()
