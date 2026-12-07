# CLAUDE.md — Claude-specific overlay

`AGENTS.md` is the shared, cross-agent baseline (what Glass House is, layout, design rules,
build/test/deploy, conventions). This file only adds the Claude-specific bits. When the two
overlap, AGENTS.md is the source of truth. The design is `docs/PLAN.md`.

## Adversarial review: prefer a *different* family

For a second opinion on a **plan or design**, the value is decorrelated blind spots:

1. **First choice: Codex** via `/codex-consult`. The owner asked for `gpt-6.2-astra` at `high`,
   looped until consensus, on this project's plan (2026-12-07): use the same for a design change
   here. **PR code reviews are routed by `$wow-addon-review`**, not by this line.
2. **Fallback when Codex is unavailable:** Fable, a weaker adversary from the same family.

Take its bug-catching seriously; be skeptical when a cold model wants to ratchet complexity for a
single-owner addon. `docs/PLAN.md` has the four-round trail.

## Consulting Codex

The shared `codex-consult` skill (user level) has the invocation and the gotchas. **Always hand it
`AGENTS.md` and `docs/PLAN.md`**, plus `docs/FOREVER-PROBE.md` once it exists and
`C:/Projects/WoW/References/Docs/PORTING-TBC-TO-FOREVER.md`: those were measured on the live client,
and without them a cold reviewer argues from Classic's `QueryAuctionItems` or Retail behaviour that
doesn't hold here. The newest `C:/Projects/WoW/References/Forever/api/forever-api-*.md` settles
whether an API exists.

Good things to hand it: the saved shape and its packing, the scan's commit and the writer rule, the
sync cursor, the guild claim exchange, and any change to the market-scope gates.

## Memory

`Tools/Measure/` re-runs the sizing on the owner's Auctionator data. The client's own numbers come
from the probe's memory protocol (`docs/PLAN.md`, milestone 1); a 32-bit Lua measurement is never
quoted as the client's.
