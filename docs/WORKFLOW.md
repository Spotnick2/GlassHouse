# Working on Glass House

Single maintainer, so this is deliberately light. **Every change goes through an issue and a pull
request.** The repo is `github.com/Spotnick2/GlassHouse`.

## The loop

```
issue  ->  branch  ->  PR  ->  owner's Codex review  ->  address  ->  owner merges
```

1. **Find or open the issue.** Milestones map to `docs/PLAN.md` "Milestones". Labels: `measure`
   (needs the live client), `ui`, `idea`, `postponed`. An issue's body holds the decided design:
   update it when the design changes.
2. **Branch off `main`**, named for the work: `m1/probe`, `fix/tooltip-age`. Never commit to
   `main`. A stacked PR's base is the branch it builds on; retarget it to `main`
   (`gh pr edit <N> --base main`) before its base merges with `--delete-branch`.
3. **Before every commit:** `pwsh tests/run.ps1` green. For a behaviour change, prove the new test
   bites: break the behaviour and watch it go red.
4. **Open the PR** with `Closes #N`, a short summary, and how it was tested (unit, in game).
5. **The owner runs the review** (routed by `$wow-addon-review`), posts it on the PR, and says so.
   The agent that opened the PR says it's ready and stops; `/codex-consult` on plans and designs is
   still the agent's to use.
6. **Address or rebut** each finding in a commit on the branch or a reply on the PR. The review may
   be a PR comment or a formal review: read both, matched to the PR by the reviewed SHA. Declined
   findings with a lasting reason also go in `docs/PLAN.md`.
7. **The owner merges.**

In-game measurements (the probe) go in `docs/FOREVER-PROBE.md`, with the build. Findings that hold
for every Forever addon go in `C:\Projects\WoW\References\Docs\PORTING-TBC-TO-FOREVER.md`.
