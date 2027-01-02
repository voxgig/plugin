//! The zig port's test runner.
//!
//! NO TEST FRAMEWORK (§16): a `main` that counts. It reports the entry
//! count as well as the pass, because "all pass" over zero entries is
//! the failure doc/plan/handover.md §4 warns about.

const std = @import("std");
const v = @import("../src/value.zig");
const t = @import("../src/types.zig");
const ref = @import("../src/ref.zig");
const version = @import("../src/version.zig");
const cap = @import("../src/capability.zig");
const resolve = @import("../src/resolve.zig");
const env = @import("../src/env.zig");
const cfg = @import("../src/config.zig");
const graph = @import("../src/graph.zig");
const order = @import("../src/order.zig");
const point = @import("../src/point.zig");
const corpus = @import("corpus.zig");
const driver = @import("driver.zig");

// --- ref: the four pure functions -------------------------------------

fn subCheckname(e: ?*v.Value) t.Err!?*v.Value {
    return v.vbool(ref.checkname(v.get(e, "in")));
}
fn subChecktag(e: ?*v.Value) t.Err!?*v.Value {
    return v.vbool(ref.checktag(v.get(e, "in")));
}
fn subParseref(e: ?*v.Value) t.Err!?*v.Value {
    return try ref.parseref(v.get(e, "in"));
}
fn subFormatref(e: ?*v.Value) t.Err!?*v.Value {
    const args = v.get(e, "args");
    return v.vstr(try ref.formatref(v.at(args, 0), v.at(args, 1)));
}
fn subCanonref(e: ?*v.Value) t.Err!?*v.Value {
    return v.vstr(try ref.canonref(v.get(e, "in")));
}

/// §15.3's `ref` section, group by group. EVERY group must have a
/// subject: a group the runner does not know is a group silently not
/// run, which is worse than a failure.
fn refSubject(group: []const u8) ?corpus.Subject {
    const eq = std.mem.eql;
    if (eq(u8, group, "name") or eq(u8, group, "bound")) return subCheckname;
    if (eq(u8, group, "tag") or eq(u8, group, "boundtag")) return subChecktag;
    if (eq(u8, group, "parse") or eq(u8, group, "parsebad")) return subParseref;
    if (eq(u8, group, "format") or eq(u8, group, "formatbad")) return subFormatref;
    if (eq(u8, group, "canon")) return subCanonref;
    return null;
}

// --- version: the range grammar and the one predicate -----------------

fn subParserange(e: ?*v.Value) t.Err!?*v.Value {
    return try version.parserange(v.get(e, "in"));
}
fn subSatisfies(e: ?*v.Value) t.Err!?*v.Value {
    const in = v.get(e, "in");
    return v.vbool(try version.satisfies(v.get(in, "version"), v.get(in, "range")));
}
fn versionSubject(group: []const u8) ?corpus.Subject {
    const eq = std.mem.eql;
    if (eq(u8, group, "range") or eq(u8, group, "rangebad")) return subParserange;
    if (eq(u8, group, "satisfies")) return subSatisfies;
    return null;
}

// --- capability: matching and the total rank --------------------------

fn subResolvecapability(e: ?*v.Value) t.Err!?*v.Value {
    const in = v.get(e, "in");
    return cap.resolvecapability(v.get(in, "req"), v.get(in, "candidates"));
}
fn capabilitySubject(group: []const u8) ?corpus.Subject {
    const eq = std.mem.eql;
    if (eq(u8, group, "match") or eq(u8, group, "nested") or eq(u8, group, "rank")) return subResolvecapability;
    return null;
}

// --- resolve: name to candidate module ids ----------------------------

fn subCandidates(e: ?*v.Value) t.Err!?*v.Value {
    const in = v.get(e, "in");
    return resolve.resolvecandidates(v.get(in, "name"), v.get(in, "sources"));
}
fn subFrom(e: ?*v.Value) t.Err!?*v.Value {
    return resolve.resolvefrom(v.get(e, "in"));
}
fn resolveSubject(group: []const u8) ?corpus.Subject {
    const eq = std.mem.eql;
    if (eq(u8, group, "candidates")) return subCandidates;
    if (eq(u8, group, "from")) return subFrom;
    return null;
}

// --- env: the lossy encoding, and its collision -----------------------

fn subApplyenv(e: ?*v.Value) t.Err!?*v.Value {
    return try env.applyenv(v.get(e, "in"));
}
/// Every group in `env` is one call: the section is a single pure
/// function over the whole input.
fn envSubject(group: []const u8) ?corpus.Subject {
    _ = group;
    return subApplyenv;
}

// --- config: normalization and the ten-level ladder -------------------

fn subNormalizeconfig(e: ?*v.Value) t.Err!?*v.Value {
    return try cfg.normalizeconfig(v.get(e, "in"));
}
fn subResolveoptions(e: ?*v.Value) t.Err!?*v.Value {
    return try cfg.resolveoptions(v.get(e, "in"));
}
/// The prefix IS the dispatch: `norm*` groups normalize, `opt*` groups
/// resolve. A group with neither prefix gets no subject and fails
/// loudly, rather than being silently skipped.
fn configSubject(group: []const u8) ?corpus.Subject {
    if (std.mem.startsWith(u8, group, "norm")) return subNormalizeconfig;
    if (std.mem.startsWith(u8, group, "opt")) return subResolveoptions;
    return null;
}

// --- graph: resolved/blocked, and the explanation ---------------------

fn subResolvegraph(e: ?*v.Value) t.Err!?*v.Value {
    return graph.resolvegraph(v.get(e, "in"));
}
fn graphSubject(group: []const u8) ?corpus.Subject {
    const eq = std.mem.eql;
    if (eq(u8, group, "resolve") or eq(u8, group, "blocked")) return subResolvegraph;
    return null;
}

// --- the twelve DRIVER sections ---------------------------------------

/// Every entry carries `in`, and a port needs DOCS.md §4 to run them —
/// the probe catalog, the command vocabulary, and the canonical
/// observable {status, open, log, result}. Corpus files alone are not
/// enough, which is why C2 shipped both together.
fn subDrive(e: ?*v.Value) t.Err!?*v.Value {
    return driver.drive(v.get(e, "in"));
}
fn driverSubject(group: []const u8) ?corpus.Subject {
    _ = group;
    return subDrive;
}

// --- json: an escaped surrogate, paired or alone ----------------------

/// JSON libraries differ on a lone half, so the corpus holds none and the
/// reader is asked here.
fn surrogates(tally: *corpus.Tally) void {
    const cases = [_][2][]const u8{
        .{ "\\ud83d\\ude00", "\u{1F600}" },
        .{ "\\ud83d", "\u{FFFD}" },
        .{ "\\ude00", "\u{FFFD}" },
        .{ "\\ud83d\\n", "\u{FFFD}\n" },
        .{ "\\ud83d\\u0041", "\u{FFFD}A" },
        .{ "\\ud83dA", "\u{FFFD}A" },
        .{ "\\ud83d\\ud83d\\ude00", "\u{FFFD}\u{1F600}" },
        .{ "\\ud83d\\u00", "refused" },
    };

    for (cases) |case| {
        const text = v.print("\"{s}\"", .{case[0]});
        var err: []const u8 = "";
        const read = v.parse(text, &err);
        const got: []const u8 = if (read == null) "refused" else v.asStr(read);
        if (std.mem.eql(u8, case[1], got)) continue;
        tally.failures += 1;
        say("json: {s} is read as {s}, want {s}\n", .{ text, got, case[1] });
    }
}

/// The sections driven by a direct function call.
const PURE = [_][]const u8{
    "ref", "version", "capability", "resolve", "env", "config", "graph",
};

/// The driver sections, in §15.3's order. Each entry is a command list
/// against a fresh host.
const DRIVER = [_][]const u8{
    "lifecycle", "order",    "point", "export", "depend", "declare",
    "state",     "resource", "nest",  "trace",  "apply",  "error",
};

fn listed(names: []const []const u8, want: []const u8) bool {
    for (names) |n| {
        if (std.mem.eql(u8, n, want)) return true;
    }
    return false;
}

/// EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").
///
/// `runSection` already fails on a GROUP with no subject. This closes
/// the level above: a whole SECTION the runner never mentions is a
/// section silently not run, and it would pass a suite that claims all
/// 572 entries. Sixteen of the seventeen earlier ports carry this check;
/// this port shipped without it.
///
/// It also refuses a corpus with no PLUGIN.version, because that block
/// is what turns on strict entry validation in every runner and a corpus
/// that lost it must not silently downgrade this port's checking.
/// One line to stdout. Modern zig writes through a buffered writer
/// that needs the I/O `main` was handed; legacy zig has a global.
fn say(comptime fmt: []const u8, args: anytype) void {
    if (v.modern) {
        var buffer: [4096]u8 = undefined;
        var w = std.Io.File.stdout().writer(corpus.io.?, &buffer);
        w.interface.print(fmt, args) catch return;
        w.interface.flush() catch return;
    } else {
        std.io.getStdOut().writer().print(fmt, args) catch return;
    }
}

fn coverage(tally: *corpus.Tally) void {
    const spec = corpus.corpus();
    const primary = v.get(spec, "primary");
    const meta = v.get(spec, "PLUGIN");

    if (v.asNum(v.get(meta, "version")) != 1) {
        tally.failures += 1;
        say("coverage: corpus PLUGIN.version must be 1\n", .{});
    }

    for (v.sortedKeys(primary)) |name| {
        if (listed(&PURE, name) or listed(&DRIVER, name)) continue;
        tally.failures += 1;
        say("coverage: corpus section no test runs: {s}\n", .{name});
    }

    for ([_][]const []const u8{ &PURE, &DRIVER }) |list| {
        for (list) |name| {
            if (v.has(primary, name)) continue;
            tally.failures += 1;
            say(
                "coverage: tests name a section the corpus does not have: {s}\n",
                .{name},
            );
        }
    }

    // A floor, not a fixture: the corpus grows, and a run that suddenly
    // covers a fraction of it is the failure worth catching.
    if (tally.entries < 400) {
        tally.failures += 1;
        say(
            "coverage: only {d} corpus entries ran; the corpus has far more\n",
            .{tally.entries},
        );
    }
}

// --- order: a band of NaN ---------------------------------------------

const NanGiven = struct { ref: []const u8, band: f64, bare: bool = false };

fn nanJoined(list: ?*v.Value) []const u8 {
    var out: []const u8 = "";
    for (v.items(list), 0..) |item, i| {
        out = if (i == 0) v.asStr(item) else v.print("{s} {s}", .{ out, v.asStr(item) });
    }
    return out;
}

fn nanOrder(given: []const NanGiven) []const u8 {
    const bindings = v.vlist();
    for (given) |one| {
        const b = v.vmap();
        v.set(b, "ref", v.vstr(one.ref));
        v.set(b, "pos", v.vnum(@floatFromInt(one.ref[0] - 'a')));
        if (!one.bare) {
            const block = v.vmap();
            v.set(block, "band", v.vnum(one.band));
            v.set(b, "order", block);
        }
        v.push(bindings, b);
    }
    const out = order.resolveorder(bindings, null) catch return "raised";
    return nanJoined(out);
}

fn nanPick(given: []const NanGiven) []const u8 {
    const bindings = v.arena().alloc(point.Bound, given.len) catch @panic("oom");
    for (given, 0..) |one, i| bindings[i] = .{ .ref = one.ref, .point = "v", .band = one.band };
    const picked = point.pointprovider(bindings, false) catch return "raised";
    return v.print("{s} over {s}", .{ picked.winner.?.ref, nanJoined(picked.shadowed) });
}

fn nanHost(given: []const NanGiven, last: []const u8) []const u8 {
    const cmds = v.vlist();
    const host = v.vmap();
    const points = v.vmap();
    const kind = v.vmap();
    v.set(kind, "kind", v.vstr("provider"));
    v.set(points, "v", kind);
    v.set(host, "do", v.vstr("host"));
    v.set(host, "points", points);
    v.push(cmds, host);
    for (given) |one| {
        const ready = v.vmap();
        const options = v.vmap();
        const block = v.vmap();
        v.set(options, "point", v.vstr("v"));
        v.set(options, "value", v.vstr(v.print("{c}", .{std.ascii.toUpper(one.ref[0])})));
        v.set(block, "band", v.vnum(one.band));
        v.set(ready, "do", v.vstr("ready"));
        v.set(ready, "ref", v.vstr(v.print("provider${s}", .{one.ref})));
        v.set(ready, "definition", v.vstr("provider"));
        v.set(ready, "options", options);
        v.set(ready, "order", block);
        v.push(cmds, ready);
    }
    const ask = v.vmap();
    v.set(ask, "do", v.vstr(last));
    v.set(ask, "point", v.vstr("v"));
    v.push(cmds, ask);
    const out = driver.drive(cmds) catch return "raised";
    const result = v.get(out, "result");
    return switch (result.kind) {
        .list => nanJoined(result),
        .str => result.str,
        else => "?",
    };
}

/// JSON cannot state NaN, so the corpus holds no band of it.
fn nanBands(tally: *corpus.Tally) void {
    const nan = std.math.nan(f64);
    const first = [_]NanGiven{ .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = 1 }, .{ .ref = "c", .band = 0 } };
    const second = [_]NanGiven{ .{ .ref = "a", .band = 1 }, .{ .ref = "b", .band = nan }, .{ .ref = "c", .band = 0 } };
    const third = [_]NanGiven{ .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = -1 } };

    const cases = [_][3][]const u8{
        .{ "order: 1 then NaN", "a b", nanOrder(&.{ .{ .ref = "b", .band = 1 }, .{ .ref = "a", .band = nan } }) },
        .{ "order: NaN then 1", "a b", nanOrder(&.{ .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = 1 } }) },
        .{ "order: NaN twice", "a b", nanOrder(&.{ .{ .ref = "b", .band = nan }, .{ .ref = "a", .band = nan } }) },
        .{ "order: 1, NaN, 0", "b c a", nanOrder(&.{ .{ .ref = "a", .band = 1 }, .{ .ref = "b", .band = nan }, .{ .ref = "c", .band = 0 } }) },
        .{ "order: NaN twice and none", "a b c", nanOrder(&.{ .{ .ref = "b", .band = nan }, .{ .ref = "c", .band = nan }, .{ .ref = "a", .band = 0, .bare = true } }) },
        .{ "order: NaN then -1", "b a", nanOrder(&.{ .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = -1 } }) },
        .{ "pick: NaN twice", "a over b", nanPick(&.{ .{ .ref = "b", .band = nan }, .{ .ref = "a", .band = nan } }) },
        .{ "pick: 1, NaN, 2", "b over c a", nanPick(&.{ .{ .ref = "c", .band = 1 }, .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = 2 } }) },
        .{ "pick: -1 then NaN", "a over b", nanPick(&.{ .{ .ref = "b", .band = -1 }, .{ .ref = "a", .band = nan } }) },
        .{ "pick: NaN then -1", "a over b", nanPick(&.{ .{ .ref = "a", .band = nan }, .{ .ref = "b", .band = -1 } }) },
        .{ "host NaN, 1, 0: order", "provider$a provider$c provider$b", nanHost(&first, "order") },
        .{ "host NaN, 1, 0: provider", "B", nanHost(&first, "provider") },
        .{ "host NaN, 1, 0: shadowed", "provider$a provider$c", nanHost(&first, "shadowed") },
        .{ "host 1, NaN, 0: order", "provider$b provider$c provider$a", nanHost(&second, "order") },
        .{ "host 1, NaN, 0: provider", "A", nanHost(&second, "provider") },
        .{ "host 1, NaN, 0: shadowed", "provider$b provider$c", nanHost(&second, "shadowed") },
        .{ "host NaN, -1: order", "provider$b provider$a", nanHost(&third, "order") },
        .{ "host NaN, -1: provider", "A", nanHost(&third, "provider") },
        .{ "host NaN, -1: shadowed", "provider$b", nanHost(&third, "shadowed") },
    };

    for (cases) |case| {
        if (std.mem.eql(u8, case[1], case[2])) continue;
        tally.failures += 1;
        say("nan band: {s}: got {s}, want {s}\n", .{ case[0], case[2], case[1] });
    }
}

// --- capability: a priority JSON cannot state ---------------------------

const PriGiven = struct { ref: []const u8, pos: usize, priority: f64 = 0, bare: bool = false };

fn priRank(given: []const PriGiven) []const *v.Value {
    const candidates = v.vlist();
    for (given) |one| {
        const c = v.vmap();
        const provides = v.vmap();
        v.set(provides, "name", v.vstr("s"));
        if (!one.bare) v.set(provides, "priority", v.vnum(one.priority));
        v.set(c, "ref", v.vstr(one.ref));
        v.set(c, "pos", v.vnum(@floatFromInt(one.pos)));
        v.set(c, "provides", provides);
        v.push(candidates, c);
    }
    const req = v.vmap();
    v.set(req, "name", v.vstr("s"));
    return v.items(cap.resolvecapability(req, candidates));
}

fn priJoined(given: []const PriGiven) []const u8 {
    var out: []const u8 = "";
    for (priRank(given), 0..) |item, i| {
        const one = v.asStr(v.get(item, "ref"));
        out = if (i == 0) one else v.print("{s} {s}", .{ out, one });
    }
    return out;
}

fn priKey(i: usize, step: usize) i64 {
    const spread: i64 = @intCast((i * 13) % 40);
    return if (i % step == 0) 0 else spread - 20;
}

/// Every step-th priority is NaN, in a list long enough for any sort.
/// The want is worked out here, NaN as 0 and then by place, and the mark
/// is the same sum in every port.
fn priLong(count: usize, step: usize) []const u8 {
    const given = v.arena().alloc(PriGiven, count) catch @panic("oom");
    const want = v.arena().alloc(usize, count) catch @panic("oom");
    for (given, 0..) |*one, i| {
        const key: f64 = @floatFromInt(priKey(i, step));
        one.* = .{
            .ref = v.print("r{d}", .{i}),
            .pos = i,
            .priority = if (i % step == 0) std.math.nan(f64) else key,
        };
        want[i] = i;
    }
    var next: usize = 1;
    while (next < count) : (next += 1) {
        const one = want[next];
        var at = next;
        while (at > 0 and priKey(want[at - 1], step) > priKey(one, step)) : (at -= 1) {
            want[at] = want[at - 1];
        }
        want[at] = one;
    }
    const ranked = priRank(given);
    var same = ranked.len == count;
    var mark: usize = 0;
    for (want, 0..) |pos, place| {
        if (same and !std.mem.eql(u8, given[pos].ref, v.asStr(v.get(ranked[place], "ref")))) same = false;
        mark += (place + 1) * pos;
    }
    return v.print("{s} {d}", .{ if (same) "true" else "false", mark });
}

/// The corpus holds none of these.
fn priorities(tally: *corpus.Tally) void {
    const nan = std.math.nan(f64);
    const inf = std.math.inf(f64);
    const minus: f64 = @bitCast(@as(u64, 1) << 63);

    const cases = [_][3][]const u8{
        .{ "a zero with its sign set", "true", if (std.math.signbit(minus) and minus == 0) "true" else "false" },
        .{ "NaN then -1", "b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = nan }, .{ .ref = "b", .pos = 1, .priority = -1 } }) },
        .{ "NaN then 1", "a b", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = nan }, .{ .ref = "b", .pos = 1, .priority = 1 } }) },
        .{ "1 then NaN", "b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = 1 }, .{ .ref = "b", .pos = 1, .priority = nan } }) },
        .{ "-1 then NaN", "a b", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = -1 }, .{ .ref = "b", .pos = 1, .priority = nan } }) },
        .{ "NaN twice", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = nan }, .{ .ref = "a", .pos = 0, .priority = nan } }) },
        .{ "NaN and none", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = nan }, .{ .ref = "a", .pos = 0, .bare = true } }) },
        .{ "none and NaN", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .bare = true }, .{ .ref = "a", .pos = 0, .priority = nan } }) },
        .{ "1, NaN, -1", "c b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = 1 }, .{ .ref = "b", .pos = 1, .priority = nan }, .{ .ref = "c", .pos = 2, .priority = -1 } }) },
        .{ "infinite then 1e308", "b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = inf }, .{ .ref = "b", .pos = 1, .priority = 1e308 } }) },
        .{ "1e308 then infinite", "a b", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = 1e308 }, .{ .ref = "b", .pos = 1, .priority = inf } }) },
        .{ "-1e308 then -infinite", "b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = -1e308 }, .{ .ref = "b", .pos = 1, .priority = -inf } }) },
        .{ "-infinite then -1e308", "a b", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = -inf }, .{ .ref = "b", .pos = 1, .priority = -1e308 } }) },
        .{ "infinite twice", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = inf }, .{ .ref = "a", .pos = 0, .priority = inf } }) },
        .{ "-infinite twice", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = -inf }, .{ .ref = "a", .pos = 0, .priority = -inf } }) },
        .{ "infinite then -infinite", "b a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = inf }, .{ .ref = "b", .pos = 1, .priority = -inf } }) },
        .{ "-infinite then infinite", "a b", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = -inf }, .{ .ref = "b", .pos = 1, .priority = inf } }) },
        .{ "0 then -0", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = minus }, .{ .ref = "a", .pos = 0, .priority = 0 } }) },
        .{ "-0 then 0", "a b", priJoined(&.{ .{ .ref = "b", .pos = 1, .priority = 0 }, .{ .ref = "a", .pos = 0, .priority = minus } }) },
        .{ "-0 among fractions", "d b c a", priJoined(&.{ .{ .ref = "a", .pos = 0, .priority = 0.5 }, .{ .ref = "b", .pos = 1, .priority = minus }, .{ .ref = "c", .pos = 2, .priority = 0 }, .{ .ref = "d", .pos = 3, .priority = -0.5 } }) },
        .{ "96, every third NaN", "true 250013", priLong(96, 3) },
        .{ "40, every third NaN", "true 14902", priLong(40, 3) },
        .{ "128, every second NaN", "true 563670", priLong(128, 2) },
        .{ "200, every fifth NaN", "true 2007400", priLong(200, 5) },
    };

    for (cases) |case| {
        if (std.mem.eql(u8, case[1], case[2])) continue;
        tally.failures += 1;
        say("priority: {s}: got {s}, want {s}\n", .{ case[0], case[2], case[1] });
    }
}

// --- a number, as it is written -----------------------------------------

fn numRefused(directive: *v.Value) []const u8 {
    const m = v.vmap();
    v.set(m, "$MERGE", directive);
    const shape = v.vmap();
    v.set(shape, "m", m);
    const input = v.vmap();
    v.set(input, "ref", v.vstr("r"));
    v.set(input, "shape", shape);
    _ = cfg.resolveoptions(input) catch return t.take().message;
    return "no error";
}

fn numWritten(tally: *corpus.Tally, given: *v.Value, want: []const u8) void {
    const got = v.json(given);
    if (!std.mem.eql(u8, want, got)) {
        tally.failures += 1;
        say("number: {s} is written as {s}\n", .{ want, got });
    }
    const details = v.vmap();
    v.set(details, "match", given);
    const detail = t.formatError("x", "t", details);
    if (!std.mem.eql(u8, v.print("plugin/x: t [match={s}]", .{want}), detail)) {
        tally.failures += 1;
        say("number: {s} in a detail: {s}\n", .{ want, detail });
    }
    const message = numRefused(given);
    const head = v.print("plugin/plugin_shape_invalid: invalid $MERGE directive at m: {s} [", .{want});
    if (!std.mem.startsWith(u8, message, head)) {
        tally.failures += 1;
        say("number: {s} in a message: {s}\n", .{ want, message });
    }
}

fn numCheck(tally: *corpus.Tally, given: f64, want: []const u8) void {
    numWritten(tally, v.vnum(given), want);
    const deep = v.vmap();
    v.set(deep, "deep", v.vnum(given));
    const message = numRefused(deep);
    const head = v.print("plugin/plugin_shape_invalid: invalid $MERGE deep at m: {s} [", .{want});
    if (!std.mem.eql(u8, "no error", message) and !std.mem.startsWith(u8, message, head)) {
        tally.failures += 1;
        say("number: {s} as a depth: {s}\n", .{ want, message });
    }
}

const NumCase = struct { n: f64, want: []const u8 };

/// A number is written as `JSON.stringify` writes it. The corpus cannot
/// state NaN, an infinity or negative zero, so they are tried here.
fn numbers(tally: *corpus.Tally) void {
    const nan = std.math.nan(f64);
    const inf = std.math.inf(f64);
    const minus: f64 = @bitCast(@as(u64, 1) << 63);
    const tiny: f64 = @bitCast(@as(u64, 1));

    const cases = [_]NumCase{
        .{ .n = nan, .want = "null" },
        .{ .n = inf, .want = "null" },
        .{ .n = 0, .want = "0" },
        .{ .n = minus, .want = "0" },
        .{ .n = 9007199254740992.0, .want = "9007199254740992" },
        .{ .n = 9007199254740994.0, .want = "9007199254740994" },
        .{ .n = 9223372036854775808.0, .want = "9223372036854776000" },
        .{ .n = 18446744073709551616.0, .want = "18446744073709552000" },
        .{ .n = 1e21, .want = "1e+21" },
        .{ .n = 1e-7, .want = "1e-7" },
        .{ .n = tiny, .want = "5e-324" },
        .{ .n = 1.7976931348623157e308, .want = "1.7976931348623157e+308" },
        .{ .n = 1e20, .want = "100000000000000000000" },
        .{ .n = 1e300, .want = "1e+300" },
        .{ .n = 1e-6, .want = "0.000001" },
        .{ .n = 0.30000000000000004, .want = "0.30000000000000004" },
        .{ .n = 1.5, .want = "1.5" },
        .{ .n = 100, .want = "100" },
        .{ .n = 123456789012345680000.0, .want = "123456789012345680000" },
        .{ .n = 1e16, .want = "10000000000000000" },
        .{ .n = 999999999999999900000.0, .want = "999999999999999900000" },
        .{ .n = 1e22, .want = "1e+22" },
        .{ .n = 1e23, .want = "1e+23" },
        .{ .n = 1.5e-10, .want = "1.5e-10" },
        .{ .n = 4.35, .want = "4.35" },
        .{ .n = 0.000001234, .want = "0.000001234" },
        .{ .n = 1.2345e-7, .want = "1.2345e-7" },
        .{ .n = 3 * tiny, .want = "1.5e-323" },
        .{ .n = 2.2250738585072014e-308, .want = "2.2250738585072014e-308" },
        .{ .n = 0.1, .want = "0.1" },
        .{ .n = 1.0 / 3.0, .want = "0.3333333333333333" },
        .{ .n = 5e-7, .want = "5e-7" },
        .{ .n = 12345.678, .want = "12345.678" },
    };
    for (cases) |case| {
        const bare = std.mem.eql(u8, "null", case.want) or std.mem.eql(u8, "0", case.want);
        numCheck(tally, case.n, case.want);
        numCheck(tally, -case.n, if (bare) case.want else v.print("-{s}", .{case.want}));
    }

    const inside = v.vlist();
    for ([_]f64{ 1e300, -1e300, 2, 0.5, minus, nan }) |n| v.push(inside, v.vnum(n));
    const deeper = v.vlist();
    v.push(deeper, v.vnum(inf));
    v.push(deeper, v.vnum(9007199254740992.0));
    const held = v.vmap();
    v.set(held, "b", v.vnum(minus));
    v.set(held, "a", deeper);
    v.push(inside, held);
    numWritten(tally, inside, "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]");
}

fn run() void {
    var tally = corpus.Tally{};

    corpus.runSection(&tally, "ref", refSubject);
    corpus.runSection(&tally, "version", versionSubject);
    corpus.runSection(&tally, "capability", capabilitySubject);
    corpus.runSection(&tally, "resolve", resolveSubject);
    corpus.runSection(&tally, "env", envSubject);
    corpus.runSection(&tally, "config", configSubject);
    corpus.runSection(&tally, "graph", graphSubject);
    surrogates(&tally);

    for (DRIVER) |s| corpus.runSection(&tally, s, driverSubject);

    coverage(&tally);
    nanBands(&tally);
    priorities(&tally);
    numbers(&tally);

    if (tally.entries == 0) {
        say("zig: no corpus entries ran\n", .{});
        std.process.exit(1);
    }
    if (tally.failures > 0) {
        say("\nzig: {d} failure(s) of {d} entries\n", .{ tally.failures, tally.entries });
        std.process.exit(1);
    }
    say("zig: {d} corpus entries, all pass\n", .{tally.entries});
}

/// Modern zig hands `main` the process's I/O and environment; legacy
/// zig hands it nothing. The runner is the same either way.
pub const main = if (v.modern) mainModern else mainLegacy;

fn mainModern(init: std.process.Init) void {
    corpus.io = init.io;
    corpus.env = init.environ_map;
    run();
}

fn mainLegacy() void {
    run();
}
