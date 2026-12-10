# Changelog

## v0.1.0

- **Full scan**: the Full scan button beside the gold at the bottom of the auction house (or Scan
  auction house in the Glass House tab, or `/gh scan`) reads every auction in about a minute,
  without freezing the game, and keeps each item's lowest price. An item missing from a later scan
  keeps its last price, with when it was seen. Weapons and armor
  keep a price per variant ("of the Bear") too. The server allows one about every 15 minutes: the
  button greys out with the time left on it (12:34), and its tooltip says when the last scan was.
  Full scans run at a faction auction house only: the goblin houses (Booty Bay, Gadgetzan,
  Everlook...) are a separate market, and their listings never mix with your faction's prices.
- **Prices on tooltips**: "Lowest buyout · each  12g 34s", and with Shift the price of a full stack.
  Short labels with the amounts aligned on the right, in groups (prices, crafting, vendor) a small
  gap apart; how old the prices are in a grey line at the
  bottom ("Seen 3 h ago").
  `/gh tooltip` turns them off. More lines can be turned on, each on its own (the options page, or `/gh line`): the market value, the quantity, the stack price always, the craft cost and
  profit (when another addon loads LibForeverRecipes r5), and the vendor price when the vendor pays
  more than the auction house after its cut.
- **Options**: a Glass House page under Options > AddOns (or `/gh options`): a master switch, the
  tooltip lines grouped under Pricing and Extra information (hover one for its details), and a
  live preview of the tooltip beside them, with or without Shift held.
- **A Glass House tab in the auction house**: the scan button with its status beside it, when the
  last scan was, the prices saved and the last scan's figures, and an example tooltip with your
  settings with the button to configure them under it.
- **Market value and quantity**: each scan also keeps, per item, how many are listed in how many
  auctions, and a market value: the average price of the cheapest 15 % of the units listed.
  `/gh price <item>` shows them.
- **For other addons**: `GlassHouse.API.GetPrice(item)`, `GetMarket(item)` and a callback when
  prices change (`docs/API.md`), to price a craft's reagents, for example.
- `/gh status` (prices held, next scan, memory) and `/gh price <item>`.
- **Guards** (#15), each its own switch, all on (the options page's Guards section, or `/gh guard`):
  - **Posting below the vendor price:** when a vendor pays more than the auction would after the
    house's cut (5 % at a faction house, 15 % at a goblin one), a red "Below vendor" button covers
    Post, with the figures under it. With a mouse (or a gamepad's cursor), click it, then Post; it
    asks again if the item, quantity or price changes, and after each post. Gamepad Smart
    Navigation presses Post directly, so there the red line is the only warning.
  - **Buying over the market:** a red line on the purchase's confirmation when the price per item
    is over 2x the market value (1.5x, 3x or 5x in the options): Blizzard's Buy Now and buyout
    confirmations, and Auctionator's Shopping tab when it's loaded. Not for bids, variants ("of
    the Bear"), items without a market value yet, or at a goblin auction house.
  - **Selling to a vendor below the AH:** at a merchant, an item's tooltip says when the auction
    house pays at least 1s more each after its cut; after a sale, a notice lists what was sold
    for less than the AH pays, to buy back from the merchant's Buyback tab. Sales by any addon
    count (it reads the buyback page). Only items that can be auctioned.
  - Glass House never replaces Blizzard's buttons: the game's own clicks post and buy.
