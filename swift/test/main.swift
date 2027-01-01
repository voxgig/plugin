import VoxgigPlugin

#if canImport(Glibc)
import Glibc
#endif

/// The whole suite: pure sections by direct call, driver sections by command
/// list, and a coverage guard above both.
///
/// A plain runner rather than XCTest or swift-testing, for the same reason the
/// port has no `Package.swift` dependencies: a conformance suite whose only job
/// is to run one corpus and report which entries disagree does not need a
/// framework, and adding one would make `make test` depend on a resolver nobody
/// else in this repo has.
///
/// THE ONLY `import Foundation` IN THIS PORT WOULD BE HERE, AND IT IS NOT: the
/// corpus file is read through `Glibc`, and the ten `/re/` expectations go
/// through `Rex`. The library imports Foundation nowhere at all.
var failures: [String] = []
var ranSections = 0
var ranEntries = 0

let pureSections = ["ref", "env", "version", "capability", "graph", "resolve", "config"]
let driverSections = [
    "lifecycle", "order", "point", "export", "depend",
    "declare", "state", "resource", "nest", "trace", "apply", "error",
]

func readFile(_ path: String) -> String {
    guard let handle = fopen(path, "rb") else {
        fatalError("cannot read \(path)")
    }
    defer { fclose(handle) }
    var bytes: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = fread(&buffer, 1, buffer.count, handle)
        if n <= 0 { break }
        bytes.append(contentsOf: buffer[0 ..< n])
    }
    return String(decoding: bytes, as: UTF8.self)
}

func inOf(_ e: Value) -> Value { return e.at("in") }

func argAt(_ e: Value, _ i: Int) -> Value {
    let args = e.at("args").items
    return i < args.count ? args[i] : .null
}

/// Dispatch every group, and fail on a group the runner does not know - a group
/// silently not run is worse than a failure.
func runSection(
    _ spec: Value, _ name: String,
    _ subjectFor: (String) -> ((Value) throws -> Value)?
) throws {
    let groups = try Corpus.section(spec, name)
    ranSections += 1
    for group in groups.keys.sorted() {
        guard let fn = subjectFor(group) else {
            failures.append("\(name): corpus group with no subject: \(group)")
            continue
        }
        for (i, entry) in groups[group]!.enumerated() {
            ranEntries += 1
            if let why = Corpus.check(entry, fn) {
                failures.append("\(name)/\(Corpus.label(group, i, entry)): \(why)")
            }
        }
    }
}

/// The common case: a group name selects the subject directly.
func runMapped(
    _ spec: Value, _ name: String, _ subjects: [String: (Value) throws -> Value]
) throws {
    try runSection(spec, name) { subjects[$0] }
}

let spec = try Json.parse(readFile("../spec/plugin.json"))

try runMapped(spec, "ref", [
    "parse": { try Refs.parseRef(inOf($0)) },
    "parsebad": { try Refs.parseRef(inOf($0)) },
    "format": { .str(try Refs.formatRef(argAt($0, 0), argAt($0, 1))) },
    "formatbad": { .str(try Refs.formatRef(argAt($0, 0), argAt($0, 1))) },
    "canon": { .str(try Refs.canonRef(inOf($0))) },
    "name": { .bool(Refs.checkName(inOf($0))) },
    "tag": { .bool(Refs.checkTag(inOf($0))) },
    "bound": { .bool(Refs.checkName(inOf($0))) },
    "boundtag": { .bool(Refs.checkTag(inOf($0))) },
])

let env: (Value) throws -> Value = { try Env.applyEnv(inOf($0)) }
try runMapped(spec, "env", [
    "option": env, "value": env, "toggle": env,
    "profile": env, "ambiguous": env, "reserved": env,
])

let rng: (Value) throws -> Value = { try Version.parseRange(inOf($0)) }
try runMapped(spec, "version", [
    "range": rng, "rangebad": rng,
    "satisfies": {
        .bool(try Version.satisfies(inOf($0).at("version"), inOf($0).at("range")))
    },
])

let cap: (Value) throws -> Value = {
    .list(Capability.resolveCapability(inOf($0).at("req"), inOf($0).at("candidates")))
}
try runMapped(spec, "capability", ["match": cap, "nested": cap, "rank": cap])

let graph: (Value) throws -> Value = { Graph.resolveGraph(inOf($0)) }
try runMapped(spec, "graph", ["resolve": graph, "blocked": graph])

try runMapped(spec, "resolve", [
    "candidates": {
        .list(Resolve.resolveCandidates(
            inOf($0).at("name").asString ?? "", inOf($0).at("sources")
        ).map { .str($0) })
    },
    "from": { .list(Resolve.resolveFrom(inOf($0))) },
])

// `config` picks its subject by group PREFIX rather than by name, because the
// two functions split the section cleanly.
try runSection(spec, "config") { group in
    if group.hasPrefix("norm") { return { try Config.normalizeConfig(inOf($0)) } }
    if group.hasPrefix("opt") { return { try Config.resolveOptions(inOf($0)) } }
    return nil
}

// JSON libraries differ on a lone surrogate, so the corpus holds none and the
// reader is asked here.
for (escaped, want) in [
    ("\\ud83d\\ude00", "\u{1F600}"),
    ("\\ud83d", "\u{FFFD}"),
    ("\\ude00", "\u{FFFD}"),
    ("\\ud83d\\n", "\u{FFFD}\n"),
    ("\\ud83d\\u0041", "\u{FFFD}A"),
    ("\\ud83dA", "\u{FFFD}A"),
    ("\\ud83d\\ud83d\\ude00", "\u{FFFD}\u{1F600}"),
    ("\\ud83d\\u00", "refused"),
] {
    let text = "\"" + escaped + "\""
    let got = (try? Json.parse(text))?.asString ?? "refused"
    if want != got {
        failures.append("json: \(text) is read as \(got), want \(want)")
    }
}

// A band is the number a document wrote, beyond `Int` and with a fraction.
for (band, want) in [("7", 7.0), ("-7", -7.0), ("0.5", 0.5), ("1e300", 1e300), ("-1e300", -1e300)] {
    let got = Order.orderBand(OrderNode("a", 0, try Json.parse("{\"band\": \(band)}")))
    if want != got {
        failures.append("order: a band of \(band) is read as \(got), want \(want)")
    }
}

let far = try Order.resolveOrder([
    OrderNode("high", 0, try Json.parse("{\"band\": 1e300}")),
    OrderNode("none", 1, .map([:])),
    OrderNode("low", 2, try Json.parse("{\"band\": -1e300}")),
])
if ["low", "none", "high"] != far {
    failures.append("order: bands of 1e300, none and -1e300 run as \(far)")
}

let lowest = try Point.pointProvider(
    [Binding("a", "p", { _, arg in arg }, -1e300), Binding("b", "p", { _, arg in arg }, 0)],
    .map([:])
)
if "b" != lowest.winner?.ref || ["a"] != lowest.shadowed {
    failures.append("point: of bands -1e300 and 0, the provider is not the one with band 0")
}

for name in driverSections {
    try runSection(spec, name) { _ in { try Driver.drive($0.at("in").items) } }
}

// JSON cannot state NaN, so the corpus holds no band of it.
func nanOrder(_ given: [(String, Int, Double?)]) throws -> String {
    return try Order.resolveOrder(given.map { one in
        OrderNode(one.0, one.1, nil == one.2 ? .null : .map(["band": .num(one.2!)]))
    }).joined(separator: " ")
}

func nanPick(_ given: [(String, Double)]) throws -> String {
    let out = try Point.pointProvider(
        given.map { one in Binding(one.0, "v", { _, arg in arg }, one.1) },
        .map(["kind": .str("provider")])
    )
    return (out.winner?.ref ?? "none") + " over " + out.shadowed.joined(separator: " ")
}

func nanHost(_ bands: [(String, Double)], _ last: String) throws -> String {
    var cmds: [Value] = [
        .map(["do": .str("host"), "points": .map(["v": .map(["kind": .str("provider")])])])
    ]
    for (name, band) in bands {
        cmds.append(.map([
            "do": .str("ready"), "ref": .str("provider$" + name),
            "definition": .str("provider"),
            "options": .map(["point": .str("v"), "value": .str(name.uppercased())]),
            "order": .map(["band": .num(band)]),
        ]))
    }
    cmds.append(.map(["do": .str(last), "point": .str("v")]))
    let result = try Driver.drive(cmds).at("result")
    if case .list(let refs) = result {
        return refs.map { (one: Value) -> String in
            if case .str(let ref) = one { return ref }
            return "?"
        }.joined(separator: " ")
    }
    if case .str(let value) = result {
        return value
    }
    return "?"
}

let nan = Double.nan
let nanFirst = [("a", nan), ("b", 1.0), ("c", 0.0)]
let nanSecond = [("a", 1.0), ("b", nan), ("c", 0.0)]
let nanThird = [("a", nan), ("b", -1.0)]
let nanCases: [(String, String, () throws -> String)] = [
    ("order: 1 then NaN", "a b", { try nanOrder([("b", 1, 1), ("a", 0, nan)]) }),
    ("order: NaN twice", "a b", { try nanOrder([("b", 1, nan), ("a", 0, nan)]) }),
    ("order: 1, NaN, 0", "b c a", { try nanOrder([("a", 0, 1), ("b", 1, nan), ("c", 2, 0)]) }),
    ("order: NaN twice and none", "a b c",
     { try nanOrder([("b", 1, nan), ("c", 2, nan), ("a", 0, nil)]) }),
    ("order: NaN then -1", "b a", { try nanOrder([("a", 0, nan), ("b", 1, -1)]) }),
    ("pick: NaN twice", "a over b", { try nanPick([("b", nan), ("a", nan)]) }),
    ("pick: 1, NaN, 2", "b over c a", { try nanPick([("c", 1), ("a", nan), ("b", 2)]) }),
    ("pick: -1 then NaN", "a over b", { try nanPick([("b", -1), ("a", nan)]) }),
    ("host NaN, 1, 0: order", "provider$a provider$c provider$b", { try nanHost(nanFirst, "order") }),
    ("host NaN, 1, 0: provider", "B", { try nanHost(nanFirst, "provider") }),
    ("host NaN, 1, 0: shadowed", "provider$a provider$c", { try nanHost(nanFirst, "shadowed") }),
    ("host 1, NaN, 0: order", "provider$b provider$c provider$a", { try nanHost(nanSecond, "order") }),
    ("host 1, NaN, 0: provider", "A", { try nanHost(nanSecond, "provider") }),
    ("host 1, NaN, 0: shadowed", "provider$b provider$c", { try nanHost(nanSecond, "shadowed") }),
    ("host NaN, -1: order", "provider$b provider$a", { try nanHost(nanThird, "order") }),
    ("host NaN, -1: provider", "A", { try nanHost(nanThird, "provider") }),
    ("host NaN, -1: shadowed", "provider$b", { try nanHost(nanThird, "shadowed") }),
]
for (name, want, run) in nanCases {
    let got = (try? run()) ?? "raised"
    if want != got {
        failures.append("nan band: \(name): got \(got), want \(want)")
    }
}

// A priority JSON cannot state, so the corpus holds none of these.
func rank(_ given: [(String, Int, Double?)]) -> String {
    let candidates = given.map { (one: (String, Int, Double?)) -> Value in
        var provides: [String: Value] = ["name": .str("s")]
        if let priority = one.2 {
            provides["priority"] = .num(priority)
        }
        return .map(["ref": .str(one.0), "pos": .num(Double(one.1)), "provides": .map(provides)])
    }
    return Capability.resolveCapability(.map(["name": .str("s")]), .list(candidates))
        .map { (one: Value) -> String in
            if case .str(let ref) = one.at("ref") { return ref }
            return "?"
        }.joined(separator: " ")
}

// Every step-th priority is NaN, in a list long enough for any sort. The
// want is worked out here, NaN as 0 and then by place, and the mark is the
// same sum in every port.
func longRank(_ count: Int, _ step: Int) -> String {
    func key(_ i: Int) -> Int { return 0 == i % step ? 0 : (i * 13) % 40 - 20 }
    let want = (0..<count).sorted { a, b in key(a) != key(b) ? key(a) < key(b) : a < b }
    var mark = 0
    for place in 0..<count {
        mark += (place + 1) * want[place]
    }
    let given = (0..<count).map { (i: Int) -> (String, Int, Double?) in
        ("r\(i)", i, 0 == i % step ? Double.nan : Double(key(i)))
    }
    let same = rank(given) == want.map { "r\($0)" }.joined(separator: " ")
    return "\(same) \(mark)"
}

let inf = Double.infinity
let minusZero = -0.0
let priorityCases: [(String, String, () -> String)] = [
    ("NaN then -1", "b a", { rank([("a", 0, nan), ("b", 1, -1)]) }),
    ("NaN then 1", "a b", { rank([("a", 0, nan), ("b", 1, 1)]) }),
    ("1 then NaN", "b a", { rank([("a", 0, 1), ("b", 1, nan)]) }),
    ("-1 then NaN", "a b", { rank([("a", 0, -1), ("b", 1, nan)]) }),
    ("NaN twice", "a b", { rank([("b", 1, nan), ("a", 0, nan)]) }),
    ("NaN and none", "a b", { rank([("b", 1, nan), ("a", 0, nil)]) }),
    ("none and NaN", "a b", { rank([("b", 1, nil), ("a", 0, nan)]) }),
    ("1, NaN, -1", "c b a", { rank([("a", 0, 1), ("b", 1, nan), ("c", 2, -1)]) }),
    ("infinite then 1e308", "b a", { rank([("a", 0, inf), ("b", 1, 1e308)]) }),
    ("1e308 then infinite", "a b", { rank([("a", 0, 1e308), ("b", 1, inf)]) }),
    ("-1e308 then -infinite", "b a", { rank([("a", 0, -1e308), ("b", 1, -inf)]) }),
    ("-infinite then -1e308", "a b", { rank([("a", 0, -inf), ("b", 1, -1e308)]) }),
    ("infinite twice", "a b", { rank([("b", 1, inf), ("a", 0, inf)]) }),
    ("-infinite twice", "a b", { rank([("b", 1, -inf), ("a", 0, -inf)]) }),
    ("infinite then -infinite", "b a", { rank([("a", 0, inf), ("b", 1, -inf)]) }),
    ("-infinite then infinite", "a b", { rank([("a", 0, -inf), ("b", 1, inf)]) }),
    ("0 then -0", "a b", { rank([("b", 1, minusZero), ("a", 0, 0)]) }),
    ("-0 then 0", "a b", { rank([("b", 1, 0), ("a", 0, minusZero)]) }),
    ("-0 among fractions", "d b c a",
     { rank([("a", 0, 0.5), ("b", 1, minusZero), ("c", 2, 0), ("d", 3, -0.5)]) }),
    ("96, every third NaN", "true 250013", { longRank(96, 3) }),
    ("40, every third NaN", "true 14902", { longRank(40, 3) }),
    ("128, every second NaN", "true 563670", { longRank(128, 2) }),
    ("200, every fifth NaN", "true 2007400", { longRank(200, 5) }),
]
for (name, want, run) in priorityCases {
    let got = run()
    if want != got {
        failures.append("priority: \(name): got \(got), want \(want)")
    }
}

// A number is written as `JSON.stringify` writes it. The corpus cannot
// state NaN, an infinity or negative zero, so they are tried here.
func refused(_ n: Double) -> String {
    let shape: Value = .map(["m": .map(["$MERGE": .num(n)])])
    do {
        _ = try Config.resolveOptions(.map(["ref": .str("r"), "shape": shape]))
        return "no error"
    } catch let e as PluginError {
        return e.message
    } catch {
        return "another error: \(error)"
    }
}

let writtenCases: [(Double, String)] = [
    (Double.nan, "null"), (inf, "null"), (-inf, "null"), (0.0, "0"), (minusZero, "0"),
    (9007199254740992.0, "9007199254740992"), (9007199254740994.0, "9007199254740994"),
    (9223372036854775808.0, "9223372036854776000"), (18446744073709551616.0, "18446744073709552000"),
    (1e21, "1e+21"), (1e-7, "1e-7"), (Double.leastNonzeroMagnitude, "5e-324"),
    (1.7976931348623157e308, "1.7976931348623157e+308"),
    (1e20, "100000000000000000000"), (1e300, "1e+300"), (1e-6, "0.000001"),
    (0.30000000000000004, "0.30000000000000004"), (1.5, "1.5"), (100.0, "100"),
    (123456789012345680000.0, "123456789012345680000"), (1e16, "10000000000000000"),
    (999999999999999900000.0, "999999999999999900000"), (1e22, "1e+22"), (1e23, "1e+23"),
    (1.5e-10, "1.5e-10"), (4.35, "4.35"), (0.000001234, "0.000001234"), (1.2345e-7, "1.2345e-7"),
    (3 * Double.leastNonzeroMagnitude, "1.5e-323"), (2.2250738585072014e-308, "2.2250738585072014e-308"),
    (0.1, "0.1"), (1.0 / 3.0, "0.3333333333333333"), (5e-7, "5e-7"), (12345.678, "12345.678"),
]
for (n, text) in writtenCases {
    let signed = "null" == text || "0" == text ? text : "-" + text
    for (value, want) in [(n, text), (-n, signed)] {
        let got = Value.num(value).json
        if want != got {
            failures.append("number: \(want) is written as \(got)")
        }
        let message = refused(value)
        if !message.hasPrefix("plugin/plugin_shape_invalid: invalid $MERGE directive at m: \(want) [") {
            failures.append("number: \(want) in a message: \(message)")
        }
    }
}

// EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
// GROUP with no subject; this closes the level above, because a whole SECTION
// the runner never mentions is a section silently not run.
let primary = spec.at("primary")
let ran = pureSections + driverSections

// The corpus metadata block is what turns on strict entry validation in every
// runner, so a corpus that lost it must not silently downgrade this port's
// checking.
if spec.at("PLUGIN").at("version") != .num(1) {
    failures.append("corpus PLUGIN.version must be 1")
}

let missing = primary.keys.filter { !ran.contains($0) }.sorted()
if !missing.isEmpty {
    failures.append("corpus sections no test runs: " + missing.joined(separator: ", "))
}
let extra = ran.filter { !primary.has($0) }.sorted()
if !extra.isEmpty {
    failures.append(
        "tests name sections the corpus does not have: " + extra.joined(separator: ", ")
    )
}

// A floor, not a fixture: the corpus grows, and a run that suddenly covers a
// fraction of it is the failure worth catching.
if ranEntries < 400 {
    failures.append("only \(ranEntries) corpus entries reachable")
}

if failures.isEmpty {
    print("swift: \(ranEntries) corpus entries across \(ranSections) sections, all pass")
    exit(0)
}
for f in failures { FileHandleStderr.write(f + "\n") }
FileHandleStderr.write("\nswift: \(failures.count) failure(s) of \(ranEntries) entries\n")
exit(1)

enum FileHandleStderr {
    static func write(_ s: String) {
        fputs(s, stderr)
    }
}
