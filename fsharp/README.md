# voxgig/plugin — fsharp

The fsharp port of [voxgig/plugin](../README.md). It is a **port**, not
an independent implementation: behaviour is defined by `typescript/`, and
`spec/plugin.json`, the same corpus every port runs, is the arbiter.

```bash
make build     # compile the library and the suite, warnings as errors
make test      # the corpus, all 19 sections, and the port's own cases
make inspect   # toolchain version
make clean
```

.NET 8, and **no package references**. `System.Text.Json` is part of
.NET, and `FSharp.Core`, the library that every F# program needs, comes
with the SDK. So every target runs offline.

## Layout

| | |
|---|---|
| `src/Value.fs` | how the library reads data |
| `src/Json.fs` | the JSON reader and writer |
| `src/Types.fs` | the ref, the status, and the error type |
| `src/Host.fs` | the definition, the catalog, the instance, and the host |
| `src/*.fs` | the rest of the library, one file per §-area |
| `src/Plugin.fs` | the canonical functions, by their canonical names |
| `test/Driver.fs` | the driver (DOCS.md §4) and the probe catalog |
| `test/Corpus.fs`, `test/Runner.fs` | the corpus runner |
| `test/Own.fs` | the cases that a corpus in JSON cannot state |

F# compiles a file against the files before it, so each project lists its
sources in order.

## Using it

A definition is a record with functions in it. Start from
`Definition.Named` and set what the plugin needs:

```fsharp
open Voxgig.Plugin

let retry =
    { Definition.Named "retry" with
        Shape = Json.map [ "attempts", 3 ]
        Define =
            fun inst ->
                inst.State["calls"] <- 0

                inst.Bind(
                    "request",
                    fun next args ->
                        inst.State["calls"] <- 1 + unbox<int> inst.State["calls"]
                        next args
                )
        Activate = fun inst -> inst.Acquire() |> ignore }

let host =
    Host
        { HostOptions.Default with
            Catalog = Some(Catalog [ retry ])
            Points = Map [ "request", PointSpec.Chain ] }

host.Ready "retry$fast" |> ignore
host.Call("request", "hello") // "hello"
host.Order "request" // ["retry$fast"]

host.Deactivate "retry$fast" |> ignore
host.List() // map [("retry$fast", Loaded)]
```

`PointSpec.Hook`, `PointSpec.Chain`, and `PointSpec.Provider` start a
point the same way. A chain without a `Base` of its own answers with its
first argument, as this one does.

`Plugin` holds the canonical functions under their canonical names:

```fsharp
Plugin.parseref "retry$fast" // { Name = "retry"
//   Tag = "fast" }
Plugin.satisfies "2.3" "~2.1" // false
Plugin.encoderef "retry$fast" // "RETRY__FAST"
```

### Data

A document and its options are data, and `Json.parse` makes it from text:

```fsharp
let doc = Json.parse """{ "instance": { "retry$slow": { "options": { "attempts": 5 } } } }"""

host.Apply doc

let slow = host.Instance("retry$slow").Value
slow.Options["attempts"] // 5.0
```

`Json.map` and `Json.list` make it in code. A map is a
`Dictionary<string, obj>` and a list a `List<obj>`, and the library reads
nothing else as one: an F# list, a `Map`, or a record is a value that an
option can hold, and no part of a document. A number can be an integer of
8 to 64 bits, a `single`, a `double`, or a `decimal`. `Json.parse` makes
each a `double`.

### Errors

Every error of §12 is a `PluginError`. It carries the `Code` that the
corpus compares by, and the `Details` that its message lists. Where a
lifecycle callback raised another exception, that is the `InnerException`.

```fsharp
let code =
    try
        host.Ready "cache" |> ignore
        "none"
    with :? PluginError as err ->
        err.Code // "plugin_unknown_definition"
```

## What F# decided

- **A mutable map, in a language that prefers the other kind.** §9.4's
  refill empties an options map and fills it again in place, so that a
  plugin that kept the map reads the new options. An F# `Map` would be
  replaced, and the plugin would read the old one.
- **Four types in one recursive group.** A definition's functions take an
  instance, which knows its host, which holds a catalog of definitions. F#
  allows that within one file only, and it is why `Host.fs` is the longest.
- **Exact positions, by the language.** F# compares strings by their UTF-16
  code units, as the canonical does, so no sort here names a comparer.
  `List.sortBy` is stable, and §7's last tie-break depends on that.
- **Two numbers of two types are one number.** A boxed `3` and a boxed
  `3.0` are not equal in .NET. `same` in `src/Value.fs` compares them by
  value, and a `bool` is never a number.

A host is not safe to use from two threads at once.
