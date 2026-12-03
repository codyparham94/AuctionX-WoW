# AuctionX Desktop

A small read-only Windows window onto the AuctionX addon's data. One 7 MB exe (Go + the WebView2 runtime that ships with Windows 11); nothing to install.

```
AuctionX.exe                  open the window
AuctionX.exe -serve :8765     no window; open http://127.0.0.1:8765 in a browser
AuctionX.exe -wow "<your WoW _forever_ folder>"
```

It picks whichever WoW install in the common locations (`C:\Program Files (x86)\World of Warcraft\_forever_` or `D:\Games\World of Warcraft\_forever_`) has the newest `AuctionX.lua` and rereads every 5 seconds, so a `/reload` in game shows up on its own.

Reads (never writes):
- `WTF\Account\*\SavedVariables\AuctionX.lua`: scans, characters, ledger, plan, settings
- `Interface\AddOns\AuctionX\Recipes.lua` and `Sources.lua`: recipes, learn levels, vendors
- `Interface\AddOns\TradeSkillMaster_AppHelper\AppData.lua`: TSM realm and region prices
- `SavedVariables\BootyBayBroker.lua`: BootyBay Broker's last full scan (`global.exports`)

TSM and BootyBay Broker are optional. On first start the app tells you once which of them it could not find; without them it uses the addon's own scans.

Prices: the newest ladder (AuctionX scan or BootyBay scan) is the current price unless TSM's realm data is more than 2 h newer, then TSM's min buyout is used. All other maths (crafts, deals, skill-up plan, raid flips, shopping, ledger) is the addon's own, ported to `web/app.js`. It depends on the addon's saved data format, not its UI, so addon UI changes need no app change. The one exception is the Raid list, copied from `RAID` in `Panels.lua`.

Auction House filters: a category tree like the game's (Weapons > One-Handed > Daggers, Armor > Cloth, ...), search, required level, price, quality and slot. Item class, subclass, slot and level come from `web/items.json`, built by `python tools/gen_items.py` from the game's Item tables on wago.tools; rerun it after a patch that adds items.

Icon: `icon.ico` (drawn by `python tools/gen_icon.py`) is embedded and set on the window at start; the desktop shortcut `AuctionX.lnk` points at the exe and uses `icon.ico` for its picture.

Build: `go build -ldflags "-H windowsgui -s -w" -o AuctionX.exe .` Test: `go test ./...`
