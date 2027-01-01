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
import voxgig.plugin.Order;
import voxgig.plugin.Plugin;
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
