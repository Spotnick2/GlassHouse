# Glass House: full auction-house scan, shared prices, price-check replies (WoW Forever)

## Context
The owner wants Auctionator/TSM's full AH scan without the rest of those addons, plus three shared
features: sync of the price data between their two accounts (LibAccountSync), broadcast of scan
updates to the guild, and PriceAnswer-style auto-replies to price checks (`?[item]`) in guild and
whisper. **Every shared feature is opt-in, off by default. Everything is limited to the same
ruleset** (owner, 2026-12-07). The scan and the tooltip are local.

No existing repo fits (none scans the AH, stores prices or replies in chat; GlassPearls is for small
pearls). New repo **`C:\Projects\WoW\GlassHouse`** (GitHub Spotnick2/GlassHouse), addon "Glass House",
**CurseForge project 1857732** (`glass-house`, created by the owner). Modelled on GuildSpy (growing
DB + LibAccountSync paged sync + LibGlass UI).

### Facts already established (exploration, 2026-12-07)
- Forever's AH is retail's (`Blizzard_AuctionHouseUI`, `AuctionHouseFrame`). `QueryAuctionItems`,
  `CanSendAuctionQuery`, `GetAuctionItemInfo` are gone (`PORTING-TBC-TO-FOREVER.md:338`; dump
  `forever-api-1.60.1.71309.md`). Full scan = `C_AuctionHouse.ReplicateItems()` →
  `REPLICATE_ITEM_LIST_UPDATE` → `GetNumReplicateItems()` / `GetReplicateItemInfo(i)` (0-based;
  count=3, buyout=10, itemID=17, hasAllInfo=18) / `GetReplicateItemLink(i)`. No API reports the
  replicate cooldown: Auctionator keeps its own 15-min timer.
- Behaviour model (no code copied; check `References\references.json` licence notes):
  Auctionator `Source_ModernAH\FullScan\Mixins\Frame.lua`, `Source\Database\Mixin.lua`,
  `Source\Utilities\DBKeyFromLink.lua`. PriceAnswer (ARR, behaviour only): trigger word / `?` prefix
  + one link, 15 s duplicate cache, own-echo ignore, off in combat, `issecretvalue` guards, no
  multi-client coordination.
- Chat payloads are plain in the open world; encounters activate the Chat restriction
  (`ADDON_RESTRICTION_STATE_CHANGED`, porting guide :866, :2460-2482). Senders are "First Surname".
  Addon-message throttle **drops** (≈10 burst, then 1/s **per sender**, shared by every addon;
  result 3 = lost) and GUILD/PARTY/RAID addon messages echo to the sender (:3092-3101).
- Ruleset: `C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset=10 / RPRuleset=214 /
  PvPRuleset=213)`, Hardcore first, RP+PvP = RP-PvP, a throw or non-boolean = unknown (:1062-1073).
  **One ruleset has several servers** (GUID server fields 6796 "US2 Realm 1 PvE" and 6933 "US2
  Realm 7 PvE", :1024-1035); the rule is never to key data by the server field.
- LibAccountSync r8: BNet game data, both accounts online, ≤32 KB per send, ~800 B/s, 65 ms hash
  per 16 KB, messages mode + `SendTo`. Model: `GuildSpy\AccountSync.lua` + `GuildSpy\docs\SYNC.md`.
- Tooltip model: `Shatter\Tooltip.lua` (`TooltipDataProcessor.AddTooltipPostCall`, ItemRefTooltip).

### Measured: the owner's real AH and memory (2026-12-07)
Auctionator's saved DB on both accounts (`_forever_\WTF\Account\SPOTNICK2|3\SavedVariables\Auctionator.lua`,
1.5 / 3.0 MB) decoded (CBOR chunks of 10 000) with `Tools/Measure/` (its README has the steps):
- Partitions `PvE Horde` / `PvE Alliance` (Alliance empty). One day's full scan (day 2526) touched
  **33 198 keys**: ~7 300 plain itemIDs + ~26 000 suffix keys. Largest itemID 288 206.
- `Tools/Measure/membench.lua` (Lua 5.1, **32-bit**), 47 094 real keys:

| Layout | as saved (2.5 d) | 14 d history |
|---|---|---|
| A Auctionator shape `{m,h={},a={},l={}}` | 22.4 MB | 60.9 MB |
| B `{m,seen,q,"hist"}` table | 9.0 MB | 11.8 MB |
| C one string per key | 5.2 MB | 7.9 MB |
| **G numeric key → one packed number** | **2.0 MB** | 2.0 MB |
| S whole partition as one string (saved form) | 1.0 MB | — |

Codex (round 1) reproduced G: 1.98 MiB resident, 3.97 MiB with a 33 198-key scan staged beside it,
back to 1.97 MiB after release. Decimal SV rendering of 47 094 packed keys ≈ 1.2 MB. 64-bit
client numbers are measured in milestone 1, not extrapolated.

### Codex consensus (gpt-6.2-astra, high, 4 rounds, CONSENSUS: YES, 2026-12-07)
What changed because of it: packed-number storage with batch records instead of per-item history
(F4); suffix + base keys with a cheap class filter (F5); a time-budgeted scan with a cancellable
acquisition and a non-cancellable commit plus one writer per partition (F6); a `(gen, key)`
sync cursor (F2); a market-scope gate for every shared path (F1); a 64-bit memory protocol (F8).
**One change to the owner's choice:** guild "announce + pull" pulls **only the items a member
needs** (≤ 8 keys per request), because a full pull costs ~25 min of the scanner's whole
addon-message budget per member (F7). Codex conceded the coordinator: the guild election stays a
simple claim exchange (F3).

## Design (after the Codex consensus)

### Market scope (F1)
- Partition id = `ruleset .. ":" .. faction` (e.g. `PvE:Horde`). Ruleset unknown → no partition:
  nothing is stored, shown as shared or sent.
- **Milestone 1 gate (before any shared feature ships):** prove the market is ruleset-wide. Post one
  identifiable auction (odd price) and find it in a ReplicateItems scan from (a) a character on the
  other PvE server field (6796 vs 6933) and (b) the other faction. If (a) fails, markets are
  per server: stop and take it to the owner (the realm rule forbids keying by the server field).
  If (b) succeeds, drop faction from the partition id.
  **Measured (2026-12-07, `docs/FOREVER-PROBE.md`, run #666):** (a) passes, a Realm 7 auction is in
  a Realm 1 scan; (b) fails, the two factions see different stock on the same realm. The partition
  id stays `ruleset:faction`.
- Every wire message (sync, guild, claim) is `GH1|<type>|<partition>|…`; a mismatching partition is
  dropped on receive and never sent. Opt-in, guild membership and partition are re-checked at send
  time and at receive time.
- **Each chat reply channel is gated on evidence that it stays within the final partition**
  (ruleset and faction, since (b) above failed). Controlled tests in the probe: whisper our character
  from a character on another ruleset, and from the other faction; try to bring a character of
  another server field / faction into the guild (or chat in its guild channel), not just a roster
  sample.
  - Guild replies ship only if a guild is proven confined to one market; otherwise they stay off.
  - Whispers are answered for anyone only if every cross-partition whisper test fails to deliver.
    Otherwise only for guild members (if the guild gate passed) and own alts whose LibAccountSync
    peer **currently** reports the same partition (the sync HELLO carries it).
  - **Settled (2026-12-07, `docs/FOREVER-PROBE.md`, "Whisper and guild"), on changed evidence:**
    the controlled tests above were written before the owner's answer. **The owner's decision
    (2026-12-07):** a boundary the game's own rules close, which a player knows, takes the owner's
    word instead of a probe. Whispers and guilds can't cross a ruleset or a faction in Forever (the
    owner: "you can't whisper cross-faction", "guilds can't be cross-ruleset or cross-factions"; a
    cross-faction guild invite was refused in run #670). What the rules leave open is measured: they
    do cross the hidden PvE servers (runs #669, #670), which share one market (run #666). Both
    gates pass: whispers are answered for anyone, and guild replies and the guild share ship
    (opt-in). An ordinary chat sender's partition can't be read, and doesn't need to be: the game
    delivers only within one. If a build ever lets a whisper or a guild cross a ruleset or a
    faction, these gates reopen (an upstream issue on a new build that changes chat or guilds).

### Data model (`GlassHouseDB`, account-wide) (F4, F5)
- `prices[partition][key] = unitCopper * 65536 + slot` (one number per key, no per-key table).
  37 bits of copper (≤ 137 438 953 471 c), 16-bit `slot` 1..65535 (0 reserved). Out-of-range price
  → the row is skipped and counted. Bounds tested at 2^53−1.
- `batches[partition][slot] = { t = scanServerTime, by = scannerFullName, src = "me"|"alt"|"guild",
  gen = localGeneration, n = refcount }`. One record per scan/import batch: "seen 3 h ago" and
  provenance cost nothing per key. A slot is freed only at refcount 0 and is never a wire cursor.
- `gen[partition]`: local change generation, +1 per committed scan or accepted import batch.
- Key = `itemID + 2^20 * bonusID` (0 for base); itemID < 2^20 checked at ingestion. Measured
  (`docs/FOREVER-PROBE.md`, run #939): every weapon or armor link that could be read carried
  exactly one bonus ID or none, 12688-13178, so the bonus ID is the suffix code and no code table is
  kept. A link with two or more
  (never seen) counts toward the base key only. A suffix listing updates **both** its exact key and
  the base key (all-variants minimum). An exact link with no exact price shows the base price
  labelled "any variant".
- Quantity, auctions and a market value per base key arrive with #14 (`stats`, below). No
  smoothing or per-day history in v1. SavedVariables = the numeric tables as they are; a blob form
  only if milestone-1 load times say so.
- Merge rule (local scan, sync, guild): newer `t` wins; equal `t` → the lower scanner name wins, so
  both accounts converge regardless of arrival order. Identical replays change nothing.

### Scan (F6)
- Button + progress on `AuctionHouseFrame`; own replicate cooldown (15 min, separate from the scan
  state); scan token invalidated on `AUCTION_HOUSE_CLOSED` or timeout.
- Read under a **time budget** (start 2 ms/frame, check `debugprofilestop()` every 32 rows, plus a
  row ceiling); locals only; skip count 0 / buyout 0; unit = `ceil(buyout / count)`.
- Suffix detection: `C_Item.GetItemInfoInstant(itemID)` class cached per itemID; the link is read
  only for weapon/armor rows (measured: no readable link of another class carried a bonus ID).
- Measured (run #939): the first `REPLICATE_ITEM_LIST_UPDATE`, ~23 s after the call, carries every
  row (341 057); ~165 000 more follow over ~2 minutes with the count unchanged. Read at the first and
  unregister. The read takes ~40 s at 2 ms a frame (66 rows/ms).
- Staging: one numeric min per key (no per-listing tables, closures or link cache). Measured: a
  row without all its info (29 %) usually has a positive count and buyout at reading (98 818 of
  98 830), and of 2 000 such rows sampled none had changed at a recount after the events (whether
  they had completed by then wasn't recorded). So a row counts toward its base key at once **only
  when its count and buyout are both positive**; 44 % of gear rows have no link at reading, so their suffix is unknown and only the
  base key gets them. A bounded re-read of those rows' links after the events stop is M2's to
  measure; unresolved rows are reported.
- **Acquisition is cancellable, commit is not** (F6). Abort during acquisition (AH closed, timeout)
  = discard staging; nothing in `prices` changed.
- Commit: (1) write the batch record first, with `gen = gen + 1` but **without** bumping the
  partition's `gen` counter; (2) merge staging into `prices` under the same time budget (closing the
  AH doesn't stop it); readers may see a mix of old and new prices, each one valid since its batch
  record exists; a sync pull fixes `uptoGen` = the current `gen`, so the pending rows are excluded
  naturally; (3) bump `gen`, then publish (tooltip refresh, guild notice). A `PLAYER_LOGOUT` (reload
  or quit) during a commit finishes the remaining merge synchronously before the SavedVariables
  write, so a half-commit is never saved.
- **One writer per partition.** Every mutation (scan commit, sync page, guild import) runs through
  the partition's writer. While a scan commit holds it, an incoming sync page is kept (≤ 6 KB, not
  acknowledged yet, so the peer waits) and guild imports are queued; both apply after the scan
  publishes, and only then get their generation. A generation number is therefore never shared
  between two batches.

### Account sync (opt-in) (F2)
- LibAccountSync messages mode, directed `SendTo`, one page outstanding per peer.
- Cursor = `(gen, key)`: a REQ names `sinceGen`, the sender fixes `uptoGen` for the whole pull and
  builds the ordered key list **once per pull** (keys whose batch `gen` is in range, sorted), then
  pages through it; released at the end. A key whose batch moved past `uptoGen` while the pull runs
  is skipped (next pull). Page = groups, each a batch header `B|t|by|src` followed by its own
  base-36 rows `key:price;` (~9.7 B/entry, Codex's sizing on day 2526), so every row's batch is
  unambiguous.
- Receiver validates peer, partition, request id and expected cursor before applying the page, then
  persists the cursor **`(gen, key)` per peer and partition**; an interruption resumes from exactly
  that point. `lastGen[peer][partition]` is advanced only when a pull completes.
- Page size 2-6 KB, settled by measured worst send/receive frame time. Full first sync of 33 k
  entries ≈ 7 min+ at 800 B/s; later syncs carry one scan's changes.

### Guild share (opt-in send, opt-in receive) (F7)
A full pull is ~1 470 messages ≈ 25 min of the scanner's whole addon-message budget per requester,
so it is out. Instead:
- After a completed scan the scanner sends one GUILD notice `GH1|SCAN|<partition>|<t>|<count>`.
- Members remember the newest scan per guild scanner. When they need a price (tooltip hover, own
  price check, a guild price-check request) and their own is older than a known guild scan, they
  WHISPER-addon that scanner for up to 8 keys (one message); the reply carries price + the original
  scan identity. Paced, result 3 retried with a bound, unanswered requests expire.
- Accepted only from current guild members, same partition, newer than ours; stored with
  `src = "guild"` and the tooltip shows "(guild, Name, 3 h ago)".

### Price-check replies (opt-in, per channel)
- Parse `?[item]`, `price [item]`, optional quantity; exactly one item link; `issecretvalue`
  guards; duplicate cache 15 s keyed `sender..text`; ignore own echo; off in combat, under
  `InChatMessagingLockdown()` or an active chat restriction, re-checked when the reply fires.
- Whisper: answered by the recipient (no election), scope rule above.
- Guild (F3, agreed with Codex): no coordinator. Each eligible client (opted in, has a price in the
  partition, not restricted) waits `0.2 s + 0.4 s * min(ageHours, 24)/24 + (hash(fullName) mod 200) ms`,
  sends one GUILD addon `CLAIM {reqKey = hash(sender, text), t, name}` (a send result 3 = yield this
  request), waits 0.6 s, and posts unless it saw a better claim (newer `t`, then lower name) or a
  Glass House reply for the same item in that window. Best effort: a duplicate needs a dropped or
  late claim, which is acceptable for "one answer in the normal case".
- Reply: `Glass House: [Item] 12g 34s (x20: 246g 80s) · seen 3 h ago`.

### API for other addons (owner, 2026-12-07)
Other addons read the prices, not only the tooltip: the owner's crafting cost is the first use
(Skilled, Shatter's `AuctionData` after v1). The contract is `docs/API.md`, versioned
(`GlassHouse.API.version = 1`; a breaking change is a v2 beside it):
- `GetPrice(itemID | link | item string) → copper, seenAt, exact, source`: the unit price from the
  newest scan that listed the item, its batch's server time, `exact = false` when a variant's link
  fell back to the all-variants (base) price, and the batch's `src`. Read from the character's
  partition only. It never raises an error: bad input → `nil`.
- `GetLastScan() → seenAt, source`: the newest batch in the partition.
- `RegisterCallback(owner, fn)` / `UnregisterCallback(owner)`: `fn("PRICES_UPDATED")` after a
  writer publishes (a scan commit; M3's sync page, M5's guild import). Each call is protected, so
  an error goes to the error handler without stopping the commit or other callbacks. Not called
  from a commit finished at `PLAYER_LOGOUT`.
- A lookup is one table read and an unpack. No per-call table, so a crafting addon can price a
  whole recipe list in a frame.

### Options
`/gh` slash commands, and the options panel below (#14). Every shared feature's switch is off by
default.

### The Glass House tab, the tooltip designer and market stats (#14, owner 2026-12-07)
**Codex consensus** (gpt-6.2-astra, high, 3 rounds, CONSENSUS: YES, 2026-12-08). What changed
because of it:
- LibForeverRecipes is not embedded: it would take ~0.9 MB of the headroom (F1);
- each auction counts at most 65 535 units, and Q and A are capped while staging (F2, F8);
- a fixed 8-slot sample with one tie rule, and a partial last auction (F3);
- the value is finalized in the budgeted merge, and a warm-scan peak is measured (F4);
- **replaced after the first live scan (2026-12-09, PR #23):** the fixed 8-slot sample became a
  second read of the rows (below, "The second read"). Codex consulted again (gpt-6.2-astra, high).
  The value is now averaged as an offset from the lowest price (its F1). Both reads are one
  "reading" phase (F4), with no sort at the merge. The scan reports how many ranked auctions it
  holds (F3);
- stats decode against the base price, and are owned by the winning merge branch (F5);
- craft cost is compared per item made, and a partial cost shows no profit (F6);
- the tab's placement and an in-game taint check (F7).

**Measured at rest (2026-12-08):** 1.8 MB in game (`GetAddOnMemoryUsage`, garbage included) for
23 317 prices from one scan, against the ≤ ~3 MB target. That leaves ~1.2 MB for everything below.

**The tab.** LibAHTab-1-0 (MIT, Auctionator/LibAHTab, revision 5; Auctionator and TSM embed it,
and it handles Forever's `WOW_PROJECT_CAMELOT`) is in the repo, in `Libs/LibAHTab` at commit
2ddbec5, with LibStub in `Libs/LibStub`. It isn't a `.pkgmeta` external: its repo has no tags,
and a `commit:` pin builds no file on CurseForge. Glass House calls
`CreateTab("GlassHouse", frame, "Glass House")` at the first `AUCTION_HOUSE_SHOW`. LibStub shares
a copy another addon already loaded. The tab (laid out after the owner's UX review, 2026-12-09)
holds:
- "Auction prices": the "Scan auction house" button, with its status beside it in one stable
  place (ready in green, the countdown greyed, progress, the outcome or a refusal), the bar and
  Cancel (the same control as the small one, built by `Scan.NewControl`);
- one line with the last scan, once: "Last scanned 3 h ago, at 01:01 · Horde, PvE" (the clock
  time only within a day), "No scan yet", or "Saving the scan now"; then the one instruction,
  "Keep the auction house open until the scan finishes.";
- below a rule, on the left, the figures, counts with the client's thousands separator
  (`FormatLargeNumber`): the prices saved for this market (items and variants, contributing
  scans, each explained on hover), then this account's own last scan in that market (auctions read, items, prices
  updated, duration, gear rows without a link), shown only when that scan is the newest batch;
- on the right, "Item tooltip", then an example item tooltip drawn by `Tooltip.Preview` with the
  saved settings (without Shift), fitted to the column's width and the space down to the bottom
  edge less the button, then "Configure tooltips" just under it at its left edge, which opens the
  options page. The button is anchored to the tab at an offset from the example's drawn height,
  never to the example itself: the first build chained it to the example, and when the example
  didn't show in game the button went with it (#28). The column rule ends at the lower of the two
  columns' content, not at the bottom edge (the UX re-review). Opening Settings closes the
  auction house through the UI panel manager (seen in game, GlassHouseProbe `preview` run #1052:
  the tab hidden by `HideUIPanel` when Settings opened), as it closes any open window: expected
  (owner, 2026-12-09). A change there redraws the tab's example;
- later, sync and guild status (M3, M5).

The tab's button is the only scan button, with `/gh scan`. A small one by the gold, hidden while
the tab showed, was removed in #36: other addons' views use that strip (Auctionator's Selling
mini-tabs), and the control, raised above the window's frames, covered them.

**The options panel.** One page under Options → AddOns → Glass House (the owner's choice,
2026-12-09, over the LibGlass window this plan first had): Blizzard's own widgets, no LibGlass to
embed, one UI to keep. It opens from the tab and from `/gh options`. The settings column is a scroll
frame whose bar shows only when the page doesn't fit (the owner: "we always have overflow
issues"); its range is measured again once the page is laid out, since the first show measured
it before the frames had their size. A dark backing (85 % black) sits behind our page only: at
55 % the world's names still showed through the hints. Its tooltip page
follows AltStable's "Item tooltips"
page (`SheetUI.lua` #304/#403): switches on the left, and on the right a **preview drawn by the
same function as the real tooltip**, `Tooltip.Render(tooltip, values, lines, shift)`, through
`Tooltip.Preview`, which scales the preview down to fit its column's width and height. It calls
`SetOwner(owner, "ANCHOR_NONE")` before anchoring the preview: that call drops points set before
it, and a preview anchored first never showed in game (WowTestKit #145; the repo's stub models
it). The tab makes its example tooltip at its first show, not with the tab at
`AUCTION_HOUSE_SHOW`: a GameTooltip made during that first event (under the tab or `UIParent`
alike) reports itself shown, visible and laid out but is not drawn until the auction house is
reopened, while one made at the tab's first show is (GlassHouseProbe `preview`, run #1058). The preview
passes fixed example values (`Tooltip.Example`, consistent: the stack is 20 x the lowest, the
profit the lowest after the 5 % cut minus the craft cost, the vendor price beats the lowest after
the cut), so every line shows even with no prices saved. Two radio buttons, Normal and Shift
held, show the preview either way without changing the stack setting; the note under the preview
reads "Preview: Shift held. Prices are illustrative." The market value's hint says "Estimated from
the lowest listed buyout prices." (they are listings, not sales); its hover gives the calculation.

The switches: "Show auction prices on item tooltips" (the master switch), then indented under it
"Pricing" (lowest buyout, market value, available quantity, the stack price dropdown) and "Extra
information" (crafting cost and profit; highlight when vendoring pays more). Each has a one-line
hint and its details on hover. With the master switch off the rest are greyed, never cleared.
The settings are `GH.db.settings.lines`:

| Line | Default | Tooltip row |
|---|---|---|
| Lowest buyout | on | `Lowest buyout · each      12g 34s` |
| Stack price | with Shift (off / Shift / always) | `Stack of 20      246g 80s` |
| Market value | off | `Market value      13g 10s` |
| Available quantity | off | `Available      212 items · 14 auctions` |
| Crafting cost and profit | off | `Craft cost · each      8g 2s`, then `Profit after AH cut      3g 70s 30c` (green; a loss in red) |
| Vendoring pays more | off | `Vendor price      12g 50s`, `Vendoring pays more`, then `AH after cut      11g 72s 30c` |

Labels left, values right-aligned, no width cap and no wrapped sentence. The three groups
(prices and availability, crafting, vendor) are kept apart by half a blank line (Blizzard's, in a font half the size), and the
footer too once two groups show, so one price and its age stay two lines. A variant's link without
its own price says "· any variant" on its price, and the market rows always do for a variant's
link (they are the item's). The figures' age is a muted footer: "Seen 3 h ago", or "Seen just
now, market 2 h ago" when the price and the market figures come from different scans. The off
defaults are the owner's ("we'll readjust after usage").

**Market stats: computed during the read, base item keys only.**
- **Quantity Q and auctions A:** streamed per base key into one staging number,
  `Q * 2^20 + A`. Both are capped while staging, not only when saved: Q at 2^23 − 1 and A at
  2^20 − 1, each before it's packed, so neither field can corrupt the other (Codex F8: an
  uncapped Q ≥ 2^33 loses A's low bit). With the second read, the cap can change the market
  value of an item listed over 8 388 607 units: T is then 1 258 292 units instead of 15 % of the
  real quantity. That's the stated definition (Codex on the second read, F2).
- **A row is checked before it's sampled.** A unit price over the 37-bit limit is skipped there,
  with the existing check, instead of at commit.
- **Why a second read (live scan, 2026-12-09):** the first design kept each item's 8 cheapest
  auctions. An item with more than ~53 auctions has a T larger than 8 auctions can hold: 1 690 of
  7 214 items, every common trade good among them. Linen: 415 auctions, T = 1 595 units, the 8
  cheapest stacks ~160. Their value was the cheapest 1-2 %, and 5 409 items decoded to market =
  lowest.
- **The second read.** The first read gives each item's Q, so T = `ceil(3 * Q / 20)` (at least 1)
  is known before anything is dropped. The second read takes every row again, `GetReplicateItemInfo`
  only (no links; variants get no stats), with the first read's filter. The probe found a row's
  count, buyout and item unchanged when read again.
  - Per item, a max-heap of packed numbers `unit * 2^16 + min(count, 65535)` and the sum of their
    clipped units. Once the heap covers T, an auction at or above its dearest is skipped. A cheaper
    one goes in, then the dearest go while the rest still cover T. T is fixed, so a dropped auction
    is never needed again. It keeps exactly the cheapest auctions covering T (checked against a full
    sort on random streams with ties and oversized stacks). Covering less than T (the rows changed
    between the reads), it keeps them all.
  - An item the first read didn't count is skipped.
- **Market value:** the average unit price of the cheapest T units. Every kept auction counts in
  full except the dearest, which gives only what's still needed (`its count − (sum − T)`). It's
  summed as an offset from the lowest price, so equal prices add exactly nothing: 56 auctions of
  8 192 at 2^37 − 3 lost a unit in the last place when summed whole, and their stats were dropped
  (Codex F1).
  - **The stated definition:** "the cheapest 15 % of the quantity (at most 8 388 607), each auction
    counting at most 65 535 units". Q = 1, or a single auction, gives its unit price.
  - A lone cheap auction of 1 among 200 units still sets the lowest price, while the market value
    stays near the rest.
- **When it's computed:** each base key's value is finalized in the budgeted merge, when that key
  is merged, from its heap in one walk (no sort). The heap goes then.
- **Both reads are the "reading" phase.** The second starts on the next frame, from row 0, under the
  same budget. Cancel or a closed auction house stops either, and nothing changed. The save begins
  only after the second read's last row. A logout during the save finishes it from the heaps.
  The progress bar gives each read half of 30-90 %, and the status says "Reading 1/2" or "2/2".
- **Transient memory:** about 0.15 × A + 1 ranked auctions per item, ~57 k numbers in ~7 k tables
  for this auction house, plus the Q/A staging. One item can hold more: 3 000 cheap singles under
  one big dearer stack keep all 3 001 (Codex F3). At the end of a repeat scan's second read,
  everything is live together: saved prices, saved stats, staged minima, Q/A and the heaps. The
  scan reports that memory (without a collection: garbage included), the second read's time, the
  most ranked auctions held at once and the largest heap. A collected figure needs a probe step.
  The live scan before the change: 12.4 MB at the end of its read, garbage included, 3.7 ms
  longest frame.
- **Saved:** `stats[partition][key]` holds one number per base key:
  `ratio * 2^43 + Q * 2^20 + A` (10 + 23 + 20 bits; the maximum is exactly 2^53 − 1, which the
  probe saved and reloaded exactly).
  - `ratio = round(log(market / lowest) / log(1.005))`; never negative, since the market value
    can't be below the lowest.
  - Codes 0..1022 decode as `round(lowest * 1.005^ratio)` copper: within ±0.25 % before rounding, up
    to ~163x the lowest. That's enough for one cheap auction under an ordinary market: 1 unit at 1g
    under 199 at 10g averages 9g 70s and decodes to 9g 72s 13c (Codex on #19; an 8-bit ratio capped it at 3.57x).
  - **Code 1023 means saturated:** over ~163x the lowest. There is then no market value: the API
    returns nil for it, and the tooltip reads "Market value: over 163x the lowest". #15's buy
    guard has no market value to compare and doesn't warn.
  - "Lowest" is always the **base key's own** price, never a variant's, even for a link with an
    exact variant price.
  - Estimated at ~0.4 MB on top of the 1.8 MB.
- **They belong to the price's batch.** `Commit:Merge(key, copper, stats)` writes or clears
  `stats[key]` only in the branch where its price wins. A merge that keeps the older price keeps
  the older stats. One that writes a price without stats (an import that carries none) clears them.
  - Both `Step` and logout's synchronous `Finish` pass the staged stats to that branch.
  - Refcounts keep counting prices alone.
  - M3 and M5 carry the stats number with each base row.
- The tooltip and API read `stats` only for the base key. A variant's link shows its item's
  figures, labelled "any variant" as the price is.

**Craft cost and profit: optional, not embedded.** LibForeverRecipes' data costs about 0.9 MB
(Codex, 32-bit Lua 5.1: 936 KiB loaded, 1 093 KiB once `Makers()` built its index). That's most of
the headroom. So Glass House doesn't embed it: it reads `LibStub("LibForeverRecipes-1.0", true)`
when it draws the line. Today ParsePartout loads it on the owner's client. The owner can instead
choose to embed it and accept ~4 MB.
- **Only a copy with yields counts:** `Revision() >= 5`. r5 added `yield` (LibForeverRecipes#9,
  GlassHouse#20). ParsePartout pins r4 until ParsePartout#121 ships. Without such a copy,
  the designer's switch is greyed out: "needs LibForeverRecipes with yields (another addon loads
  it)". That covers both a missing library and an older one (Codex on #19).
- **Per item made, then the cheapest:** each maker's reagent cost (count × lowest price) is divided
  by its own yield, and then the cheapest maker per item wins. Enchants (no `makes`) are skipped.
- **The yield is r5's `yield`:** how many one craft makes, checked in game against
  `C_TradeSkillUI.GetRecipeSchematic` for all 2 000 recipes on 71309. Every recipe that makes an
  item has a count. The 7 whose count varies (all Engineering, e.g. Coarse Dynamite 3931: 1 to 3)
  have `yield = nil` and a `yieldrange` instead. Those 7 show no line: the client gives only the
  bounds, not how the count falls between them.
- **Unpriced reagents** (thread, vials and flux are rarely on the AH): such a maker's cost reads
  "at least 8g 02s (1 reagent unpriced)". If a partial cost could beat the best fully priced maker,
  the line shows that lower bound and **no profit**.
- **Profit** = AH lowest × 0.95 − the cheapest cost per item, only from a fully priced maker.

**AH vs vendor.** The vendor price is `C_Item.GetItemInfo`'s `sellPrice` (index 11; nil until
cached, then the line waits; 0 means it can't be sold, no line). It's set against
`lowest × 0.95`. The line shows **only when the vendor pays more**: the client already shows its
own "Sell Price" line (`GameTooltip_OnTooltipAddMoney`, wow-ui-source), so the line would otherwise
repeat it. #15's posting guard reads the
same comparison.

**Which auction house (Codex on #19; settled 2026-12-08).** The goblin houses are a separate market.
- **Sources:**
  - conquestcapped.com's Forever auction house guide (the owner's link): "Gadgetzan, Booty Bay,
    and Everlook run a separate house that both factions can use", the Blackwater Auction House;
    "A Horde character sees only Horde listings" at a capital.
  - umbralmarket.com and wowfah.com, both built on Blizzard's published auction data, also show
    separate Blackwater listings.
  - The owner accepted it, after first finding the goblin houses looked as full as a capital's.
- **The cut:** 15 % at Blackwater against 5 % at a faction house, and a deposit five times
  higher (the guide, from the client's tables).
- **The auctioneers:** Wowhead Forever lists them in Booty Bay (9858, 15681, 15677, 258878),
  Gadgetzan (8661) and Everlook (9857). The guide adds Valanaar on Zephras Isle, friendly to both
  factions, and the owner has seen one in the new goblin town in Riverglades. No API names the
  open house: neither the 71309 dump nor `Blizzard_AuctionHouseUI` does.

**v1 scans the faction houses only:**
- **Detecting the house:** at `AUCTION_HOUSE_SHOW`, the auctioneer's NPC ID is read from
  `UnitGUID("npc")`. To verify in game that "npc" is set then.
- **Only positively identified faction auctioneers count.** The list holds the auctioneers of the
  six faction capitals: Wowhead's, and those the addon is seen opening in game, the owner's
  Undercity and Orgrimmar ones included. Anything else is refused: a Blackwater ID, an
  unclassified one (Forever's Zelena Favorbreeze 257037, Valanaar, the Riverglades one), or no
  NPC at all. Codex on #19: a blocklist would trust the unclassified ones.
- **The refusal:** "Glass House scans at a faction auction house only, for now (auctioneer
  257037)". The ID in the message makes a missing faction auctioneer quick to add. The same check
  fixes M2's merged scan.
- **So every saved price is a faction price.** The owner's two pre-release scans were taken at
  Undercity and Orgrimmar, and later scans pass the check. Batches therefore need no house record,
  `GetPrice` no `verified` return, and the comparisons no filter. Those were proposed while the
  pre-release scans' origin was unknown.
- **The cut is the faction houses' 5 %.** The profit and AH-vs-vendor lines describe the faction
  market, wherever the player stands. #15's posting guard must detect the house too, and use 15 %
  at Blackwater or stay off there.
- **Blackwater as its own market** (`ruleset:Blackwater`, both factions, 15 %) is after v1:
  #21.
- **The Black Market Auction House** (the owner, 2026-12-08) is a separate system:
  - its own window (`Blizzard_BlackMarketUI`), events (`BLACK_MARKET_OPEN`/`CLOSE`) and API
    (`C_BlackMarket.GetNumItems`, `GetItemInfoByIndex`, `ItemPlaceBid`), all in the 71309 dump;
  - `AUCTION_HOUSE_SHOW` doesn't fire there, so the scan button never shows and `ReplicateItems`
    isn't involved;
  - its few bid-only items aren't market prices. Reading its list is a separate idea, not in v1.

**The tab's placement:** it's created once, after `AuctionHouseFrame` and its tabs exist. Its
content frame is parented to the AH frame.

**API v1 additions** (`docs/API.md`, nothing existing changes). #14 asks for every new value:
- `GetMarket(item) → marketCopper, quantity, auctions, seenAt` for the base key; nil without stats.
  `marketCopper` is whole copper, and nil when saturated (over ~163x the lowest), while quantity
  and auctions still return.
- `GetCraftCost(item) → copperPerItem, complete, spellID`: the cheapest maker per item made, as the
  tooltip computes it.
  - `complete = false` means a lower bound, with a reagent unpriced.
  - nil when no LibForeverRecipes copy with yields is loaded, no maker has a known fixed yield, or
    no reagent has a price.
- **Profit and AH vs vendor aren't new values.** They're arithmetic on `GetPrice`,
  `GetCraftCost`, the client's own `sellPrice` and the faction houses' 5 % cut. `docs/API.md`
  gives the formulas, with the tooltip's rule: profit only from a complete `GetCraftCost`. No
  function duplicates them.

**Verification:**
- **In game:**
  - at rest, after a scan with stats, ≤ ~3 MB;
  - a warm (repeat) scan's peak at the end of the read, against twice that run's idle memory;
  - its worst frame time, against budget + 5 ms (the probe saw 7.5 ms max before stats);
  - market value against the lowest price on a few items checked by hand;
  - taint: open the Glass House tab, go back to Buy and Sell, close the AH, then use the bags in
    combat;
  - `UnitGUID("npc")` names the auctioneer at `AUCTION_HOUSE_SHOW` (the house detection);
  - Bugsy clean.
- **Tests:**
  - a scan refused at a Blackwater auctioneer, at an unclassified one (257037) and with no NPC,
    and allowed at a listed faction one;
  - the heap against a full sort on random streams (ties, counts over 65 535, Q below the units),
    the same stacks arriving cheapest or dearest first, a big cheap stack evicting 300 singles in
    one row, and the target `ceil(3Q/20)` with a partial dearest auction;
  - 56 equal auctions at 2^37 − 3 averaging to exactly the lowest (Codex F1);
  - closing the auction house during the second read (nothing changed) and a logout after the
    first save slice (every item's stats written);
  - Q = 1, a single auction, fewer than T units kept, a count over 65 535, A
    saturating without carrying into Q, and Q at its cap with an odd A kept exact;
  - the ratio's bounds (1.0x, 163x, code 1023 saturated, rounding) and the 53-bit maximum;
  - 1 unit at 1g under 199 at 10g: the sample averages exactly 97 000 copper before packing, and
    decodes to 97 213 (ratio 456, within the ±0.25 %), not a capped figure;
  - `GetCraftCost` nil below r5 and for a varying maker (3931), and the switch greyed out for r4;
  - with r5 loaded: `Recipe(3920).yield == 200` costed per shot, and `Recipe(25124).yield == 1`;
  - stats cleared by a price-only merge, and kept when the older price wins;
  - a logout after one slice, with a base key's stats written by `Finish`;
  - craft costs compared per item made, a variable yield hidden, and a partial cost that beats
    the complete one showing no profit;
  - the preview and the real tooltip drawing identical lines from the same values;
  - each line's switch.

### Guards: no posting under the vendor price, no overpaying (#15, owner 2026-12-07)

Two settings, **on by default**. The owner asked for "blocked (or asked to confirm)". Glass House
can't stop Blizzard's own frames without tainting them (below), so posting gets a confirmation of
ours, and buying, which Blizzard already confirms, gets a warning on that confirmation. Read from
`wow-ui-source` (branch `forever`, `Blizzard_AuctionHouseUI/Shared`, build 71346) unless marked
measured. Codex consult (gpt-6.2-astra, high): the trail is at the end of this section.

**How Blizzard's frames post and buy:**
- **Posting:** the sell frames' `PostButton` (`Blizzard_AuctionHouseSellFrame.xml:259`) calls
  `PostItem()` → `StartPost(GetPostDetails())` → `C_AuctionHouse.PostCommodity` / `PostItem`
  (`CommoditiesSellFrame.lua:117-127`, `ItemSellFrame.lua:489-499`). No confirmation unless the
  server sends `AUCTION_HOUSE_POST_WARNING` (unmeasured on Forever: AltStable #505). Enter in the
  quantity box clears focus (`SharedTemplates.xml:93`) and in the money boxes moves focus
  (`Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua:287-330`): **the button is the only way to
  post**. Multisell starts from the same button.
- **The post values** come from read-only getters: `GetUnitPrice()` (commodities); `GetPrice()` →
  bid, buyout **per item** (items: the frame's total is `quantity * (buyout or bid)`,
  `ItemSellFrame.lua:438`); `GetQuantity()`; `GetItem()` → an `ItemLocation` (`C_Item.GetItemID`
  / `GetItemLink`). None writes (`CommoditiesSellFrame.lua:73`, `ItemSellFrame.lua:443`,
  `SellFrame.lua:411, 439`).
- **Buying a commodity:** Buy → `AuctionHouseFrame:StartCommoditiesPurchase(itemID, quantity,
  unitPrice, totalPrice)` → `BuyDialog:SetItemID(...)`, `Show()` and the server's quote.
  `COMMODITY_PRICE_UPDATED(unitPrice, totalPrice)` gives the quote; Blizzard copies it into the
  dialog only when the price rose (`BuyDialog.lua:139-165`). **Buy Now** confirms (`:265`).
- **Buying an item:** Buyout → `AuctionHouseFrame:StartItemBuyout(auctionID, buyout)` → the
  `BUYOUT_AUCTION` popup (possibly after a uniqueness popup: `Frame.lua:859-875`), whose Accept
  calls `PlaceBid`. A bid at or above the buyout takes the same path (`Util.lua:121-123`); a lower
  bid goes to `BID_AUCTION` and isn't covered. The Bids tab reaches `StartItemBuyout` too.
- **Gamepad:** a popup's face button calls `GetButton1():Click()` directly
  (`Blizzard_StaticPopup/StaticPopupGamepad.lua:125`), past anything drawn over the button.

**Taint: never replace or call into Blizzard's flow.** A pre-hook (replacing `PostItem` or a
button's `OnClick`) runs Blizzard's code insecure, and its writes then taint the frames (LibAHTab's
README: the bags, even in combat later). `Click()` or `ConfirmPost()` from our code does the same.
Registering a callback in Blizzard's `PopupEventManager` writes into its registry, so it's avoided
too. So:
- **Detection:** post-hooks (`hooksecurefunc`) on the two sell frames' `UpdatePostButtonState`
  (every change of item, quantity or price reaches it through `UpdatePostState`, `SellFrame.lua:298, 338-341`) and the
  commodity sell frame's `SetItem` (its stack count is set after its Post state updates,
  `CommoditiesSellFrame.lua:173`: the hook runs after the whole method), on `AuctionHouseFrame`'s
  `StartItemBuyout` and on `BuyDialog`'s `SetItemID`; our own event frame for
  `COMMODITY_PRICE_UPDATED`; and a poll of our own (10 times a second, only while a sell frame, the
  BuyDialog or a pending buyout is shown) as a backstop and for hiding. The hooks run before the
  next input, so no click lands between a change and its check (Codex round 2, F4). All of them
  call only the read-only getters, `StaticPopup_FindVisible` and `C_` functions; Codex found no
  taint-producing write in these.
- **Our frames are ours:** parented to UIParent, never to a Blizzard frame, writing no field of
  one.

**The posting guard (below vendor) is a confirmation:**
- For the item posted, `vendor = sellPrice` (11th return of `C_Item.GetItemInfo`); skipped when 0.
- The lowest the auction can sell for, per item: commodities `GetUnitPrice()`; items **the bid if
  there is one, else the buyout** (`GetPrice()`, already per item; a 5s bid under a 1g buyout can
  sell for 5s).
- **Warn when `vendor > floor(unit * (1 - cut))`**, the tooltip's vendor rule (#25). The cut is
  **5 % at a faction house** (`Scan.AtFactionHouse()`), **15 % elsewhere** (Blackwater: a guide's
  figure from the client's tables, to confirm with one posting at Booty Bay). An unknown auctioneer
  counts as elsewhere: the higher cut warns more. The deposit isn't counted.
- **The cover:** a Glass House button over the Post button, with the Post button's strata and its
  level + 1, so it stays under Blizzard's own covers (the AH `DialogOverlay` at level 1000,
  multisell's `DisabledOverlay` at 1500). It reads "Below vendor" in red, and a line under it gives
  the figures without hovering ("A vendor pays 1g 20s; this sells for 95s after the cut"). A click
  hides it: **acknowledged** for these values (item, quantity, unit). The player then clicks Post,
  on Blizzard's own secure path. The hooks re-check while acknowledged: any change of item,
  quantity or price shows it again before the next click. Hiding the sell frame or posting clears
  the acknowledgement.
- **The second click is for the pointer only** (mouse, and the gamepad's cursor mode). Gamepad
  Smart Navigation focuses Blizzard's own buttons in a panel and sends them `MouseDown`/`MouseUp`
  directly (`Blizzard_GamepadSmartNavigation/SmartNavigation.lua:1639`), past the cover (Codex
  round 2, F7). There the guard is the warning line, which stays visible under the Post button
  while the values are below vendor, acknowledged or not.

**The buying guard (over the market value) is a warning on Blizzard's confirmation:** a
mouse-transparent Glass House frame beside Blizzard's Buy Now (the BuyDialog) or Accept (the
`BUYOUT_AUCTION` popup), with the target's strata and a level above it, in red: "Over 2x the
market: 3g 10s each, market 1g 20s (3 h ago)". Blizzard's own click confirms, mouse or gamepad.
There's no acknowledgement state.
- `market = GetMarket(base key)`; **warn when the unit price paid is over `ratio * market`**
  (`ratio` a setting, default 2).
- Commodities: the quote's average, `totalPrice / quantity`: the dialog's preview from the
  `SetItemID` hook, then each `COMMODITY_PRICE_UPDATED` while the dialog shows, falling as well as
  rising. Cleared when the dialog hides.
- Items: the hook keeps `(auctionID, buyout)`; the poll finds the visible `BUYOUT_AUCTION` popup
  whose `data.auctionID` matches. `C_AuctionHouse.GetAuctionInfoByID(auctionID)` gives the
  `itemKey` and the `itemLink`. A variant is told from the link, by the scan's own parser
  (`Store.KeysFor`; `itemKey.itemSuffix` isn't measured on Forever, whose suffixes are bonus IDs,
  `docs/FOREVER-PROBE.md`); armor and weapons without a link get no warning (Codex round 2, F6).
  The quantity comes from the item buy frame's selected
  row when its auction ID matches; otherwise there is no warning (the Bids tab, a stackable
  non-commodity without its row).
- **No warning when:** no market value (no stats, or saturated over ~163x the lowest); the item is
  a suffix variant (the base market mixes them); the auction is unknown to
  `GetAuctionInfoByID`; the player stands at a house that isn't a faction one (another market).
- Bids under the buyout aren't covered. The setting says so: "Warn on expensive buyouts and
  commodity purchases".

**Auctionator's own buy dialogs too** (owner, 2026-12-09, after the consult below). Auctionator
(the owner's client: 359, `References\Addons\AuctionEconomy\Auctionator`) buys from its Shopping tab
through dialogs of its own, which call `C_AuctionHouse.ConfirmCommoditiesPurchase` / `PlaceBid`
directly: the buying guard above never sees them. Its Selling tab posts directly too
(`C_AuctionHouse.PostItem` / `PostCommodity`, `SaleItem.lua:724-731`), but already asks to confirm
below the vendor price, on by default (`SaleItem.lua:642-649`, `SELLING_CONFIRM_LOW_PRICE`), so the
posting guard adds nothing there. Auctionator hooks none of Blizzard's Post or buy paths (its
`Selling/Hooks.lua` only post-hooks bag clicks and clears Blizzard's sell frames with
`SetItem(nil)`), so the two never stack on one dialog. What's added, only when Auctionator is loaded:
- **Where:** `AuctionatorBuyCommodityFrame` and `AuctionatorBuyItemFrame`, globals created in
  Auctionator's AH frame's `OnShow` (`Source_ModernAH/Core/Mixin.lua:60-80, 129-130`). That
  `OnShow` waits, retrying on `OnUpdate`, while `AuctionHouseFrame:GetScale() < 0.5` (`:119-121`,
  for another addon that shrinks the window), so they're looked up at every poll tick while the AH
  is open and Auctionator is loaded, until both are hooked (Codex round 1, F2). Each hook installed
  once, on the frame instance.
- **Commodities:** `hooksecurefunc` on the instance's `FinalConfirmationDialog:SetDetails(details)`
  and `QuantityCheckConfirmationDialog:SetDetails(details)` (`Commodity/Mixins/Dialogs.lua:34, 61`;
  which one shows is Auctionator's setting, `Main.lua:262-282`). `details` carries `itemID`,
  `quantity`, `total` and `unitPrice`, the server's quote (`CheckPurchase(newUnitPrice,
  newTotalPrice)`, from `COMMODITY_PRICE_UPDATED`): the unit paid is `total / quantity`.
- **Items:** `hooksecurefunc` on `AuctionatorBuyItemFrame.BuyDialog:ReceiveEvent(event, rowData)`
  (`Item/Mixins/Dialog.lua:14`): `rowData.price` ("Paying %s for one item": the buyout `PlaceBid`
  gets, `:38`), `rowData.itemLink`, `rowData.auctionID`. **The price is the unit paid**, never
  divided by `rowData.quantity`: a result row groups several copies and sellers
  (`Search/GetBuyResult.lua`), so dividing would understate it (Codex round 1). Auctionator's
  event bus looks `ReceiveEvent` up at dispatch (`Source/Utilities/EventBusMixin.lua:77`), so a
  hook installed after it registered still runs. Its `Show` may come a little later (after the
  item loads, `:27-33`): the warning shows while the dialog does, for the auction it received (the
  poll).
- **The warning:** the same red line and rules as on Blizzard's dialogs (`ratio * market`, the
  no-warning cases, variants from the link), our own mouse-transparent frame beside the dialog, at
  its strata and a level above, gone when it hides (the poll). Auctionator's own button confirms.
- **Not covered:** buying from the Selling tab's listing (a context menu, `ConfirmDropDown.lua`);
  Auctionator's legacy (Classic) code; a later Auctionator whose names changed. Every read is
  guarded (`type` checks, `pcall`): a missing frame, method or field means no hook and no warning,
  never an error. The tests build their stubs from 359's shapes.

**Selling to a vendor below the auction value** (owner, 2026-12-09). A third guard, the posting
guard's mirror: an item that sells for more on the auction house than a vendor pays. A right-click
sale can't be stopped without replacing Blizzard's bag button (taint), and junk-selling addons
sell through the same call, so this one warns before (the tooltip) and after (the buyback page).
- **The rule:** worth more on the AH when `floor(lowest * 0.95) - vendor >= 100` per item (at
  least 1s more): the stored lowest buyout, this faction market's (a goblin house's aren't kept),
  after its 5 % cut; the item's own price (a variant's, else its item's, `API.GetPrice`). No price,
  no warning; a vendor price of 0 never sells.
- **Before:** while a merchant is open (`MERCHANT_SHOW` to `MERCHANT_CLOSED`), an item's tooltip
  gets one more line, orange: "Worth more on the AH: 2g 10s after the cut". Evaluated on its own
  in the item post-call, **independent of the tooltip's switches** (the master switch, the vendor
  line), keeping the forbidden-tooltip check (Codex round 1, F3). Only for a copy that can be
  auctioned: the tooltip's GUID resolves (`C_Item.GetItemLocation`) to a bag slot
  (`IsBagAndSlot`) and `C_Item.IsBound(location)` returns `false` (anything else: no line).
- **After: the buyback page** (Codex round 1, F1: the page's newest entry alone misses the first
  of two sales made before a check, as a junk seller makes them). Blizzard reads each entry's link,
  price paid for the stack, quantity and bound flag (`GetBuybackItemInfo(i)`, `GetBuybackItemLink(i)`,
  `Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:547-561`; 12 entries, `:2`, the oldest first).
  A snapshot `{ link, quantity, price, bound }` per entry at `MERCHANT_SHOW`, compared with the
  page read **on the frame after each `MERCHANT_UPDATE`**, as Blizzard's own page does (the event
  sets a flag, its `OnUpdate` reads, `MerchantFrame.lua:96`): whether one event comes per sale is
  unmeasured, and the probe checks it (below).
  - **New sales:** as much of the start of the new page as possible is matched, in order, against
    the old entries, gaps allowed (the oldest dropped from a full page, any entry bought back by
    its slot, `MerchantFrame.lua:709`); what's left at its end is new (Codex round 2, F4: a
    smallest-drop rule took a page `[A, B, ..., K, A]` with the last A bought back and X sold for
    eleven new sales). Matching greedily, each new entry to the first old one after the last
    match, gives the longest such start. A sale identical to an entry it can match (that entry
    bought back in the same read) is missed: silent, never a wrong notice.
  - Each new entry, not bound and with a link: worth more by the rule, with `vendor = price /
    quantity`. No UseContainerItem hook, nothing assumed about when a sale lands, and sales through
    any path count (Blizzard's Sell All Junk, `MerchantFrame.lua:1124`, an addon's).
  - Then a notice of ours, top centre, lists the visit's sales worth more (up to 5, "and n more"):
    "Sold [Item] x5 for 75s; the AH pays 10g 50s after the cut (seen 3 h ago). Check the merchant's
    Buyback tab." It closes with its own button or `MERCHANT_CLOSED`.
- **No "Buy back" button in v1:** the notice points to the merchant's own Buyback tab. Whether
  `BuybackItem(i)` works from an addon's button is unmeasured, and a later version measures it
  first.

**Settings** (`GH.db.settings.guards`, only changes saved, as the tooltip lines), each its own
switch (owner: "all of those can be enabled/disabled"), all on by default: `vendor = true` (posting
below the vendor), `overpay = true` (buying over the market, Blizzard's dialogs and Auctionator's),
`overpayRatio = 2` (1.5, 2, 3 or 5), `vendorSale = true` (selling to a vendor below the AH). The
options page gets a "Guards" section in its scroll column; `/gh guard vendor|overpay|sale on/off`.

**Verification:**
- Unit tests on stubs of the sell frames, the BuyDialog and the popup: each rule's thresholds
  (the item bid, the cut by house, the ratio, every no-warning case); the cover's placement and
  strata, its acknowledgement, and re-arming by the hooks (a price change, then a Post click with no poll tick between, lands on the cover); the warnings following a falling quote
  and the matching auction; no Blizzard method called but the getters (`Kit.checkMethods`).
- In game: post below vendor and above it with the guard on and off; a commodity and an item
  bought over the ratio; then the taint check (buy, close the auction house, use a bag item in
  combat, Bugsy clean). Auctionator's Shopping tab: a commodity (both confirmation dialogs) and
  an item over the ratio.
- In game, the vendor sale (the probe records the buyback page at `MERCHANT_UPDATE`, on the next
  frame and at `BAG_UPDATE_DELAYED`): a right-click sale, a junk seller's burst (several stacks
  before one read), a buyback, and a full page. The next-frame read is enough if it always sees
  the settled page; `BAG_UPDATE_DELAYED` is added only if it catches a change the other missed.

**Codex consult** (gpt-6.2-astra, high):
- Round 1: F1 (BLOCKER) the item price is per item, and the bid is the lowest sale; F2 (BLOCKER) a
  gamepad clicks a popup's button directly, so the buy covers became warnings (Codex's
  simplification); F3 the commodity quote from the event, falling too; F4 acknowledgements scoped
  to one attempt and re-checked by the poll; F5 the target's strata; F6 the auction identified
  before a warning, and bids stated as not covered.
- Round 2: F1-F3 and F5 resolved. F4 (BLOCKER) a poll leaves up to 100 ms for a click: the
  sell frames' own `UpdatePostButtonState` and `SetItem` are hooked; F6 variants from the link,
  not `itemSuffix`; F7 (BLOCKER) Smart Navigation presses Post past the cover: the second click is
  promised for the pointer only, the warning line for the gamepad.
- Round 3: F4, F6, F7 resolved, no new blocker. **CONSENSUS: YES** (2026-12-09). Runtime
  behaviour and taint stay to verify in game.

**Second consult, on Auctionator's dialogs and the vendor sale** (gpt-6.2-astra, high, 2026-12-09):
- Round 1: F1 (BLOCKER) the buyback page's newest entry misses the first of two sales made
  before a check: the whole page is diffed instead, with no UseContainerItem hook; F2 Auctionator
  defers its frames while the AH is scaled under 0.5: looked up until hooked; F3 the merchant
  tooltip line independent of the tooltip's switches, with an explicit bag slot and `IsBound`
  false. Confirmed: the hook points, `total / quantity`, and `rowData.price` as the unit paid
  (never divided).
- Round 2: F1-F3 resolved. F4 (BLOCKER) a smallest-drop diff reports old entries as new after a
  buyback and a sale: the longest matched start, gaps allowed. `MERCHANT_UPDATE`'s timing is
  unmeasured: read on the next frame, as Blizzard does, and checked in the probe.
- Round 3: F4 resolved, no new blocker. **CONSENSUS: YES.**

### Repo skeleton (from GuildSpy)
TOC `## Interface: 16001`, `X-Curse-Project-ID: 1857732`; `.pkgmeta` externals pinned (LibGlass
r13, LibAccountSync r8); `Tools\deploy.ps1` via `Use-LibAt.ps1`; `tests\kit.pin` on WowTestKit;
`package-check.yml` from `References\Docs\release\`; AGENTS.md/CLAUDE.md, CHANGELOG, README +
README.curseforge.md, MIT.

## Milestones (issue + PR each; owner merges)
0. Create the repo and skeleton.
1. Probe `Tools\GlassHouseProbe` (ForeverProbe), guided `Probe:Steps`:
   market scope test (F1), cross-ruleset whisper, ReplicateItems rows / time to event /
   hasAllInfo share / cooldown, suffix bonus IDs on real links, rows per ms, and the **64-bit memory
   protocol** (F8): empty baseline, populated idle after `/reload`, cold and warm scan, end of
   acquisition, merge, cancel, first sync send/receive, settled idle; `UpdateAddOnMemoryUsage()` at
   phase boundaries, forced-GC retained numbers kept apart from normal-GC runs, instrumentation
   outside timed slices; SV bytes, empty-vs-populated reload time, p95/max frame work; repeated scan
   + cancel for retained growth.
2. Scan + DB + tooltip + options (local only).
3. Account sync.
4. Price-check replies (whisper, then guild).
5. Guild share.
6. Release prep (Wago project; CurseForge project already exists).

## Planned after v1: price history and charts (owner, 2026-12-07)
The owner's first feature after v1: a chart of an item's price over a week, a month, 3 months and
more. v1 keeps no history (no consumer yet), and its shape must not block this:
- **The constraint is memory.** One day of this AH is ~33 k keys, ~320 KB even in the compact wire
  encoding, so 3 months held resident would be tens of MB. History must not live in `GlassHouseDB`
  next to the prices every session loads.
- **Starting point to measure, not decided:** a load-on-demand companion addon
  (`GlassHouse_History`, its own SavedVariables, loaded only to record a committed scan or to open a
  chart) holding one compact record per partition and day, thinned with age (daily for a month,
  then weekly), and the chart in a LibGlass window. Its memory and load time get their own
  measurement (the milestone-1 protocol) and its own plan review before any code.
- v1 already keeps what history needs at the source: each batch record has the scan's time, and
  `prices` is never rewritten by history.

## Verification
- Unit tests (WowTestKit): key encoding and bounds, packing at 2^53−1, merge/tie rule and replay,
  slot refcount, paging cursor with all rows at one timestamp, interrupted page resume at key 500 of
  a generation, a key moving past `uptoGen` mid-pull, partition checks, request parsing, duplicate
  cache, claim logic (incl. send result 3), commit finished by `PLAYER_LOGOUT`, an incoming sync
  page and an outgoing pull between the first and last merge slices (page deferred, pull excludes
  the pending generation, nothing missed).
- In-game boundary: a price at the 37-bit maximum survives a real SavedVariables save + `/reload`
  (the client's number formatting is unmeasured); close the AH and `/reload` right after the first
  merge slice, then check the DB is the complete new scan.
- In game: the milestone-1 memory protocol re-run on the real addon (targets: resident ≤ ~3 MB at
  rest, peak during scan ≤ ~2x rest, no frame > budget + 5 ms), scan count vs Auctionator,
  two-account sync incl. interruption, a guild price check with two clients, Bugsy clean
  (`bugsy.ps1 -Addon GlassHouse`).
