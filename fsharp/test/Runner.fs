/// The whole suite: every section of the corpus, and the port's own cases.
module Voxgig.Plugin.Test.Runner

open System.Collections.Generic
open Voxgig.Plugin
open Voxgig.Plugin.Test.Corpus
open Voxgig.Plugin.Test.Driver

let private SECTIONS =
    [ "apply"
      "capability"
      "config"
      "declare"
      "depend"
      "env"
      "error"
      "export"
      "graph"
      "lifecycle"
      "nest"
      "order"
      "point"
      "ref"
      "resolve"
      "resource"
      "state"
      "trace"
      "version" ]

let private given (entry: Entry) : Dictionary<string, obj> =
    get entry "in" :?> Dictionary<string, obj>

let private strings (map: Dictionary<string, obj>) (key: string) : string list = items map key |> List.map string

let private candidateof (stated: obj) : Candidate =
    let stated = stated :?> Dictionary<string, obj>

    { Ref = (text stated "ref").Value
      Pos = int (get stated "pos" :?> double)
      Provides = get stated "provides" }

let private nodeof (stated: obj) : Node =
    let stated = stated :?> Dictionary<string, obj>

    { Ref = (text stated "ref").Value
      Pos = int (get stated "pos" :?> double)
      Provides = items stated "provides"
      Requires = items stated "requires" }

let private sourceof (stated: obj) : Source =
    let stated = stated :?> Dictionary<string, obj>

    match text stated "kind" with
    | Some "module" -> Source.Module(strings stated "prefix")
    | Some "path" -> Source.Path (text stated "dir").Value
    | other -> failwithf "unknown source: %A" other

let private parse (entry: Entry) : Data =
    let ref = Plugin.parseref (get entry "in" :?> string)
    fields [ "name", Text ref.Name; "tag", Text ref.Tag ]

let private format (entry: Entry) : Data =
    match items entry "args" with
    | [ name ] -> Text(Plugin.formatref (name :?> string) null)
    | [ name; tag ] -> Text(Plugin.formatref (name :?> string) (tag :?> string))
    | other -> failwithf "unknown arguments: %A" other

let private env (entry: Entry) : Data =
    let input = given entry

    let result =
        Plugin.applyenv
            { Env = readOnlyDict [ for entry in (map input "env").Value -> entry.Key, entry.Value :?> string ]
              Refs = strings input "refs"
              Reserved = strings input "reserved" }

    fields
        [ match result.Profile with
          | Some profile -> "profile", Text profile
          | None -> ()
          "options", data result.Options
          "active", texts result.Active
          "inactive", texts result.Inactive ]

let private range (entry: Entry) : Data =
    let range = Plugin.parserange (get entry "in" :?> string)
    let parts (major: int64, minor: int64, patch: int64) = Items(List.map (double >> Number) [ major; minor; patch ])
    fields [ "lo", parts range.Lo; "hi", parts range.Hi ]

let private capability (entry: Entry) : Data =
    let input = given entry

    Items
        [ for candidate in
              Plugin.resolvecapability (get input "req") (items input "candidates" |> List.map candidateof) ->
              fields
                  [ "ref", Text candidate.Ref
                    "pos", Number candidate.Pos
                    "provides", data candidate.Provides ] ]

let private graph (entry: Entry) : Data =
    let result = Plugin.resolvegraph (items entry "in" |> List.map nodeof)

    let why (why: Why) : Data =
        match why with
        | Why.Absent -> fields [ "kind", Text "absent" ]
        | Why.Version(range, found) -> fields [ "kind", Text "version"; "range", data range; "found", texts found ]
        | Why.Match(failing, want, found) ->
            fields [ "kind", Text "match"; "failing", Text failing; "want", data want; "found", data found ]
        | Why.Blocked chain -> fields [ "kind", Text "blocked"; "chain", texts chain ]

    fields
        [ "resolved", texts result.Resolved
          "blocked",
          Items
              [ for blocked in result.Blocked ->
                    fields [ "ref", Text blocked.Ref; "unmet", Text blocked.Unmet; "why", why blocked.Why ] ] ]

let private normalize (entry: Entry) : Data =
    let input = given entry

    data (
        Plugin.normalizeconfig
            { Doc = get input "doc"
              Profile = text input "profile"
              Keys = keysof input
              Reserved = strings input "reserved" }
    )

let private options (entry: Entry) : Data =
    let input = given entry

    data (
        Plugin.resolveoptions
            { Ref = (text input "ref").Value
              Shape = get input "shape"
              HostDefaults = get input "hostdefaults"
              Doc = get input "doc"
              Profile = text input "profile"
              Env = get input "env"
              HostOptions = get input "hostoptions"
              LoadOptions = get input "loadoptions"
              Patch = get input "patch" }
    )

let private command (entry: Entry) : Data =
    match get entry "in" with
    | :? List<obj> as commands -> drive [ for command in commands -> command :?> Dictionary<string, obj> ]
    | _ -> failwith "driver entry without a command list in `in`"

/// What a group of a section calls. A group without a subject is a failure:
/// one that is silently not run would look like a pass.
let private subject (section: string) (group: string) : (Entry -> Data) option =
    match section, group with
    | "ref", ("parse" | "parsebad") -> Some parse
    | "ref", ("format" | "formatbad") -> Some format
    | "ref", "canon" -> Some(fun entry -> Text(Plugin.canonref (get entry "in" :?> string)))
    | "ref", ("name" | "bound") -> Some(fun entry -> Flag(Plugin.checkname (get entry "in" :?> string)))
    | "ref", ("tag" | "boundtag") -> Some(fun entry -> Flag(Plugin.checktag (get entry "in" :?> string)))
    | "env", ("option" | "value" | "toggle" | "profile" | "ambiguous" | "reserved") -> Some env
    | "version", ("range" | "rangebad") -> Some range
    | "version", "satisfies" ->
        Some(fun entry ->
            let input = given entry
            Flag(Plugin.satisfies (get input "version" :?> string) (get input "range" :?> string)))
    | "capability", ("match" | "nested" | "rank") -> Some capability
    | "graph", ("resolve" | "blocked") -> Some graph
    | "resolve", "candidates" ->
        Some(fun entry ->
            let input = given entry
            texts (Plugin.resolvecandidates (text input "name").Value (items input "sources" |> List.map sourceof)))
    | "resolve", "from" -> Some(fun entry -> texts (Plugin.resolvefrom (get entry "in" :?> string)))
    | "config", _ when group.StartsWith "norm" -> Some normalize
    | "config", _ when group.StartsWith "opt" -> Some options
    | ("apply" | "declare" | "depend" | "error" | "export" | "lifecycle"), _
    | ("nest" | "order" | "point" | "resource" | "state" | "trace"), _ -> Some command
    | _ -> None

[<EntryPoint>]
let main _ =
    let failures = List<string>()
    let mutable entries = 0

    for section in Corpus.sections do
        for group, set in groups section do
            match subject section group with
            | None -> failures.Add(section + "/" + group + ": no subject")
            | Some subject ->
                for index, entry in List.indexed set do
                    entries <- entries + 1

                    match check entry subject with
                    | Some why ->
                        let label = text entry "id" |> Option.defaultValue (section + "/" + group + "#" + string index)
                        failures.Add(label + ": " + why)
                    | None -> ()

    if SECTIONS <> Corpus.sections then
        failures.Add(sprintf "the sections are %A, and the suite knows %A" Corpus.sections SECTIONS)

    if Number 1.0 <> Corpus.version then
        failures.Add "the corpus PLUGIN.version must be 1"

    if entries < 400 then
        failures.Add("only " + string entries + " corpus entries reached")

    for name, case in Own.cases do
        try
            case ()
        with err ->
            failures.Add(name + ": " + err.Message)

    if 0 = failures.Count then
        printfn
            "fsharp: %d corpus entries across %d sections and %d cases of its own, all pass"
            entries
            Corpus.sections.Length
            Own.cases.Length

        0
    else
        Seq.iter (eprintfn "%s") failures
        eprintfn "\nfsharp: %d failure(s)" failures.Count
        1
