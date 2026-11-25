"""python tests/test_parser.py  -- parser check on the handoff's Tin Ore / Tin Bar ladders."""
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
	["chars"] = { ["Tester-Forever"] = { ["gold"] = 320000, ["skills"] = { ["Cooking"] = { ["r"] = 227, ["m"] = 300, }, }, }, },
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
        assert d2["deposit"] == 42 and d2["profit"] == round(1900 - 310 - 42 * 0.1), d2
        assert ax.post_price("100:1,150:50") == 149
        assert sum(map(len, ax.load_recipes().values())) == 2336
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
        db.close()

    # the parser must also read other addons' real SavedVariables
    real = os.path.join(ax.WOW, "WTF", "Account")
    for path in __import__("glob").glob(os.path.join(real, "*", "SavedVariables", "AuctionMaster.lua"))[:1]:
        assert "AuctionMasterDB" in ax.load_sv(path)
    print("all parser tests passed")


if __name__ == "__main__":
    main()
