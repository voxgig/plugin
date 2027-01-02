package voxgig.plugin

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.util.TreeMap

/**
 * The JSON parser and writer, and the only ones this port has.
 *
 * NO JACKSON, NO GSON, NO KOTLINX.SERIALIZATION, NO JUNIT (section 16). The
 * library is allowed exactly one runtime dependency, `voxgig/struct`, which
 * has no kotlin port; everything else is the kotlin stdlib and the JDK.
 * Parsing the corpus is a hundred and fifty lines, and a hundred and fifty
 * lines is cheaper than a gradle `dependencies` block every embedding host
 * inherits - and it keeps this port buildable by `kotlinc` alone.
 */
object Json {

    fun parse(text: String): Any? {
        val parser = Parser(text)
        parser.skipws()
        val value = parser.value()
        parser.skipws()
        if (parser.at < parser.chars.size) {
            throw IllegalArgumentException("trailing input at ${parser.at}")
        }
        return value
    }

    /** Compact JSON, map keys in sorted order (which a `TreeMap` already is). */
    fun write(value: Any?): String {
        val out = StringBuilder()
        writeTo(value, out)
        return out.toString()
    }

    /**
     * A value where text was wanted, as the canonical's `+` joins it into a
     * message: a number as JavaScript's `String` writes it, which names NaN
     * and an infinity, and any other value as Kotlin writes it.
     */
    fun joined(value: Any?): String {
        if (value !is Number) return "$value"
        val n = value.toDouble()
        if (n.isNaN()) return "NaN"
        if (n.isInfinite()) return if (0.0 < n) "Infinity" else "-Infinity"
        return writeNumber(n)
    }

    private fun writeTo(value: Any?, out: StringBuilder) {
        when (value) {
            null -> out.append("null")
            is Boolean -> out.append(if (value) "true" else "false")
            is Number -> out.append(writeNumber(value.toDouble()))
            is String -> writeString(value, out)
            is List<*> -> {
                out.append('[')
                value.forEachIndexed { i, v ->
                    if (0 < i) out.append(',')
                    writeTo(v, out)
                }
                out.append(']')
            }
            is Map<*, *> -> {
                out.append('{')
                Types.keys(value).forEachIndexed { i, k ->
                    if (0 < i) out.append(',')
                    writeString(k, out)
                    out.append(':')
                    writeTo(value[k], out)
                }
                out.append('}')
            }
            // Anything the model has no JSON spelling for - a host, an
            // instance handle, a callback the driver exported.
            else -> out.append("\"(opaque)\"")
        }
    }

    /**
     * A number as `JSON.stringify` writes it: the fewest digits that read
     * back, plain from 1e-6 up to 1e21 and with an exponent outside that.
     * NaN and the infinities are `null`. `Double.toString` has a layout of
     * its own, and writes the smallest double as `4.9E-324`.
     */
    private fun writeNumber(value: Double): String {
        if (value.isNaN() || value.isInfinite()) return "null"
        if (0.0 == value) return "0"

        val mag = Math.abs(value)
        val exact = BigDecimal(mag)
        var near = exact
        for (places in 1..17) {
            near = exact.round(MathContext(places, RoundingMode.HALF_EVEN))
            if (mag == near.toDouble()) break
            // The doubles below a power of two lie closer than those above
            // it, so the text one step the other way may read back where
            // the nearest does not.
            val other = if (near < exact) near.add(near.ulp()) else near.subtract(near.ulp())
            if (mag == other.toDouble()) {
                near = other
                break
            }
        }

        near = near.stripTrailingZeros()
        val digits = near.unscaledValue().toString()
        val count = digits.length
        val point = count - near.scale()
        val sign = if (value < 0) "-" else ""

        if (count <= point && point <= 21) {
            return sign + digits + "0".repeat(point - count)
        }
        if (0 < point && point <= 21) {
            return sign + digits.substring(0, point) + "." + digits.substring(point)
        }
        if (-6 < point && point <= 0) {
            return sign + "0." + "0".repeat(-point) + digits
        }
        val head = digits.substring(0, 1) + if (1 < count) "." + digits.substring(1) else ""
        return sign + head + (if (point < 1) "e-" else "e+") + Math.abs(point - 1)
    }

    private fun writeString(value: String, out: StringBuilder) {
        out.append('"')
        for (c in value) {
            when {
                '"' == c -> out.append("\\\"")
                CHAR_BACKSLASH == c -> out.append("\\\\")
                CHAR_NEWLINE == c -> out.append("\\n")
                CHAR_RETURN == c -> out.append("\\r")
                CHAR_TAB == c -> out.append("\\t")
                c < CHAR_SPACE -> out.append("\\u%04x".format(codeOf(c)))
                else -> out.append(c)
            }
        }
        out.append('"')
    }

    // `Char.code` is Kotlin 1.5+ and does not resolve on the 1.3.31 ubuntu
    // ships to CI; `Char.toInt()` is deprecated from 1.5 and the Makefile
    // builds -Werror. `Char.minus(Char)` has been Int since 1.0 and is
    // deprecated in neither, so it is the one spelling both compilers take.
    private fun codeOf(c: Char): Int = c - '\u0000'

    private const val CHAR_SPACE = '\u0020'

    private const val CHAR_BACKSLASH = '\u005C'
    private const val CHAR_NEWLINE = '\u000A'
    private const val CHAR_RETURN = '\u000D'
    private const val CHAR_TAB = '\u0009'
    private const val CHAR_BACKSPACE = '\u0008'
    private const val CHAR_FORMFEED = '\u000C'

    private class Parser(text: String) {
        val chars: CharArray = text.toCharArray()
        var at: Int = 0

        fun skipws() {
            while (at < chars.size &&
                (' ' == chars[at] || CHAR_TAB == chars[at] ||
                    CHAR_NEWLINE == chars[at] || CHAR_RETURN == chars[at])
            ) {
                at++
            }
        }

        fun value(): Any? = when (chars[at]) {
            '{' -> map()
            '[' -> list()
            '"' -> string()
            't' -> literal("true", true)
            'f' -> literal("false", false)
            'n' -> literal("null", null)
            else -> number()
        }

        fun literal(word: String, value: Any?): Any? {
            if (at + word.length > chars.size ||
                String(chars, at, word.length) != word
            ) {
                throw IllegalArgumentException("unexpected input at $at")
            }
            at += word.length
            return value
        }

        fun map(): Map<String, Any?> {
            val out = TreeMap<String, Any?>()
            at++
            skipws()
            if ('}' == chars[at]) {
                at++
                return out
            }
            while (true) {
                skipws()
                val key = string()
                skipws()
                if (':' != chars[at]) throw IllegalArgumentException("expected : at $at")
                at++
                skipws()
                out[key] = value()
                skipws()
                if (',' == chars[at]) {
                    at++
                    continue
                }
                if ('}' != chars[at]) throw IllegalArgumentException("expected } at $at")
                at++
                return out
            }
        }

        fun list(): List<Any?> {
            val out = ArrayList<Any?>()
            at++
            skipws()
            if (']' == chars[at]) {
                at++
                return out
            }
            while (true) {
                skipws()
                out.add(value())
                skipws()
                if (',' == chars[at]) {
                    at++
                    continue
                }
                if (']' != chars[at]) throw IllegalArgumentException("expected ] at $at")
                at++
                return out
            }
        }

        fun string(): String {
            if ('"' != chars[at]) throw IllegalArgumentException("expected string at $at")
            at++
            val out = StringBuilder()
            while (true) {
                if (at >= chars.size) throw IllegalArgumentException("unterminated string")
                val c = chars[at]
                if ('"' == c) {
                    at++
                    return out.toString()
                }
                if (CHAR_BACKSLASH == c) {
                    at++
                    val e = chars[at]
                    when (e) {
                        'n' -> out.append(CHAR_NEWLINE)
                        't' -> out.append(CHAR_TAB)
                        'r' -> out.append(CHAR_RETURN)
                        'b' -> out.append(CHAR_BACKSPACE)
                        'f' -> out.append(CHAR_FORMFEED)
                        'u' -> {
                            out.append(String(chars, at + 1, 4).toInt(16).toChar())
                            at += 4
                        }
                        else -> out.append(e)
                    }
                    at++
                    continue
                }
                out.append(c)
                at++
            }
        }

        /** JSON's number and nothing wider: `toDouble` takes 01, +1, 1. and .5. */
        fun number(): Double {
            val start = at
            if (at < chars.size && '-' == chars[at]) at++
            if (at < chars.size && '0' == chars[at]) {
                at++
            } else if (0 == digits()) {
                throw IllegalArgumentException("unexpected input at $at")
            }
            if (at < chars.size && '.' == chars[at]) {
                at++
                if (0 == digits()) throw IllegalArgumentException("bad number at $start")
            }
            if (at < chars.size && ('e' == chars[at] || 'E' == chars[at])) {
                at++
                if (at < chars.size && ('+' == chars[at] || '-' == chars[at])) at++
                if (0 == digits()) throw IllegalArgumentException("bad number at $start")
            }
            return String(chars, start, at - start).toDouble()
        }

        fun digits(): Int {
            val from = at
            while (at < chars.size && chars[at] in '0'..'9') at++
            return at - from
        }
    }
}
