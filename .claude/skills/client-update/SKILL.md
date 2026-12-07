---
name: client-update
description: Handle a new WoW Forever client build for Glass House. A build with the same Interface is a diff, checked centrally - verify only the names it removed or changed. An Interface bump is the full re-check - re-measure the auction scan and prepare the bump PR. Use when the owner says there is a new build/API bump, "apidump done", "new api build", an Interface bump, or an upstream issue names an API the diff changed.
version: 1.0.0
allowed-tools: [Bash, Read, Edit, Write, Grep, Glob]
---

# A new Forever client build

## First: which case is it?

The shared rule is the root `C:\Projects\WoW\CLAUDE.md`, "Forever API reference and new client
builds": **a new build is a diff; only an Interface bump is a full re-check.**

- **Same Interface** (the fourth value of `GetBuildInfo()` didn't change): the root session dumps,
  converts and diffs it with the shared `forever-api-dump` skill. This repo is touched only when it
  uses a name the diff removed or changed, and that arrives as an upstream issue. Verify **that
  name** (below), fix what it breaks, and record the finding with its build in
  `docs/FOREVER-PROBE.md`. No bump PR. `tests/kit.pin` moves only when verifying that name needs the
  build's kit data.
- **Interface bump** (a new `## Interface:` for the TOC): the full routine below, even when the
  diff is empty.

Nothing in the addon records or announces the build it was checked on.

## Checking a name the diff changed (either case)

Glass House's surface is the auction house's replicate API (`C_AuctionHouse.ReplicateItems`,
`GetNumReplicateItems`, `GetReplicateItemInfo` and its return positions, `GetReplicateItemLink`),
the `REPLICATE_ITEM_LIST_UPDATE` and `AUCTION_HOUSE_*` events, `C_Item`, `C_GameRules`, chat
(`CHAT_MSG_*`, `C_ChatInfo`, the restriction events), addon messages, tooltips
(`TooltipDataProcessor`) and LibAccountSync. Grep `*.lua` and `tests/` for the name. A removed or
re-signatured function we call is a bug to fix. The stubs in `tests/wow_stubs.lua` copy the dump's
signatures: change them with the code, or a broken call passes.

## The full routine (Interface bump)

| Step | Who | What |
|---|---|---|
| 1-2. Dump, convert, diff | owner + you | the shared `forever-api-dump` skill |
| 3. Check | you | every changed name, as above |
| 4. Re-measure | **owner** runs the probe; you read it | the replicate rows and the scan's cost |
| 5. Bump PR | you | the edits, tests, branch, PR |

4. `pwsh Tools\deploy.ps1 -Probe`, then the owner runs the probe's scan procedure at an auction
   house (`/fp steps`). Read its results with `fp-record.ps1` and compare them with
   `docs/FOREVER-PROBE.md`. Record what changed, with its build.
5. Branch `interface-<interface>` from `main`: `GlassHouse.toc`'s `## Interface:`, the stub's build,
   and `tests/kit.pin` (`build=`, and `sha=` to a kit commit that has that build's data, with the
   kit's `bootstrap/` files copied into `tests/`; `pwsh tests/kit.ps1 -Compare HEAD` shows what
   changed). Then `pwsh tests\run.ps1` green, deploy, a `/reload` in game, and the PR.

Addon-agnostic findings about the new build go in
`C:\Projects\WoW\References\Docs\PORTING-TBC-TO-FOREVER.md`, not here.
