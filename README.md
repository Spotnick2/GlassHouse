# Glass House

A World of Warcraft: Forever addon for the auction house: one click scans the whole auction house,
and an item's tooltip then shows the lowest buyout a scan saw for it, and when. Glass House also warns
before you post below the vendor price, buy far over the market, or sell to a vendor something
the auction house pays more for.

![The Glass House tab in the auction house](https://raw.githubusercontent.com/Spotnick2/GlassHouse/main/docs/screenshots/ah-tab.png)

## What it does

### A full scan in one click
Open the auction house and click **Full scan**, beside your gold at the bottom of the window, or
**Scan auction house** in the **Glass House** tab (`/gh scan` works too). The scan reads every
auction in about a minute without freezing the game, and keeps each item's lowest price per item.
Weapons and armor also keep a price for each variant ("of the Bear").

- The server allows a full scan about every 15 minutes. The button greys out with the time left
  on it (12:34), and its tooltip says when the last scan was.
- Keep the auction house open until the scan finishes. Closing it while auctions are still being
  read stops the scan, and your saved prices stay as they were.
- Scans run at your faction's auction houses only (Orgrimmar, Undercity, Stormwind...). The goblin
  houses (Booty Bay, Gadgetzan, Everlook...) are a separate market, so their listings never mix
  with your faction's prices.

### Prices on tooltips
An item's tooltip shows **Lowest buyout · each**, and with Shift held the price of a full stack.
The price is the lowest buyout from the newest scan that listed the item. A grey line at the
bottom says how old it is ("Seen 3 h ago"): an item missing from later scans keeps its last price,
so it may no longer be listed. An item no scan has listed shows no price. A variant you have no
price for shows its item's lowest price, marked as any variant.

More lines can be turned on, each on its own:
- **Market value**: the average price of the cheapest 15 % of the units listed (at least one), so
  it reflects more than the single cheapest auction. On a thin market, one cheap auction can
  still make up that whole share.
- **Available quantity**: how many are listed, in how many auctions.
- **Stack price**: never, with Shift (the default) or always.
- **Crafting cost and profit**: per item made, with the profit after the auction house's cut.
  This needs another addon that loads LibForeverRecipes r5 or later.
- **Highlight when vendoring pays more**: the vendor price, when a vendor pays more than the
  auction would after the house's cut.

![The options page, with a live preview of the tooltip](https://raw.githubusercontent.com/Spotnick2/GlassHouse/main/docs/screenshots/options.png)

### Guards
Three warnings, each with its own switch, all on by default. They add a warning and never take an
action for you: the game's own buttons still post, buy and sell.
- **Posting below the vendor price:** when a vendor pays more than the auction would after the
  house's cut (5 % at a faction house, 15 % at a goblin one), a red **Below vendor** button covers
  Post, with the figures under it. With a mouse (or a gamepad's cursor), click it, then Post; it
  asks again if the item, the quantity or a price changes, and after each post. Gamepad Smart
  Navigation presses Post directly, so there the figures line under it is the only warning.
- **Buying over the market:** a red line on the purchase's confirmation when the price per item is
  over 2x the market value (or 1.5x, 3x or 5x). It covers Blizzard's Buy Now and buyout
  confirmations, and Auctionator's Shopping tab when Auctionator is loaded. It doesn't warn for
  bids, variants ("of the Bear"), items with no market value yet, or at a goblin auction house.
- **Selling to a vendor below the auction house:** at a merchant, an item's tooltip says "Worth
  more on the AH" when the auction house pays at least 1s more per item after its cut. After a
  sale, a notice lists what you sold for less, so you can buy it back from the merchant's Buyback
  tab. It reads the buyback page, so it sees a sale however it was made: a right-click, Sell All
  Junk, or another addon.

### The Glass House tab
A tab in the auction house with the scan button and its status, when the last scan was, how many
prices are saved, and an example tooltip with your settings. **Configure tooltips** opens the
options.

## Options and commands

The options page is under **Options > AddOns > Glass House** (or `/gh options`): a switch for the
prices on tooltips, each tooltip line with a live preview (with or without Shift), and the
guards.

| Command | What it does |
|---|---|
| `/gh` | the list of commands |
| `/gh scan` | a full scan (the auction house open) |
| `/gh status` | the prices held, the next full scan, and Glass House's memory use |
| `/gh price <item>` | one item's prices (shift-click the item, or type its itemID) |
| `/gh tooltip` | prices on tooltips, on or off |
| `/gh line <name> on/off` | a tooltip line: `lowest`, `market`, `quantity`, `craft`, `vendor`; `stack off/shift/always` |
| `/gh guard <name> on/off` | a guard: `vendor`, `overpay`, `sale` |
| `/gh guard ratio 1.5/2/3/5` | how far over the market a purchase warns |
| `/gh options` | the options page |

## Good to know

- **Prices come from your own scans.** Glass House shows what the auction house listed when a
  scan last saw the item, and "Seen 3 h ago" says how old that is. It doesn't share prices with
  other players or accounts in this version.
- **One market per faction.** Prices are kept per ruleset and faction (PvE Horde, PvE Alliance...).
  A character on the same ruleset and faction sees the same prices, whichever server it is on.
- **Memory:** every item and variant seen is kept as one number, so a full set (about 35 000 on
  a busy auction house) stays small. `/gh status` shows Glass House's memory use.
- **This is a beta.** The guards are new in it. If a warning shows when it shouldn't, or doesn't
  show when it should, please report it.

## Coming later

Each of these will be off until you turn it on, and limited to your own ruleset and faction:
- sync with your other account, both logged in, over Battle.net;
- sharing scans with your guild;
- answering price checks (`?[item]`) in guild chat or whispers.

## For addon authors

`GlassHouse.API.GetPrice(item)`, `GetMarket(item)` and a callback when prices change, to price a
craft's reagents for example. See
[docs/API.md](https://github.com/Spotnick2/GlassHouse/blob/main/docs/API.md).

## Bug reports and ideas

Please open an issue: <https://github.com/Spotnick2/GlassHouse/issues>. For a Lua error, its full
text (with the stack) helps a lot.

## Credits

- [LibAHTab](https://github.com/Auctionator/LibAHTab) by plusmouse (MIT): the auction house tab.
- LibStub (public domain).

## Development

- `pwsh tests/run.ps1`: the unit tests (Lua 5.1, [WowTestKit](https://github.com/Spotnick2/WowTestKit)).
- `pwsh Tools/deploy.ps1`: copy the addon into the game for testing.
- The design: [docs/PLAN.md](https://github.com/Spotnick2/GlassHouse/blob/main/docs/PLAN.md).

## Licence

MIT, see [LICENSE](https://github.com/Spotnick2/GlassHouse/blob/main/LICENSE).
