/// Cases the corpus cannot hold: what JSON cannot state, and what only this
/// port has.
module Voxgig.Plugin.Test.Own

open System
open System.Collections.Generic
open System.Globalization
open System.Runtime.CompilerServices
open System.Threading
open Voxgig.Plugin
open Voxgig.Plugin.Test.Corpus

let private equal (want: 'a) (got: 'a) : unit =
    if want <> got then
        failwithf "expected %A, got %A" want got

let private identical (want: obj) (got: obj) : unit =
    if not (Object.ReferenceEquals(want, got)) then
        failwithf "expected the same object as %A, got %A" want got

/// The error a call raises.
let private raised (call: unit -> 'a) : exn =
    let outcome =
        try
            call () |> ignore
            None
        with err ->
            Some err

    match outcome with
    | Some err -> err
    | None -> failwith "expected a raise"

let private refusal (call: unit -> 'a) : PluginError =
    match raised call with
    | :? PluginError as err -> err
    | err -> failwithf "expected a PluginError, got %s: %s" (err.GetType().Name) err.Message

let private refused (code: string) (call: unit -> 'a) : unit = equal code (refusal call).Code

let private table (entries: (string * obj) list) : Dictionary<string, obj> =
    Dictionary(dict entries)

let private words (refs: string list) : string = String.concat " " refs

/// The refs an error lists.
let private listed (key: string) (err: PluginError) : string =
    words [ for ref in items err.Details key -> string ref ]

/// 2, in every number type.
let private TWOS: obj list =
    [ 2.0; 2.0f; 2M; 2; 2L; 2s; 2y; 2u; 2UL; 2us; 2uy ]

let private ordered (bindings: (string * int * obj) list) : string =
    let binding (ref, pos, band) =
        { Binding.Ref = ref
          Pos = pos
          Order = table [ "band", band ] }

    words (Plugin.resolveorder (List.map binding bindings) Map.empty)

let private node (ref: string) (provides: obj list) (requires: obj list) : Node =
    { Ref = ref
      Pos = 0
      Provides = provides
      Requires = requires }

/// Why the one node that stays unresolved does.
let private why (nodes: Node list) : Why =
    match (Plugin.resolvegraph nodes).Blocked with
    | [ blocked ] -> blocked.Why
    | blocked -> failwithf "expected one blocked node, got %A" blocked

let private bound (ref: string) : Bound =
    { Ref = ref
      Point = "v"
      Fn = (fun _ _ -> null)
      Band = 0.0 }

let private picked (bindings: (string * double) list) : string =
    let picked =
        Plugin.provider [ for ref, band in bindings -> { bound ref with Band = band } ] PointSpec.Provider

    picked.Winner.Value.Ref + " over " + words picked.Shadowed

let private ranked (provided: (string * obj) list list) : string =
    let candidate ref (entries: (string * obj) list) =
        { Candidate.Ref = ref
          Pos = 0
          Provides = table (("name", box "s") :: entries) }

    Plugin.resolvecapability (table [ "name", "s" ]) (List.map2 candidate [ "a"; "b" ] provided)
    |> List.map _.Ref
    |> words

/// Candidates of no version, each with its position and its priority.
let private placed (given: (string * int * obj) list) : string =
    let candidate (ref, pos, priority) =
        { Candidate.Ref = ref
          Pos = pos
          Provides = table [ "name", "s"; "priority", priority ] }

    Plugin.resolvecapability (table [ "name", "s" ]) (List.map candidate given)
    |> List.map _.Ref
    |> words

/// The exact value of a finite double, as a numerator and a denominator.
let private exact (value: double) : bigint * bigint =
    let bits = BitConverter.DoubleToInt64Bits value
    let exponent = int ((bits >>> 52) &&& 0x7FFL)
    let digits = bigint (bits &&& 0xFFFFFFFFFFFFFL) + (if 0 = exponent then 0I else 1I <<< 52)
    let power = max exponent 1 - 1075
    let signed = if bits < 0L then -digits else digits
    if power < 0 then signed, 1I <<< -power else signed <<< power, 1I

/// Whether no other double is as near to num / den, or only an odd one.
let private isnearest (num: bigint) (den: bigint) (value: double) : bool =
    let miss (at: double) =
        let top, bottom = exact at
        abs (num * bottom - top * den), bottom

    let own, bottom = miss value
    let iseven = 0L = (BitConverter.DoubleToInt64Bits value &&& 1L)

    [ Math.BitDecrement value; Math.BitIncrement value ]
    |> List.forall (fun other ->
        let theirs, under = miss other
        let order = compare (own * under) (theirs * bottom)
        order < 0 || (0 = order && iseven))

let private plugin (name: string) (define: Instance -> unit) : Definition =
    { Definition.Named name with
        Define = define }

let private store (name: string) (version: string) : Definition =
    plugin name (fun inst -> inst.Provides(table [ "name", "store"; "version", version ]))

let private requires (names: string) : Dictionary<string, obj> =
    table [ "requires", Json.list [ for name in names.Split ' ' -> box name ] ]

let private settings (definitions: Definition list) : HostOptions =
    { HostOptions.Default with
        Catalog = Some(Catalog definitions)
        Points = Map [ "p", PointSpec.Hook; "c", PointSpec.Chain; "v", PointSpec.Provider ] }

let private hostof (definitions: Definition list) : Host = Host(settings definitions)

let private log (host: Host) : string = words (host.Observable().Log)

/// A host with one instance for each band.
let private banded (bands: (string * double) list) : Host =
    let host = hostof [ plugin "a" (fun inst -> inst.Bind("v", fun _ _ -> inst.Tag)) ]

    for tag, band in bands do
        host.Load("a$" + tag, order = table [ "band", band ]) |> ignore
        host.Activate("a$" + tag) |> ignore

    host

/// Halves of a pair, which a literal cannot hold alone.
let private high, private low = string '\ud83d', string '\ude00'

let private nested (levels: int) (around: obj -> obj) : obj =
    Seq.fold (fun below _ -> around below) null (seq { 1..levels })

/// Deeper than any stack.
let private deeplist, private deepmap =
    nested 400_000 (fun below -> Json.list [ below ]), nested 200_000 (fun below -> table [ "a", below ])

/// Whether a call fits into a stack of that many kilobytes. One that
/// overflows it ends the process.
let private fits (kilobytes: int) (call: unit -> unit) : bool =
    let outcome: exn option ref = ref None

    let attempt () =
        try
            call ()
        with err ->
            outcome.Value <- Some err

    let thread = Thread(attempt, kilobytes * 1024)
    thread.Start()
    thread.Join()

    match outcome.Value with
    | None -> true
    | Some(:? InsufficientExecutionStackException) -> false
    | Some err -> raise err

let private within (culture: string) (call: unit -> unit) : unit =
    let saved = CultureInfo.CurrentCulture
    CultureInfo.CurrentCulture <- CultureInfo culture

    try
        call ()
    finally
        CultureInfo.CurrentCulture <- saved

let private values: (string * (unit -> unit)) list =
    [ "a band is any number type",
      fun () ->
          for two in TWOS do
              equal "b a" (ordered [ "a", 0, two; "b", 1, 1.0 ])

      "a band of NaN is no band",
      fun () ->
          equal "a b" (ordered [ "b", 1, 1.0; "a", 0, nan ])
          equal "a b" (ordered [ "b", 1, nan; "a", 0, nan ])
          equal "b c a" (ordered [ "a", 0, 1.0; "b", 1, nan; "c", 2, 0.0 ])
          equal "a b c" (ordered [ "b", 1, nan; "c", 2, nan; "a", 0, null ])
          equal "b a" (ordered [ "a", 0, nan; "b", 1, -1.0 ])
          equal "a over b" (picked [ "b", nan; "a", nan ])
          equal "b over c a" (picked [ "c", 1.0; "a", nan; "b", 2.0 ])
          equal "a over b" (picked [ "b", -1.0; "a", nan ])

      "a band of NaN in a host",
      fun () ->
          for bands, order, winner, shadowed in
              [ [ "a", nan; "b", 1.0; "c", 0.0 ], "a$a a$c a$b", "b", "a$a a$c"
                [ "a", 1.0; "b", nan; "c", 0.0 ], "a$b a$c a$a", "a", "a$b a$c"
                [ "a", nan; "b", -1.0 ], "a$b a$a", "a", "a$b" ] do
              let host = banded bands
              equal order (words (host.Order "v"))
              equal (box winner) (host.Provider "v")
              equal shadowed (words (host.Shadowed "v"))

      "a band of NaN among many",
      fun () ->
          let given = [ for pos in 0..95 -> sprintf "f%02d" pos, pos, (if 0 = pos % 3 then nan else double (pos * 13 % 5)) ]

          let rising =
              [ for band in 0.0 .. 4.0 do
                    for ref, _, own in given do
                        if band = (if Double.IsNaN own then 0.0 else own) then
                            band, ref ]

          equal (words (List.map snd rising)) (ordered [ for ref, pos, band in given -> ref, pos, band ])

          match rising |> List.sortBy (fst >> (~-)) |> List.map snd with
          | winner :: shadowed ->
              equal (winner + " over " + words shadowed) (picked [ for ref, _, band in given -> ref, band ])
          | [] -> ()

      "a number to match is any number type",
      fun () ->
          let matches (want: obj) (found: obj) =
              Plugin.matches
                  (table [ "name", "a"; "match", table [ "size", want ] ])
                  (table [ "name", "a"; "attrs", table [ "size", found ] ])

          for two in TWOS do
              equal true (matches two 2.0)
              equal false (matches two 3.0)

          equal true (matches 0.1f 0.10000000149011612)
          equal true (matches 9223372036854776833UL 9223372036854777856.0)
          equal true (matches -997136168279649383.6509016755M -9.971361682796494e17)
          equal false (matches nan nan)

      "a map is matched in part, and a list whole",
      fun () ->
          for want, attrs, answer in
              [ """{ "m": { "x": 1 } }""", """{ "m": { "x": 1, "y": 2 } }""", true
                """{ "m": { "x": 1, "y": 3 } }""", """{ "m": { "x": 1, "y": 2 } }""", false
                """{ "m": {} }""", """{ "m": { "x": 1 } }""", true
                """{ "m": [1] }""", """{ "m": [1, 2] }""", false
                """{ "01": 1 }""", "[5, 1]", false
                "[1]", "[1, 2]", true
                "[1]", "[]", false ] do
              equal
                  (want, attrs, answer)
                  (want,
                   attrs,
                   Plugin.matches
                       (table [ "name", "a"; "match", json want ])
                       (table [ "name", "a"; "attrs", json attrs ]))

      "a version or a priority that is no number ranks as 0",
      fun () ->
          equal "a b" (ranked [ [ "version", "0" ]; [ "version", "NaN" ] ])
          equal "a b" (ranked [ [ "version", "1" ]; [ "version", "1"; "priority", nan ] ])
          equal "b a" (ranked [ [ "version", "1"; "priority", nan ]; [ "version", "1"; "priority", -1 ] ])
          equal "a b" (ranked [ []; [ "version", null ] ])
          equal "b a" (ranked [ [ "version", null ]; [ "version", "0" ] ])

      "a priority is read as a band is",
      fun () ->
          for two in TWOS do
              equal "c b a" (placed [ "a", 0, 3.0; "b", 1, two; "c", 2, 1.0 ])

          for none in [ null; box nan; nanf; "5"; true; json "[5]"; json """{ "a": 5 }"""; 5I ] do
              equal "d b c a" (placed [ "a", 0, 0.5; "b", 1, none; "c", 2, -0.0; "d", 3, -0.5 ])

          for first, last in
              [ box 1e308, box infinity
                -infinity, -1e308
                -infinity, infinity
                null, 0.5M
                -0.1M, null ] do
              equal "a b" (placed [ "b", 0, last; "a", 1, first ])

          for one, other in
              [ box infinity, box infinity
                0.0, -0.0
                9007199254740992L, 9007199254740993L
                UInt64.MaxValue, 18446744073709551616.0
                Decimal.MaxValue, 7.922816251426434e28 ] do
              equal "a b" (placed [ "b", 1, one; "a", 0, other ])
              equal "a b" (placed [ "b", 1, other; "a", 0, one ])

      "a priority of NaN among many",
      fun () ->
          for count, step in [ 96, 3; 40, 3; 128, 2; 200, 5 ] do
              let own pos = if 0 = pos % step then 0 else pos * 13 % 40 - 20
              let given = [ for pos in 0 .. count - 1 -> $"r{pos}", pos, box (if 0 = pos % step then nan else double (own pos)) ]
              equal (words [ for pos in List.sortBy own [ 0 .. count - 1 ] -> $"r{pos}" ]) (placed given)

      "an instance is off where `active` is not true in the canonical",
      fun () ->
          for active, status in
              [ null, Status.Declared
                box 0, Status.Declared
                nan, Status.Declared
                "", Status.Declared
                "no", Status.Live
                1, Status.Live
                json "[]", Status.Live
                json "{}", Status.Live ] do
              let host = hostof [ Definition.Named "a" ]
              host.Apply(table [ "instance", table [ "a", table [ "active", active ] ] ])
              equal (string active, status) (string active, (host.Instance "a").Value.Status)

      "a map has no order of its own",
      fun () ->
          let doc = json """{ "instance": { "b": {}, "B": {}, "a$1": {}, "a": {} } }"""
          equal "B a a$1 b" (words [ for ref in items (Plugin.normalizeconfig (NormalizeInput.Of doc)) "order" -> string ref ])

          let nodes =
              [ node "a" [ json """{ "name": "s", "attrs": { "x": 1, "y": 1 } }""" ] []
                node "b" [] [ json """{ "name": "s", "match": { "y": 2, "x": 2 } }""" ] ]

          equal (Why.Match("x", 2.0, 1.0)) (why nodes)

      "why a requirement is not met",
      fun () ->
          let provides version size =
              [ json $"""{{ "name": "s", "version": "{version}", "attrs": {{ "x": {size} }} }}""" ]

          let nodes requires =
              [ node "b" (provides "10" 2) []; node "a" (provides "2" 3) []; node "c" [] [ json requires ] ]

          equal (Why.Version("3", [ "10"; "2" ])) (why (nodes """{ "name": "s", "range": "3" }"""))
          equal (Why.Match("x", 1.0, 3.0)) (why (nodes """{ "name": "s", "match": { "x": 1 } }"""))

      "bindings of one position go as they become ready",
      fun () ->
          let first = table [ "before", json """["b", "c", "b"]""" ]

          let order =
              Plugin.resolveorder
                  [ { Binding.Ref = "a"; Pos = 0; Order = first }
                    { Binding.Ref = "c"; Pos = 1; Order = null }
                    { Binding.Ref = "b"; Pos = 1; Order = null } ]
                  Map.empty

          equal "a b c" (words order)

          let binding ref (after: string) =
              { Binding.Ref = ref
                Pos = 0
                Order = table [ "after", after ] }

          let given = binding "A" "c" :: [ for ref in [ "a"; "b"; "c"; "d"; "e" ] -> binding ref "" ]
          equal "a b c d e A" (words (Plugin.resolveorder given Map.empty))
          let many = [ for index in 10..40 -> string index ]
          equal (words many) (ordered [ for ref in many -> ref, 0, null ])

      "a profile lies over the document, and an empty name is none",
      fun () ->
          let doc =
              json
                  """{ "default": { "a": { "options": 1 } },
                       "instance": { "a": { "options": 2 } },
                       "profile": { "p": { "default": { "a": { "options": 3 } },
                                           "instance": { "a": { "options": 4 } } },
                                    "": { "instance": { "b": {} } } } }"""

          let under profile =
              Plugin.normalizeconfig
                  { NormalizeInput.Of doc with
                      Profile = Some profile }

          equal
              (data (
                  json
                      """{ "instance": { "a": { "pos": 0, "active": true, "start": "eager", "optionlayers": [1, 2, 3, 4] } },
                           "order": ["a"],
                           "default": { "a": { "options": 3 } } }"""
              ))
              (data (under "p"))

          equal "a" (words [ for ref in items (under "") "order" -> string ref ])

      "an option that is no map and no list is kept as given",
      fun () ->
          let agent = obj ()
          let bare = table [ "x", 1 ]
          let nest = table [ "agent", agent; "bare", bare ]

          let stated =
              table [ "agent", agent; "nest", nest; "list", List<obj> [ agent ]; "conn", json """{ "a": 1 }""" ]

          let out =
              Plugin.resolveoptions
                  { ResolveInput.Of "acme" with
                      HostDefaults =
                          table [ "agent", json """{ "keep": true }"""; "nest", json """{ "a": 1 }"""; "conn", agent ]
                      Doc = table [ "instance", table [ "acme", table [ "options", stated ] ] ] }
              :?> Dictionary<string, obj>

          let merged = out["nest"] :?> Dictionary<string, obj>
          identical agent out["agent"]
          identical agent merged["agent"]
          identical agent (items out "list").Head
          equal (Number 1.0) (data merged["a"])
          equal (data bare) (data merged["bare"])
          equal false (Object.ReferenceEquals(bare, merged["bare"]))
          equal (fields [ "a", Number 1.0 ]) (data out["conn"])

      "data deeper than the stack raises",
      fun () ->
          let under = table [ "a", deeplist ]

          let options shape defaults patch () =
              Plugin.resolveoptions
                  { ResolveInput.Of "a" with
                      Shape = json shape
                      HostDefaults = defaults
                      Patch = patch }
              |> ignore

          for name, call in
              [ "parse", (fun () -> Json.parse (String('[', 400_000)) |> ignore)
                "text", (fun () -> Json.text deeplist |> ignore)
                "a list", options "{}" null under
                "a map", options "{}" null deepmap
                "a merge", options "{}" deepmap deepmap
                "a deep merge", options """{ "a": { "$MERGE": { "deep": 1e6 } } }""" deepmap deepmap
                "match",
                (fun () ->
                    Plugin.matches
                        (table [ "name", "a"; "match", under ])
                        (table [ "name", "a"; "attrs", under ])
                    |> ignore) ] do
              match raised call with
              | :? InsufficientExecutionStackException -> ()
              | err -> failwithf "%s: %s" name (err.GetType().Name)

      "data that nearly fills the stack",
      fun () ->
          // A level takes more stack to merge than to copy. So at the depths
          // between the two limits, a merge that does not look overflows.
          for shape in [ "{}"; """{ "a": { "$MERGE": { "deep": 1e6 } } }""" ] do
              let merges (levels: int) =
                  let deep = nested levels (fun below -> table [ "a", below ])

                  fits 1024 (fun () ->
                      Plugin.resolveoptions
                          { ResolveInput.Of "a" with
                              Shape = json shape
                              HostDefaults = deep
                              Patch = deep }
                      |> ignore)

              let mutable levels = 500

              while merges levels do
                  levels <- levels + levels / 20

              equal true (levels > 500) ]

let private texts: (string * (unit -> unit)) list =
    [ "JSON reads what the canonical reads",
      fun () ->
          for source, want in
              [ "null", Null
                " true ", Flag true
                "-1.5e2", Number -150.0
                "1e400", Number infinity
                "9007199254740993", Number 9007199254740992.0
                "9007199254740993.0000", Number 9007199254740992.0
                "-9007199254740995" + String('0', 800) + "E-800", Number -9007199254740996.0
                "0." + String('0', 1600) + "25e1601", Number 2.5
                "1e99999999999999999999", Number infinity
                "\"\\u0041\\n\\/\\\"\\\\\\b\\f\\r\\t\"", Text "A\n/\"\\\b\f\r\t"
                "\"\\ud83d\\ude00\"", Text "\U0001F600"
                "\"\\ud83dx\\n\"", Text(high + "x\n")
                "{\"\\ud83d\":[]}", fields [ high, Items [] ]
                "{\"a\":1,\"a\":2}", fields [ "a", Number 2.0 ] ] do
              equal want (data (Json.parse source))

          for source in [ ""; " "; "{"; "[1,]"; "{\"a\":1,}"; "01"; "+1"; ".5"; "1."; "NaN"; "'a'"; "1 2"; "\"\n\""; "tru"; "// a\n1" ] do
              raised (fun () -> Json.parse source) |> ignore

      "a number of any type is the double nearest it",
      fun () ->
          let whole (value: uint64) =
              [ box value, bigint value, 1I
                decimal value, bigint value, 1I
                -(decimal value), -(bigint value), 1I ]

          let scaled (digits: string) (scale: int) =
              let value = bigint.Parse(digits, CultureInfo.InvariantCulture)
              let part (shift: int) = int (uint32 ((value >>> shift) &&& 4294967295I))

              [ for isnegative, num in [ false, value; true, -value ] ->
                    box (Decimal(part 0, part 32, part 64, isnegative, byte scale)), num, pown 10I scale ]

          // Half way between two doubles, and a step to either side.
          let random = Random 7
          let halves = [ for _ in 1..400 -> (uint64 (random.NextInt64(1L <<< 52, 1L <<< 53)) <<< 11) + 1024UL ]

          let given =
              [ for half in 9223372036854776832UL :: 18446744073709550592UL :: 9007199254740993UL :: halves do
                    yield! List.collect whole [ half - 1UL; half; half + 1UL ]

                for digits in
                    [ "79228162514264337593543950335"
                      "18455751272964294657"
                      "9007199254740993"
                      "1"
                      "10000000000000001"
                      "1000000000000000055511151231"
                      "2999999999999999888977697537" ] do
                    yield! List.collect (scaled digits) [ 0; 1; 2; 9; 17; 27; 28 ] ]

          for culture in [ "tr-TR"; "de-DE"; "fa-IR" ] do
              within culture (fun () ->
                  for value, num, den in given do
                      let read = Double.Parse(Json.text value, CultureInfo.InvariantCulture)
                      equal (value, true) (value, isnearest num den read))

      "a number is written as the canonical writes it",
      fun () ->
          for value, want in
              [ 1e21, "1e+21"
                1e20, "100000000000000000000"
                999999999999999900000.0, "999999999999999900000"
                9223372036854775808.0, "9223372036854776000"
                1e-6, "0.000001"
                1e-7, "1e-7"
                0.1 + 0.2, "0.30000000000000004"
                1000000000000000.2, "1000000000000000.2"
                190279054667019.12, "190279054667019.12"
                Double.Epsilon, "5e-324"
                Double.MaxValue, "1.7976931348623157e+308"
                2.2250738585072014e-308, "2.2250738585072014e-308" ] do
              let shape (value: obj) = table [ "m", table [ "$MERGE", value ] ]

              for given, text in [ value, want; -value, "-" + want ] do
                  equal text (Json.text given)
                  let refused = refusal (fun () -> Plugin.resolveoptions { ResolveInput.Of "r" with Shape = shape given })
                  equal true (refused.Message.StartsWith($"plugin/plugin_shape_invalid: invalid $MERGE directive at m: {text} [", StringComparison.Ordinal))

      "JSON text",
      fun () ->
          for value, want in
              [ null, "null"
                box false, "false"
                2M, "2"
                0.1f, "0.10000000149011612"
                -1.5, "-1.5"
                -0.0, "0"
                0.000012, "0.000012"
                0.000001, "0.000001"
                1e-7, "1e-7"
                -2.5e-10, "-2.5e-10"
                1234567890123456.8, "1234567890123456.8"
                123456789012345680000.0, "123456789012345680000"
                1e21, "1e+21"
                -1.5e300, "-1.5e+300"
                nan, "null"
                infinity, "null"
                low, "\"\\ude00\""
                " a\U0001F600", "\" a\U0001F600\""
                "\"\\\b\f\n\r\t\u0001/é", "\"\\\"\\\\\\b\\f\\n\\r\\t\\u0001/é\""
                box ("\U0001F600" + high + "-" + low + high), "\"\U0001F600\\ud83d-\\ude00\\ud83d\""
                json """[1, "a", null]""", "[1,\"a\",null]"
                table [ "a", 1; "b\n", json "[]" ], "{\"a\":1,\"b\\n\":[]}"
                Uri "https://example.com/", "\"https://example.com/\"" ] do
              equal want (Json.text value)

      "the culture changes nothing",
      fun () ->
          // A culture's comparison passes over the soft hyphen.
          let names =
              [ "VOXGIG_PLUGIN_MINI_LIMIT_SIZE", "1.5"
                "VOXGIG_PLUGIN_MINI\u00AD_LIMIT", "2"
                "VOXGIG_PLUGIN\u00AD_MINI_LIMIT", "2"
                "VOXGIG_PLUGIN_INACTIVE", "mini" ]

          for culture in [ "tr-TR"; "de-DE"; "sv-SE"; "th-TH"; "fa-IR" ] do
              within culture (fun () ->
                  equal "MINI__I" (Plugin.encoderef "mini$i")

                  let result =
                      Plugin.applyenv
                          { EnvInput.Of(dict names |> Dictionary) with
                              Refs = [ "mini" ] }

                  equal (data (json """{ "mini": { "limit": { "size": 1.5 } } }""")) (data result.Options)
                  equal "-1.5 0.1" (Json.text -1.5 + " " + Json.text 0.1M)
                  equal "0.25 200" (Json.text (Json.parse "25e-2") + " " + Json.text (Json.parse "2e+2"))
                  equal "a b" (ranked [ [ "version", "1" ]; [ "version", "1,5" ] ])
                  equal "B a b" (words ((Catalog [ for name in [ "b"; "B"; "a" ] -> Definition.Named name ]).Names())))

      "an environment value gives way to a longer path",
      fun () ->
          let options (entries: (string * string) list) =
              let input =
                  { EnvInput.Of(dict entries |> Dictionary) with
                      Refs = [ "r" ] }

              data (Plugin.applyenv input).Options

          for before in [ "1"; "true"; "x"; "[1,2]" ] do
              equal
                  (data (json """{ "r": { "a": { "b": 2 } } }"""))
                  (options [ "VOXGIG_PLUGIN_R_A", before; "VOXGIG_PLUGIN_R_A_B", "2" ])

          equal
              (data (json """{ "r": { "a": { "x": 1, "b": 2 } } }"""))
              (options [ "VOXGIG_PLUGIN_R_A_B", "2"; "VOXGIG_PLUGIN_R_A", """{ "x": 1 }""" ])

      "a list of refs passes over a blank one",
      fun () ->
          let names = [ "VOXGIG_PLUGIN_INACTIVE", "a, ,b,"; "VOXGIG_PLUGIN_ACTIVE", " , c" ]
          let result = Plugin.applyenv (EnvInput.Of(Dictionary(dict names)))
          equal ([ "c" ], [ "a"; "b" ]) (result.Active, result.Inactive)

      "the text of an error",
      fun () ->
          equal "plugin/x: y" (PluginError("x", "y")).Message
          equal "plugin/x: y [ref=\"a\"]" (PluginError("x", "y", table [ "ref", "a" ])).Message

      "only the digits 0 to 9 make a version",
      fun () ->
          for version, range in [ "\u0661", "1"; "1", "\u0661"; "1", "1.\u0662" ] do
              refused "plugin_bad_range" (fun () -> Plugin.satisfies version range) ]

let private points: (string * (unit -> unit)) list =
    [ "a ref or none",
      fun () ->
          for ref, want in
              [ "a$", Some "a"
                "a$1", Some "a$1"
                "a$b c", None
                "a b$c", None
                "$1", None
                null, None ] do
              equal (ref, want) (ref, Plugin.tryref ref)

      "an error lists its refs in order",
      fun () ->
          let exclusive = { PointSpec.Provider with Exclusive = true }
          let exported ref = { Exported.Ref = ref; Key = "x"; Value = 1 }
          equal "a b" (listed "refs" (refusal (fun () -> Plugin.provider [ bound "b"; bound "a" ] exclusive)))
          equal "a$1 a$2" (listed "refs" (refusal (fun () -> Plugin.resolveexport "a/x" [ exported "a$2"; exported "a$1" ])))
          refused "plugin_export_ambiguous" (fun () -> Plugin.resolveexport "x" [ exported "a" ])
          refused "plugin_bad_name" (fun () -> Plugin.resolveexport "/x" [ exported "a" ])

      "what a hook does with an error",
      fun () ->
          for mode, calls, errors in
              [ Mode.Emit, "a b", None
                Mode.Parallel, "a b c", Some "b c"
                Mode.Serial, "a b c", Some "b c" ] do
              let called = List<string>()

              let bound name =
                  { Bound.Ref = name
                    Point = "p"
                    Fn =
                      fun _ args ->
                          equal [| box 7 |] args
                          called.Add name
                          if "a" = name then box 1 else failwith name
                    Band = 0.0 }

              let outcome =
                  try
                      match Plugin.emit (List.map bound [ "a"; "b"; "c" ]) mode 7 with
                      | :? (exn list) as errors -> Some(words (errors |> List.map _.Message))
                      | _ -> failwith "expected a list of errors"
                  with err ->
                      equal "b" err.Message
                      None

              equal calls (words (List.ofSeq called))
              equal errors outcome

      "a hook answers with nothing unless it is asked to",
      fun () ->
          let host =
              Host
                  { settings [ plugin "a" (fun inst -> inst.Bind("p", fun _ _ -> 1)) ] with
                      Points = Map [ "p", { PointSpec.Hook with Mode = Mode.Serial } ] }

          host.Ready "a" |> ignore
          equal [] (host.Emit "p" :?> exn list |> List.map _.Message)
          let host = hostof [ plugin "a" (fun inst -> inst.Bind("p", fun _ args -> args[0])) ]
          host.Ready "a" |> ignore
          equal null (host.Emit("p", 1))

      "a chain passes on every argument",
      fun () ->
          let add (next: Next) (args: obj[]) : obj = next [| unbox<int> args[0] + 1; args[1] |]
          let host = hostof [ plugin "a" (fun inst -> inst.Bind("c", add)) ]
          host.Ready "a$1" |> ignore
          host.Ready "a$2" |> ignore
          equal (box 2) (host.Call("c", 0, "b"))
          let sum: Next = Array.map string >> String.concat "" >> box
          equal (box "2b") (Plugin.compose [ for ref in [ "a$1"; "a$2" ] -> { Bound.Ref = ref; Point = "c"; Fn = add; Band = 0.0 } ] sum [| 0; "b" |])
          equal null ((hostof []).Call "c")

      "a hook and a provider have nothing next",
      fun () ->
          let host =
              hostof
                  [ plugin "a" (fun inst ->
                        let fn: Handler = fun next args -> Array.append args [| next args |]
                        inst.Bind("v", fn)) ]

          host.Ready "a" |> ignore
          equal [| box 1; null |] (host.Provider("v", 1) :?> obj[]) ]

let private hosts: (string * (unit -> unit)) list =
    [ "a plugin's own error is the cause of the host's",
      fun () ->
          for cause in [ InvalidOperationException "no disk" :> exn; PluginError("", "no disk") ] do
              let err = refusal (fun () -> (hostof [ plugin "a" (fun _ -> raise cause) ]).Load "a")
              equal "plugin_define_failed" err.Code
              equal (Text cause.Message) (data err.Details["cause"])
              identical cause err.InnerException

      "an error with a code is raised as it is",
      fun () ->
          let cause = PluginError("disk_full", "no disk")
          identical cause (raised (fun () -> (hostof [ plugin "a" (fun _ -> raise cause) ]).Load "a"))

      "an error in a release does not keep the next from running",
      fun () ->
          let activate (inst: Instance) =
              for text in [ "r1"; "r2" ] do
                  inst.Release(fun () -> failwith text)

          let host =
              hostof
                  [ { Definition.Named "a" with
                        Activate = activate } ]

          host.Ready "a" |> ignore
          let err = refusal (fun () -> host.Deactivate "a")
          equal ("plugin_release_failed", "r2 r1") (err.Code, listed "cause" err)

      "a point of another kind",
      fun () ->
          let host = hostof []

          for call, kind in
              [ (fun () -> host.Call "p" |> ignore), "hook"
                (fun () -> host.Emit "v" |> ignore), "provider"
                (fun () -> host.Provider "c" |> ignore), "chain" ] do
              let err = refusal call
              equal ("plugin_point_kind", Text kind) (err.Code, data err.Details["kind"])

      "an instance that failed",
      fun () ->
          let define (inst: Instance) =
              inst.Export("x", 1)
              failwith "no disk"

          let host = hostof [ plugin "a" define ]
          refused "plugin_define_failed" (fun () -> host.Ready "a")
          equal (Map [ "a", Status.Failed ]) (host.List())
          equal null (host.Exports "a/x")
          refused "plugin_bad_state" (fun () -> host.Activate "a")
          refused "plugin_bad_state" (fun () -> host.Deactivate "a")
          host.Unload "a"
          equal Map.empty (host.List())
          equal "a:define a:close" (log host)

      "no transition from inside a callback",
      fun () ->
          let attempts (host: Host) : (string * (unit -> unit)) list =
              [ "Load", (fun () -> host.Load "b" |> ignore)
                "Activate", (fun () -> host.Activate "a" |> ignore)
                "Deactivate", (fun () -> host.Deactivate "a" |> ignore)
                "Unload", (fun () -> host.Unload "a")
                "Ready", (fun () -> host.Ready "b" |> ignore)
                "Apply", (fun () -> host.Apply null)
                "Options", (fun () -> host.Options("a", table []))
                "HostDeclare", (fun () -> host.HostDeclare "b" |> ignore)
                "Close", host.Close ]

          let define (inst: Instance) =
              for name, attempt in attempts inst.Host do
                  equal (name, "plugin_reentrant") (name, (refusal attempt).Code)
                  equal (name, 1) (name, (inst.Host.List()).Count)

              inst.Host.Declare "b" |> ignore

          let host = hostof [ plugin "a" define; Definition.Named "b" ]
          host.Load "a" |> ignore
          equal (Map [ "a", Status.Loaded; "b", Status.Declared ]) (host.List())

      "a cycle is stated from its first ref on",
      fun () ->
          for needs, cycle in
              [ [ "c", "a"; "b", "c"; "a", "b" ], "a b c a"
                [ "b", "a"; "c", "a"; "a", "c b" ], "a b a"
                [ "a", "b"; "b", "c"; "c", "d"; "d", "b" ], "b c d b" ] do
              let host = hostof [ for ref, _ in needs -> Definition.Named ref ]

              let load () =
                  for ref, names in needs do
                      host.Load(ref, options = requires names) |> ignore

              let err = refusal load
              equal ("plugin_dependency_cycle", cycle) (err.Code, listed "cycle" err)

      "a cycle through either provider of a name",
      fun () ->
          for needy, cycle in [ "a", "a x a"; "b", "b x b" ] do
              let provides name = plugin name (fun inst -> inst.Provides(table [ "name", "s" ]))
              let host = hostof [ provides "a"; provides "b"; Definition.Named "x" ]

              for ref in [ "a"; "b" ] do
                  host.Load(ref, options = (if needy = ref then requires "x" else table [])) |> ignore

              let err = refusal (fun () -> host.Load("x", options = requires "s"))
              equal ("plugin_dependency_cycle", cycle) (err.Code, listed "cycle" err)

      "two ways to each of many instances",
      fun () ->
          let host = hostof [ Definition.Named "n" ]

          for level in 1..40 do
              for side in [ "a"; "b" ] do
                  host.Load(
                      sprintf "n$%d%s" level side,
                      options = requires (sprintf "n$%da n$%db" (level - 1) (level - 1))
                  )
                  |> ignore

          equal 80 (host.List()).Count

      "a chain of requirements longer than the stack",
      fun () ->
          let host = hostof [ Definition.Named "n" ]

          for link in 1..20000 do
              host.Declare(sprintf "n$%d" link, options = requires (sprintf "n$%d" (link + 1))) |> ignore

          equal false (fits 256 (fun () -> host.Load "n$1" |> ignore))

      "pending instances settle in one call",
      fun () ->
          let provides name = plugin name (fun inst -> inst.Provides(table [ "name", box (name + "!") ]))
          let host = hostof [ provides "a"; provides "b"; provides "c" ]
          host.Load("a", options = requires "b!") |> ignore
          host.Load("b", options = requires "c!") |> ignore
          host.Activate "a" |> ignore
          host.Activate "b" |> ignore
          equal (Map [ "a", Status.Pending; "b", Status.Pending ]) (host.List())
          host.Ready "c" |> ignore
          equal "a:define b:define c:define c:activate b:activate a:activate" (log host)

      "a provider that goes takes its own dependents with it",
      fun () ->
          let b =
              { store "b" "1" with
                  Reconfigure = Some(fun _ _ _ -> ()) }

          let host = hostof [ Definition.Named "a"; b; Definition.Named "c" ]
          host.Ready "b" |> ignore
          host.Load("a", options = requires "store") |> ignore
          host.Activate "a" |> ignore
          host.Options("b", requires "log")
          host.Ready "c" |> ignore
          equal (Map [ "a", Status.Pending; "b", Status.Pending; "c", Status.Live ]) (host.List())

      "what an instance waits for",
      fun () ->
          let host = hostof [ store "a" "1"; Definition.Named "b" ]
          let inst = host.Load("b", options = requires "store log")
          equal [] inst.Unmet
          host.Activate "b" |> ignore
          equal [ "store"; "log" ] inst.Unmet
          host.Ready "a" |> ignore
          equal [ "log" ] inst.Unmet
          host.Deactivate "b" |> ignore
          equal (Status.Loaded, []) (inst.Status, inst.Unmet)
          host.Options("b", requires "store")
          host.Activate "b" |> ignore
          equal (Status.Live, []) (inst.Status, inst.Unmet)
          host.Deactivate "a" |> ignore
          equal (Status.Pending, [ "store" ]) (inst.Status, inst.Unmet)
          host.Activate "a" |> ignore
          equal (Status.Live, []) (inst.Status, inst.Unmet)
          host.Deactivate "a" |> ignore
          host.Unload "b"

          equal
              (Some Status.Loaded)
              (host.Trace() |> List.tryPick (fun event -> if "close" = event.Event then Some event.Status else None))

      "a requirement that a live instance gets",
      fun () ->
          for policy, status in [ "static", Status.Pending; "dynamic", Status.Live ] do
              let host =
                  hostof
                      [ { Definition.Named "a" with
                            Reconfigure = Some(fun _ _ _ -> ()) }
                        Definition.Named "b" ]

              let inst = host.Ready "a"
              let options = requires "log"
              options["policy"] <- policy
              host.Options("a", options)
              equal Status.Live inst.Status
              host.Ready "b" |> ignore
              equal (policy, status) (policy, inst.Status)

      "a dynamic requirement stays with the provider it turned to",
      fun () ->
          let host = hostof [ store "a" "2"; store "b" "1"; store "c" "3"; Definition.Named "d" ]
          host.Ready "a" |> ignore
          host.Ready "b" |> ignore
          let options = requires "store"
          options["policy"] <- "dynamic"
          host.Load("d", options = options) |> ignore
          let inst = host.Activate "d"
          equal (Some "a") (inst.Capability "store")
          host.Deactivate "a" |> ignore
          equal (Some "b") (inst.Capability "store")
          host.Ready "c" |> ignore
          equal (Some "b") (inst.Capability "store")
          equal Status.Live inst.Status

      "a host that holds its providers closes, and holds them again",
      fun () ->
          let host =
              Host
                  { settings [ Definition.Named "a"; store "b" "1" ] with
                      Dependency = Dependency.Hold }

          for _ in 1..2 do
              host.Ready "b" |> ignore
              host.Load("a", options = requires "store") |> ignore
              host.Activate "a" |> ignore

              for call in [ (fun () -> host.Deactivate "b" |> ignore); (fun () -> host.Unload "b") ] do
                  let err = refusal call
                  equal ("plugin_dependency_held", "a") (err.Code, listed "holders" err)

              host.Close()
              equal Map.empty (host.List())

      "an inner host closes with its instance",
      fun () ->
          let inner = hostof [ Definition.Named "b" ]

          let host =
              hostof
                  [ { Definition.Named "a" with
                        Activate = fun inst -> inst.Nest { HostOptions.Default with Catalog = Some inner.Catalog } |> ignore } ]

          let nested = (host.Ready "a").Inner.Value
          nested.Ready "b" |> ignore
          host.Deactivate "a" |> ignore
          equal "b:define b:activate b:deactivate b:close" (log nested)

      "new options go to Reconfigure",
      fun () ->
          let seen = List<Data * Data>()

          let host =
              hostof
                  [ { Definition.Named "a" with
                        Reconfigure =
                            Some(fun inst options previous ->
                                identical inst.Options options
                                refused "plugin_reentrant" (fun () -> inst.Host.Deactivate inst.Ref)
                                seen.Add(data options, data previous)

                                if options.ContainsKey "bad" then
                                    failwith "bad") } ]

          host.Load("a", options = table [ "x", 1; "y", 1 ]) |> ignore
          host.Options("a", table [ "x", 2 ])
          equal 0 seen.Count
          host.Activate "a" |> ignore
          host.Options("a", table [ "y", null ])

          equal
              [ data (json """{ "x": 2, "y": null }"""), data (json """{ "x": 2, "y": 1 }""") ]
              (List.ofSeq seen)

          equal "bad" (raised (fun () -> host.Options("a", table [ "bad", true ]))).Message
          equal "a:define a:activate" (log host)
          host.Deactivate "a" |> ignore

      "new options restart an instance without Reconfigure",
      fun () ->
          let options = table [ "x", 1 ]
          let host = hostof [ Definition.Named "a" ]
          let inst = host.Load("a", options = options)
          host.Options("a", table [ "x", 2 ])
          equal "a:define" (log host)
          host.Activate "a" |> ignore
          host.Options("a", table [ "x", 3 ])
          equal "a:define a:activate a:deactivate a:activate" (log host)
          identical options inst.Options
          equal (Number 3.0) (data options["x"])

      "one instance and its state last until it is unloaded",
      fun () ->
          let host = hostof [ Definition.Named "a" ]
          let inst = host.Ready "a"
          inst.State["x"] <- 1
          equal { Index = 0; Count = 1; Outermost = true; Innermost = true } (inst.Position "p")
          identical inst (host.Deactivate "a")
          identical inst (host.Activate "a$")
          identical inst (host.Instance "a").Value
          equal (box 1) inst.State["x"]
          host.Unload "a"
          equal true (host.Instance "a").IsNone
          equal -1 (inst.Position "p").Index
          refused "plugin_not_loaded" (fun () -> host.PositionOf("a", "p"))
          let other = host.Ready "a"
          equal (0, 1, 0) (inst.Seq, other.Seq, other.State.Count)

      "a handle counts once",
      fun () ->
          let handles = List<unit -> unit>()
          let released = List<string>()

          let host =
              hostof
                  [ { Definition.Named "a" with
                        Activate =
                            fun inst ->
                                handles.Add(inst.Acquire())
                                handles.Add(inst.Acquire())
                                inst.Release(fun () -> released.Add "a") } ]

          host.Ready "a" |> ignore
          equal 3 (host.Observable().Open)
          handles[0]()
          handles[0]()
          equal 2 (host.Observable().Open)
          host.Deactivate "a" |> ignore
          handles[1]()
          equal (0, 1) (host.Observable().Open, released.Count)

      "an instance does not take itself as its provider",
      fun () ->
          let host = hostof [ store "a" "1"; store "b" "2" ]
          host.Ready "a" |> ignore
          host.Load("b", options = requires "store") |> ignore
          equal (Some "a") ((host.Activate "b").Capability "store")
          equal None ((host.Ready "b").Capability "log")
          host.Deactivate "a" |> ignore
          equal "a:define a:activate b:define b:activate b:deactivate a:deactivate" (log host)

      "a requirement may stand alone, and one it cannot read is never met",
      fun () ->
          for options, status in
              [ """{ "requires": "store" }""", Status.Live
                """{ "requires": { "name": "store" } }""", Status.Live
                """{ "requires": { "name": "store", "match": null } }""", Status.Live
                """{ "requires": { "name": "store", "match": ["fast"] } }""", Status.Pending
                """{ "requires": { "name": "store", "match": "fast" } }""", Status.Pending
                """{ "requires": { "name": "log" } }""", Status.Pending
                """{ "requires": "log", "optional": "log" }""", Status.Live
                """{ "requires": "log", "optional": "logs" }""", Status.Pending
                """{ "requires": 1 }""", Status.Pending ] do
              let host =
                  hostof [ plugin "a" (fun inst -> inst.Provides(table [ "name", "store" ])); Definition.Named "b" ]

              host.Ready "a" |> ignore
              host.Load("b", options = (json options :?> Dictionary<string, obj>)) |> ignore
              equal (options, status) (options, (host.Activate "b").Status)

      "only the host declares a reserved name",
      fun () ->
          let host =
              Host
                  { settings [ Definition.Named "a" ] with
                      Reserved = [ "a" ] }

          refused "plugin_ref_reserved" (fun () -> host.Declare "a$1")
          refused "plugin_ref_reserved" (fun () -> host.Ready "a$1")
          let err = refusal (fun () -> host.Load "a$1")
          equal ("plugin_ref_reserved", Text "a$1") (err.Code, data err.Details["ref"])
          equal "a$1" (host.HostDeclare "a$1").Ref
          equal Status.Loaded (host.Load("a$1", hostowned = true)).Status
          equal Status.Live (host.Activate "a$1").Status

      "what a host gives a document",
      fun () ->
          let host =
              Host
                  { settings [ Definition.Named "a" ] with
                      Defaults = table [ "a", json """{ "x": 1, "y": 1, "z": 1 }""" ]
                      Profile = Some "dev" }

          let doc =
              json
                  """{ "instance": { "a": { "options": { "y": 2, "z": 2 } } },
                       "profile": { "dev": { "instance": { "a": { "options": { "z": 3 } } } },
                                    "off": { "instance": { "a": { "active": false } } } } }"""

          for profile in [ None; Some "" ] do
              host.Apply(doc, ?profile = profile)
              equal (data (json """{ "x": 1, "y": 2, "z": 3 }""")) (data (host.Instance "a").Value.Options)

          host.Apply(doc, "off")
          equal (Map [ "a", Status.Declared ]) (host.List())

      "what a document no longer states",
      fun () ->
          let host = hostof [ for name in [ "a"; "b"; "c" ] -> Definition.Named name ]
          host.Apply(json """{ "instance": { "a": { "options": { "x": 1, "y": 1 } } } }""")
          host.Apply(json """{ "instance": { "a": { "options": { "y": 2 } } } }""")
          equal (fields [ "y", Number 2.0 ]) (data (host.Instance "a").Value.Options)
          equal "a:define a:activate" (log host)
          let host = hostof [ for name in [ "a"; "b"; "c" ] -> Definition.Named name ]

          for ref, pos in [ "b", 5; "c", 5; "a", 6 ] do
              host.Load(ref, pos = pos) |> ignore

          host.Apply null
          equal "b:define c:define a:define a:close c:close b:close" (log host)

      "a document may order what is live another way",
      fun () ->
          let host = hostof [ Definition.Named "a"; Definition.Named "b" ]
          let bare = """{ "instance": { "a": {}, "b": {} } }"""
          let ordered = """{ "instance": { "a": { "order": { "after": "b" } }, "b": {} } }"""

          for doc, order in [ bare, "a b"; ordered, "b a"; bare, "a b" ] do
              host.Apply(json doc)
              equal order (words (host.Order()))

          equal "a:define b:define a:activate b:activate" (log host)

      "an instance a document switches off",
      fun () ->
          let host = hostof [ Definition.Named "a" ]
          host.Apply(json """{ "instance": { "a": { "active": false } } }""")
          refused "plugin_inactive" (fun () -> host.Ready "a")
          equal "a:define" (log host)
          host.Apply(json """{ "instance": { "a": {} } }""")
          equal (Map [ "a", Status.Live ]) (host.List())

      "a host may name the parts of a document",
      fun () ->
          let host =
              Host
                  { settings [ Definition.Named "a"; Definition.Named "b" ] with
                      Keys = { Instance = "sdk"; Default = "api" }
                      Reserved = [ "c" ] }

          host.Apply(
              json
                  """{ "sdk": { "a": {}, "a$1": {} }, "instance": { "b": {} },
                       "profile": { "dev": { "sdk": { "a": { "active": false } } } } }""",
              "dev"
          )

          equal (Map [ "a", Status.Declared; "a$1", Status.Live ]) (host.List())
          refused "plugin_ref_reserved" (fun () -> host.Apply(json """{ "api": { "c": {} } }"""))

      "what a declaration may state",
      fun () ->
          let host = hostof [ Definition.Named "a" ]
          equal Status.Declared (host.Declare "a").Status
          equal Status.Live (host.Activate "a").Status
          equal "a:define a:activate" (log host)
          let host = hostof [ Definition.Named "a"; Definition.Named "b" ]
          equal "a$1" (host.Autotag "a")
          equal "a$1" (host.Declare("a", tag = "?")).Ref
          equal "a$2" (host.Load("a$1", tag = "?", definition = "b", pos = 9)).Ref
          equal (9, "a", "2") (let inst = (host.Instance "a$2").Value in inst.Pos, inst.Name, inst.Tag)
          host.Ready "a$1" |> ignore
          host.Declare("b", order = table [ "before", "a" ]) |> ignore
          host.Activate "b" |> ignore
          equal "b a$1" (words (host.Order()))
          refused "plugin_point_unknown" (fun () -> (hostof [ plugin "a" (fun inst -> inst.Bind("x", fun _ _ -> null)) ]).Load "a")

      "a catalog",
      fun () ->
          let catalog = Catalog [ Definition.Named "b"; Definition.Named "@acme/a" ]
          equal "@acme/a b" (words (catalog.Names()))
          equal (true, false) (catalog.Has "b", catalog.Has "a")
          equal (Some "b", None) (catalog.Get "b" |> Option.map _.Name, catalog.Get "a" |> Option.map _.Name)
          refused "plugin_definition_name" (fun () -> catalog.Add(Definition.Named "a$1"))
          let shape = json """{ "a": { "$MERGE": "no" } }"""
          refused "plugin_shape_invalid" (fun () -> catalog.Add { Definition.Named "c" with Shape = shape })
          equal false (catalog.Has "c")
          let host = Host { HostOptions.Default with Catalog = Some catalog }
          host.Define(Definition.Named "c")
          equal true (catalog.Has "c")
          identical catalog host.Catalog
          equal [] ((hostof []).Catalog.Names()) ]

let cases: (string * (unit -> unit)) list = values @ texts @ points @ hosts
