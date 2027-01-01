package voxgig.plugin.test

import voxgig.plugin._
import scala.collection.mutable
import scala.io.Source

/** The whole suite: pure sections by direct call, driver sections by command
  * list, and a coverage guard above both.
  *
  * A plain runner rather than ScalaTest or munit, for the same reason the port
  * has no `libraryDependencies`: a conformance suite whose only job is to run
  * one corpus and report which entries disagree does not need a framework, and
  * adding one would make `make test` depend on a resolver nobody else in this
  * repo has.
  */
object Run {

  private val failures = mutable.ListBuffer[String]()
  private var ranSections = 0
  private var ranEntries = 0

  private val pure = List(
    "ref", "env", "version", "capability", "graph", "resolve", "config"
  )
  private val driver = List(
    "lifecycle", "order", "point", "export", "depend",
    "declare", "state", "resource", "nest", "trace", "apply", "error"
  )

  private def inOf(e: Value): Value = e.at("in")

  private def argAt(e: Value, i: Int): Value = {
    val args = e.at("args").items
    if (i < args.length) args(i) else VNull
  }

  /** Dispatch every group, and fail on a group the runner does not know - a
    * group silently not run is worse than a failure.
    */
  private def runSection(
      spec: Value, name: String, subjectFor: String => Option[Value => Value]
  ): Unit = {
    val groups = Corpus.section(spec, name)
    ranSections += 1
    groups.keys.toList.sorted.foreach { group =>
      subjectFor(group) match {
        case None => failures += (name + ": corpus group with no subject: " + group)
        case Some(fn) =>
          groups(group).zipWithIndex.foreach { case (entry, i) =>
            ranEntries += 1
            Corpus.check(entry, fn).foreach { why =>
              failures += (name + "/" + Corpus.label(group, i, entry) + ": " + why)
            }
          }
      }
    }
  }

  /** The common case: a group name selects the subject directly. */
  private def runMapped(
      spec: Value, name: String, subjects: Map[String, Value => Value]
  ): Unit = runSection(spec, name, subjects.get)

  // No document states negative zero, and a caller can. It ties with zero,
  // so position and ref decide.
  private def minusZero(): Unit = {
    val order = Plugin.resolveOrder(List(
      OrderNode("b", 0, VMap(Map("band" -> VNum(0.0)))),
      OrderNode("a", 1, VMap(Map("band" -> VNum(-0.0))))
    ))
    if (List("b", "a") != order) {
      failures += ("native: a band of negative zero orders as " + order)
    }
    val keep = (_: Option[Value => Value], arg: Value) => arg
    val tied = Point.pointProvider(
      List(Binding("b", "p", keep, 0.0), Binding("a", "p", keep, -0.0)),
      VNull
    )
    val winner = tied.winner.map(_.ref)
    if (Some("a") != winner) {
      failures += ("native: a band of negative zero picks " + winner)
    }
  }

  // JSON cannot state NaN, so the corpus holds no band of it.
  private def nanBands(): Unit = {
    val nan = Double.NaN
    val keep = (_: Option[Value => Value], arg: Value) => arg

    def order(items: (String, Int, Option[Double])*): String =
      Plugin.resolveOrder(items.toList.map { case (ref, pos, band) =>
        OrderNode(ref, pos, band.fold[Value](VNull)(b => VMap(Map("band" -> VNum(b)))))
      }).mkString(" ")

    def pick(items: (String, Double)*): String = {
      val out = Point.pointProvider(
        items.toList.map { case (ref, band) => Binding(ref, "v", keep, band) },
        VMap(Map("kind" -> VStr("provider")))
      )
      out.winner.map(_.ref).getOrElse("none") + " over " + out.shadowed.mkString(" ")
    }

    def hosted(bands: List[(String, Double)], last: String): String = {
      val host = VMap(Map(
        "do" -> VStr("host"),
        "points" -> VMap(Map("v" -> VMap(Map("kind" -> VStr("provider")))))
      ))
      val ready = bands.map { case (name, band) =>
        VMap(Map(
          "do" -> VStr("ready"), "ref" -> VStr("provider$" + name),
          "definition" -> VStr("provider"),
          "options" -> VMap(Map("point" -> VStr("v"), "value" -> VStr(name.toUpperCase))),
          "order" -> VMap(Map("band" -> VNum(band)))
        ))
      }
      val ask = VMap(Map("do" -> VStr(last), "point" -> VStr("v")))
      Driver.drive((host :: ready) :+ ask).at("result") match {
        case VList(l) => l.flatMap(_.asString).mkString(" ")
        case other    => other.asString.getOrElse(other.toString)
      }
    }

    val first = List("a" -> nan, "b" -> 1.0, "c" -> 0.0)
    val second = List("a" -> 1.0, "b" -> nan, "c" -> 0.0)
    val third = List("a" -> nan, "b" -> -1.0)

    val cases: List[(String, String, () => String)] = List(
      ("order: 1 then NaN", "a b", () => order(("b", 1, Some(1.0)), ("a", 0, Some(nan)))),
      ("order: NaN twice", "a b", () => order(("b", 1, Some(nan)), ("a", 0, Some(nan)))),
      ("order: 1, NaN, 0", "b c a",
        () => order(("a", 0, Some(1.0)), ("b", 1, Some(nan)), ("c", 2, Some(0.0)))),
      ("order: NaN twice and none", "a b c",
        () => order(("b", 1, Some(nan)), ("c", 2, Some(nan)), ("a", 0, None))),
      ("order: NaN then -1", "b a", () => order(("a", 0, Some(nan)), ("b", 1, Some(-1.0)))),
      ("pick: NaN twice", "a over b", () => pick("b" -> nan, "a" -> nan)),
      ("pick: 1, NaN, 2", "b over c a", () => pick("c" -> 1.0, "a" -> nan, "b" -> 2.0)),
      ("pick: -1 then NaN", "a over b", () => pick("b" -> -1.0, "a" -> nan)),
      ("host NaN, 1, 0: order", "provider$a provider$c provider$b", () => hosted(first, "order")),
      ("host NaN, 1, 0: provider", "B", () => hosted(first, "provider")),
      ("host NaN, 1, 0: shadowed", "provider$a provider$c", () => hosted(first, "shadowed")),
      ("host 1, NaN, 0: order", "provider$b provider$c provider$a", () => hosted(second, "order")),
      ("host 1, NaN, 0: provider", "A", () => hosted(second, "provider")),
      ("host 1, NaN, 0: shadowed", "provider$b provider$c", () => hosted(second, "shadowed")),
      ("host NaN, -1: order", "provider$b provider$a", () => hosted(third, "order")),
      ("host NaN, -1: provider", "A", () => hosted(third, "provider")),
      ("host NaN, -1: shadowed", "provider$b", () => hosted(third, "shadowed"))
    )
    cases.foreach { case (name, want, run) =>
      val got =
        try run()
        catch { case e: Exception => "raised " + e.getClass.getSimpleName + ": " + e.getMessage }
      if (want != got) failures += ("nan band: " + name + ": got " + got + ", want " + want)
    }
  }

  // A priority JSON cannot state, so the corpus holds none of these.
  // A number is written as `JSON.stringify` writes it. The corpus cannot
  // state NaN, an infinity or negative zero, so they are tried here.
  private def numbersWritten(): Unit = {
    def refused(value: Value): String =
      try {
        Plugin.resolveOptions(
          Value.map("ref" -> VStr("r"), "shape" -> Value.map("m" -> Value.map("$MERGE" -> value)))
        )
        "no error"
      } catch {
        case e: PluginError => e.getMessage
        case e: Exception   => "raised " + e.getClass.getSimpleName + ": " + e.getMessage
      }

    def check(value: Value, want: String): Unit = {
      val got =
        try value.json
        catch { case e: Exception => "raised " + e.getClass.getSimpleName + ": " + e.getMessage }
      if (want != got) failures += ("number: " + want + " is written as " + got)
      val message = refused(value)
      if (!message.startsWith("plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + want + " [")) {
        failures += ("number: " + want + " in a message: " + message)
      }
    }

    val tiny = java.lang.Double.MIN_VALUE
    val cases = List[(Double, String)](
      (Double.NaN, "null"), (Double.PositiveInfinity, "null"), (Double.NegativeInfinity, "null"),
      (0.0, "0"), (-0.0, "0"),
      (9007199254740992.0, "9007199254740992"), (9007199254740994.0, "9007199254740994"),
      (9223372036854775808.0, "9223372036854776000"), (18446744073709551616.0, "18446744073709552000"),
      (1e21, "1e+21"), (1e-7, "1e-7"), (tiny, "5e-324"),
      (Double.MaxValue, "1.7976931348623157e+308"),
      (1e20, "100000000000000000000"), (1e300, "1e+300"), (1e-6, "0.000001"),
      (0.30000000000000004, "0.30000000000000004"), (1.5, "1.5"), (100.0, "100"),
      (123456789012345680000.0, "123456789012345680000"), (1e16, "10000000000000000"),
      (999999999999999900000.0, "999999999999999900000"), (1e22, "1e+22"), (1e23, "1e+23"),
      (1.5e-10, "1.5e-10"), (4.35, "4.35"), (0.000001234, "0.000001234"), (1.2345e-7, "1.2345e-7"),
      (3 * tiny, "1.5e-323"), (2.2250738585072014e-308, "2.2250738585072014e-308"),
      (0.1, "0.1"), (1.0 / 3.0, "0.3333333333333333"), (5e-7, "5e-7"), (12345.678, "12345.678")
    )
    for ((value, text) <- cases) {
      check(VNum(value), text)
      check(VNum(-value), if ("null" == text || "0" == text) text else "-" + text)
    }

    check(
      Value.list(
        VNum(1e300), VNum(-1e300), VNum(2.0), VNum(0.5), VNum(-0.0), VNum(Double.NaN),
        Value.map("b" -> VNum(-0.0), "a" -> Value.list(VNum(Double.PositiveInfinity)))
      ),
      "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null],\"b\":0}]"
    )
  }

  private def priorities(): Unit = {
    val nan = Double.NaN
    val inf = Double.PositiveInfinity

    def ranked(items: List[(String, Int, Option[Value])]): String =
      Capability.resolveCapability(
        VMap(Map("name" -> VStr("s"))),
        VList(items.map { case (ref, pos, priority) =>
          VMap(Map(
            "ref" -> VStr(ref), "pos" -> VNum(pos.toDouble),
            "provides" -> VMap(Map("name" -> VStr("s")) ++ priority.map("priority" -> _))
          ))
        })
      ).flatMap(_.at("ref").asString).mkString(" ")

    def rank(items: (String, Int, Option[Value])*): String = ranked(items.toList)

    def num(n: Double): Option[Value] = Some(VNum(n))

    // Every step-th priority is NaN, in a list long enough for any sort. The
    // want is worked out here, NaN as 0 and then by place, and the mark is
    // the same sum in every port.
    def long(count: Int, step: Int): String = {
      def key(i: Int): Int = if (0 == i % step) 0 else (i * 13) % 40 - 20
      val want = (0 until count).toList.sortBy(i => (key(i), i))
      val mark = want.zipWithIndex.map { case (pos, place) => (place + 1) * pos }.sum
      val all = (0 until count).toList.map { i =>
        ("r" + i, i, num(if (0 == i % step) nan else key(i).toDouble))
      }
      (ranked(all) == want.map("r" + _).mkString(" ")).toString + " " + mark
    }

    val cases: List[(String, String, () => String)] = List(
      ("NaN then -1", "b a", () => rank(("a", 0, num(nan)), ("b", 1, num(-1)))),
      ("NaN then 1", "a b", () => rank(("a", 0, num(nan)), ("b", 1, num(1)))),
      ("1 then NaN", "b a", () => rank(("a", 0, num(1)), ("b", 1, num(nan)))),
      ("-1 then NaN", "a b", () => rank(("a", 0, num(-1)), ("b", 1, num(nan)))),
      ("NaN twice", "a b", () => rank(("b", 1, num(nan)), ("a", 0, num(nan)))),
      ("NaN and none", "a b", () => rank(("b", 1, num(nan)), ("a", 0, None))),
      ("none and NaN", "a b", () => rank(("b", 1, None), ("a", 0, num(nan)))),
      ("1, NaN, -1", "c b a",
        () => rank(("a", 0, num(1)), ("b", 1, num(nan)), ("c", 2, num(-1)))),
      ("infinite then 1e308", "b a", () => rank(("a", 0, num(inf)), ("b", 1, num(1e308)))),
      ("1e308 then infinite", "a b", () => rank(("a", 0, num(1e308)), ("b", 1, num(inf)))),
      ("-1e308 then -infinite", "b a", () => rank(("a", 0, num(-1e308)), ("b", 1, num(-inf)))),
      ("-infinite then -1e308", "a b", () => rank(("a", 0, num(-inf)), ("b", 1, num(-1e308)))),
      ("infinite twice", "a b", () => rank(("b", 1, num(inf)), ("a", 0, num(inf)))),
      ("-infinite twice", "a b", () => rank(("b", 1, num(-inf)), ("a", 0, num(-inf)))),
      ("infinite then -infinite", "b a", () => rank(("a", 0, num(inf)), ("b", 1, num(-inf)))),
      ("-infinite then infinite", "a b", () => rank(("a", 0, num(-inf)), ("b", 1, num(inf)))),
      ("0 then -0", "a b", () => rank(("b", 1, num(-0.0)), ("a", 0, num(0.0)))),
      ("-0 then 0", "a b", () => rank(("b", 1, num(0.0)), ("a", 0, num(-0.0)))),
      ("-0 among fractions", "d b c a",
        () => rank(("a", 0, num(0.5)), ("b", 1, num(-0.0)), ("c", 2, num(0.0)), ("d", 3, num(-0.5)))),
      // A host object is no number.
      ("a host object", "d b c a",
        () => rank(
          ("a", 0, num(0.5)), ("b", 1, Some(VOpaque(java.lang.Double.valueOf(5.0)))),
          ("c", 2, num(0.0)), ("d", 3, num(-0.5)))),
      ("96, every third NaN", "true 250013", () => long(96, 3)),
      ("40, every third NaN", "true 14902", () => long(40, 3)),
      ("128, every second NaN", "true 563670", () => long(128, 2)),
      ("200, every fifth NaN", "true 2007400", () => long(200, 5))
    )
    cases.foreach { case (name, want, run) =>
      val got =
        try run()
        catch { case e: Exception => "raised " + e.getClass.getSimpleName + ": " + e.getMessage }
      if (want != got) failures += ("priority: " + name + ": got " + got + ", want " + want)
    }
  }

  def main(args: Array[String]): Unit = {
    val source = Source.fromFile("../spec/plugin.json", "UTF-8")
    val spec = try Json.parse(source.mkString) finally source.close()

    runMapped(spec, "ref", Map(
      "parse" -> ((e: Value) => Plugin.parseRef(inOf(e))),
      "parsebad" -> ((e: Value) => Plugin.parseRef(inOf(e))),
      "format" -> ((e: Value) => VStr(Plugin.formatRef(argAt(e, 0), argAt(e, 1)))),
      "formatbad" -> ((e: Value) => VStr(Plugin.formatRef(argAt(e, 0), argAt(e, 1)))),
      "canon" -> ((e: Value) => VStr(Refs.canonRef(inOf(e)))),
      "name" -> ((e: Value) => VBool(Plugin.checkName(inOf(e)))),
      "tag" -> ((e: Value) => VBool(Plugin.checkTag(inOf(e)))),
      "bound" -> ((e: Value) => VBool(Plugin.checkName(inOf(e)))),
      "boundtag" -> ((e: Value) => VBool(Plugin.checkTag(inOf(e))))
    ))

    val env: Value => Value = (e: Value) => Plugin.applyEnv(inOf(e))
    runMapped(spec, "env", Map(
      "option" -> env, "value" -> env, "toggle" -> env,
      "profile" -> env, "ambiguous" -> env, "reserved" -> env
    ))

    val rng: Value => Value = (e: Value) => Version.parseRange(inOf(e))
    runMapped(spec, "version", Map(
      "range" -> rng, "rangebad" -> rng,
      "satisfies" -> ((e: Value) =>
        VBool(Version.satisfies(inOf(e).at("version"), inOf(e).at("range"))))
    ))

    val cap: Value => Value = (e: Value) =>
      VList(Capability.resolveCapability(inOf(e).at("req"), inOf(e).at("candidates")))
    runMapped(spec, "capability", Map("match" -> cap, "nested" -> cap, "rank" -> cap))

    val graph: Value => Value = (e: Value) => Graph.resolveGraph(inOf(e))
    runMapped(spec, "graph", Map("resolve" -> graph, "blocked" -> graph))

    runMapped(spec, "resolve", Map(
      "candidates" -> ((e: Value) => VList(Resolve.resolveCandidates(
        inOf(e).at("name").asString.getOrElse(""), inOf(e).at("sources")
      ).map(VStr.apply))),
      "from" -> ((e: Value) => VList(Resolve.resolveFrom(inOf(e))))
    ))

    // `config` picks its subject by group PREFIX rather than by name, because
    // the two functions split the section cleanly.
    runSection(spec, "config", group =>
      if (group.startsWith("norm")) Some((e: Value) => Plugin.normalizeConfig(inOf(e)))
      else if (group.startsWith("opt")) Some((e: Value) => Plugin.resolveOptions(inOf(e)))
      else None
    )

    driver.foreach { name =>
      runSection(spec, name, _ => Some((e: Value) => Driver.drive(e.at("in").items)))
    }

    // EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
    // GROUP with no subject; this closes the level above, because a whole
    // SECTION the runner never mentions is a section silently not run.
    val primary = spec.at("primary")
    val ran = pure ++ driver

    // The corpus metadata block is what turns on strict entry validation in
    // every runner, so a corpus that lost it must not silently downgrade this
    // port's checking.
    if (spec.at("PLUGIN").at("version") != VNum(1)) {
      failures += "corpus PLUGIN.version must be 1"
    }

    val missing = primary.keys.filterNot(ran.contains).sorted
    if (missing.nonEmpty) {
      failures += ("corpus sections no test runs: " + missing.mkString(", "))
    }
    val extra = ran.filterNot(primary.has).sorted
    if (extra.nonEmpty) {
      failures += ("tests name sections the corpus does not have: " + extra.mkString(", "))
    }

    // A floor, not a fixture: the corpus grows, and a run that suddenly covers
    // a fraction of it is the failure worth catching.
    if (ranEntries < 400) {
      failures += ("only " + ranEntries + " corpus entries reachable")
    }

    minusZero()
    nanBands()
    priorities()
    numbersWritten()

    if (failures.isEmpty) {
      println(
        "scala: " + ranEntries + " corpus entries across " + ranSections +
          " sections, all pass"
      )
      System.exit(0)
    }
    failures.foreach(System.err.println)
    System.err.println(
      "\nscala: " + failures.length + " failure(s) of " + ranEntries + " entries"
    )
    System.exit(1)
  }
}
