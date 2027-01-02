(* The ocaml port's test runner.

   NO TEST FRAMEWORK (§16): a `main` that counts. It reports the entry
   count as well as the pass, because "all pass" over zero entries is
   the failure doc/plan/handover.md §4 warns about. *)

module V = Value

(* §15.3's `ref` section, group by group. EVERY group must have a
   subject: a group the runner does not know is a group silently not
   run, which is worse than a failure. *)
let refsubject = function
  | "name" | "bound" -> Some (fun e -> V.vbool (Ref.checkname (V.get e "in")))
  | "tag" | "boundtag" -> Some (fun e -> V.vbool (Ref.checktag (V.get e "in")))
  | "parse" | "parsebad" -> Some (fun e -> Ref.parseref (V.get e "in"))
  | "format" | "formatbad" ->
    Some
      (fun e ->
        let args = V.get e "args" in
        V.vstr (Ref.formatref (V.at args 0) (V.at args 1)))
  | "canon" -> Some (fun e -> V.vstr (Ref.canonref (V.get e "in")))
  | _ -> None

(* --- version: the range grammar and the one predicate --------------- *)

let versionsubject = function
  | "range" | "rangebad" -> Some (fun e -> Version.parserange (V.get e "in"))
  | "satisfies" ->
    Some
      (fun e ->
        let i = V.get e "in" in
        V.vbool (Version.satisfies (V.get i "version") (V.get i "range")))
  | _ -> None

(* --- capability: matching and the total rank ------------------------ *)

let capabilitysubject = function
  | "match" | "nested" | "rank" ->
    Some
      (fun e ->
        let i = V.get e "in" in
        Capability.resolvecapability (V.get i "req") (V.get i "candidates"))
  | _ -> None

(* --- resolve: name to candidate module ids -------------------------- *)

let resolvesubject = function
  | "candidates" ->
    Some
      (fun e ->
        let i = V.get e "in" in
        Resolve.resolvecandidates (V.get i "name") (V.get i "sources"))
  | "from" -> Some (fun e -> Resolve.resolvefrom (V.get e "in"))
  | _ -> None

(* --- env: the lossy encoding, and its collision --------------------- *)

(* Every group in `env` is one call: the section is a single pure
   function over the whole input. *)
let envsubject _ = Some (fun e -> Env.applyenv (V.get e "in"))

(* --- config: normalization and the ten-level ladder ------------------ *)

let starts p s =
  String.length s >= String.length p && String.sub s 0 (String.length p) = p

(* The prefix IS the dispatch: `norm*` groups normalize, `opt*` groups
   resolve. A group with neither prefix gets no subject and fails
   loudly, rather than being silently skipped. *)
let configsubject g =
  if starts "norm" g then Some (fun e -> Config.normalizeconfig (V.get e "in"))
  else if starts "opt" g then Some (fun e -> Config.resolveoptions (V.get e "in"))
  else None

(* --- graph: resolved/blocked, and the explanation ------------------- *)

let graphsubject = function
  | "resolve" | "blocked" -> Some (fun e -> Graph.resolvegraph (V.get e "in"))
  | _ -> None

(* --- the twelve DRIVER sections ------------------------------------- *)

(* Every entry carries `in`, and a port needs DOCS.md §4 to run them —
   the probe catalog, the command vocabulary, and the canonical
   observable {status, open, log, result}. Corpus files alone are not
   enough, which is why C2 shipped both together. *)
let driversubject _ = Some (fun e -> Driver.drive (V.get e "in"))

(* --- json: an escaped surrogate, paired or alone -------------------- *)

(* JSON libraries differ on a lone half, so the corpus holds none and the
   reader is asked here. *)
let surrogates (t : Corpus.tally) =
  List.iter
    (fun (escaped, want) ->
      let text = "\"" ^ escaped ^ "\"" in
      let got =
        match V.parse text with
        | read -> V.as_str read
        | exception V.Parse_error _ -> "refused"
      in
      if want <> got then begin
        t.Corpus.failures <- t.Corpus.failures + 1;
        print_endline
          (Printf.sprintf "json: %s is read as %s, want %s" text got want)
      end)
    [ ("\\ud83d\\ude00", "\u{1F600}");
      ("\\ud83d", "\u{FFFD}");
      ("\\ude00", "\u{FFFD}");
      ("\\ud83d\\n", "\u{FFFD}\n");
      ("\\ud83d\\u0041", "\u{FFFD}A");
      ("\\ud83dA", "\u{FFFD}A");
      ("\\ud83d\\ud83d\\ude00", "\u{FFFD}\u{1F600}");
      ("\\ud83d\\u00", "refused") ]

(* The sections driven by a direct function call. *)
let pure =
  [ "ref"; "version"; "capability"; "resolve"; "env"; "config"; "graph" ]

(* The driver sections, in §15.3's order. Each entry is a command list
   against a fresh host. *)
let driver =
  [ "lifecycle"; "order"; "point"; "export"; "depend"; "declare";
    "state"; "resource"; "nest"; "trace"; "apply"; "error" ]

(* EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").

   `runsection` already fails on a GROUP with no subject. This closes the
   level above: a whole SECTION the runner never mentions is a section
   silently not run, and it would pass a suite that claims all 572
   entries. Sixteen of the seventeen earlier ports carry this check; this
   port shipped without it.

   It also refuses a corpus with no PLUGIN.version, because that block is
   what turns on strict entry validation in every runner and a corpus
   that lost it must not silently downgrade this port's checking. *)
let coverage (t : Corpus.tally) =
  let spec = Corpus.corpus () in
  let primary = V.get spec "primary" in
  let meta = V.get spec "PLUGIN" in
  let fail msg =
    t.Corpus.failures <- t.Corpus.failures + 1;
    print_endline ("coverage: " ^ msg)
  in

  if 1.0 <> V.as_num (V.get meta "version") then
    fail "corpus PLUGIN.version must be 1";

  List.iter
    (fun name ->
      if not (List.mem name pure || List.mem name driver) then
        fail ("corpus section no test runs: " ^ name))
    (V.sortedkeys primary);

  List.iter
    (fun name ->
      if not (V.has primary name) then
        fail ("tests name a section the corpus does not have: " ^ name))
    (pure @ driver);

  (* A floor, not a fixture: the corpus grows, and a run that suddenly
     covers a fraction of it is the failure worth catching. *)
  if 400 > t.Corpus.entries then
    fail
      (Printf.sprintf "only %d corpus entries ran; the corpus has far more"
         t.Corpus.entries)

(* --- order: a band of NaN ------------------------------------------- *)

let nanjoined list = String.concat " " (List.map V.as_str (V.items list))

(* (ref, band, bare): `pos` is the ref's place in the alphabet. *)
let nanorder given =
  let bindings = V.vlist () in
  List.iter
    (fun (r, band, bare) ->
      let b = V.vmap () in
      V.set b "ref" (V.vstr r);
      V.set b "pos" (V.vnum (float_of_int (Char.code r.[0] - Char.code 'a')));
      if not bare then begin
        let block = V.vmap () in
        V.set block "band" (V.vnum band);
        V.set b "order" block
      end;
      V.push bindings b)
    given;
  nanjoined (Order.resolveorder bindings V.vnull)

let nanpick given =
  let bindings =
    List.map
      (fun (r, band, _) ->
        { Point.bref = r; bpoint = "v"; band; bhook = None; bchain = None })
      given
  in
  match Point.pointprovider bindings false with
  | Some winner, shadowed -> winner.Point.bref ^ " over " ^ nanjoined shadowed
  | None, _ -> "none"

let nanhost given last =
  let cmds = V.vlist () in
  let host = V.vmap () and points = V.vmap () and kind = V.vmap () in
  V.set kind "kind" (V.vstr "provider");
  V.set points "v" kind;
  V.set host "do" (V.vstr "host");
  V.set host "points" points;
  V.push cmds host;
  List.iter
    (fun (r, band, _) ->
      let ready = V.vmap () and options = V.vmap () and block = V.vmap () in
      V.set options "point" (V.vstr "v");
      V.set options "value" (V.vstr (String.uppercase_ascii r));
      V.set block "band" (V.vnum band);
      V.set ready "do" (V.vstr "ready");
      V.set ready "ref" (V.vstr ("provider$" ^ r));
      V.set ready "definition" (V.vstr "provider");
      V.set ready "options" options;
      V.set ready "order" block;
      V.push cmds ready)
    given;
  let ask = V.vmap () in
  V.set ask "do" (V.vstr last);
  V.set ask "point" (V.vstr "v");
  V.push cmds ask;
  match V.get (Driver.drive cmds) "result" with
  | V.List _ as result -> nanjoined result
  | V.Str result -> result
  | _ -> "?"

(* JSON cannot state NaN, so the corpus holds no band of it. *)
let nanbands (t : Corpus.tally) =
  let first = [ ("a", nan, false); ("b", 1.0, false); ("c", 0.0, false) ] in
  let second = [ ("a", 1.0, false); ("b", nan, false); ("c", 0.0, false) ] in
  let third = [ ("a", nan, false); ("b", -1.0, false) ] in
  List.iter
    (fun (name, want, got) ->
      if want <> got then begin
        t.Corpus.failures <- t.Corpus.failures + 1;
        print_endline
          (Printf.sprintf "nan band: %s: got %s, want %s" name got want)
      end)
    [ ("order: 1 then NaN", "a b",
       nanorder [ ("b", 1.0, false); ("a", nan, false) ]);
      ("order: NaN then 1", "a b",
       nanorder [ ("a", nan, false); ("b", 1.0, false) ]);
      ("order: NaN twice", "a b",
       nanorder [ ("b", nan, false); ("a", nan, false) ]);
      ("order: 1, NaN, 0", "b c a",
       nanorder [ ("a", 1.0, false); ("b", nan, false); ("c", 0.0, false) ]);
      ("order: NaN twice and none", "a b c",
       nanorder [ ("b", nan, false); ("c", nan, false); ("a", 0.0, true) ]);
      ("order: NaN then -1", "b a",
       nanorder [ ("a", nan, false); ("b", -1.0, false) ]);
      ("pick: NaN twice", "a over b",
       nanpick [ ("b", nan, false); ("a", nan, false) ]);
      ("pick: 1, NaN, 2", "b over c a",
       nanpick [ ("c", 1.0, false); ("a", nan, false); ("b", 2.0, false) ]);
      ("pick: -1 then NaN", "a over b",
       nanpick [ ("b", -1.0, false); ("a", nan, false) ]);
      ("pick: NaN then -1", "a over b",
       nanpick [ ("a", nan, false); ("b", -1.0, false) ]);
      ("host NaN, 1, 0: order", "provider$a provider$c provider$b",
       nanhost first "order");
      ("host NaN, 1, 0: provider", "B", nanhost first "provider");
      ("host NaN, 1, 0: shadowed", "provider$a provider$c",
       nanhost first "shadowed");
      ("host 1, NaN, 0: order", "provider$b provider$c provider$a",
       nanhost second "order");
      ("host 1, NaN, 0: provider", "A", nanhost second "provider");
      ("host 1, NaN, 0: shadowed", "provider$b provider$c",
       nanhost second "shadowed");
      ("host NaN, -1: order", "provider$b provider$a", nanhost third "order");
      ("host NaN, -1: provider", "A", nanhost third "provider");
      ("host NaN, -1: shadowed", "provider$b", nanhost third "shadowed") ]

(* --- capability: a priority JSON cannot state ------------------------ *)

(* (ref, pos, priority): no priority is none given. *)
let prirank given =
  let candidates = V.vlist () and req = V.vmap () in
  List.iter
    (fun (r, pos, priority) ->
      let c = V.vmap () and provides = V.vmap () in
      V.set provides "name" (V.vstr "s");
      (match priority with
       | Some n -> V.set provides "priority" (V.vnum n)
       | None -> ());
      V.set c "ref" (V.vstr r);
      V.set c "pos" (V.vnum (float_of_int pos));
      V.set c "provides" provides;
      V.push candidates c)
    given;
  V.set req "name" (V.vstr "s");
  String.concat " "
    (List.map
       (fun c -> V.as_str (V.get c "ref"))
       (V.items (Capability.resolvecapability req candidates)))

(* Every step-th priority is NaN, in a list long enough for any sort.
   The want is worked out here, NaN as 0 and then by place, and the mark
   is the same sum in every port. *)
let prilong count step =
  let key i = if 0 = i mod step then 0 else (i * 13) mod 40 - 20 in
  let all = List.init count (fun i -> i) in
  let want =
    List.sort
      (fun a b -> if key a <> key b then Int.compare (key a) (key b) else Int.compare a b)
      all
  in
  let mark = snd (List.fold_left (fun (place, sum) pos -> (place + 1, sum + place * pos)) (1, 0) want) in
  let given =
    List.map
      (fun i ->
        (Printf.sprintf "r%d" i, i, Some (if 0 = i mod step then nan else float_of_int (key i))))
      all
  in
  let refs = String.concat " " (List.map (Printf.sprintf "r%d") want) in
  Printf.sprintf "%b %d" (String.equal (prirank given) refs) mark

(* The corpus holds none of these. *)
let priorities (t : Corpus.tally) =
  let inf = infinity and n x = Some x in
  List.iter
    (fun (name, want, got) ->
      if not (String.equal want got) then begin
        t.Corpus.failures <- t.Corpus.failures + 1;
        print_endline
          (Printf.sprintf "priority: %s: got %s, want %s" name got want)
      end)
    [ ("NaN then -1", "b a", prirank [ ("a", 0, n nan); ("b", 1, n (-1.0)) ]);
      ("NaN then 1", "a b", prirank [ ("a", 0, n nan); ("b", 1, n 1.0) ]);
      ("1 then NaN", "b a", prirank [ ("a", 0, n 1.0); ("b", 1, n nan) ]);
      ("-1 then NaN", "a b", prirank [ ("a", 0, n (-1.0)); ("b", 1, n nan) ]);
      ("NaN twice", "a b", prirank [ ("b", 1, n nan); ("a", 0, n nan) ]);
      ("NaN and none", "a b", prirank [ ("b", 1, n nan); ("a", 0, None) ]);
      ("none and NaN", "a b", prirank [ ("b", 1, None); ("a", 0, n nan) ]);
      ("1, NaN, -1", "c b a",
       prirank [ ("a", 0, n 1.0); ("b", 1, n nan); ("c", 2, n (-1.0)) ]);
      ("infinite then 1e308", "b a",
       prirank [ ("a", 0, n inf); ("b", 1, n 1e308) ]);
      ("1e308 then infinite", "a b",
       prirank [ ("a", 0, n 1e308); ("b", 1, n inf) ]);
      ("-1e308 then -infinite", "b a",
       prirank [ ("a", 0, n (-1e308)); ("b", 1, n neg_infinity) ]);
      ("-infinite then -1e308", "a b",
       prirank [ ("a", 0, n neg_infinity); ("b", 1, n (-1e308)) ]);
      ("infinite twice", "a b", prirank [ ("b", 1, n inf); ("a", 0, n inf) ]);
      ("-infinite twice", "a b",
       prirank [ ("b", 1, n neg_infinity); ("a", 0, n neg_infinity) ]);
      ("infinite then -infinite", "b a",
       prirank [ ("a", 0, n inf); ("b", 1, n neg_infinity) ]);
      ("-infinite then infinite", "a b",
       prirank [ ("a", 0, n neg_infinity); ("b", 1, n inf) ]);
      ("0 then -0", "a b", prirank [ ("b", 1, n (-0.0)); ("a", 0, n 0.0) ]);
      ("-0 then 0", "a b", prirank [ ("b", 1, n 0.0); ("a", 0, n (-0.0)) ]);
      ("-0 among fractions", "d b c a",
       prirank
         [ ("a", 0, n 0.5); ("b", 1, n (-0.0)); ("c", 2, n 0.0); ("d", 3, n (-0.5)) ]);
      ("96, every third NaN", "true 250013", prilong 96 3);
      ("40, every third NaN", "true 14902", prilong 40 3);
      ("128, every second NaN", "true 563670", prilong 128 2);
      ("200, every fifth NaN", "true 2007400", prilong 200 5) ]

(* A number is written as JSON.stringify writes it. The corpus cannot state
   NaN, an infinity or negative zero, so they are tried here. *)
let numbers (t : Corpus.tally) =
  let miss why =
    t.Corpus.failures <- t.Corpus.failures + 1;
    print_endline ("number: " ^ why)
  in
  let refused shape =
    let input = V.vmap () in
    V.set input "ref" (V.vstr "r");
    V.set input "shape" shape;
    match Config.resolveoptions input with
    | _ -> "no error"
    | exception Types.Plugin_error e -> e.Types.message
    | exception other -> "raised " ^ Printexc.to_string other
  in
  let merge directive =
    let shape = V.vmap () and m = V.vmap () in
    V.set m "$MERGE" directive;
    V.set shape "m" m;
    shape
  in
  let starts head text =
    String.length head <= String.length text
    && String.equal head (String.sub text 0 (String.length head))
  in
  let written given want =
    let got = V.json given in
    if not (String.equal want got) then miss (want ^ " is written as " ^ got);
    let detail = Types.formaterror "x" "t" (Types.details1 "match" given) in
    if not (String.equal ("plugin/x: t [match=" ^ want ^ "]") detail) then
      miss (want ^ " in a detail: " ^ detail);
    let message = refused (merge given) in
    if not (starts ("plugin/plugin_shape_invalid: invalid $MERGE directive at m: " ^ want ^ " [") message)
    then miss (want ^ " in a message: " ^ message)
  in
  let check given want =
    written (V.vnum given) want;
    let deep = V.vmap () in
    V.set deep "deep" (V.vnum given);
    let message = refused (merge deep) in
    if (not (String.equal "no error" message))
       && not (starts ("plugin/plugin_shape_invalid: invalid $MERGE deep at m: " ^ want ^ " [") message)
    then miss (want ^ " as a depth: " ^ message)
  in
  let tiny = 5e-324 in
  List.iter
    (fun (value, text) ->
      check value text;
      check (-.value)
        (if String.equal "null" text || String.equal "0" text then text else "-" ^ text))
    [ (nan, "null"); (infinity, "null"); (0.0, "0"); (-0.0, "0");
      (9007199254740992.0, "9007199254740992"); (9007199254740994.0, "9007199254740994");
      (9223372036854775808.0, "9223372036854776000");
      (18446744073709551616.0, "18446744073709552000");
      (1e21, "1e+21"); (1e-7, "1e-7"); (tiny, "5e-324");
      (max_float, "1.7976931348623157e+308");
      (1e20, "100000000000000000000"); (1e300, "1e+300"); (1e-6, "0.000001");
      (0.30000000000000004, "0.30000000000000004"); (1.5, "1.5"); (100.0, "100");
      (123456789012345680000.0, "123456789012345680000"); (1e16, "10000000000000000");
      (999999999999999900000.0, "999999999999999900000"); (1e22, "1e+22"); (1e23, "1e+23");
      (1.5e-10, "1.5e-10"); (4.35, "4.35"); (0.000001234, "0.000001234");
      (1.2345e-7, "1.2345e-7"); (3.0 *. tiny, "1.5e-323");
      (min_float, "2.2250738585072014e-308"); (0.1, "0.1");
      (1.0 /. 3.0, "0.3333333333333333"); (5e-7, "5e-7"); (12345.678, "12345.678") ];

  let inside = V.vlist () and held = V.vmap () and deeper = V.vlist () in
  List.iter (fun n -> V.push inside (V.vnum n)) [ 1e300; -1e300; 2.0; 0.5; -0.0; nan ];
  List.iter (fun n -> V.push deeper (V.vnum n)) [ infinity; 9007199254740992.0 ];
  V.set held "b" (V.vnum (-0.0));
  V.set held "a" deeper;
  V.push inside held;
  written inside "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]"

let () =
  let t = { Corpus.entries = 0; failures = 0 } in

  Corpus.runsection t "ref" refsubject;
  Corpus.runsection t "version" versionsubject;
  Corpus.runsection t "capability" capabilitysubject;
  Corpus.runsection t "resolve" resolvesubject;
  Corpus.runsection t "env" envsubject;
  Corpus.runsection t "config" configsubject;
  Corpus.runsection t "graph" graphsubject;
  surrogates t;

  List.iter (fun s -> Corpus.runsection t s driversubject) driver;

  coverage t;
  nanbands t;
  priorities t;
  numbers t;

  if 0 = t.Corpus.entries then begin
    print_endline "ocaml: no corpus entries ran";
    exit 1
  end;
  if 0 < t.Corpus.failures then begin
    print_endline
      (Printf.sprintf "\nocaml: %d failure(s) of %d entries" t.Corpus.failures
         t.Corpus.entries);
    exit 1
  end;
  print_endline
    (Printf.sprintf "ocaml: %d corpus entries, all pass" t.Corpus.entries)
