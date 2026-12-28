# Status — where the next session starts

Live snapshot, **2026-09-16**, with what it says about station (C4,
item 5.2 and what P3.1 now is) corrected on **2026-12-15**. The register in
[`progress.md`](progress.md) is the per-item authority,
[`contracts.md`](contracts.md) tracks what is owed across repos, and
[`handover.md`](handover.md) is the durable record. This file says what
is in flight *right now*, what is blocked on a human, and what to pick
up first.

**Update it at the end of a session, or delete it once it goes stale —
a wrong status file is worse than none.**


## In flight

**Nothing. P6 is complete — six of six — and no port work remains on
the plan.** `c`, `cpp`, `ocaml`, `haskell`, `zig` and `lean` all landed,
so **twenty-three implementations pass all 591 corpus entries** and
`make check` runs every one of them.

**The six tier-4 ports are deliberately not one port six times**, and
that is the finding worth carrying: §10.3's "tier-4" describes the
LOADER, not the language. It says nothing about whether a language has
closures, exceptions or a garbage collector — and those three are what a
port actually costs.

| | closures | exceptions | GC | shape |
|---|---|---|---|---|
| `c` | no | no | no | arena + `setjmp`/`longjmp` + `volatile` |
| `cpp` | yes | yes | yes | `shared_ptr`, `throw`, `std::function` |
| `ocaml` | yes | yes | yes | like `cpp`; mutable Value, forced by `refill` |
| `haskell` | yes | yes | yes | everything raising is `IO`; refs on the instance |
| `zig` | no | no | no | arena + error unions; payload beside the error |
| `lean` | yes | yes | yes | `ExceptT`; **an explicit instance api** |

**Two languages refused the shape outright**, which is the part to read
before adding any port:

- **zig's errors carry no payload.** `types.fail` parks a `PluginError`
  and returns `error.Plugin`; every handler calls `take()` as its FIRST
  act, because `pending` holds one error and a handler that calls
  something fallible before reading it gets the second error's payload
  with the first error's control flow.
- **Lean's kernel rejects the definition↔instance cycle** every other
  port takes for granted — `non positive occurrence of the datatypes
  being declared`. So the instance api became an explicit record of
  closures, which is what §6 says a plugin may touch anyway. Lean made
  explicit what the others leave implicit in a pointer.

**Four things the corpus caught** across the six: `point/bail#null-declines`
wants PRESENCE not non-null; `resource/scope#difference` wants an
early-release handle; `cpp` inherited `c`'s POSIX-ERE dialect for the
corpus `match` regexes, which are JavaScript literals (glibc tolerates
`\/`, libstdc++ does not); and a bad number must be a REPORTED error,
not a crash, or §9.5's parse-or-string fallback cannot catch it.

**And three it could not**, each a checker or a copy rather than a
behaviour:

1. **`check_probes.py` had no `c` row**, so `make probes` reported `c`
   green without opening a file in `c/test`.
2. **The `provider` probe carried a dead capability record** in `c`,
   `cpp` and `ocaml` — synthesized from three keys the canonical does
   not read and no entry sets, then dropped. Writing it in Haskell the
   natural reading was to REGISTER it, which would have been a real
   divergence. *Check the canonical, not the nearest port.*
3. **Lake builds only what a target's import graph reaches**, so
   fifteen Lean modules sat "green" while every one had a syntax error
   — they were never compiled. Both libraries are now
   `@[default_target]`, `roots` names every module, and
   `src/Plugin.lean` imports the lot.

handover.md §19 has all of it.

**P5's fourteen tier-3 ports are complete.** Twelve landed in an earlier
session — `php`, `perl`, `rust`, `java`, `lua`, `csharp`, `elixir`,
`clojure`, `dart`, `kotlin`, `swift`, `scala` — joining `javascript` and
`ruby`.

They found **nothing further wrong with the canonical**, which is the
result a settled contract should produce. What they found instead is
**three places two implementations could disagree and the corpus would
not notice** — the same three in every language, mutation-tested
independently. **All three are now closed:**

1. ~~Shape validation at catalog REGISTRATION is pinned by nothing.~~
   **CLOSED** — `declare/shape` (7 entries) and `declare/register` (3).
   Nothing carried a `shape` because the driver's `define` command was a
   **no-op in all seventeen ports**, so `catalog.add`'s check was
   unreachable by construction; `define` is now implemented everywhere,
   all three of its documented keys live. Closing it uncovered a
   canonical bug — **`apply` dropped a first-time instance's options
   entirely** — now fixed in the eight ports that had it and pinned by
   three new `apply/idempotent` entries.
2. ~~`providersof` comparing refs uncanonicalized.~~ **CLOSED** —
   `depend/byref` (5 entries). Wider than its name: the whole
   ref-satisfaction branch was dead code (`if (false)` passed all 552
   entries) and the rule lived only in a comment in the canonical's
   source. **Design §11.1 now states it.**
3. ~~Whether `nest` counts the inner host as an open resource.~~
   **CLOSED** — `nest/open` (4 entries). It counts nothing: the scope
   entry is a teardown, not an acquisition, and the inner host keeps its
   own counter.

Gaps 2 and 3 needed **no port change** — all seventeen already agreed,
which is what a coverage gap rather than a divergence looks like.

handover.md §18 has all of it, plus a fourth that is a SCALE gap rather
than a coverage one (dart's unstable sort above 32 elements), the two
port-side bugs the corpus DID catch, and two non-mutations recorded so
nobody re-derives them.

**All three are done.** See §18 for what the sizing got wrong in both
directions — and for why a gap's *name* can be narrower than the gap,
which is what gap 2 turned out to be.

Merged since this section last named a tip:

**voxgig/plugin#17** — the register refresh, and the review round on it.

**voxgig/plugin#15** — P3.2 (the sdkgen bridge), **P4 complete** (the go
and python ports) and **P5's first two** (javascript, ruby) — merged as
`153c878`. Five implementations pass all 19 corpus sections.

**voxgig/station#9** — Stages 2, 3 and 3b, 11/11 CI ports green — merged
as `f7656aa`, review follow-ups merged in voxgig/station#10. **C3 is
discharged.**

plugin `main` is **`9ffe3f9`**; station `main` is **`dcfdd0a`**, which is
**95 commits past the `2036cd6` this section used to name** — the npm and
OIDC release work plus voxgig/station#15, #16 and #17 all landed in
between. C1 and C2 were discharged by voxgig/plugin#7; C3 by
voxgig/station#9.

Both tips were re-read from the repositories when this was written.
Neither is carried forward from what this file previously said, which is
how it came to name a station tip 95 commits out of date while asserting
nothing was in flight.


## Pick this up first

**P3.1 — the first step of station's adoption, and half done.** Item
5.2 is answered: station takes this library as a dependency, port by
port and canonical first (station `D-2026-11-11-4`, workstream W8), so
P3.1 is no longer a proof for later. Station's W8.1 ran its ref, config
and order half: plugin's ref grammar, order resolver and option ladder
replaced station's own in the `typescript` port with every suite
unchanged (voxgig/station#118). W8.2 and W8.7 merged that in
`typescript`, and W8.3 in `go`. What is left is the other half: run
`FeatureHost` against a generated SDK, which item 3.2 handed to 3.1
and nothing in station exercises.

**P3.1 is the only track left with work in it.** Every port on the plan
exists and passes; see above.

**If a new port is ever added**, the toolchain notes are worth keeping:
gcc/g++ 15.2.0 ship in the 26.04 image; **ghc 9.10.3 and ocaml 5.4.0
come from apt** (24.04's were 9.4.7 and 4.14.1, and both ports build
under either); **zig 0.13.0 from a ziglang.org tarball**; **lean 4.32.1
from a pinned GitHub *release asset*** — release assets download fine
through the proxy, while `api.github.com` answers 403, so a
version-discovery call fails where the asset URL does not. Read the six
tier-4 ports' own `AGENTS.md` files first: between them they say what a
port has to decide, and each names the thing its language would not
let it do.

**Read [`handover.md`](handover.md) §13 first if you are porting.** All
six defects the pair found were of two kinds — a rule the design states
that no entry can distinguish, and a code path no entry enters. Expect
more, and fix them in the canonical: §18's P4 exit says so in those
words and does not stop applying at P5.

Copy `go/`'s or `python/`'s layout: library and driver split, all four
Makefile targets real, and a coverage test asserting every corpus
section is dispatched.

**§11 is complete** (P3b): 11.1 ranking and 11.2 versions from P2, 11.3
from voxgig/plugin#13, and 11.4's `resolve()` already carried all four
`Why` kinds. Nothing else in plugin is unblocked before P3.

**Station's remaining tail**, for anyone with capacity: the rest of
Stage 4 (#9 landed the feature-model half) and Stage 5's tail. All
eleven CI ports crossed the `plugin` -> `sdk` rename in #9; what
remains is the declarative front door in the ten non-TypeScript CI
ports (`validateConfig`, `instanceRef` and `feature.ts` are
TypeScript-only for now), plus the **five** toolchain-gated ports —
lua, dart, elixir, csharp, swift — still on the old `plugin` grammar.
The corpus carries both grammars until those five cross; see station
`spec/README.md`.


## Blocked on a human

**Two decisions**, not the implementer's to make, each with a row in [`progress.md`](progress.md) — this
table is the summary, that file is the authority. Neither blocks P1.

| Decision | Register row | Gates |
|---|---|---|
| **Does sdkgen adopt plugin?** (§17.2) | 6.2 | Nested hosts natively, `transport`'s deletion, the seventeen-model change. Uncommitted. If it never adopts, station is a sixteen-language library carrying a generic abstraction for a single consumer — the risk that invalidates the plan rather than delaying it. |
| **Pin an environment value that is not JSON, and mend eight ports?** (§9.5) | 6.14 | `apply_env` keeps a value that is not JSON as text. java, csharp, kotlin, scala, clojure, swift, lua and elixir read `01` there as the number 1, as rust did until 6.13, and no corpus entry says otherwise. Pinning it means mending those eight in the same change, with ocaml and zig unmeasured. Added 2026-12-25. |


## Recently settled

- **Station takes the library as a dependency** (register 5.2). Its
  owner ruled so on 2026-11-11, against station's plan's recommendation
  to defer: station `D-2026-11-11-4`, worked as station's W8, which
  started with a design note (W8.1). `typescript` and `go` now run on
  the library. It makes P3.1 the first step of the adoption, above.

- **C4 is discharged, and has been since 2026-08-24.** Station's
  `typescript/test/c4-plugin.test.ts` runs plugin's `ref`, `config`,
  `lifecycle` and `order` sections in station's CI (voxgig/station#11),
  and reports `144 pass, 0 pinned divergences, 128 skipped`. All 49
  `lifecycle` entries are among the skipped, since station's instances
  have no lifecycle of plugin's kind. See
  [`contracts.md`](contracts.md).

- **"Can a plugin expose a programmatic API?" is answered, and the
  answer needed no code.** It is §11's exports: `inst.export(key, value)`
  in `define`, `host.exports('<ref>/<key>')` to read it back, and the
  unqualified alias so a library can offer a one-line accessor that works
  whether the instance is tagged or not. The mechanism was documented for
  plugin-to-plugin use and the application-facing half was not written
  down, so DOCS.md §2 now carries **Expose a programmatic API**, including
  when to export and when to provide a capability instead. The asker was
  sekreto, whose mini vault publishes `provider` for the chain and `vault`
  for the application from one `define`.

- **Three gaps found while writing that**, all recorded rather than
  closed, because each is a 23-port change set and this was a
  documentation change. Row **6.8**: `resolveexport` splits at the first
  `/`, so a scoped definition name (`@acme/store`, which §4 permits and
  `resolvecandidates` handles) has no spelling for its exports. Row
  **6.9**: §11.1 says `inst.capability(name)` returns the bound provider
  and the canonical instance api had no such method. And row **6.7**: no
  `export` entry read a SECOND key off one instance. **All three are now
  closed.** 6.9 was implemented rather than struck, because the host
  cannot answer the question it asks: `host.capability` ranks the live
  providers, and reluctant rebinding (§11.4) means an instance keeps a
  provider a newcomer outranks. It answers with a REF, so a capability
  still carries no callable value and the API still travels as an
  export.

- **Both of those were measured, and both measurements corrected the
  entry that prompted them.** Mutation is the only way to find out
  whether an addition is pinned, and twice now the first draft of a
  group was not. 6.9's first four entries left `host.capability(name)[0]`
  — the exact thing `inst.capability` exists to not be — passing the
  whole suite, and a lookup that never reads the name passing it too;
  the six entries that close them are in the register. And 6.7's
  first description was overstated: a port that ignored the key outright
  was already caught by the absent-key entry, because ignoring the key
  makes a missing key present. What nothing could distinguish is a lookup
  that checks the key is present and then answers with the instance's
  first export. Mutated that way, the alias branch left the whole suite
  green. Measuring the gap is what corrected the claim about it.

- **The scala and kotlin ports are built under both their compilers** —
  #29 and #30 made the ports accept two major versions each, and #31
  delivered the CI job that builds the newer one, applied as `7c7e437`
  and the delivery folder removed in `f5a982e`.
  Until it landed the newer half was asserted in two Makefiles and
  checked by nothing, which is the gap `ci.yml`'s matrix comment names:
  *the gate stays green because the case is missing from it.* `patch/`
  is gone, which is what "applied" looks like — see AGENTS.md §5.

- **Does station hold Stage 5 until P4?** (register 5.3) — **moot: the
  hold expired rather than being decided.** P4 merged 2026-08-23, so
  station's remaining Stage 5 work carries no divergence risk from this
  repo's canonical and needs no decision here.
- **`active` vs `live`** — settled before P1 wrote a fixture, which was
  the point of dating it. voxgig/plugin#6. See
  [`handover.md`](handover.md) §1.
