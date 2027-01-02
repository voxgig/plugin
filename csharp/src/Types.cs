using System;
using System.Collections.Generic;
using System.Globalization;
using System.Numerics;

namespace Voxgig.Plugin
{
    /// <summary>
    /// Shared types and the value helpers every module reads data through.
    ///
    /// <para>Deliberately small: the design's §19 budget says the library
    /// owns naming, configuration, lifecycle, ordering, binding and
    /// teardown, and nothing else.</para>
    ///
    /// <para>THE VALUE MODEL IS PLAIN <c>object</c>, with ONE csharp
    /// spelling per JSON type: <c>null</c>, <c>bool</c>, <c>double</c>,
    /// <c>string</c>, <c>List&lt;object&gt;</c> and a
    /// <c>SortedDictionary&lt;string,object&gt;</c> ordered
    /// <c>Ordinal</c>. Two of those choices are corpus-visible and both
    /// are explained where they are made: every number is a double, and
    /// every string comparison is ordinal.</para>
    /// </summary>
    public static class Types
    {
        /// §5.1's seven statuses, and no more. A port that adds an eighth
        /// is diverging.
        public static readonly string[] STATUSES =
        {
            "declared", "loaded", "pending", "live", "failed", "loading", "closing",
        };

        /// §12's detail fields, IN THIS FIXED ORDER. The order is part of
        /// the contract, not a formatting preference: an earlier draft
        /// named six fields while other sections promised diagnostics that
        /// had nowhere to go, which would have left each port inventing
        /// its own order and breaking message parity.
        public static readonly string[] DETAIL_ORDER =
        {
            "host", "ref", "name", "tag", "point", "key", "capability", "range",
            "version", "match", "candidates", "cycle", "holders", "refs", "path", "cause",
        };

        /// <summary>
        /// A map, ORDINALLY sorted.
        ///
        /// <para>NOT the default comparer. <c>Comparer&lt;string&gt;.Default</c>
        /// is CULTURE-SENSITIVE, so `"a"` before `"B"` in one locale and
        /// after it in another - and this port sorts refs, keys and names
        /// for exactly the reason every other port does: the corpus pins a
        /// byte-wise order (`@` 0x40, uppercase, lowercase). A culture
        /// comparer is a port that passes on the build machine.</para>
        /// </summary>
        public static SortedDictionary<string, object> NewMap()
        {
            return new SortedDictionary<string, object>(StringComparer.Ordinal);
        }

        public static SortedDictionary<string, object> Map(object value)
        {
            return value as SortedDictionary<string, object>;
        }

        public static List<object> List(object value)
        {
            return value as List<object>;
        }

        public static string Str(object value)
        {
            return value as string;
        }

        public static double? Num(object value)
        {
            return value is double d ? d : (double?)null;
        }

        /// <summary>
        /// A band: any number, as the double the canonical takes it for.
        /// A host builds a document from C#'s own number types, so this is
        /// the one reader that takes them all. <c>true</c> and
        /// <c>"2"</c> are not bands, and NaN is none: it has no place in
        /// a sort.
        /// </summary>
        public static double BandOf(object value)
        {
            var band = NumberOf(value) ?? 0;
            return double.IsNaN(band) ? 0 : band;
        }

        /// The double one of C#'s number types stands for, and null for
        /// what is no number.
        internal static double? NumberOf(object value)
        {
            switch (value)
            {
                case ulong whole:
                    return Nearest(new BigInteger(whole), BigInteger.One);
                case decimal exact:
                    return OfDecimal(exact);
                case double _:
                case float _:
                case sbyte _:
                case byte _:
                case short _:
                case ushort _:
                case int _:
                case uint _:
                case long _:
                    return Convert.ToDouble(value, CultureInfo.InvariantCulture);
                default:
                    return null;
            }
        }

        // Convert.ToDouble is a step off the nearest double for some
        // ulong and decimal values, so these two are rounded here.
        private static double OfDecimal(decimal exact)
        {
            var bits = decimal.GetBits(exact);
            var whole = (new BigInteger((uint)bits[2]) << 64)
                | (new BigInteger((uint)bits[1]) << 32)
                | new BigInteger((uint)bits[0]);
            if (whole.IsZero)
            {
                return 0;
            }
            var nearest = Nearest(whole, BigInteger.Pow(10, (bits[3] >> 16) & 0xFF));
            return 0 > bits[3] ? -nearest : nearest;
        }

        // The double nearest p/q, half to even, for 0 <= p and 0 < q whose
        // quotient is far inside a double's range.
        private static double Nearest(BigInteger p, BigInteger q)
        {
            if (p.IsZero)
            {
                return 0;
            }
            var shift = 55 - (int)(p.GetBitLength() - q.GetBitLength());
            var quo = BigInteger.DivRem(0 < shift ? p << shift : p, 0 < shift ? q : q << -shift, out var rem);
            var extra = (int)quo.GetBitLength() - 53;
            var head = (long)(quo >> extra);
            var low = quo & ((BigInteger.One << extra) - 1);
            var half = BigInteger.One << (extra - 1);
            var up = low > half || (low == half && (!rem.IsZero || 1 == (head & 1)));
            return Math.ScaleB((double)(up ? head + 1 : head), extra - shift);
        }

        /// <summary>
        /// An INTEGER, and only when the value is one. A merge depth is an
        /// integer the document wrote as one; <c>true</c> and <c>"2"</c>
        /// are not, and a port that coerced them would accept documents
        /// the canonical rejects.
        /// </summary>
        public static long? AsInt(object value)
        {
            if (!(value is double d) || d != Math.Floor(d) || double.IsInfinity(d))
            {
                return null;
            }
            return (long)d;
        }

        /// The value at a key, or null. Absence and null read the same here.
        public static object Get(object node, string key)
        {
            var map = Map(node);
            if (null == map)
            {
                return null;
            }
            return map.TryGetValue(key, out var value) ? value : null;
        }

        /// PRESENCE, which is what distinguishes an authored null from absence.
        public static bool Has(object node, string key)
        {
            var map = Map(node);
            return null != map && map.ContainsKey(key);
        }

        public static object At(object node, int index)
        {
            var list = List(node);
            return null == list || list.Count <= index ? null : list[index];
        }

        /// The keys of a map, sorted - which the map already is.
        public static List<string> Keys(object node)
        {
            var map = Map(node);
            var out_ = new List<string>();
            if (null == map)
            {
                return out_;
            }
            out_.AddRange(map.Keys);
            return out_;
        }

        /// <summary>
        /// Ruby's truthiness, which is not csharp's <c>if</c>: present,
        /// and not <c>false</c>. <c>0</c>, <c>""</c> and <c>[]</c> are all
        /// values the corpus distinguishes from absence.
        /// </summary>
        public static bool Truthy(object value)
        {
            return null != value && !(value is bool b && !b);
        }

        /// <summary>
        /// JSON equality: same type, then same value.
        ///
        /// <para><c>true</c> is not <c>1</c> and <c>1</c> is not
        /// <c>"1"</c> - `capability/match` has an entry for each
        /// direction. CSHARP NEEDS NO GUARD FOR THAT: a boxed bool and a
        /// boxed double are different types and <c>Equals</c> is false
        /// between them. What it DOES need is the one-number-type rule
        /// kept at the parser, because a boxed <c>int</c> would compare
        /// unequal to the <c>double</c> the parser produced for the same
        /// literal.</para>
        /// </summary>
        public static bool Same(object a, object b)
        {
            var ma = Map(a);
            var mb = Map(b);
            if (null != ma || null != mb)
            {
                if (null == ma || null == mb || ma.Count != mb.Count)
                {
                    return false;
                }
                foreach (var pair in ma)
                {
                    if (!mb.TryGetValue(pair.Key, out var other) || !Same(pair.Value, other))
                    {
                        return false;
                    }
                }
                return true;
            }

            var la = List(a);
            var lb = List(b);
            if (null != la || null != lb)
            {
                if (null == la || null == lb || la.Count != lb.Count)
                {
                    return false;
                }
                for (var i = 0; i < la.Count; i++)
                {
                    if (!Same(la[i], lb[i]))
                    {
                        return false;
                    }
                }
                return true;
            }

            return null == a ? null == b : a.Equals(b);
        }

        public static object Copy(object value)
        {
            var map = Map(value);
            if (null != map)
            {
                var out_ = NewMap();
                foreach (var pair in map)
                {
                    out_[pair.Key] = Copy(pair.Value);
                }
                return out_;
            }
            var list = List(value);
            if (null != list)
            {
                var out_ = new List<object>();
                foreach (var item in list)
                {
                    out_.Add(Copy(item));
                }
                return out_;
            }
            return value;
        }

        /// A list of strings as a list of values, for a detail field.
        public static List<object> Strings(IEnumerable<string> items)
        {
            var out_ = new List<object>();
            foreach (var s in items)
            {
                out_.Add(s);
            }
            return out_;
        }

        /// ORDINAL, for the same reason <see cref="NewMap"/> is.
        public static void SortStrings(List<string> items)
        {
            items.Sort(StringComparer.Ordinal);
        }

        /// <summary>
        /// A STABLE sort.
        ///
        /// <para><c>List&lt;T&gt;.Sort</c> is an INTROSORT and is NOT
        /// stable, and the canonical's comparators fall through to a
        /// `pos` or ref tie-break that javascript's stable sort resolves
        /// by position. So this decorates with the original index and
        /// breaks the last tie on it - the same shape ruby and lua need,
        /// for the same reason.</para>
        /// </summary>
        public static List<T> StableSorted<T>(List<T> items, Comparison<T> compare)
        {
            var source = items.ToArray();
            var order = new int[source.Length];
            for (var i = 0; i < order.Length; i++)
            {
                order[i] = i;
            }
            Array.Sort(order, (x, y) =>
            {
                var c = compare(source[x], source[y]);
                return 0 != c ? c : x.CompareTo(y);
            });
            var out_ = new List<T>(source.Length);
            foreach (var at in order)
            {
                out_.Add(source[at]);
            }
            return out_;
        }

        /// A detail map, spelled once rather than at forty call sites.
        public static SortedDictionary<string, object> Details(params object[] pairs)
        {
            var out_ = NewMap();
            for (var i = 0; i + 1 < pairs.Length; i += 2)
            {
                out_[(string)pairs[i]] = pairs[i + 1];
            }
            return out_;
        }

        /// <summary>
        /// <c>plugin/&lt;code&gt;: &lt;text&gt; [&lt;key&gt;=&lt;value&gt; ...]</c>
        ///
        /// <para>Values render as COMPACT JSON, so a value containing a
        /// space or a bracket cannot break the parse, and a list renders
        /// as a JSON array. The bracket is absent entirely when no field
        /// applies.</para>
        /// </summary>
        public static string FormatError(string code, string text, object details)
        {
            var parts = new List<string>();
            foreach (var key in DETAIL_ORDER)
            {
                if (!Has(details, key))
                {
                    continue;
                }
                parts.Add(key + "=" + Json.Write(Get(details, key)));
            }
            var tail = 0 == parts.Count ? "" : " [" + string.Join(" ", parts) + "]";
            return "plugin/" + code + ": " + text + tail;
        }

        /// Throw a §12 error. One spelling, so every raise site reads the same.
        public static void Fail(string code, string text, object details)
        {
            throw new PluginException(code, text, details);
        }

        /// <summary>
        /// The §12 code of an exception, or "" for one this library did
        /// not raise. The corpus compares by code, so the driver needs one
        /// place that knows how to read it.
        /// </summary>
        public static string CodeOf(Exception err)
        {
            return err is PluginException pe ? pe.Code : "";
        }

        /// A number as JSON.stringify writes it: the fewest digits that
        /// read back, plain from 1e-6 up to 1e21 and with an exponent
        /// outside that. NaN and the infinities are null. Invariant, so a
        /// number in a message never depends on the machine's locale.
        public static string NumText(double n)
        {
            if (double.IsNaN(n) || double.IsInfinity(n))
            {
                return "null";
            }
            if (0 == n)
            {
                return "0";
            }

            // "R" has those digits, laid out as 1E-07 and 1E+21.
            var text = Math.Abs(n).ToString("R", CultureInfo.InvariantCulture);
            var mark = text.IndexOf('E');
            var mantissa = 0 > mark ? text : text.Substring(0, mark);
            var exp = 0 > mark
                ? 0
                : int.Parse(text.Substring(mark + 1), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture);
            var dot = mantissa.IndexOf('.');
            var wholelen = 0 > dot ? mantissa.Length : dot;
            var all = mantissa.Replace(".", "");
            var digits = all.TrimStart('0');
            var point = wholelen + exp - (all.Length - digits.Length);
            digits = digits.TrimEnd('0');
            var count = digits.Length;
            var sign = n < 0 ? "-" : "";

            if (count <= point && point <= 21)
            {
                return sign + digits + new string('0', point - count);
            }
            if (0 < point && point <= 21)
            {
                return sign + digits.Substring(0, point) + "." + digits.Substring(point);
            }
            if (-6 < point && point <= 0)
            {
                return sign + "0." + new string('0', -point) + digits;
            }
            var head = digits.Substring(0, 1) + (1 < count ? "." + digits.Substring(1) : "");
            return sign + head + (point < 1 ? "e-" : "e+")
                + Math.Abs(point - 1).ToString(CultureInfo.InvariantCulture);
        }
    }

    /// <summary>
    /// Every error carries a §12 code. Ports compare by CODE and never by
    /// message: wording is a port's own business, and pinning the words
    /// would make every translation a corpus change. The FORMAT, however,
    /// is pinned - a parseable message is what makes a log searchable
    /// across twenty languages.
    /// </summary>
    public class PluginException : Exception
    {
        public readonly string Code;
        public readonly string Text;
        public readonly object Details;

        public PluginException(string code, string text, object details)
            : base(Types.FormatError(code, text, details))
        {
            Code = code;
            Text = text;
            Details = details;
        }
    }
}
