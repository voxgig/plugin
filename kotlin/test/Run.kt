package voxgig.plugin.test

import voxgig.plugin.Binding
import voxgig.plugin.BindingFn
import voxgig.plugin.Capability
import voxgig.plugin.Graph
import voxgig.plugin.OrderNode
import voxgig.plugin.Plugin
import voxgig.plugin.Point
import voxgig.plugin.Refs
import voxgig.plugin.Resolve
import voxgig.plugin.Types
import voxgig.plugin.Version
import kotlin.system.exitProcess

/**
 * The whole suite: pure sections by direct call, driver sections by command
 * list, and a coverage guard above both.
 *
 * A plain runner rather than JUnit or kotlin.test, for the same reason the port
 * has no gradle `dependencies` block: a conformance suite whose only job is to
 * run one corpus and report which entries disagree does not need a framework,
 * and adding one would make `make test` depend on a resolver nobody else in
 * this repo has.
 */
object Run {

    private val failures = ArrayList<String>()
    private var ranSections = 0
    private var ranEntries = 0

    private val PURE = listOf(
        "ref", "env", "version", "capability", "graph", "resolve", "config"
    )
    private val DRIVER = listOf(
        "lifecycle", "order", "point", "export", "depend",
        "declare", "state", "resource", "nest", "trace", "apply", "error"
    )

    private fun inOf(e: Any?): Any? = Types.get(e, "in")

    private fun argAt(e: Any?, i: Int): Any? {
        val args = (Types.get(e, "args") ?: emptyList<Any?>()) as List<*>
        return if (i < args.size) args[i] else null
    }

    /**
     * Dispatch every group, and fail on a group the runner does not know - a
     * group silently not run is worse than a failure.
     */
    private fun runSection(
        spec: Any?,
        name: String,
        subjectFor: (String) -> ((Any?) -> Any?)?
    ) {
        val groups = Corpus.section(spec, name)
        ranSections++
        for (group in groups.keys.sorted()) {
            val fn = subjectFor(group)
            if (null == fn) {
                failures.add("$name: corpus group with no subject: $group")
                continue
            }
            groups[group]!!.forEachIndexed { i, entry ->
                ranEntries++
                val why = Corpus.check(entry, fn)
                if (null != why) failures.add("$name/${Corpus.label(group, i, entry)}: $why")
            }
        }
    }

    /** The common case: a group name selects the subject directly. */
    private fun runMapped(spec: Any?, name: String, subjects: Map<String, (Any?) -> Any?>) =
        runSection(spec, name) { subjects[it] }

    @JvmStatic
    fun main(args: Array<String>) {
        val spec = Corpus.corpus()

        runMapped(
            spec, "ref",
            mapOf(
                "parse" to { e: Any? -> Plugin.parseRef(inOf(e)) },
                "parsebad" to { e: Any? -> Plugin.parseRef(inOf(e)) },
                "format" to { e: Any? -> Plugin.formatRef(argAt(e, 0), argAt(e, 1)) },
                "formatbad" to { e: Any? -> Plugin.formatRef(argAt(e, 0), argAt(e, 1)) },
                "canon" to { e: Any? -> Refs.canonRef(inOf(e)) },
                "name" to { e: Any? -> Plugin.checkName(inOf(e)) },
                "tag" to { e: Any? -> Plugin.checkTag(inOf(e)) },
                "bound" to { e: Any? -> Plugin.checkName(inOf(e)) },
                "boundtag" to { e: Any? -> Plugin.checkTag(inOf(e)) }
            )
        )

        val env = { e: Any? -> Plugin.applyEnv(inOf(e)) }
        runMapped(
            spec, "env",
            mapOf(
                "option" to env, "value" to env, "toggle" to env,
                "profile" to env, "ambiguous" to env, "reserved" to env
            )
        )

        val rng = { e: Any? -> Version.parseRange(inOf(e)) }
        runMapped(
            spec, "version",
            mapOf(
                "range" to rng, "rangebad" to rng,
                "satisfies" to { e: Any? ->
                    Version.satisfies(
                        Types.get(inOf(e), "version"), Types.get(inOf(e), "range")
                    )
                }
            )
        )

        val cap = { e: Any? ->
            Capability.resolveCapability(
                Types.get(inOf(e), "req"), Types.get(inOf(e), "candidates")
            )
        }
        runMapped(spec, "capability", mapOf("match" to cap, "nested" to cap, "rank" to cap))

        val graph = { e: Any? -> Graph.resolveGraph(inOf(e)) }
        runMapped(spec, "graph", mapOf("resolve" to graph, "blocked" to graph))

        runMapped(
            spec, "resolve",
            mapOf(
                "candidates" to { e: Any? ->
                    Resolve.resolveCandidates(
                        Types.get(inOf(e), "name") as String, Types.get(inOf(e), "sources")
                    )
                },
                "from" to { e: Any? -> Resolve.resolveFrom(inOf(e)) }
            )
        )

        // `config` picks its subject by group PREFIX rather than by name,
        // because the two functions split the section cleanly.
        runSection(spec, "config") { group ->
            when {
                group.startsWith("norm") -> { e: Any? -> Plugin.normalizeConfig(inOf(e)) }
                group.startsWith("opt") -> { e: Any? -> Plugin.resolveOptions(inOf(e)) }
                else -> null
            }
        }

        for (name in DRIVER) {
            runSection(spec, name) {
                { e: Any? -> Driver.drive(Types.get(e, "in") as List<Any?>) }
            }
        }

        // EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails
        // on a GROUP with no subject; this closes the level above, because a
        // whole SECTION the runner never mentions is a section silently not
        // run.
        val primary = Types.get(spec, "primary") ?: emptyMap<String, Any?>()
        val ran = PURE + DRIVER

        // The corpus metadata block is what turns on strict entry validation in
        // every runner, so a corpus that lost it must not silently downgrade
        // this port's checking.
        val pluginVersion = Types.get(Types.get(spec, "PLUGIN") ?: emptyMap<String, Any?>(), "version")
        if (1.0 != pluginVersion) failures.add("corpus PLUGIN.version must be 1")

        val missing = Types.keys(primary).filter { !ran.contains(it) }.sorted()
        if (missing.isNotEmpty()) {
            failures.add("corpus sections no test runs: ${missing.joinToString(", ")}")
        }
        val extra = ran.filter { !Types.has(primary, it) }.sorted()
        if (extra.isNotEmpty()) {
            failures.add(
                "tests name sections the corpus does not have: ${extra.joinToString(", ")}"
            )
        }

        // A floor, not a fixture: the corpus grows, and a run that suddenly
        // covers a fraction of it is the failure worth catching.
        if (400 > ranEntries) failures.add("only $ranEntries corpus entries reachable")

        // A host builds a document from kotlin's own number types. The
        // corpus reader makes a Double of every number, so no entry holds
        // another.
        val twos: List<Any> = listOf(2, 2L, 2f, 2.toShort(), java.math.BigDecimal("2"), 2.0)
        for (two in twos) {
            val order = Plugin.resolveOrder(
                listOf(
                    OrderNode("a", 0, mapOf("band" to two)),
                    OrderNode("b", 1, mapOf("band" to 1.0))
                )
            )
            if (listOf("b", "a") != order) {
                failures.add("native: a band of ${two.javaClass.simpleName} 2 orders as $order")
            }
        }

        // No document states negative zero, and a caller can. It ties with
        // zero, so position and ref decide.
        val minus = Plugin.resolveOrder(
            listOf(
                OrderNode("b", 0, mapOf("band" to 0.0)),
                OrderNode("a", 1, mapOf("band" to -0.0))
            )
        )
        if (listOf("b", "a") != minus) {
            failures.add("native: a band of negative zero orders as $minus")
        }
        val keep: BindingFn = { _, arg -> arg }
        val tied = Point.pointProvider(
            listOf(Binding("b", "p", keep, 0.0), Binding("a", "p", keep, -0.0)),
            null
        )
        if ("a" != tied.winner?.ref) {
            failures.add("native: a band of negative zero picks ${tied.winner?.ref}")
        }

        nanBands(keep)
        priorities()

        if (failures.isEmpty()) {
            println("kotlin: $ranEntries corpus entries across $ranSections sections, all pass")
            exitProcess(0)
        }
        for (f in failures) System.err.println(f)
        System.err.println("\nkotlin: ${failures.size} failure(s) of $ranEntries entries")
        exitProcess(1)
    }
    // JSON cannot state NaN, so the corpus holds no band of it.
    private fun nanBands(keep: BindingFn) {
        val nan = Double.NaN

        fun order(vararg given: List<Any?>): String = Plugin.resolveOrder(
            given.map {
                OrderNode(it[0] as String, it[1] as Int, if (2 < it.size) mapOf("band" to it[2]) else null)
            }
        ).joinToString(" ")

        fun pick(vararg given: Pair<String, Double>): String {
            val out = Point.pointProvider(
                given.map { Binding(it.first, "v", keep, it.second) },
                mapOf("kind" to "provider")
            )
            return "${out.winner?.ref} over ${out.shadowed.joinToString(" ")}"
        }

        // `uppercase()` is not in the older of the two compilers CI builds with,
        // and `toUpperCase()` is an error in the newer.
        fun upper(s: String): String =
            buildString(s.length) { for (c in s) append(if (c in 'a'..'z') c - 32 else c) }

        fun hosted(bands: List<Pair<String, Double>>, last: String): String {
            val cmds = mutableListOf<Any?>(
                mapOf("do" to "host", "points" to mapOf("v" to mapOf("kind" to "provider")))
            )
            for ((name, band) in bands) {
                cmds.add(
                    mapOf(
                        "do" to "ready", "ref" to "provider\$$name", "definition" to "provider",
                        "options" to mapOf("point" to "v", "value" to upper(name)),
                        "order" to mapOf("band" to band)
                    )
                )
            }
            cmds.add(mapOf("do" to last, "point" to "v"))
            val result = Driver.drive(cmds)["result"]
            return if (result is List<*>) result.joinToString(" ") else result.toString()
        }

        val first = listOf("a" to nan, "b" to 1.0, "c" to 0.0)
        val second = listOf("a" to 1.0, "b" to nan, "c" to 0.0)
        val third = listOf("a" to nan, "b" to -1.0)

        val cases: List<Triple<String, String, () -> String>> = listOf(
            Triple("order: 1 then NaN", "a b") { order(listOf("b", 1, 1.0), listOf("a", 0, nan)) },
            Triple("order: NaN twice", "a b") { order(listOf("b", 1, nan), listOf("a", 0, nan)) },
            Triple("order: 1, NaN, 0", "b c a") {
                order(listOf("a", 0, 1.0), listOf("b", 1, nan), listOf("c", 2, 0.0))
            },
            Triple("order: NaN twice and none", "a b c") {
                order(listOf("b", 1, nan), listOf("c", 2, nan), listOf("a", 0))
            },
            Triple("order: NaN then -1", "b a") { order(listOf("a", 0, nan), listOf("b", 1, -1.0)) },
            Triple("pick: NaN twice", "a over b") { pick("b" to nan, "a" to nan) },
            Triple("pick: 1, NaN, 2", "b over c a") { pick("c" to 1.0, "a" to nan, "b" to 2.0) },
            Triple("pick: -1 then NaN", "a over b") { pick("b" to -1.0, "a" to nan) },
            Triple("host NaN, 1, 0: order", "provider\$a provider\$c provider\$b") { hosted(first, "order") },
            Triple("host NaN, 1, 0: provider", "B") { hosted(first, "provider") },
            Triple("host NaN, 1, 0: shadowed", "provider\$a provider\$c") { hosted(first, "shadowed") },
            Triple("host 1, NaN, 0: order", "provider\$b provider\$c provider\$a") { hosted(second, "order") },
            Triple("host 1, NaN, 0: provider", "A") { hosted(second, "provider") },
            Triple("host 1, NaN, 0: shadowed", "provider\$b provider\$c") { hosted(second, "shadowed") },
            Triple("host NaN, -1: order", "provider\$b provider\$a") { hosted(third, "order") },
            Triple("host NaN, -1: provider", "A") { hosted(third, "provider") },
            Triple("host NaN, -1: shadowed", "provider\$b") { hosted(third, "shadowed") }
        )
        for ((name, want, run) in cases) {
            val got = try {
                run()
            } catch (e: Exception) {
                "raised ${e.javaClass.simpleName}: ${e.message}"
            }
            if (want != got) failures.add("nan band: $name: got $got, want $want")
        }
    }

    // A priority JSON cannot state, so the corpus holds none of these.
    private fun priorities() {
        val nan = Double.NaN
        val inf = Double.POSITIVE_INFINITY
        val huge = java.math.BigInteger.TEN.pow(400)

        fun rank(vararg given: List<Any?>): String = Capability.resolveCapability(
            mapOf("name" to "s"),
            given.map {
                val provides = mutableMapOf<String, Any?>("name" to "s")
                if (2 < it.size) provides["priority"] = it[2]
                mapOf("ref" to it[0], "pos" to it[1], "provides" to provides)
            }
        ).joinToString(" ") { Types.get(it, "ref").toString() }

        // Every step-th priority is NaN, in a list long enough for any sort.
        // The want is worked out here, NaN as 0 and then by place, and the
        // mark is the same sum in every port.
        fun long(count: Int, step: Int): String {
            fun key(i: Int): Int = if (0 == i % step) 0 else (i * 13) % 40 - 20
            val want = (0 until count).sortedWith(compareBy<Int>({ key(it) }, { it }))
            var mark = 0
            for (place in 0 until count) mark += (place + 1) * want[place]
            val given = (0 until count).map {
                listOf("r$it", it, if (0 == it % step) nan else key(it).toDouble())
            }
            val same = rank(*given.toTypedArray()) == want.joinToString(" ") { "r$it" }
            return "$same $mark"
        }

        val cases = mutableListOf<Triple<String, String, () -> String>>(
            Triple("NaN then -1", "b a") { rank(listOf("a", 0, nan), listOf("b", 1, -1.0)) },
            Triple("NaN then 1", "a b") { rank(listOf("a", 0, nan), listOf("b", 1, 1.0)) },
            Triple("1 then NaN", "b a") { rank(listOf("a", 0, 1.0), listOf("b", 1, nan)) },
            Triple("-1 then NaN", "a b") { rank(listOf("a", 0, -1.0), listOf("b", 1, nan)) },
            Triple("NaN twice", "a b") { rank(listOf("b", 1, nan), listOf("a", 0, nan)) },
            Triple("NaN and none", "a b") { rank(listOf("b", 1, nan), listOf("a", 0)) },
            Triple("none and NaN", "a b") { rank(listOf("b", 1), listOf("a", 0, nan)) },
            Triple("1, NaN, -1", "c b a") {
                rank(listOf("a", 0, 1.0), listOf("b", 1, nan), listOf("c", 2, -1.0))
            },
            Triple("infinite then 1e308", "b a") { rank(listOf("a", 0, inf), listOf("b", 1, 1e308)) },
            Triple("1e308 then infinite", "a b") { rank(listOf("a", 0, 1e308), listOf("b", 1, inf)) },
            Triple("-1e308 then -infinite", "b a") { rank(listOf("a", 0, -1e308), listOf("b", 1, -inf)) },
            Triple("-infinite then -1e308", "a b") { rank(listOf("a", 0, -inf), listOf("b", 1, -1e308)) },
            Triple("infinite twice", "a b") { rank(listOf("b", 1, inf), listOf("a", 0, inf)) },
            Triple("-infinite twice", "a b") { rank(listOf("b", 1, -inf), listOf("a", 0, -inf)) },
            Triple("infinite then -infinite", "b a") { rank(listOf("a", 0, inf), listOf("b", 1, -inf)) },
            Triple("-infinite then infinite", "a b") { rank(listOf("a", 0, -inf), listOf("b", 1, inf)) },
            Triple("0 then -0", "a b") { rank(listOf("b", 1, -0.0), listOf("a", 0, 0.0)) },
            Triple("-0 then 0", "a b") { rank(listOf("b", 1, 0.0), listOf("a", 0, -0.0)) },
            Triple("-0 among fractions", "d b c a") {
                rank(listOf("a", 0, 0.5), listOf("b", 1, -0.0), listOf("c", 2, 0.0), listOf("d", 3, -0.5))
            },
            Triple("two that share a double", "a b") {
                rank(listOf("b", 1, 9007199254740992L), listOf("a", 0, 9007199254740993L))
            },
            Triple("two that share a double, the other way", "a b") {
                rank(listOf("b", 1, 9007199254740993L), listOf("a", 0, 9007199254740992L))
            },
            Triple("a BigInteger past a double, twice", "a b") {
                rank(listOf("b", 1, huge), listOf("a", 0, huge.pow(2)))
            },
            Triple("a BigInteger past a double, then 1e308", "b a") {
                rank(listOf("a", 0, huge), listOf("b", 1, 1e308))
            },
            Triple("a BigDecimal of a half", "c b a") {
                rank(listOf("a", 0, 1.0), listOf("b", 1, java.math.BigDecimal("0.5")), listOf("c", 2))
            },
            Triple("96, every third NaN", "true 250013") { long(96, 3) },
            Triple("40, every third NaN", "true 14902") { long(40, 3) },
            Triple("128, every second NaN", "true 563670") { long(128, 2) },
            Triple("200, every fifth NaN", "true 2007400") { long(200, 5) }
        )
        // Kotlin's own number types: the band reader takes each, and so
        // does this.
        val twos: List<Any> = listOf(
            2, 2L, 2f, 2.toShort(), 2.toByte(), java.math.BigDecimal("2"),
            java.math.BigInteger.valueOf(2), java.util.concurrent.atomic.AtomicLong(2)
        )
        for (two in twos) {
            cases.add(
                Triple("a ${two.javaClass.simpleName} of 2", "c b a") {
                    rank(listOf("a", 0, 3.0), listOf("b", 1, two), listOf("c", 2, 1.0))
                }
            )
        }
        for ((name, want, run) in cases) {
            val got = try {
                run()
            } catch (e: Exception) {
                "raised ${e.javaClass.simpleName}: ${e.message}"
            }
            if (want != got) failures.add("priority: $name: got $got, want $want")
        }
    }
}
