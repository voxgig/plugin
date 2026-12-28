//! The reader's own cases. The corpus is JSON, so none of its entries is
//! text that `JSON.parse` refuses, and `apply_env` hands the reader any
//! text an environment variable holds. The expected side is a literal,
//! matched here: the reader is not its own judge.

use std::collections::BTreeMap;

use voxgig_plugin::env::apply_env;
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
