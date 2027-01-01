//! The reader's own cases. The corpus is JSON, so none of its entries is
//! text that `JSON.parse` refuses, and `apply_env` hands the reader any
//! text an environment variable holds. The expected side is a literal,
//! matched here: the reader is not its own judge.

use std::collections::BTreeMap;

use voxgig_plugin::config::{check_shape, resolve_options};
use voxgig_plugin::env::apply_env;
use voxgig_plugin::types::{details, formaterror};
use voxgig_plugin::value::{self, Value};

fn number(text: &str) -> f64 {
    match value::parse(text) {
        Ok(Value::Num(n)) => n,
        Ok(other) => panic!("{:?} is read as {}", text, other.json()),
        Err(why) => panic!("{:?} is refused: {}", text, why),
    }
}

fn refused(text: &str) {
    if let Ok(read) = value::parse(text) {
        panic!("{:?} is read, as {}", text, read.json());
    }
}

/// What `apply_env` makes of one variable's text, as the option it sets.
fn option(text: &str) -> Value {
    let mut env = BTreeMap::new();
    env.insert("VOXGIG_PLUGIN_R_N".to_string(), Value::str(text));
    let mut input = BTreeMap::new();
    input.insert("refs".to_string(), Value::List(vec![Value::str("r")]));
    input.insert("env".to_string(), Value::Map(env));
    match apply_env(&Value::Map(input)) {
        Ok(out) => out.get("options").get("r").get("n"),
        Err(_) => panic!("apply_env raised for {:?}", text),
    }
}

#[test]
fn a_number_is_read_by_jsons_grammar() {
    assert!(0.0 == number("0"));
    assert!(number("-0").is_sign_negative() && 0.0 == number("-0"));
    assert!(1.5 == number("1.5"));
    assert!(-2.25 == number("-2.25"));
    assert!(100.0 == number("1e2"));
    assert!(0.015 == number("1.5E-2"));
    assert!(1200.0 == number("12e+2"));
    assert!(0.000001 == number("0.000001"));
    assert!(1.2345678901234567e29 == number("123456789012345678901234567890"));
    assert!(7.0 == number(" 7 "));

    for text in [
        "01", "-01", "+1", "1.", "1.e2", ".5", "-.5", "1e", "1e+", "-", "--1", "1.5.5", "0x10",
        "1_000", "Infinity", "NaN", "",
    ] {
        refused(text);
    }
}

#[test]
fn a_raw_control_character_in_a_string_is_refused() {
    for raw in ["\n", "\t", "\r", "\u{1}", "\u{1f}", "\u{0}"] {
        refused(&format!("\"a{}b\"", raw));
        refused(&format!("{{\"a{}b\":1}}", raw));
    }

    match value::parse("\"a\\n\\u0001b\u{7f}\u{a0}\"") {
        Ok(Value::Str(text)) => assert!("a\n\u{1}b\u{7f}\u{a0}" == text),
        _ => panic!("an escaped control character, or a raw one from U+0020 up, is not read"),
    }
}

#[test]
fn a_number_that_is_not_finite_is_written_as_null() {
    assert!(number("1e999").is_infinite());

    let read = value::parse("[1e999,-1e999,1.5,100]").expect("JSON");
    assert!("[null,null,1.5,100]" == read.json());
    assert!("null" == Value::Num(f64::NAN).json());
}

#[test]
fn an_environment_value_that_is_not_json_stays_text() {
    for text in ["01", "-01", "+1", "1.", ".5", "1.e2", "1e", "0x10", "-", "\"a\tb\""] {
        match option(text) {
            Value::Str(kept) => assert!(text == kept, "{:?} became {:?}", text, kept),
            other => panic!("{:?} became {}", text, other.json()),
        }
    }

    for (text, want) in [("8080", 8080.0), ("1.5", 1.5), ("1e2", 100.0), ("-0.25", -0.25)] {
        match option(text) {
            Value::Num(n) => assert!(want == n, "{:?} became {}", text, n),
            other => panic!("{:?} became {}", text, other.json()),
        }
    }
}

#[test]
fn a_number_is_written_as_the_canonical_lays_it_out() {
    for (text, want) in [
        ("1e21", "1e+21"),
        ("1.5e300", "1.5e+300"),
        ("1.7976931348623157e308", "1.7976931348623157e+308"),
        ("1e-7", "1e-7"),
        ("-1.5e-7", "-1.5e-7"),
        ("5e-324", "5e-324"),
        ("123456789012345680000", "123456789012345680000"),
        ("1e20", "100000000000000000000"),
        ("9007199254740993", "9007199254740992"),
        ("0.000001", "0.000001"),
        ("0.0000012", "0.0000012"),
        ("0.1", "0.1"),
        ("100", "100"),
        ("-2.5", "-2.5"),
        ("-0", "0"),
    ] {
        let read = value::parse(text).expect("JSON");
        assert!(want == read.json(), "{} is written as {}", text, read.json());
    }

    assert!("0.30000000000000004" == Value::Num(0.1 + 0.2).json());
}

#[test]
fn an_error_carries_a_number_as_the_canonical_writes_it() {
    let shape = value::parse("{\"m\":{\"$MERGE\":{\"deep\":1e-7}}}").expect("JSON");
    match check_shape(&shape) {
        Err(raised) => assert!(
            "plugin/plugin_shape_invalid: invalid $MERGE deep at m: 1e-7 [key=\"m\"]"
                == raised.message,
            "{}",
            raised.message
        ),
        Ok(()) => panic!("a deep of 1e-7 is accepted"),
    }
}

/// The message `resolve_options` refuses a `$MERGE` directive with, or
/// `no error`.
fn unmerged(directive: Value) -> String {
    let mut merge = Value::map();
    merge.set("$MERGE", directive);
    let mut shape = Value::map();
    shape.set("m", merge);
    let mut input = Value::map();
    input.set("ref", Value::str("r"));
    input.set("shape", shape);
    match resolve_options(&input) {
        Ok(_) => "no error".to_string(),
        Err(raised) => raised.message,
    }
}

/// The corpus cannot state NaN, an infinity or negative zero: these are
/// doubles a host builds.
#[test]
fn a_number_a_host_builds_is_written_as_the_canonical_writes_it() {
    let tiny = f64::from_bits(1);
    let written = [
        (f64::NAN, "null"),
        (f64::INFINITY, "null"),
        (0.0, "0"),
        (-0.0, "0"),
        (9007199254740992.0, "9007199254740992"),
        (9007199254740994.0, "9007199254740994"),
        (9223372036854775808.0, "9223372036854776000"),
        (18446744073709551616.0, "18446744073709552000"),
        (1e21, "1e+21"),
        (1e-7, "1e-7"),
        (tiny, "5e-324"),
        (f64::MAX, "1.7976931348623157e+308"),
        (1e20, "100000000000000000000"),
        (1e300, "1e+300"),
        (1e-6, "0.000001"),
        (0.1 + 0.2, "0.30000000000000004"),
        (1.5, "1.5"),
        (100.0, "100"),
        (123456789012345680000.0, "123456789012345680000"),
        (1e16, "10000000000000000"),
        (999999999999999900000.0, "999999999999999900000"),
        (1e22, "1e+22"),
        (1e23, "1e+23"),
        (1.5e-10, "1.5e-10"),
        (4.35, "4.35"),
        (0.000001234, "0.000001234"),
        (1.2345e-7, "1.2345e-7"),
        (3.0 * tiny, "1.5e-323"),
        (f64::MIN_POSITIVE, "2.2250738585072014e-308"),
        (0.1, "0.1"),
        (1.0 / 3.0, "0.3333333333333333"),
        (5e-7, "5e-7"),
        (12345.678, "12345.678"),
        // Each lies half way between the nearest texts, and the even one is taken.
        (1000000000000000.25, "1000000000000000.2"),
        (1698647315214360.75, "1698647315214360.8"),
        (190279054667019.125, "190279054667019.12"),
    ];

    for (value, text) in written {
        let signed = if "null" == text || "0" == text {
            text.to_string()
        } else {
            format!("-{}", text)
        };
        for (given, want) in [(value, text.to_string()), (-value, signed)] {
            let got = Value::Num(given).json();
            assert!(want == got, "{} is written as {}", want, got);

            let detail = formaterror("x", "t", &details(&[("match", Value::Num(given))]));
            assert!(format!("plugin/x: t [match={}]", want) == detail, "{}", detail);

            let message = unmerged(Value::Num(given));
            let head = format!(
                "plugin/plugin_shape_invalid: invalid $MERGE directive at m: {} [",
                want
            );
            assert!(message.starts_with(&head), "{}", message);

            let mut deep = Value::map();
            deep.set("deep", Value::Num(given));
            let message = unmerged(deep);
            let head = format!("plugin/plugin_shape_invalid: invalid $MERGE deep at m: {} [", want);
            assert!("no error" == message || message.starts_with(&head), "{}", message);
        }
    }

    let mut held = Value::map();
    held.set("b", Value::Num(-0.0));
    held.set(
        "a",
        Value::List(vec![Value::Num(f64::INFINITY), Value::Num(9007199254740992.0)]),
    );
    let inside = Value::List(vec![
        Value::Num(1e300),
        Value::Num(-1e300),
        Value::Num(2.0),
        Value::Num(0.5),
        Value::Num(-0.0),
        Value::Num(f64::NAN),
        held,
    ]);
    let want = "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]";
    assert!(want == inside.json(), "{}", inside.json());
    let message = unmerged(inside);
    assert!(
        format!("plugin/plugin_shape_invalid: invalid $MERGE directive at m: {} [key=\"m\"]", want)
            == message,
        "{}",
        message
    );
}
