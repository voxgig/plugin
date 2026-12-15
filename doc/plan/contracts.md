# The cross-repo contract register

**Four obligations, and they are the whole cross-repo contract.**
Everything else in either repo's plan is internal. This file exists for
one reason, stated in station's
[station-and-plugin-plan.md](https://github.com/voxgig/station/blob/main/docs/design/station-and-plugin-plan.md)
§8: so that C1 through C4 have somewhere to be **visibly outstanding**,
which is the only property that makes a cross-repo obligation different
from a good intention.

**A row changes in the same commit that changes its state.** `DONE`
means merged, in whichever repo owes it — never "written", never "on a
branch". A row citing another repo is updated when the change merges
there, naming the PR.

States: `NOT STARTED`, `IN PROGRESS` (a PR is open), `DONE` (merged),
`BLOCKED` (waiting on work outside this item, named in the note).


## The register

| # | owed by | to | what | due | state | discharged by |
|---|---|---|---|---|---|---|
| **C1** | plugin | station | `ref` and `config` corpus sections, as pure data | **before station Stage 2** — earlier than P1's exit | **DONE** | voxgig/plugin#7 — `ref` 97 entries, `config` 86, both pure. Delivered ahead of station Stage 2, which was the point. |
| **C2** | plugin | station | `lifecycle` and `order` corpus sections **plus** the draft language-neutral driver contract in `DOCS.md` (§15.2 — probes, command vocabulary, canonical observable) | before P1's exit | **DONE** | voxgig/plugin#7 — 53 entries + `DOCS.md` §4, landed together because a driver section without its contract is not shippable. |
| **C3** | station | plugin | a working Stages 2–**3b** implementation to extract from, and its own suites as the bar | before plugin P3 | **DONE** | voxgig/station#9 — Stages 2, 3 and 3b, 11/11 ports green — merged as `f7656aa`; review follow-ups in voxgig/station#10 (`2036cd6`). **P3 is unblocked.** |
| **C4a** | station | plugin | conformance on the pure sections: station runs C1's `ref` and `config` against its own implementation and reports divergence as a plugin issue rather than absorbing it | **continuous** from Stage 2 | **DONE** | voxgig/station#11, merged 2026-08-24 as `9716acd`; the suite is `32cd102` (2026-08-24): `typescript/test/c4-plugin.test.ts`, with its driver in `typescript/test/c4/`. Station's `.github/workflows/build.yml` checks voxgig/plugin out beside station and sets `STATION_REQUIRE_C4`, so a missing checkout fails the lane instead of skipping it. `ref` runs 85 of its 101 entries; `ref/parse` (16) is skipped, since station has no (name, tag) pair builder. `config` runs 31 of 92; each skipped group or entry carries its reason in the suite's skip manifest (the array form, reserved refs, `$MERGE` shapes, and the per-key option merges station's §2.5 does not share). Running `ref` made station adopt the joint ref grammar, which emptied its divergence manifest; it has held zero rows since. |
| **C4b** | station | plugin | the same for C2's `lifecycle` and `order` | **continuous** from Stage 3b | **DONE** | Same suite, same commit. `order` runs 28 of its 30 entries: `order/pinorder` and `order/pin@2` are skipped, since station pins one name, innermost. **`lifecycle` runs none of its 49**: all fourteen groups are skipped, because station's SDK instances have no lifecycle of plugin's kind and it cannot unload one (station's `docs/design/station-plugin-adoption.md` §3.4). The suite fails on a group that is neither mapped nor skipped, so a group added here cannot go unrun unnoticed. Whole suite: `144 pass, 0 pinned divergences, 128 skipped`, in station CI run 43023139038 (2026-11-11, plugin `8605cdc`) and again in run 49608262055 on station `main` at `216eaa9` (2026-12-15, plugin `2202a61`). |


## What each row is actually for

**C1 is the tightest, and it is the one that goes wrong quietly.**
Station's Stage 1 lands the ref grammar and Stage 2 lands the identity
change. If `ref` arrives after Stage 2, station has already written ref
parsing and the corpus becomes a **retrofit audit rather than a
contract** — it will be read to confirm what was built instead of to
constrain it. Both sections are pure data (§15.3), so the files *are*
the deliverable: this is cheap for plugin, and only cheap if it is
early. That is why C1 is owed before P1's own exit rather than at it.

**C2 cannot ship as corpus files alone.** `lifecycle` and `order` are
driver sections (§15.3), so a port cannot run them without the command
vocabulary they are written against. Adding either without the
`DOCS.md` contract in the same change produces a suite no port but the
canonical can implement.

**C3 is what stops P3 being a thought experiment.** Plugin's extraction
bar is station's own integration test — twenty-plus declared instances
with none constructed at `open()`, two instances of one api with
distinct placeholders, and a fleet-wide feature default reaching an
instance that never mentions it. The last of those is Stage **3b**
work, which is why P3 gates on 3b and not on Stage 3.

**C4 is the one nothing forces.** It is split because its two halves
become runnable at different moments, but the real point is that
**nothing fails when a team stops running another repo's corpus.** The
mitigation is not diligence: it is making plugin's corpus part of
station's own CI from Stage 2, so drift is red rather than unnoticed.
That wiring has been in station's CI since 2026-08-24, and it is
required there, not optional: the `typescript` lane sets
`STATION_REQUIRE_C4`, and a missing plugin checkout fails it. Only the
`typescript` port runs C4.

**What C4 proves has changed since it landed.** Station's owner ruled
on 2026-11-11 that station takes this library as a dependency
(station `D-2026-11-11-4`, worked as station's W8). Since W8.2
(voxgig/station#120, merged 2026-12-02) and W8.7 (voxgig/station#168,
2026-12-15), station's `typescript` port takes its ref grammar, feature
order and option ladder from `@voxgig/plugin`, so C4 now asks whether
station drives the library correctly rather than whether a second
implementation agrees with it. Its skip manifest did not change.
Station's CI still checks out plugin's `main` unpinned; station's
`docs/plan/patch/plugin-ci-pin.patch`, waiting on `main` for an owner
to apply, pins the checkout to `typescript/v0.3.0`, the release the
port installs.


## Standing note

The build-natively decision — station implements plugin's semantics in
its own ports rather than depending on the library — is what made these
four the entire contract, and the only thing preventing the drift that
decision bought. All four are now `DONE`.

That decision has since been reversed. Station takes the library as a
dependency, port by port and canonical first (station
`D-2026-11-11-4`, workstream W8; register item 5.2). `typescript` and
`go` have crossed (W8.2, W8.7 and W8.3). A port on the library shares
its code instead of copying its semantics, so there C4 checks station's
adapters around it. The ports still on native code are where drift can
hide, and none of them runs C4: only `typescript` does.
