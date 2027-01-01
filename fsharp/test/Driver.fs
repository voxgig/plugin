/// The driver: the probe plugins, and the commands an entry gives a host.
module Voxgig.Plugin.Test.Driver

open System.Collections.Generic
open Voxgig.Plugin
open Voxgig.Plugin.Test.Corpus

let private number (map: Dictionary<string, obj>) (key: string) : int =
    match get map key with
    | :? double as number -> int number
    | _ -> 0

let private count (inst: Instance) : int =
    match get inst.State "count" with
    | :? int as count -> count
    | _ -> 0

let private add (amount: int) (inst: Instance) : unit =
    inst.State["count"] <- count inst + amount

let private nothing: Handler = fun _ _ -> null

let private provide (inst: Instance) : unit =
    for provided in items inst.Options "provides" do
        inst.Provides(provided :?> Dictionary<string, obj>)

/// Fails where the options say so: with a code, or `bare` as any library's
/// error does.
let private boom (at: string) (inst: Instance) : unit =
    if Some at = text inst.Options "fail" then
        let message = "probe failed at " + at

        if true.Equals(get inst.Options "bare") then
            failwith message

        let code = text inst.Options "code" |> Option.defaultValue ("plugin_" + at + "_failed")
        raise (PluginError(code, message))

let private basepoints =
    Map [ "p", PointSpec.Hook; "c", PointSpec.Chain; "v", PointSpec.Provider ]

let private plain (name: string) : Definition =
    { Definition.Named name with
        Define = add 0
        Activate = fun inst -> inst.Acquire() |> ignore }

let rec probes () : Definition list =
    [ { plain "probe" with
          Define =
              fun inst ->
                  add 0 inst

                  inst.Bind(
                      "p",
                      fun _ _ ->
                          add 1 inst
                          null
                  )

                  // Wrapped after `next`, so the answer spells the nesting
                  // from the left, the outermost first.
                  inst.Bind(
                      "c",
                      fun next args ->
                          let wrap =
                              match text inst.Options "wrap" with
                              | None
                              | Some "" -> ":"
                              | Some wrap -> wrap

                          box (wrap + string (next args))
                  )

                  inst.Export("client", inst.Ref)
                  inst.Export("mark", "marked")
                  inst.Export("inst", inst)
                  provide inst
          Activate =
              fun inst ->
                  inst.Acquire() |> ignore

                  if inst.Options.ContainsKey "nest" then
                      let inner =
                          inst.Nest
                              { HostOptions.Default with
                                  Points = basepoints }

                      probes () |> List.iter inner.Define

                      for ref in items inst.Options "nest" do
                          inner.Ready(string ref) |> ignore }

      { plain "noisy" with
          Define =
              fun inst ->
                  add 0 inst
                  boom "define" inst
          Activate =
              fun inst ->
                  inst.Acquire() |> ignore

                  if Some "activate" = text inst.Options "reenter" then
                      inst.Host.Activate inst.Ref |> ignore

                  boom "activate" inst
          Deactivate = boom "deactivate"
          Close = boom "close" }

      { plain "greedy" with
          Define =
              fun inst ->
                  add 0 inst

                  match text inst.Options "early" with
                  | Some "acquire" -> inst.Acquire() |> ignore
                  | Some "release" -> inst.Release ignore
                  | _ -> ()
          Activate =
              fun inst ->
                  let handles = List.init (number inst.Options "acquire") (fun _ -> inst.Acquire())

                  for handle in List.truncate (number inst.Options "release") handles do
                      handle ()

                  if Some "activate" = text inst.Options "bind" then
                      inst.Bind("p", nothing)

                  let unwound = List<obj>()
                  inst.State["unwound"] <- unwound

                  for index in 0 .. number inst.Options "mark" - 1 do
                      inst.Release(fun () ->
                          if true.Equals(get inst.Options "markfail") then
                              failwith ("release failed at " + string index)

                          unwound.Add index)
          Deactivate =
              fun inst ->
                  if Some "deactivate" = text inst.Options "bind" then
                      inst.Bind("p", nothing) }

      { plain "dep" with
          Define =
              fun inst ->
                  add 0 inst
                  provide inst

                  for entry in map inst.Options "exports" |> Option.defaultValue (Dictionary()) do
                      inst.Export(entry.Key, entry.Value)
          Activate =
              fun inst ->
                  inst.Acquire() |> ignore

                  text inst.Options "capof"
                  |> Option.iter (fun name -> inst.Export("cap", Option.toObj (inst.Capability name))) }

      { plain "provider" with
          Define =
              fun inst ->
                  add 0 inst

                  inst.Bind(
                      text inst.Options "point" |> Option.defaultValue "v",
                      fun _ _ ->
                          match inst.Options.TryGetValue "value" with
                          | true, value -> value
                          | _ -> inst.Ref
                  )

                  provide inst }

      plain "slow"
      plain "other"
      plain "adapter"
      plain "late" ]

let private pointof (stated: Dictionary<string, obj>) : PointSpec =
    Seq.fold
        (fun spec (entry: KeyValuePair<string, obj>) ->
            match entry.Key, entry.Value with
            | "kind", (:? string as kind) when "hook" = kind -> { spec with Kind = Kind.Hook }
            | "kind", (:? string as kind) when "chain" = kind -> { spec with Kind = Kind.Chain }
            | "kind", (:? string as kind) when "provider" = kind -> { spec with Kind = Kind.Provider }
            | "mode", (:? string as mode) when "bail" = mode -> { spec with Mode = Mode.Bail }
            | "exclusive", (:? bool as exclusive) -> { spec with Exclusive = exclusive }
            | "default", value -> { spec with Default = value }
            | "pin", (:? Dictionary<string, obj> as pin) ->
                let place (value: obj) =
                    match string value with
                    | "first" -> Place.First
                    | "last" -> Place.Last
                    | "outermost" -> Place.Outermost
                    | "innermost" -> Place.Innermost
                    | other -> failwith ("unknown place: " + other)

                { spec with
                    Pin = Map [ for entry in pin -> entry.Key, place entry.Value ] }
            | key, value -> failwith ("unknown point setting: " + key + ": " + string value))
        PointSpec.Hook
        stated

/// The keys an entry gives a document's parts, or the usual ones.
let keysof (stated: Dictionary<string, obj>) : Keys =
    let usual = HostOptions.Default.Keys
    let keys = map stated "keys" |> Option.defaultValue (Dictionary())

    { Instance = text keys "instance" |> Option.defaultValue usual.Instance
      Default = text keys "default" |> Option.defaultValue usual.Default }

let private hostof (stated: Dictionary<string, obj>) : Host =
    let points =
        map stated "points"
        |> Option.defaultValue (Dictionary())
        |> Seq.fold
            (fun (points: Map<string, PointSpec>) entry ->
                points.Add(entry.Key, pointof (entry.Value :?> Dictionary<string, obj>)))
            basepoints

    Host
        { HostOptions.Default with
            Catalog = Some(Catalog(probes ()))
            Reserved = items stated "reserved" |> List.map string
            Keys = keysof stated
            Defaults = map stated "defaults" |> Option.defaultValue (Dictionary())
            Profile = text stated "profile"
            Points = points
            Dependency =
                match text stated "dependency" with
                | Some "hold" -> Dependency.Hold
                | None
                | Some "restart" -> Dependency.Restart
                | Some other -> failwith ("unknown dependency: " + other) }

let private statuses (list: Map<string, Status>) : Data =
    Fields(list |> Map.map (fun _ status -> Text(string status)))

/// What the host shows after the commands. The result is that of the last
/// command that has one.
let drive (commands: Dictionary<string, obj> list) : Data =
    let mutable host = hostof (Dictionary())
    let mutable result = Null

    for command in commands do
        let need (key: string) : string =
            match text command key with
            | Some text -> text
            | None -> failwith ("driver command without " + key)

        let definition = text command "definition"
        let options = map command "options"
        let order = get command "order"

        try
            match need "do" with
            | "host" -> host <- hostof command
            | "define" ->
                let name = need "name"
                let origin = text command "probe" |> Option.defaultValue name

                let known =
                    probes ()
                    |> List.tryFind (fun probe -> origin = probe.Name)
                    |> Option.defaultValue (Definition.Named name)

                host.Define
                    { known with
                        Name = name
                        Shape = get command "shape" }
            | "declare" ->
                let inst =
                    host.Declare(
                        need "ref",
                        ?definition = definition,
                        ?options = options,
                        order = order,
                        ?tag = text command "tag"
                    )

                result <- Text inst.Ref
            | "hostdeclare" ->
                let inst =
                    host.HostDeclare(
                        need "ref",
                        ?definition = definition,
                        ?options = options,
                        order = order,
                        ?tag = text command "tag"
                    )

                result <- Text inst.Ref
            | "load" ->
                host.Load(need "ref", ?definition = definition, ?options = options, order = order)
                |> ignore
            | "ready" ->
                host.Declare(need "ref", ?definition = definition, ?options = options, order = order)
                |> ignore

                host.Ready(need "ref") |> ignore
            | "activate" -> host.Activate(need "ref") |> ignore
            | "deactivate" -> host.Deactivate(need "ref") |> ignore
            | "unload" -> host.Unload(need "ref")
            | "apply" -> host.Apply(get command "doc", ?profile = text command "profile")
            | "options" -> host.Options(need "ref", (map command "patch").Value)
            | "close" -> host.Close()
            | "list" -> result <- statuses (host.List())
            | "emit" -> result <- data (host.Emit(need "point", get command "arg"))
            | "chain" -> result <- data (host.Call(need "point", get command "arg"))
            | "provider" -> result <- data (host.Provider(need "point", get command "arg"))
            | "shadowed" -> result <- texts (host.Shadowed(need "point"))
            | "export" -> result <- data (host.Exports(need "key"))
            | "capability" -> result <- texts (host.Capability(need "name"))
            | "order" -> result <- texts (host.Order(need "point"))
            | "trace" ->
                result <-
                    Items
                        [ for event in host.Trace() ->
                              fields
                                  [ "ref", Text event.Ref
                                    "event", Text event.Event
                                    "seq", Number event.Seq
                                    "status", Text(string event.Status) ] ]
            | "seq" -> result <- host.Instance(need "ref") |> Option.map (fun inst -> Number inst.Seq) |> Option.defaultValue Null
            | "pos" -> result <- host.Instance(need "ref") |> Option.map (fun inst -> Number inst.Pos) |> Option.defaultValue Null
            | "inner" ->
                result <-
                    host.Instance(need "ref")
                    |> Option.bind _.Inner
                    |> Option.map (fun inner -> statuses (inner.List()))
                    |> Option.defaultValue Null
            | "call" ->
                match need "method", host.Instance(need "ref") with
                | _, None -> raise (PluginError("plugin_not_loaded", "no such instance"))
                | "bump", Some inst -> add 1 inst
                | "count", Some inst -> result <- Number(count inst)
                | "unwound", Some inst -> result <- Items [ for index in items inst.State "unwound" -> data index ]
                | "position", Some inst ->
                    let position = host.PositionOf(inst.Ref, need "point")

                    result <-
                        fields
                            [ "index", Number position.Index
                              "count", Number position.Count
                              "outermost", Flag position.Outermost
                              "innermost", Flag position.Innermost ]
                | "stray", Some inst -> (host.Exports(inst.Ref + "/inst") :?> Instance).Release ignore
                | other, _ -> failwith ("unknown driver method: " + other)
            | other -> failwith ("unknown driver command: " + other)
        with _ when true.Equals(get command "catch") ->
            ()

    let shown = host.Observable()

    fields
        [ "status", statuses shown.Status
          "open", Number shown.Open
          "log", texts shown.Log
          "result", result ]
