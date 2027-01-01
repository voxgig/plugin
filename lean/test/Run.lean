import Plugin
import Driver

/-!
# The lean port's test runner

NO TEST FRAMEWORK (§16): a `main` that counts. It reports the entry count
as well as the pass, because "all pass" over zero entries is the failure
doc/plan/handover.md §4 warns about.
-/

open Plugin

/-- §15.3's `ref` section, group by group. EVERY group must have a
subject: a group the runner does not know is a group silently not run,
which is worse than a failure. -/
def refSubject (g : String) : Option Subject :=
  if g == "name" || g == "bound" then some (fun e => return .bool (checkname (e.get "in")))
  else if g == "tag" || g == "boundtag" then
    some (fun e => return .bool (checktag (e.get "in")))
  else if g == "parse" || g == "parsebad" then some (fun e => parseRef (e.get "in"))
  else if g == "format" || g == "formatbad" then
    some (fun e => do
      let args := e.get "args"
      return .str (← formatRef (args.idx 0) (args.idx 1)))
  else if g == "canon" then some (fun e => do return .str (← canonRef (e.get "in")))
  else none

-- --- version: the range grammar and the one predicate ------------------

def versionSubject (g : String) : Option Subject :=
  if g == "range" || g == "rangebad" then some (fun e => parseRange (e.get "in"))
  else if g == "satisfies" then
    some (fun e => do
      let i := e.get "in"
      return .bool (← satisfies (i.get "version") (i.get "range")))
  else none

-- --- capability: matching and the total rank ---------------------------

def capabilitySubject (g : String) : Option Subject :=
  if g == "match" || g == "nested" || g == "rank" then
    some (fun e => do
      let i := e.get "in"
      resolveCapability (i.get "req") (i.get "candidates"))
  else none

-- --- resolve: name to candidate module ids -----------------------------

def resolveSubject (g : String) : Option Subject :=
  if g == "candidates" then
    some (fun e => do
      let i := e.get "in"
      return resolveCandidates (i.get "name") (i.get "sources"))
  else if g == "from" then some (fun e => return resolveFrom (e.get "in"))
  else none

-- --- env: the lossy encoding, and its collision ------------------------

/-- Every group in `env` is one call: the section is a single pure
function over the whole input. -/
def envSubject (_ : String) : Option Subject := some (fun e => applyEnv (e.get "in"))

-- --- config: normalization and the ten-level ladder --------------------

/-- The prefix IS the dispatch: `norm*` groups normalize, `opt*` groups
resolve. A group with neither prefix gets no subject and fails loudly,
rather than being silently skipped. -/
def configSubject (g : String) : Option Subject :=
  if g.startsWith "norm" then some (fun e => normalizeConfig (e.get "in"))
  else if g.startsWith "opt" then some (fun e => resolveOptions (e.get "in"))
  else none

-- --- graph: resolved/blocked, and the explanation ----------------------

def graphSubject (g : String) : Option Subject :=
  if g == "resolve" || g == "blocked" then some (fun e => resolveGraph (e.get "in"))
  else none

-- --- the twelve DRIVER sections ----------------------------------------

/-- Every entry carries `in`, and a port needs DOCS.md §4 to run them —
the probe catalog, the command vocabulary, and the canonical observable
`{status, open, log, result}`. Corpus files alone are not enough, which
is why C2 shipped both together. -/
def driverSubject (_ : String) : Option Subject := some (fun e => drive (e.get "in"))

-- --- json: an escaped surrogate, paired or alone -----------------------

/-- JSON libraries differ on a lone half, so the corpus holds none and the
reader is asked here. -/
def surrogates (tally : IO.Ref Tally) : IO Unit := do
  let asked := [
    ("\\ud83d\\ude00", "😀"),
    ("\\ud83d", "\uFFFD"),
    ("\\ude00", "\uFFFD"),
    ("\\ud83d\\n", "\uFFFD\n"),
    ("\\ud83d\\u0041", "\uFFFDA"),
    ("\\ud83dA", "\uFFFDA"),
    ("\\ud83d\\ud83d\\ude00", "\uFFFD😀"),
    ("\\ud83d\\u00", "refused")]

  for (escaped, want) in asked do
    let text := "\"" ++ escaped ++ "\""
    let got := match Value.parse text with
      | .ok v => v.asStr
      | .error _ => "refused"
    if got != want then
      tally.modify (fun t => { t with failures := t.failures + 1 })
      IO.println ("json: " ++ text ++ " is read as " ++ got ++ ", want " ++ want)

/-- The sections driven by a direct function call. -/
def pureSections : List String :=
  ["ref", "version", "capability", "resolve", "env", "config", "graph"]

/-- The driver sections, in §15.3's order. Each entry is a command list
against a fresh host. -/
def driverSections : List String :=
  ["lifecycle", "order", "point", "export", "depend", "declare",
   "state", "resource", "nest", "trace", "apply", "error"]

/-- EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").

`runSection` already fails on a GROUP with no subject. This closes the
level above: a whole SECTION the runner never mentions is a section
silently not run, and it would pass a suite that claims all 572 entries.
Sixteen of the seventeen earlier ports carry this check; this port
shipped without it.

It also refuses a corpus with no `PLUGIN.version`, because that block is
what turns on strict entry validation in every runner and a corpus that
lost it must not silently downgrade this port's checking. -/
def coverage (cor : Value) (tally : IO.Ref Tally) : IO Unit := do
  let primary := cor.get "primary"
  let corpusMeta := cor.get "PLUGIN"
  let run := pureSections ++ driverSections
  let bad (msg : String) : IO Unit := do
    tally.modify (fun t => { t with failures := t.failures + 1 })
    IO.println ("coverage: " ++ msg)

  if (corpusMeta.get "version").asNum != 1.0 then
    bad "corpus PLUGIN.version must be 1"

  for name in primary.sortedKeys do
    if !run.contains name then
      bad ("corpus section no test runs: " ++ name)

  for name in run do
    if !primary.has name then
      bad ("tests name a section the corpus does not have: " ++ name)

  -- A floor, not a fixture: the corpus grows, and a run that suddenly
  -- covers a fraction of it is the failure worth catching.
  let t ← tally.get
  if t.entries < 400 then
    bad ("only " ++ toString t.entries
      ++ " corpus entries ran; the corpus has far more")

-- --- order: a band of NaN ----------------------------------------------

def nanJoined (list : Value) : String :=
  String.intercalate " " (list.items.map (·.asStr))

/-- `(ref, band)`, with `none` for a feature that states no band. `pos`
is the ref's place in the alphabet. -/
def nanOrder (given : List (String × Option Float)) : PluginM String := do
  let bindings := given.map (fun (r, band) =>
    let place := (r.toList.headD 'a').toNat - 'a'.toNat
    let b := (Value.vmap.set "ref" (.str r)).set "pos" (.num (Float.ofNat place))
    match band with
    | some n => b.set "order" (Value.vmap.set "band" (.num n))
    | none => b)
  return nanJoined (← resolveOrder (.list bindings) .null)

def nanPick (given : List (String × Float)) : PluginM String := do
  let bounds := given.map (fun (r, band) => ({ ref := r, point := "v", band := band } : Bound))
  let (winner, shadowed) ← rankProviders bounds false
  return (winner.map (·.ref)).getD "none" ++ " over " ++ nanJoined shadowed

def nanHost (given : List (String × Float)) (last : String) : PluginM String := do
  let host := (Value.vmap.set "do" (.str "host")).set "points"
    (Value.vmap.set "v" (Value.vmap.set "kind" (.str "provider")))
  let readies := given.map (fun (r, band) =>
    let options := (Value.vmap.set "point" (.str "v")).set "value" (.str r.toUpper)
    let ready := (Value.vmap.set "do" (.str "ready")).set "ref" (.str ("provider$" ++ r))
    ((ready.set "definition" (.str "provider")).set "options" options).set "order"
      (Value.vmap.set "band" (.num band)))
  let ask := (Value.vmap.set "do" (.str last)).set "point" (.str "v")
  let result := (← drive (.list ([host] ++ readies ++ [ask]))).get "result"
  return match result with
    | .list _ => nanJoined result
    | .str text => text
    | _ => "?"

/-- JSON cannot state NaN, so the corpus holds no band of it. -/
def nanBands (tally : IO.Ref Tally) : IO Unit := do
  let nan : Float := 0.0 / 0.0
  let first := [("a", nan), ("b", 1.0), ("c", 0.0)]
  let second := [("a", 1.0), ("b", nan), ("c", 0.0)]
  let third := [("a", nan), ("b", -1.0)]
  let asked : List (String × String × PluginM String) := [
    ("order: 1 then NaN", "a b", nanOrder [("b", some 1.0), ("a", some nan)]),
    ("order: NaN then 1", "a b", nanOrder [("a", some nan), ("b", some 1.0)]),
    ("order: NaN twice", "a b", nanOrder [("b", some nan), ("a", some nan)]),
    ("order: 1, NaN, 0", "b c a", nanOrder [("a", some 1.0), ("b", some nan), ("c", some 0.0)]),
    ("order: NaN twice and none", "a b c", nanOrder [("b", some nan), ("c", some nan), ("a", none)]),
    ("order: NaN then -1", "b a", nanOrder [("a", some nan), ("b", some (-1.0))]),
    ("pick: NaN twice", "a over b", nanPick [("b", nan), ("a", nan)]),
    ("pick: 1, NaN, 2", "b over c a", nanPick [("c", 1.0), ("a", nan), ("b", 2.0)]),
    ("pick: -1 then NaN", "a over b", nanPick [("b", -1.0), ("a", nan)]),
    ("pick: NaN then -1", "a over b", nanPick [("a", nan), ("b", -1.0)]),
    ("host NaN, 1, 0: order", "provider$a provider$c provider$b", nanHost first "order"),
    ("host NaN, 1, 0: provider", "B", nanHost first "provider"),
    ("host NaN, 1, 0: shadowed", "provider$a provider$c", nanHost first "shadowed"),
    ("host 1, NaN, 0: order", "provider$b provider$c provider$a", nanHost second "order"),
    ("host 1, NaN, 0: provider", "A", nanHost second "provider"),
    ("host 1, NaN, 0: shadowed", "provider$b provider$c", nanHost second "shadowed"),
    ("host NaN, -1: order", "provider$b provider$a", nanHost third "order"),
    ("host NaN, -1: provider", "A", nanHost third "provider"),
    ("host NaN, -1: shadowed", "provider$b", nanHost third "shadowed")]

  for (name, want, run) in asked do
    let outcome ← run.run
    let got := match outcome with
      | .ok s => s
      | .error e => "raised " ++ e.code
    if got != want then
      tally.modify (fun t => { t with failures := t.failures + 1 })
      IO.println ("nan band: " ++ name ++ ": got " ++ got ++ ", want " ++ want)

-- --- capability: a priority JSON cannot state -------------------------

/-- `(ref, pos, priority)`, with `none` for a provider that states
none. -/
def priRank (given : List (String × Nat × Option Float)) : PluginM String := do
  let candidates := given.map (fun (r, pos, priority) =>
    let named := Value.vmap.set "name" (.str "s")
    let provides := match priority with
      | some n => named.set "priority" (.num n)
      | none => named
    ((Value.vmap.set "ref" (.str r)).set "pos" (.num (Float.ofNat pos))).set "provides" provides)
  let ranked ← resolveCapability (Value.vmap.set "name" (.str "s")) (.list candidates)
  return String.intercalate " " (ranked.items.map (fun c => (c.get "ref").asStr))

/-- One place put into a list already in order, after every place whose
key is no greater. -/
def priInsert (key : Nat → Int) (one : Nat) : List Nat → List Nat
  | [] => [one]
  | x :: rest => if key x ≤ key one then x :: priInsert key one rest else one :: x :: rest

/-- Every step-th priority is NaN, in a list long enough for any sort.
The want is worked out here, NaN as 0 and then by place, and the mark
is the same sum in every port. -/
def priLong (count step : Nat) : PluginM String := do
  let nan : Float := 0.0 / 0.0
  let key : Nat → Int := fun i => if i % step == 0 then 0 else Int.ofNat ((i * 13) % 40) - 20
  let all := List.range count
  let want := all.foldl (fun sorted i => priInsert key i sorted) []
  let mark := (want.zip all).foldl (fun sum (pos, place) => sum + (place + 1) * pos) 0
  let got ← priRank (all.map (fun i =>
    ("r" ++ toString i, i, some (if i % step == 0 then nan else Float.ofInt (key i)))))
  let refs := String.intercalate " " (want.map (fun i => "r" ++ toString i))
  return (if got == refs then "true " else "false ") ++ toString mark

/-- The corpus holds none of these. -/
def priorities (tally : IO.Ref Tally) : IO Unit := do
  let nan : Float := 0.0 / 0.0
  let inf : Float := 1.0 / 0.0
  let asked : List (String × String × PluginM String) := [
    ("NaN then -1", "b a", priRank [("a", 0, some nan), ("b", 1, some (-1.0))]),
    ("NaN then 1", "a b", priRank [("a", 0, some nan), ("b", 1, some 1.0)]),
    ("1 then NaN", "b a", priRank [("a", 0, some 1.0), ("b", 1, some nan)]),
    ("-1 then NaN", "a b", priRank [("a", 0, some (-1.0)), ("b", 1, some nan)]),
    ("NaN twice", "a b", priRank [("b", 1, some nan), ("a", 0, some nan)]),
    ("NaN and none", "a b", priRank [("b", 1, some nan), ("a", 0, none)]),
    ("none and NaN", "a b", priRank [("b", 1, none), ("a", 0, some nan)]),
    ("1, NaN, -1", "c b a", priRank [("a", 0, some 1.0), ("b", 1, some nan), ("c", 2, some (-1.0))]),
    ("infinite then 1e308", "b a", priRank [("a", 0, some inf), ("b", 1, some 1e308)]),
    ("1e308 then infinite", "a b", priRank [("a", 0, some 1e308), ("b", 1, some inf)]),
    ("-1e308 then -infinite", "b a", priRank [("a", 0, some (-1e308)), ("b", 1, some (-inf))]),
    ("-infinite then -1e308", "a b", priRank [("a", 0, some (-inf)), ("b", 1, some (-1e308))]),
    ("infinite twice", "a b", priRank [("b", 1, some inf), ("a", 0, some inf)]),
    ("-infinite twice", "a b", priRank [("b", 1, some (-inf)), ("a", 0, some (-inf))]),
    ("infinite then -infinite", "b a", priRank [("a", 0, some inf), ("b", 1, some (-inf))]),
    ("-infinite then infinite", "a b", priRank [("a", 0, some (-inf)), ("b", 1, some inf)]),
    ("0 then -0", "a b", priRank [("b", 1, some (-0.0)), ("a", 0, some 0.0)]),
    ("-0 then 0", "a b", priRank [("b", 1, some 0.0), ("a", 0, some (-0.0))]),
    ("-0 among fractions", "d b c a",
      priRank [("a", 0, some 0.5), ("b", 1, some (-0.0)), ("c", 2, some 0.0), ("d", 3, some (-0.5))]),
    ("96, every third NaN", "true 250013", priLong 96 3),
    ("40, every third NaN", "true 14902", priLong 40 3),
    ("128, every second NaN", "true 563670", priLong 128 2),
    ("200, every fifth NaN", "true 2007400", priLong 200 5)]

  for (name, want, run) in asked do
    let outcome ← run.run
    let got := match outcome with
      | .ok s => s
      | .error e => "raised " ++ e.code
    if got != want then
      tally.modify (fun t => { t with failures := t.failures + 1 })
      IO.println ("priority: " ++ name ++ ": got " ++ got ++ ", want " ++ want)

/-- The message `resolveOptions` refuses a shape with, or `no error`. -/
def numRefused (directive : Value) : IO String := do
  let shape := Value.vmap.set "m" (Value.vmap.set "$MERGE" directive)
  let outcome ← (resolveOptions ((Value.vmap.set "ref" (.str "r")).set "shape" shape)).run
  return match outcome with
    | .ok _ => "no error"
    | .error e => e.message

def numWritten (tally : IO.Ref Tally) (given : Value) (want : String) : IO Unit := do
  let miss (why : String) : IO Unit := do
    tally.modify (fun t => { t with failures := t.failures + 1 })
    IO.println ("number: " ++ want ++ why)
  let got := Value.json given
  if got != want then miss (" is written as " ++ got)
  let detail := formatError "x" "t" (details1 "match" given)
  if detail != "plugin/x: t [match=" ++ want ++ "]" then miss (" in a detail: " ++ detail)
  let message ← numRefused given
  if !message.startsWith ("plugin/plugin_shape_invalid: invalid $MERGE directive at m: " ++ want ++ " [") then
    miss (" in a message: " ++ message)

def numCheck (tally : IO.Ref Tally) (given : Float) (want : String) : IO Unit := do
  numWritten tally (.num given) want
  let message ← numRefused (Value.vmap.set "deep" (.num given))
  if message != "no error"
      && !message.startsWith ("plugin/plugin_shape_invalid: invalid $MERGE deep at m: " ++ want ++ " [") then
    tally.modify (fun t => { t with failures := t.failures + 1 })
    IO.println ("number: " ++ want ++ " as a depth: " ++ message)

/-- A number is written as `JSON.stringify` writes it. The corpus cannot
state NaN, an infinity or negative zero, so they are tried here. -/
def numbers (tally : IO.Ref Tally) : IO Unit := do
  let nan : Float := 0.0 / 0.0
  let inf : Float := 1.0 / 0.0
  let tiny : Float := 5e-324
  let cases : List (Float × String) := [
    (nan, "null"), (inf, "null"), (0.0, "0"), (-0.0, "0"),
    (9007199254740992.0, "9007199254740992"), (9007199254740994.0, "9007199254740994"),
    (9223372036854775808.0, "9223372036854776000"),
    (18446744073709551616.0, "18446744073709552000"),
    (1e21, "1e+21"), (1e-7, "1e-7"), (tiny, "5e-324"),
    (1.7976931348623157e308, "1.7976931348623157e+308"),
    (1e20, "100000000000000000000"), (1e300, "1e+300"), (1e-6, "0.000001"),
    (0.30000000000000004, "0.30000000000000004"), (1.5, "1.5"), (100.0, "100"),
    (123456789012345680000.0, "123456789012345680000"), (1e16, "10000000000000000"),
    (999999999999999900000.0, "999999999999999900000"), (1e22, "1e+22"), (1e23, "1e+23"),
    (1.5e-10, "1.5e-10"), (4.35, "4.35"), (0.000001234, "0.000001234"),
    (1.2345e-7, "1.2345e-7"), (3.0 * tiny, "1.5e-323"),
    (2.2250738585072014e-308, "2.2250738585072014e-308"), (0.1, "0.1"),
    (1.0 / 3.0, "0.3333333333333333"), (5e-7, "5e-7"), (12345.678, "12345.678")]
  for (value, text) in cases do
    numCheck tally value text
    numCheck tally (-value) (if text == "null" || text == "0" then text else "-" ++ text)

  let held := (Value.vmap.set "b" (.num (-0.0))).set "a" (.list [.num inf, .num 9007199254740992.0])
  numWritten tally
    (.list [.num 1e300, .num (-1e300), .num 2.0, .num 0.5, .num (-0.0), .num nan, held])
    "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]"

def main : IO Unit := do
  let cor ← loadCorpus
  let tally ← IO.mkRef ({} : Tally)

  runSection cor tally "ref" refSubject
  runSection cor tally "version" versionSubject
  runSection cor tally "capability" capabilitySubject
  runSection cor tally "resolve" resolveSubject
  runSection cor tally "env" envSubject
  runSection cor tally "config" configSubject
  runSection cor tally "graph" graphSubject
  surrogates tally

  for s in driverSections do
    runSection cor tally s driverSubject

  coverage cor tally
  nanBands tally
  priorities tally
  numbers tally

  let t ← tally.get
  if t.entries == 0 then
    IO.println "lean: no corpus entries ran"
    IO.Process.exit 1
  if t.failures > 0 then
    IO.println ("\nlean: " ++ toString t.failures ++ " failure(s) of "
      ++ toString t.entries ++ " entries")
    IO.Process.exit 1
  IO.println ("lean: " ++ toString t.entries ++ " corpus entries, all pass")
