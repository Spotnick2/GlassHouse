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

Not run yet.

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
