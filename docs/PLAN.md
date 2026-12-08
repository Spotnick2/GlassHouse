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
- No quantity, smoothing or per-day history in v1 (no consumer). SavedVariables = the numeric
  tables as they are; a blob form only if milestone-1 load times say so.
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
LibGlass panel with every opt-in switch (all off), `/gh` slash commands.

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
