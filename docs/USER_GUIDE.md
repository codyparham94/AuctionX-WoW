# AuctionX user guide

AuctionX is an auction house addon for **WoW: Forever**. It tells you which crafts make money, what to buy
and when, and helps you buy and post at market price without spamming the auction house. This guide
covers every feature of version **2.10.0**.

Contents

1. [What AuctionX does](#1-what-auctionx-does)
2. [Installing and updating](#2-installing-and-updating)
3. [Quick start](#3-quick-start)
4. [How AuctionX thinks about prices](#4-how-auctionx-thinks-about-prices)
5. [Scanning](#5-scanning)
6. [The AuctionX window](#6-the-auctionx-window)
7. [The tabs, one by one](#7-the-tabs-one-by-one)
8. [Ticks, the Cart and buying](#8-ticks-the-cart-and-buying)
9. [At the auction house](#9-at-the-auction-house)
10. [Everywhere else in the game](#10-everywhere-else-in-the-game)
11. [Plans](#11-plans)
12. [Slash commands and key binding](#12-slash-commands-and-key-binding)
13. [Safety: what AuctionX will and won't do](#13-safety-what-auctionx-will-and-wont-do)
14. [Your data](#14-your-data)
15. [Optional companion tools](#15-optional-companion-tools)
16. [Troubleshooting and FAQ](#16-troubleshooting-and-faq)
17. [Glossary](#17-glossary)

---

## 1. What AuctionX does

- **Crafting profit finder.** Every item-making recipe of all 13 professions (2,336 recipes, read from the
  game's own data) is priced: what the materials cost on the auction house or at a vendor, against what
  the product sells for after the 5% auction house cut. Crafts are ranked by profit.
- **Price history.** Every scan and every search you make is remembered, so AuctionX knows each item's
  usual price, how fast it sells, and when it is cheap or dear.
- **Side markets.** Raid consumables, vendor flips, Waylaid Crates (Merchant's Favor) and Craftsman's Writs
  (supply reputation), each with the cheapest way to fill them.
- **Skill-up planner.** The cheapest path from your skill to a target, at today's prices.
- **Buying and posting help.** Tick what you want, then buy it at or below market price, or post the
  contents of your bags at market price, one click per purchase or post.
- **Auction house upgrades.** A price chart on every item page, a pop-out candlestick chart, a movable and
  resizable auction house window, and better columns on your Auctions tab.
- **Bookkeeping.** A ledger of sales and purchases from your mail, an inventory and net worth across all
  your characters, and gold over time.

AuctionX never acts on its own. Every scan, purchase and post starts from your click or key press.

## 2. Installing and updating

1. Download `AuctionX-<version>.zip` and unzip it into
   `World of Warcraft\_forever_\Interface\AddOns\`, so that you have `AddOns\AuctionX\AuctionX.toc`.
2. Start the game, and make sure AuctionX is ticked in the AddOns list on the character screen.
3. Type `/ax` in game. The AuctionX window opens.

**Optional addon that makes prices better.** AuctionX works on its own, but it reads this when present:

| Addon | What AuctionX gets from it |
|---|---|
| **TradeSkillMaster** (with the TSM desktop app keeping its AuctionDB synced) | market value (used as the "usual" price), region sale rate and sold per day, and a lowest-buyout price for anything you have not searched in the last two hours |

If it is missing, AuctionX shows a one-time popup after login listing what is missing. Click OK and it
won't ask again.

**Updating.** Replace the `AuctionX` folder with the new one while the game is closed. Your saved data is
kept (it lives in `WTF\Account\<account>\SavedVariables\AuctionX.lua`, not in the addon folder).

## 3. Quick start

1. **Open your profession window once** on each crafting character, so AuctionX learns which recipes you
   know (needed for "Known only", Crates, Writs and the Skill Up plan).
2. **Go to the auction house** and type `/ax`. Pick your profession with the icons in the title bar.
3. Click **Full Scan** (allowed once every 15 minutes) or **Scan profession** (searches this profession's
   materials and products one by one).
4. Read the list: the most profitable crafts are at the top. **Buy** in the Signal column means it is
   profitable and the materials are cheap right now.
5. Tick the crafts you want (the box on the left of each row), click **Add to cart** (bottom right), open
   the **Cart** tab and press **Buy all** once per purchase.
6. Craft, then post from the **post window** on the right side of the auction house: tick, pick a
   duration, click **Post next** once per item.
7. Type `/reload` (or log out) now and then. The game only writes addon data to disk then.

## 4. How AuctionX thinks about prices

All prices are per single item, in gold/silver/copper.

**Ladder.** Each time AuctionX sees an item's listings, it stores the whole "ladder": every price tier and
how many units sit at it, cheapest first. This is why it can tell you what buying 40 Tin Ore really costs
(it walks up the ladder) instead of multiplying the cheapest price by 40.

**Lowest now / current price.** The cheapest listing from your latest scan of the item, if that scan is
under 2 hours old. Older than that, and TSM is installed, TSM's lowest buyout is used instead (marked
**T** or **TSM** in the tables; it has no ladder, so unit counts show "?"). With no TSM, the older scan is used.

**Usual price.** What the item normally costs. In order of preference: TSM's market value, then the median
of the lowest price over your own scans of the last 7 days, then TSM's region average.

**Market price.** In the Cart, the post window and the Auctions tab columns, "market" means TSM's market
value, or the usual price when TSM has none.

**Post price (what an item sells for).** One copper under the cheapest listing, except that a tiny lowest
listing (3 units or fewer) more than 20% below the next one is ignored as a mistake or bait. If that post
price is more than 1.5 times the usual price, it is a **spike** (marked `!`) and the usual price is used.

**Sold per day.** TSM's region sold per day when available, otherwise estimated from units that disappeared
between your full scans (this also counts cancels and expiries, so it reads a little high).

**Last sold / recent sales.** The game doesn't report other players' purchases, so AuctionX infers them:
units missing from the cheapest tiers between two scans of an item count as bought. A cancelled cheap
listing looks the same, so treat these as estimates.

**Vendor prices.** A few threads and spices are built in. Every merchant window you open records the price
of any crafting material it sells in unlimited stock. When a vendor is cheaper than the auction house, the
vendor price is used and the material shows "vendor".

**Profit.** Sale after the 5% cut, minus materials, minus the expected deposit loss. The auction deposit
(24 h: 60% of the item's vendor sell price; 2 h is one twelfth of that) comes back when the auction sells,
so the cost is the deposit times the chance it doesn't sell (TSM's region sale rate, else 50%).

## 5. Scanning

AuctionX learns prices in four ways. All of them need the auction house open.

| Way | How | Notes |
|---|---|---|
| **Full Scan** | button on the Crafts tab, or `/ax scan` | Every auction at once. The server allows one per 15 minutes per account, shared with other scanning addons. AuctionX checks their last-scan times and refuses while the window is closed. The bottom ribbon counts down ("Full scan in 12m 30s" / "Full scan ready"). |
| **Scan profession** | button on the Crafts tab | Searches the selected profession's materials and products one at a time, stalest first, at most 150 per click (click again for the rest). |
| **Watch scan** | `/ax watchscan` | Searches your watchlist one item at a time, at most 150 per click. |
| **Passive** | nothing to do | Any search you make in Blizzard's auction house, and any full scan another addon makes, is recorded for free. |

**Pacing.** Item-by-item scans send at most one search every 2 seconds and only when the game says the
auction house is ready. If the server drops a request, AuctionX slows down (up to one search per 20
seconds) and stops after three drops. **Stop** (Crafts tab) ends a scan early; closing the auction house
also stops it. Nothing ever repeats on a timer.

**Watchlist.** Made of: items you add with `/ax watch add <item link or id>`, items in your imported plan,
the crates and writs you add with **Watch crates** / **Watch writs**, and (unless you turn it off with
`/ax watch recipes`) the materials and products of every recipe your character knows. `/ax watch` lists it,
`/ax watch del <item>` removes one, `/ax watch clear` empties the manual part.

**Item names.** A full scan often returns items the game hasn't cached yet; their names load in the
background at 10 per second.

**Your own auctions** are read whenever the game shows them (open the auction house's Auctions tab).

## 6. The AuctionX window

Open with `/ax`, the **AuctionX** button on any profession window (which also selects that profession), or
`/ax cart` (opens straight on the Cart). Escape closes it. Drag it anywhere.

**Look**: the window has rounded corners, a soft shadow and a see-through background (set with Window
opacity in the gear menu). The tabs sit in one rounded bar with the open tab highlighted. Full Scan and Add to
cart are filled with the theme color as the main actions; filter buttons such as Profitable light up in the
theme color while they are on.

**Title bar**
- **Profession icons**: one per profession. Click to switch. Yours are bright, others dimmed; the
  selected one has a gold border. Hover for your skill.
- **`<` name `>`**: step through professions.
- **Refresh** (circular arrow): rereads your bags, gold and skills and recomputes every tab.
- **Settings** (gear): opens the settings menu. Pick one of ten color themes for this window: Gold & Steel
  (the default), Midnight, Emerald, Crimson, Arcane, Tidal, Ember, Slate, Sandstone and Rose. Each row shows
  a preview of its colors. Below the themes, **Window opacity** sets how see-through the window is, from 60%
  (the game world shows through clearly) to 100% (solid, no see-through); the default is 97% (barely see-through). Drag the
  slider or use the mouse wheel on it. Changes are instant and saved for every character on your account.
  Click the gear again to close the menu. `/ax theme` lists the themes, `/ax theme ember` or `/ax theme 7`
  picks one; `/ax opacity 70` sets the opacity (`/ax opacity` alone shows it).
- **back / front**: sends the window behind other windows (the auction house, your bags) or brings it to the
  front. Remembered.
- **x**: close.

**Tabs** (second row): Crafts, Raid Items, Vendor, Crates, Writs, Skill Up, Favorites, Auctions, Ledger,
Gold, Inventory, Cart.

**Bottom ribbon**: your gold, the full-scan countdown and what the current scan is doing, and **Add to cart**
(shows how many rows are ticked).

**Tables.** Click any column header to sort: highest first, click again for lowest first, a third time
for the default order (names sort A to Z first). The mouse wheel scrolls. On most tables, left click on a
row searches that item in the auction house; rows with a `+` expand instead. A `?` at the end of a row opens
the recipe source box (section 10).

## 7. The tabs, one by one

### 7.1 Crafts

The heart of AuctionX: every recipe of the selected profession, best profit first.

Toolbar: **Full Scan**, **Scan profession**, **Stop**, **Expand all / Collapse all**, **Track crafts / All
crafts** (show only tracked crafts), **Known only / All recipes** (only recipes you or an alt know; this
also applies to Skill Up), **Profitable** (only crafts with a real profit), and a **Search** box. The scan
buttons show on every tab; the list filters only on Crafts and Favorites (Known only also on Skill Up).

Columns:

| Column | Meaning |
|---|---|
| tick box | pick this craft for the cart (the product, crafts x yield) |
| `+` / `-` | expand to the materials |
| Craft | name; `xN` when a craft makes several; `(alt)` an alt knows it; `(unknown)` nobody does |
| Qty | how many times to craft; `-` and `+` change it (steps of 1 up to 5, then 5, up to 200). Materials are priced up the real ladder, so more crafts can cost more per craft |
| Cost | materials for that many crafts; "no price" when not enough is listed |
| Sells for | sale after the 5% cut; `!` = spiked price, the usual one is used |
| Profit / Profit % | green when positive |
| Sold/d | units of the product sold per day |
| Last sold | how long ago the latest inferred sale was |
| Learn | skill needed to learn the recipe (`~` = estimate). Red while your skill is below it; otherwise the recipe's colour at your skill (orange, yellow, grey) |
| Signal | **Buy**: profitable and materials at or under their usual cost. **Fair**: profitable, materials a bit high, or the product hardly sells (under 0.1 a day). **Wait**: no profit, a spiked sale price, materials 20%+ over usual, or not enough listed |
| star | add to **Favorites** |
| `?` | where the recipe comes from (hover for a summary, click for the full box) |
| Track box | tracked crafts show under Track crafts, go into Stock up, and their missing materials into the Cart's Add tracked |
| `x` | hide the craft (Clear brings it back) |

**Expanded craft.** One line per material: quantity, cost, where it comes from (AH, TSM price, vendor, or
"short N" when not enough is listed), its usual price, and an orange age when the scan is over a day old.
Click a material to search it; tick it to put just that material in the cart. A last line summarises the
last 10 inferred public sales of the product (average, low, high, units, latest); hover it for each sale's
time window, click it to search the product.

**Footer.** **Stock up** adds buy entries for the tracked crafts' auction house materials and sell entries
for the products to your plan, adds those materials to the Cart, and lists vendor materials in chat.
**Clear** resets tracking, quantities and hidden crafts (favorites stay).

**Deals** (bottom panel). Materials used by at least one recipe of this profession, listed now 20%+ under their
usual price over the last **1**, **3** or **7 days** (buttons on the right): price now, usual, discount, saving
per unit, how many units are at that price and what they cost in total, how many recipes use it, and how many
are listed. Your own listings are left out (a TSM price can't tell them apart). `T` marks a TSM price. Click to
search.

### 7.2 Raid Items

Fifty raid consumables (flasks, elixirs, potions, runes, food, scrolls, stones, class reagents). Two views,
picked with the buttons at the top.

**Consumables**: each item as a craft flip (craft cost, sale after the cut, craft profit) and a timed flip:
**Now** (lowest ask) against **Usual** (7-day median), **vs** (percent), **Buy hr** and **Sell hr** (the
cheapest and dearest hour of day in your scans, your clock), **Sold/d** and **Flip**: **Buy** when 15%+
under usual, **Sell** when 15%+ over, else Hold. Click a craft (`+`) to see its materials and, for a vendor
recipe, the vendor with zone and coordinates (click that line for a map pin). Pick **x1 / x5 / x10 / x20** and
**Shop open** adds the materials of every expanded craft you are short of to the plan and the Cart, then
opens the Cart. Tip: stock up before raid nights, sell on them.

**Raw materials**: every raw material those crafts use. Crafted in-between reagents (oils) are broken down
into what they are made of; vendor goods (vials, spices, water) are left out. Columns: **Recipes** (how many
raid crafts use it; click the row to list them), Now, Usual, vs, **Market** (TSM market value) and **vs market**
(above or below it), Buy hr, Sell hr, Sold/d, Flip.

### 7.3 Vendor

Listings priced below what a vendor pays for the item, from your latest scans: lowest ask, vendor price,
how many units are under it, what they cost and the profit if you buy them all and sell them to any vendor.
The title shows the total. Buy by hand.

### 7.4 Crates (Waylaid Crates)

Waylaid Crates drop from mobs, trade on the auction house, and each takes **one** of several listed bundles.
Turned in, they pay Merchant's Favor (white crates half of green ones; Artisan amounts are unconfirmed and
marked `?`).

Boxes: crates listed, cheapest Favor, best crate, crates you hold. Columns: crate, tier, **Crate price**,
Listed, vs usual, **Cheapest fill** (the cheapest bundle), **Fill cost**, **Total** (crate + fill),
**Favor**, **Per Favor** (Total / Favor). Sorted cheapest Favor first.

Click a crate to see every bundle: buying it on the auction house, crafting it with a recipe you or an alt
know (up to three crafting levels deep), and, in gold, "X if you learn Y" when a recipe nobody knows would be
cheaper. The cheapest option is green; "(have N)" shows what your characters already hold.

Buttons: **Listed only** (hide crates nobody is selling), **Watch crates** (adds every crate and bundle item
to your watchlist so a watch scan can price them), **Shop open** (adds the crate, if you don't hold one, and
its cheapest fill for every expanded crate to the plan and Cart).

### 7.5 Writs (Craftsman's Writs)

A Craftsman's Writ is a one-item delivery order: bring the item to the writ's customer in the open world for
supply reputation and a coin pouch. Writs drop from mobs and chests, come out of Sealed Writs, and trade
on the auction house. They pay no Merchant's Favor.

Columns: writ, tier, **Writ price**, Listed, **Needs** (the item), **Fill cost** (cheapest way to get the
item: buy or craft), **Total** (writ + fill; a writ you hold counts as free), **Coin** (typical pouch),
**Rep**, **Per 100 rep** (net cost after the pouch, per 100 reputation; green `+` means you make gold).
Cheapest reputation first. Sealed Writs are priced with the average fill of their tier.

Click a writ to see the fill options and the customer to turn it in to. Writs not in the built-in list
are added automatically, marked "(seen)", once one shows up in your scans. Buttons: **Buyable only** (writs
you hold or can buy), **Watch writs**, **Shop open** (as for crates).

### 7.6 Skill Up

The cheapest way from your current skill in the selected profession to a target: **to 75 / 150 / 225 / 300**
(default: your current cap). Re-planned at current prices every refresh.

How it chooses: for each skill point, the recipe with the lowest expected cost: materials divided by the
chance to skill up (100% while orange, falling to 0% at grey), plus the recipe's own price spread over the
points it can still give. Trainer and vendor recipes always count; drop recipes only when listed on the
auction house. Forever-only recipes count once you know them.

Boxes: skill, materials total, recipes to learn, grand total. Columns: craft, skill range, crafts, chance,
materials each, step cost, **Recipe from** (known, trainer, vendor with name, or AH), recipe cost, learn
level, **Wait** (time-gated recipes).

Click a step to open its materials (count, price each, total, AH or vendor); a vendor recipe also shows its
vendor and location, and clicking that line sets a map pin (and a TomTom arrow when TomTom is loaded).

**Cooldowns: skip / 1 day / 3 days / 1 week**: time-gated recipes (transmutes, Mooncloth) are skipped by
default; pick a time budget to let the plan use as many as fit (one now, one per cooldown after).

**Shop all**: tracks the plan's crafts with their counts and adds every material you are short of (after what
all your characters hold) to the plan and the Cart, then opens the Cart.

### 7.7 Favorites

The crafts you starred, per profession, in the same layout as Crafts.

### 7.8 Auctions

Your listings on every character (as of each character's last visit to the auction house's Auctions tab),
against the cheapest listing by someone else in your latest search: your price, **Lowest other** (T = TSM,
which may include yours), **Undercut by**, **Ahead** (units cheaper than yours), time left and a suggested
**Repost at** price. Boxes: listings, value listed, how many are undercut, when last read. A listing whose
time ran out since that character last looked shows **ended?** (sold or expired, the game hasn't said) and is
left out of the boxes and of Inventory's "On AH". Cancelling and reposting is up to you.

### 7.9 Ledger

Sales, purchases, expiries and cancels over **7, 30 or 90 days**, read from auction house mail whenever you
open a mailbox (sales after the 5% cut). Per item: sold (units), revenue, bought, spent, net, expired (units),
cancelled (auctions), expire % (expired units out of sold + expired units). AuctionX never takes, returns or deletes mail; mail you never open in game is not counted. Kept 90
days.

### 7.10 Gold

Gold on all your characters (each as of its last login), the change since yesterday and over 7 days (the
account total is logged once a day on login; on days you didn't log in, the newest earlier day is used, shown
as "vs <date>"), a bar per character, and the game's gold and auction statistics for the
logged-in character where the client provides them.

### 7.11 Inventory

Every item across your characters on this auction house: bags, bank (as of your last bank visit), mail (as of
your last mailbox visit) and on the auction house, valued at the usual price (else lowest listing, else vendor
price). Boxes: gold, items, on auction, **net worth**.

### 7.12 Cart

See section 8.

## 8. Ticks, the Cart and buying

**Ticks.** Every craft and material row on Crafts, Favorites, Raid Items (both views), Skill Up, Crates and
Writs has a tick box on its left. A craft row means the product (crafts x yield); a material row means the
needed count. Ticks are not saved between sessions. **Add to cart** (bottom right of the window) puts every
ticked row in the Cart and clears the ticks.

Other ways into the Cart: **Add tracked** (Cart tab: what your tracked crafts are short of after bags, bank
and mail of every character), **Stock up**, **Shop all** and **Shop open**.

**The Cart tab.** Per item: want, bought, left, **Max (market)** (the highest price per unit it will pay:
TSM market value, else the usual price), lowest now, estimated cost, and a status (filled, over market, none
listed, how many are at or below market...). Boxes: items, still to buy, estimated cost, your gold. The Cart
is kept per auction house.

Row controls: click to search; **Shift-click** +1, **Ctrl-Shift-click** +10, **Shift-right-click** -1,
**right-click** removes. Buttons: **Add tracked**, **Remove filled**, **Clear cart**.

**Buying.** The game only allows a purchase inside a click or key press, so AuctionX does one step per press.

- **Buy all** (big button, bottom right; also the key binding and `/ax buy`): press it once per purchase.
  Between presses it searches ahead (at most one search per 1.5 seconds) and lines up the next buy; the
  button tells you what the next press does ("Buy 20 x Tin Ore", "Confirm 1g 20s"). It stops when the cart
  is filled, the auction house closes, or three buys in a row fail.
- **Buy next**: the same, fully by hand: each click searches one item, starts one purchase or confirms one.

Rules it follows: never above the max price; never your own listings; stackable goods buy the cheapest
units first up to what is left and what your gold covers; other items buy the cheapest single stack that
fits what is left. If the server's price comes back higher than planned, the purchase is cancelled. Items with
nothing at or below market are skipped for the round ("Done for now"); press again later to look again. It
won't buy while a watch scan is running.

## 9. At the auction house

**Movable, resizable window.** Drag the auction house by its title bar (or any empty part) to move it.
Drag the gold square just below the bottom right corner to make the window bigger: the result lists get
more rows and wider columns, and AuctionX's chart and stats re-fit. It can't go smaller than Blizzard's
size. Hold Ctrl and scroll on the title bar to zoom everything (0.5 to 1.6). The spot, size and zoom are
remembered. `/ax ah reset` puts it back, `/ax ah scale 0.9` sets a zoom, `/ax ah lock` locks or unlocks it,
`/ax ah` shows the current state.

**AX tab.** The **AX** tab at the end of the auction house's bottom tab row (after Buy, Sell, Auctions and
any tabs other addons add) opens or closes the AuctionX window, same as typing `/ax`.

**Hide the category list.** The arrow button above the category list (Weapons, Armor, ...) folds it away so
the results and their columns stretch across the whole width; click it again to bring it back. `/ax ah filters` does the same.
A gold **Categories** heading sits beside the arrow while the list shows.

**7d % column.** The Browse results get a **7d %** column at the right: the lowest price listed now against
the item's usual price over the last 7 days (from your scans, else TSM's market value). Green means cheaper
than usual, red dearer, gray about the same, and `-` when there is no usual price yet.

**Market cards.** On the Browse page a row of five cards sits over the results: **Listings on AH** (auctions
in your newest full scan, its item count and age), **Items tracked** (items with a price from your scans),
**Your auctions** (live listings on all your characters here, and how many are undercut), **Gold** (this
character) and **Full scan** (the countdown, or Ready). Click the Full scan card to run a full scan; like the
button, it is refused while the 15-minute window is closed. When the 15 minutes are up while the auction house
is open, the Full scan card turns gold, pulses and plays a short chime: one click runs the scan. It never
scans on its own. The results move down to make room. `/ax ah cards`
turns the cards off or back on.

**AuctionX logo.** The AuctionX coin replaces the auctioneer's portrait in the top left. `/ax ah logo` turns
it off or on.

**Item page chart.** Click an item in Browse and a chart appears under the price list: lowest ask (gold
line), median ask (grey), TSM market value (blue, when close to the data) and units listed (bars). Ranges
**24h, 3d, 7d, 1mo, 3mo, 1y** (remembered). Hover for each scan's values. The stats box beside it shows:
lowest and listed now, range average/low/high, change, average listed, cheapest hour of day, TSM market,
region average and historical, sold per day, sale rate, craft cost and craft vs lowest (when craftable),
vendor price, your auctions of it, and a post price for items you own. On stackable goods the stats sit under
the buy controls and never cover the Buy button. `/ax chart` turns the chart off and on.

**Candlestick window.** **Pop Out Chart** on the auction house's top row (beside Back and "N Available"),
or `/ax candles <item link or id>` (or `/ax candles` with an item page open), opens a separate price chart
window styled like a stock-market chart: one candle per time slot (open, high, low, close of the lowest ask),
flat grey candles carrying the last price between scans, units listed underneath, a range menu (**6 hours** to
**1 year**), a style menu (**Candles / Line / Area**), **MA 7/25** and **TSM market** check boxes, a crosshair
with an O/H/L/C legend, the current price tag on the axis, the price ladder ("Market Depth", with the biggest
"wall" called out) and High / Low / Listed Now / Sold / Day. Scroll to zoom, drag to pan, double-click or
**Back to now** to reset. It opens beside the auction house; move or resize it and it remembers where.
`/ax candles reset` puts it back.

**Auctions tab columns.** Your listings get **Buyout Price**, **Market** (TSM market value per unit),
**Gap** (how far your price sits above, red, or below, green, the lowest listing by someone else, from a
search under 2 hours old, else TSM's lowest buyout) and **Total** (what the whole listing sells for). The
Bid Price column is removed. If anything goes wrong, Blizzard's columns come back.

**Post window** (docked to the right of the auction house, and the terminal's **Post from bags** page). Every
item in your bags that can be auctioned, priced at the lowest listing someone else has up now (from your
last scan, else TSM's lowest buyout; market value if nobody lists it), most valuable first.
Tick items (or **All** / **None**), pick a duration (2h / 8h / 24h, remembered), and each click of
**Post next** posts one ticked item: all of it for stackable goods, one stack for others. If the game asks
for confirmation (a price far from usual), the button turns into **Confirm post**. The game only lets an
addon post inside a click, so it is one click per item: it can't list everything in one go. Close it with `x`. The
**Post from bags** button on the auction house title bar (next to the close button) opens or closes it, as
does `/ax post`.

**Browse tints.** Items in your imported plan are tinted in the browse list: green = buy, blue = sell,
yellow = watch.

**The terminal.** When the auction house opens, the AuctionX terminal opens in its place: the game's own
auction house window is moved out of sight while the terminal shows (it stays open behind it, so buying and
posting still work). Close the terminal to get the game's window back; `/axt` opens the terminal again.
`/axt dock off` stops it opening with the auction house; `/axt` opens or closes it anywhere. The **AX**
button in its title bar (or **AuctionX** at the top of the sidebar) shows the AuctionX window (`/ax`) inside
the terminal; `/ax` still opens it on its own anywhere else. **Refresh** (next to the close button) pulls in
AuctionX's newest prices, reads your auctions again and redraws the page. The terminal starts with all of
AuctionX's price history (your scans and the shared history), added a little at a time after you log in and
again after each auction house visit. It has a sidebar of pages:
- **Overview**: the AuctionX Index, gold traded, listings on the AH, top gainer and loser, and a table of
  every item with its price, 24h % and 7d % change, listings and how many sold. Filter by name, price,
  category and movers.
- **Chart**: your watchlist, a candle chart of any item (zoom with the wheel, drag to move), Market Depth
  and price alerts. Click **Market Depth** at the AH to load the item's live listings; then click a price
  to buy up to it (two clicks: price, then confirm) or right-click to post under it. The Profile view shows
  everything known about the item.
- **Deals** (listings under what they're worth, and Resets), **Crafting**, **Loot** (dungeon drops worth
  selling) and **Lab** (test trading ideas on past prices).
- **Auctions**, **P&L** and **Ledger**: your auctions, profit and loss, and every purchase and sale.
- **Post from bags**: the post window above, inside the terminal. Tick items, pick 2h / 8h / 24h, and click
  **Post next** once per item.

The button at the top right shows the time to the next full scan and turns into **Full scan ready** when
you can run one. The terminal runs a full scan by itself when the auction house opens and again every 15
minutes while it stays open (the server allows one each 15 minutes); `/axt autoscan off` turns that off and
you click the button instead. A scan from the market cards or `/ax scan` fills it too. Your auctions refresh when you open the game's Auctions tab or click Refresh on
the terminal's Auctions page. `/axt help` lists the terminal's commands.

## 10. Everywhere else in the game

- **Item tooltips**: "AuctionX: low X, N listed (age)" on every item AuctionX has seen; on items you own, a
  "post at" price; and your plan line for plan items.
- **Profession window**: an **AuctionX** button (top right) opens the window on that profession, and each
  reagent shows its auction house and vendor price, the cheaper in green.
- **Merchants**: opening one records its prices for crafting materials sold in unlimited stock.
- **Mailbox**: opening it feeds the Ledger and the mail column of Inventory.
- **Bank**: opening it records your bank for Inventory, the shopping lists and crate/writ "have" counts.
- **Recipe source box** (`?` on any row): learn level; vendors your faction can use (name, zone,
  coordinates; click for a map pin and TomTom arrow), how many more are other-faction only, and the price
  (gold, an item, or a currency such as Merchant's Favor); trainers; quest or fishing; the recipe item on the
  auction house (click to search); the monsters it drops from when it only drops; and a Wowhead link to copy
  (Ctrl+C). It never guesses: an unknown source says so.

## 11. Plans

A plan is a list of buy, sell and watch entries. **Stock up**, **Shop all** and **Shop open** add to it. You
can also paste one with `/ax import` (Import button or Enter; **Clear plan** removes it):

```
AX1;B:<itemId>:<max copper each>:<qty>;S:<itemId>:<copper each>:<qty>;W:<itemId>
```

`B` = buy up to qty at or below the price, `S` = post qty at the price, `W` = just watch. Example:
`AX1;B:2771:125:95;S:3576:140:20;W:2589`. Plan items are tinted in the browse list, show a plan line in their
tooltip, and join the watchlist. Plans are advice: buying happens through the Cart or by hand.

## 12. Slash commands and key binding

| Command | Does |
|---|---|
| `/ax` (or `/auctionx`, `/ax crafts`) | open or close the AuctionX window |
| `/ax scan` | full scan (auction house open, 15-minute limit) |
| `/ax watchscan` | search the watchlist, one item at a time |
| `/ax watch` | list the watchlist |
| `/ax watch add <link or id>` / `del <link or id>` / `clear` | edit the manual watchlist |
| `/ax watch recipes` | include or leave out your known recipes' items |
| `/ax cart` | open the Cart tab |
| `/ax buy` | one Buy all step (put it in a macro) |
| `/ax post` | show or hide the post window |
| `/ax ah`, `/ax ah reset`, `/ax ah scale <0.5-1.6>`, `/ax ah lock`, `/ax ah filters`, `/ax ah logo`, `/ax ah cards` | auction house window position, size, zoom, category list, logo, market cards |
| `/ax chart` | item page chart on or off |
| `/ax candles [link or id]` | candlestick window (`/ax candles reset`: default position and size) |
| `/ax theme [name or number]` | list the window themes, or pick one |
| `/ax opacity [60-100]` | show or set how see-through the window is (100 = solid) |
| `/ax import` | paste a plan |
| anything else | prints the list of commands |

**Key binding**: in the game's Key Bindings, under AddOns > AuctionX: "Cart: Buy all (one step per press)".

## 13. Safety: what AuctionX will and won't do

- Every request to the auction house starts from your click or key press. Nothing runs on a timer by itself;
  every scan ends on its own.
- One click or key press is one purchase step or one post. No bulk buying or posting in a single press.
- Searches are paced well under what Blizzard's own UI sends while you browse, wait for the game to say the
  auction house is ready, and back off when the server drops a request.
- Full scans respect the 15-minute account limit, including scans made by other addons.
- It only adds its own frames; it doesn't replace Blizzard's or other addons' windows (the Auctions tab
  columns are swapped, with Blizzard's coming back if anything fails).
- It never takes, returns or deletes mail.

## 14. Your data

Everything is stored in your account's SavedVariables file (`AuctionX.lua`), written by the game on
`/reload`, logout or exit. It holds: scans (per auction house), characters (gold, level, skills, known
recipes, bags, bank, mail, auctions, statistics), item names, your watchlist, plan, cart, vendor prices,
ledger, daily gold log and settings.

History kept: every scan of the last 24 hours; one full scan per 6 hours for days 2-3; one summary per day
per kind for days 4-30; at most 40 detailed full scans. Ledger: 90 days. Prices are kept separately per
auction house (faction and game mode), and alts on the same auction house share them.

Nothing is sent anywhere by the addon. Deleting `AuctionX.lua` resets everything.

## 15. Optional companion tools

These live in the project's GitHub repository, not in the addon zip. None of them talk to the game or the
auction house; they only read files the game already wrote.

- **Desktop app** (`AuctionX.exe`, Windows): a read-only window onto your AuctionX data, with a category tree
  like the game's, crafts, gold, ledger and more. It rereads the data every few seconds, so a `/reload` shows
  up on its own.
- **Parser** (`axparse.py`, Python): keeps every scan in a database forever and writes a JSON summary (with
  the same craft ranking) for your own tools. `python axparse.py --watch` re-parses after every `/reload`.
- **Shared price database**: with two PCs, one runs the parser as a small home-network server; the other
  uploads its scans after each save. The parser writes an `AuctionX_History` addon whose history (up to a
  year) appears in the item page chart on both PCs. Setup: `tools/install-sync.ps1` (see the README); on the
  uploading PC, pass `-Server` with the database PC's IPv4 address.
- **Other addons' price history**: if another installed AH addon keeps a price history the parser can read,
  it copies that history into the database whenever the addon's saved file changes, so it shows in the item
  page chart. It only reads that addon's files. Days AuctionX already scanned an item keep AuctionX's own
  prices; imported points are history only and never count as a current price.
- **Hourly Blizzard prices** (optional, database PC): with a free Blizzard developer API client saved in
  `data\blizzard_api.json` (see the README), the parser also checks every 15 minutes for a new snapshot of your auction house (Blizzard publishes about one an hour)
  from Blizzard's official web API, so the chart has hourly history even when you are not online. This is a
  web request outside the game, so it cannot trip the auction house's limits. Blizzard only allows its data to
  be kept 30 days, so these snapshots are deleted after that; your own scans are kept.
- **Updater** (`tools/update.ps1`): installs the latest release if it is newer.

## 16. Troubleshooting and FAQ

**The list is empty or says "no price".** Prices come from scans. Do a Full Scan or Scan profession at the
auction house. "no price" means not enough of a material is listed to cover the craft.

**"Full scan is on cooldown".** The server allows one full scan per 15 minutes per account, and another
addon may have used it. The ribbon shows the time left. Scan profession works in the meantime.

**Known only shows nothing / Crates say nobody knows a recipe.** Open each profession window once on each
character so AuctionX can read your recipes.

**My alts' gold or items are old.** Other characters' data is from their last login (bank: last bank visit,
mail: last mailbox visit).

**Buy all says "Done for now".** Everything left is over the max price or not listed. Press again later.

**Buy all says "Slow down" / "server is busy".** It is pacing itself; press again in a moment.

**The post price looks odd.** It is TSM's market value (or your usual price). Items without one show "no
price" and can't be ticked.

**The chart says "No AuctionX scans of this item in this range yet".** Search the item a few times over the
day, or include it in a watch scan.

**The auction house window is in a strange place.** `/ax ah reset`.

**My data didn't save.** The game writes addon data only on `/reload`, logout or a normal exit, not on a crash.

**Does it work for Horde?** Yes. Prices are per faction auction house. Some crate and writ notes name the
Alliance turn-in NPCs.

## 17. Glossary

| Term | Meaning |
|---|---|
| Ladder | every price tier of an item with its unit count, cheapest first |
| Lowest ask / Now | the cheapest listing |
| Usual | normal price: TSM market value, else your 7-day median lowest ask |
| Market | TSM market value, else usual |
| Spike `!` | post price over 1.5 x usual; usual is used instead |
| Sold/d | units sold per day (TSM region rate, else from your scans) |
| Signal | Buy / Fair / Wait (see 7.1) |
| Fill | the cheapest way to get what a crate or writ asks for |
| Per Favor / Per 100 rep | total cost per Merchant's Favor / per 100 supply reputation |
| T / TSM | a price from TradeSkillMaster instead of a fresh scan |
| House | one auction house: your faction on this game mode |
