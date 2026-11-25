"""AuctionX parser: reads the addon's SavedVariables, keeps every scan in SQLite,
and writes latest.json for Claude. Stdlib only.

    python axparse.py            # parse once
    python axparse.py --watch    # re-parse whenever WoW writes the file (/reload, logout)

Importable (e.g. by a future MCP server): load_sv, ingest, export, ladder, buy_up_to,
load_recipes, craft_ranking.
"""
import argparse
import glob
import json
import os
import re
import sqlite3
import sys
import time

WOW = r"C:\Program Files (x86)\World of Warcraft\_forever_"
WOWS = [WOW, r"D:\Games\World of Warcraft\_forever_"]  # old PC, new PC
HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")


# --------------------------------------------------------------------------
# SavedVariables (a Lua table literal) -> Python
# --------------------------------------------------------------------------
_TOKEN = re.compile(r"""
    \s+ | --\[\[.*?\]\] | --[^\n]* |                       # space, comments
    (?P<str>"(?:\\.|[^"\\])*") |
    (?P<num>-?(?:0x[0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)) |
    (?P<name>[A-Za-z_][A-Za-z0-9_]*) |
    (?P<sym>[{}\[\]=,;])
""", re.X | re.S)

_ESC = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'", "\n": "\n", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}


def _unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c != "\\":
            out.append(c)
            i += 1
            continue
        nxt = s[i + 1]
        if nxt.isdigit():
            m = re.match(r"\d{1,3}", s[i + 1:])
            out.append(chr(int(m.group())))
            i += 1 + len(m.group())
        else:
            out.append(_ESC.get(nxt, nxt))
            i += 2
    # the file is read as latin-1, so raw UTF-8 and \ddd escapes are both bytes here
    return "".join(out).encode("latin-1").decode("utf-8", "replace")


def _tokens(text):
    for m in _TOKEN.finditer(text):
        kind = m.lastgroup
        if kind:
            yield kind, m.group(kind)


def load_sv(path):
    """Returns {global name: value}. Lua tables become dicts, or lists when keys are 1..n."""
    with open(path, encoding="latin-1") as f:
        toks = list(_tokens(f.read()))
    pos = 0

    def peek():
        return toks[pos] if pos < len(toks) else (None, None)

    def take(expect=None):
        nonlocal pos
        tok = toks[pos]
        if expect and tok[1] != expect:
            raise ValueError(f"expected {expect!r}, got {tok[1]!r} at token {pos}")
        pos += 1
        return tok

    def value():
        kind, v = take()
        if kind == "str":
            return _unescape(v[1:-1])
        if kind == "num":
            n = float(int(v, 16)) if v.lower().startswith(("0x", "-0x")) else float(v)
            return int(n) if n.is_integer() and "." not in v and "e" not in v.lower() else n
        if kind == "name":
            return {"true": True, "false": False, "nil": None}.get(v, v)
        if v == "{":
            return table()
        raise ValueError(f"unexpected {v!r} at token {pos}")

    def table():
        d, n = {}, 1
        while peek()[1] != "}":
            if peek()[1] == "[":
                take("[")
                k = value()
                take("]")
                take("=")
                d[k] = value()
            elif peek()[0] == "name" and pos + 1 < len(toks) and toks[pos + 1][1] == "=":
                k = take()[1]
                take("=")
                d[k] = value()
            else:
                d[n] = value()
                n += 1
            if peek()[1] in (",", ";"):
                take()
        take("}")
        if d and all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[i] for i in range(1, len(d) + 1)]
        return d

    out = {}
    while pos < len(toks):
        name = take()[1]
        take("=")
        out[name] = value()
    return out


# --------------------------------------------------------------------------
# Ladders: "unit:qty[:own],..." ascending; summaries "S<min>:<qty>:<median>:<tiers>"
# --------------------------------------------------------------------------
def ladder(s):
    """[(unit_copper, qty, own), ...] ascending; [] for a summary."""
    if not s or s.startswith("S"):
        return []
    out = []
    for tier in s.split(","):
        parts = [int(x) for x in tier.split(":")]
        out.append((parts[0], parts[1], parts[2] if len(parts) > 2 else 0))
    return out


def stats(s):
    """(min, qty, median, tiers) of a ladder or summary, or None."""
    if not s:
        return None
    if s.startswith("S"):
        return tuple(int(x) for x in s[1:].split(":"))
    tiers = ladder(s)
    total = sum(q for _, q, _ in tiers)
    run = 0
    median = tiers[-1][0]
    for p, q, _ in tiers:
        run += q
        if run >= total / 2:
            median = p
            break
    return tiers[0][0], total, median, len(tiers)


def buy_up_to(s, max_unit):
    """(units, total cost, next ask or None) for buying everything at or below max_unit."""
    qty = cost = 0
    for p, q, _ in ladder(s):
        if p > max_unit:
            return qty, cost, p
        qty += q
        cost += p * q
    return qty, cost, None


def gone_units(before, after):
    """Units that left the board between two ladders, tier by tier (sales + cancels + expiries)."""
    b = {p: q for p, q, _ in ladder(before)}
    a = {p: q for p, q, _ in ladder(after)}
    return sum(max(0, q - a.get(p, 0)) for p, q in b.items())


# --------------------------------------------------------------------------
# SQLite
# --------------------------------------------------------------------------
SCHEMA = """
CREATE TABLE IF NOT EXISTS items (id INTEGER PRIMARY KEY, name TEXT, quality INTEGER, sell INTEGER);
CREATE TABLE IF NOT EXISTS scans (house TEXT, t INTEGER, kind TEXT, source TEXT, auctions INTEGER,
    summary INTEGER, PRIMARY KEY (house, t, kind));
CREATE TABLE IF NOT EXISTS ladders (house TEXT, t INTEGER, kind TEXT, item_id INTEGER, ladder TEXT,
    min INTEGER, qty INTEGER, median INTEGER, tiers INTEGER, PRIMARY KEY (house, t, kind, item_id));
CREATE INDEX IF NOT EXISTS ladders_item ON ladders (house, item_id, t);
CREATE TABLE IF NOT EXISTS chars (key TEXT PRIMARY KEY, house TEXT, t INTEGER, json TEXT);
CREATE TABLE IF NOT EXISTS plan (id INTEGER PRIMARY KEY CHECK (id = 1), t INTEGER, raw TEXT);
CREATE TABLE IF NOT EXISTS vendor (id INTEGER PRIMARY KEY, price REAL);
"""


def connect(path=os.path.join(DATA, "auctionx.db")):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    db = sqlite3.connect(path)
    db.executescript(SCHEMA)
    if "sell" not in [r[1] for r in db.execute("PRAGMA table_info(items)")]:  # databases from before deposits
        db.execute("ALTER TABLE items ADD COLUMN sell INTEGER")
    return db


def _items(d):
    """Lua tables with integer keys may come back as lists (1..n) or dicts."""
    if isinstance(d, list):
        return dict(enumerate(d, 1))
    return d or {}


def ingest(db, sv):
    """Copies everything from the AuctionXDB table into SQLite. Never deletes: the
    addon thins its own history, the database keeps what it saw. A summarized
    record never overwrites a detailed ladder already stored."""
    root = sv.get("AuctionXDB") or {}
    for item_id, it in _items(root.get("items")).items():
        db.execute("INSERT INTO items VALUES (?,?,?,?) ON CONFLICT(id) DO UPDATE SET "
                   "name=COALESCE(excluded.name, name), quality=COALESCE(excluded.quality, quality), "
                   "sell=COALESCE(excluded.sell, sell)",
                   (int(item_id), it.get("n"), it.get("q"), it.get("v")))
    for house, h in (root.get("houses") or {}).items():
        for scan in h.get("scans") or []:
            t, kind = int(scan["t"]), scan["kind"]
            db.execute("INSERT OR IGNORE INTO scans VALUES (?,?,?,?,?,?)",
                       (house, t, kind, scan.get("by"), scan.get("n"), 1 if scan.get("summary") else 0))
            for item_id, s in _items(scan.get("items")).items():
                st = stats(s)
                if not st:
                    continue
                row = (house, t, kind, int(item_id), s, *st)
                if s.startswith("S"):
                    db.execute("INSERT OR IGNORE INTO ladders VALUES (?,?,?,?,?,?,?,?,?)", row)
                else:
                    db.execute("INSERT OR REPLACE INTO ladders VALUES (?,?,?,?,?,?,?,?,?)", row)
    chars = root.get("chars") or {}
    if chars:
        db.execute("DELETE FROM chars WHERE key NOT IN (%s)" % ",".join("?" * len(chars)), list(chars))
    for key, c in chars.items():
        db.execute("INSERT OR REPLACE INTO chars VALUES (?,?,?,?)",
                   (key, c.get("house"), c.get("t"), json.dumps(c, default=str)))
    for item_id, price in _items(root.get("vendor")).items():
        db.execute("INSERT OR REPLACE INTO vendor VALUES (?,?)", (int(item_id), price))
    plan = root.get("plan")
    if plan:
        db.execute("INSERT OR REPLACE INTO plan VALUES (1,?,?)", (plan.get("t"), plan.get("raw")))
    db.commit()


# --------------------------------------------------------------------------
# TradeSkillMaster: AppData.lua that the TSM desktop app keeps synced.
# --------------------------------------------------------------------------
TSM_APPDATA = os.path.join(WOW, "Interface", "AddOns", "TradeSkillMaster_AppHelper", "AppData.lua")
_TSM_FIELDS = {"marketValue": "market", "minBuyout": "min_buyout", "numAuctions": "num_auctions",
               "marketValueRecent": "recent", "historical": "historical", "regionMarketValue": "region_market",
               "regionSale": "region_sale", "regionSoldPerDay": "region_sold_per_day",
               "regionSalePercent": "region_sale_rate", "regionHistorical": "region_historical"}


def _tsm_num(v):
    v = v.strip()
    if len(v) > 6:
        return int(v[-6:], 32) + int(v[:-6], 32) * 2 ** 30
    return int(v, 32)


def load_tsm(path=TSM_APPDATA):
    """({item_id: {field: value}}, newest download time). Prices in copper; sold per day in units;
    sale rate 0-1. Realm fields: market, min_buyout, num_auctions, recent, historical. Base items only."""
    out, synced = {}, 0
    if not os.path.exists(path):
        return out, synced
    text = open(path, encoding="utf-8").read()
    for m in re.finditer(r'LoadData\("(\w+)","[^"]*",\[\[return \{downloadTime=(\d+),fields=\{([^}]*)\},data=\{(.*?)\}\}\]\]\)',
                         text, re.S):
        fields = [f.strip('"') for f in m.group(3).split(",")]
        synced = max(synced, int(m.group(2)))
        for row in re.findall(r"\{([^{}]*)\}", m.group(4)):
            parts = row.split(",")
            if not parts[0].isdigit():
                continue  # item variants ("i:123::i1")
            it = out.setdefault(int(parts[0]), {})
            for f, v in zip(fields[1:], parts[1:]):
                if f in _TSM_FIELDS:
                    n = _tsm_num(v)
                    it[_TSM_FIELDS[f]] = n / 1000 if f in ("regionSoldPerDay", "regionSalePercent") else n
    return out, synced


# --------------------------------------------------------------------------
# Crafting: the same maths as Crafts.lua, so Claude and the window agree.
# --------------------------------------------------------------------------
RECIPES_LUA = os.path.join(HERE, "AuctionX", "Recipes.lua")
VENDOR_SEED = {2320: 10, 2321: 100, 4291: 500, 8343: 2000, 14341: 5000, 2678: 10, 159: 25}
AH_CUT, SPIKE = 0.95, 1.5
DEPOSIT, SALE_RATE = 0.6, 0.5  # 24 h deposit = 60% of vendor sell price; default chance a listing sells
FRESH = 2 * 3600  # a scanned ladder older than this loses to TSM's min buyout


def load_recipes(path=RECIPES_LUA):
    """{skill_name: [(spell, name, out_item, count, [(reagent, qty), ...]), ...]}"""
    out, prof = {}, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r'\s*\[(\d+)\] = \{ name = "(.*)", recipes', line)
            if m:
                prof = out.setdefault(m.group(2), [])
                continue
            m = re.match(r'\s*\[(\d+)\] = \{ "((?:\\.|[^"\\])*)", (\d+), (\d+), "([\d:,]+)"(?:, \d+, \d+)? \}', line)
            if m and prof is not None:
                reg = [tuple(int(x) for x in r.split(":")) for r in m.group(5).split(",")]
                prof.append((int(m.group(1)), m.group(2).replace('\\"', '"').replace('\\\\', '\\'), int(m.group(3)), int(m.group(4)), reg))
    return out


def post_price(s):
    """Undercut the lowest tier by 1c, skipping a tiny (<= 3 units) tier >20% under the next."""
    tiers = ladder(s)
    if not tiers:
        st = stats(s)
        return max(1, st[0] - 1) if st else None
    skipped = 0
    for i in range(len(tiers) - 1):
        skipped += tiers[i][1]
        if skipped > 3:
            break
        if tiers[i + 1][0] > tiers[i][0] * 1.2:
            return max(1, tiers[i + 1][0] - 1)
    return max(1, tiers[0][0] - 1)


def unit_cost(s, need, vendor=None):
    """(total, top AH unit paid, units not covered) walking the cheapest listings, vendor caps."""
    total, top, left = 0, None, need
    tiers = ladder(s)
    if not tiers and stats(s):  # an old summary: its lowest price for what was listed
        mn, qty = stats(s)[:2]
        tiers = [(mn, qty, 0)]
    for p, q, _ in tiers:
        if left <= 0 or (vendor and p >= vendor):
            break
        take = min(left, q)
        total, left, top = total + take * p, left - take, p
    if left > 0 and vendor:
        total, left = total + left * vendor, 0
    return total, top, left


def craft_ranking(recipes, items, usual, vendor, known, sell=None, sale_rate=None):
    """Every recipe with a product price, best profit first, per profession."""
    out = {}
    for prof, recs in recipes.items():
        rows = []
        for spell, name, item, count, reg in recs:
            it = items.get(item)
            post = post_price(it["ladder_s"]) if it else None
            unit = post or usual.get(item)
            if not unit:
                continue
            spike = bool(post and usual.get(item) and post > usual[item] * SPIKE)
            if spike:
                unit = usual[item]
            cost, missing, mats = 0, False, []
            for rid, qty in reg:
                v = vendor.get(rid)
                total, top, left = unit_cost(items[rid]["ladder_s"] if rid in items else "", qty, v)
                cost += total
                missing = missing or left > 0
                mats.append({"id": rid, "qty": qty, "cost": total, "top": top, "vendor": v, "short": left})
            sale = unit * count * AH_CUT
            # deposit is refunded on a sale: it costs deposit x the chance of not selling
            deposit = (sell or {}).get(item, 0) * DEPOSIT * count
            deposit_cost = deposit * (1 - (sale_rate or {}).get(item, SALE_RATE))
            rows.append({"spell": spell, "name": name, "item": item, "count": count, "cost": cost,
                         "sale": round(sale), "deposit": round(deposit), "profit": round(sale - cost - deposit_cost), "spike": spike,
                         "missing_mats": missing, "known": known.get(str(spell)) or known.get(name),
                         "listed": it["qty"] if it else 0, "gone_per_day": it.get("gone_per_day") if it else None,
                         "mats": mats})
        rows.sort(key=lambda r: (r["missing_mats"], -r["profit"]))
        if rows:
            out[prof] = rows
    return out


# --------------------------------------------------------------------------
# latest.json: what Claude reads first
# --------------------------------------------------------------------------
def gone_per_day(db, house, item_id, since):
    """Units leaving the board per day, from consecutive detailed full scans
    (<= 48 h apart). Counts cancels and expiries too, so it reads high."""
    rows = db.execute(
        "SELECT l.t, l.ladder FROM ladders l JOIN scans s USING (house, t, kind) "
        "WHERE l.house=? AND l.item_id=? AND l.kind='full' AND s.summary=0 AND l.t>=? ORDER BY l.t",
        (house, item_id, since)).fetchall()
    gone = secs = 0
    for (t1, s1), (t2, s2) in zip(rows, rows[1:]):
        if t2 - t1 <= 48 * 3600:
            gone += gone_units(s1, s2)
            secs += t2 - t1
    return round(gone * 86400 / secs, 1) if secs >= 3600 else None


def export(db, path=os.path.join(DATA, "latest.json"), now=None):
    now = now or int(time.time())
    names = dict(db.execute("SELECT id, name FROM items"))
    out = {"generated": now, "money_unit": "copper per item", "houses": {}, "chars": {}, "plan": None}
    for key, house, t, js in db.execute("SELECT key, house, t, json FROM chars"):
        out["chars"][key] = json.loads(js)
    p = db.execute("SELECT t, raw FROM plan").fetchone()
    if p:
        out["plan"] = {"t": p[0], "raw": p[1]}
    for (house,) in db.execute("SELECT DISTINCT house FROM scans").fetchall():
        last_full = db.execute("SELECT MAX(t) FROM scans WHERE house=? AND kind='full'", (house,)).fetchone()[0]
        items = {}
        # newest detailed ladder per item (a summary only if nothing better)
        rows = db.execute(
            "SELECT item_id, t, kind, ladder, min, qty, median, tiers FROM ladders WHERE house=? "
            "ORDER BY item_id, ladder LIKE 'S%' DESC, t", (house,)).fetchall()
        for item_id, t, kind, s, mn, qty, med, ntiers in rows:
            items[item_id] = {"name": names.get(item_id), "seen": t, "source": kind, "min": mn, "qty": qty,
                              "median": med, "tiers": ntiers, "ladder": [list(x) for x in ladder(s)]}
        for item_id, it in items.items():
            it["gone_per_day"] = gone_per_day(db, house, item_id, now - 7 * 86400)
        tsm, synced = load_tsm()
        crafts = {}
        if os.path.exists(RECIPES_LUA):
            usual = {}
            for item_id, mins in db.execute("SELECT item_id, GROUP_CONCAT(min) FROM ladders WHERE house=? AND t>=? "
                                            "GROUP BY item_id", (house, now - 7 * 86400)):
                v = sorted(int(x) for x in mins.split(","))
                usual[item_id] = v[(len(v) - 1) // 2]
            vendor = {**VENDOR_SEED, **dict(db.execute("SELECT id, price FROM vendor"))}
            known = {}
            for key, c in out["chars"].items():
                if c.get("house") not in (None, house):
                    continue
                for recs in (c.get("recipes") or {}).values():
                    for k, r in (recs.items() if isinstance(recs, dict) else enumerate(recs, 1)):
                        known.setdefault(str(k), []).append(key)
                        if isinstance(r, dict) and r.get("name"):
                            known.setdefault(r["name"], []).append(key)
            lad = {k: dict(v, ladder_s=",".join(":".join(map(str, t)) for t in v["ladder"]) or
                           "S%d:%d:%d:%d" % (v["min"], v["qty"], v["median"], v["tiers"])) for k, v in items.items()}
            # TSM, like the addon: market value is the usual price; its min buyout stands in for
            # a ladder older than FRESH; region sold per day is the sales rate.
            for item_id, ts in tsm.items():
                own_usual = usual.get(item_id)
                usual[item_id] = ts.get("market") or own_usual or ts.get("region_market")
                it = lad.get(item_id)
                if ts.get("min_buyout") and (not it or now - it["seen"] >= FRESH):
                    lad[item_id] = dict(it or {}, ladder_s="%d:%d" % (ts["min_buyout"], ts.get("num_auctions") or 10 ** 9),
                                        qty=ts.get("num_auctions") or 0, seen=synced)
                if ts.get("region_sold_per_day") is not None:
                    lad.setdefault(item_id, {"ladder_s": "", "qty": 0})["gone_per_day"] = ts["region_sold_per_day"]
            usual = {k: v for k, v in usual.items() if v}
            sell = {k: v for k, v in db.execute("SELECT id, sell FROM items WHERE sell IS NOT NULL")}
            rate = {k: ts["region_sale_rate"] for k, ts in tsm.items() if ts.get("region_sale_rate") is not None}
            crafts = craft_ranking(load_recipes(), lad, usual, vendor, known, sell, rate)
        for item_id, it in items.items():
            if item_id in tsm:
                it["tsm"] = tsm[item_id]
        out["houses"][house] = {"last_full_scan": last_full, "tsm_synced": synced or None,
                                "items": {str(k): v for k, v in items.items()},
                                "crafts": crafts}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"))
    os.replace(tmp, path)
    return out


def find_sv(wow=None):
    paths = [p for w in ([wow] if wow else WOWS)
             for p in glob.glob(os.path.join(w, "WTF", "Account", "*", "SavedVariables", "AuctionX.lua"))]
    return max(paths, key=os.path.getmtime) if paths else None


def run(sv_path, db_path, json_path):
    db = connect(db_path)
    ingest(db, load_sv(sv_path))
    out = export(db, json_path)
    n = sum(len(h["items"]) for h in out["houses"].values())
    print(f"{time.strftime('%H:%M:%S')} parsed {sv_path}: {n} items -> {json_path}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--sv", help="AuctionX.lua SavedVariables (default: newest under the WoW Forever WTF folder)")
    ap.add_argument("--db", default=os.path.join(DATA, "auctionx.db"))
    ap.add_argument("--json", default=os.path.join(DATA, "latest.json"))
    ap.add_argument("--watch", action="store_true", help="re-parse whenever the file changes")
    a = ap.parse_args()
    sv = a.sv or find_sv()
    if not sv or not os.path.exists(sv):
        sys.exit("No AuctionX.lua yet: log in with the addon enabled, then /reload.")
    run(sv, a.db, a.json)
    if a.watch:
        last = os.path.getmtime(sv)
        while True:
            time.sleep(5)
            m = os.path.getmtime(sv)
            if m != last:
                time.sleep(1)  # let WoW finish writing
                last = m
                try:
                    run(sv, a.db, a.json)
                except Exception as e:  # a half-written file: try again on the next change
                    print("parse failed:", e)


if __name__ == "__main__":
    main()
