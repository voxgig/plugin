# voxgig/plugin — go

The go port of [voxgig/plugin](../README.md). It is a **port**, not an
independent implementation: behaviour is defined by `typescript/`, and
`spec/plugin.json` — the same corpus every port runs — is the arbiter.

```bash
make build     # go build + go vet
make test      # the corpus, all 19 sections
make inspect   # toolchain version
make clean
```

No dependencies. `go.mod` asks for 1.21 and nothing else.

## Layout

| | |
|---|---|
| `plugin/` | the library |
| `test/` | the driver (DOCS.md §4), the corpus runner, and the tests |

## Using it

Go is **tier S** (§10.3): static-only registration. Definitions reach a
host either as an explicit list or through `Catalog.Add` from an
`init()`, and there is no dynamic module loading — `ResolveCandidates`
still answers which module ids a host *would* try, because that is what
the corpus pins and it is the same answer in every language.

```go
catalog, err := plugin.MakeCatalog(plugin.Definition{
    Name: "retry",
    Define: func(i *plugin.Inst) error {
        return i.Bind("request", func(args ...any) any {
            next, _ := args[0].(plugin.BindFn)
            return next(args[1:]...)
        }, 0)
    },
})

host := plugin.MakeHost(plugin.HostOptions{
    Catalog: catalog,
    Points: map[string]plugin.Spec{
        "request": {Kind: plugin.KindChain, Base: transport},
    },
})

_, err = host.Ready("retry$fast")
```

## What a number is

A number in a document is any of Go's integer and float types, or the
`json.Number` that a decoder told `UseNumber` gives. A `json.Number` is
read as `JSON.parse` reads its text: one past a double's range is
infinite, and text that is no JSON number is no number. A `*big.Int` or
a `*big.Float` is no number.

A provider's `Priority` is a `*float64`, as an order block's `Band` is:
nil is none given. A priority that is no number in a document decodes
to nil and not to an error.

A number is written as the canonical writes it, in an error's message
and where `json.Marshal` encodes an `OrderBlock`, an `OrderRef` or a
`Why`: the fewest digits that read back, `0` for negative zero, and
`null` for NaN and an infinity, which `encoding/json` refuses. A whole
number of one of Go's integer types is written as the double nearest it,
so `9007199254740993` is `9007199254740992`.

## Two things this port does differently, on purpose

**Errors are returned, not raised.** Every fallible function returns
`error`, and a lifecycle callback returns `error` where the canonical
throws. The corpus compares errors by **code** (§12) and never by
message, so this is invisible to it: `plugin.CodeOf(err)` reads the code
off a `*PluginError`.

The one place it shows through: **a binding cannot raise.** `BindFn`
returns `any`, and a binding that wants to fail returns an `error`
value, which §6.1's collecting hook modes gather.

**One `BindFn` type serves all three point kinds.** A chain's `next` is
simply its first argument, exactly as in the canonical. Three distinct
func types would read better in isolation and cannot be used: the
corpus binds the same probe function to a hook point in one entry and a
provider point in the next.

Writing this port also found three defects in the canonical, each fixed
there and pinned by a corpus entry since.
