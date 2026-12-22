"""AuctionX parser: reads the addon's SavedVariables, keeps every scan in SQLite,
and writes latest.json for Claude. Stdlib only.

    python axparse.py                    # parse once
    python axparse.py --watch            # re-parse whenever WoW writes the file (/reload, logout)
    python axparse.py --watch --serve    # also the shared database for the other PC (tools/install-sync.ps1)

Importable (e.g. by a future MCP server): load_sv, ingest, export, ladder, buy_up_to,
load_recipes, craft_ranking.
"""
import argparse
import base64
import email.utils
import glob
import gzip
import itertools
import json
import os
import re
import shutil
import sqlite3
import sys
import time
import urllib.error
import urllib.request
import zlib

WOW = r"C:\Program Files (x86)\World of Warcraft\_forever_"
WOWS = [WOW, r"D:\Games\World of Warcraft\_forever_"]  # common install locations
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


def bought_units(before, after):
    """Units most likely bought between two ladders: buyers take the cheapest first, so only drops at
    tiers priced at or under the cheapest earlier tier still listed count (higher ones were cancelled
    or expired); with nothing left listed, only the cheapest tier. Still counts a cancel and repost at
    the same price, so it stays an upper bound (the auction-id count in sold_between is exact)."""
    b = ladder(before)
    a = {p: q for p, q, _ in ladder(after)}
    if not b:
        return 0
    kept = [p for p, _, _ in b if a.get(p, 0) > 0]
    floor = min(kept) if kept else b[0][0]
    return sum(max(0, q - a.get(p, 0)) for p, q, _ in b if p <= floor)


# --------------------------------------------------------------------------
# SQLite: the shared price database. Every scan keeps its full ladders,
# zlib-compressed: one blob of ladders and one of per-item stats per scan.
# `daily` (one row per item per day) and `latest` (newest ladder per item)
# are derived from them for fast charts and exports.
# --------------------------------------------------------------------------
SCHEMA = """
CREATE TABLE IF NOT EXISTS items (id INTEGER PRIMARY KEY, name TEXT, quality INTEGER, sell INTEGER);
CREATE TABLE IF NOT EXISTS scans (id INTEGER PRIMARY KEY, house TEXT, t INTEGER, kind TEXT, source TEXT,
    auctions INTEGER, summary INTEGER, pc TEXT, items INTEGER, UNIQUE (house, t, kind));
CREATE TABLE IF NOT EXISTS scan_ladders (scan_id INTEGER PRIMARY KEY, data BLOB);
CREATE TABLE IF NOT EXISTS scan_stats (scan_id INTEGER PRIMARY KEY, data BLOB);
CREATE TABLE IF NOT EXISTS daily (house TEXT, item_id INTEGER, day INTEGER, min INTEGER, qty INTEGER,
    median INTEGER, n INTEGER, PRIMARY KEY (house, item_id, day)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS latest (house TEXT, item_id INTEGER, t INTEGER, kind TEXT, ladder TEXT,
    PRIMARY KEY (house, item_id)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS tsm_snaps (id INTEGER PRIMARY KEY, section TEXT, scope TEXT, t INTEGER,
    fields TEXT, full INTEGER, data BLOB, UNIQUE (section, scope, t));
CREATE TABLE IF NOT EXISTS tsm_log (t INTEGER, item_id INTEGER, min_buyout INTEGER, num_auctions INTEGER,
    market INTEGER, PRIMARY KEY (item_id, t)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS chars (key TEXT PRIMARY KEY, house TEXT, t INTEGER, json TEXT);
CREATE TABLE IF NOT EXISTS plan (id INTEGER PRIMARY KEY CHECK (id = 1), t INTEGER, raw TEXT);
CREATE TABLE IF NOT EXISTS vendor (id INTEGER PRIMARY KEY, price REAL);
CREATE TABLE IF NOT EXISTS hourly (house TEXT, hour INTEGER, auctions INTEGER, data BLOB,
    PRIMARY KEY (house, hour)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS api_last (house TEXT PRIMARY KEY, t INTEGER, data BLOB);
CREATE TABLE IF NOT EXISTS sales (house TEXT, t INTEGER, dt INTEGER, exact INTEGER, data BLOB,
    PRIMARY KEY (house, t)) WITHOUT ROWID;
"""


def pack(d):
    """{key: text} -> compressed blob of "key<TAB>text" lines."""
    return zlib.compress("\n".join("%s\t%s" % kv for kv in d.items()).encode("utf-8"), 9)


def unpack(blob, key=int):
    out = {}
    if blob:
        for line in zlib.decompress(blob).decode("utf-8").split("\n"):
            if line:
                k, v = line.split("\t", 1)
                out[key(k)] = v
    return out


def _cols(db, table):
    return [r[1] for r in db.execute("PRAGMA table_info(%s)" % table)]


def connect(path=os.path.join(DATA, "auctionx.db")):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    db = sqlite3.connect(path, timeout=30)
    if "ladders" in [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")]:
        db.close()
        _migrate_v1(path)
        db = sqlite3.connect(path, timeout=30)
    db.executescript(SCHEMA)
    if db.execute("PRAGMA user_version").fetchone()[0] < 1:
        # 3.23.0: sales counted before the cheapest-first rule took every cancel for a sale (busy potions
        # showed several times the region's daily sales). Their auction ids weren't kept, so those rows
        # go, and backfill_sales re-estimates the same hours from the stored ladders (exact = 0).
        db.execute("DELETE FROM sales")
        db.execute("PRAGMA user_version = 1")
        db.commit()
    if "sell" not in _cols(db, "items"):  # databases from before deposits
        db.execute("ALTER TABLE items ADD COLUMN sell INTEGER")
    if not db.execute("SELECT 1 FROM hourly LIMIT 1").fetchone():  # databases from before Timed Trades
        _rebuild_hourly(db, {(h, t // 3600) for h, t in db.execute(
            "SELECT house, t FROM scans WHERE kind IN ('api','full') AND summary=0 AND t>=?",
            (int(time.time()) - TIMED_KEEP,)).fetchall()})
        db.commit()
    return db


def _migrate_v1(path):
    """The first database kept one uncompressed row per item per scan. Converts it in place
    (a copy of the old file is kept as auctionx-v1-backup.db)."""
    backup = os.path.join(os.path.dirname(os.path.abspath(path)), "auctionx-v1-backup.db")
    if not os.path.exists(backup):
        shutil.copy2(path, backup)
    db = sqlite3.connect(path)
    db.executescript("ALTER TABLE scans RENAME TO scans_v1;" + SCHEMA)
    old = db.execute("SELECT house, t, kind, source, auctions, summary FROM scans_v1 ORDER BY t").fetchall()
    touched = set()
    for house, t, kind, source, auctions, summary in old:
        lad = dict(db.execute("SELECT item_id, ladder FROM ladders WHERE house=? AND t=? AND kind=?", (house, t, kind)))
        sid = db.execute("INSERT INTO scans (house, t, kind, source, auctions, summary) VALUES (?,?,?,?,?,?)",
                         (house, t, kind, source, auctions, summary)).lastrowid
        _store_scan(db, sid, house, t, kind, lad)
        touched.add((house, t // 86400))
    _rebuild_daily(db, touched)
    db.executescript("DROP TABLE ladders; DROP TABLE scans_v1;")
    db.commit()
    db.execute("VACUUM")
    db.close()


def _items(d):
    """Lua tables with integer keys may come back as lists (1..n) or dicts."""
    if isinstance(d, list):
        return dict(enumerate(d, 1))
    return d or {}


def _store_scan(db, sid, house, t, kind, lad, latest=True):
    """Writes a scan's ladders {item_id: ladder} and stats blobs and updates `latest` (unless told not to)."""
    st = {}
    for item_id, s in lad.items():
        x = stats(s)
        if x:
            st[item_id] = "%d %d %d %d" % x
    db.execute("INSERT OR REPLACE INTO scan_ladders VALUES (?,?)", (sid, pack(lad)))
    db.execute("INSERT OR REPLACE INTO scan_stats VALUES (?,?)", (sid, pack(st)))
    db.execute("UPDATE scans SET items=? WHERE id=?", (len(lad), sid))
    for item_id, s in lad.items() if latest else ():
        summary = s.startswith("S")
        # newest detailed ladder wins; a summary only replaces another summary (or nothing)
        db.execute("INSERT INTO latest VALUES (?,?,?,?,?) ON CONFLICT(house, item_id) DO UPDATE SET "
                   "t=excluded.t, kind=excluded.kind, ladder=excluded.ladder WHERE "
                   + ("latest.ladder LIKE 'S%' AND excluded.t >= latest.t" if summary else
                      "latest.ladder LIKE 'S%' OR excluded.t >= latest.t"),
                   (house, item_id, t, kind, s))
    if kind in TIMED_KINDS:
        _rebuild_hourly(db, {(house, t // 3600)})


def scan_stats(db, sid):
    """{item_id: (min, qty, median, tiers)} of one scan."""
    return {k: tuple(int(x) for x in v.split()) for k, v in unpack(
        (db.execute("SELECT data FROM scan_stats WHERE scan_id=?", (sid,)).fetchone() or [None])[0]).items()}


def scan_ladders(db, sid):
    """{item_id: ladder string} of one scan."""
    return unpack((db.execute("SELECT data FROM scan_ladders WHERE scan_id=?", (sid,)).fetchone() or [None])[0])


def _rebuild_daily(db, touched):
    """Recomputes `daily` for each (house, day): lowest min, average units, median of medians, scans."""
    for house, day in touched:
        per = {}
        for (sid,) in db.execute("SELECT id FROM scans WHERE house=? AND t>=? AND t<?",
                                 (house, day * 86400, (day + 1) * 86400)).fetchall():
            for item_id, (mn, qty, med, _) in scan_stats(db, sid).items():
                per.setdefault(item_id, []).append((mn, qty, med))
        db.execute("DELETE FROM daily WHERE house=? AND day=?", (house, day))
        db.executemany("INSERT INTO daily VALUES (?,?,?,?,?,?,?)", [
            (house, item_id, day, min(v[0] for v in vals), round(sum(v[1] for v in vals) / len(vals)),
             sorted(v[2] for v in vals)[(len(vals) - 1) // 2], len(vals)) for item_id, vals in per.items()])


def ingest(db, sv, pc=None):
    """Copies everything from the AuctionXDB table into SQLite. Never deletes: the
    addon thins its own history, the database keeps what it saw. A summarized
    record never overwrites a detailed ladder already stored; a scan seen from
    both PCs is merged item by item."""
    root = sv.get("AuctionXDB") or {}
    for item_id, it in _items(root.get("items")).items():
        db.execute("INSERT INTO items VALUES (?,?,?,?) ON CONFLICT(id) DO UPDATE SET "
                   "name=COALESCE(excluded.name, name), quality=COALESCE(excluded.quality, quality), "
                   "sell=COALESCE(excluded.sell, sell)",
                   (int(item_id), it.get("n"), it.get("q"), it.get("v")))
    touched = set()
    for house, h in (root.get("houses") or {}).items():
        for scan in h.get("scans") or []:
            t, kind = int(scan["t"]), scan["kind"]
            incoming = {int(k): s for k, s in _items(scan.get("items")).items() if s and stats(s)}
            row = db.execute("SELECT id, summary FROM scans WHERE house=? AND t=? AND kind=?", (house, t, kind)).fetchone()
            if row:
                sid, summary = row
                if summary == 0 and scan.get("summary"):
                    continue  # nothing a summary can add to a detailed scan we have
                lad = scan_ladders(db, sid)
                changed = False
                for k, s in incoming.items():
                    if k not in lad or (lad[k].startswith("S") and not s.startswith("S")):
                        lad[k], changed = s, True
                if not changed:
                    continue
                if not scan.get("summary"):
                    db.execute("UPDATE scans SET summary=0 WHERE id=?", (sid,))
            else:
                sid = db.execute("INSERT INTO scans (house, t, kind, source, auctions, summary, pc) VALUES (?,?,?,?,?,?,?)",
                                 (house, t, kind, scan.get("by"), scan.get("n"), 1 if scan.get("summary") else 0,
                                  pc)).lastrowid
                lad = incoming
            _store_scan(db, sid, house, t, kind, lad)
            touched.add((house, t // 86400))
    _rebuild_daily(db, touched)
    # Both PCs send their SavedVariables: a character's record is replaced only by a newer one.
    for key, c in (root.get("chars") or {}).items():
        db.execute("INSERT INTO chars VALUES (?,?,?,?) ON CONFLICT(key) DO UPDATE SET house=excluded.house, "
                   "t=excluded.t, json=excluded.json WHERE COALESCE(excluded.t, 0) >= COALESCE(chars.t, 0)",
                   (key, c.get("house"), c.get("t"), json.dumps(c, default=str)))
    for item_id, price in _items(root.get("vendor")).items():
        db.execute("INSERT OR REPLACE INTO vendor VALUES (?,?)", (int(item_id), price))
    plan = root.get("plan")
    if plan:
        db.execute("INSERT INTO plan VALUES (1,?,?) ON CONFLICT(id) DO UPDATE SET t=excluded.t, raw=excluded.raw "
                   "WHERE COALESCE(excluded.t, 0) >= COALESCE(plan.t, 0)", (plan.get("t"), plan.get("raw")))
    db.commit()
    return len(touched)


# --------------------------------------------------------------------------
# Another AH addon's price history (read-only import), found by shape, not by name:
# a SavedVariables table with realms[market].items[id].h = flat {time, market price, qty, sold, ...}
# (or .hs, the same numbers packed into one string, see unpack_history),
# and AddOns/*/Data.lua packs {market = "...", base = <day>, items = {[id] = "d,price,qty;..."}}
# (base 36, day = base + d). Stored as summary scans of kind 'import' (packs: kind 'api', since they
# are Blizzard API data and expire like it), history and charts only, never `latest`; an item-day the
# database already has from AuctionX's own scans is skipped.
# --------------------------------------------------------------------------
def history_files(sv_dir):
    """SavedVariables files in `sv_dir` that look like another addon's market history."""
    out = []
    for path in glob.glob(os.path.join(sv_dir, "*.lua")):
        if os.path.basename(path) != "AuctionX.lua":
            with open(path, encoding="latin-1") as f:
                head = f.read(4000)
            if '["realms"]' in head and '["indexVersion"]' in head:
                out.append(path)
    return out


def _table_with(sv, key):
    return next((v for v in sv.values() if isinstance(v, dict) and key in v), {})


def unpack_history(s):
    """A history saved packed (the other addon's newer versions): one string of comma-separated base-36
    numbers, 4 per point, each point's time the gap from the one before (the first in full). "-" before a
    number is its sign, "!" a number written out in full."""
    out, prev = [], None
    for i, tok in enumerate(t for t in s.split(",") if t):
        if tok[0] == "!":
            v = float(tok[1:])
            v = int(v) if v.is_integer() else v
        elif tok[0] == "-":
            v = -int(tok[1:], 36)
        else:
            v = int(tok, 36)
        if i % 4 == 0:
            if prev is not None:
                v += prev
            prev = v
        out.append(v)
    return out


def _history_points(sv_path):
    """{market: {item_id: {t: (price, qty, kind)}}} from the SavedVariables plus the same addon's daily packs
    for those markets (found in the AddOns folder of the same WoW install)."""
    out = {}
    for market, r in (_table_with(load_sv(sv_path), "realms").get("realms") or {}).items():
        for item_id, it in _items(r.get("items") if isinstance(r, dict) else None).items():
            h = it.get("h") or [] if isinstance(it, dict) else []
            h = [h[k] for k in sorted(h)] if isinstance(h, dict) else h
            if not h and isinstance(it, dict) and isinstance(it.get("hs"), str):
                h = unpack_history(it["hs"])  # saved packed
            for i in range(0, len(h) - 2, 4):
                if h[i + 1] > 0:
                    out.setdefault(market, {}).setdefault(int(item_id), {})[int(h[i])] = (int(h[i + 1]), int(h[i + 2]), "import")
    addons = os.path.join(os.path.dirname(sv_path), *[os.pardir] * 4, "Interface", "AddOns")
    for path in glob.glob(os.path.join(addons, "*", "Data.lua")):
        with open(path, encoding="latin-1") as f:
            m = re.search(r'market\s*=\s*"([^"]*)"', f.read(2000))
        if not m or m.group(1) not in out:
            continue
        pack = _table_with(load_sv(path), "market")
        items, base = out[m.group(1)], int(pack.get("base") or 0)
        # format 2 packs count `base` and each entry in slots of pack.slot seconds (6 hours), not days;
        # reading those as days put points 4x as far from 1970 (the 22nd century)
        slot = int(pack.get("slot") or 86400)
        newest = int(pack.get("t") or time.time())
        for item_id, s in _items(pack.get("items")).items():
            for entry in s.split(";"):
                f = entry.split(",")
                if len(f) == 3 and int(f[1], 36) > 0:  # the 2-field head is "now", already a day entry
                    t = min(newest, (base + int(f[0], 36)) * slot + slot // 2)
                    items.setdefault(int(item_id), {}).setdefault(t, (int(f[1], 36), int(f[2] or "0", 36), "api"))
    return out


def _import_house(db, market):
    """'US Roleplay PvP - Alliance' -> the one AuctionX house of that faction ('Alliance-18'), else None."""
    faction = market.rsplit(" - ", 1)[-1]
    houses = [h for (h,) in db.execute("SELECT DISTINCT house FROM scans WHERE kind != 'import'")
              if h.split("-")[0] == faction]
    return houses[0] if len(houses) == 1 else None


def import_history(db, sv_path):
    """Merges the other addon's history into the database. Re-running is safe. Returns points added."""
    added = 0
    for market, items in _history_points(sv_path).items():
        house = _import_house(db, market)
        if not house:
            log(f"history import: no single AuctionX house for {market}, skipped")
            continue
        own = set()
        for sid, t in db.execute("SELECT id, t FROM scans WHERE house=? AND summary=0", (house,)).fetchall():
            own.update((k, t // 86400) for k in scan_stats(db, sid))
        by_t = {}
        for item_id, pts in items.items():
            for t, (p, q, kind) in pts.items():
                if (item_id, t // 86400) not in own:
                    by_t.setdefault((t, kind), {})[item_id] = "S%d:%d:%d:1" % (p, q, p)
        touched = set()
        for (t, kind), lad in sorted(by_t.items()):
            row = db.execute("SELECT id FROM scans WHERE house=? AND t=? AND kind=?", (house, t, kind)).fetchone()
            if row:
                old = scan_ladders(db, row[0])
                new = {k: v for k, v in lad.items() if old.get(k) != v}
                if not new:
                    continue
                sid, lad = row[0], {**old, **new}
            else:
                new = lad
                sid = db.execute("INSERT INTO scans (house, t, kind, source, summary, pc) VALUES (?,?,?,"
                                 "'other addon',1,?)", (house, t, kind, PC)).lastrowid
            _store_scan(db, sid, house, t, kind, lad, latest=False)
            touched.add((house, t // 86400))
            added += len(new)
        _rebuild_daily(db, touched)
    db.commit()
    return added


# --------------------------------------------------------------------------
# Blizzard's Game Data API: snapshots of the Forever auction house, fetched off-game (no game
# requests, so no ban risk), stored as detailed scans of kind 'api'. Needs a free API client in
# data/blizzard_api.json (data/ is never committed). Blizzard's terms allow keeping its data at most
# 30 days: `prune_api` deletes older 'api' scans and rebuilds `daily` without them.
# --------------------------------------------------------------------------
API_FILE = os.path.join(DATA, "blizzard_api.json")
API_EVERY = 900  # polls every 15 min; Blizzard refreshes about hourly, an unchanged poll is one 304
API_KEEP = 30 * 86400
# US Roleplay PvP Alliance. Forever's house ids: PvP 110/113/116, Normal 111/114/117,
# Roleplay 119/120/121, Roleplay PvP 123/124/125 (Alliance/Horde/neutral); ruleset ids 1, 2, 3, 15.
API_DEFAULTS = {"region": "us", "ruleset": 15, "auction_house": 123, "house": "Alliance-18"}


def api_config(path=API_FILE):
    """{client_id, client_secret, region, ruleset, auction_house, house}, or None without the file."""
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8-sig") as f:
        return {**API_DEFAULTS, **json.load(f)}


def _get_json(url, headers, data=None):
    req = urllib.request.Request(url, data=data, headers={**headers, "Accept-Encoding": "gzip"})
    with urllib.request.urlopen(req, timeout=120) as r:
        body = r.read()
        if r.headers.get("Content-Encoding") == "gzip":
            body = gzip.decompress(body)
        return json.loads(body), r.headers


def api_ladders(auctions):
    """Blizzard auction rows -> {item_id: "unit:qty,..."} (all variants of an item share a ladder)."""
    tiers = {}
    for a in auctions:
        item = a.get("item")
        item = item.get("id") if isinstance(item, dict) else item
        qty = a.get("quantity") or 1
        unit = round(a.get("unit_price") or (a.get("buyout") or 0) / qty)  # bid-only auctions have no price
        if item and qty > 0 and unit > 0:
            t = tiers.setdefault(int(item), {})
            t[unit] = t.get(unit, 0) + qty
    return {k: ",".join("%d:%d" % pq for pq in sorted(v.items())) for k, v in tiers.items()}


def api_snapshot(cfg, since=None):
    """(ladders, auctions, t, Last-Modified) of the auction house now, or None if unchanged since `since`."""
    auth = base64.b64encode(("%s:%s" % (cfg["client_id"], cfg["client_secret"])).encode()).decode()
    token = _get_json("https://oauth.battle.net/token", {"Authorization": "Basic " + auth},
                      b"grant_type=client_credentials")[0]["access_token"]
    url = "https://%s.api.blizzard.com/data/wow/ruleset/%d/auctions/%d" % (
        cfg["region"], int(cfg["ruleset"]), int(cfg["auction_house"]))
    q = "?namespace=dynamic-forever-%s&locale=en_US" % cfg["region"]
    h = {"Authorization": "Bearer " + token}
    try:
        data, headers = _get_json(url + q, {**h, **({"If-Modified-Since": since} if since else {})})
    except urllib.error.HTTPError as e:
        if e.code == 304:
            return None
        raise
    rows = list(data.get("auctions") or [])
    com = data.get("commodities")
    rows += com if isinstance(com, list) else _get_json(url + "/commodities" + q, h)[0].get("auctions") or []
    lm = headers.get("Last-Modified")
    t = int(email.utils.parsedate_to_datetime(lm).timestamp()) if lm else int(time.time())
    return api_ladders(rows), len(rows), t, lm, api_auctions(rows)


def store_api(db, house, t, lad, n=None, now=None, auctions=None):
    """Stores one snapshot as a detailed 'api' scan (once per t), the units sold since the previous
    snapshot (`auctions` = api_auctions of it) and prunes expired Blizzard data."""
    if lad and not db.execute("SELECT 1 FROM scans WHERE house=? AND t=? AND kind='api'", (house, t)).fetchone():
        sid = db.execute("INSERT INTO scans (house, t, kind, source, auctions, summary, pc) VALUES "
                         "(?,?,'api','Blizzard API',?,0,?)", (house, t, n, PC)).lastrowid
        _store_scan(db, sid, house, t, "api", lad)
        _rebuild_daily(db, {(house, t // 86400)})
        if auctions:
            record_sales(db, house, t, auctions)
    prune_api(db, now or int(time.time()))
    db.commit()


# --------------------------------------------------------------------------
# Units sold, from consecutive Blizzard API snapshots. Each auction has an id:
# one whose quantity dropped was bought from; one that is gone was bought out
# (or cancelled: the API can't tell those apart) unless it may have run out of
# time, judged from its time-left band in the earlier snapshot. Sales land in
# `sales` (one row per snapshot, {item: units}); the addon gets them hourly as
# AuctionX_History.sold. Before a house has two snapshots with ids, the drop
# in each price tier between two stored API scans stands in (exact = 0:
# expiries count as sales there).
# --------------------------------------------------------------------------
SALES_GAP = 6 * 3600  # snapshots further apart than this: no sales counted for the gap
SALES_DAYS = 8  # hours of sales sent to the addon (yesterday in any time zone + a 7-day rate)
# an auction in this band may have expired if the snapshots are at least this many seconds apart
TIME_LEFT_MIN = {"SHORT": 0, "MEDIUM": 1800, "LONG": 7200, "VERY_LONG": 43200}


def api_auctions(rows):
    """Blizzard auction rows -> {auction id: "item,qty,time_left,unit,commodity"}, {} when the rows carry no
    ids. unit: price each in copper (0 for bid-only); commodity: 1 for rows from the commodities endpoint
    (they have a unit_price), else 0."""
    out = {}
    for a in rows:
        item = a.get("item")
        item = item.get("id") if isinstance(item, dict) else item
        if a.get("id") is not None and item:
            qty = a.get("quantity") or 1
            com = a.get("unit_price") is not None
            unit = round(a.get("unit_price") or (a.get("buyout") or 0) / qty)
            out[int(a["id"])] = "%d,%d,%s,%d,%d" % (int(item), qty, a.get("time_left") or "", unit, com)
    return out


def _auction(v):
    """One api_auctions value -> (item, qty, time_left, unit or None, commodity). Snapshots stored before
    3.23.0 have no price: unit None, commodity False (counted the old way)."""
    p = v.split(",")
    unit = int(p[3]) if len(p) > 4 and p[3] else None
    return int(p[0]), int(p[1]), p[2], unit or None, len(p) > 4 and p[4] == "1"


def sold_between(before, after, dt):
    """{item: units} bought between two api_auctions maps taken `dt` seconds apart.

    An auction whose quantity dropped was bought from (a cancel takes all of it). One that is gone
    may have run out of time (its time-left band) or been cancelled; for commodities the game always
    sells the cheapest listing first, so a gone commodity auction only counts as bought when no
    cheaper one from the earlier snapshot is still listed (else it was cancelled), when the whole
    book is gone only at the cheapest gone price, and not when a new auction of the same size at
    the same or a lower price stands in its place (a cancel and repost, the undercutting bots'
    habit). Before 3.23.0 every gone auction counted, and busy potions showed several times the
    region's whole daily sales."""
    before = {aid: _auction(v) for aid, v in before.items()}
    after = {aid: _auction(v) for aid, v in after.items()}
    floor, cheapest, new = {}, {}, {}
    for aid, (item, q, left, unit, com) in before.items():
        if not (com and unit):
            continue
        if aid in after:
            floor[item] = min(floor.get(item, unit), unit)
        elif dt < TIME_LEFT_MIN.get(left, 0):
            cheapest[item] = min(cheapest.get(item, unit), unit)
    for aid, (item, q, left, unit, com) in after.items():
        if com and unit and aid not in before:
            new.setdefault(item, []).append([q, unit])
    sold = {}
    for aid, (item, q, left, unit, com) in sorted(before.items(), key=lambda kv: (kv[1][3] or 0, kv[0])):
        now = after.get(aid)
        if now is not None:
            gone = q - now[1]
        elif dt >= TIME_LEFT_MIN.get(left, 0):
            gone = 0  # may have run out of time
        elif com and unit:
            gone = q
            if unit > floor.get(item, cheapest.get(item, unit)):
                gone = 0  # a cheaper listing stayed: this one was cancelled, not bought
            else:
                for n in new.get(item, ()):
                    if n[0] == q and n[1] <= unit:
                        n[0], gone = -1, 0  # reposted (each new auction stands in for one gone)
                        break
        else:
            gone = q
        if gone > 0:
            sold[item] = sold.get(item, 0) + gone
    return sold


def record_sales(db, house, t, auctions):
    """Sales since the house's previous snapshot into `sales`; keeps this snapshot for next time."""
    prev = db.execute("SELECT t, data FROM api_last WHERE house=?", (house,)).fetchone()
    before = unpack(prev[1]) if prev else {}
    # (a snapshot kept before 3.23.0 has no prices to tell cancels from sales: backfill_sales estimates
    # that hour instead)
    priced = all(v.count(",") >= 4 for v in itertools.islice(before.values(), 50))
    if prev and priced and 0 < t - prev[0] <= SALES_GAP:
        sold = sold_between(before, auctions, t - prev[0])
        db.execute("INSERT OR REPLACE INTO sales (house, t, dt, exact, data) VALUES (?,?,?,1,?)",
                   (house, t, t - prev[0], pack(sold)))
    if not prev or t > prev[0]:
        db.execute("INSERT OR REPLACE INTO api_last (house, t, data) VALUES (?,?,?)", (house, t, pack(auctions)))


def backfill_sales(db, now=None):
    """Tier-drop estimates (exact = 0) for stored API scan pairs of the last SALES_DAYS that have no
    sales row yet. Returns the rows added."""
    now = now or int(time.time())
    added = 0
    for (house,) in db.execute("SELECT DISTINCT house FROM scans WHERE kind='api'").fetchall():
        have = {t for (t,) in db.execute("SELECT t FROM sales WHERE house=?", (house,))}
        scans = db.execute("SELECT id, t FROM scans WHERE house=? AND kind='api' AND t>=? ORDER BY t",
                           (house, now - SALES_DAYS * 86400 - SALES_GAP)).fetchall()
        prev, prev_lad = None, None
        for sid, t in scans:
            lad = None
            if prev and t not in have and 0 < t - prev[1] <= SALES_GAP and t >= now - SALES_DAYS * 86400:
                before, lad = prev_lad or scan_ladders(db, prev[0]), scan_ladders(db, sid)
                sold = {k: n for k, s in before.items() if (n := bought_units(s, lad.get(k, "")))}
                db.execute("INSERT INTO sales (house, t, dt, exact, data) VALUES (?,?,?,0,?)",
                           (house, t, t - prev[1], pack(sold)))
                added += 1
            prev, prev_lad = (sid, t), lad
    db.execute("DELETE FROM sales WHERE t<?", (now - API_KEEP,))
    db.commit()
    return added


def sold_lua(db, now, houses=None):
    """The `sold` part of AuctionX_History: { [house] = { s = first UTC hour, c = "coverage per hour",
    i = { [itemId] = "hourGap,units;..." } } }, base 36. Coverage, one character per hour from s:
    0 = no data, 1 = counted from auction ids, 2 = estimated from tier drops (expiries included)."""
    out = ["sold = {"]
    start = (now - SALES_DAYS * 86400) // 3600
    for (house,) in db.execute("SELECT DISTINCT house FROM sales ORDER BY house").fetchall():
        if houses is not None and house not in houses:
            continue
        cover, items = {}, {}
        for t, dt, exact, blob in db.execute("SELECT t, dt, exact, data FROM sales WHERE house=? AND t>=? "
                                             "ORDER BY t", (house, start * 3600)):
            for h in range(max(start, (t - dt) // 3600), t // 3600 + 1):
                if cover.get(h) != "1":
                    cover[h] = "1" if exact else "2"
            # the sales of a gap go to the hour of its middle, not to the hour it ended in: a
            # snapshot at 8:04 PM holds what sold from 7:04, which is mostly 7 PM's
            # (never before the first hour sent: a negative gap would be read as a positive one)
            hour = max(start, (t - dt // 2) // 3600)
            for item_id, n in unpack(blob).items():
                by = items.setdefault(item_id, {})
                by[hour] = by.get(hour, 0) + int(n)
        if not cover:
            continue
        last = max(cover)
        out.append('[%s] = { s = %d, c = "%s", i = {' % (json.dumps(house), start, "".join(
            cover.get(h, "0") for h in range(start, last + 1))))
        for item_id, by in sorted(items.items()):
            prev, enc = start, []
            for hour in sorted(by):
                enc.append("%s,%s" % (b36(hour - prev), b36(by[hour])))
                prev = hour
            out.append('[%d]="%s",' % (item_id, ";".join(enc)))
        out.append("} },")
    out.append("},")
    return out


FUTURE_SLACK = 3600  # a scan later than this past "now" has a wrong time


def prune_future(db, now):
    """Deletes scans dated after now (+ FUTURE_SLACK): data packs read before the slot fix were stored up
    to the 22nd century, and once in the game's history every newer scan landed out of order."""
    bad = db.execute("SELECT id, house, t FROM scans WHERE t>?", (now + FUTURE_SLACK,)).fetchall()
    for sid, _, _ in bad:
        for table, col in (("scan_ladders", "scan_id"), ("scan_stats", "scan_id"), ("scans", "id")):
            db.execute("DELETE FROM %s WHERE %s=?" % (table, col), (sid,))
    if bad:
        db.execute("DELETE FROM latest WHERE t>?", (now + FUTURE_SLACK,))
        _rebuild_daily(db, {(house, t // 86400) for _, house, t in bad})
    return len(bad)


def prune_api(db, now):
    """Deletes Blizzard data older than API_KEEP: its scans, their `latest` rows and their part of `daily`."""
    old = db.execute("SELECT id, house, t FROM scans WHERE kind='api' AND t<?", (now - API_KEEP,)).fetchall()
    for sid, _, _ in old:
        for table, col in (("scan_ladders", "scan_id"), ("scan_stats", "scan_id"), ("scans", "id")):
            db.execute("DELETE FROM %s WHERE %s=?" % (table, col), (sid,))
    db.execute("DELETE FROM latest WHERE kind='api' AND t<?", (now - API_KEEP,))
    db.execute("DELETE FROM hourly WHERE hour<?", ((now - TIMED_KEEP) // 3600,))
    db.execute("DELETE FROM hourly WHERE hour>?", ((now + FUTURE_SLACK) // 3600,))
    _rebuild_daily(db, {(house, t // 86400) for _, house, t in old})
    return len(old) + prune_future(db, now)


def fetch_api(db_path, cfg, since=None):
    """One snapshot into the database: (items stored, or 0 if unchanged; Last-Modified for next time)."""
    snap = api_snapshot(cfg, since)
    if not snap:
        return 0, since
    lad, n, t, lm, auctions = snap
    db = connect(db_path)
    try:
        store_api(db, cfg["house"], t, lad, n, auctions=auctions)
    finally:
        db.close()
    return len(lad), lm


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


TSM_FULL_EVERY = 7 * 86400  # a full TSM snapshot per section this often; only changed rows in between
_TSM_SECTION = re.compile(r'LoadData\("(\w+)","([^"]*)",\[\[return \{downloadTime=(\d+),fields=\{([^}]*)\},data=\{(.*?)\}\}\]\]\)', re.S)


def _tsm_rows(body):
    """{itemString: "v1,v2,..."} of one LoadData section, values as TSM wrote them (base 32)."""
    out = {}
    for row in re.findall(r"\{([^{}]*)\}", body):
        key, _, vals = row.partition(",")
        out[key.strip('"')] = vals
    return out


def snapshot_tsm(db, path=TSM_APPDATA):
    """Stores every AppData.lua section whose downloadTime is new (the TSM app refreshes realm data
    about hourly, region data about daily): a full copy once per TSM_FULL_EVERY, else only the rows
    that changed or vanished. Returns the number of sections stored."""
    if not os.path.exists(path):
        return 0
    with open(path, encoding="utf-8") as f:
        text = f.read()
    n = 0
    for m in _TSM_SECTION.finditer(text):
        section, scope, t, fields = m.group(1), m.group(2), int(m.group(3)), m.group(4).replace('"', "")
        if db.execute("SELECT 1 FROM tsm_snaps WHERE section=? AND scope=? AND t=?", (section, scope, t)).fetchone():
            continue
        rows = _tsm_rows(m.group(5))
        prev = None
        last_full = db.execute("SELECT MAX(t) FROM tsm_snaps WHERE section=? AND scope=? AND full=1 AND fields=?",
                               (section, scope, fields)).fetchone()[0]
        if last_full and t - last_full < TSM_FULL_EVERY:
            for pt, prows in tsm_states(db, section, scope, last_full):
                prev = prows if pt < t else prev
        if prev is None:
            data, full = rows, 1
        else:
            data = {k: v for k, v in rows.items() if prev.get(k) != v}
            data.update({k: "-" for k in prev if k not in rows})
            full = 0
        db.execute("INSERT INTO tsm_snaps (section, scope, t, fields, full, data) VALUES (?,?,?,?,?,?)",
                   (section, scope, t, fields, full, pack(data)))
        n += 1
    db.commit()
    return n


def tsm_states(db, section, scope, since=0):
    """Yields (download_time, {itemString: "v1,v2,..."}) for each stored snapshot of a section from
    `since` on, rebuilt from the last full copy at or before it plus the changes after it."""
    start = db.execute("SELECT MAX(t) FROM tsm_snaps WHERE section=? AND scope=? AND full=1 AND t<=?",
                       (section, scope, since)).fetchone()[0] or 0
    state = None
    for t, full, blob in db.execute("SELECT t, full, data FROM tsm_snaps WHERE section=? AND scope=? AND t>=? "
                                    "ORDER BY t", (section, scope, start)):
        rows = unpack(blob, str)
        if full or state is None:
            state = rows
        else:
            state = dict(state)
            for k, v in rows.items():
                if v == "-":
                    state.pop(k, None)
                else:
                    state[k] = v
        if t >= since:
            yield t, state


def tsm_series(db, item_id, field, since=0):
    """[(download_time, value)] of one TSM field (load_tsm's names: min_buyout, num_auctions, market,
    recent, historical, region_market, region_sale, region_sold_per_day, region_sale_rate,
    region_historical) for a base item, oldest first. Copper; per-day and rate fields as in load_tsm."""
    tsm_name = {v: k for k, v in _TSM_FIELDS.items()}[field]
    out = []
    for section, scope, fields in db.execute("SELECT DISTINCT section, scope, fields FROM tsm_snaps").fetchall():
        cols = fields.split(",")
        if tsm_name not in cols:
            continue
        i = cols.index(tsm_name) - 1
        for t, state in tsm_states(db, section, scope, since):
            row = state.get(str(item_id))
            if row is None:
                continue
            vals = row.split(",")
            if i < len(vals) and vals[i]:
                v = _tsm_num(vals[i])
                out.append((t, v / 1000 if tsm_name in ("regionSoldPerDay", "regionSalePercent") else v))
    if field in ("min_buyout", "num_auctions", "market"):  # hours logged before tsm_snaps existed
        have = {t for t, _ in out}
        out += [(t, v) for t, v in db.execute("SELECT t, %s FROM tsm_log WHERE item_id=? AND t>=? AND %s IS NOT NULL"
                                              % (field, field), (item_id, since)) if t not in have]
    out.sort()
    return out


def import_tsm_log(db, path):
    """One-off: copies an hourly TSM logger's table (scan_ts, item_id, min_buyout, num_auctions,
    market_value; changed rows only) into tsm_log. Returns rows copied."""
    src = sqlite3.connect(path)
    table = next(name for (name,) in src.execute("SELECT name FROM sqlite_master WHERE type='table'")
                 if {"scan_ts", "item_id", "min_buyout"} <= set(_cols(src, name)))
    rows = src.execute("SELECT scan_ts, item_id, min_buyout, num_auctions, market_value FROM %s" % table).fetchall()
    src.close()
    db.executemany("INSERT OR IGNORE INTO tsm_log VALUES (?,?,?,?,?)", rows)
    db.commit()
    return len(rows)


# --------------------------------------------------------------------------
# Crafting: the same maths as Crafts.lua, so Claude and the window agree.
# --------------------------------------------------------------------------
RECIPES_LUA = os.path.join(HERE, "AuctionX", "Recipes.lua")
VENDOR_SEED = {2320: 10, 2321: 100, 4291: 500, 8343: 2000, 14341: 5000, 2678: 10, 159: 25}
AH_CUT, SPIKE = 0.95, 1.5
DEPOSIT, SALE_RATE = 0.6, 0.5  # 24 h deposit = 60% of vendor sell price; default chance a listing sells
MIN_SALE_RATE = 0.1  # below this a listing is taken to sell 1 time in 10 (at most 9 relists)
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
            m = re.match(r'\s*\[(\d+)\] = \{ "((?:\\.|[^"\\])*)", (\d+), (\d+), "([\d:,]+)"(?:, \d+)* \}', line)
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
    for p, q, own in tiers:
        if left <= 0 or (vendor and p >= vendor):
            break
        take = min(left, q - (own or 0))  # your own listings can't be bought
        if take > 0:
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
            # deposit is refunded on a sale; each listing that doesn't sell loses it and is
            # posted again: (1 - p) / p lost deposits per sale (as the addon)
            deposit = (sell or {}).get(item, 0) * DEPOSIT * count
            p = max(MIN_SALE_RATE, (sale_rate or {}).get(item, SALE_RATE))
            deposit_cost = deposit * (1 - p) / p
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
def gone_per_day(db, house, since):
    """{item_id: units leaving the board per day}, from consecutive detailed full scans
    (<= 48 h apart). Counts cancels and expiries too, so it reads high."""
    scans = db.execute("SELECT id, t FROM scans WHERE house=? AND kind='full' AND summary=0 AND t>=? ORDER BY t",
                       (house, since)).fetchall()
    gone, secs, last = {}, {}, {}
    for sid, t in scans:
        for item_id, s2 in scan_ladders(db, sid).items():
            if item_id in last and t - last[item_id][0] <= 48 * 3600:
                gone[item_id] = gone.get(item_id, 0) + gone_units(last[item_id][1], s2)
                secs[item_id] = secs.get(item_id, 0) + t - last[item_id][0]
            last[item_id] = (t, s2)
    return {k: round(gone[k] * 86400 / secs[k], 1) for k in gone if secs[k] >= 3600}


def recent_stats(db, house, since):
    """[(t, kind, {item_id: (min, qty, median, tiers)})] of every scan since `since`, oldest first."""
    return [(t, kind, scan_stats(db, sid)) for sid, t, kind in db.execute(
        "SELECT id, t, kind FROM scans WHERE house=? AND t>=? ORDER BY t", (house, since)).fetchall()]


# --------------------------------------------------------------------------
# Timed Trades: hour-by-hour prices of the last week, so the addon can find items
# that are cheap at the quiet hours (morning) and dearer at the busy ones (evening).
# `hourly` keeps one row per house per UTC hour: the average auction count of that
# hour's complete scans (Blizzard API + in-game full scans) and a blob
# {item_id: "price qty"}, price = the market price (cheapest 15%, like the terminal's
# History.MarketPrice) averaged over the hour's scans.
# --------------------------------------------------------------------------
TIMED_KINDS = ("api", "full")
TIMED_KEEP = 8 * 86400  # hourly rows kept this long
TIMED_DAYS = 7  # hours sent to the addon
TIMED_MIN_HOURS = 12  # an item needs at least this many hours with a price ...
TIMED_MIN_QTY = 5  # ... this many units listed on average ...
TIMED_MIN_SWING = 1.12  # ... and its dearest hour of day at least this much over its cheapest
TIMED_MAX_ITEMS = 1000  # the biggest swings in money (swing x units, capped) when more pass; keeps History.lua small
MARKET_JUMP, MARKET_HEAD = 1.5, 0.02


def market_price(tiers):
    """Average of the cheapest 15% of units, stopping at a 1.5x jump; a cheap head under 2% of
    the wanted units before such a jump is dropped (Terminal/History.lua H.MarketPrice)."""
    total = sum(q for _, q, *_ in tiers)
    want = max(1, -(-total * 15 // 100))
    got = s = 0
    prev = None
    for tier in tiers:
        p, q = tier[0], tier[1]
        if got > 0 and p > prev * MARKET_JUMP:
            if got >= want * MARKET_HEAD:
                break
            got = s = 0
        take = min(q, want - got)
        s += p * take
        got += take
        prev = p
        if got >= want:
            break
    return round(s / got) if got else 0


def _rebuild_hourly(db, touched):
    """Recomputes `hourly` for each (house, UTC hour) from that hour's detailed api/full scans."""
    for house, hour in touched:
        rows = db.execute("SELECT id, auctions FROM scans WHERE house=? AND t>=? AND t<? AND summary=0 AND kind IN "
                          "(%s)" % ",".join("'%s'" % k for k in TIMED_KINDS),
                          (house, hour * 3600, (hour + 1) * 3600)).fetchall()
        per = {}
        for sid, _ in rows:
            for item_id, s in scan_ladders(db, sid).items():
                if s.startswith("S"):
                    continue
                tiers = ladder(s)
                p = market_price(tiers)
                if p > 0:
                    v = per.setdefault(item_id, [0, 0, 0])
                    v[0] += p
                    v[1] += sum(t[1] for t in tiers)
                    v[2] += 1
        counts = [a for _, a in rows if a]
        if not per:
            db.execute("DELETE FROM hourly WHERE house=? AND hour=?", (house, hour))
            continue
        db.execute("INSERT OR REPLACE INTO hourly VALUES (?,?,?,?)", (
            house, hour, round(sum(counts) / len(counts)) if counts else None,
            pack({k: "%d %d" % (round(v[0] / v[2]), round(v[1] / v[2])) for k, v in per.items()})))


def timed_points(db, house, now):
    """(first hour, {hour: auctions}, {item_id: [(hour, price, qty), ...]}) for the last TIMED_DAYS,
    only items with enough hours, units and an hour-of-day swing worth a look."""
    start = (now - TIMED_DAYS * 86400) // 3600
    auctions, items = {}, {}
    for hour, a, blob in db.execute("SELECT hour, auctions, data FROM hourly WHERE house=? AND hour>=? ORDER BY hour",
                                    (house, start)).fetchall():
        if a:
            auctions[hour] = a
        for item_id, v in unpack(blob).items():
            p, q = v.split()
            items.setdefault(item_id, []).append((hour, int(p), int(q)))
    worth = {}
    for item_id, pts in items.items():
        qty = sum(q for _, _, q in pts) / len(pts)
        if len(pts) < TIMED_MIN_HOURS or qty < TIMED_MIN_QTY:
            continue
        by = {}
        for hour, p, _ in pts:
            by.setdefault(hour % 24, []).append(p)
        meds = [sorted(v)[(len(v) - 1) // 2] for v in by.values()]
        if min(meds) > 0 and max(meds) >= min(meds) * TIMED_MIN_SWING:
            worth[item_id] = (max(meds) - min(meds)) * min(qty, 50)
    best = sorted(worth, key=lambda k: -worth[k])[:TIMED_MAX_ITEMS]
    return start, auctions, {k: items[k] for k in best}


def timed_lua(db, now, houses=None):
    """The `timed` part of AuctionX_History: { [house] = { s = first UTC hour, a = "auctions per hour",
    i = { [itemId] = "hourGap,price,qty;..." } } }, base 36; an empty `a` entry = no count that hour."""
    out = ["timed = {"]
    for (house,) in db.execute("SELECT DISTINCT house FROM hourly ORDER BY house").fetchall():
        if houses is not None and house not in houses:
            continue
        start, auctions, items = timed_points(db, house, now)
        if not items:
            continue
        last = max(h for pts in items.values() for h, _, _ in pts)
        out.append('[%s] = { s = %d, a = "%s", i = {' % (json.dumps(house), start, ",".join(
            b36(auctions[h]) if h in auctions else "" for h in range(start, last + 1))))
        for item_id, pts in sorted(items.items()):
            prev, enc = start, []
            for hour, p, q in pts:
                enc.append("%s,%s,%s" % (b36(hour - prev), b36(p), b36(q)))
                prev = hour
            out.append('[%d]="%s",' % (item_id, ";".join(enc)))
        out.append("} },")
    out.append("},")
    return out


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
        for item_id, t, kind, s in db.execute("SELECT item_id, t, kind, ladder FROM latest WHERE house=? "
                                              "ORDER BY item_id", (house,)).fetchall():
            mn, qty, med, ntiers = stats(s)
            items[item_id] = {"name": names.get(item_id), "seen": t, "source": kind, "min": mn, "qty": qty,
                              "median": med, "tiers": ntiers, "ladder": [list(x) for x in ladder(s)]}
        gone = gone_per_day(db, house, now - 7 * 86400)
        for item_id, it in items.items():
            it["gone_per_day"] = gone.get(item_id)
        tsm, synced = load_tsm()
        crafts = {}
        if os.path.exists(RECIPES_LUA):
            usual, mins = {}, {}
            for _, _, st in recent_stats(db, house, now - 7 * 86400):
                for item_id, x in st.items():
                    mins.setdefault(item_id, []).append(x[0])
            for item_id, v in mins.items():
                v.sort()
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
            # TSM, like the addon, only where our own data has nothing: market value (then region
            # market) is the usual price, region sold per day the sales rate; its min buyout stands
            # in for a ladder older than FRESH.
            for item_id, ts in tsm.items():
                usual[item_id] = usual.get(item_id) or ts.get("market") or ts.get("region_market")
                it = lad.get(item_id)
                if ts.get("min_buyout") and (not it or now - it["seen"] >= FRESH):
                    lad[item_id] = dict(it or {}, ladder_s="%d:%d" % (ts["min_buyout"], ts.get("num_auctions") or 10 ** 9),
                                        qty=ts.get("num_auctions") or 0, seen=synced)
                if ts.get("region_sold_per_day") is not None and (lad.get(item_id) or {}).get("gone_per_day") is None:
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


# --------------------------------------------------------------------------
# AuctionX_History: a generated addon that carries the database's history
# (both PCs' scans) back into the game for the item page price chart.
# --------------------------------------------------------------------------
HISTORY_ADDON = "AuctionX_History"
HIST_SCANS = 7 * 86400  # one point per scan this far back
HIST_SLOT = 6 * 3600  # Blizzard API snapshots in that week: one point per 6 hours
HIST_DAILY = 60 * 86400  # then one point per day (lowest min, median of medians, average units)
HIST_WEEKLY = 365 * 86400  # then one point per week; older history stays in the database only
_B36 = "0123456789abcdefghijklmnopqrstuvwxyz"


def b36(n):
    n = int(n)
    if n < 0:
        return "-" + b36(-n)
    out = ""
    while True:
        n, r = divmod(n, 36)
        out = _B36[r] + out
        if not n:
            return out


def history_points(db, house, now, recent=HIST_SCANS, daily=HIST_DAILY, weekly=HIST_WEEKLY, slot_all=False):
    """{item_id: [(t, min, qty, median), ...] oldest first}: every scan of the last `recent` (Blizzard API
    snapshots, and every scan with `slot_all`: one per HIST_SLOT), then one
    point per UTC day (at its middle) back to `daily`, then one per week back to `weekly`.
    Scans of the same second count once."""
    pts, slots = {}, {}
    cut = now - recent
    for t, kind, st in recent_stats(db, house, cut):
        if t > now + FUTURE_SLACK:  # (see prune_future)
            continue
        for item_id, (mn, qty, med, _) in st.items():
            if kind == "api" or slot_all:  # hourly: one point per HIST_SLOT keeps History.lua small
                slots.setdefault((item_id, t // HIST_SLOT), []).append((mn, qty, med, t))
                continue
            lst = pts.setdefault(item_id, [])
            if not lst or lst[-1][0] != t:
                lst.append((t, mn, qty, med))
    for (item_id, slot), vals in slots.items():
        meds = sorted(v[2] for v in vals)
        # at the slot's middle, but never after its newest snapshot: a point later than the
        # scans the game records next lands out of time order there (two candles in one slot)
        t = min(slot * HIST_SLOT + HIST_SLOT // 2, max(v[3] for v in vals))
        if slot_all:  # the pack: the slot's start, which tells no scan time and is before any of them
            t = slot * HIST_SLOT
        pts.setdefault(item_id, []).append((t, min(v[0] for v in vals),
                                            round(sum(v[1] for v in vals) / len(vals)), meds[(len(meds) - 1) // 2]))
    weeks = {}
    for item_id, day, mn, qty, med in db.execute(
            "SELECT item_id, day, min, qty, median FROM daily WHERE house=? AND day>=? AND day<?",
            (house, (now - max(weekly, daily)) // 86400, cut // 86400)).fetchall():
        if day * 86400 >= now - daily:
            pts.setdefault(item_id, []).append((day * 86400 + 43200, mn, qty, med))
        else:
            weeks.setdefault((item_id, day // 7), []).append((mn, qty, med))
    for (item_id, week), vals in weeks.items():
        meds = sorted(v[2] for v in vals)
        pts.setdefault(item_id, []).append((week * 7 * 86400 + 302400, min(v[0] for v in vals),
                                            round(sum(v[1] for v in vals) / len(vals)), meds[(len(meds) - 1) // 2]))
    for lst in pts.values():
        lst.sort()
    return pts


def history_lua(db, now=None, name="AuctionX_History", houses=None, extra="", **points):
    """History.lua text: AuctionX_History = { v, t, houses = { [house] = { [itemId] = "points" } } }.
    Points are "t,min,qty,median" joined by ";", base 36, t as the gap to the previous point.
    `name`, `houses` (only these), `extra` (more fields after t) and `points` (history_points
    windows) make the AuctionX Data pack from the same code (pack_lua)."""
    now = now or int(time.time())
    out = ["-- Generated by axparse.py from the shared price database. Do not edit.",
           "%s = { v = 1, t = %d,%s" % (name, now, extra)]
    out += timed_lua(db, now, houses)
    out += sold_lua(db, now, houses)
    out.append("houses = {")
    for (house,) in db.execute("SELECT DISTINCT house FROM scans ORDER BY house").fetchall():
        if houses is not None and house not in houses:
            continue
        out.append("[%s] = {" % json.dumps(house))
        for item_id, lst in sorted(history_points(db, house, now, **points).items()):
            prev, enc = 0, []
            for t, mn, qty, med in lst:
                enc.append("%s,%s,%s,%s" % (b36(t - prev), b36(mn), b36(qty), b36(med)))
                prev = t
            out.append('[%d]="%s",' % (item_id, ";".join(enc)))
        out.append("},")
    out.append("} }")
    return "\n".join(out) + "\n"


def _interface():
    try:
        with open(os.path.join(HERE, "AuctionX", "AuctionX.toc"), encoding="utf-8") as f:
            for line in f:
                if line.startswith("## Interface:"):
                    return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return "16001, 16002, 16100"


def write_history(db, dirs, now=None):
    """Writes AuctionX_History (toc + History.lua) into each folder of `dirs` (an AddOns folder or a
    folder the sync server shares). Returns the History.lua size in bytes."""
    text = history_lua(db, now).encode("utf-8")
    toc = ("## Interface: %s\n## Title: AuctionX History\n## Notes: Price history from the shared AuctionX "
           "database (both PCs). Generated by axparse.py; read by AuctionX's price chart.\n## Version: 1\n"
           "History.lua\n" % _interface()).encode("utf-8")
    for d in dirs:
        folder = os.path.join(d, HISTORY_ADDON)
        os.makedirs(folder, exist_ok=True)
        for name, data in (("AuctionX_History.toc", toc), ("History.lua", text)):
            path = os.path.join(folder, name)
            tmp = path + ".tmp"
            with open(tmp, "wb") as f:
                f.write(data)
            os.replace(tmp, path)
    return len(text)


# --------------------------------------------------------------------------
# AuctionX Data: the shareable pack. A 30-day export of the database for players who
# don't run the sync (friends who install AuctionX from CurseForge). Same format as
# AuctionX_History, as the global AuctionX_Data; AuctionX loads it on demand when there is
# no AuctionX_History. Prices, quantities and sold counts only: no characters, gold, PCs or
# scan times (every scan goes into a PACK_SLOT, so the pack doesn't show when anyone played).
# tools/publish-data.ps1 writes it twice a day and uploads it (GitHub release + CurseForge).
# --------------------------------------------------------------------------
PACK_ADDON = "AuctionX_Data"
PACK_HOUSES = ("Alliance-18",)  # WoW Forever US, RP-PvP realm, Alliance (faction - game mode record id)
PACK_REALM = "WoW Forever US, RP-PvP, Alliance"
PACK_DAYS = 30  # nothing older (also Blizzard's API data limit)
PACK_RECENT = 7 * 86400  # one point per HIST_SLOT this far back, then one per day
PACK_MAX = 5_000_000  # bytes of Data.lua; days are dropped from the per-slot part until it fits


def pack_lua(db, now=None, houses=PACK_HOUSES):
    """Data.lua text: AuctionX_Data = { v, t, realm, days, timed, sold, houses } (see history_lua)."""
    now = now or int(time.time())
    recent = PACK_RECENT
    while True:
        text = history_lua(db, now, PACK_ADDON, houses, " realm = %s, days = %d," % (json.dumps(PACK_REALM), PACK_DAYS),
                           recent=recent, daily=PACK_DAYS * 86400, weekly=0, slot_all=True)
        if len(text.encode("utf-8")) <= PACK_MAX or recent <= 86400:
            return text
        recent -= 86400


def pack_version(now):
    return time.strftime("%Y.%m.%d.%H%M", time.gmtime(now))


def write_pack(db, folder, now=None):
    """Writes AuctionX_Data (toc + Data.lua) and AuctionX_Data-<version>.zip into `folder`.
    Returns (version, Data.lua size)."""
    now = now or int(time.time())
    text = pack_lua(db, now).encode("utf-8")
    ver = pack_version(now)
    toc = "\n".join([
        "## Interface: %s" % _interface(),
        "## Title: AuctionX Data",
        "## Notes: Shared auction house price history for AuctionX (%s, last %d days): prices, quantities and "
        "units sold. Updated twice a day. AuctionX loads it when needed." % (PACK_REALM, PACK_DAYS),
        "## Author: Skulldozer",
        "## Version: %s" % ver,
        "## Category: Auction House",
        "## Dependencies: AuctionX",
        "## LoadOnDemand: 1",
        "Data.lua", ""]).encode("utf-8")
    out = os.path.join(folder, PACK_ADDON)
    os.makedirs(out, exist_ok=True)
    for name, data in ((PACK_ADDON + ".toc", toc), ("Data.lua", text)):
        path = os.path.join(out, name)
        tmp = path + ".tmp"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, path)
    import zipfile  # AuctionX_Data-<version>.zip next to it: the upload (CurseForge wants the folder inside)
    with zipfile.ZipFile(os.path.join(folder, "%s-%s.zip" % (PACK_ADDON, ver)), "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(PACK_ADDON + "/" + PACK_ADDON + ".toc", toc)
        z.writestr(PACK_ADDON + "/Data.lua", text)
    return ver, len(text)


def find_sv(wow=None):
    paths = [p for w in ([wow] if wow else WOWS)
             for p in glob.glob(os.path.join(w, "WTF", "Account", "*", "SavedVariables", "AuctionX.lua"))]
    return max(paths, key=os.path.getmtime) if paths else None


LOG = None  # --log file; pythonw (the scheduled task) has no console


def log(msg):
    line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} {msg}"
    if sys.stdout:
        print(line, flush=True)
    if LOG:
        if os.path.exists(LOG) and os.path.getsize(LOG) > 2_000_000:
            os.replace(LOG, LOG + ".old")
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(line + "\n")


_IMPORT_SEEN = {}  # other addon's SavedVariables path -> mtime last imported (once per change)


def run(sv_paths, db_path, json_path, inbox=None, history=(), keep_going=False):
    """Ingests local SavedVariables files and every upload waiting in `inbox`, then rewrites
    latest.json and the AuctionX_History addon in each folder of `history`. Returns the local
    files that couldn't be read: with keep_going (watching or serving) the rest still runs,
    otherwise the first one raises."""
    db = connect(db_path)
    failed = []
    try:
        for path in sv_paths:
            try:
                ingest(db, load_sv(path), PC)
            except Exception as e:  # half-written or damaged
                if not keep_going:
                    raise
                db.rollback()
                failed.append(path)
                log(f"could not read {path}: {e}")
                continue
            log(f"ingested {path}")
            for hp in history_files(os.path.dirname(path)):
                if _IMPORT_SEEN.get(hp) != os.path.getmtime(hp):
                    _IMPORT_SEEN[hp] = os.path.getmtime(hp)
                    log(f"history import: {import_history(db, hp)} new price points from {os.path.basename(hp)}")
        for path in sorted(glob.glob(os.path.join(inbox, "*.lua"))) if inbox else []:
            pc = os.path.basename(path).split("__")[0]
            try:
                ingest(db, load_sv(path), pc)
            except Exception as e:  # keep it for a look; never block the queue
                db.rollback()  # nothing of a half-read file
                os.replace(path, path + ".bad")
                log(f"could not read upload {path}: {e}")
                continue
            os.remove(path)
            log(f"ingested upload from {pc}")
        if snapshot_tsm(db):
            log("stored new TSM prices")
        if backfill_sales(db):
            log("estimated sales for API snapshots without auction ids")
        out = export(db, json_path)
        n = sum(len(h["items"]) for h in out["houses"].values())
        size = write_history(db, history) if history else 0
        mb = os.path.getsize(db_path) / 1e6
        log(f"{n} items -> {json_path}; database {mb:.1f} MB" + (f"; history {size / 1e6:.1f} MB" if history else ""))
        return failed
    finally:
        db.close()


# --------------------------------------------------------------------------
# Sync server (runs on the PC that holds the database). The other PC's
# tools/axsync-client.ps1 uploads its SavedVariables and downloads History.lua.
# Home network only: requests from public addresses are refused.
# --------------------------------------------------------------------------
PC = os.environ.get("COMPUTERNAME") or "local"
PORT = 8765
MAX_UPLOAD = 64 * 1024 * 1024
MAX_READS = 4  # tries at a SavedVariables file that can't be read, before waiting for its next change


def serve(port, inbox, share, wake):
    import http.server
    import ipaddress
    import threading
    import urllib.parse

    files = {"/history/AuctionX_History.toc": os.path.join(share, HISTORY_ADDON, "AuctionX_History.toc"),
             "/history/History.lua": os.path.join(share, HISTORY_ADDON, "History.lua"),
             "/client.ps1": os.path.join(HERE, "tools", "axsync-client.ps1"),
             "/install-sync.ps1": os.path.join(HERE, "tools", "install-sync.ps1")}

    class Handler(http.server.BaseHTTPRequestHandler):
        def allowed(self):
            ip = ipaddress.ip_address(self.client_address[0])
            if ip.is_private or ip.is_loopback or ip.is_link_local:
                return True
            self.send_error(403)
            return False

        def reply(self, code, body, ctype="text/plain; charset=utf-8"):
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if not self.allowed():
                return
            path = urllib.parse.urlparse(self.path).path
            if path == "/ping":
                return self.reply(200, f"AuctionX sync on {PC}".encode())
            if path == "/history/stamp":
                f = files["/history/History.lua"]
                return self.reply(200, (str(int(os.path.getmtime(f))) if os.path.exists(f) else "0").encode())
            f = files.get(path)
            if not f or not os.path.exists(f):
                return self.send_error(404)
            with open(f, "rb") as fh:
                self.reply(200, fh.read(), "application/octet-stream")

        def do_POST(self):
            if not self.allowed():
                return
            url = urllib.parse.urlparse(self.path)
            q = urllib.parse.parse_qs(url.query)
            pc = re.sub(r"[^A-Za-z0-9_-]", "", (q.get("pc") or ["other"])[0])[:40] or "other"
            n = int(self.headers.get("Content-Length") or 0)
            if url.path != "/upload" or not 0 < n <= MAX_UPLOAD:
                return self.send_error(400)
            body = self.rfile.read(n)
            if b"AuctionXDB" not in body[:200]:
                return self.send_error(400, "not an AuctionX SavedVariables file")
            os.makedirs(inbox, exist_ok=True)
            path = os.path.join(inbox, f"{pc}__{int(time.time() * 1000)}.lua")
            with open(path + ".part", "wb") as fh:
                fh.write(body)
            os.replace(path + ".part", path)
            self.reply(200, b"queued")
            wake.set()

        def log_request(self, code="-", size="-"):  # the client polls every 15 s: log uploads only
            if self.command == "POST":
                super().log_request(code, size)

        def log_message(self, fmt, *args):
            log("http %s %s" % (self.client_address[0], fmt % args))

    srv = http.server.ThreadingHTTPServer(("0.0.0.0", port), Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    log(f"sync server on port {port}")
    return srv


def main():
    global LOG
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--sv", help="AuctionX.lua SavedVariables (default: newest under the WoW Forever WTF folder)")
    ap.add_argument("--db", default=os.path.join(DATA, "auctionx.db"))
    ap.add_argument("--json", default=os.path.join(DATA, "latest.json"))
    ap.add_argument("--watch", action="store_true", help="re-parse whenever the file changes")
    ap.add_argument("--serve", type=int, nargs="?", const=PORT, metavar="PORT",
                    help=f"also accept the other PC's uploads and serve it History.lua (default port {PORT})")
    ap.add_argument("--history", action="append", metavar="ADDONS",
                    help="write the AuctionX_History addon into this AddOns folder (default: this PC's WoW)")
    ap.add_argument("--log", help="append messages to this file")
    ap.add_argument("--pack", metavar="FOLDER",
                    help="only write the shareable AuctionX_Data addon into FOLDER (read-only on the database), then exit")
    a = ap.parse_args()
    LOG = a.log
    if a.pack:
        db = sqlite3.connect("file:%s?mode=ro" % urllib.request.pathname2url(os.path.abspath(a.db)), uri=True)
        try:
            ver, size = write_pack(db, a.pack)
        finally:
            db.close()
        print(f"AuctionX_Data {ver}: Data.lua {size / 1e6:.2f} MB in {a.pack}")
        return
    sv = a.sv or find_sv()
    if sv and not os.path.exists(sv):
        sys.exit(f"{sv} not found")
    if not sv and not a.serve:
        sys.exit("No AuctionX.lua yet: log in with the addon enabled, then /reload.")
    inbox = os.path.join(DATA, "inbox")
    share = os.path.join(DATA, "share")
    history = list(a.history or [])
    if not history and sv:  # <WoW>/WTF/Account/<acct>/SavedVariables/AuctionX.lua -> <WoW>/Interface/AddOns
        history.append(os.path.join(os.path.dirname(sv), *[os.pardir] * 4, "Interface", "AddOns"))
    if a.serve:
        history.append(share)
    api = {"next": 0, "since": None}

    def api_tick():
        """A Blizzard API snapshot when one is due and data/blizzard_api.json exists. True if new data."""
        cfg = api_config()  # read each time, so a newly saved file just works
        if not cfg or time.time() < api["next"]:
            return False
        api["next"] = time.time() + API_EVERY
        try:
            n, api["since"] = fetch_api(a.db, cfg, api["since"])
        except Exception as e:  # network or API trouble: try again next poll
            log(f"Blizzard API: {e}")
            return False
        log(f"Blizzard API: {n} items" if n else "Blizzard API: no new snapshot")
        return n > 0

    first = [p for p in (sv, sv and sv + ".bak") if p and os.path.exists(p)]  # .bak: ladders not yet thinned
    api_tick()
    failed = run(first, a.db, a.json, inbox if a.serve else None, history, keep_going=a.watch or a.serve)
    if not (a.watch or a.serve):
        return
    import threading
    wake = threading.Event()
    if a.serve:
        serve(a.serve, inbox, share, wake)
    def mtime(path):
        return os.path.getmtime(path) if path and os.path.exists(path) else None

    last, last_tsm = mtime(sv), mtime(TSM_APPDATA)
    tries = 1 if sv in failed else 0  # reads of the current file that failed: up to MAX_READS, 5 s apart
    if tries:
        last = None
    while True:
        wake.wait(5)
        wake.clear()
        changed = []
        m = mtime(sv)
        if m and m != last:
            time.sleep(1)  # let WoW finish writing
            last = m
            changed = [sv]
        tsm = mtime(TSM_APPDATA)  # the TSM app refreshes it about hourly, with or without WoW running
        tsm_new = tsm != last_tsm
        if tsm_new:
            time.sleep(1)
            last_tsm = tsm
        api_new = api_tick()
        if changed or tsm_new or api_new or (a.serve and glob.glob(os.path.join(inbox, "*.lua"))):
            try:
                failed = run(changed, a.db, a.json, inbox if a.serve else None, history, keep_going=True)
            except Exception as e:  # try again on the next change
                log(f"parse failed: {e}")
                continue
            if changed:
                tries = tries + 1 if failed else 0
                if 0 < tries < MAX_READS:
                    last = None  # maybe half-written: read it again on the next poll
                else:
                    tries = 0


if __name__ == "__main__":
    main()
