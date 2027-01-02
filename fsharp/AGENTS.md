# AGENTS.md — the fsharp port

Read [`../AGENTS.md`](../AGENTS.md) first. The prime directives there are
not negotiable here: **TypeScript is canonical**, **the corpus is the
contract**, **change canonical first then propagate**, and **never weaken
the corpus to make this port pass**.

## The rule that matters most here

**A disagreement with the corpus is this port's bug — until you have
established it is the canonical's.** Both happen;
[`../doc/plan/handover.md`](../doc/plan/handover.md) §13 has the running
list.

**Read `typescript/src/`, not `csharp/`.** This port was written from the
canonical. The two .NET ports share a runtime and no design: `csharp/`
keeps every number as a `double` and every map in a `SortedDictionary`,
and neither holds here.

## Fsharp-specific traps

**Two boxed numbers of two types are not equal.** `box 3 = box 3.0` is
false, and a host that builds its document in code gives numbers of every
.NET type. Read one with the `JNum` pattern and compare with `same`, both
in `src/Value.fs`. `JNum` refuses a `bool`, so the type-strict `match` rule
needs no guard of its own.

**A map is a `Dictionary<string, obj>`, a list a `List<obj>`, and nothing
else is either.** `JMap` and `JList` test for those two types. Data that
the library makes has to be one of them, or the next reader passes over it
as an opaque value.

**A .NET pattern is not a JavaScript one.** `$` also matches before a last
newline, so an anchor is `\z`; `\d` and `\w` take the digits and letters of
every script, so a class is spelled out.

**Neither of .NET's number readers is right for every JSON number.**
`Utf8JsonReader.GetDouble` rounds some ties of many digits up, and
`Double.Parse` takes an exponent written far out for zero or for infinite.
`nearest` in `src/Json.fs` reads the text of a number, and nothing else
should.

**The culture is in `ToString`, `Parse`, `ToUpper`, and `StartsWith`.**
Name the invariant one, or `StringComparison.Ordinal`. F#'s own `=`,
`compare`, and `List.sort` take strings by code unit, as the canonical
does; a LINQ `OrderBy` in their place would sort by the culture.

**A stack overflow ends the process**, where the canonical raises an error
that a host can catch. So a function that follows data or requirements
down calls `RuntimeHelpers.EnsureSufficientExecutionStack()` first.

**`PriorityQueue` is not stable, and `List.sortBy` is.** The queue in
`src/Order.fs` has a running count as its last key, for bindings that share
a band and a position.

**A string literal cannot hold half a surrogate pair.** The compiler puts
U+FFFD there. A test builds one from a `char`.

**Nothing here is `async` or a `task`.** §18 makes the host settle
transitions eagerly, so a callback that returned a `Task` would hand the
host something it is specified not to await.

**This port does not claim thread safety** (ADR-2).

## Where this port does not do as the canonical

A document can hold a value of a wrong type. The canonical answers it as
JavaScript happens to, often with a bare `TypeError`. This port has one
answer for each, and a case for it in `test/Own.fs`:

- `requires` or `optional` as one item is a list of that item, and an item
  without a name is never met.
- `match: null` asks for nothing.
- `version: null` states no version.
- An environment value gives way to a longer path, whatever it is.

`Unmet` is computed when it is read, so it is right after a provider went
as well.

## What the corpus cannot currently distinguish

A third of the faults that change an answer pass every corpus entry. They
are in these places, and `test/Own.fs` has the cases for them:

- what JSON cannot state: a number type, NaN, a value that is no data, a
  culture, half a surrogate pair, data deeper than the stack;
- how `Json.text` writes, which an entry sees only inside an error's
  message;
- `Options` on a live instance, and `Reconfigure`;
- a transition from inside a callback, for every verb but `Activate`;
- what a later document changes on an instance that is there already;
- the `Details` of an error, and the order of the refs in them;
- that each instance of a long or a doubled chain is looked at once, and
  that pending instances settle in the call that made it possible.

Run a new case on `typescript/dist/` before you write down what it expects.

## Local shape

- One file per §-area, in the order `src/Plugin.fsproj` lists them: a file
  sees only the files before it. `src/Plugin.fs` is the last, and gives the
  canonical names.
- The modules are `internal`. What is public is the types and `Plugin`.
- `Definition`, `Catalog`, `Instance` and `Host` know each other, so they
  are one recursive group in `src/Host.fs`.
- What a plugin may not set is an `internal` member of `Instance`: its
  status, its position, its scope.
- The suite is an EXE. `test/Corpus.fs` has its own JSON reader, its own
  types and its own equality, since a runner built on the library would
  pass what the library gets wrong.
- The compiler is the linter: warnings are errors, an unused name among
  them.

## Adding a corpus section

Add it to `SECTIONS` in `test/Runner.fs`, and give each of its groups a
subject there. The runner fails on a group without a subject, and on a
section that `SECTIONS` does not name. A section or group silently not run
is worse than a failing one.
