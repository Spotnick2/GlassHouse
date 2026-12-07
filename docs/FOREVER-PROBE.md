# Glass House on the live client: probe results

What milestone 1 (#1) measures before any feature depends on it (`docs/PLAN.md`, "Milestones").
The probe is `Tools/GlassHouseProbe`, a ForeverProbe module (`References\Docs\PROBES.md`). It never
ships. Its lines go to the `/fp` console and `GlassHouseProbeDB.log`; each procedure's record is
read with `pwsh ..\ForeverProbe\Tools\fp-record.ps1 GlassHouseProbe/<name>`.

Addon-agnostic findings go to `References\Docs\PORTING-TBC-TO-FOREVER.md`, not here.

## The procedures

| `/fp steps house …` | Where | What it settles |
|---|---|---|
| `scan` | at an auctioneer, AH closed | `ReplicateItems`: time to `REPLICATE_ITEM_LIST_UPDATE`, rows, a second call right after (the cooldown), the rows after the AH closes. The read pass at 2 ms a frame (rows/ms, frame p95 and max). Rows without a buyout or without all their info, and whether asking for their items fixes them. Which classes carry bonus IDs (the plan reads links for weapons and armor only), the distinct bonus IDs, sample links. Memory (probe KB as is and after a full collection, and the whole Lua heap) before the scan, staged, the packed table with and without staging, after `/reload` with the prices and empty. SavedVariables load time with and without the prices. 2^53−1 and a packed price read back exactly. |
| `market` | on one character, after posting on another | F1: is an auction posted on the other PvE server field, or by the other faction, in this scan? The test auction is quantity 1 at a buyout ending in 77s 77c. |
| `whisper` | on one character, whispered from another | F1: does a whisper from another ruleset (or faction) arrive? The test word is `ghtest`. |
| `guild` | in a guild | F1: the roster's GUID server fields (counts only), and whether a cross-server or cross-faction invite reaches its target. |

Other players' names and messages are never saved: auction owners are kept as shapes and the
roster as counts. The whisper's sender is saved only when it carries the test word (the owner's
own character).

## Results

### Scan, run #935 (2026-12-07, build 71309, PvE Horde, server field 6933)

The first version of the procedure. Its per-event log flooded the 4000-line log, so the read pass's
timing lines were lost. The next version saves each result in `GlassHouseProbeDB.result`.

- **One `ReplicateItems` answers with 341 346 rows**, then `REPLICATE_ITEM_LIST_UPDATE` keeps firing:
  176 793 events in all, the last about 170 s after the call, the row count unchanged throughout.
  Glass House takes the first one and unregisters (Auctionator does the same).
- **The read pass at 2 ms a frame:** frame p95 2.62 ms, max 3.65 ms, the clock read every 32 rows.
- **Keys:** 7 218 base + 18 072 suffix = 25 290 (Auctionator's day had 33 198). 0 over 37 bits.
- **Only weapons and armor carry bonus IDs, on the links that could be read:** 0 rows of another
  class with any. Reading links for classes 2 and 4 only stands (run #939 qualifies it).
- **Rows without all their info:** 99 502 of 341 346 (29 %) at reading; 75 272 still incomplete
  after asking for their items and 2 s.
- **The throttle:** a second call about 3 minutes after the first got no answer in 60 s.
- **The auction house closed:** `GetNumReplicateItems()` is 0 at once. The rows go with the
  window, so the read must finish while it is open (acquisition cancelled on close, as planned).
- **SavedVariables:** 25 290 packed prices take 609 KB of the file (about 24 bytes each), integers
  written digit-exact: 2^53−1 as `9007199254740991`, a packed price as `6472691358699745`.
- **Load time:** the probe's SavedVariables loaded in 31.2 ms with the 25 290 prices (the next
  `/reload`, run #936), against 2.3 ms empty (run #935's start). A `/reload`, not a cold start: the
  next run measures it after a full exit.
- **Memory:** the whole Lua heap was 500-530 MB held (the owner's full UI). The probe's figures
  (8.7 MB held with the scan staged, 11.9 MB with the packed table "alone") are not the table's
  cost: they include a list of every event's time and other scan leftovers. Re-measured by the
  next version, which releases those first.

### Scan, run #937 (2026-12-07)

- **A throttled call gets no answer at all:** no `REPLICATE_ITEM_LIST_UPDATE` in 180 s, and no
  AH throttle event either. The call (01:07) came about 12 minutes after run #935's first scan and
  8 minutes after its unanswered second call. The probe then failed on the read step ("no rows to
  read"). It now waits for an event with rows, and reads the count at every event.
- **The prices in memory:** with the 25 290 prices saved by run #935 loaded, the probe held
  2 408 KB; with them dropped, 617 KB. **The packed prices cost 1.79 MB** on the client (the plan's
  32-bit estimate was 2.0 MB).
- **Load time:** 30.4 ms and 31.2 ms with the 25 290 prices, over two `/reload`s.
- `Auctionator.SavedState` wasn't readable ("Auctionator never"), so the probe's own saved time
  is the only reliable one.

### Scan, run #939-#940 (2026-12-07, PvE Horde, server field 6933): the complete run

Every step's numbers are in `GlassHouseProbeDB.result` and `.mem`; the record is
`fp-record.ps1 GlassHouseProbe/scan`.

**The scan**
- **The throttle counts from the last answered scan.** This call came 11.3 minutes after run #937's
  unanswered one and about 23 minutes after run #935's answered scan, and it was answered. So an
  unanswered call doesn't restart it, and it lasts between 12 and 23 minutes (run #937 was
  unanswered 12 minutes after an answered scan). Glass House keeps Auctionator's 15 minutes.
- **The answer:** one `REPLICATE_ITEM_LIST_UPDATE` 22.9 s after the call, already carrying every row
  (341 057). Then 164 636 more events over the next 133 s, the count unchanged. Read at the first,
  unregister.
- **The AH's throttle events** (`AUCTION_HOUSE_THROTTLED_MESSAGE_SENT`, `..._RESPONSE_RECEIVED`,
  `..._SYSTEM_READY`) fire when the auction house opens, not for `ReplicateItems`.
- **No owner:** positions 12-15 of `GetReplicateItemInfo` (bidder, owner, owner's full name) are nil
  on every row. So the market test can only tell a posted auction by its item and buyout together;
  run #666, below, found its control and its cross-realm marker that way.

**Reading**
- **341 057 rows in 2 290 frames:** 5 134 ms of work, **66 rows/ms**, 39.4 s wall at 2 ms a frame;
  frame p95 2.51 ms, max 7.50 ms (one frame). The auction house must stay open about 23 s + 40 s;
  Glass House says so on its progress bar.
- **Rows without all their info have a price, unchanged at recount.** 98 830 rows (29 %) came
  without all their info, and 98 818 of them had a positive count and buyout. 66 626 were still
  incomplete after the events stopped. Of 2 000 sampled with a price, none had changed count, buyout
  or item when counted again after the events. The recount didn't record which of the sampled rows
  had completed by then, so this shows the price available at reading is stable, not that it is the
  final one once complete (Codex on #10). The base minimum uses every row with a positive buyout.
- **Their links are missing:** 64 517 of the 146 660 weapon and armor rows (44 %) had no link at
  reading. Their suffix is unknown, so they count toward the base key only. Whether a re-read after
  the events gets more links is for M2 (bounded, on the rows already listed).
- **Exactly one bonus ID or none, on the links that could be read:** 0 ids on 44 803 gear rows, 1 id
  on 37 340, never 2 or more (the 82 143 weapon and armor rows with a link). The audit tried every
  row's link and got 97 978 nil; of the links it could read, only weapons and armor carried a bonus
  ID. That supports reading links for those two classes only, but says nothing about the rows
  without a link (Codex on #10). 85 distinct bonus IDs,
  12688-13178: the suffixes are 12718-12761 and 12905-12920 (1 to 1 711 rows each), the rest a few
  rows each. Their links also carry a modifier (`1:28:<n>`) that isn't a bonus ID.
- **Keys:** 7 230 base + 17 948 suffix = 25 178. 0 over 37 bits.

**Memory** (probe KB held after a full collection; the client's whole Lua heap was 510-530 MB)
- Before the scan: 623 KB. The packed table alone, once the scan's leftovers were released:
  **2 453 KB, so 1.83 MB for 25 178 prices**, and 2 449 KB loaded after the restart (run #937: 1.79 MB
  for 25 290).
- With the scan staged: 6 452 KB, 5.8 MB over the baseline. That includes the probe's own lists
  (98 830 incomplete-row indexes, a 2 000-row sample, the class cache), which Glass House doesn't
  keep.
- **Garbage:** the read pass left 25.7 MB to collect (32 174 KB as is, 6 452 held), mostly link
  strings. The probe's audit, which reads every row's link, left 141 MB. Glass House reads links for
  weapons and armor only, once a scan.

**Saved and loaded**
- **Across a full exit and relaunch: exact.** 2^53−1, a packed price, a sentinel inside the prices
  table, a sampled entry and the count (25 178 entries for 25 178 saved), all read back by a fresh
  client.
- **Load times, each in its own mode:** 24.8 ms with the 25 178 prices after a full exit and relaunch
  (run #940). With the 25 290 prices after a `/reload`: 31.2 and 30.4 ms (runs #936, #937). Empty
  after a `/reload`: 12.2 and 13.1 ms (the probe's file holds a 4 000-line log). The populated
  `/reload` against the empty `/reload` suggests about 18 ms for the prices; the restart has no empty
  counterpart yet (run #940 stopped before its empty step), so the prices' cost on a cold load is
  still open (Codex on #10).

**What this changes in the plan**
- The suffix key needs no code table: `itemID + 2^20 * bonusID` (bonus IDs < 2^14, itemIDs < 2^20).
  A link with two or more bonus IDs (never seen) counts toward the base key only.
- Every row with a positive buyout counts toward its base key, complete or not. A suffix key needs
  the row's link.

### Market, runs #661 and #941 (2026-12-07): unreadable

Posted, quantity 1 at 1g 77s 77c: Deviate Scale (6470) from Kaleidria (Realm 1, server field 6796,
Horde), and Long Elegant Feather (4589) from Drakuza (Realm 7, 6933, Horde). Each watched from its
own account at the same time: Kaleidria in run #661, Drakuza in run #941. In both, the probe kept
only the first 50 auctions at ..77s 77c, real ones filled that cap, and neither posted item was
among them, not even the watcher's own: inconclusive, not a miss. The next version saves every
match (#11).

### Market, run #666 and live searches (2026-12-07): one auction house per faction, across realms

**Run #666** (probe rev 6 from #11, 13:50; watcher Kaleidria, Realm 1, server field 6796, Horde): a
complete read, 237 988 rows, 55 auctions at ..77s 77c, every one saved. (Run #939 read 341 057 from
Realm 7 at 01:18, 12 hours earlier: a row count moves with the time of day, so it says nothing about
the realms. The shared marker below is the evidence.)

| Marker | Posted by | In the scan |
|---|---|---|
| `6470:17777` Deviate Scale | Kaleidria (Realm 1, 6796, Horde): the watcher, the control | yes |
| `4589:17777` Long Elegant Feather | Drakuza (Realm 7, 6933, Horde) | **yes** |
| `2320:27777` Coarse Thread | Karuzo (Realm 1, 6796, Alliance), minutes before the scan | **no** |

**Live searches right after** (the auction house's own search, not a snapshot), "Coarse Thread" on
Realm 1 from both factions:
- Kaleidria (Horde) saw 1 820 available, cheapest 20c, no 2g 77s 77c listing.
- Karuzo (Alliance) saw 10 029 available, cheapest 12c, and the 2g 77s 77c listing marked as its own.

Two different stocks with different prices on the same realm at the same time: the miss in the scan
is the factions' markets being separate, not a scan lagging behind a fresh post.

**So:** one auction house per faction, shared by the PvE realms (6796 and 6933). The partition id
stays `ruleset:faction`. The owner's two accounts (one on each realm) share their Horde prices, and
so would their Alliance ones.

### Whisper and guild (2026-12-07): both stay within one market

**Game rules, from the owner** (Forever's own rules, which a player knows; not probed):
- **Rulesets are isolated:** each ruleset (PvE, PvP, Hardcore) has its own auction house, on
  purpose: resources are harder to gather on PvP, and Hardcore is its own economy. A whisper can't
  cross rulesets, and a guild can't either.
- **Factions:** a whisper can't cross factions, and a guild can't either.
- **One PvE ruleset, many hidden servers:** they all share the faction's auction house, which run
  #666 measured for 6796 and 6933.

**Measured:**
- **`whisper`, run #669:** watcher Kaleidria (Realm 1, 6796, Horde). Drakuza (Realm 7, 6933,
  Horde) whispered `ghtest`, which arrived with no error, carrying server field 6933. Whispers cross
  the hidden servers within a faction. The step's text still asked for "another ruleset", which the
  owner has no character for.
- **`guild`, run #670:** the owner's guild has 459 members on 9 server fields (6794, 6796, 6797, 6921,
  6923, 6925, 6929, 6931, 6933), all PvE and all Horde. The owner's Realm 7 character is already a
  member, and inviting the other faction is refused ("not allowed").

**So:** a whisper or a guild never reaches another market. The PLAN's reply gates pass, on the
owner's word for the boundaries the game's rules close (the owner's decision, in `docs/PLAN.md`,
"Market scope") and on runs #666, #669 and #670 for the hidden servers: whispers
can be answered for anyone, and guild replies and the guild share can ship (each still opt-in).

## Still open

| Question | Measured by | Gates |
|---|---|---|
| Links re-read after the events stop | M2's scan (its own count) | suffix prices for 44 % of gear rows |
| The prices' cost on a cold load (empty vs populated, both after a full exit) | `scan`'s last steps, or M2's in-game check | none: 25-31 ms in all is fine either way |

Settled: the market is shared across the PvE realms and separate per faction (run #666 and the live
searches, above); whispers and guilds stay within one market (above).
