/// The corpus, and how an entry of it is judged.
///
/// JSON, types and equality come from the language here and never from the
/// library: a runner built on the port would pass what the port gets wrong.
module Voxgig.Plugin.Test.Corpus

open System
open System.Collections.Generic
open System.IO
open System.Text.Json
open System.Text.RegularExpressions
open Voxgig.Plugin

type Entry = Dictionary<string, obj>

/// A value to compare, which F# does by itself: the order of a map's keys
/// does not matter, and that of a list's items does.
type Data =
    | Null
    | Flag of bool
    | Number of double
    | Text of string
    | Items of Data list
    | Fields of Map<string, Data>

let rec private read (element: JsonElement) : obj =
    match element.ValueKind with
    | JsonValueKind.Object ->
        let map = Dictionary<string, obj>()

        for entry in element.EnumerateObject() do
            map[entry.Name] <- read entry.Value

        map
    | JsonValueKind.Array -> List<obj>(Seq.map read (element.EnumerateArray()))
    | JsonValueKind.String -> element.GetString()
    | JsonValueKind.Number -> element.GetDouble()
    | JsonValueKind.True -> true
    | JsonValueKind.False -> false
    | _ -> null

let rec data (value: obj) : Data =
    match value with
    | null -> Null
    | :? bool as flag -> Flag flag
    | :? double as number -> Number number
    | :? int as number -> Number(double number)
    | :? string as text -> Text text
    | :? Dictionary<string, obj> as map -> Fields(Map [ for entry in map -> entry.Key, data entry.Value ])
    | :? List<obj> as list -> Items [ for item in list -> data item ]
    | other -> failwith ("not data: " + string (other.GetType()))

let fields (entries: (string * Data) list) : Data = Fields(Map entries)
let texts (items: string list) : Data = Items(List.map Text items)

/// The value of a key, or null.
let get (map: Dictionary<string, obj>) (key: string) : obj =
    match map.TryGetValue key with
    | true, value -> value
    | _ -> null

let text (map: Dictionary<string, obj>) (key: string) : string option =
    match get map key with
    | :? string as text -> Some text
    | _ -> None

let items (map: Dictionary<string, obj>) (key: string) : obj list =
    match get map key with
    | :? List<obj> as list -> List.ofSeq list
    | _ -> []

let map (map: Dictionary<string, obj>) (key: string) : Dictionary<string, obj> option =
    match get map key with
    | :? Dictionary<string, obj> as map -> Some map
    | _ -> None

/// The value of a JSON text.
let json (source: string) : obj =
    read (JsonDocument.Parse source).RootElement

let private spec: Dictionary<string, obj> =
    Path.Combine(__SOURCE_DIRECTORY__, "..", "..", "spec", "plugin.json")
    |> File.ReadAllText
    |> json
    :?> Dictionary<string, obj>

let private primary = (map spec "primary").Value

/// The metadata that turns on the strict reading of an entry.
let version: Data =
    map spec "PLUGIN" |> Option.map (fun meta -> data (get meta "version")) |> Option.defaultValue Null

let sections: string list = List.sort (List.ofSeq primary.Keys)

let groups (section: string) : (string * Entry list) list =
    [ for group in (map primary section).Value do
          match group.Value with
          | :? Dictionary<string, obj> as body when body.ContainsKey "set" ->
              group.Key, items body "set" |> List.map (fun entry -> entry :?> Entry)
          | _ -> () ]

/// Each key the pattern names must agree, and what it does not name is free.
let rec matches (pattern: Data) (actual: Data option) : bool =
    match pattern, actual with
    | Text "__EXISTS__", _ -> actual.IsSome
    | Text "__UNDEF__", _ -> actual.IsNone
    | Text "__NULL__", _ -> Some Null = actual
    | Text regex, _ when 2 < regex.Length && regex.StartsWith '/' && regex.EndsWith '/' ->
        match actual with
        | Some(Text text) -> Regex.IsMatch(text, regex.Substring(1, regex.Length - 2))
        | _ -> false
    | Items wants, Some(Items gots) ->
        wants.Length = gots.Length
        && List.forall2 (fun want got -> matches want (Some got)) wants gots
    | Fields wants, Some(Fields gots) -> wants |> Map.forall (fun key want -> matches want (gots.TryFind key))
    | _ -> Some pattern = actual

/// Why an entry fails, or none.
let check (entry: Entry) (subject: Entry -> Data) : string option =
    let stated (key: string) =
        match entry.TryGetValue key with
        | true, value -> Some(data value)
        | _ -> None

    let differs (pattern: Data option) (actual: Data) : string option =
        pattern
        |> Option.filter (fun pattern -> not (matches pattern (Some actual)))
        |> Option.map (fun pattern -> sprintf "did not match %A, got %A" pattern actual)

    let outcome =
        try
            Ok(subject entry)
        with err ->
            Error err

    match stated "err", stated "out", outcome with
    | Some _, Some _, _ -> Some "entry has both err and out"
    | None, None, _ when (stated "match").IsNone -> Some "entry asserts nothing"
    | Some _, _, Ok value -> Some(sprintf "expected a raise, got %A" value)
    | None, _, Error err -> Some("unexpected raise: " + err.Message)
    | Some want, _, Error err ->
        let code, name =
            match err with
            | :? PluginError as err -> err.Code, "PluginError"
            | err -> "", err.GetType().Name

        if Flag true <> want && Text code <> want then
            Some(sprintf "expected %A, got %s (%s)" want code err.Message)
        else
            differs
                (stated "match")
                (fields [ "err", fields [ "code", Text code; "message", Text err.Message; "name", Text name ] ])
    | None, out, Ok value ->
        match out with
        | Some want when want <> value -> Some(sprintf "expected %A, got %A" want value)
        | _ -> differs (stated "match") (fields [ "in", data (get entry "in"); "out", value ])
