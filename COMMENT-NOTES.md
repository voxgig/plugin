# Implementation rationale

Host transitions are sequential and reconciliation reaches a fixed point eagerly. Reentrant lifecycle transitions are rejected. These properties allow the same lifecycle semantics in runtimes with different concurrency mechanisms.

Capability providers are ranked by descending version, ascending priority, then declaration position. Point-binding order bands do not rank capabilities: a provider may have several bindings or no bindings.

Rust drops RefCell borrows before invoking callbacks. Holding a borrow over plugin code can turn a lifecycle operation into a panic.

Sources: [host](typescript/src/Host.ts), [capability resolution](go/plugin/capability.go), [Rust guide](rust/AGENTS.md).

Corpus shape validation is separate from JSON generation so optional empty containers retain their assertion meaning. The runner checks cross-field relationships and nonempty test groups. Artifact validation checks that the corpus version marker exists; unification alone can fill an absent marker.

Option merge treats only a plain object as a map, as struct's `merge` does: an object whose constructor is `Object`, or that has none. A class instance or a `Date` is a value, kept as given rather than copied or merged into, so an option a host builds in code keeps its methods. Python and Go reach the same rule through their own map types; Elixir excludes structs and Clojure records, both of which are maps to the language. The corpus is JSON and cannot hold such a value, so each port pins it in a unit test.

Sources: [config](typescript/src/Config.ts), [merge semantics](docs/design/plugin.md).
