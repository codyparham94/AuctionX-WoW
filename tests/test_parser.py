"""python tests/test_parser.py  -- parser check on the handoff's Tin Ore / Tin Bar ladders."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import axparse as ax  # noqa: E402

TIN_ORE = "119:95,120:163,124:31,125:9,133:11,134:190,142:176,143:2,144:4,155:1,160:157,170:21,189:59,198:2,199:8,207:23,208:5,500:5"
TIN_BAR = "115:48,120:50,127:28,128:44,129:77,130:36,135:183,140:27,155:142,177:47"
# Four hours later 120 ore at 1s19c/1s20c sold, one 5s wall cancelled.
TIN_ORE_LATER = "119:40,120:98,124:31,125:9,133:11,134:190,142:176,143:2,144:4,155:1,160:157,170:21,189:59,198:2,199:8,207:23,208:5"
T0 = 1795400000

SV = r'''
AuctionXDB = {
	["version"] = 1,
	["items"] = {
		[2771] = { ["n"] = "Tin Ore", ["q"] = 1, },
		[3576] = { ["n"] = "Tin Bar", },
		[4593] = { ["n"] = "Bristle Whisker Catfish \226\128\148 test", },
	},
	["houses"] = {
		["Alliance-18"] = {
			["scans"] = {
				{ ["t"] = %d, ["kind"] = "full", ["n"] = 1644, ["by"] = "AuctionX", ["items"] = { [2771] = "%s", [3576] = "%s", }, },
				{ ["t"] = %d, ["kind"] = "full", ["n"] = 1500, ["items"] = { [2771] = "%s", }, },
				{ ["t"] = %d, ["kind"] = "full", ["summary"] = true, ["items"] = { [2771] = "S150:900:150:3", }, },
			},
		},
	},
	["chars"] = { ["Tester-Forever"] = { ["t"] = 50, ["gold"] = 320000, ["skills"] = { ["Cooking"] = { ["r"] = 227, ["m"] = 300, }, }, }, },
	["plan"] = { ["t"] = %d, ["raw"] = "AX1;B:2771:125:95", },
	["watch"] = {},
}
''' % (T0, TIN_ORE, TIN_BAR, T0 + 4 * 3600, TIN_ORE_LATER, T0 - 10 * 86400, T0)


def main():
    # ladder maths
    st = ax.stats(TIN_ORE)
    assert st == (119, 962, 134, 18), st
    assert ax.stats(TIN_BAR)[:2] == (115, 682)
    assert ax.buy_up_to(TIN_ORE, 125) == (298, 35834, 133)
    assert ax.buy_up_to(TIN_ORE, 10_000) == (962, ax.buy_up_to(TIN_ORE, 10_000)[1], None)
    assert ax.gone_units(TIN_ORE, TIN_ORE_LATER) == 55 + 65 + 5
    assert ax.ladder("5:3:2") == [(5, 3, 2)]

    with tempfile.TemporaryDirectory() as d:
        sv_path = os.path.join(d, "AuctionX.lua")
        with open(sv_path, "w", encoding="latin-1") as f:
            f.write(SV)
        sv = ax.load_sv(sv_path)
        assert sv["AuctionXDB"]["items"][4593]["n"] == "Bristle Whisker Catfish — test"
        db = ax.connect(os.path.join(d, "ax.db"))
        ax.ingest(db, sv)
        ax.ingest(db, sv)  # idempotent
        assert db.execute("SELECT COUNT(*) FROM scans").fetchone()[0] == 3
        out = ax.export(db, os.path.join(d, "latest.json"), now=T0 + 5 * 3600)
        ore = out["houses"]["Alliance-18"]["items"]["2771"]
        assert ore["name"] == "Tin Ore" and ore["min"] == 119 and ore["qty"] == 837, ore
        assert ore["gone_per_day"] == 750.0, ore["gone_per_day"]  # 125 units in 4 h
        assert out["houses"]["Alliance-18"]["items"]["3576"]["gone_per_day"] is None
        assert out["chars"]["Tester-Forever"]["skills"]["Cooking"]["r"] == 227
        assert out["plan"]["raw"] == "AX1;B:2771:125:95"
        # crafting: Bronze Bar-like made-up recipe through the real maths
        items = {2771: {"ladder_s": "90:2,120:40", "qty": 42}, 500: {"ladder_s": "2000:1,2100:5", "qty": 6}}
        crafts = ax.craft_ranking({"Test": [(1, "Widget", 500, 2, [(2771, 3), (2320, 1)])]}, items,
                                  {500: 1000}, ax.VENDOR_SEED, {"1": ["Tester-Forever"]})
        w = crafts["Test"][0]
        assert (w["cost"], w["sale"], w["spike"], w["known"]) == (90 * 2 + 120 + 10, 1900, True, ["Tester-Forever"]), w
        d2 = ax.craft_ranking({"Test": [(1, "Widget", 500, 2, [(2771, 3), (2320, 1)])]}, items,
                              {500: 1000}, ax.VENDOR_SEED, {}, {500: 35}, {500: 0.9})["Test"][0]
        assert d2["deposit"] == 42 and d2["profit"] == round(1900 - 310 - 42 * 0.1 / 0.9), d2
        assert ax.post_price("100:1,150:50") == 149
        assert sum(map(len, ax.load_recipes().values())) == 2337
        assert "crafts" in out["houses"]["Alliance-18"]
        # TSM AppData: base-32 values, variants skipped, region rates / 1000
        app = os.path.join(d, "AppData.lua")
        with open(app, "w", encoding="utf-8") as f:
            f.write('select(2, ...).LoadData("AUCTIONDB_NON_COMMODITY_DATA","R-Alliance",[[return {downloadTime=5,'
                    'fields={"itemString","minBuyout","numAuctions","marketValueRecent"},data={{2319,35,2V,36},'
                    '{"i:1::i1",1,1,1}}}]]) --<x>' + chr(10) +
                    'select(2, ...).LoadData("AUCTIONDB_REGION_SALE","Forever-US",[[return {downloadTime=9,'
                    'fields={"itemString","regionSale","regionSoldPerDay","regionSalePercent"},data={{2319,2V,JS,4V}}}]])')
        tsm, synced = ax.load_tsm(app)
        assert synced == 9 and list(tsm) == [2319], tsm
        assert tsm[2319]["min_buyout"] == 101 and tsm[2319]["num_auctions"] == 95, tsm
        assert tsm[2319]["region_sold_per_day"] == 0.636, tsm
        # shared database: compressed ladders round-trip, merge from the other PC, daily rows, history
        sid = db.execute("SELECT id FROM scans WHERE t=?", (T0,)).fetchone()[0]
        assert ax.scan_ladders(db, sid) == {2771: TIN_ORE, 3576: TIN_BAR}
        assert ax.scan_stats(db, sid)[2771] == (119, 962, 134, 18)
        other = {"AuctionXDB": {"houses": {"Alliance-18": {"scans": [
            {"t": T0, "kind": "full", "summary": True, "items": {2771: "S1:1:1:1", 9999: "S7:2:7:1"}},
            {"t": T0 - 10 * 86400, "kind": "full", "items": {2771: "150:900"}},
            {"t": T0 + 3600, "kind": "full", "items": {2771: "130:5"}}]}},
            "chars": {"Tester-Forever": {"t": 1, "gold": 5}}}}
        ax.ingest(db, other, "PC2")
        assert ax.scan_ladders(db, sid) == {2771: TIN_ORE, 3576: TIN_BAR}  # a summary never replaces detail
        old = db.execute("SELECT id, summary FROM scans WHERE t=?", (T0 - 10 * 86400,)).fetchone()
        assert old[1] == 0 and ax.scan_ladders(db, old[0]) == {2771: "150:900"}  # detail upgrades a summary
        assert db.execute("SELECT pc FROM scans WHERE t=?", (T0 + 3600,)).fetchone()[0] == "PC2"
        assert db.execute("SELECT ladder FROM latest WHERE item_id=2771").fetchone()[0] == TIN_ORE_LATER
        assert json.loads(db.execute("SELECT json FROM chars").fetchone()[0])["gold"] == 320000  # older record ignored
        day = db.execute("SELECT min, qty, median, n FROM daily WHERE item_id=2771 AND day=?", (T0 // 86400,)).fetchone()
        assert day[0] == 119 and day[3] == 3, day
        pts = ax.history_points(db, "Alliance-18", T0 + 5 * 3600)[2771]
        assert [p[0] for p in pts] == [(T0 - 10 * 86400) // 86400 * 86400 + 43200, T0, T0 + 3600, T0 + 4 * 3600], pts
        lua = ax.history_lua(db, T0)
        assert "AuctionX_History = { v = 1" in lua and '[2771]="' in lua
        assert ax.b36(0) == "0" and ax.b36(1295) == "zz"
        assert ax.write_history(db, [d]) > 0
        assert os.path.exists(os.path.join(d, "AuctionX_History", "AuctionX_History.toc"))
        # AuctionX Data pack: one house, last 30 days, scans in 6-hour slots, no character data
        pack = ax.pack_lua(db, T0 + 5 * 3600)
        assert pack.count("AuctionX_Data = { v = 1") == 1 and '["Alliance-18"]' in pack and "Tester" not in pack
        assert ax.pack_lua(db, T0 + 5 * 3600, houses=("Horde-1",)).count('[2771]="') == 0
        pp = ax.history_points(db, "Alliance-18", T0 + 5 * 3600, recent=ax.PACK_RECENT,
                               daily=ax.PACK_DAYS * 86400, weekly=0, slot_all=True)[2771]
        assert all(p[0] % ax.HIST_SLOT == 0 or p[0] % 86400 == 43200 for p in pp), pp  # no scan times
        assert pp[0][0] >= T0 + 5 * 3600 - 31 * 86400, pp  # the 10-day-old scan is a daily point, nothing older
        ver, size = ax.write_pack(db, d, T0)
        assert size > 0 and ver == ax.pack_version(T0)
        with open(os.path.join(d, "AuctionX_Data", "AuctionX_Data.toc"), encoding="utf-8") as f:
            toc = f.read()
        assert "## LoadOnDemand: 1" in toc and "## Version: %s" % ver in toc
        import zipfile
        with zipfile.ZipFile(os.path.join(d, "AuctionX_Data-%s.zip" % ver)) as z:
            assert sorted(z.namelist()) == ["AuctionX_Data/AuctionX_Data.toc", "AuctionX_Data/Data.lua"]
        # other addon's history import: SV history + its data pack; own item-days win; re-running adds nothing
        gsv = os.path.join(d, "WTF", "Account", "A", "SavedVariables", "Market.lua")
        pack = os.path.join(d, "Interface", "AddOns", "MarketData_X", "Data.lua")
        for path in (gsv, pack):
            os.makedirs(os.path.dirname(path))
        with open(gsv, "w", encoding="utf-8") as f:
            f.write('MarketDB = { ["indexVersion"] = 2, ["realms"] = { ["US X - Alliance"] = { ["items"] = {'
                    '[2771] = { ["h"] = { %d, 140, 50, 0, %d, 0, 0, 0, %d, 150, 60, 0 } } } } } }'
                    % (T0 - 2 * 86400, T0 - 86400, T0 + 60))
        day = T0 // 86400
        with open(pack, "w", encoding="utf-8") as f:
            f.write('-- pack\nMarketPack = { market = "US X - Alliance", base = %d, items = {\n'
                    '[2771]="9,1;0,%s,5",\n[777]="0,0;0,a,2",\n}}' % (day - 3, ax.b36(160)))
        assert ax.history_files(os.path.dirname(gsv)) == [gsv]
        # packed history ("hs"): times as gaps in base 36, "-" for a sign, "!" for a number in full
        assert ax.unpack_history("a,b,c,0,5,-1,!2.5,1") == [10, 11, 12, 0, 15, -1, 2.5, 1]
        assert ax.import_history(db, gsv) == 3  # 2771 day-3 (pack) and day-2 (SV); 777 day-3; T0 day is own
        assert ax.import_history(db, gsv) == 0
        imp = db.execute("SELECT t, kind, items FROM scans WHERE kind IN ('import', 'api') ORDER BY t").fetchall()
        assert imp == [((day - 3) * 86400 + 43200, "api", 2), (T0 - 2 * 86400, "import", 1)], imp  # pack = Blizzard
        assert db.execute("SELECT COUNT(*) FROM latest WHERE item_id=777").fetchone()[0] == 0  # history only
        assert db.execute("SELECT min, qty FROM daily WHERE item_id=2771 AND day=?", (day - 3,)).fetchone() == (160, 5)
        # Blizzard API snapshots: variants and commodity rows merge per item; 6-hour history points; 30-day limit
        rows = [{"item": {"id": 2771, "bonus_lists": [1]}, "quantity": 2, "buyout": 250},
                {"item": {"id": 2771}, "quantity": 3, "unit_price": 125}, {"item": {"id": 3576}, "bid": 50},
                {"item": {"id": 3576}, "quantity": 1, "buyout": 900}]
        lad = ax.api_ladders(rows)
        assert lad == {2771: "125:5", 3576: "900:1"}, lad
        for t in (T0 + 5 * 3600, T0 + 6 * 3600, T0 + 6 * 3600):
            ax.store_api(db, "Alliance-18", t, lad, 4, now=T0 + 6 * 3600)
        assert db.execute("SELECT COUNT(*) FROM scans WHERE kind='api' AND summary=0").fetchone()[0] == 2
        assert db.execute("SELECT ladder FROM latest WHERE item_id=2771").fetchone()[0] == "125:5"
        # Timed Trades: market price like the terminal's; one `hourly` row per hour with api/full scans
        assert ax.market_price([(5, 1), (600, 3000)]) == 600  # a stray 5c head is dropped
        assert ax.market_price([(100, 100), (5000, 10000)]) == 100  # stops at the wall
        hr = db.execute("SELECT auctions, data FROM hourly WHERE house='Alliance-18' AND hour=?",
                        ((T0 + 5 * 3600) // 3600,)).fetchone()
        assert hr and hr[0] == 4 and ax.unpack(hr[1])[2771] == "125 5", hr
        h0 = T0 // 3600
        for h in range(h0, h0 + 24):  # 2589: 1s mornings, 1s50 evenings; 2592 flat
            p = 150 if h % 24 >= 12 else 100
            db.execute("INSERT INTO hourly VALUES ('Test-1',?,?,?)", (h, 1000 + p, ax.pack({2589: "%d 10" % p, 2592: "100 10"})))
        start, auctions, items = ax.timed_points(db, "Test-1", T0 + 86400)
        assert list(items) == [2589] and len(items[2589]) == 24 and auctions[h0] == 1000 + items[2589][0][1], items.keys()
        tl = "\n".join(ax.timed_lua(db, T0 + 86400))
        assert '["Test-1"] = { s = %d' % start in tl and '[2589]="' in tl and "[2592]" not in tl, tl[:200]
        assert "timed = {" in ax.history_lua(db, T0 + 86400)
        db.execute("DELETE FROM hourly WHERE house='Test-1'")
        slot = ax.HIST_SLOT
        api_pts = [p for p in ax.history_points(db, "Alliance-18", T0 + 7 * 3600)[3576] if p[1] == 900]
        # one per 6-hour slot, never later than the slot's newest snapshot
        assert api_pts and all(p[0] // slot * slot <= p[0] <= T0 + 6 * 3600 for p in api_pts), api_pts
        assert len({p[0] // slot for p in api_pts}) == len(api_pts), api_pts
        # a format 2 pack (pack.slot: 6 hours) counts in slots, not days; a scan dated in the future is pruned
        pack2 = os.path.join(d, "Interface", "AddOns", "MarketData_X", "Data.lua")
        with open(pack2, "w", encoding="utf-8") as f:
            f.write('MarketPack = { market = "US X - Alliance", slot = 21600, t = %d, base = %d, items = {\n'
                    '[4593]="0,0;0,%s,5",\n}}' % (T0, T0 // 21600 - 4, ax.b36(170)))
        ax.import_history(db, gsv)
        t2 = db.execute("SELECT MAX(t) FROM scans WHERE kind='api' AND summary=1").fetchone()[0]
        assert t2 == (T0 // 21600 - 4) * 21600 + 10800, t2
        db.execute("INSERT INTO scans (house, t, kind, source, summary) VALUES ('Alliance-18', ?, 'api', 'x', 1)",
                    (T0 * 4,))
        assert ax.prune_future(db, T0 + 7 * 3600) == 1
        assert ax.prune_api(db, T0 + 6 * 3600 + ax.API_KEEP + 1) == 4  # both snapshots and both packs
        assert not db.execute("SELECT 1 FROM daily WHERE item_id=2771 AND day=?", (day - 3,)).fetchone()
        assert not db.execute("SELECT 1 FROM latest WHERE kind='api'").fetchone()
        # TSM snapshots: full copy, then only changed rows; states rebuild the whole table
        assert ax.snapshot_tsm(db, app) == 2 and ax.snapshot_tsm(db, app) == 0
        app2 = os.path.join(d, "AppData2.lua")
        with open(app2, "w", encoding="utf-8") as f:
            f.write(open(app, encoding="utf-8").read().replace("downloadTime=5", "downloadTime=3605")
                    .replace("{2319,35,2V,36}", "{2319,36,2V,36},{2320,1,1,1}"))
        assert ax.snapshot_tsm(db, app2) == 1
        delta = db.execute("SELECT full, data FROM tsm_snaps WHERE t=3605").fetchone()
        assert delta[0] == 0 and ax.unpack(delta[1], str) == {"2319": "36,2V,36", "2320": "1,1,1"}
        assert ax.tsm_series(db, 2319, "min_buyout") == [(5, 101), (3605, 102)]
        assert ax.tsm_series(db, 2319, "region_sold_per_day") == [(9, 0.636)]
        db.close()
        # a database from before compression migrates in place
        v1 = os.path.join(d, "v1.db")
        old_db = __import__("sqlite3").connect(v1)
        old_db.executescript("""
            CREATE TABLE scans (house TEXT, t INTEGER, kind TEXT, source TEXT, auctions INTEGER, summary INTEGER);
            CREATE TABLE ladders (house TEXT, t INTEGER, kind TEXT, item_id INTEGER, ladder TEXT,
                min INTEGER, qty INTEGER, median INTEGER, tiers INTEGER);""")
        old_db.execute("INSERT INTO scans VALUES ('Alliance-18', 100, 'full', 'AuctionX', 5, 0)")
        old_db.execute("INSERT INTO ladders VALUES ('Alliance-18', 100, 'full', 2771, '5:3', 5, 3, 5, 1)")
        old_db.commit()
        old_db.close()
        db = ax.connect(v1)
        sid = db.execute("SELECT id FROM scans").fetchone()[0]
        assert ax.scan_ladders(db, sid) == {2771: "5:3"}
        assert os.path.exists(os.path.join(d, "auctionx-v1-backup.db"))
        assert "ladders" not in [r[0] for r in db.execute("SELECT name FROM sqlite_master")]
        db.close()

    # the parser must also read other addons' real SavedVariables
    real = os.path.join(ax.WOW, "WTF", "Account")
    for path in __import__("glob").glob(os.path.join(real, "*", "SavedVariables", "AuctionMaster.lua"))[:1]:
        assert "AuctionMasterDB" in ax.load_sv(path)
    sales()
    unreadable_file()
    print("all parser tests passed")


def sales():
    """Units sold from auction ids between Blizzard API snapshots; tier-drop estimates before ids."""
    rows = [{"id": 1, "item": {"id": 2771}, "quantity": 20, "unit_price": 100, "time_left": "VERY_LONG"},
            {"id": 2, "item": {"id": 2771}, "quantity": 5, "unit_price": 120, "time_left": "SHORT"},
            {"id": 3, "item": {"id": 3576, "bonus_lists": [1]}, "quantity": 1, "buyout": 900, "time_left": "LONG"},
            {"id": 4, "item": {"id": 3576}, "quantity": 1, "buyout": 950, "time_left": "MEDIUM"}]
    a1 = ax.api_auctions(rows)
    assert a1[1] == "2771,20,VERY_LONG,100,1" and a1[3] == "3576,1,LONG,900,0", a1
    assert ax.api_auctions([{"item": {"id": 5}, "quantity": 1}]) == {}  # no ids: nothing to compare
    # an hour later: 8 of auction 1 bought, 2 (SHORT) gone = expired, 3 (LONG) gone = sold, 4 (MEDIUM) gone =
    # may have expired after an hour; a new auction 5 doesn't count
    later = {1: "2771,12,VERY_LONG", 5: "2771,10,VERY_LONG"}
    assert ax.sold_between(a1, later, 3600) == {2771: 8, 3576: 1}
    assert ax.sold_between(a1, later, 900) == {2771: 8, 3576: 2}  # 15 min: MEDIUM (30 min+) can't have expired
    # commodities sell cheapest first: a gone auction priced over one still listed was cancelled; a gone one
    # replaced by a new auction of the same size at the same or a lower price was reposted
    book = {10: "13446,5,VERY_LONG,3000,1", 11: "13446,20,VERY_LONG,3100,1", 12: "13446,40,VERY_LONG,3500,1",
            13: "13446,10,VERY_LONG,3600,1", 14: "13446,7,VERY_LONG,3050,1"}
    nxt = {11: "13446,15,VERY_LONG,3100,1", 13: "13446,10,VERY_LONG,3600,1", 20: "13446,7,VERY_LONG,3040,1"}
    # 10 (3000, under the 3100 still listed) bought; 11 partly bought (5); 12 (3500, over 3100) cancelled;
    # 14 (3050) gone with a new 7 at 3040 = reposted
    assert ax.sold_between(book, nxt, 3600) == {13446: 10}, ax.sold_between(book, nxt, 3600)
    # the whole book gone: only the cheapest gone price counts
    assert ax.sold_between({1: "5,4,LONG,10,1", 2: "5,6,LONG,10,1", 3: "5,9,LONG,30,1"}, {}, 3600) == {5: 10}
    # snapshots stored before prices were kept: every gone auction counts, like before
    assert ax.sold_between({1: "5,4,LONG", 2: "5,6,LONG"}, {}, 3600) == {5: 10}
    with tempfile.TemporaryDirectory() as d:
        db = ax.connect(os.path.join(d, "s.db"))
        lad = ax.api_ladders(rows)
        now = T0 + 10 * 3600
        # two snapshots without ids, then two with: estimate for the first pair, exact for the last
        ax.store_api(db, "H-1", T0 + 3600, {2771: "100:20,120:5"}, 2, now=now)
        ax.store_api(db, "H-1", T0 + 7200, {2771: "100:15,120:5"}, 1, now=now)
        ax.store_api(db, "H-1", T0 + 3 * 3600, lad, 4, now=now, auctions=a1)
        ax.store_api(db, "H-1", T0 + 4 * 3600, {2771: "100:22"}, 2, now=now, auctions=later)
        exact = db.execute("SELECT t, dt, exact, data FROM sales").fetchall()
        assert [(t, dt, e) for t, dt, e, _ in exact] == [(T0 + 4 * 3600, 3600, 1)], exact
        assert ax.unpack(exact[0][3]) == {2771: "8", 3576: "1"}
        assert ax.backfill_sales(db, now) == 2 and ax.backfill_sales(db, now) == 0  # 1h->2h and 2h->3h pairs
        est = db.execute("SELECT data FROM sales WHERE t=?", (T0 + 7200,)).fetchone()[0]
        assert ax.unpack(est) == {2771: "5"}  # 5 gone from the cheapest tier: an estimate
        # tier estimates: a drop over the cheapest tier still listed is a cancel, not a sale
        assert ax.bought_units("100:20,120:5", "100:20") == 0
        assert ax.bought_units("100:20,120:5", "100:12,120:1") == 8
        assert ax.bought_units("100:20,120:5", "") == 20  # all gone: the cheapest tier only
        lua = "\n".join(ax.sold_lua(db, now))
        start = (now - ax.SALES_DAYS * 86400) // 3600
        h1 = (T0 + 3600) // 3600
        cover = "0" * (h1 - start) + "2211"  # a row covers the hours from the earlier snapshot's to its own
        assert '["H-1"] = { s = %d, c = "%s", i = {' % (start, cover) in lua, lua[:300]
        # each gap's sales sit in the hour of its middle (1h30 -> h1, 3h30 -> h1 + 2)
        assert '[2771]="%s,5;%s,8",' % (ax.b36(h1 - start), ax.b36(2)) in lua, lua
        assert "sold = {" in ax.history_lua(db, now)
        # a snapshot just inside the first hour sent: its sales stay in that hour, not at "-1"
        db.execute("INSERT INTO sales (house, t, dt, exact, data) VALUES (?,?,?,1,?)",
                   ("H-2", start * 3600 + 240, 3600, ax.pack({2771: "6"})))
        assert '[2771]="0,6",' in "\n".join(ax.sold_lua(db, now, {"H-2"}))
        db.execute("DELETE FROM sales WHERE house='H-2'")
        # a database from before the cheapest-first rule: its sales rows go once, to be re-estimated
        db.execute("PRAGMA user_version = 0")
        db.commit()
        db.close()
        db = ax.connect(os.path.join(d, "s.db"))
        assert db.execute("SELECT COUNT(*) FROM sales").fetchone()[0] == 0
        assert ax.backfill_sales(db, now) == 3  # every pair, the id-counted one too, as estimates
        db.close()


def unreadable_file():
    """A damaged SavedVariables file stops a one-off run, but not the server."""
    with tempfile.TemporaryDirectory() as d:
        bad, out = os.path.join(d, "AuctionX.lua"), os.path.join(d, "latest.json")
        with open(bad, "w") as fh:
            fh.write('AuctionXDB = { ["items"] = { [1] = ')
        dbp = os.path.join(d, "r.db")
        assert ax.run([bad], dbp, out, keep_going=True) == [bad]
        assert os.path.exists(out)  # the rest still ran
        try:
            ax.run([bad], dbp, out)
        except Exception:
            pass
        else:
            raise AssertionError("a one-off run must fail")


if __name__ == "__main__":
    main()
