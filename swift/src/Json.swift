/// The JSON parser.
///
/// A hundred and fifty lines, and a hundred and fifty lines is cheaper than an
/// `import Foundation` in a library whose whole value model is an enum
/// `JSONSerialization` cannot produce.
public enum Json {

    public static func parse(_ text: String) throws -> Value {
        var parser = Parser(Array(text.unicodeScalars))
        parser.skipws()
        let value = try parser.value()
        parser.skipws()
        if parser.at < parser.chars.count {
            throw PluginError("plugin_json", "trailing input at \(parser.at)", [:])
        }
        return value
    }

    struct Parser {
        let chars: [Unicode.Scalar]
        var at: Int = 0

        init(_ chars: [Unicode.Scalar]) { self.chars = chars }

        mutating func skipws() {
            while at < chars.count,
                  chars[at] == " " || chars[at] == "\t" ||
                  chars[at] == "\n" || chars[at] == "\r" {
                at += 1
            }
        }

        mutating func value() throws -> Value {
            guard at < chars.count else {
                throw PluginError("plugin_json", "unexpected end of input", [:])
            }
            switch chars[at] {
            case "{": return try map()
            case "[": return try list()
            case "\"": return .str(try string())
            case "t": return try literal("true", .bool(true))
            case "f": return try literal("false", .bool(false))
            case "n": return try literal("null", .null)
            default: return try number()
            }
        }

        mutating func literal(_ word: String, _ value: Value) throws -> Value {
            let scalars = Array(word.unicodeScalars)
            guard at + scalars.count <= chars.count,
                  Array(chars[at ..< at + scalars.count]) == scalars else {
                throw PluginError("plugin_json", "unexpected input at \(at)", [:])
            }
            at += scalars.count
            return value
        }

        mutating func map() throws -> Value {
            var out: [String: Value] = [:]
            at += 1
            skipws()
            if at < chars.count, chars[at] == "}" {
                at += 1
                return .map(out)
            }
            while true {
                skipws()
                let key = try string()
                skipws()
                guard at < chars.count, chars[at] == ":" else {
                    throw PluginError("plugin_json", "expected : at \(at)", [:])
                }
                at += 1
                skipws()
                out[key] = try value()
                skipws()
                guard at < chars.count else {
                    throw PluginError("plugin_json", "unterminated map", [:])
                }
                if chars[at] == "," { at += 1; continue }
                guard chars[at] == "}" else {
                    throw PluginError("plugin_json", "expected } at \(at)", [:])
                }
                at += 1
                return .map(out)
            }
        }

        mutating func list() throws -> Value {
            var out: [Value] = []
            at += 1
            skipws()
            if at < chars.count, chars[at] == "]" {
                at += 1
                return .list(out)
            }
            while true {
                skipws()
                out.append(try value())
                skipws()
                guard at < chars.count else {
                    throw PluginError("plugin_json", "unterminated list", [:])
                }
                if chars[at] == "," { at += 1; continue }
                guard chars[at] == "]" else {
                    throw PluginError("plugin_json", "expected ] at \(at)", [:])
                }
                at += 1
                return .list(out)
            }
        }

        mutating func string() throws -> String {
            guard at < chars.count, chars[at] == "\"" else {
                throw PluginError("plugin_json", "expected string at \(at)", [:])
            }
            at += 1
            var out = String.UnicodeScalarView()
            while true {
                guard at < chars.count else {
                    throw PluginError("plugin_json", "unterminated string", [:])
                }
                let c = chars[at]
                if c == "\"" {
                    at += 1
                    return String(out)
                }
                if c == "\\" {
                    at += 1
                    guard at < chars.count else {
                        throw PluginError("plugin_json", "unterminated escape", [:])
                    }
                    switch chars[at] {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    case "b": out.append(Unicode.Scalar(8))
                    case "f": out.append(Unicode.Scalar(12))
                    case "u": out.append(try unicode())
                    default: out.append(chars[at])
                    }
                    at += 1
                    continue
                }
                out.append(c)
                at += 1
            }
        }

        /// The rest of a `\u` escape as one scalar, with `at` left on its last
        /// digit. A high surrogate joins the low one escaped after it; a half on
        /// its own is U+FFFD.
        mutating func unicode() throws -> Unicode.Scalar {
            guard var code = hexunit(at + 1) else {
                throw PluginError("plugin_json", "bad \\u escape", [:])
            }
            at += 4

            if 0xD800 <= code, 0xDBFF >= code, at + 2 < chars.count,
               chars[at + 1] == "\\", chars[at + 2] == "u",
               let low = hexunit(at + 3), 0xDC00 <= low, 0xDFFF >= low {
                at += 6
                code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
            }
            return Unicode.Scalar(code) ?? "\u{FFFD}"
        }

        /// Four hex digits as one UTF-16 code unit.
        func hexunit(_ from: Int) -> UInt32? {
            guard from + 4 <= chars.count else { return nil }
            var code: UInt32 = 0
            for c in chars[from ..< from + 4] {
                guard let digit = c.hexDigitValue else { return nil }
                code = code * 16 + UInt32(digit)
            }
            return code
        }

        /// JSON's number and nothing wider: `Double(_:)` takes 01, +1, 1. and .5.
        mutating func number() throws -> Value {
            let start = at
            if at < chars.count, chars[at] == "-" { at += 1 }
            if at < chars.count, chars[at] == "0" {
                at += 1
            } else if digits() == 0 {
                throw PluginError("plugin_json", "unexpected input at \(at)", [:])
            }
            if at < chars.count, chars[at] == "." {
                at += 1
                if digits() == 0 { throw PluginError("plugin_json", "bad number at \(start)", [:]) }
            }
            if at < chars.count, chars[at] == "e" || chars[at] == "E" {
                at += 1
                if at < chars.count, chars[at] == "+" || chars[at] == "-" { at += 1 }
                if digits() == 0 { throw PluginError("plugin_json", "bad number at \(start)", [:]) }
            }
            guard let n = Double(String(String.UnicodeScalarView(chars[start ..< at]))) else {
                throw PluginError("plugin_json", "bad number at \(start)", [:])
            }
            return .num(n)
        }

        mutating func digits() -> Int {
            let from = at
            while at < chars.count, ("0" ... "9").contains(chars[at]) { at += 1 }
            return at - from
        }
    }
}

extension Unicode.Scalar {
    var hexDigitValue: Int? {
        switch self {
        case "0" ... "9": return Int(value - 48)
        case "a" ... "f": return Int(value - 87)
        case "A" ... "F": return Int(value - 55)
        default: return nil
        }
    }
}
