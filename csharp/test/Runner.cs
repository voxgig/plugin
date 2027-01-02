using System;
using System.Collections.Generic;
using System.Globalization;
using System.Numerics;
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

        // The exact value of a finite double, as num / den.
        private static void Exact(double x, out BigInteger num, out BigInteger den)
        {
            var bits = BitConverter.DoubleToInt64Bits(x);
            var exp = (int)((bits >> 52) & 0x7FF);
            var mant = new BigInteger(bits & 0xFFFFFFFFFFFFFL);
            if (0 != exp)
            {
                mant += BigInteger.One << 52;
            }
            var e = (0 == exp ? 1 : exp) - 1075;
            num = 0 <= e ? mant << e : mant;
            den = 0 <= e ? BigInteger.One : BigInteger.One << -e;
            if (0 > bits)
            {
                num = -num;
            }
        }

        // Is a nearer p/q than b is, or as near with an even last bit?
        private static bool Nearer(double a, double b, BigInteger p, BigInteger q)
        {
            Exact(a, out var an, out var ad);
            Exact(b, out var bn, out var bd);
            var aerr = BigInteger.Abs(p * ad - an * q) * bd;
            var berr = BigInteger.Abs(p * bd - bn * q) * ad;
            var even = 0 == (BitConverter.DoubleToInt64Bits(a) & 1);
            return aerr < berr || (aerr == berr && even);
        }

        // The oracle's own nearest double of p/q: it walks from a guess to
        // the double no neighbour beats, judging by exact arithmetic.
        private static double NearestOf(BigInteger p, BigInteger q)
        {
            var x = (double)p / (double)q;
            for (var i = 0; i < 64; i++)
            {
                var lo = Math.BitDecrement(x);
                var hi = Math.BitIncrement(x);
                if (Nearer(lo, x, p, q) && !Nearer(x, lo, p, q))
                {
                    x = lo;
                }
                else if (Nearer(hi, x, p, q) && !Nearer(x, hi, p, q))
                {
                    x = hi;
                }
                else
                {
                    return x;
                }
            }
            return double.NaN;
        }

        // A ulong or a decimal is read as the double nearest it, in every
        // culture. The corpus cannot state one: no JSON reader gives either.
        private static void NearestBands()
        {
            var given = new List<(object Band, BigInteger P, BigInteger Q)>();
            void Whole(ulong u)
            {
                given.Add((u, new BigInteger(u), BigInteger.One));
                given.Add(((decimal)u, new BigInteger(u), BigInteger.One));
                given.Add((-(decimal)u, -new BigInteger(u), BigInteger.One));
            }
            void Scaled(string digits, int scale)
            {
                var whole = BigInteger.Parse(digits, CultureInfo.InvariantCulture);
                var lo = unchecked((int)(uint)(whole & uint.MaxValue));
                var mid = unchecked((int)(uint)((whole >> 32) & uint.MaxValue));
                var hi = unchecked((int)(uint)((whole >> 64) & uint.MaxValue));
                var den = BigInteger.Pow(10, scale);
                given.Add((new decimal(lo, mid, hi, false, (byte)scale), whole, den));
                given.Add((new decimal(lo, mid, hi, true, (byte)scale), -whole, den));
            }

            foreach (var u in new ulong[]
            {
                9223372036854776833UL, 9223372036854775808UL, 9223372036854775809UL,
                9223372036854776832UL, 9223372036854777856UL, 18446744073709551615UL,
                18446744073709550591UL, 18446744073709550592UL, 18446744073709550593UL,
                9007199254740993UL, 9007199254740995UL, 0UL, 1UL,
            })
            {
                Whole(u);
            }
            var seed = 88172645463325252UL;
            for (var i = 0; i < 400; i++)
            {
                seed ^= seed << 13;
                seed ^= seed >> 7;
                seed ^= seed << 17;
                var head = (seed >> 11) | (1UL << 52);
                foreach (var step in new ulong[] { 1023UL, 1024UL, 1025UL })
                {
                    Whole((head << 11) + step);
                }
                Whole(seed);
            }
            foreach (var digits in new[]
            {
                "79228162514264337593543950335", "79228162514264337593543950334",
                "18455751272964294657", "36911502545928589313", "9007199254740993",
                "1", "3", "10000000000000001", "12345678901234567890123456789",
                "1000000000000000055511151231", "2999999999999999888977697537",
            })
            {
                foreach (var scale in new[] { 0, 1, 2, 9, 17, 27, 28 })
                {
                    Scaled(digits, scale);
                }
            }

            var comma = (CultureInfo)CultureInfo.InvariantCulture.Clone();
            comma.NumberFormat.NumberDecimalSeparator = ",";
            comma.NumberFormat.NumberGroupSeparator = ".";
            comma.NumberFormat.NegativeSign = "~";
            var cultures = new List<CultureInfo> { CultureInfo.CurrentCulture, comma };
            foreach (var name in new[] { "tr-TR", "de-DE" })
            {
                try
                {
                    cultures.Add(CultureInfo.GetCultureInfo(name));
                }
                catch (CultureNotFoundException)
                {
                    Console.WriteLine("skip - nearest band in " + name + ": this runtime has no such culture");
                }
            }

            var start = CultureInfo.CurrentCulture;
            foreach (var culture in cultures)
            {
                var wrong = 0;
                string first = null;
                CultureInfo.CurrentCulture = culture;
                try
                {
                    foreach (var g in given)
                    {
                        var want = NearestOf(g.P, g.Q);
                        if ("a b" != NanOrder("a", 0, g.Band, "b", 1, want)
                            || "a b" != NanOrder("a", 0, want, "b", 1, g.Band))
                        {
                            wrong++;
                            first = first ?? (g.Band.GetType().Name + " "
                                + Convert.ToString(g.Band, CultureInfo.InvariantCulture));
                        }
                    }
                }
                finally
                {
                    CultureInfo.CurrentCulture = start;
                }
                if (0 < wrong)
                {
                    FAILURES.Add("nearest band: " + wrong + " of " + given.Count
                        + " are not read as the double nearest, the first " + first
                        + ", in the culture \"" + culture.Name + "\" whose decimal point is \""
                        + culture.NumberFormat.NumberDecimalSeparator + "\"");
                }
            }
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

        // given is ref, pos and priority, three to a candidate. A priority
        // of null is none given.
        private static string Rank(params object[] given)
        {
            var candidates = new List<object>();
            for (var i = 0; i < given.Length; i += 3)
            {
                var provides = Types.NewMap();
                provides["name"] = "s";
                if (null != given[i + 2])
                {
                    provides["priority"] = given[i + 2];
                }
                candidates.Add(Pairs("ref", given[i], "pos", (double)(int)given[i + 1],
                    "provides", provides));
            }
            var refs = new List<string>();
            foreach (var c in Capability.ResolveCapability(Pairs("name", "s"), candidates))
            {
                refs.Add((string)Types.Get(c, "ref"));
            }
            return string.Join(" ", refs);
        }

        // Every step-th priority is NaN, in a list long enough for any
        // sort. The want is worked out here, NaN as 0 and then by place,
        // and the mark is the same sum in every port.
        private static string LongRank(int count, int step)
        {
            Func<int, int> key = i => 0 == i % step ? 0 : (i * 13) % 40 - 20;
            var given = new List<object>();
            var want = new List<int>();
            for (var i = 0; i < count; i++)
            {
                given.Add("r" + i.ToString(CultureInfo.InvariantCulture));
                given.Add(i);
                given.Add(0 == i % step ? double.NaN : (double)key(i));
                want.Add(i);
            }
            want.Sort((a, b) => key(a) != key(b) ? key(a).CompareTo(key(b)) : a.CompareTo(b));
            var mark = 0;
            for (var place = 0; place < count; place++)
            {
                mark += (place + 1) * want[place];
            }
            var refs = want.ConvertAll(i => "r" + i.ToString(CultureInfo.InvariantCulture));
            return (Rank(given.ToArray()) == string.Join(" ", refs) ? "true " : "false ")
                + mark.ToString(CultureInfo.InvariantCulture);
        }

        private static string Refused(object value)
        {
            try
            {
                Config.ResolveOptions(Pairs("ref", "r", "shape", Pairs("m", Pairs("$MERGE", value))));
                return "no error";
            }
            catch (PluginException e)
            {
                return e.Message;
            }
            catch (Exception e)
            {
                return "raised " + e.GetType().Name + ": " + e.Message;
            }
        }

        private static void Written(object value, string want)
        {
            string got;
            try
            {
                got = Json.Write(value);
            }
            catch (Exception e)
            {
                got = "raised " + e.GetType().Name + ": " + e.Message;
            }
            if (want != got)
            {
                FAILURES.Add("number: " + want + " is written as " + got);
            }
            var message = Refused(value);
            var head = "plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + want + " [";
            if (!message.StartsWith(head, StringComparison.Ordinal))
            {
                FAILURES.Add("number: " + want + " in a message: " + message);
            }
        }

        // A number is written as JSON.stringify writes it, in every
        // culture. The corpus cannot state NaN, an infinity or negative
        // zero, and the reader gives none of C#'s other number types, so
        // they are tried here.
        private static void NumbersWritten()
        {
            var cases = new List<(double Value, string Text)>
            {
                (double.NaN, "null"), (double.PositiveInfinity, "null"), (double.NegativeInfinity, "null"),
                (0.0, "0"), (-0.0, "0"),
                (9007199254740992.0, "9007199254740992"), (9007199254740994.0, "9007199254740994"),
                (9223372036854775808.0, "9223372036854776000"),
                (18446744073709551616.0, "18446744073709552000"),
                (1e21, "1e+21"), (1e-7, "1e-7"), (double.Epsilon, "5e-324"),
                (double.MaxValue, "1.7976931348623157e+308"),
                (1e20, "100000000000000000000"), (1e300, "1e+300"), (1e-6, "0.000001"),
                (0.30000000000000004, "0.30000000000000004"), (1.5, "1.5"), (100.0, "100"),
                (123456789012345680000.0, "123456789012345680000"), (1e16, "10000000000000000"),
                (999999999999999900000.0, "999999999999999900000"), (1e22, "1e+22"), (1e23, "1e+23"),
                (1.5e-10, "1.5e-10"), (4.35, "4.35"), (0.000001234, "0.000001234"), (1.2345e-7, "1.2345e-7"),
                (3 * double.Epsilon, "1.5e-323"), (2.2250738585072014e-308, "2.2250738585072014e-308"),
                (0.1, "0.1"), (1.0 / 3.0, "0.3333333333333333"), (5e-7, "5e-7"), (12345.678, "12345.678"),
            };
            foreach (var c in cases)
            {
                Written(c.Value, c.Text);
                Written(-c.Value, "null" == c.Text || "0" == c.Text ? c.Text : "-" + c.Text);
            }

            var hosts = new List<(object Value, string Text)>
            {
                (5, "5"), (5L, "5"), ((short)5, "5"), ((sbyte)-128, "-128"), ((byte)255, "255"),
                (5u, "5"), ((ushort)5, "5"),
                (9007199254740993L, "9007199254740992"), (-9007199254740993L, "-9007199254740992"),
                (9007199254740995L, "9007199254740996"), (1152921504606846977L, "1152921504606847000"),
                (long.MaxValue, "9223372036854776000"), (long.MinValue, "-9223372036854776000"),
                (ulong.MaxValue, "18446744073709552000"), (9007199254740993UL, "9007199254740992"),
                (9223372036854776833UL, "9223372036854778000"),
                (0.5f, "0.5"), (0.1f, "0.10000000149011612"), (float.PositiveInfinity, "null"),
                (0.1m, "0.1"), (1.5m, "1.5"), (9007199254740993m, "9007199254740992"),
                (decimal.MaxValue, "7.922816251426434e+28"), (-0.0m, "0"),
            };
            foreach (var c in hosts)
            {
                Written(c.Value, c.Text);
            }

            var last = Types.NewMap();
            last["b"] = -0.0;
            last["a"] = new List<object> { 9007199254740993L };
            Written(
                new List<object> { 1e300, -1e300, 2.0, 0.5, -0.0, double.NaN, last },
                "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[9007199254740992],\"b\":0}]");
        }

        // A priority JSON cannot state, so the corpus holds none of these.
        private static void Priorities()
        {
            var nan = double.NaN;
            var inf = double.PositiveInfinity;
            var huge = BigInteger.Pow(10, 400);

            var cases = new List<(string Name, string Want, Func<string> Run)>
            {
                ("NaN then -1", "b a", () => Rank("a", 0, nan, "b", 1, -1.0)),
                ("NaN then 1", "a b", () => Rank("a", 0, nan, "b", 1, 1.0)),
                ("1 then NaN", "b a", () => Rank("a", 0, 1.0, "b", 1, nan)),
                ("-1 then NaN", "a b", () => Rank("a", 0, -1.0, "b", 1, nan)),
                ("NaN twice", "a b", () => Rank("b", 1, nan, "a", 0, nan)),
                ("NaN and none", "a b", () => Rank("b", 1, nan, "a", 0, null)),
                ("none and NaN", "a b", () => Rank("b", 1, null, "a", 0, nan)),
                ("1, NaN, -1", "c b a", () => Rank("a", 0, 1.0, "b", 1, nan, "c", 2, -1.0)),
                ("infinite then 1e308", "b a", () => Rank("a", 0, inf, "b", 1, 1e308)),
                ("1e308 then infinite", "a b", () => Rank("a", 0, 1e308, "b", 1, inf)),
                ("-1e308 then -infinite", "b a", () => Rank("a", 0, -1e308, "b", 1, -inf)),
                ("-infinite then -1e308", "a b", () => Rank("a", 0, -inf, "b", 1, -1e308)),
                ("infinite twice", "a b", () => Rank("b", 1, inf, "a", 0, inf)),
                ("-infinite twice", "a b", () => Rank("b", 1, -inf, "a", 0, -inf)),
                ("infinite then -infinite", "b a", () => Rank("a", 0, inf, "b", 1, -inf)),
                ("-infinite then infinite", "a b", () => Rank("a", 0, -inf, "b", 1, inf)),
                ("0 then -0", "a b", () => Rank("b", 1, -0.0, "a", 0, 0.0)),
                ("-0 then 0", "a b", () => Rank("b", 1, 0.0, "a", 0, -0.0)),
                ("-0 among fractions", "d b c a",
                    () => Rank("a", 0, 0.5, "b", 1, -0.0, "c", 2, 0.0, "d", 3, -0.5)),
                ("a float NaN", "c b a", () => Rank("a", 0, 1.0, "b", 1, float.NaN, "c", 2, -1.0)),
                ("two that share a double", "a b",
                    () => Rank("b", 1, 9007199254740992L, "a", 0, 9007199254740993L)),
                ("two that share a double, the other way", "a b",
                    () => Rank("b", 1, 9007199254740993L, "a", 0, 9007199254740992L)),
                ("two ulongs that share a double", "a b",
                    () => Rank("b", 1, 18446744073709551615UL, "a", 0, 18446744073709551614UL)),
                ("the largest ulong, then 2^64", "a b",
                    () => Rank("b", 1, 18446744073709551616.0, "a", 0, ulong.MaxValue)),
                ("a decimal of a half", "c b a", () => Rank("a", 0, 1.0, "b", 1, 0.5m, "c", 2, null)),
                ("a decimal below none", "b a", () => Rank("a", 0, null, "b", 1, -0.1m)),
                ("the largest decimal, then 1e29", "a b",
                    () => Rank("a", 0, decimal.MaxValue, "b", 1, 1e29)),
                // No reader takes a BigInteger: it is no number, as a
                // band of one is none.
                ("a BigInteger", "d b c a",
                    () => Rank("a", 0, 0.5, "b", 1, huge, "c", 2, 0.0, "d", 3, -0.5)),
                ("text", "d b c a",
                    () => Rank("a", 0, 0.5, "b", 1, "5", "c", 2, 0.0, "d", 3, -0.5)),
                ("a boolean", "d b c a",
                    () => Rank("a", 0, 0.5, "b", 1, true, "c", 2, 0.0, "d", 3, -0.5)),
                ("96, every third NaN", "true 250013", () => LongRank(96, 3)),
                ("40, every third NaN", "true 14902", () => LongRank(40, 3)),
                ("128, every second NaN", "true 563670", () => LongRank(128, 2)),
                ("200, every fifth NaN", "true 2007400", () => LongRank(200, 5)),
            };
            // C#'s own number types: the band reader takes each, and so
            // does this.
            foreach (var two in new object[]
                { 2, 2L, 2f, (short)2, (ushort)2, (byte)2, (sbyte)2, 2u, 2ul, 2m, 2.0 })
            {
                cases.Add(("a " + two.GetType().Name + " of 2", "c b a",
                    () => Rank("a", 0, 3.0, "b", 1, two, "c", 2, 1.0)));
            }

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
                    FAILURES.Add("priority: " + c.Name + ": got " + got + ", want " + c.Want);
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
            NearestBands();
            Priorities();
            NumbersWritten();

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
