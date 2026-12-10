# AGENTS.md — Shared Context for Agents

Shared baseline for any agent working in this repo (Claude Code, Codex, Copilot all read
`AGENTS.md`). Keep durable project rules here. `CLAUDE.md` is a Claude-specific overlay; this file
is the source of truth, and where the two overlap, this one wins.

## Review policy

Use `$wow-addon-review` as the shared source of truth for review routing, committed-diff scope,
client/API evidence handling, validation, finding format, and merge-readiness verdicts.

Repository-specific additions:

- Post every pull-request review and follow-up review on the PR, then link the posted review in the
  final response.
- The API reference is the highest build in `C:\Projects\WoW\References\Forever\api\`
  (`forever-api-<version>.<build>.md`). A new build with the same Interface is a diff, checked
  centrally; only an Interface bump is the full re-check (`.claude/skills/client-update`). Nothing
  in the addon records or announces the build it was checked on. Runtime measurements live in
  `docs/FOREVER-PROBE.md` (from milestone 1); addon-agnostic Forever findings live in the canonical
  `C:\Projects\WoW\References\Docs\PORTING-TBC-TO-FOREVER.md`.
- For an adversarial second opinion on a plan or a risky diff, use `/codex-consult`.

## What this project is

Glass House is a **World of Warcraft: Forever addon** (Interface `16001`, **Lua 5.1**): a full
auction house scan, each item's lowest price and when it was seen on its tooltip, and, **each only
if the player turns it on**, sync of those prices with their other account (LibAccountSync), sharing
scans with the guild, and answering price checks (`?[item]`) in guild chat and whispers.

The design, decided with the owner and reviewed adversarially (Codex, four rounds, consensus), is
`docs/PLAN.md`. Read it before changing the scan, the saved shape or any shared protocol.

Forever runs Vanilla content on Blizzard's **Mainline (Retail) codebase**: content assumptions are
Vanilla, API assumptions are Retail. **Its auction house is Retail's** (`C_AuctionHouse`,
`ReplicateItems`); the Classic `QueryAuctionItems` API is gone. Read
`C:\Projects\WoW\References\Docs\PORTING-TBC-TO-FOREVER.md` before touching an unfamiliar API.

- **Namespace:** one global table `GlassHouse`; every file starts `local ADDON = ...` /
  `GlassHouse = GlassHouse or {}`.
- **SavedVariables:** `GlassHouseDB`, account-wide. Its shape is `docs/PLAN.md` "Data model". Once
  released, the shape is a contract: add fields, don't repurpose them.
- **Status:** milestone 2 (#2): the scan, the prices, the tooltip and the API, local only. Milestone
  1's probe and its results are `Tools/GlassHouseProbe` and `docs/FOREVER-PROBE.md`.
- **The API for other addons** is `docs/API.md`, a contract like the saved shape: version 1 keeps its
  names, arguments and meaning; a breaking change is a version 2 beside it.
- **Releases:** CurseForge project **1857732** (`https://www.curseforge.com/wow/addons/glass-house`),
  built by its tag webhook; no CurseForge key lives here. Wago Addons project **`qGYB5gNg`**
  (`https://addons.wago.io/addons/qGYB5gNg`): a tag's `wago` job uploads the zip CI built to the
  project the packaged TOC's `X-Wago-ID` names, with the `WAGO_API_TOKEN` secret.

## Layout

TOC load order: `Libs\LibStub`, `Libs\LibAHTab` (in the repo at Auctionator/LibAHTab 2ddbec5, MIT:
it has no tags to pin), `Store.lua` (the prices, the partition, the commit and its writer), `API.lua`
(`GlassHouse.API`, `docs/API.md`), `Scan.lua` (the full scan and its button), `Tooltip.lua` (the lines, `Values` and `Render`),
`Options.lua` (the page under Options > AddOns), `Tab.lua` (the auction house tab), `Guards.lua`
(posting below the vendor, buying over the market, selling to a vendor below the AH: #15), then
`GlassHouse.lua` (the bootstrap and `/gh`, last). Each milestone adds its files before it.

- `tests/`: Lua 5.1 unit tests. `Tools/deploy.ps1`: dev deploy. `Tools/Measure/`: the sizing
  scripts behind `docs/PLAN.md` "Measured". `docs/`: plan and measurements. None of them ship
  (`.pkgmeta`).
- `Tools/GlassHouseProbe/` (milestone 1): the developer probe, a ForeverProbe module
  (`References\Docs\PROBES.md`), never shipped. `/fp house` for its commands, `/fp steps house
  <scan|market|whisper|guild>` for its procedures. `tests/test_probe.lua` walks each procedure with
  ForeverProbe's StepsDriver; it runs locally only (ForeverProbe is private, CI skips it).

## Design rules that a cold reviewer must not override

From `docs/PLAN.md`; each one closed a real failure in review.

- **Every shared feature is opt-in, off by default** (owner). Account sync, guild share and each
  chat reply channel are separate switches.
- **Everything is limited to the same ruleset** (owner). Data is partitioned by ruleset (+ faction
  until measured), every wire message carries the partition, and a channel that could cross
  partitions stays off until a probe proves it can't.
- **Never key data by the GUID's server field** (root CLAUDE.md, the hidden realm).
- **One number per price**, never a table per item: `unitCopper * 65536 + slot`, the slot pointing
  at a batch record (time, scanner, source, generation). Measured: a table per item costs 22-61 MB
  on this auction house, a number ~2 MB.
- **The scan's acquisition is cancellable, its commit is not**, and one writer per partition: no
  half-applied scan, no generation shared by two batches.
- **Guild share pulls items, never whole scans** (the addon-message throttle: ~1 message/s per
  sender, shared by every addon).

## Build & validate

No build step. The Lua 5.1 toolchain is at `C:\Program Files (x86)\Lua\5.1\` (`lua.exe`, `luac.exe`).

- `pwsh tests/run.ps1`: `luac -p` on every TOC file (and the probe's), then every
  `tests/test_*.lua`. Must be green before every commit. `-KitDev` runs against `..\WowTestKit`.

## Testing

- The test scaffolding is WowTestKit (`C:\Projects\WoW\WowTestKit`; its README is the reference)
  at the commit and client build `tests\kit.pin` names. `tests\run.ps1` puts that commit in
  `%LOCALAPPDATA%\WowTestKit\<sha>` and hands off to the kit's runner; CI fetches it with
  `tests\fetch_kit.sh`. `tests\kit.lua`, `kit.ps1` and `fetch_kit.sh` are the kit's bootstrap
  copies: never edit them here. A kit need is an issue on the kit, worked around in
  `tests\wow_stubs.lua` with a `-- WowTestKit #N:` comment meanwhile. `tests\run.ps1 -KitDev`
  runs against the `..\WowTestKit` working copy instead of the pin.
- `tests/wow_stubs.lua` models the **Forever** client: before stubbing a global, confirm it's in
  the API dump. `tests/test_methods.lua` checks every widget method called against the build.
- `tests/harness.lua`: `tocFiles`, `loadAddon({ db })`, `newChat`; `check`, `eq`, `done` are the
  kit's. Internals are reached through `GlassHouse._test`.
- Add a test as `tests/test_<area>.lua`; the runner picks it up. Prove a new test bites: break the
  behaviour and watch it go red.

## Deploying for in-game testing

```
pwsh Tools/deploy.ps1
pwsh Tools/deploy.ps1 -Probe        # ...and GlassHouseProbe, through ForeverProbe's deploy.ps1 -Module
pwsh Tools/deploy.ps1 -ProbeOnly    # just GlassHouseProbe
pwsh Tools/deploy.ps1 -AddOnsPath "<a scratch folder>"   # a test deploy, never the client
```

`@project-version@` is rewritten to `dev` in the deployed copy only. **Never commit a literal
version over that keyword.** In game: `/reload` loads a new or changed addon.

## Releasing

The shared guide is `C:\Projects\WoW\References\Docs\RELEASING.md`; the workflow and
`tests/release_files.sh` are its templates. Every tag needs a player-facing `CHANGELOG.md` section
(`## vX.Y.Z`), and a release tag updates `README.md` and `README.curseforge.md` in its prep PR.

## Conventions

- **Right-size for a single maintainer.** Prefer the simplest thing that works. No speculative
  config, no edge-case handling nobody asked for.
- **Match the surrounding code**; lift helpers from the siblings (`..\GuildSpy`'s sync, `..\Shatter`'s
  tooltip hook, `..\GlassMail`) instead of rewriting them.
- **Behaviour references only**: Auctionator, TradeSkillMaster and PriceAnswer
  (`C:\Projects\WoW\References\Addons\AuctionEconomy\`) are read for behaviour; no code is copied.
  PriceAnswer is All Rights Reserved.
- **Propose, don't expand.** Mention out-of-scope work instead of doing it.
- **Measured beats reasoned.** If a claim about the client can be checked in game, check it.
- **Never `StaticPopup`** (taint); never reassign Blizzard globals.

## Git conventions

- **Every change goes through an issue and a pull request** (owner's decision): issue → branch → PR
  (`Closes #N`) → review posted on the PR (routed by `$wow-addon-review`) → the owner merges. The
  owner runs the PR review; the agent that opened the PR never starts one itself, and addresses
  what is posted. `docs/WORKFLOW.md` has the loop. Repo: `github.com/Spotnick2/GlassHouse` (public).
- Branch off `main`, named for the work (`m1/probe`). Never commit directly to `main` (the initial
  scaffold was the one exception).
- Short imperative subject; body only if it adds something; end with the `Co-Authored-By:` trailer
  for the model that did the work.
