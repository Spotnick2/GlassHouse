# Glass House API for other addons

Glass House keeps the lowest auction price of every item from its full scans, and any addon can
read them: to price a craft's reagents, value loot, choose what to disenchant, and so on. This page
is the contract. **Version 1** functions keep their names, arguments and meaning in every later
release. A change that would break them goes in a version 2 next to them, never in their place.

## Finding it

```lua
local GH = GlassHouse and GlassHouse.API
if GH and GH.version >= 1 then
    -- GH.GetPrice(...) and the rest
end
```

Add `## OptionalDeps: GlassHouse` to your TOC so Glass House loads first. The prices are there
from the first frame after login. If you check earlier, at your own file's load, check again
later or register a callback (below).

## Functions

### `GlassHouse.API.GetPrice(item)` → `copper, seenAt, exact, source`

The lowest buyout **for one item** (a stack's buyout divided by its count, rounded up), from the
newest scan that listed the item.

- `item`: an itemID (`2589`), an item link (`|Hitem:...|h[Linen Cloth]|h`), or an item string
  (`item:2589:...`).
- `copper`: the price, an integer in copper. `nil` when Glass House has no price for the item.
  Then the other returns are `nil` too.
- `seenAt`: when that price was seen, in server time (`GetServerTime()`, seconds). An item missing
  from later scans keeps its last price, so compare `seenAt` with the time to judge it: a price
  from last week may be gone.
- `exact`: `false` when you passed a link to one variant of an item ("of the Bear", "of the
  Eagle"…) and Glass House has no price for that variant: `copper` is then the cheapest variant.
  `true` otherwise. An itemID always asks for the cheapest variant, so its answer is `true`.
- `source`: who scanned it. `"me"` is a scan on this account. `"alt"` came from your other
  account, and `"guild"` from a guild member, when you turn on those shares.

Prices are those of the character's own auction house: its ruleset (PvE, PvP, RP, Hardcore) and
its faction. `GetPrice` never raises an error. A bad argument returns `nil`.

```lua
-- What a craft costs from the auction house, and the oldest price used.
local function CraftCost(reagents)   -- { [itemID] = count, ... }
    local total, oldest = 0, nil
    for itemID, count in pairs(reagents) do
        local copper, seenAt = GlassHouse.API.GetPrice(itemID)
        if not copper then return nil end   -- a reagent never seen
        total = total + copper * count
        if not oldest or seenAt < oldest then oldest = seenAt end
    end
    return total, oldest
end
```

### `GlassHouse.API.GetMarket(item)` → `marketCopper, quantity, auctions, seenAt`

An item's market figures from the scan that set its lowest price. `item` is taken as in
`GetPrice`. Always the item's own figures: a variant's link gives its item's.
- `marketCopper` is a price one cheap auction can't skew: the average unit price of the cheapest
  15 % of the quantity listed, from at most the 8 cheapest auctions, each counting at most 65 535.
  It's saved within ±0.25 % and returned in whole copper. It's `nil` when it is over ~163 times
  the lowest price, a figure the saved form can't hold; the other values still return then.
- `quantity` is how many were listed (at most 8 388 607). `auctions` is in how many auctions (at
  most 1 048 575).
- `seenAt` is the same server time as `GetPrice`'s.
- `nil` when the item has no market figures: never seen, or saved before Glass House kept them.
  It never raises an error.

```lua
local market, quantity, auctions = GlassHouse.API.GetMarket(2589)
-- 1043, 212, 14: Linen Cloth's market value 10s 43c, 212 listed in 14 auctions.
```

### `GlassHouse.API.GetLastScan()` → `seenAt, source`

When the newest prices arrived, for the character's auction house, with the same `seenAt` and
`source` as `GetPrice`. `nil` before the first scan. Use it to show "prices from 3 hours ago" or
to suggest a new scan.

### `GlassHouse.API.RegisterCallback(owner, fn)` and `UnregisterCallback(owner)`

`fn(event)` is called when prices change: once a scan is saved, and later when prices arrive
from your other account or your guild. `event` is `"PRICES_UPDATED"`. Read the prices you need
again then. `owner` is any key you choose (your addon's name, or your table); registering the same
owner again replaces its function. An error in `fn` goes to the error handler and doesn't stop
Glass House or the other callbacks.

```lua
GlassHouse.API.RegisterCallback("MyAddon", function() MyAddon:RefreshCosts() end)
```

## What it doesn't do (yet)

- No price history, average or trend: only the latest scan's lowest price and market figures
  (history is planned after the first release).
- No vendor or disenchant price.
- Only the character's own auction house: no other faction's or ruleset's prices.
