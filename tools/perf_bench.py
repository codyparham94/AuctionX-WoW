"""Measures what AuctionX costs out in the world (away from the AH), offline.

Loads the addon with a stub WoW API and a real AuctionX SavedVariables file, then
reports memory, login work, idle cost per frame, a simulated 5 minutes of questing
(loot, money, casts, addon chat) and bag tooltip hovers, plus the costliest handlers.

    pip install lupa
    python tools/perf_bench.py <path to WTF/Account/<account>/SavedVariables/AuctionX.lua> [realm name]

The realm name is the one the saved terminal data is kept under, without the region
(e.g. "Roleplay PvP"). Never commit the SavedVariables file.

After the world numbers it opens the AH: reads a full scan built from the saved market, opens
every page and a few charts, then closes the AH and logs out (the logout pack is timed too).
--sample=login, --sample=ah, --sample=scan or --sample=page:<page> (e.g. page:overview,
page:ax:deals) adds a sampling profile of that part (slow; its timings are then not comparable).
"""
import pathlib
import sys

from lupa import lua51

root = pathlib.Path(__file__).resolve().parent.parent
lua = lua51.LuaRuntime()
g = lua.globals()
g.ADDON_DIR = str(root / "AuctionX")
args = [a for a in sys.argv[1:] if not a.startswith("--")]
g.SV_FILE = args[0]
g.REALM_NAME = args[1] if len(args) > 1 else None
g.SAMPLE = next((a.split("=", 1)[1] for a in sys.argv if a.startswith("--sample=")), None)
lua.execute((root / "tools" / "perf_bench.lua").read_text(encoding="utf-8"))
