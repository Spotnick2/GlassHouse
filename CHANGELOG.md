# Changelog

## v0.1.0 (in development)

- The project starts: the plan (`docs/PLAN.md`) and the scaffold.
- **Full scan**: a scan button under the auction house (or `/gh scan`) reads every auction in
  about a minute, without freezing the game, and keeps each item's lowest price. Weapons and armor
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
  auctions, and a market value one cheap auction can't skew (the cheapest 15 % of the quantity).
  `/gh price <item>` shows them.
- **For other addons**: `GlassHouse.API.GetPrice(item)`, `GetMarket(item)` and a callback when
  prices change (`docs/API.md`), to price a craft's reagents, for example.
- `/gh status` (prices held, next scan, memory) and `/gh price <item>`.
