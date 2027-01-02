package voxgig.plugin.test;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.function.Function;
import voxgig.plugin.Config;
import voxgig.plugin.Env;
import voxgig.plugin.Graph;
import voxgig.plugin.Json;
import voxgig.plugin.Order;
import voxgig.plugin.Plugin;
import voxgig.plugin.PluginException;
import voxgig.plugin.Point;
import voxgig.plugin.Refs;
import voxgig.plugin.Resolve;
import voxgig.plugin.Types;
import voxgig.plugin.Version;

/**
 * The whole suite: pure sections by direct call, driver sections by
 * command list, and a coverage guard above both.
 *
 * <p>A plain {@code main} rather than JUnit, for the same reason the port
 * has no build tool: a conformance suite whose only job is to run one
 * corpus and report which entries disagree does not need a framework, and
 * adding one would make {@code make test} depend on a jar nobody else in
 * this repo has.
 */
public final class Runner {

  private Runner() {}

  private static final List<String> FAILURES = new ArrayList<>();
  private static int sections;
  private static int entries;

  private static final List<String> PURE_SECTIONS =
      List.of("ref", "env", "version", "capability", "graph", "resolve", "config");

  private static final List<String> DRIVER_SECTIONS =
      List.of(
          "lifecycle", "order", "point", "export", "depend", "declare", "state", "resource",
          "nest", "trace", "apply", "error");

  private static void report(String name, String group, int i, Object entry, String why) {
    FAILURES.add(name + "/" + Corpus.label(group, i, entry) + ": " + why);
  }

  /**
   * Dispatch every group, and fail on a group the runner does not know - a
   * group silently not run is worse than a failure.
   */
  private static void section(String name, Map<String, Function<Object, Object>> subjects) {
    Map<String, List<Object>> groups = Corpus.section(name);
    sections++;
    for (Map.Entry<String, List<Object>> g : groups.entrySet()) {
      Function<Object, Object> subject = subjects.get(g.getKey());
      if (null == subject) {
        FAILURES.add(name + ": corpus group with no subject: " + g.getKey());
        continue;
      }
      List<Object> set = g.getValue();
      for (int i = 0; i < set.size(); i++) {
        entries++;
        String why = Corpus.check(set.get(i), subject);
        if (null != why) {
          report(name, g.getKey(), i, set.get(i), why);
        }
      }
    }
  }

  private static Map<String, Function<Object, Object>> subjects(Object... pairs) {
    Map<String, Function<Object, Object>> out = new LinkedHashMap<>();
    for (int i = 0; i + 1 < pairs.length; i += 2) {
      @SuppressWarnings("unchecked")
      Function<Object, Object> f = (Function<Object, Object>) pairs[i + 1];
      out.put((String) pairs[i], f);
    }
    return out;
  }

  // A host builds a document from Java's own number types. The corpus
  // reader makes a Double of every number, so no entry holds another.
  private static void hostbands() {
    Object[] twos = {2, 2L, 2f, (short) 2, new java.math.BigDecimal("2"), 2.0};
    for (Object two : twos) {
      List<Order.Binding> bindings = new ArrayList<>();
      bindings.add(new Order.Binding("a", 0, banded(two)));
      bindings.add(new Order.Binding("b", 1, banded(1.0)));
      List<String> order = Plugin.resolveOrder(bindings, null);
      if (!"[b, a]".equals(order.toString())) {
        FAILURES.add(
            "native: a band of " + two.getClass().getSimpleName() + " 2 orders as " + order);
      }
    }
  }

  private static Map<String, Object> banded(Object band) {
    Map<String, Object> block = new TreeMap<>();
    block.put("band", band);
    return block;
  }

  private static String nanorder(Object... given) {
    List<Order.Binding> bindings = new ArrayList<>();
    for (int i = 0; i < given.length; i += 3) {
      Object block = null == given[i + 2] ? null : banded(given[i + 2]);
      bindings.add(new Order.Binding((String) given[i], (Integer) given[i + 1], block));
    }
    return String.join(" ", Plugin.resolveOrder(bindings, null));
  }

  private static String nanpick(Object... given) {
    List<Point.Bound> bindings = new ArrayList<>();
    for (int i = 0; i < given.length; i += 2) {
      bindings.add(new Point.Bound((String) given[i], "v", null, (Double) given[i + 1]));
    }
    Point.Picked out = Point.provider(bindings, pairs("kind", "provider"));
    return out.winner.ref + " over " + String.join(" ", out.shadowed);
  }

  private static String nanhost(String last, Object... bands) {
    List<Object> cmds = new ArrayList<>();
    cmds.add(pairs("do", "host", "points", pairs("v", pairs("kind", "provider"))));
    for (int i = 0; i < bands.length; i += 2) {
      String name = (String) bands[i];
      cmds.add(
          pairs(
              "do", "ready", "ref", "provider$" + name, "definition", "provider",
              "options", pairs("point", "v", "value", name.toUpperCase(java.util.Locale.ROOT)),
              "order", banded(bands[i + 1])));
    }
    cmds.add(pairs("do", last, "point", "v"));
    Object result = Types.get(Driver.drive(cmds), "result");
    if (!(result instanceof List)) {
      return String.valueOf(result);
    }
    List<String> refs = new ArrayList<>();
    for (Object ref : (List<?>) result) {
      refs.add(String.valueOf(ref));
    }
    return String.join(" ", refs);
  }

  private static Map<String, Object> pairs(Object... given) {
    Map<String, Object> out = new LinkedHashMap<>();
    for (int i = 0; i < given.length; i += 2) {
      out.put((String) given[i], given[i + 1]);
    }
    return out;
  }

  // Every third band is NaN, in a list long enough for the library sort to
  // check its comparator.
  private static String nanlong(boolean pick) {
    Object[] given = new Object[96 * (pick ? 2 : 3)];
    for (int i = 0, at = 0; i < 96; i++) {
      given[at++] = String.format("f%02d", i);
      if (!pick) {
        given[at++] = i;
      }
      given[at++] = 0 == i % 3 ? Double.NaN : (double) ((i * 13) % 40);
    }
    return pick ? nanpick(given) : nanorder(given);
  }

  // The rule's answer for that list, from a sort of whole numbers.
  private static String longwant(boolean pick) {
    List<Integer> all = new ArrayList<>();
    for (int i = 0; i < 96; i++) {
      all.add(i);
    }
    Comparator<Integer> band = Comparator.comparingInt(i -> 0 == i % 3 ? 0 : (i * 13) % 40);
    Function<Integer, String> ref = i -> String.format("f%02d", i);
    all.sort(pick ? band.reversed().thenComparing(ref) : band.thenComparing(i -> i));
    List<String> refs = new ArrayList<>();
    for (int i : all) {
      refs.add(ref.apply(i));
    }
    return pick
        ? refs.get(0) + " over " + String.join(" ", refs.subList(1, refs.size()))
        : String.join(" ", refs);
  }

  // JSON cannot state NaN, so the corpus holds no band of it.
  private static void nanbands() {
    double nan = Double.NaN;
    Object[] first = {"a", nan, "b", 1.0, "c", 0.0};
    Object[] second = {"a", 1.0, "b", nan, "c", 0.0};
    Object[] third = {"a", nan, "b", -1.0};

    Map<String, java.util.function.Supplier<String>> cases = new LinkedHashMap<>();
    Map<String, String> want = new LinkedHashMap<>();
    cases.put("order: 1 then NaN", () -> nanorder("b", 1, 1.0, "a", 0, nan));
    want.put("order: 1 then NaN", "a b");
    cases.put("order: NaN twice", () -> nanorder("b", 1, nan, "a", 0, nan));
    want.put("order: NaN twice", "a b");
    cases.put("order: 1, NaN, 0", () -> nanorder("a", 0, 1.0, "b", 1, nan, "c", 2, 0.0));
    want.put("order: 1, NaN, 0", "b c a");
    cases.put("order: NaN twice and none", () -> nanorder("b", 1, nan, "c", 2, nan, "a", 0, null));
    want.put("order: NaN twice and none", "a b c");
    cases.put("order: NaN then -1", () -> nanorder("a", 0, nan, "b", 1, -1.0));
    want.put("order: NaN then -1", "b a");
    cases.put("pick: NaN twice", () -> nanpick("b", nan, "a", nan));
    want.put("pick: NaN twice", "a over b");
    cases.put("pick: 1, NaN, 2", () -> nanpick("c", 1.0, "a", nan, "b", 2.0));
    want.put("pick: 1, NaN, 2", "b over c a");
    cases.put("pick: -1 then NaN", () -> nanpick("b", -1.0, "a", nan));
    want.put("pick: -1 then NaN", "a over b");
    cases.put("host NaN, 1, 0: order", () -> nanhost("order", first));
    want.put("host NaN, 1, 0: order", "provider$a provider$c provider$b");
    cases.put("host NaN, 1, 0: provider", () -> nanhost("provider", first));
    want.put("host NaN, 1, 0: provider", "B");
    cases.put("host NaN, 1, 0: shadowed", () -> nanhost("shadowed", first));
    want.put("host NaN, 1, 0: shadowed", "provider$a provider$c");
    cases.put("host 1, NaN, 0: order", () -> nanhost("order", second));
    want.put("host 1, NaN, 0: order", "provider$b provider$c provider$a");
    cases.put("host 1, NaN, 0: provider", () -> nanhost("provider", second));
    want.put("host 1, NaN, 0: provider", "A");
    cases.put("host 1, NaN, 0: shadowed", () -> nanhost("shadowed", second));
    want.put("host 1, NaN, 0: shadowed", "provider$b provider$c");
    cases.put("host NaN, -1: order", () -> nanhost("order", third));
    want.put("host NaN, -1: order", "provider$b provider$a");
    cases.put("host NaN, -1: provider", () -> nanhost("provider", third));
    want.put("host NaN, -1: provider", "A");
    cases.put("host NaN, -1: shadowed", () -> nanhost("shadowed", third));
    want.put("host NaN, -1: shadowed", "provider$b");

    cases.put("order: 96, every third NaN", () -> nanlong(false));
    want.put("order: 96, every third NaN", longwant(false));
    cases.put("pick: 96, every third NaN", () -> nanlong(true));
    want.put("pick: 96, every third NaN", longwant(true));

    for (Map.Entry<String, java.util.function.Supplier<String>> c : cases.entrySet()) {
      String got;
      try {
        got = c.getValue().get();
      } catch (RuntimeException e) {
        got = "raised " + e.getClass().getSimpleName() + ": " + e.getMessage();
      }
      if (!want.get(c.getKey()).equals(got)) {
        FAILURES.add("nan band: " + c.getKey() + ": got " + got + ", want " + want.get(c.getKey()));
      }
    }
  }

  // given is ref, pos and priority, three to a candidate. A priority of
  // null is none given.
  private static String rank(Object... given) {
    List<Object> candidates = new ArrayList<>();
    for (int i = 0; i < given.length; i += 3) {
      Map<String, Object> provides = pairs("name", "s");
      if (null != given[i + 2]) {
        provides.put("priority", given[i + 2]);
      }
      candidates.add(pairs("ref", given[i], "pos", ((Integer) given[i + 1]).doubleValue(), "provides", provides));
    }
    List<String> refs = new ArrayList<>();
    for (Object c : Plugin.resolveCapability(pairs("name", "s"), candidates)) {
      refs.add(String.valueOf(Types.get(c, "ref")));
    }
    return String.join(" ", refs);
  }

  // Every step-th priority is NaN, in a list long enough for any sort. The
  // want is worked out here, NaN as 0 and then by place, and the mark is
  // the same sum in every port.
  private static String longrank(int count, int step) {
    Object[] given = new Object[count * 3];
    List<Integer> want = new ArrayList<>();
    for (int i = 0; i < count; i++) {
      given[3 * i] = "r" + i;
      given[3 * i + 1] = i;
      given[3 * i + 2] = 0 == i % step ? Double.NaN : (double) ((i * 13) % 40 - 20);
      want.add(i);
    }
    Comparator<Integer> key = Comparator.comparingInt(i -> 0 == i % step ? 0 : (i * 13) % 40 - 20);
    want.sort(key.thenComparing(i -> i));
    List<String> refs = new ArrayList<>();
    int mark = 0;
    for (int place = 0; place < count; place++) {
      refs.add("r" + want.get(place));
      mark += (place + 1) * want.get(place);
    }
    return rank(given).equals(String.join(" ", refs)) + " " + mark;
  }

  private static String refused(Object value) {
    try {
      Config.resolveOptions(pairs("ref", "r", "shape", pairs("m", pairs("$MERGE", value))));
      return "no error";
    } catch (PluginException e) {
      return e.getMessage();
    } catch (RuntimeException e) {
      return "raised " + e.getClass().getSimpleName() + ": " + e.getMessage();
    }
  }

  private static void written(Object value, String want) {
    String got;
    try {
      got = Json.write(value);
    } catch (RuntimeException e) {
      got = "raised " + e.getClass().getSimpleName() + ": " + e.getMessage();
    }
    if (!want.equals(got)) {
      FAILURES.add("number: " + want + " is written as " + got);
    }
    String message = refused(value);
    if (!message.startsWith("plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + want + " [")) {
      FAILURES.add("number: " + want + " in a message: " + message);
    }
  }

  // A number is written as JSON.stringify writes it. The corpus cannot
  // state NaN, an infinity or negative zero, and the reader gives none of
  // Java's whole number types, so they are tried here.
  private static void numbersWritten() {
    Object[] cases = {
      Double.NaN, "null", Double.POSITIVE_INFINITY, "null", Double.NEGATIVE_INFINITY, "null",
      0.0, "0", -0.0, "0",
      9007199254740992.0, "9007199254740992", 9007199254740994.0, "9007199254740994",
      9223372036854775808.0, "9223372036854776000", 18446744073709551616.0, "18446744073709552000",
      1e21, "1e+21", 1e-7, "1e-7", Double.MIN_VALUE, "5e-324",
      Double.MAX_VALUE, "1.7976931348623157e+308",
      1e20, "100000000000000000000", 1e300, "1e+300", 1e-6, "0.000001",
      0.30000000000000004, "0.30000000000000004", 1.5, "1.5", 100.0, "100",
      123456789012345680000.0, "123456789012345680000", 1e16, "10000000000000000",
      999999999999999900000.0, "999999999999999900000", 1e22, "1e+22", 1e23, "1e+23",
      1.5e-10, "1.5e-10", 4.35, "4.35", 0.000001234, "0.000001234", 1.2345e-7, "1.2345e-7",
      3 * Double.MIN_VALUE, "1.5e-323", 2.2250738585072014e-308, "2.2250738585072014e-308",
      0.1, "0.1", 1.0 / 3.0, "0.3333333333333333", 5e-7, "5e-7", 12345.678, "12345.678",
    };
    for (int i = 0; i < cases.length; i += 2) {
      double value = (Double) cases[i];
      String text = (String) cases[i + 1];
      written(value, text);
      written(-value, "null".equals(text) || "0".equals(text) ? text : "-" + text);
    }

    java.math.BigInteger two = java.math.BigInteger.TWO;
    Object[] hosts = {
      5, "5", 5L, "5", (short) 5, "5", (byte) -128, "-128",
      9007199254740993L, "9007199254740992", -9007199254740993L, "-9007199254740992",
      9007199254740995L, "9007199254740996", 1152921504606846977L, "1152921504606847000",
      Long.MAX_VALUE, "9223372036854776000", Long.MIN_VALUE, "-9223372036854776000",
      0.5f, "0.5", 0.1f, "0.10000000149011612", Float.POSITIVE_INFINITY, "null",
      two.pow(64).subtract(java.math.BigInteger.ONE), "18446744073709552000",
      java.math.BigInteger.TEN.pow(400), "null",
      new java.math.BigDecimal("1e21"), "1e+21", new java.math.BigDecimal("0.1"), "0.1",
      new java.math.BigDecimal("9007199254740993"), "9007199254740992",
      new java.util.concurrent.atomic.AtomicLong(9007199254740993L), "9007199254740992",
    };
    for (int i = 0; i < hosts.length; i += 2) {
      written(hosts[i], (String) hosts[i + 1]);
    }

    List<Object> inner = new ArrayList<>();
    inner.add(9007199254740993L);
    List<Object> value = new ArrayList<>();
    for (Object item : new Object[] {1e300, -1e300, 2.0, 0.5, -0.0, Double.NaN}) {
      value.add(item);
    }
    Map<String, Object> last = new TreeMap<>();
    last.put("b", -0.0);
    last.put("a", inner);
    value.add(last);
    written(value, "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[9007199254740992],\"b\":0}]");
  }

  // A priority JSON cannot state, so the corpus holds none of these.
  private static void priorities() {
    double nan = Double.NaN;
    double inf = Double.POSITIVE_INFINITY;
    java.math.BigInteger huge = java.math.BigInteger.TEN.pow(400);
    Map<String, java.util.function.Supplier<String>> cases = new LinkedHashMap<>();
    Map<String, String> want = new LinkedHashMap<>();

    cases.put("NaN then -1", () -> rank("a", 0, nan, "b", 1, -1.0));
    want.put("NaN then -1", "b a");
    cases.put("NaN then 1", () -> rank("a", 0, nan, "b", 1, 1.0));
    want.put("NaN then 1", "a b");
    cases.put("1 then NaN", () -> rank("a", 0, 1.0, "b", 1, nan));
    want.put("1 then NaN", "b a");
    cases.put("-1 then NaN", () -> rank("a", 0, -1.0, "b", 1, nan));
    want.put("-1 then NaN", "a b");
    cases.put("NaN twice", () -> rank("b", 1, nan, "a", 0, nan));
    want.put("NaN twice", "a b");
    cases.put("NaN and none", () -> rank("b", 1, nan, "a", 0, null));
    want.put("NaN and none", "a b");
    cases.put("none and NaN", () -> rank("b", 1, null, "a", 0, nan));
    want.put("none and NaN", "a b");
    cases.put("1, NaN, -1", () -> rank("a", 0, 1.0, "b", 1, nan, "c", 2, -1.0));
    want.put("1, NaN, -1", "c b a");
    cases.put("infinite then 1e308", () -> rank("a", 0, inf, "b", 1, 1e308));
    want.put("infinite then 1e308", "b a");
    cases.put("1e308 then infinite", () -> rank("a", 0, 1e308, "b", 1, inf));
    want.put("1e308 then infinite", "a b");
    cases.put("-1e308 then -infinite", () -> rank("a", 0, -1e308, "b", 1, -inf));
    want.put("-1e308 then -infinite", "b a");
    cases.put("-infinite then -1e308", () -> rank("a", 0, -inf, "b", 1, -1e308));
    want.put("-infinite then -1e308", "a b");
    cases.put("infinite twice", () -> rank("b", 1, inf, "a", 0, inf));
    want.put("infinite twice", "a b");
    cases.put("-infinite twice", () -> rank("b", 1, -inf, "a", 0, -inf));
    want.put("-infinite twice", "a b");
    cases.put("infinite then -infinite", () -> rank("a", 0, inf, "b", 1, -inf));
    want.put("infinite then -infinite", "b a");
    cases.put("-infinite then infinite", () -> rank("a", 0, -inf, "b", 1, inf));
    want.put("-infinite then infinite", "a b");
    cases.put("0 then -0", () -> rank("b", 1, -0.0, "a", 0, 0.0));
    want.put("0 then -0", "a b");
    cases.put("-0 then 0", () -> rank("b", 1, 0.0, "a", 0, -0.0));
    want.put("-0 then 0", "a b");
    cases.put("-0 among fractions", () -> rank("a", 0, 0.5, "b", 1, -0.0, "c", 2, 0.0, "d", 3, -0.5));
    want.put("-0 among fractions", "d b c a");

    // Java's own number types: the band reader takes each, and so does this.
    Object[] twos = {
      2, 2L, 2f, (short) 2, (byte) 2, new java.math.BigDecimal("2"), java.math.BigInteger.TWO,
      new java.util.concurrent.atomic.AtomicInteger(2), new java.util.concurrent.atomic.AtomicLong(2L),
    };
    for (Object two : twos) {
      String type = two.getClass().getSimpleName();
      cases.put("a " + type + " of 2", () -> rank("a", 0, 3.0, "b", 1, two, "c", 2, 1.0));
      want.put("a " + type + " of 2", "c b a");
    }
    cases.put("two that share a double", () -> rank("b", 1, 9007199254740992L, "a", 0, 9007199254740993L));
    want.put("two that share a double", "a b");
    cases.put(
        "two that share a double, the other way",
        () -> rank("b", 1, 9007199254740993L, "a", 0, 9007199254740992L));
    want.put("two that share a double, the other way", "a b");
    cases.put("a BigInteger past a double, twice", () -> rank("b", 1, huge, "a", 0, huge.pow(2)));
    want.put("a BigInteger past a double, twice", "a b");
    cases.put("a BigInteger past a double, then 1e308", () -> rank("a", 0, huge, "b", 1, 1e308));
    want.put("a BigInteger past a double, then 1e308", "b a");
    cases.put("a BigDecimal of a half", () -> rank("a", 0, 1.0, "b", 1, new java.math.BigDecimal("0.5"), "c", 2, null));
    want.put("a BigDecimal of a half", "c b a");

    cases.put("96, every third NaN", () -> longrank(96, 3));
    want.put("96, every third NaN", "true 250013");
    cases.put("40, every third NaN", () -> longrank(40, 3));
    want.put("40, every third NaN", "true 14902");
    cases.put("128, every second NaN", () -> longrank(128, 2));
    want.put("128, every second NaN", "true 563670");
    cases.put("200, every fifth NaN", () -> longrank(200, 5));
    want.put("200, every fifth NaN", "true 2007400");

    for (Map.Entry<String, java.util.function.Supplier<String>> c : cases.entrySet()) {
      String got;
      try {
        got = c.getValue().get();
      } catch (RuntimeException e) {
        got = "raised " + e.getClass().getSimpleName() + ": " + e.getMessage();
      }
      if (!want.get(c.getKey()).equals(got)) {
        FAILURES.add("priority: " + c.getKey() + ": got " + got + ", want " + want.get(c.getKey()));
      }
    }
  }

  public static void main(String[] args) {
    Function<Object, Object> parse = e -> Refs.parseRef(Types.get(e, "in"));
    Function<Object, Object> format =
        e -> {
          Object list = Types.get(e, "args");
          return Refs.formatRef(Types.at(list, 0), Types.at(list, 1));
        };
    Function<Object, Object> name = e -> Refs.checkName(Types.get(e, "in"));
    Function<Object, Object> tag = e -> Refs.checkTag(Types.get(e, "in"));

    section(
        "ref",
        subjects(
            "parse", parse,
            "parsebad", parse,
            "format", format,
            "formatbad", format,
            "canon", (Function<Object, Object>) e -> Refs.canonRef(Types.get(e, "in")),
            "name", name,
            "tag", tag,
            "bound", name,
            "boundtag", tag));

    Function<Object, Object> env = e -> Env.applyEnv(Types.get(e, "in"));
    section(
        "env",
        subjects(
            "option", env, "value", env, "toggle", env, "profile", env, "ambiguous", env,
            "reserved", env));

    Function<Object, Object> range = e -> Version.parseRange(Types.get(e, "in"));
    section(
        "version",
        subjects(
            "range",
            range,
            "rangebad",
            range,
            "satisfies",
            (Function<Object, Object>)
                e ->
                    Version.satisfies(
                        Types.get(Types.get(e, "in"), "version"),
                        Types.get(Types.get(e, "in"), "range"))));

    Function<Object, Object> cap =
        e ->
            Plugin.resolveCapability(
                Types.get(Types.get(e, "in"), "req"),
                Types.list(Types.get(Types.get(e, "in"), "candidates")));
    section("capability", subjects("match", cap, "nested", cap, "rank", cap));

    Function<Object, Object> graph = e -> Graph.resolveGraph(Types.get(e, "in"));
    section("graph", subjects("resolve", graph, "blocked", graph));

    section(
        "resolve",
        subjects(
            "candidates",
            (Function<Object, Object>)
                e ->
                    Resolve.resolveCandidates(
                        Types.str(Types.get(Types.get(e, "in"), "name")),
                        Types.get(Types.get(e, "in"), "sources")),
            "from",
            (Function<Object, Object>) e -> Resolve.resolveFrom(Types.get(e, "in"))));

    // `config` picks its subject by group PREFIX rather than by name,
    // because the two functions split the section cleanly.
    Map<String, List<Object>> configgroups = Corpus.section("config");
    sections++;
    for (Map.Entry<String, List<Object>> g : configgroups.entrySet()) {
      Function<Object, Object> subject = null;
      if (g.getKey().startsWith("norm")) {
        subject = e -> Config.normalizeConfig(Types.get(e, "in"));
      } else if (g.getKey().startsWith("opt")) {
        subject = e -> Config.resolveOptions(Types.get(e, "in"));
      }
      if (null == subject) {
        FAILURES.add("config: corpus group with no subject: " + g.getKey());
        continue;
      }
      List<Object> set = g.getValue();
      for (int i = 0; i < set.size(); i++) {
        entries++;
        String why = Corpus.check(set.get(i), subject);
        if (null != why) {
          report("config", g.getKey(), i, set.get(i), why);
        }
      }
    }

    // ---- driver sections --------------------------------------------

    Function<Object, Object> drive = e -> Driver.drive(Types.get(e, "in"));
    for (String name2 : DRIVER_SECTIONS) {
      Map<String, List<Object>> groups = Corpus.section(name2);
      sections++;
      for (Map.Entry<String, List<Object>> g : groups.entrySet()) {
        List<Object> set = g.getValue();
        for (int i = 0; i < set.size(); i++) {
          entries++;
          if (null == Types.list(Types.get(set.get(i), "in"))) {
            report(name2, g.getKey(), i, set.get(i), "driver entry without a command list in `in`");
            continue;
          }
          String why = Corpus.check(set.get(i), drive);
          if (null != why) {
            report(name2, g.getKey(), i, set.get(i), why);
          }
        }
      }
    }

    hostbands();
    nanbands();
    priorities();
    numbersWritten();

    // ---- coverage ----------------------------------------------------
    //
    // EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails
    // on a GROUP with no subject; this closes the level above, because a
    // whole SECTION the runner never mentions is a section silently not
    // run.

    Object spec = Corpus.corpus();
    Object primary = Types.get(spec, "primary");

    // The corpus metadata block is what turns on strict entry validation
    // in every runner, so a corpus that lost it must not silently
    // downgrade this port's checking.
    if (!Double.valueOf(1).equals(Types.num(Types.get(Types.get(spec, "PLUGIN"), "version")))) {
      FAILURES.add("corpus PLUGIN.version must be 1");
    }

    List<String> ran = new ArrayList<>(PURE_SECTIONS);
    ran.addAll(DRIVER_SECTIONS);
    List<String> missing = new ArrayList<>();
    for (String n : Types.keys(primary)) {
      if (!ran.contains(n)) {
        missing.add(n);
      }
    }
    if (!missing.isEmpty()) {
      FAILURES.add("corpus sections no test runs: " + String.join(", ", missing));
    }
    List<String> extra = new ArrayList<>();
    for (String n : ran) {
      if (!Types.has(primary, n)) {
        extra.add(n);
      }
    }
    if (!extra.isEmpty()) {
      FAILURES.add("tests name sections the corpus does not have: " + String.join(", ", extra));
    }

    // A floor, not a fixture: the corpus grows, and a run that suddenly
    // covers a fraction of it is the failure worth catching.
    if (entries < 400) {
      FAILURES.add("only " + entries + " corpus entries reachable");
    }

    // ---- report ------------------------------------------------------

    if (FAILURES.isEmpty()) {
      System.out.println(
          "java: " + entries + " corpus entries across " + sections + " sections, all pass");
      return;
    }

    for (String f : FAILURES) {
      System.err.println(f);
    }
    System.err.println("\njava: " + FAILURES.size() + " failure(s) of " + entries + " entries");
    System.exit(1);
  }
}
