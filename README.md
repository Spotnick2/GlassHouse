# Glass House

A World of Warcraft: Forever addon for the auction house, **in development**. Nothing is released
yet.

What it will do:

- **A full auction house scan** in one click, without freezing the game, and the lowest price of
  every item it saw.
- **Prices on tooltips**, with when they were seen ("12g 34s, seen 3 h ago").
- **Each of these only if you turn it on** (all off by default), and only on your own ruleset:
  - **sync with your other account** (both logged in, over Battle.net);
  - **share scans with your guild**: guildmates with Glass House ask your client for the prices
    they need;
  - **answer price checks**: someone writes `?[item]` in guild chat or whispers you, and Glass House
    replies with the price. In guild, only one Glass House answers.

The design is [docs/PLAN.md](https://github.com/Spotnick2/GlassHouse/blob/main/docs/PLAN.md).

## Development

- `pwsh tests/run.ps1`: the unit tests (Lua 5.1, [WowTestKit](https://github.com/Spotnick2/WowTestKit)).
- `pwsh Tools/deploy.ps1`: copy the addon into the game for testing.

## Licence

MIT, see [LICENSE](https://github.com/Spotnick2/GlassHouse/blob/main/LICENSE).
