"""Runs tests/test_addon.lua in Lua 5.1 via lupa (pip install lupa)."""
import pathlib
from lupa import lua51

root = pathlib.Path(__file__).resolve().parent.parent
lua = lua51.LuaRuntime()
lua.globals().ADDON_DIR = str(root / "AuctionX")
lua.execute((root / "tests" / "test_addon.lua").read_text(encoding="utf-8"))
