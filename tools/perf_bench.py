"""Measures what AuctionX costs out in the world (away from the AH), offline.

Loads the addon with a stub WoW API and a real AuctionX SavedVariables file, then
reports memory, login work, idle cost per frame, a simulated 5 minutes of questing
(loot, money, casts, addon chat) and bag tooltip hovers, plus the costliest handlers.

    pip install lupa
    python tools/perf_bench.py <path to WTF/Account/<account>/SavedVariables/AuctionX.lua> [realm name]

The realm name is the one the saved terminal data is kept under, without the region
(e.g. "Roleplay PvP"). Never commit the SavedVariables file.
"""
import pathlib
import sys

from lupa import lua51

root = pathlib.Path(__file__).resolve().parent.parent
lua = lua51.LuaRuntime()
g = lua.globals()
g.ADDON_DIR = str(root / "AuctionX")
g.SV_FILE = sys.argv[1]
g.REALM_NAME = sys.argv[2] if len(sys.argv) > 2 else None
lua.execute((root / "tools" / "perf_bench.lua").read_text(encoding="utf-8"))
