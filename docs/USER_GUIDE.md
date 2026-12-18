# AuctionX user guide

AuctionX is an auction house addon for **WoW: Forever**. It tells you which crafts make money, what to buy
and when, and helps you buy and post at market price without spamming the auction house. This guide
covers every feature of version **3.23.0**.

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
- **Bookkeeping.** A ledger of sales and purchases from your mail, an inventory and net worth across all
  your characters, and gold over time.

AuctionX never acts on its own. Every scan, purchase and post starts from your click or key press.

## 2. Installing and updating

The easiest way is the CurseForge app: search for **AuctionX Forever** and install it, and the app keeps it
updated. Every new version goes to CurseForge automatically. To install by hand instead:

1. Download `AuctionX-<version>.zip` and unzip it into
   `World of Warcraft\_forever_\Interface\AddOns\`, so that you have `AddOns\AuctionX\AuctionX.toc`.
2. Start the game, and make sure AuctionX is ticked in the AddOns list on the character screen.
3. Type `/ax` in game. The AuctionX window opens.

**Recommended: AuctionX Data.** A separate small addon on CurseForge (search for **AuctionX Data**) with the
last 30 days of auction house prices, quantities and units sold for WoW Forever US, RP-PvP, Alliance. It is
updated twice a day. Install it next to AuctionX and your charts, usual prices, sold counts and Timed Trades
start with a month of history instead of empty. Your own scans always come first; the pack fills in the rest,
and TSM still fills whatever is left. AuctionX loads the pack only when it needs it, and not at all when you
run the shared price database yourself. Manual install: download `AuctionX_Data-<version>.zip` from the
`data-pack` release on GitHub and unzip it into `AddOns\` so that you have `AddOns\AuctionX_Data\AuctionX_Data.toc`.
It is only for that realm and faction; elsewhere it does nothing.

**Recommended: TradeSkillMaster and the TSM desktop app.** AuctionX works on its own: it prices everything
from your own scans. Those only know what you have scanned, though, so we suggest installing the free
**TradeSkillMaster** addon *and* the **TSM desktop app** (get both at https://tradeskillmaster.com/install).
The desktop app runs next to the game and keeps TSM's auction house prices up to date; without it the TSM
addon has no prices to give. AuctionX then uses TSM only where your own data has nothing:

| Addon | What AuctionX gets from it |
|---|---|
| **TradeSkillMaster** (with the TSM desktop app running) | a usual price and sold per day for items you have no scans of, the region sale rate (how often a listing sells, used for deposit losses), and a lowest-buyout price for anything you have not searched in the last two hours |

When TSM is missing, or installed but without the desktop app's prices, AuctionX shows a one-time tip about
10 seconds after login, with the download link ready to copy. Click OK and it won't show again. Type
`/ax prices` any time to see where your prices come from and get the link again.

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
   the **Cart** tab and press **Buy all**: it checks every price, asks once for the total, and after **Yes**
   each press (or mouse wheel notch over the button) buys the next purchase.
6. Craft, then post from the terminal's **Post from bags** page at the auction house (or click **Sell**
   at the top right): tick, pick a duration, click **Post** (or roll the mouse wheel over it).
7. Type `/reload` (or log out) now and then. The game only writes addon data to disk then.

## 4. How AuctionX thinks about prices

All prices are per single item, in gold/silver/copper.

**Ladder.** Each time AuctionX sees an item's listings, it stores the whole "ladder": every price tier and
how many units sit at it, cheapest first. This is why it can tell you what buying 40 Tin Ore really costs
(it walks up the ladder) instead of multiplying the cheapest price by 40.

**Lowest now / current price.** The cheapest listing from your latest scan of the item, if that scan is
under 2 hours old. Older than that, and TSM is installed, TSM's lowest buyout is used instead (marked
**T** or **TSM** in the tables; it has no ladder, so unit counts show "?"). With no TSM, the older scan is used.

**Where prices come from.** Your own data first, TSM second. "Your own data" is your scans plus, if you
have it, the shared price history addon (`AuctionX_History`, made by the optional off-game sync tools), or else
the **AuctionX Data** pack from CurseForge (section 2).
TSM fills in only for items you have no history of.

**Usual price.** What the item normally costs. In order of preference: the median of the lowest price over
your own scans (and the shared price history) of the last 7 days, then TSM's market value, then TSM's
region average.

**Market price.** In the Cart, Post from bags and the Auctions tab columns, "market" means the usual price:
your own 7-day median, else TSM's market value.

**Post price (what an item sells for).** One copper under the cheapest listing, except that a tiny lowest
listing (3 units or fewer) more than 20% below the next one is ignored as a mistake or bait. If that post
price is more than 1.5 times the usual price, it is a **spike** (marked `!`) and the usual price is used.

**Sold yesterday / sold per day.** With the shared price history from a sync server (it pulls the
Blizzard auction data about hourly), AuctionX counts real purchases: every auction has an id, so an auction
whose quantity dropped, or that vanished while it still had time left, was bought. Your own sales count like
anyone's. The game always sells the cheapest listing first, so a listing that vanished while a cheaper one
stayed was cancelled, not bought, and a listing pulled and put back up at the same size and the same or a lower
price is a repost; neither counts (before 3.23.0 they did, and busy potions showed several times their real
sales). Counts from before that fix were redone from the price tiers and show grey until a day of new counts
has built up. The
Crafts table shows **Sold yday**: units bought yesterday (your local calendar day). Each hour's purchases
are placed in the hour they happened in (the middle of the gap between two snapshots), and an hour or two
missing from an otherwise counted day is scaled in. A grey number is an
estimate: part of yesterday had no data (scaled up from the hours there were), or it came from older
price-tier drops, or there is no sales data at all and the per-day rate below is shown instead. Click `+`
on a craft for yesterday, the last 24 hours and a 7-day daily rate. Sold per day elsewhere (and the
Signal's "hardly sells") uses that 7-day rate; without it, units that disappeared between points of the
price history or your full scans (this also counts expiries and misses sales hidden by reposts), else TSM's
region sold per day.

**Last sold / recent sales.** The game doesn't report other players' purchases, so AuctionX infers them:
units missing from the cheapest tiers between two scans of an item count as bought. A cancelled cheap
listing looks the same, so treat these as estimates.

**Vendor prices.** A few threads and spices are built in. Every merchant window you open records the price
of any crafting material it sells in unlimited stock. When a vendor is cheaper than the auction house, the
vendor price is used and the material shows "vendor".

**Profit.** Sale after the 5% cut, minus materials, minus the expected deposit loss. The auction deposit
(24 h: 60% of the item's vendor sell price; shorter durations pay their share, so 2 h is one twelfth, for
the duration you post with in Post from bags) comes back when the auction sells. Each listing that doesn't
sell loses it and goes up again, so a sale costs (1 - p) / p deposits on average, p being TSM's region sale
rate (else 50%: one deposit per sale; never more than nine). Material costs and buy-up-to amounts leave out
your own listings, since you can't buy those.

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

Open with `/ax`, the **AuctionX** tab on top of the terminal, the **AuctionX** button on any profession
window (which also selects that profession), or `/ax cart` (opens straight on the Cart). These pages live in
the terminal's window, in its look: the game's red buttons and dark panels. The terminal's sidebar picks the
page. It has four groups, by what you're doing, with the most used page of each on top:
- **Market** (finding deals): Overview, Chart, Deals, Timed Trades, Arbitrage, Loot, Darkmoon, Lab.
- **Buy & Sell**: Post from bags, Auctions, Cart, Raid Items, Gear Upgrades, Disenchanting, Vendor.
- **Crafting**: Crafts, Craft Deals, Craft profit, Favorites, Skill Up, Writs, Crates.
- **Money** (what you own and what you made): Net Worth, Gains, Gold, Bank, Inventory, P&L, Ledger, Income.

Click a group's heading (the **+** / **-** box) to fold it away or open it again; AuctionX remembers which groups
you folded. When the list is taller than the window, scroll it with the mouse wheel (a thin bar on the right
shows where you are). Opening a page in a folded group opens the group.

**Title bar**
- **Profession icons**: one per profession. Click to switch. Yours are bright, others dimmed; the
  selected one has a gold border. Hover for your skill.
- **`<` name `>`**: step through professions.

The profession icons and `< name >` show only on **Crafts** and **Skill Up**, the pages that work on one
profession. Every other page (Craft Deals, Favorites, Writs, Crates, Cart, Raid Items, Vendor, Inventory, Gold)
covers all professions, so it has no profession picker: **Full Scan** and **Stop** move up into that row
(**Scan profession** is left out there) and the page gets the freed space.
- **Refresh** (circular arrow): rereads your bags, gold and skills and recomputes every page.


**Bottom ribbon**: your gold, the full-scan countdown and what the current scan is doing, and **Add to cart**
(shows how many rows are ticked).

**Tables.** Click any column header to sort: highest first, click again for lowest first, a third time
for the default order (names sort A to Z first). The mouse wheel scrolls. On most tables, left click on a
row searches that item in the auction house; rows with a `+` expand instead. A `?` at the end of a row opens
the recipe source box (section 10).

## 7. The tabs, one by one

These are AuctionX's pages in the terminal's sidebar (Crafts and the rest of Crafting, Cart, Raid Items and Vendor under Buy & Sell, Gold and Inventory under Money). They fill the terminal at full size;
on a short terminal window the lists show fewer rows (scroll for the rest). Your auctions and the ledger of
sales and purchases are the terminal's own **Auctions** and **Ledger** pages.

### 7.1 Crafts

The heart of AuctionX: every recipe of the selected profession, best profit first.

Material amounts come from the game's own recipe data, including Blizzard's live fixes: 3.21.0 has the
WoW Forever crafting-cost cuts (about 190 recipes need fewer materials, so their costs and profits changed).

Toolbar: **Full Scan**, **Scan profession**, **Stop**, **Expand all / Collapse all**, **Track crafts / All
crafts** (show only tracked crafts), **Known only / All recipes** (only recipes you or an alt know; this
also applies to Skill Up), **Profitable** (only crafts with a real profit), and a **Search** box. Full Scan and
Stop show on every tab, Scan profession only where a profession is picked; the list filters only on Crafts and Favorites (Known only also on Skill Up).

Columns:

| Column | Meaning |
|---|---|
| tick box | pick this craft for the cart (the product, crafts x yield) |
| `+` / `-` | expand to the materials |
| Craft | name; `xN` when a craft makes several; `(alt)` an alt knows it; `(unknown)` nobody does |
| Qty | how many times to craft; `-` and `+` change it (steps of 1 up to 5, then 5, up to 200), or click the number and type it (Enter sets it, Esc keeps the old one). Materials are priced up the real ladder, so more crafts can cost more per craft |
| Cost | materials for that many crafts; "no price" when not enough is listed |
| Sells for | sale after the 5% cut; `!` = spiked price, the usual one is used |
| Profit / Profit % | green when positive |
| Sold yday | units of the product bought yesterday; grey = estimate (see Sold yesterday above) |
| Last sold | how long ago the latest inferred sale was |
| Learn | skill needed to learn the recipe (`~` = estimate). Red while your skill is below it; otherwise the recipe's colour at your skill (orange, yellow, grey) |
| Signal | **Buy**: profitable and materials at or under their usual cost. **Fair**: profitable, materials a bit high, or the product hardly sells (under 0.1 a day). **Wait**: no profit, a spiked sale price, materials 20%+ over usual, or not enough listed |
| star | add to **Favorites** |
| `?` | where the recipe comes from (hover for a summary, click for the full box) |
| Track box | tracked crafts show under Track crafts, go into Stock up, and their missing materials into the Cart's Add tracked |
| `x` | hide the craft (Clear brings it back) |

**Expanded craft.** One line per material: quantity, cost, where it comes from (AH, TSM price, vendor, or
"short N" when not enough is listed), its usual price, and an orange age when the scan is over a day old.
Click a material (or a craft's name) to open its chart; tick it to put just that material in the cart. A last line summarises the
last 10 inferred public sales of the product (average, low, high, units, latest); hover it for each sale's
time window, click it to search the product.

**Footer.** **Stock up** adds buy entries for the tracked crafts' auction house materials and sell entries
for the products to your plan, adds those materials to the Cart, and lists vendor materials in chat.
**Clear** resets tracking, quantities and hidden crafts (favorites stay).

### 7.1b Craft Deals

Its own page (sidebar, under Crafting). Materials used by at least one recipe, listed now 20%+ under their
usual price over the last **1**, **3** or **7 days** (buttons on the right), for every profession in one list
(the Profession column says which use it): price now, usual, discount, saving per unit, how many
units are at that price and what they cost in total, how many recipes use it, how many are listed, and when it
was seen. Your own listings are left out (a TSM price can't tell them apart). `T` marks a TSM price. Click a
column to sort, tick rows and **Add to cart**, click a row to open its chart. The terminal's own crafting page
is now called **Craft profit**.

Rare find and "new deals" pop-ups are off; `/axt rare on` and `/axt deals alert on` bring them back. (Price
alerts on single items were removed in 3.20.0; the watchlist stays.)

Your gold shows in the title bar, right of the Options button. Est. sold now leaves out listings that were about
to run out (they most likely expired), and a price that jumps more than 25% has to show in two scans in a row
before it counts (a wall posted and pulled can't lift it). Resets show an **Est. profit** (what sells back in
7 days, after the AH cut and lost deposits); the Lab needs 3+ trades (5+ to be firm) and counts every sale 3%
under the day's price, less a deposit.

**Search items** (top bar) finds any item as you type: click a suggestion (or press Enter) to open its
chart, or click its star to add it to (or take it off) your watchlist. The watchlist's own box has the stars too. Back / Forward (`<` `>` under Options) step through the pages and charted items you went to, like a browser.

**Logo.** Click the AX logo at the top left of the window to change its background: charcoal with gold dust (the default), gold fading to black, midnight blue, deep red and purple. Your pick is saved.

**Themes.** Options (top left of the window) has a **Theme** list: Classic (the game's own gold and bronze, the
default) and ten more: Gold & Steel, Midnight, Emerald, Crimson, Arcane, Tidal, Ember, Slate, Sandstone and
Rose. A theme recolors the whole window at once, every page. Each theme other than Classic mixes at least
three colors: one for the window's border, one for buttons and the sidebar buttons, one for the background,
and an accent for headings, labels and selected items. `/ax theme` lists them; `/ax theme midnight`
(or a number) picks one. Your pick is saved for all your characters.

**Your own portrait.** The window's top-left portrait and the minimap button show the AX coin. To use your own picture instead, make a folder `Interface\AddOns\AuctionX_Custom` with a 128x128 `portrait.tga`, a
`Custom.lua` holding `AuctionX_Portrait = "Interface\\AddOns\\AuctionX_Custom\\portrait"` and an
`AuctionX_Custom.toc` listing `Custom.lua`. The portrait and minimap button then show your picture; updates of
AuctionX leave that folder alone.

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

### 7.2b Timed Trades

In the terminal's **Market** group. Items that, over the last 7 days, were cheap at the auction house's
quietest hours (usually the morning) and dearer at its busiest (the evening), so you can buy in the
morning and post the same evening.

- **The windows** are in the title, in your own clock: the 4-hour block with the fewest listings (buy) and
  the one with the most (sell), worked out from listings counted every hour. Until there are enough counts
  it uses 7-11 AM and 7-11 PM, and says so.
- **Columns**: **Now** (lowest ask, green when it's at or under the usual morning price), **Buy at** and
  **Sell at** (the typical price in each window), **Rise**, **Profit/u** (after the 5% auction cut and the
  deposits you lose on relists; the deposit itself comes back when it sells), **Held** (on how many days, of those that saw both windows,
  the evening price was 10%+ over the morning one and paid), **Listed AM** (units listed in the morning),
  **Sold/d**, **Buy/d** (a suggested amount a day: half the morning listing or 30% of daily sales, whichever is
  less, so the evening market can take them; when sales aren't known, a quarter of the morning listing, 20 at most) and **Est./day** (Profit/u x Buy/d, the default order).
- Only items listed on 2+ days with the pattern on at least 60% of them, 5+ units in the morning and a
  profit show. Single cheap or dear listings are left out the same way the chart leaves them out.
- **Early picks**: while the price history has only one day with both windows, the page lists items whose
  pattern held on that one day and says so in the footer. Treat these as tips to check, not proven trades;
  from the second full day on, items need 2+ days again.
- **Hover** a row for each day's morning and evening price. **Left click**: its chart. **Right click**:
  watch it (a `*` marks watched items). **Tick** rows, then **Add to cart**: the Cart gets the Buy/d amount.
- **Where the hours come from**: the shared price database (section 15) keeps every item's price hour by hour
  from the hourly Blizzard snapshots and your full scans, and passes a week of it to the game. Without it the
  page uses your own in-game scans of the last 2 days, which is rarely enough; with it, give it a few days.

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

How it chooses: for each skill point, the recipe with the lowest cost once bad luck is counted. The chance to
skill up is 100% while orange and falls steadily to 0% at grey (half way from yellow to grey is 50%). A
yellow or green craft is priced as its average number of tries plus a margin for a bad run, so an orange
recipe wins unless the yellow one is clearly cheaper. The recipe's own price is spread over the points it
can still give. The **Crafts** column plans for a bad run too (the average plus one standard deviation), so
most of the time you need fewer than it says, rarely more. Trainer and vendor recipes always count; drop recipes only when listed on the
auction house. Forever-only recipes count once you know them. Recipes you know, and the ones the profession
teaches as soon as you learn it, count from skill 1. Enchants count too (they make no item), and
a recipe counts whether or not its item has a price: only the materials matter. A material nobody lists
that your profession makes (Mote from Strange Dust) is priced as that craft, and the plan waits for the
skill that recipe needs; Shop all then buys what it is made from.

Boxes: skill, materials total, recipes to learn, grand total. Columns: craft, skill range, crafts, chance,
materials each, step cost, **Recipe from** (known, trainer, vendor with name, or AH), recipe cost, learn
level, **Wait** (time-gated recipes).

Click a step to open its materials (count, price each, total, AH, vendor or craft); a vendor recipe also shows its
vendor and location, and clicking that line sets a map pin (and a TomTom arrow when TomTom is loaded).

**Cooldowns: skip / 1 day / 3 days / 1 week**: time-gated recipes (transmutes, Mooncloth) are skipped by
default; pick a time budget to let the plan use as many as fit (one now, one per cooldown after).

**Shop all**: tracks the plan's crafts with their counts and adds every material you are short of (after what
all your characters hold) to the plan and the Cart, then opens the Cart. Pressing it again sets those amounts
again rather than adding them a second time (the same goes for every Shop open button).

### 7.7 Favorites

The crafts you starred, from every profession in one list, best profit first, in the same layout as Crafts.

### 7.8 Gold

Gold on all your characters (each as of its last login), the change since yesterday and over 7 days (the
account total is logged once a day on login; on days you didn't log in, the newest earlier day is used, shown
as "vs <date>"), a bar per character, and the game's gold and auction statistics for the
logged-in character where the client provides them.

### 7.9 Inventory

Every item across your characters on this auction house: bags, bank (as of your last bank visit), mail (as of
your last mailbox visit) and on the auction house, valued at the usual price (else lowest listing, else vendor
price). Boxes: gold, items, on auction, **net worth**.

### 7.10 Cart

See section 8.

### 7.10b Disenchanting

Sidebar: **Buy & Sell > Disenchanting**. Cheap gear on the auction house that should disenchant for more than it
costs, from your latest scan, with the most expected profit first.

- **How the value is worked out**: each piece of gear has a chance at dust, essence or a shard depending on its
  required level and whether it's armor or a weapon (the WoW Forever disenchanting table). Classic items
  use the game's own disenchant tables instead, which go by item level and count shields and off-hand items as
  weapons (low-level epics give 2-4 shards). Each result's chance x
  average amount x what that material sells for (your own scans first, TSM's price only for a material you have
  no recent price for) gives the **DE Value**, shown after the auction house's cut on the materials. Your own
  disenchants refine the odds over time. Random-suffix gear ("... of the Bear") disenchants the same whatever
  the suffix, so every suffix counts.
- **Columns**: **Lvl** (the required level the table goes by), **Buy at** (cheapest listing), **DE Value**,
  **Profit Each** (average), **Win** (how often ONE disenchant brings more than you paid: disenchanting is luck,
  so a high profit with a low Win needs many items to even out), **Margin**, **Units** (listed under the value;
  orange when that's more than the materials' market buys in two days), **Total Profit** and **Mats/Day** (how
  many of these the materials' sales cover a day). Click a header to sort.
- **Quality**: Greens (the default), Greens + Blues, or All. **Min margin**: Any, 10% (default), 25%, 50%.
  Both are remembered. The search box filters by name.
- **Enchanting skill**: the line at the top shows yours. On WoW Forever any Enchanting skill can disenchant any
  item. If the game ever says your skill is too low for one, AuctionX remembers that item level and shows **Lvl** in
  red on gear from that level up until your skill is higher.
- **Click** a row to find it on the auction house, **right-click** for its price chart (buy from its price ladder),
  **shift-click** to link it. Hover a row for every possible result with its chance, amount and price.
- The **Deals** page's "Disenchant" type is stricter (10%+ margin, materials priced in the last day, capped by how
  fast the materials sell); this page shows everything over your chosen margin.

### 7.11 Gear Upgrades

Sidebar: **Buy & Sell > Gear Upgrades**. The best auction house upgrade for every equipment slot, for your level
and spec, from the last full scan. Warriors only for now (Arms, Fury, Protection).

- **Spec**: Arms, Fury or Protection. It starts on the talent tree you spent most points in, and remembers your
  pick per character. Each spec has its own stat weights; hover **Weights** to see them. Arms looks for a
  two-hander (the Off Hand slot is unused), Fury for one-handers (off hand from level 20), Protection for a
  one-hander and a shield.
- **Max price**: the most you'd pay for one item (50 gold to start). Upgrades over it show in orange as
  "from <price>".
- **Rich mode**: off, each slot's BEST is the most upgrade per gold (a small base cost that grows with your level
  is added to every price, so a tiny upgrade for a few copper doesn't win). On, BEST is the biggest upgrade within
  your max price.
- **Level - / +**: plan for a coming level: shows gear you can wear at that level. A red "lvl 52" on a slot means
  the first upgrade there needs level 52.
- **Best upgrade per slot**: each slot's BEST, with its upgrade in % over what you wear ("new" for an empty slot)
  and its price in the last scan. Rings and trinkets are compared with the weaker of your two. Random-suffix gear
  ("... of the Monkey") is judged and priced per suffix. **Top pick** is the best deal of all the slots, and the
  footer adds up "Best upgrade in every slot: N items for X".
- **Left-click** a slot to list its other options on the right (BEST first). **Right-click** a slot or an option to
  buy it: AuctionX searches that item, then a box shows the price the auction house has right now (it warns when
  it's gone up since the scan or is more than your gold). Click **Buy** to buy it, or Cancel. Left-click an option
  to open its price chart; shift-click links it in chat.
- Bought items drop off the page until the next scan; equip them and the page recomputes from your new gear.
- Scores come from the item's stats only: "Use:" and "Chance on hit:" effects and set bonuses count as nothing,
  and it doesn't check weapon skills you haven't trained yet.

## 8. Ticks, the Cart and buying

**Ticks.** Every craft and material row on Crafts, Favorites, Raid Items (both views), Skill Up, Crates and
Writs has a tick box on its left. A craft row means the product (crafts x yield); a material row means the
needed count. Ticks are not saved between sessions. **Add to cart** (bottom right of the window) puts every
ticked row in the Cart and clears the ticks.

Other ways into the Cart: **Add tracked** (Cart tab: what your tracked crafts are short of after bags, bank
and mail of every character), **Stock up**, **Shop all** and **Shop open**.

**The Cart tab.** Per item: want, bought, left, **Max (market)** (the highest price per unit it will pay:
the usual price, which is your own 7-day median, else TSM's market value), lowest now, estimated cost, and a status (filled, over market, none
listed, how many are at market and how many over...). Boxes: items, still to buy, estimated cost to fill, your gold.
The estimated cost is what filling every row costs at the cheapest listings now, over-market units included
(Buy all buys those too), with any units past what is listed priced at the dearest one seen. It is an estimate
from your latest scan; the Buy all prompt's total, from the price check, is the real one. The Cart
is kept per auction house.

Row controls: click to search; **Shift-click** +1, **Ctrl-Shift-click** +10, **Shift-right-click** -1,
**right-click** (or the row's **x**) removes. Buttons: **Add tracked**, **Remove filled**, **Clear cart**.

**Buying.** The game only lets an addon buy inside a click or key press, one purchase step per press, and
on this client asking a stackable good's price counts as a step too. No addon can buy a whole cart from one
click. So AuctionX checks everything first, asks you once, and then makes every press count.

- **Buy all** (big button, bottom right; also the key binding and `/ax buy`):
  1. Press it once. It checks the price of every item in the cart (one lookup every half second, slower if the
     server is busy); the button shows "Checking prices (2 of 5)".
  2. A prompt shows the total: "Buy the cart for 23g 45s?" with how many purchases that is. **Yes** (or
     pressing Buy all again) buys the first one; **No** cancels.
  3. Then each press of Buy all, its key, or one notch of the mouse wheel over the button does the next step
     straight away: buy a listing, ask a stackable good's price, or confirm it. Presses don't wait for the last
     purchase to land; one that comes while the server is still answering does nothing, so you can just roll
     the wheel until it says "Buy all done". A stackable good takes two presses (price, then buy); a listing of
     anything else takes one.
  It never pays more than the price it checked: if a price went up since, that purchase is skipped and shown in
  Status. Press Buy all again later to check what is left.
- **Buy next**: by hand, one item at a time: a click looks the item up (a stackable good the game knows is
  priced straight away), the next asks its price if needed, the next buys it.

Rules it follows: never your own listings; stackable goods buy the cheapest
units first up to what is left and what your gold covers; other items buy the cheapest single stack that
fits what is left. Items over market are bought too, at up to 1.5 times their lowest price now: the step
says "(N% over market)" in orange, and your press is the go-ahead. If the server's price comes back higher
than planned, the purchase is cancelled. Items with nothing listed are skipped for the round ("Done for
now"). It won't buy while a watch scan is running.

## 9. At the auction house

**Crafting at the auction house.** The game's profession windows (Tailoring, Cooking, Enchanting and the
rest) open and stay open while the auction house is open, and opening one no longer closes the auction house.
Drag a profession window by its title or border to move it; AuctionX remembers the spot. The first time, with
the auction house open, it opens at the right side of the screen so it doesn't sit under the AuctionX window.
Click either window to bring it to the front (the Professions book keeps its skill bars). `/ax craftwin reset`
puts the profession windows back where they started.

**Post from bags** (a page of the terminal, first under Buy & Sell; `/ax post` or the **Sell** button at the
top right, next to Refresh, opens it). Every item in your bags
that can be auctioned, priced at the lowest listing someone else has up now (from your last scan, else TSM's
lowest buyout; market value if nobody lists it), with how that compares to its usual price and the total.
Click a column to sort. Tick items (or **All** / **None**), pick a duration (2h / 8h / 24h, remembered), and
click **Post**. All of a stackable item goes up in one post; other items one stack per post.

Each click on **Post** posts the next ticked item in full: every unit of a stackable good, or every copy of
gear that doesn't stack (five identical greens go up as five auctions from one click). Only an item split over
several partial stacks takes one click per stack. Clicks never wait for the last post to land, and the button
shows what's next and how many are left ("Post Fish Oil (2 left)"). The mouse wheel over the Post button (one
post per notch) and a key bound to **AuctionX: Post from bags: post next** in the game's Key Bindings work as
clicks too. (Where the game lets an addon post on a timer, the button reads **Post all** and one click posts
everything, one every 2 seconds; click **Stop** to stop. AuctionX tries that once and remembers if your game
says no.)

**Sell and Undercut.** Each row has two buttons on the right: **Sell** posts it at the lowest listing, **Undercut**
1 copper under it, for the duration picked at the top (hover either for the price). Stackable goods and gear that
doesn't stack go up in one click; an item in several partial stacks one stack per click. Items the game hadn't
loaded yet no longer drop off the list until a few refreshes later, and the reagent bag counts too. Junk (grey, poor quality items) isn't listed.

**Custom sell.** With the auction house open, right-click an item in your bags to open its **Chart** page with
its **Buy / Sell** pane switched to **Sell**, so you see the price history, the listings and your post together.
Type the quantity (**Max** for everything you have) and the price each (like `1g 20s 5c`, `35s` or `1.5` for
gold; **Lowest** puts back the lowest listing, **Undercut** sets it 1 copper under the cheapest listing that
isn't yours), or click a Market Depth price to sell just under it. Pick 2h /
8h / 24h, check the summary under the line (total, deposit, how the price compares to usual, the lowest listing;
labels on the left, amounts on the right) and click **Post** at the bottom. Stackable goods and
gear that doesn't stack go up in one click; an item in several partial stacks one stack per click, with the
pane counting down what's left. On the Chart page itself, click **Sell** at the top of the pane for the item
shown.

**Possible bait.** A row whose lowest listing is well under the item's usual price (under 70% of its 14-day
value) while the market price has just dropped there too is marked **(bait?)** in orange: that drop can be one
seller's cheap listing, put up to get you to sell yours low. Hover the row for the usual price. **All** leaves
those rows unticked; tick one yourself to post it anyway. `/axt sell` and the Quick sell panel ask for a second
press on such a price for the same reason.

If the game asks for confirmation (a price far from usual), the button turns into **Confirm post**. Each row
shows the deposit the post takes, and the line above the table the ticked total against your gold: a post
whose deposit you can't pay isn't sent, and says so. An item only counts as posted once the auction house
confirms it; if the game refuses (not enough gold, and the like), the message says so and the item stays ticked.

**The terminal.** When the auction house opens, the AuctionX terminal opens in its place: the game's own
auction house window never shows (it stays open out of sight, so buying and posting still work), and the
Quick sell panel is hidden with it. Closing the terminal closes the auction house.
`/axt dock off` stops it opening with the auction house; `/axt` opens or closes it anywhere. One sidebar holds
every page: the market pages below and AuctionX's own (crafting profit, favorites, skill up, writs, crates,
the cart, raid items, vendor flips, gold and inventory; see section 7). `/ax` opens it on the last AuctionX
page you used, anywhere. **Refresh** (next to the close button) pulls in
AuctionX's newest prices, reads your auctions again and redraws the page; on the Chart page at the auction house
it also loads the item's live listings. **Live Auctions** beside it opens the Auctions page (your auctions up
now). The terminal starts with all of
AuctionX's price history (your scans and the shared history), added a little at a time after you log in and
again after each auction house visit. It has a sidebar of pages:
- **Overview**: the AuctionX Index, gold traded, listings on the AH, top gainer and loser, and a table of
  every item with its price, 24h % and 7d % change, listings and how many sold. Filter by name, price,
  category and movers. **Volume** (1+, 5+, 20+ or 50+ beside the price range) keeps only items that sell at
  least that many a day over the last 7 days, in the table, the heat map and the Top Gainer / Top Loser cards,
  so one odd listing can't put an item nobody buys at the top (your pick is remembered). **Table | Heat map**
  above the search box switches to a heat map: the market as tiles grouped by category, sized by the gold each
  item traded in the last 7 days and coloured by its move over the time frame (green up, red down). Only moves
  that can be trusted are coloured (scans with 5+ listed, spikes left out); the rest are grey. Hover a tile for
  the numbers, click it for the chart.
- **Chart**: your watchlist, a candle chart of any item (zoom with the wheel, drag to move; scroll on the price
  axis at the right, or Ctrl-scroll on the chart, to zoom prices on their own, drag the axis up or down to move
  them, double-click it to fit the candles again; where the data is thin, like a few prices a day, each candle
  covers the usual gap between prices instead of leaving lone candles among empty hours; **Draw** lets you
  drag trend lines on it, Shift for a ray, right-click to delete one, saved per item; a time slot with
  no scan shows a grey candle at the last price; each time slot has exactly one candle, and price points
  with an impossible date are dropped). Stray prices are left out of the candles, moving
  averages and market value: a scan whose price is over 3x (or under a third of) the scans around it, like one
  cloth listed at 5 copper among thousands at 6 silver. Tick **Show raw** to see every scan's price,
  manipulation included; the price axis still fits the normal range, so one wild price can't flatten the
  chart. Market Depth sits at the top right, and under it the **Buy / Sell** pane, always there, with a
  **Buy | Sell** switch at its top. At the AH the page keeps the item's listings live by itself: it asks for them again every
  5 seconds while the Chart page is open (`/axt chartlive off` stops that; clicking **Market Depth** or **Refresh**
  at the top right still loads them at once). While they are current, the big price at the top is the cheapest
  listing right now, with a green **Live** next to it, and **Listed Now** counts what is listed right now. Market
  Depth lists every price level, not just the first ten: scroll it with the mouse wheel or its bar. The chart takes
  a new point from the live listings once a minute. The price, the chart, the stats and Market Depth show what is
  listed right now, so listings that sold since the last scan drop out; then click a price to buy up to it (two clicks: price, then confirm) or
  right-click to post under it. **Buy** in the pane: type a quantity and it buys at market, the cheapest
  listings first. **Max** fills in as many as the gold in your bags buys. Type a price in **Limit** for a limit
  order: nothing is bought above that price each, and if fewer are listed at or under it you get those (if the
  game's price comes back over the limit, nothing is bought). Leave it empty to buy at market. It shows the
  total, the average and highest price and how that compares to usual, and **Buy** buys that many (two clicks
  again). **Sell** in the pane: quantity, price each (or click a Market Depth price
  to sell just under it), duration, then **Post**, the same as right-clicking the item in your bags. Buying never waits for a reload: the first
  click asks the game for its price, and a box in the middle of the screen shows it with **Buy** and
  **Cancel**. Nothing is bought until you click that Buy; if the price moved since the ladder, the box says so. Items that don't stack (recipes, gear, cards) are sold one listing at a time: the first click looks up the listings, and each **Buy** in the box buys the cheapest one, so buying 2 takes two Buy clicks (when several sit at the same price, the box looks them up again between clicks). An item that stacks but is only listed in bigger stacks than you asked for is offered as a whole stack, and the box says so. Under the chart, **Sold Today** shows how many sold on the whole Auction House since midnight, and **Sold Yesterday** how many sold yesterday. Neither changes with the chart's range (High and Low do). Each is a plain number when it comes from real sales and a grey number when it is estimated (from your scans, when there is no sales data). Below those, a **buys and listings bar** covers whatever range
  the chart shows: **Volume** (gold bought plus gold newly listed), **Buys** in green (units bought and their
  gold, each at the price before it sold, the same as Est. sold), **Listings** in red (units newly listed and
  their gold) with a bar split by the two, and the **Change**. A listing that expires at the same scan hides a
  new one, so read Listings as a floor. Hover a column for what it counts. Typing in the watchlist's box suggests matching items: click one to watch and chart it. The Profile view shows
  everything known about the item.
- **Deals** (listings under what they're worth, and Resets), **Crafting**, **Loot** (dungeon drops worth
  selling) and **Lab** (test trading ideas on past prices). A flip's resale price is never above the item's
  last 3 days' price, its last day's or the previous scan's, so an item that is crashing doesn't show up as a
  huge deal. An item nobody bought all week (seen over enough scans to be sure) gets no flip: its "usual price"
  is just what sellers keep it listed at. The **Category** dropdown (Herb, Cooking, Cloth, Metal & Stone,
  Armor...) lists only the categories today's deals are in, with how many, and remembers your pick; disenchant
  deals sit under their gear's category. **Est. sold** reads both scans' listings: only units gone from the
  cheap end count as sold, so listings posted and cancelled above the market no longer look like sales. The Lab
  judges each day only against the two weeks before it (it can't peek at later prices).
  Every number on Deals explains itself: hover a column heading for what it means, or a flip or rare find for
  how its price was reached step by step (its 14-day value, the lower price used when it's falling, the
  listings you'd leave below you, the relist price, the AH cut and what you keep), how long the units take to
  sell and how many days of prices back it. Units and Total Profit count only what the AH buys in 3 days at the
  item's sales pace (`6/200` in orange). An amber **!** after a name is a risk flag (Unusual price, Falling,
  Volatile, Low volume, Thin history; red for an unusual price): hover the row for the numbers, and **Hide
  flagged** under the table leaves them out. A flip's relist price goes under every cheaper listing you
  wouldn't buy. Ctrl-click a deal to open it at the AH with its quick-buy cap set to the deal's price. Market
  prices ignore bait: a few units posted far under the usual price, with the market going on at its usual
  price above them, no longer set the price.
- **Arbitrage** (under Market): items cheaper on one auction house than they sell for on the other, your
  faction's or the neutral one (Booty Bay, Gadgetzan, Everlook), both ways. Each route shows the **Nominal**
  spread, the **Actual** spread after the selling AH's cut (5% at your faction's, 15% at the neutral one),
  **Net** (every unit worth buying, up to what the other AH buys in 3 days), **Capital** (what it ties up,
  deposit included) and **Data** (how old the older side's price is). Filter by route, minimum margin and how
  fresh the prices must be; hover a row for the full breakdown. It needs your own scans of both auction
  houses. Routes need measured sales on the selling side, so a seller posting and pulling stock doesn't look
  like buyers.
- **Darkmoon** (under Market): the four Darkmoon card decks (Beasts, Portals, Elementals, Warlords): what the
  eight cards cost on the AH against what the deck sells for after the cut, with profit and margin (hover a
  deck for every card's price and the trinket it turns in for). Below it, every prize-ticket turn-in at the
  Faire with what it costs at AH prices and the cost per ticket, cheapest first. A bundle is priced at what
  buying that many off the listings costs, not the market price times the quantity, and says "not enough
  listed" when there aren't enough. Click a row to find it on the AH. **Tickets** above the bottom table switches
  it to the prizes the tickets buy (the Darkmoon Flower up to the Orb and Amulet of the Darkmoon, 10 in all):
  the tickets each takes, the cheapest set of turn-ins that earns them at AH prices (the repeatable turn-ins as
  often as needed, the once-a-visit ones once), the prize's own AH price and the cheaper of the two. Hover a
  prize for the turn-ins and what each costs.
- **Looter** (`/axt looter`, off by default): a small movable farming overlay. It counts the raw gold you
  loot, the items you loot valued at AuctionX prices, the session time and gold per hour, and keeps the session
  across a /reload. **Start** / **Reset** run the timer, **Worth** switches the price it uses (usual worth,
  market price or vendor price; grey and soulbound items always count at the vendor price), **-** folds it to a
  small bar and **Opts** prints its commands. Gear is never counted below its vendor price, or with `/axt
  looter floor disenchant` below the higher of that and what it should disenchant into. Click an item to
  find it on the AH, right-click it for its profile. At a vendor it adds a **Sell Greys** button (up to 12 grey stacks a click, so buyback still holds them
  all). Other options: `/axt looter quality <poor..epic>`, `min 50s`, `cut on|off` (take the AH cut off),
  `trades on|off` (count trades with players), `resetpos`.
- **Net Worth** (first under Money): what you own across your characters on this faction: gold, plus what your
  bags, bank, auctions up and mail on the way would bring, less the AH cut. **Characters** shows a row per
  character (or pick one in the dropdown); **Holdings** shows every item you own, where it is and what it's
  worth (hover one to see what it adds). Items are valued at no more than their usual price (the median of their
  last 3 days), so one troll listing can't inflate them. Unrealized gains show what you bought or crafted and
  haven't sold at today's price against its cost, and a line tracks your total over time (one point an hour you
  play). Log in on each alt once, and open your bank and mailbox once, so it can count them. Item tooltips get a
  **Worth (usual price)** line when the market right now is far above normal; the bag and bank totals use it.
  **Mail** is what's on its way from the Auction House: gold from sales (after the 5% cut, with the deposit
  back) and items from auctions that ran out. It drops as soon as you take that mail, so gold you've collected
  isn't counted twice. An alt's gold is the amount it had when you last played it (since 3.20.0 logging out no
  longer saves it as 0). The bank is the copy from your last visit; since 3.20.0 something you take out just before walking
  away is no longer left in it.
- **Gains** (under Money, below Net Worth): a ledger of every flip and craft you've made, on all your
  characters, from the first one AuctionX recorded. Each row is one trade: when, whether it's sold, still open
  or part sold, what you made (or bought) and the materials it came from, which character, what it cost, what
  it sold for after the AH cut, what's still held and its worth today, and the profit or loss in gold and
  percent. A craft's cost includes your own materials at their market price. Sort by any column (newest first
  by default), pick **Show: Crafts** or **Flips**, **Status: Sold** or **Open**, a period (all time by
  default), or search by item or character. The line at the top adds up the rows shown; hover it for the
  split, wins and losses, and the best and worst trade. Hover a row for the full materials list, the AH cut,
  deposits lost and what's still held; click it for the item's chart. P&L > Positions shows each step.
- **Bank** (under Money, below Gold): what every character keeps in the bank, grouped by character (pick
  one in the dropdown, or click a character's heading row). Each item shows how many you have, its value each and
  in all (after the AH cut, the same value Net Worth counts), today's market price, how its usual price moved over
  7 days (the median of its daily prices now against a week ago, so one odd listing doesn't swing it), how many
  sell a day on the whole Auction House, and **Days to sell**: how long your stack takes to sell at that pace
  when it waits its turn behind everything listed now (green within a week, red past a month). The cards on top
  add it up: the bank's value, how much it changed this week, how much of it would sell within a week, and how
  much is slow or not selling. On a busy auction house most trade goods turn over in a day or two, so a bank of
  them can show all of it selling within a week. Hover an
  item for its lowest listing, how many are listed and which other characters bank it; click it for its chart.
  A bank shows once you've opened it on that character; it's as of that visit.
- **Auctions**, **P&L** and **Ledger**: your auctions, profit and loss, and every purchase and sale.
  Each auction on the Auctions page has a **Cancel** button at the right end of its row: one click cancels that
  one auction (the game needs a click for each). It works while you're at the Auction House the auction is on,
  the item comes back by mail, and the deposit isn't refunded. The button shows "..." until the game confirms.
  While the Auctions page is open at the auction house it reads your auctions again every 15 seconds, so sold
  and cancelled auctions drop off without clicking Refresh (`/axt autorefresh off` to stop it).
  When one of your auctions sells, AuctionX puts a short line in chat in place of the game's, such as
  "Sold [Elixir of Greater Strength] 94s96c" (the price each for a stack; how many went shows once your
  auction list is read). Turn it off with `/axt sales off`.
  Disenchants are logged as you cast them, and after you close your mailbox or bank the P&L checks what you
  really have (bags, gear, bank, mailbox, auctions): anything it still held beyond that is written off as a loss
  ("Gone"), so gear you bought and disenchanted no longer sits there as "held". `/axt pnl check` runs that check
  now and says what blocked it, if anything. Mail on the way no longer counts a stack sold in parts twice, a bad
  read of your auctions never wipes the list, and a full scan is saved only to the auction house it was started
  at (walk to another AH mid-scan and it's dropped, not saved as the wrong market's prices). Click an
  auction (or one on its way by mail) to open its chart. A green check in the Lowest column means your
  auction is the cheapest one listed.
- **Income** (under Money, `/axt income`): your gold in and out by where it came from (quests, loot,
  vendors, the Auction House, mail, player trades, repairs, training, flights; anything else is Other) for
  Today, This week, Last week, 30 days or All time. **Trades** lists every trade with another player: the gold
  and items each way, what each side was worth at AH prices, and a rating (**Fair**, **Check** when you gave
  20%+ more or an item had no price, **Lopsided** when you gave 50%+ more and 10g or over); hover a row for the
  reason. Items you hand over for gold count as a sale in the P&L ("Sold by trade"). **Players** is your own
  watchlist with a note per player: a trade window with one of them warns you in chat and on screen (add one
  there, by right-clicking a trade, or `/axt player add Name: why`). **Week** shows this week and last week
  side by side (weeks start Tuesday); last week's report prints at your first login of a new week (`/axt report
  off` stops it). Hovering or targeting a player you've traded with shows your dealings with them on their
  tooltip and in a small panel under the target frame (Alt + drag moves it; `/axt player target off|on|reset`,
  `/axt player stats off`). Everything stays on your computer.
- **P&L and Positions**: something you bought and mailed to another of your characters moves to it with what
  it cost ("Sent to <name>": no loss), and its sale there counts as a flip. Right-click a position (or `/axt pnl
  use <item> [count]`) to mark something you bought as kept for yourself: it leaves your open positions without
  counting as a loss (right-click its "kept for yourself" line to undo). A cancelled auction stays in your
  holdings as mail on the way and its lost deposit shows once as a **Deposit** line (**AH Fees** holds cuts and
  lost deposits). Gear with a random suffix, part-sold stacks and auctions that ended while you were away are
  no longer written off while you still have them.
- **Post from bags**: see above.

**Quick buy** (`/axt quickbuy`): open an item at the auction house, set a cap with `/axt buycap 1g50s`, and press
your quick-buy key (`/click AXTBuy` in a macro, with the three lines `/axt quickbuy` prints). For stackable
goods a press opens the game's Buy popup for everything listed at or under your cap and the next press
confirms it: one purchase step per press, and the key never confirms a total above what it showed you. For
gear, recipes and other single items a press buys the cheapest buyout at or under your cap. The key waits
while the Chart's ladder is buying (and the ladder while the key is). `/axt log` shows a copyable log of what
quick buy and your auction reads did, for tracking down a missed buy.

The button at the top right shows the time to the next full scan and turns into **Full scan ready** when
you can run one. The terminal runs a full scan by itself when the auction house opens and again every 15
minutes while it stays open (the server allows one each 15 minutes); `/axt autoscan off` turns that off and
you click the button instead. `/ax scan` fills it too: its full scans count in the header's "Scanned … ·
N scans", and the terminal won't ask for a scan inside the 15 minutes one of them (or another addon's)
already used, or while the auction house is still busy opening. `/axt log` shows SCAN lines for each request
and answer. Your auctions refresh when you open the game's Auctions tab or click Refresh on
the terminal's Auctions page, and by themselves every 15 seconds while the Auctions page is open at the auction
house (it stops when you switch pages, close the window or leave the auction house); `/axt autorefresh off`
turns that off. The Chart page likewise reloads its item's listings every 5 seconds while it is open at the
auction house; `/axt chartlive off` turns that off. `/axt help` lists the terminal's commands.

## 10. Everywhere else in the game

- **Item tooltips**: "AuctionX: low X, N listed (age)" on every item AuctionX has seen; on items you own, a
  "post at" price; and your plan line for plan items. That's all: AuctionX no longer adds its bigger price block
  (Vendor, Market, TSM, Disenchant...) at the bottom of item tooltips, and the Options panel no longer has
  item-tooltip switches. Hovering a row on the Auctions page shows just the item's tooltip.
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
`AX1;B:2771:125:95;S:3576:140:20;W:2589`. Plan items show a plan line in their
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
| `/ax post` | open the Post from bags page |
| `/ax theme [name or number]` | list the color themes, or pick one (also in Options) |
| `/ax craftwin reset` | profession windows back to their default spot (drag them to move them) |
| `/ax prices` | where prices come from (your scans, shared history, TSM) and the TSM download tip |
| `/ax import` | paste a plan |
| `/axt income` / `/axt report` / `/axt player add <name>: <note>` | the Income page, last week's report, your player watchlist |
| `/axt gold` (`/axt gold forget <name>`) | your gold on every character and the total |
| `/axt looter` (`on`, `off`, `start`, `pause`, `reset`, `price`, `floor`, `quality`, `min`, `cut`, `trades`, `resetpos`) | the farming overlay |
| `/axt log` | a copyable log of quick buy and auction reads |
| anything else | prints the list of commands |

**Key binding**: in the game's Key Bindings, under AddOns > AuctionX: "Cart: Buy all (check, Yes, then one
purchase per press)".

## 13. Safety: what AuctionX will and won't do

- Every request to the auction house starts from your click or key press. Nothing runs on a timer by itself;
  every scan ends on its own.
- One click or key press is one purchase step. Posting is the exception you can choose: Post all posts the
  ticked items one every 2 seconds from one click.
- Searches are paced well under what Blizzard's own UI sends while you browse, wait for the game to say the
  auction house is ready, and back off when the server drops a request.
- Gear Upgrades: right-clicking an item sends one search; buying needs your click on the price box.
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
  be kept 30 days, so these snapshots are deleted after that; your own scans are kept. The database also
  keeps a price per item per hour for 8 days, which feeds **Timed Trades** (section 7.2b).
- **Publishing the AuctionX Data pack** (database PC): `tools\publish-data.ps1 -Install` publishes the pack
  (section 2) at 6 AM and 6 PM: the last 30 days of the database, with prices, quantities and units sold only.
  No character names, gold or PC details are in it, and scan times are rounded to 6-hour blocks.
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

**The post price looks odd.** It is your usual price (your own 7-day median, else TSM's market value).
Items without one show "no price" and can't be ticked. Scan the item, or install TSM and its desktop app.

**Prices are missing for things I haven't scanned.** That's what TradeSkillMaster fills in. Install the TSM
addon and the TSM desktop app (https://tradeskillmaster.com/install) and keep the app running. `/ax prices`
tells you whether AuctionX sees TSM's prices.

**A page says "AuctionX page error", or chat says a page failed to build.** That page hit a bug; the other
pages still work. Send the message (or a screenshot) so it can be fixed.

**Does AuctionX slow my game down away from the auction house?** It shouldn't, since 3.18.0. Out in the world
AuctionX runs no timers at all; after you loot or your gold changes it updates your net worth and bag counts a
few seconds later in well under a millisecond, and its one item tooltip line takes a few hundredths of a
millisecond. (Before 3.18.0, valuing your net worth after each loot could take ~20-30 ms, a small hitch.) What it
does use is memory: your saved price history, about 60 MB for 30 days of full scans, loaded with the game.

**My data didn't save.** The game writes addon data only on `/reload`, logout or a normal exit, not on a crash.

**Does it work for Horde?** Yes. Prices are per faction auction house. Some crate and writ notes name the
Alliance turn-in NPCs.

## 17. Glossary

| Term | Meaning |
|---|---|
| Ladder | every price tier of an item with its unit count, cheapest first |
| Lowest ask / Now | the cheapest listing |
| Usual | normal price: your 7-day median lowest ask (with the shared history), else TSM market value |
| Market | the usual price |
| Spike `!` | post price over 1.5 x usual; usual is used instead |
| Sold/d | units sold per day (from your history, else TSM's region rate) |
| Signal | Buy / Fair / Wait (see 7.1) |
| Fill | the cheapest way to get what a crate or writ asks for |
| Per Favor / Per 100 rep | total cost per Merchant's Favor / per 100 supply reputation |
| T / TSM | a price from TradeSkillMaster instead of a fresh scan |
| House | one auction house: your faction on this game mode |
