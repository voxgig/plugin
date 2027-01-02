# Voxgig Plugin — the full guide

> One plugin architecture, defined once and ported to every language.

This is the in-depth, language-neutral companion to the
[`README.md`](./README.md) overview, and it is **also the driver
contract**: the probe behaviours it specifies are as much a part of the
conformance corpus as the runner is (design §15.2).

---

## Status: complete

Every section is written, the driver contract (§4) included: it
specifies what the nineteen corpus sections need, all twenty-four
ports run it, and it is meant to be relied on. A new corpus section
extends it in the same change; it does not rewrite it.

| section | state |
|---|---|
| 1. Tutorial | written |
| 2. How-to guides | written |
| 3. Reference — the canonical API | written, extended per phase |
| 4. The driver contract | written |
| 5. Explanation | written |

[`docs/design/plugin.md`](./docs/design/plugin.md) remains the authority
on anything these disagree about, and the corpus is the authority on
anything the design leaves open.

---

## 1. Tutorial

A first plugin, end to end.

```ts
import { makehost, makecatalog } from '@voxgig/plugin'

// 1. The host declares its extension points. A PLUGIN NEVER MUTATES
//    THE HOST — that inversion is what makes deactivation possible.
const host = makehost({
  catalog: makecatalog([{
    name: 'retry',
    define: (inst) => {
      inst.state.attempts = 0
      inst.bind('request', (next, req) => {
        inst.state.attempts += 1
        return next(req)
      })
      inst.export('attempts', () => inst.state.attempts)
    },
    activate: (inst) => {
      // Anything acquired here is released automatically on deactivate,
      // in reverse. You do not keep a ledger.
      inst.acquire()
    },
  }]),
  points: { request: { kind: 'chain', base: (req) => req } },
})

// 2. Declaring costs nothing — no module loads, no callback runs.
host.declare('retry$fast')
host.list()                      // { 'retry$fast': 'declared' }

// 3. `ready` walks the whole staircase in one call.
host.ready('retry$fast')
host.list()                      // { 'retry$fast': 'live' }

// 4. The binding is now in the chain.
host.call('request', 'hello')
host.order('request')            // ['retry$fast']

// 5. And away again. The binding is removed and the resource released;
//    the plugin's STATE survives, because a rate limiter reactivated
//    ten seconds later must not have forgotten its window.
host.deactivate('retry$fast')
host.order('request')            // []
host.list()                      // { 'retry$fast': 'loaded' }
```

**Two instances of one definition** is the headline feature, and costs
nothing extra:

```ts
host.ready('retry$fast')
host.ready('retry$slow')
host.order('request')            // ['retry$fast', 'retry$slow']
```

The name is always the definition and the tag says which one, so a
registry groups by the part before the `$` and a config file's key is
its own documentation.


## 2. How-to guides

### Order two plugins relative to each other

Prefer a **constraint**, which says what you mean:

```json
{ "instance": { "audit": { "order": { "after": "auth" } } } }
```

Reach for a **band** only for a genuine cross-cutting layer — "the base
transport wrapper is band 100" — said once by the host instead of by
every plugin. Constraints beat bands in the sort precisely so the
correct tool wins when both are present.

> **A band chosen by trial and error to fix an ordering bug is a bug
> wearing a number.** Bands are OSGi start levels and carry the same
> hazard: bump the number until it works, ship it, and leave a system
> whose startup order is a pile of magic constants nobody can safely
> change.

### Depend on something

Depend on a **capability**, not a ref — you need something that can do
the job, and which instance is doing it is exactly the configuration
detail your plugin must not care about.

```ts
inst.provides({ name: 'store', version: '2.3', attrs: { durable: true } })
```
```json
{ "requires": [{ "name": "store", "range": "2.1", "match": { "durable": true } }] }
```

If no provider is live yet your instance sits in `pending`, and the host
activates it the moment one arrives. **Activation is a standing request,
not a one-shot event**, so you never poll and never retry.

Write `range: '2.1'` if you merely *call* the store. Write `~2.1` if you
*implement* it for someone else to call — adding a method to an
interface is a minor bump that breaks every provider and no consumer.

**Say what you can cope with.** Two axes, both per requirement:

```json
{ "requires": [
  { "name": "store" },
  { "name": "metrics", "optional": true, "policy": "dynamic" }
] }
```

| | `static` (default) | `dynamic` |
|---|---|---|
| **mandatory** (default) | unmet → `pending`; lost → back to `pending`, recursively | unmet → `pending`; lost → **stays `live`**, notified |
| **`optional: true`** | never gates activation; a change deactivates and reactivates | never gates activation; a change is a notification |

`dynamic` says **in writing** that you can survive your provider being
swapped underneath you. It is not the default because most plugins
cannot, and the cost of wrongly assuming they can is a live instance
holding a dead reference. It is a statement about surviving a *swap*,
not about starting with nothing — a mandatory `dynamic` requirement
still waits in `pending` for its first provider.

The axes are read at two levels and **the per-requirement one wins**;
an instance-level `policy` or `optional` list is how a *document* sets a
default for all of them. Only the per-requirement form can say "static
on the store, dynamic on the metrics", which is the ordinary case.

**When a provider goes away, its consumers go down first** — before the
provider's own `deactivate` runs and before its scope unwinds — so your
teardown can still call the thing you are about to lose. Flushing a
buffer to the store is exactly what a `deactivate` callback is for.

A cycle through restart-causing requirements is
`plugin_dependency_cycle`, raised at **load**: A comes up, B restarts,
which changes B's capability, which restarts A, indefinitely. Only
`dynamic` *optional* edges are excluded — two plugins that optionally
and dynamically consume each other both activate happily and neither
restarts, so nothing oscillates.

For the strict reading, `makeHost({ dependency: 'hold' })` makes
deactivating a required instance `plugin_dependency_held`, naming the
holders. It guards *ad-hoc* deactivation only: `close()` and an `apply`
plan removing the holders too are coordinated teardowns and proceed,
consumers first.

### Expose a programmatic API

A plugin can offer the application more than the host's own vocabulary.
**Export it.** `inst.export(key, value)` during `define` publishes a
value; `host.exports('<ref>/<key>')` reads it back.

```ts
define: (inst) => {
  const store = openstore(inst.options)
  // A CLOSURE, not `store.read` lifted off the object: a method that
  // reads `this` loses its receiver the moment it is copied, and the
  // host calls what it is handed.
  inst.export('provider', { read: (name) => store.read(name) })
  inst.export('admin', store)
}
```
```ts
const admin = host.exports('store$main/admin')
admin.write('api.token', 'tok01')
```

**The spec splits at the LAST `/`**, so a scoped definition works:
`@acme/store/admin` is the ref `@acme/store` with the key `admin`. §4
permits `/` in a name and `resolvecandidates` resolves a scoped name
verbatim, so the first-slash split left those definitions with no
spelling for their exports at all. The cost is that **an export key may
not contain `/`** — one separator cannot serve both.

**A definition may publish as many as it likes**, and the host treats
them identically. Two is the usual shape: one the host or its framework
consumes, one the application does. A definition that publishes only
what the framework wants leaves an application with no way to reach
anything else the plugin can do.

**The unqualified alias is what makes this pleasant to call.**
`store/admin` resolves to the untagged instance **if that one exports
the key**; if not, and exactly one tagged instance does, it resolves to
that one; if two do, it is `plugin_export_ambiguous`, naming both. The
key filters the candidates before the tag does, so an untagged instance
that publishes something else entirely does not shadow the tagged one
that publishes this. A library can therefore offer `adminof(host)` and
have it work whether the store was configured as `store` or as
`store$main` — and say so rather than pick one when there are two.

**Exports of a `loaded` instance are visible**, before activation and
after deactivation — `export/key#loaded-visible` pins it. They are
declared in `define`, they are data, and
hiding them would make the loaded state useless for introspection. An
export whose value only means something while the instance is live is
the plugin's to signal, and the convention is a getter closing over
`inst.state`.

Export for the **application**. For another plugin, declare a
**capability** (*Depend on something*, preceding) as well — **not
instead**. The two do different jobs and a provider needs both:
`inst.provides` records what this instance is and what rank it has, and
`host.capability(name)` answers with provider REFS, so neither carries a
callable value. The capability is the edge the host resolves, orders,
and can restart a consumer over; the API itself still travels as an
export, or as a binding on an extension point. A provider that declares
a capability and exports nothing leaves its consumer with a name and
nothing to call. Going the other way — an export with no capability
declared — gets a reference the lifecycle knows nothing about.

On the consuming side, `inst.capability(name)` answers with the ref of
the provider THIS instance is bound to, for one of its own declared
requirements, or absent when nothing provides it — pair it with
`host.exports(ref + '/key')` to reach the API. It is a different
question from `host.capability(name)`, which ranks every live provider:
rebinding is reluctant (*Depend on something*, preceding), so an
instance keeps a provider that a newcomer outranks and the two answers
part company.

The worked example is
[sekreto](https://github.com/voxgig/sekreto)'s mini vault, where each
provider kind is a definition and the vault is the one that is written
to as well as read: it exports `provider` for the chain and `vault` for
the application, and ships a one-line `vaultof(secrets)` over the
preceding alias rule.

### Hold a resource

Acquire in `activate` and forget about it:

```ts
activate: (inst) => {
  const sock = net.connect(inst.options.addr)
  inst.release(() => sock.destroy())
}
```

The scope unwinds in reverse on `deactivate`, on a failed partial
activation, and on host close. **You cannot forget to release what you
never registered.**

### Substitute rather than wrap

Bind innermost and do not call `next`:

```ts
inst.bind('request', (next, req) => myOwnTransport(req))
```

The host's base stays reachable, the substitution is visible in
`host.order(point)` like every other link, and nothing needs a declared
"this one is a base" role.

### Turn something off in production without a deploy

```
VOXGIG_PLUGIN_INACTIVE=stripe$test
```

`INACTIVE` wins over everything. If the ref collides with another in the
environment encoding the host names both — at startup, not when the
variable is first read.

### Port to a new language

1. `parseref`, `formatref`, `checkname`, `checktag` — pass `ref`. It is
   the first section a port passes and needs no host.
2. `normalizeconfig`, `resolveoptions` — pass `config`.
3. The other pure sections: `env`, `version`, `capability`, `graph`,
   `resolve`. Still no host.
4. The driver (§4), then the driver sections.

**Do not skip an entry you cannot pass.** A divergence is a thing to
report, not a case to filter — filtering inverts the one mechanism
keeping twenty implementations in agreement.


## 3. Reference

The canonical surface `make parity` checks. Everything else is a method
on the host or the instance — small on purpose (§19), because a library
that grows a public entry point per feature is one twenty ports pay for
twice.

| | |
|---|---|
| `parseref(str)` | `stripe$test` → `{name, tag}`. Canonicalizing; splits on the FIRST `$`. |
| `formatref(name, tag)` | The pair → the written form. An empty tag never writes the separator. |
| `checkname(str)` | `^[a-zA-Z@][a-zA-Z0-9.~_\-/]*$`, max 1024. |
| `checktag(str)` | `^[a-zA-Z0-9.~_-]+$`, max 1024, or empty. A tag may start with a digit; a name may not. |
| `normalizeconfig({doc, profile?, keys?, reserved?})` | Structure and entry keys. **Does not merge options.** |
| `resolveoptions({ref, shape?, …})` | §9.3's ten levels, honouring the shape's `$MERGE`. |
| `resolveorder(bindings, pin?)` | Constraints, then bands, then `pos`. |
| `resolvecandidates(name, sources?)` | Name → module ids, in order. A scoped name resolves verbatim only. |
| `applyenv({env, refs, reserved?})` | `VOXGIG_PLUGIN_*`. Needs the ref set: the encoding is lossy. |
| `makehost(options?)` | The host. |
| `makecatalog(defs?)` | The definition registry. Option shapes are validated **here**. |

**`normalizeconfig` does not merge options, and cannot.** It merges the
entry keys (`active`, `start`, `order`) and leaves option data as
`optionlayers` — levels 3–6 present, in ladder order. §9.4 makes merge
behaviour a property of the definition's option *shape*, which
normalization has never seen; flattening the layers would make
`$MERGE: append` unimplementable at load time.

### The host

The lifecycle is `declare` `load` `activate` `deactivate` `unload`
`ready` `apply` `options` `close`. The points are `emit` `call` `provider`
`shadowed` `order`. Observation is `list` `instance` `exports` `capability`
`trace`, and **none of it advances the state**.

### The instance

`bind(point, fn)` `export(key, value)` `provides(cap)` `acquire()`
`release(fn)` `position(point)` `nest(options?)`, plus `ref` `name`
`tag` `options` `state`.

### Errors

```
plugin/<code>: <text> [<key>=<value> …]
```

Fields appear in a fixed order — `host`, `ref`, `name`, `tag`, `point`,
`key`, `capability`, `range`, `version`, `match`, `candidates`, `cycle`,
`holders`, `refs`, `path`, `cause` — omitting those that do not apply,
and rendered as compact JSON so a value containing a space or a bracket
cannot break a parser.

A number is written as `JSON.stringify` writes it, in every port: the
fewest digits that read back to the same double, plain from `1e-6` up to
`1e21` and with an exponent outside that (`1e+21`, `1e-7`), `0` for
negative zero, and `null` for NaN and an infinity. A finite number in
the text of a `$MERGE` message is written the same way.

**Compare by code, never by wording.** A port's language is its own
business; pinning the words would make every translation a corpus
change. The *format* is what makes a log searchable across twenty
languages.


## 4. The driver contract

**Complete: it covers every driver section in the corpus.**

Design §15.3 marks eleven of the nineteen sections as *driver* rather
than pure data, and `error` as both. A port cannot run them from corpus
files alone: it needs the probe catalog, the command vocabulary, and the
canonical observable, and none of those belong in the corpus. They are
here.

The contract first shipped with `lifecycle` and `order`, the two
sections voxgig/station was owed early
([the plan](https://github.com/voxgig/station/blob/main/docs/design/station-and-plugin-plan.md)
§3, C2), because shipping them without it would have handed station's
ports two suites they could each implement differently — which is
precisely the drift an early corpus exists to prevent. The other driver
sections followed against the same contract, and all twenty-four ports
run the whole of it. One question it records is still open, whether a
host should ever await a callback (§4.3, `slow`), and that is a
question for the design rather than a gap in the contract.

### 4.1 How a driver entry runs

A driver entry carries **`cmd`**, a list of commands, in place of the
`in`/`args` a pure entry uses. The driver:

1. builds a fresh host,
2. runs each command in order,
3. stops at the first command that raises, and
4. returns **one observable map** (§4.4).

`out` compares against that whole map; `match` asserts on part of it;
`err` matches the code of the raise that stopped the run. `err` beside
`out` is invalid, exactly as for a pure entry.

**A command may carry `catch: true`, and §5.2 forces it.** That section's
central claim is that a failed instance *remains registered and
inspectable*, visible rather than vanished, and a run that stops at
the raise can never observe it. A
command marked `catch` records its raise and the run continues, so the
observable afterwards shows `failed` in `status` and whatever the scope
unwound in `open`. Without it the corpus could pin that activation
raises, or that the instance survives, but never both.

A command is a **map with a `do` key** naming the verb, plus that verb's
own keys:

```json
{ "cmd": [
    { "do": "define", "name": "probe" },
    { "do": "load",   "ref": "probe$a" },
    { "do": "activate", "ref": "probe$a" }
] }
```

A map rather than a positional list, because the verbs do not share an
argument shape and a positional form would make every optional argument
a counting exercise in twenty languages.

### 4.2 The command vocabulary

**Twenty-five verbs**, each one dispatched by the canonical driver and
used by the corpus, as design §15.2 lists them. `ready` is §5.1's
forward path, which the `declare` section pins; `declare` and
`hostdeclare` make the declaration itself; `chain` and `shadowed` serve
the point kinds of §6; `capability` and `trace` observe (§11.1, §13);
and `seq`, `pos` and `inner` read an instance's own record. There is
no `env` verb: the `env` section is pure data, run through `applyenv`.

Every port implements all of them; a section that never uses one still
needs it present, because the next section will.

| `do` | keys | effect |
|---|---|---|
| `host` | `reserved?`, `keys?`, `defaults?`, `profile?`, `points?`, `dependency?` | rebuild the host with these construction options, discarding the current one. `points` declares extension points and their `kind`/`pin` (§7). `dependency` is `restart` (the default) or `hold` (§11.3). Only valid as the **first** command. |
| `define` | `name`, `probe?`, `shape?` | register a definition in the catalog (§10.1). `name` is what the definition is CALLED — the name a ref resolves by. `probe` names the probe whose callbacks back it (§4.3), defaulting to `name` itself, so `{name: 'noisy'}` gets the `noisy` probe and `{name: 'adapter', probe: 'noisy'}` registers noisy's behaviour under another name. `shape` is the option shape, **validated here rather than at resolution** (§9.4), which is what `declare/shape` pins. |
| `declare` | `ref`, `tag?`, `options?`, `order?`, `definition?` | declare the instance without loading it, leaving it `declared` (§5.1); a `tag` of `?` asks the host to assign one. The canonical ref becomes `result`. |
| `load` | `ref`, `options?`, `order?`, `definition?` | declare if absent, then load. `order` is the instance's ordering block (§4.4); `definition` names the catalog entry when it differs from the ref's name. |
| `ready` | `ref`, `options?`, `order?`, `definition?` | declare if absent, then run the whole forward path in one call (§5.1) |
| `hostdeclare` | `ref`, `tag?`, `options?`, `order?`, `definition?` | §9.1's **host-owned** declaration: the embedding host installing the instance whose name it reserved. Bypasses the reservation check that every other input layer goes through. The canonical ref becomes `result`. |
| `activate` | `ref` | `loaded` → `live`, or `pending` |
| `deactivate` | `ref` | → `loaded` |
| `unload` | `ref` | → absent |
| `apply` | `doc`, `profile?` | apply a declarative document (§9.6) |
| `options` | `ref`, `patch` | runtime patch at the top of the ladder |
| `call` | `ref`, `method?`, `args?` | invoke a probe's own method; the value becomes `result` |
| `emit` | `point`, `arg?` | fire a hook point; every live binding runs in resolved order, and the value becomes `result` |
| `chain` | `point`, `arg?` | call a chain point through its wrappers (§6.2); the value becomes `result` |
| `provider` | `point`, `arg?` | invoke a provider point; the winner's value becomes `result` |
| `shadowed` | `point` | the refs a provider point's winner shadows (§6.3); the list becomes `result` |
| `export` | `key?` | read the export map, or one key; the value becomes `result` |
| `order` | `point?` | the resolved order; the value becomes `result` |
| `list` | — | the status map; the value becomes `result` |
| `capability` | `name` | the live providers of a capability, ranked (§11.1); the list becomes `result` |
| `trace` | — | the lifecycle event records (§13); the list becomes `result` |
| `seq` | `ref` | the instance's declaration counter, which distinguishes one incarnation from the next (§4 rule 4), or `null` when it is not declared; the value becomes `result` |
| `pos` | `ref` | the instance's position in declaration order (§4 rule 4), or `null`; the value becomes `result` |
| `inner` | `ref` | the status map of the instance's nested host (§6.5), or `null` when it has none; the value becomes `result` |
| `close` | — | tear the host down, unwinding every instance |

Any command may additionally carry **`catch: true`** (§4.1): its raise
is recorded and the run continues, which is the only way to observe a
`failed` instance at all.

A command naming a ref that does not exist, or a verb that does not
apply in the instance's current state, raises the §12 code for that
case. It does **not** silently no-op — except where §5.2 makes a
transition explicitly idempotent, and those cases are pinned in
`lifecycle` rather than left to the reader.

### 4.3 The probe catalog

Six definitions, implemented identically in every port. **Their
behaviour is as much the contract as the runner is**, and this is where
twenty implementations of `noisy` are made to fail at the same callback
in the same way.

| probe | behaviour |
|---|---|
| `probe` | The workhorse. Records every callback it receives into the log, binds one hook point (`p`), wraps one chain point (`c`), holds an integer counter in its state, and **acquires exactly one synthetic resource per activation**. It exports three keys: `client`, its own ref; `mark`, the constant `marked`; and `inst`, its own instance api, which is how the `stray` command reaches `release` from *outside* a lifecycle callback. **`mark` is there so an entry can read a SECOND key off one instance** — every `export` entry once read `client`, so a port whose `exports` ignored the key and answered with the instance's first export passed all of them, and `inst` cannot close that because no entry can assert on an instance api. |
| `noisy` | Fails on demand. `options.fail` names the callback that raises — `define`, `activate`, `deactivate` or `close` — and `options.code` the error code. `options.bare` raises with **no code at all**, which is the ordinary library error §12's `plugin_<phase>_failed` codes exist to wrap. Everything else is `probe`. |
| `greedy` | Acquires `options.acquire` resources on activation and releases `options.release` of them explicitly, so the difference is what the instance scope must unwind (§8.3). `options.early` acquires in **`define`** instead, where §8.1 says capture does not belong. `options.bind` names the callback (`activate` or `deactivate`) that declares a **binding** outside `define`, which is §8.1's other half and §12's `plugin_bind_scope`. `options.mark` additionally registers that many **foreign** releases through `release`, each recording its own index into `state.unwound` as it runs — which is the only way the *direction* of the unwind is observable, since an acquired handle is an idempotent counter decrement that reads the same either way. `options.markfail` makes each of those releases **raise**, which is the only way §8.3's `plugin_release_failed` and its `failed` status are reachable. |
| `dep` | Declares requirements, and **acquires one synthetic resource per activation** like `probe` does. `options.requires` is a list of refs or capability names, `options.optional` those that are optional rather than mandatory. `options.capof` names one of them and exports the answer of `inst.capability` as `cap` — **the only way an entry can see the instance-side question at all**, since `host.capability` answers with the ranking rather than with the provider this instance took, and reluctant rebinding (§11.4) makes those differ. |
| `provider` | Binds a provider point named by `options.point`, returning `options.value`. `options.version` and `options.priority` feed the selection rank. |
| `slow` | Behaviourally `probe`, and **it does not yield.** It is here because §18 settles transitions eagerly — the host calls a callback and does not await it — and a callback that yields therefore does not "complete later", it silently abandons everything after its first suspension point. So the probe cannot demonstrate eager settling by yielding; it would only demonstrate that half a callback vanished. The name is kept, and the catalog keeps six definitions, because the question it was invented for is still open (see below). |

Every probe records its callbacks into the shared log, so a `lifecycle`
entry asserts the *sequence* of callbacks and not merely the end state.

**`slow` and the open async question.** The first draft of this table
said `slow` yields once per callback in every language that has async,
to prove the lifecycle settles eagerly. It was never implemented that
way in any port, and no corpus entry ever instantiated it — a documented
contract element that asserted nothing, which is the same failure as the
`stray` command that claimed to call `release` and did not.

Implemented literally it does not work, and the reason is the interesting
part. §18 makes the host synchronous: it calls a callback and moves on.
An `async` callback in typescript or javascript therefore hands back a
promise the host drops, so everything after the first `await` never runs
— not "runs later harmlessly". In python the mismatch is louder still: a
coroutine function called from a synchronous host executes **nothing**.
Yielding cannot demonstrate eager settling; it can only demonstrate that
a plugin author's callback was truncated.

What the design has not settled is whether a host should ever await a
callback, and what a plugin in an async language is supposed to do
instead. Until it does, `slow` stays a plain `probe` — and
`lifecycle/slow` instantiates it, so its presence in every catalog is
exercised rather than merely asserted by `check_probes.py`.

### 4.4 The ordering block

§7 once described "an integer `order`" for a band while §9.1's document
showed `"order": {"after": "retry"}` — a map. Both could not be the
spelling, and two spellings for one thing is the defect class this repo
exists to avoid, so the corpus was the arbiter (as it is for §4 rule 5)
and pins **one map**:

```json
{ "order": { "before": "<ref|name>", "after": "<ref|name>", "band": 0 } }
```

**`before` and `after` each take one spelling OR a list of them**, so a
binding that must follow two unrelated others can say so:

```json
{ "order": { "after": ["auth", "retry$fast"] } }
```

Three rules a port must implement:

- **A list is the UNION of what its members name.** `after: ['a','b']`
  means after *both*, not after whichever matched first.
- **The same instance named twice is ONE edge.** A list may hit one
  instance by name and again by ref; that must not double-count or
  deadlock.
- **An EMPTY list is no constraint at all** — the same as an absent key.
  Note that an empty list is *truthy* in most languages, so a plain
  truthiness test gets this wrong; test for a non-empty spelling.

**Only the first is observable through the sort.** This section claimed
all three were pinned by the `order/list` corpus set; that was wrong, and
measuring it is what showed why. The other two are invisible to the sort
*by construction*: a duplicate edge increments and decrements the same
in-degree, so it cancels, and a declared-but-empty constraint names
nothing, so it yields no edge either way. Delete either guard from any
port and the whole corpus stays green.

Where they *are* observable is the normalized document, and the
`config/normorder` set pins that: the block a port hands back must be the
block that was authored — scalar and one-element list kept distinct, an
empty list kept, a null kept. §9.1 makes normalization a carrier, not an
interpreter, so a port that rewrites the block is inventing a shape no
document asked for.

A port that types these as a bare string will not fail loudly. It will
match nothing and **silently drop the constraint**, ordering as though
none had been declared — which is exactly what plugin itself did until
the `order/list` entries were added.

`band` rather than a nested `order`, because `order.order` is a name
that has to be explained every time it is read. Every key is optional;
absent `band` is `0`.

A band is any number. Every port orders by it, as the canonical does,
so a band of `0.5` runs between `0` and `1` and a band of `1e300` after
every other. Text or a boolean is no band, and reads as `0`. A band is
the double `JSON.parse` would give: a whole number past 2^53 is the
double nearest it, and negative zero is zero.

`NaN` is no band either, and reads as `0`: it has no place in a sort,
and a sort given one answers differently from one language to the next.
JSON cannot state `NaN`, so the corpus holds no entry for it. Only a
host built in code can give one, and each port's own tests hold the
rule, in the order, in the band the host stamps and in the provider
pick.

A capability's `priority` (§11.1) is read as a band is. Any number is a
priority, so `0.5` ranks between `0` and `1`. Text, a boolean, a list, a
map and `NaN` are no priority, and read as `0`.

Matching is **by ref, or by name across all of that definition's
instances** (§7) — so `after: "retry"` orders behind every instance of
`retry`, and `after: "retry$fast"` behind exactly one.

### 4.5 The canonical observable

The driver returns exactly this map. **Sorted keys, refs rather than
object identities, errors as `{code}`** — the three properties that make
one expected value work in twenty languages.

```json
{
  "status": { "probe$a": "live", "probe$b": "loaded" },
  "open":   1,
  "log":    ["probe$a:define", "probe$a:activate"],
  "result": null
}
```

- **`status`** — every declared instance, ref → status (§5.1's seven).
  Sorted by ref, so output does not depend on a map's iteration order.
  An instance that was never declared is absent, not `null`.
- **`open`** — synthetic resources currently held, counted by the
  driver. This is what makes "what is open" **data** rather than an
  assertion each port words differently, and it is the whole test for
  §8.3's unwind.
- **`log`** — the ordered record of probe callbacks, each
  `"<ref>:<callback>"`. Order is the assertion; a set would pass a port
  that unwinds in the wrong direction.
- **`result`** — the value of the last command that produces one
  (each command whose §4.2 row names what becomes `result`), else `null`.

Object identity is never observable. Where §5.4 requires that
`host.instance(ref)` returns the same object across activation cycles,
the corpus pins it through the probe's **counter surviving** rather than
through identity, because a port whose language has no stable identity
would otherwise fail a test about something else.

### 4.6 What a port must NOT do

- **No clock.** No entry may depend on elapsed time, and no probe may
  sleep.
- **No parallelism inside a run.** Commands are sequential, so a port
  may not reorder them for speed.
- **No error text matching.** Errors compare by `code` (§12). Message
  wording is a port's own business, and pinning it would make every
  translation a corpus change.
- **No port-local skips.** A driver section entry that a port cannot
  run is a divergence to report, not a case to filter — that inverts
  the one mechanism keeping the ports in agreement.

## 5. Explanation

### Why identity is `name$tag`

Because an instance *is* "the `test` one of `stripe`", and `stripe$test`
says exactly that in one token. **The name is always the definition** —
the invariant that makes everything downstream cheap: a registry groups
by the part before the `$`, a config file's key is its own
documentation, and nothing has to be told twice what a thing is an
instance of.

Two earlier drafts carried more machinery than the job needs. The
free-form form let a config write `stripe-test` and say `api: stripe`
separately, which reads well and costs a second name to keep consistent,
a field that can disagree with it, and an "is this the instance or the
definition?" question at every use site. The one real forfeit is
aliasing — an instance of `memcache` called `cache$hot` must be
`memcache$hot` — a cosmetic loss against the invariant everything else rests on.

### Why `declared` costs nothing

Because a host with twenty integrations should not import twenty
packages to render a status page. `declared` means the ref exists and
its configuration is collected, and *nothing else has happened*: no
module resolved, no callback run.

That is also why **introspection never advances the state**. A status
endpoint that silently loaded what it listed would be a denial of service
with a friendly name.

### Why resource capture is a scope, not a ledger

Because the alternative asks every plugin author to remember something,
in twenty languages, forever. `init()` conflating configuration with
capture is what makes sdkgen's features un-deactivatable:
`RetryFeature.init` reads options *and* wraps `utility.fetcher`, and
there is no way to undo it.

An instance scope inverts that. The host records what it hands out, the
plugin registers what it acquired elsewhere, and teardown unwinds in
reverse. **You cannot forget to release what you never registered.**

The limit, stated because a green suite must not be read as
claiming more: the corpus proves the host stopped routing to a
deactivated instance and unwound what it registered. **It cannot prove
the instance stopped running.** A plugin that squirrels a reference into
a global would pass every entry. That is a limit of the architecture,
not a gap in the tests.

### Why a plugin never mutates the host

`utility.fetcher = wrapped` is not undoable. "This instance holds slot 3
of the `request` chain" is undoable in O(1).

The idea is not new and should not pretend to be: OSGi named it the
**whiteboard pattern** in 2004, in a paper called *Listeners Considered
Harmful*, and gave exactly this reason — an extension that calls
`addListener` has created a cleanup obligation something must remember,
while one that merely registers and waits to be discovered has not.

### Why the corpus is the contract

Because twenty implementations of one idea drift, and nothing in a code
review catches it. The corpus is the only artefact that says the same
thing to all of them.

Two rules follow, and both are prime directives. **Never weaken the
corpus to make a port pass** — that inverts the mechanism. And **an
entry is worth exactly what it can falsify**: one that passes for every
implementation, correct or not, is documentation wearing a contract's
clothes.

Writing this corpus produced several, and review found them — adjacent
comparisons that pin a total order only under an unstated transitivity
assumption, all-lowercase sort cases that agree under every comparator,
and a pure group claiming to pin *when* a raise happens rather than
which values are rejected. Each looked like a test and tested nothing.


## Per-language documentation

All twenty-four ports carry a `README.md` with the exact local
spelling, the build, and the places the port diverges: the canonical
[`typescript/`](./typescript/README.md) first, then `go/`, `python/`,
`javascript/`, `ruby/`, `php/`, `perl/`, `rust/`, `java/`, `lua/`,
`csharp/`, `fsharp/`, `elixir/`, `clojure/`, `dart/`, `kotlin/`,
`swift/`, `scala/`, `c/`, `cpp/`, `ocaml/`, `haskell/`, `zig/`, and
`lean/`.
