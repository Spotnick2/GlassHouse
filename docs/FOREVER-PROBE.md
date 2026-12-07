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
- **Only weapons and armor carry bonus IDs:** 0 rows of another class with any, over every row's
  link. Reading links for classes 2 and 4 only stands.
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

## Still open

| Question | Measured by | Gates |
|---|---|---|
| Scan rows, time, cooldown, frame budget | `scan` | M2 (the scan) |
| Which classes carry bonus IDs | `scan` | M2 (link reads) |
| Client memory: packed table, staging, load | `scan` | M2 (the saved shape) |
| 2^53−1 across a save | `scan` | M2 (packing) |
| Market across server fields | `market` from the other PvE server | every shared feature (M3-M5) |
| Market across factions | `market` from the other faction | the partition id (faction in or out) |
| Whisper across rulesets / factions | `whisper` | M4 whisper replies |
| Guild confined to one market | `guild` | M4 guild replies, M5 |
