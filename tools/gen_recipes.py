"""Builds AuctionX/Recipes.lua: every profession recipe of the WoW Forever client
that creates an item (plus, for the Skill Up plan, the ones that make none), from the client's own game tables (DB2) as published by
wago.tools for the `wowf` product. Run again after a game patch.

    python tools/gen_recipes.py
"""
import csv
import html
import io
import json
import os
import re
import urllib.request
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, "tools", "db2cache")
OUT = os.path.join(ROOT, "AuctionX", "Recipes.lua")
PRODUCT = "wowf"
CREATE_ITEM = 24
PROFESSION_CATEGORIES = {9, 11}  # secondary skills, professions


def table(name):
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, name + ".csv")
    if not os.path.exists(path):  # delete tools/db2cache to refresh after a patch
        url = f"https://wago.tools/db2/{name}/csv?product={PRODUCT}"
        req = urllib.request.Request(url, headers={"User-Agent": "auctionx-dbgen/0.1"})
        with urllib.request.urlopen(req, timeout=600) as r, open(path, "wb") as f:
            f.write(r.read())
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def wago_get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "auctionx-dbgen/0.1"})
    with urllib.request.urlopen(req, timeout=600) as r:
        return r.read()


def hotfixed(name, region=91, locale="enUS"):
    """The table with the live hotfixes for the current wowf build applied: the
    plain DB2 CSV is the shipped build only, crafting-cost hotfixes ride on top."""
    rows = table(name)
    path = os.path.join(CACHE, name + ".hotfixes.json")
    if not os.path.exists(path):
        build = json.loads(wago_get("https://wago.tools/api/builds"))[PRODUCT][0]["version"].split(".")[-1]
        fixes, page, last = [], 1, 1
        while page <= last:
            s = wago_get(f"https://wago.tools/hotfixes?product={PRODUCT}&search={build}+{name.lower()}&page={page}").decode("utf-8")
            h = json.loads(html.unescape(re.search(r'data-page="([^"]+)"', s).group(1)))["props"]["hotfixes"]
            fixes += [f for f in h["data"] if f["table_name"] == name and str(f["build"]) == build]
            last, page = h["last_page"], page + 1
        with open(path, "w", encoding="utf-8") as f:
            json.dump(fixes, f)
    with open(path, encoding="utf-8") as f:
        fixes = [x for x in json.load(f) if x["region_id"] == region and x["locale"] == locale]
    if not rows:
        return rows
    cols = list(rows[0].keys())
    by_id = {r["ID"]: r for r in rows}
    for fx in sorted(fixes, key=lambda x: (x["push_id"], x["id"])):
        rid = str(fx["record_id"])
        if fx["status"] == 2:
            by_id.pop(rid, None)
        elif fx["status"] == 1 and fx["data"]:
            flat = [v for d in fx["data"] for v in (d if isinstance(d, list) else [d])]
            if len(flat) == len(cols):
                by_id[rid] = {c: str(v) for c, v in zip(cols, flat)}
    return list(by_id.values())


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def build():
    skills = {int(r["ID"]): r for r in table("SkillLine")
              if int(r["CategoryID"] or 0) in PROFESSION_CATEGORIES
              and "[" not in r["DisplayName_lang"] and r["DisplayName_lang"] != "Comprehension"}
    names = {int(r["ID"]): r["Name_lang"] for r in table("SpellName")}
    reagents = {}
    for r in hotfixed("SpellReagents"):
        parts = []
        for i in range(8):
            item, qty = int(r[f"Reagent_{i}"] or 0), int(r[f"ReagentCount_{i}"] or 0)
            if item > 0 and qty > 0:
                parts.append(f"{item}:{qty}")
        if parts:
            reagents[int(r["SpellID"])] = ",".join(parts)
    creates = {}
    for r in table("SpellEffect"):
        if int(r["Effect"] or 0) == CREATE_ITEM and int(r["EffectItemType"] or 0) > 0:
            spell = int(r["SpellID"]) if "SpellID" in r else None
            if spell is None:
                continue
            count = max(1, round(float(r["EffectBasePointsF"] or 1)))
            creates.setdefault(spell, (int(r["EffectItemType"]), count))

    # skill needed to learn a recipe: the client only stores it on recipe items
    # ("Recipe: X", "Plans: X"...), matched to the spell by profession + name.
    # Trainer-only recipes have none (the trainer rank decides).
    learn_at = {}
    for r in table("ItemSparse"):
        skill, rank, name = int(r["RequiredSkill"] or 0), int(r["RequiredSkillRank"] or 0), r["Display_lang"]
        if skill and rank and ": " in name:
            key = (skill, name.split(": ", 1)[1].strip())
            learn_at[key] = min(rank, learn_at.get(key, rank))

    by_skill = defaultdict(dict)
    no_item = defaultdict(dict)  # recipes that make no item (enchants): they still give skill
    for r in table("SkillLineAbility"):
        skill, spell = int(r["SkillLine"]), int(r["Spell"])
        if skill not in skills or spell not in reagents:
            continue
        if spell not in creates:
            low, high = int(r["TrivialSkillLineRankLow"] or 0), int(r["TrivialSkillLineRankHigh"] or 0)
            if high > 0:
                no_item[skill][spell] = (names.get(spell, str(spell)), reagents[spell], low, high)
            continue
        item, count = creates[spell]
        low, high = int(r["TrivialSkillLineRankLow"] or 0), int(r["TrivialSkillLineRankHigh"] or 0)
        name = names.get(spell, str(spell))
        by_skill[skill][spell] = (name, item, count, reagents[spell], low, high, learn_at.get((skill, name), 0))

    lines = ["-- Generated by tools/gen_recipes.py from the WoW Forever game tables (wago.tools, product wowf).",
             "-- Do not edit by hand. [skillLine] = { name, recipes = { [spell] = { name, item, count, reagents, yellow, grey, learn } } }",
             "-- yellow/grey: skill at which the recipe turns yellow / grey.",
             "-- learn: skill its recipe item needs (0 = no recipe item, e.g. trainer-only).",
             "local _, AX = ...", "AX.RECIPES = {"]
    total = 0
    for skill in sorted(by_skill):
        recipes = by_skill[skill]
        total += len(recipes)
        lines.append(f"  [{skill}] = {{ name = {lua_str(skills[skill]['DisplayName_lang'])}, recipes = {{")
        for spell in sorted(recipes):
            n, item, count, reg, low, high, learn = recipes[spell]
            lines.append(f"    [{spell}] = {{ {lua_str(n)}, {item}, {count}, \"{reg}\", {low}, {high}, {learn} }},")
        lines.append("  } },")
    lines.append("}")
    lines.append("-- Recipes that make no item (enchants): only the Skill Up plan uses them.")
    lines.append("-- [skillLine] = { [spell] = { name, reagents, yellow, grey } }")
    lines.append("AX.SKILL_SPELLS = {")
    for skill in sorted(no_item):
        lines.append(f"  [{skill}] = {{")
        for spell in sorted(no_item[skill]):
            n, reg, low, high = no_item[skill][spell]
            lines.append(f"    [{spell}] = {{ {lua_str(n)}, \"{reg}\", {low}, {high} }},")
        lines.append("  },")
    lines.append("}")
    # time-gated recipes (transmutes, Mooncloth...): cooldown in seconds, the longer of spell and category
    known = {spell for recipes in by_skill.values() for spell in recipes}
    lines.append("-- [spell] = cooldown in seconds (time-gated recipes only)")
    lines.append("AX.COOLDOWN = {")
    for r in sorted(table("SpellCooldowns"), key=lambda r: int(r["SpellID"])):
        spell = int(r["SpellID"])
        cd = max(int(r["RecoveryTime"] or 0), int(r["CategoryRecoveryTime"] or 0)) // 1000
        if spell in known and cd >= 60:
            lines.append(f"  [{spell}] = {cd},")
    lines.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    for skill in sorted(by_skill, key=lambda s: -len(by_skill[s])):
        print(f"{skills[skill]['DisplayName_lang']:<20} {len(by_skill[skill])}")
    print(f"{total} recipes, {sum(len(v) for v in no_item.values())} no-item recipes -> {OUT}")


if __name__ == "__main__":
    build()
