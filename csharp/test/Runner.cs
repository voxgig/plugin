using System;
using System.Collections.Generic;
using Voxgig.Plugin;

namespace Voxgig.Plugin.Test
{
    /// <summary>
    /// The whole suite: pure sections by direct call, driver sections by
    /// command list, and a coverage guard above both.
    ///
    /// <para>A plain <c>Main</c> rather than xunit, for the same reason
    /// the port has no PackageReference: a conformance suite whose only
    /// job is to run one corpus and report which entries disagree does not
    /// need a framework, and adding one would make <c>make test</c> depend
    /// on a package restore nobody else in this repo has.</para>
    /// </summary>
    public static class Runner
    {
        private static readonly List<string> FAILURES = new List<string>();
        private static int sections;
        private static int entries;

        private static readonly string[] PURE_SECTIONS =
        {
            "ref", "env", "version", "capability", "graph", "resolve", "config",
        };

        private static readonly string[] DRIVER_SECTIONS =
        {
            "lifecycle", "order", "point", "export", "depend", "declare", "state",
            "resource", "nest", "trace", "apply", "error",
        };

        private static void Report(string name, string group, int i, object entry, string why)
        {
            FAILURES.Add(name + "/" + Corpus.Label(group, i, entry) + ": " + why);
        }

        /// <summary>
        /// Dispatch every group, and fail on a group the runner does not
        /// know - a group silently not run is worse than a failure.
        /// </summary>
        private static void Section(
            string name, Dictionary<string, Func<object, object>> subjects)
        {
            sections++;
            foreach (var g in Corpus.Section(name))
            {
                if (!subjects.TryGetValue(g.Key, out var subject))
                {
                    FAILURES.Add(name + ": corpus group with no subject: " + g.Key);
                    continue;
                }
                for (var i = 0; i < g.Value.Count; i++)
                {
                    entries++;
                    var why = Corpus.Check(g.Value[i], subject);
                    if (null != why)
                    {
                        Report(name, g.Key, i, g.Value[i], why);
                    }
                }
            }
        }

        private static Dictionary<string, Func<object, object>> Subjects(params object[] pairs)
        {
            var out_ = new Dictionary<string, Func<object, object>>(StringComparer.Ordinal);
            for (var i = 0; i + 1 < pairs.Length; i += 2)
            {
                out_[(string)pairs[i]] = (Func<object, object>)pairs[i + 1];
            }
            return out_;
        }

        // A host builds a document from C#'s own number types. The corpus
        // reader makes a double of every number, so no entry holds another.
        private static void HostBands()
        {
            var twos = new object[]
            {
                2, 2L, 2f, 2m, (short)2, (byte)2, 2u, 2ul, 2.0,
            };
            foreach (var two in twos)
            {
                var bindings = new List<Order.Binding>
                {
                    new Order.Binding("a", 0, Banded(two)),
                    new Order.Binding("b", 1, Banded(1.0)),
                };
                var order = string.Join(",", Order.ResolveOrder(bindings, null));
                if ("b,a" != order)
                {
                    FAILURES.Add("native: a band of " + two.GetType().Name + " 2 orders as " + order);
                }
            }
        }

        private static object Banded(object band)
        {
            var block = Types.NewMap();
            block["band"] = band;
            return block;
        }

        private static object Pairs(params object[] given)
        {
            var map = Types.NewMap();
            for (var i = 0; i < given.Length; i += 2)
            {
                map[(string)given[i]] = given[i + 1];
            }
            return map;
        }

        private static string NanOrder(params object[] given)
        {
            var bindings = new List<Order.Binding>();
            for (var i = 0; i < given.Length; i += 3)
            {
                var block = null == given[i + 2] ? null : Banded(given[i + 2]);
                bindings.Add(new Order.Binding((string)given[i], (int)given[i + 1], block));
            }
            return string.Join(" ", Order.ResolveOrder(bindings, null));
        }

        private static string NanPick(params object[] given)
        {
            var bindings = new List<Point.Bound>();
            for (var i = 0; i < given.Length; i += 2)
            {
                bindings.Add(new Point.Bound((string)given[i], "v", null, (double)given[i + 1]));
            }
            var picked = Point.Provider(bindings, Pairs("kind", "provider"));
            return picked.Winner.Ref + " over " + string.Join(" ", picked.Shadowed);
        }

        private static string NanHost(string last, params object[] bands)
        {
            var cmds = new List<object>
            {
                Pairs("do", "host", "points", Pairs("v", Pairs("kind", "provider"))),
            };
            for (var i = 0; i < bands.Length; i += 2)
            {
                var name = (string)bands[i];
                cmds.Add(Pairs(
                    "do", "ready", "ref", "provider$" + name, "definition", "provider",
                    "options", Pairs("point", "v", "value", name.ToUpperInvariant()),
                    "order", Banded(bands[i + 1])));
            }
            cmds.Add(Pairs("do", last, "point", "v"));
            var result = Types.Get(Driver.Drive(cmds), "result");
            return result is List<object> refs ? string.Join(" ", refs) : Convert.ToString(result);
        }

        // Every third band is NaN, in a list long enough for the library sort
        // to check its comparator.
        private static string NanLong(bool pick)
        {
            var given = new List<object>();
            for (var i = 0; i < 96; i++)
            {
                given.Add("f" + i.ToString("D2"));
                if (!pick)
                {
                    given.Add(i);
                }
                given.Add(0 == i % 3 ? double.NaN : (double)((i * 13) % 40));
            }
            return pick ? NanPick(given.ToArray()) : NanOrder(given.ToArray());
        }

        // The rule's answer for that list, from a sort of whole numbers.
        private static string LongWant(bool pick)
        {
            var all = new List<int>();
            for (var i = 0; i < 96; i++)
            {
                all.Add(i);
            }
            Func<int, int> band = i => 0 == i % 3 ? 0 : (i * 13) % 40;
            Func<int, string> name = i => "f" + i.ToString("D2");
            all.Sort((a, b) => band(a) != band(b)
                ? (pick ? band(b).CompareTo(band(a)) : band(a).CompareTo(band(b)))
                : (pick ? string.CompareOrdinal(name(a), name(b)) : a.CompareTo(b)));
            var refs = all.ConvertAll(i => name(i));
            return pick
                ? refs[0] + " over " + string.Join(" ", refs.GetRange(1, refs.Count - 1))
                : string.Join(" ", refs);
        }

        // JSON cannot state NaN, so the corpus holds no band of it.
        private static void NanBands()
        {
            var nan = double.NaN;
            var first = new object[] { "a", nan, "b", 1.0, "c", 0.0 };
            var second = new object[] { "a", 1.0, "b", nan, "c", 0.0 };
            var third = new object[] { "a", nan, "b", -1.0 };

            var cases = new List<(string Name, string Want, Func<string> Run)>
            {
                ("order: 1 then NaN", "a b", () => NanOrder("b", 1, 1.0, "a", 0, nan)),
                ("order: NaN twice", "a b", () => NanOrder("b", 1, nan, "a", 0, nan)),
                ("order: 1, NaN, 0", "b c a", () => NanOrder("a", 0, 1.0, "b", 1, nan, "c", 2, 0.0)),
                ("order: NaN twice and none", "a b c", () => NanOrder("b", 1, nan, "c", 2, nan, "a", 0, null)),
                ("order: NaN then -1", "b a", () => NanOrder("a", 0, nan, "b", 1, -1.0)),
                ("pick: NaN twice", "a over b", () => NanPick("b", nan, "a", nan)),
                ("pick: 1, NaN, 2", "b over c a", () => NanPick("c", 1.0, "a", nan, "b", 2.0)),
                ("pick: -1 then NaN", "a over b", () => NanPick("b", -1.0, "a", nan)),
                ("host NaN, 1, 0: order", "provider$a provider$c provider$b", () => NanHost("order", first)),
                ("host NaN, 1, 0: provider", "B", () => NanHost("provider", first)),
                ("host NaN, 1, 0: shadowed", "provider$a provider$c", () => NanHost("shadowed", first)),
                ("host 1, NaN, 0: order", "provider$b provider$c provider$a", () => NanHost("order", second)),
                ("host 1, NaN, 0: provider", "A", () => NanHost("provider", second)),
                ("host 1, NaN, 0: shadowed", "provider$b provider$c", () => NanHost("shadowed", second)),
                ("host NaN, -1: order", "provider$b provider$a", () => NanHost("order", third)),
                ("host NaN, -1: provider", "A", () => NanHost("provider", third)),
                ("host NaN, -1: shadowed", "provider$b", () => NanHost("shadowed", third)),
                ("order: 96, every third NaN", LongWant(false), () => NanLong(false)),
                ("pick: 96, every third NaN", LongWant(true), () => NanLong(true)),
            };

            foreach (var c in cases)
            {
                string got;
                try
                {
                    got = c.Run();
                }
                catch (Exception e)
                {
                    got = "raised " + e.GetType().Name + ": " + e.Message;
                }
                if (c.Want != got)
                {
                    FAILURES.Add("nan band: " + c.Name + ": got " + got + ", want " + c.Want);
                }
            }
        }

        public static int Main(string[] args)
        {
            Func<object, object> parse = e => Refs.ParseRef(Types.Get(e, "in"));
            Func<object, object> format = e =>
            {
                var list = Types.Get(e, "args");
                return Refs.FormatRef(Types.At(list, 0), Types.At(list, 1));
            };
            Func<object, object> name = e => Refs.CheckName(Types.Get(e, "in"));
            Func<object, object> tag = e => Refs.CheckTag(Types.Get(e, "in"));

            Section("ref", Subjects(
                "parse", parse,
                "parsebad", parse,
                "format", format,
                "formatbad", format,
                "canon", (Func<object, object>)(e => Refs.CanonRef(Types.Get(e, "in"))),
                "name", name,
                "tag", tag,
                "bound", name,
                "boundtag", tag));

            Func<object, object> env = e => Env.ApplyEnv(Types.Get(e, "in"));
            Section("env", Subjects(
                "option", env, "value", env, "toggle", env,
                "profile", env, "ambiguous", env, "reserved", env));

            Func<object, object> range = e => Version.ParseRange(Types.Get(e, "in"));
            Section("version", Subjects(
                "range", range,
                "rangebad", range,
                "satisfies", (Func<object, object>)(e => Version.Satisfies(
                    Types.Get(Types.Get(e, "in"), "version"),
                    Types.Get(Types.Get(e, "in"), "range")))));

            Func<object, object> cap = e => Capability.ResolveCapability(
                Types.Get(Types.Get(e, "in"), "req"),
                Types.List(Types.Get(Types.Get(e, "in"), "candidates")));
            Section("capability", Subjects("match", cap, "nested", cap, "rank", cap));

            Func<object, object> graph = e => Graph.ResolveGraph(Types.Get(e, "in"));
            Section("graph", Subjects("resolve", graph, "blocked", graph));

            Section("resolve", Subjects(
                "candidates", (Func<object, object>)(e => Resolve.ResolveCandidates(
                    Types.Str(Types.Get(Types.Get(e, "in"), "name")),
                    Types.Get(Types.Get(e, "in"), "sources"))),
                "from", (Func<object, object>)(e => Resolve.ResolveFrom(Types.Get(e, "in")))));

            // `config` picks its subject by group PREFIX rather than by
            // name, because the two functions split the section cleanly.
            sections++;
            foreach (var g in Corpus.Section("config"))
            {
                Func<object, object> subject = null;
                if (g.Key.StartsWith("norm", StringComparison.Ordinal))
                {
                    subject = e => Config.NormalizeConfig(Types.Get(e, "in"));
                }
                else if (g.Key.StartsWith("opt", StringComparison.Ordinal))
                {
                    subject = e => Config.ResolveOptions(Types.Get(e, "in"));
                }
                if (null == subject)
                {
                    FAILURES.Add("config: corpus group with no subject: " + g.Key);
                    continue;
                }
                for (var i = 0; i < g.Value.Count; i++)
                {
                    entries++;
                    var why = Corpus.Check(g.Value[i], subject);
                    if (null != why)
                    {
                        Report("config", g.Key, i, g.Value[i], why);
                    }
                }
            }

            // ---- driver sections -------------------------------------

            Func<object, object> drive = e => Driver.Drive(Types.Get(e, "in"));
            foreach (var section in DRIVER_SECTIONS)
            {
                sections++;
                foreach (var g in Corpus.Section(section))
                {
                    for (var i = 0; i < g.Value.Count; i++)
                    {
                        entries++;
                        if (null == Types.List(Types.Get(g.Value[i], "in")))
                        {
                            Report(section, g.Key, i, g.Value[i], "driver entry without a command list in `in`");
                            continue;
                        }
                        var why = Corpus.Check(g.Value[i], drive);
                        if (null != why)
                        {
                            Report(section, g.Key, i, g.Value[i], why);
                        }
                    }
                }
            }

            HostBands();
            NanBands();

            // ---- coverage ---------------------------------------------
            //
            // EVERY CORPUS SECTION IS RUN. The per-section dispatch already
            // fails on a GROUP with no subject; this closes the level
            // above, because a whole SECTION the runner never mentions is a
            // section silently not run.

            var spec = Corpus.Get();
            var primary = Types.Get(spec, "primary");

            // The corpus metadata block is what turns on strict entry
            // validation in every runner, so a corpus that lost it must not
            // silently downgrade this port's checking.
            if (1.0 != (Types.Num(Types.Get(Types.Get(spec, "PLUGIN"), "version")) ?? 0))
            {
                FAILURES.Add("corpus PLUGIN.version must be 1");
            }

            var ran = new List<string>(PURE_SECTIONS);
            ran.AddRange(DRIVER_SECTIONS);
            var missing = new List<string>();
            foreach (var n in Types.Keys(primary))
            {
                if (!ran.Contains(n))
                {
                    missing.Add(n);
                }
            }
            if (0 != missing.Count)
            {
                FAILURES.Add("corpus sections no test runs: " + string.Join(", ", missing));
            }
            var extra = new List<string>();
            foreach (var n in ran)
            {
                if (!Types.Has(primary, n))
                {
                    extra.Add(n);
                }
            }
            if (0 != extra.Count)
            {
                FAILURES.Add("tests name sections the corpus does not have: "
                             + string.Join(", ", extra));
            }

            // A floor, not a fixture: the corpus grows, and a run that
            // suddenly covers a fraction of it is the failure worth
            // catching.
            if (entries < 400)
            {
                FAILURES.Add("only " + entries + " corpus entries reachable");
            }

            // ---- report ------------------------------------------------

            if (0 == FAILURES.Count)
            {
                Console.WriteLine("csharp: " + entries + " corpus entries across "
                                  + sections + " sections, all pass");
                return 0;
            }

            foreach (var f in FAILURES)
            {
                Console.Error.WriteLine(f);
            }
            Console.Error.WriteLine("\ncsharp: " + FAILURES.Count + " failure(s) of "
                                    + entries + " entries");
            return 1;
        }
    }
}
