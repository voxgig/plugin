
mod support;

use support::driver::drive;
use support::{check, corpus, label, section};

use voxgig_plugin::config::{normalize_config, resolve_options};
use voxgig_plugin::env::apply_env;
use voxgig_plugin::graph::resolve_graph;
use voxgig_plugin::order::{resolve_order, Binding};
use voxgig_plugin::point::{point_provider, BindFn, Bound};
use voxgig_plugin::refs::{canon_ref, check_name, check_tag, format_ref, parse_ref};
use voxgig_plugin::resolve::{resolve_candidates, resolve_from};
use voxgig_plugin::types::PluginError;
use voxgig_plugin::value::Value;
use voxgig_plugin::version::{parse_range, satisfies};
use voxgig_plugin::capability::resolve_capability;

type Subject = fn(&Value) -> Result<Value, PluginError>;

const PURE_SECTIONS: [&str; 7] = [
    "ref", "env", "version", "capability", "graph", "resolve", "config",
];

const DRIVER_SECTIONS: [&str; 12] = [
    "lifecycle", "order", "point", "export", "depend", "declare", "state", "resource", "nest",
    "trace", "apply", "error",
];

struct Run {
    failures: Vec<String>,
    sections: usize,
    entries: usize,
}

impl Run {
    /// Dispatch every group, and fail on a group the runner does not know
    /// - a group silently not run is worse than a failure.
    fn section(&mut self, spec: &Value, name: &str, subjects: &[(&str, Subject)]) {
        self.sections += 1;
        for (group, set) in section(spec, name) {
            let subject = subjects.iter().find(|(g, _)| *g == group).map(|(_, f)| *f);
            let subject = match subject {
                Some(f) => f,
                None => {
                    self.failures
                        .push(format!("{}: corpus group with no subject: {}", name, group));
                    continue;
                }
            };
            for (i, entry) in set.iter().enumerate() {
                self.entries += 1;
                if let Some(why) = check(entry, subject) {
                    self.failures
                        .push(format!("{}/{}: {}", name, label(&group, i, entry), why));
                }
            }
        }
    }
}

// -- the pure subjects ------------------------------------------------

fn s_parse(e: &Value) -> Result<Value, PluginError> {
    parse_ref(&e.get("in"))
}
fn s_format(e: &Value) -> Result<Value, PluginError> {
    let args = e.get("args");
    format_ref(&args.at(0), &args.at(1)).map(|s| Value::Str(s))
}
fn s_canon(e: &Value) -> Result<Value, PluginError> {
    canon_ref(&e.get("in")).map(Value::Str)
}
fn s_name(e: &Value) -> Result<Value, PluginError> {
    Ok(Value::Bool(check_name(&e.get("in"))))
}
fn s_tag(e: &Value) -> Result<Value, PluginError> {
    Ok(Value::Bool(check_tag(&e.get("in"))))
}
fn s_env(e: &Value) -> Result<Value, PluginError> {
    apply_env(&e.get("in"))
}
fn s_range(e: &Value) -> Result<Value, PluginError> {
    parse_range(&e.get("in"))
}
fn s_satisfies(e: &Value) -> Result<Value, PluginError> {
    let input = e.get("in");
    satisfies(&input.get("version"), &input.get("range")).map(Value::Bool)
}
fn s_capability(e: &Value) -> Result<Value, PluginError> {
    let input = e.get("in");
    let cands = input.get("candidates");
    let cands = cands.as_list().cloned().unwrap_or_default();
    Ok(Value::List(resolve_capability(&input.get("req"), &cands)))
}
fn s_graph(e: &Value) -> Result<Value, PluginError> {
    Ok(resolve_graph(&e.get("in")))
}
fn s_candidates(e: &Value) -> Result<Value, PluginError> {
    let input = e.get("in");
    let name = input.get("name");
    Ok(Value::List(
        resolve_candidates(name.as_str().unwrap_or(""), &input.get("sources"))
            .iter()
            .map(|c| Value::str(c))
            .collect(),
    ))
}
fn s_from(e: &Value) -> Result<Value, PluginError> {
    Ok(Value::List(resolve_from(&e.get("in"))))
}
fn s_norm(e: &Value) -> Result<Value, PluginError> {
    normalize_config(&e.get("in"))
}
fn s_opts(e: &Value) -> Result<Value, PluginError> {
    resolve_options(&e.get("in"))
}
fn s_drive(e: &Value) -> Result<Value, PluginError> {
    drive(&e.get("in"))
}

#[test]
fn corpus_conformance() {
    let spec = corpus();
    let mut run = Run {
        failures: Vec::new(),
        sections: 0,
        entries: 0,
    };

    run.section(
        &spec,
        "ref",
        &[
            ("parse", s_parse),
            ("parsebad", s_parse),
            ("format", s_format),
            ("formatbad", s_format),
            ("canon", s_canon),
            ("name", s_name),
            ("tag", s_tag),
            ("bound", s_name),
            ("boundtag", s_tag),
        ],
    );

    run.section(
        &spec,
        "env",
        &[
            ("option", s_env),
            ("value", s_env),
            ("toggle", s_env),
            ("profile", s_env),
            ("ambiguous", s_env),
            ("reserved", s_env),
        ],
    );

    run.section(
        &spec,
        "version",
        &[
            ("range", s_range),
            ("rangebad", s_range),
            ("satisfies", s_satisfies),
        ],
    );

    run.section(
        &spec,
        "capability",
        &[
            ("match", s_capability),
            ("nested", s_capability),
            ("rank", s_capability),
        ],
    );

    run.section(&spec, "graph", &[("resolve", s_graph), ("blocked", s_graph)]);

    run.section(
        &spec,
        "resolve",
        &[("candidates", s_candidates), ("from", s_from)],
    );

    run.sections += 1;
    for (group, set) in section(&spec, "config") {
        let subject: Subject = if group.starts_with("norm") {
            s_norm
        } else if group.starts_with("opt") {
            s_opts
        } else {
            run.failures
                .push(format!("config: corpus group with no subject: {}", group));
            continue;
        };
        for (i, entry) in set.iter().enumerate() {
            run.entries += 1;
            if let Some(why) = check(entry, subject) {
                run.failures
                    .push(format!("config/{}: {}", label(&group, i, entry), why));
            }
        }
    }

    // -- driver sections ----------------------------------------------

    for name in DRIVER_SECTIONS.iter() {
        run.sections += 1;
        for (group, set) in section(&spec, name) {
            for (i, entry) in set.iter().enumerate() {
                run.entries += 1;
                if entry.get("in").as_list().is_none() {
                    run.failures.push(format!(
                        "{}/{}: driver entry without a command list in `in`",
                        name,
                        label(&group, i, entry)
                    ));
                    continue;
                }
                if let Some(why) = check(entry, s_drive) {
                    run.failures
                        .push(format!("{}/{}: {}", name, label(&group, i, entry), why));
                }
            }
        }
    }


    let primary = spec.get("primary");

    // The corpus metadata block is what turns on strict entry validation
    // in every runner, so a corpus that lost it must not silently
    // downgrade this port's checking.
    if spec.get("PLUGIN").get("version").as_num() != Some(1.0) {
        run.failures.push("corpus PLUGIN.version must be 1".to_string());
    }

    let mut ran: Vec<&str> = PURE_SECTIONS.to_vec();
    ran.extend(DRIVER_SECTIONS.iter());
    let missing: Vec<String> = primary
        .keys()
        .into_iter()
        .filter(|n| !ran.contains(&n.as_str()))
        .collect();
    if !missing.is_empty() {
        run.failures
            .push(format!("corpus sections no test runs: {}", missing.join(", ")));
    }
    let extra: Vec<&str> = ran
        .iter()
        .filter(|n| !primary.has(n))
        .cloned()
        .collect();
    if !extra.is_empty() {
        run.failures.push(format!(
            "tests name sections the corpus does not have: {}",
            extra.join(", ")
        ));
    }

    // A floor, not a fixture: the corpus grows, and a run that suddenly
    // covers a fraction of it is the failure worth catching.
    if run.entries < 400 {
        run.failures
            .push(format!("only {} corpus entries reachable", run.entries));
    }

    if run.failures.is_empty() {
        println!(
            "rust: {} corpus entries across {} sections, all pass",
            run.entries, run.sections
        );
        return;
    }

    panic!(
        "\n{}\n\nrust: {} failure(s) of {} entries",
        run.failures.join("\n"),
        run.failures.len(),
        run.entries
    );
}

fn vmap(pairs: &[(&str, Value)]) -> Value {
    Value::Map(pairs.iter().map(|(k, v)| (k.to_string(), v.clone())).collect())
}

fn nan_order(given: &[(String, f64, Option<f64>)]) -> String {
    let bindings: Vec<Binding> = given
        .iter()
        .map(|(eref, pos, band)| Binding {
            eref: eref.clone(),
            pos: *pos,
            order: match band {
                Some(n) => vmap(&[("band", Value::Num(*n))]),
                None => Value::Null,
            },
        })
        .collect();
    resolve_order(&bindings, &Value::Null).unwrap().join(" ")
}

fn nan_pick(given: &[(String, f64)]) -> String {
    let func: BindFn = std::rc::Rc::new(|_, _| Ok(Value::Null));
    let bindings: Vec<Bound> = given
        .iter()
        .map(|(eref, band)| Bound {
            eref: eref.clone(),
            point: "v".to_string(),
            func: func.clone(),
            band: *band,
        })
        .collect();
    let out = point_provider(&bindings, &vmap(&[("kind", Value::str("provider"))])).unwrap();
    format!("{} over {}", out.winner.unwrap().eref, out.shadowed.join(" "))
}

fn nan_host(bands: &[(&str, f64)], last: &str) -> String {
    let provider = vmap(&[("kind", Value::str("provider"))]);
    let mut cmds = vec![vmap(&[
        ("do", Value::str("host")),
        ("points", vmap(&[("v", provider)])),
    ])];
    for (name, band) in bands {
        cmds.push(vmap(&[
            ("do", Value::str("ready")),
            ("ref", Value::str(&format!("provider${}", name))),
            ("definition", Value::str("provider")),
            (
                "options",
                vmap(&[("point", Value::str("v")), ("value", Value::str(&name.to_uppercase()))]),
            ),
            ("order", vmap(&[("band", Value::Num(*band))])),
        ]));
    }
    cmds.push(vmap(&[("do", Value::str(last)), ("point", Value::str("v"))]));
    match drive(&Value::List(cmds)).unwrap().get("result") {
        Value::List(refs) => {
            let refs: Vec<&str> =
                refs.iter().map(|r| if let Value::Str(s) = r { s.as_str() } else { "?" }).collect();
            refs.join(" ")
        }
        Value::Str(value) => value,
        _ => "?".to_string(),
    }
}

// The band of one feature in a list long enough for the library sort to
// check its comparator. `None` is a band of NaN.
fn long_band(i: usize) -> Option<usize> {
    if 0 == i % 3 {
        None
    } else {
        Some((i * 11) % 40)
    }
}

fn nan_long(pick: bool) -> String {
    let band = |i: usize| long_band(i).map_or(f64::NAN, |n| n as f64);
    if pick {
        let given: Vec<(String, f64)> = (0..40).map(|i| (format!("f{:02}", i), band(i))).collect();
        return nan_pick(&given);
    }
    let given: Vec<(String, f64, Option<f64>)> =
        (0..40).map(|i| (format!("f{:02}", i), i as f64, Some(band(i)))).collect();
    nan_order(&given)
}

// The rule's answer for that list, from a sort of whole numbers.
fn long_want(pick: bool) -> String {
    let mut all: Vec<(String, usize, usize)> =
        (0..40).map(|i| (format!("f{:02}", i), i, long_band(i).unwrap_or(0))).collect();
    if pick {
        all.sort_by(|a, b| b.2.cmp(&a.2).then_with(|| a.0.cmp(&b.0)));
    } else {
        all.sort_by(|a, b| a.2.cmp(&b.2).then_with(|| a.1.cmp(&b.1)));
    }
    let refs: Vec<&str> = all.iter().map(|one| one.0.as_str()).collect();
    if pick {
        format!("{} over {}", refs[0], refs[1..].join(" "))
    } else {
        refs.join(" ")
    }
}

// JSON cannot state NaN, so the corpus holds no band of it.
#[test]
fn a_band_of_nan_is_no_band() {
    let nan = f64::NAN;
    let o = |given: &[(&str, f64, Option<f64>)]| {
        nan_order(&given.iter().map(|(r, p, b)| (r.to_string(), *p, *b)).collect::<Vec<_>>())
    };
    let p = |given: &[(&str, f64)]| {
        nan_pick(&given.iter().map(|(r, b)| (r.to_string(), *b)).collect::<Vec<_>>())
    };
    let first = [("a", nan), ("b", 1.0), ("c", 0.0)];
    let second = [("a", 1.0), ("b", nan), ("c", 0.0)];
    let third = [("a", nan), ("b", -1.0)];

    type Case<'a> = (&'a str, String, Box<dyn Fn() -> String + 'a>);
    let s = |text: &str| text.to_string();
    let cases: Vec<Case> = vec![
        ("order: 1 then NaN", s("a b"), Box::new(|| o(&[("b", 1.0, Some(1.0)), ("a", 0.0, Some(nan))]))),
        ("order: NaN twice", s("a b"), Box::new(|| o(&[("b", 1.0, Some(nan)), ("a", 0.0, Some(nan))]))),
        (
            "order: 1, NaN, 0",
            s("b c a"),
            Box::new(|| o(&[("a", 0.0, Some(1.0)), ("b", 1.0, Some(nan)), ("c", 2.0, Some(0.0))])),
        ),
        (
            "order: NaN twice and none",
            s("a b c"),
            Box::new(|| o(&[("b", 1.0, Some(nan)), ("c", 2.0, Some(nan)), ("a", 0.0, None)])),
        ),
        ("order: NaN then -1", s("b a"), Box::new(|| o(&[("a", 0.0, Some(nan)), ("b", 1.0, Some(-1.0))]))),
        ("pick: NaN twice", s("a over b"), Box::new(|| p(&[("b", nan), ("a", nan)]))),
        ("pick: 1, NaN, 2", s("b over c a"), Box::new(|| p(&[("c", 1.0), ("a", nan), ("b", 2.0)]))),
        ("pick: -1 then NaN", s("a over b"), Box::new(|| p(&[("b", -1.0), ("a", nan)]))),
        ("host NaN, 1, 0: order", s("provider$a provider$c provider$b"), Box::new(|| nan_host(&first, "order"))),
        ("host NaN, 1, 0: provider", s("B"), Box::new(|| nan_host(&first, "provider"))),
        ("host NaN, 1, 0: shadowed", s("provider$a provider$c"), Box::new(|| nan_host(&first, "shadowed"))),
        ("host 1, NaN, 0: order", s("provider$b provider$c provider$a"), Box::new(|| nan_host(&second, "order"))),
        ("host 1, NaN, 0: provider", s("A"), Box::new(|| nan_host(&second, "provider"))),
        ("host 1, NaN, 0: shadowed", s("provider$b provider$c"), Box::new(|| nan_host(&second, "shadowed"))),
        ("host NaN, -1: order", s("provider$b provider$a"), Box::new(|| nan_host(&third, "order"))),
        ("host NaN, -1: provider", s("A"), Box::new(|| nan_host(&third, "provider"))),
        ("host NaN, -1: shadowed", s("provider$b"), Box::new(|| nan_host(&third, "shadowed"))),
        ("order: 40, every third NaN", long_want(false), Box::new(|| nan_long(false))),
        ("pick: 40, every third NaN", long_want(true), Box::new(|| nan_long(true))),
    ];

    let mut failures = Vec::new();
    for (name, want, run) in &cases {
        let got = std::panic::catch_unwind(std::panic::AssertUnwindSafe(run))
            .unwrap_or_else(|_| "panicked".to_string());
        if *want != got {
            failures.push(format!("nan band: {}: got {}, want {}", name, got, want));
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

fn rank(given: &[(&str, usize, Option<f64>)]) -> String {
    let candidates: Vec<Value> = given
        .iter()
        .map(|(eref, pos, priority)| {
            let mut provides = vec![("name", Value::str("s"))];
            if let Some(n) = priority {
                provides.push(("priority", Value::Num(*n)));
            }
            vmap(&[
                ("ref", Value::str(eref)),
                ("pos", Value::Num(*pos as f64)),
                ("provides", vmap(&provides)),
            ])
        })
        .collect();
    let refs: Vec<String> = resolve_capability(&vmap(&[("name", Value::str("s"))]), &candidates)
        .iter()
        .map(|c| if let Value::Str(s) = c.get("ref") { s } else { "?".to_string() })
        .collect();
    refs.join(" ")
}

// Every step-th priority is NaN, in a list long enough for any sort. The
// want is worked out here, NaN as 0 and then by place, and the mark is the
// same sum in every port.
fn long_rank(count: usize, step: usize) -> String {
    let key = |i: usize| if 0 == i % step { 0 } else { ((i * 13) % 40) as i64 - 20 };
    let mut want: Vec<usize> = (0..count).collect();
    want.sort_by_key(|&i| (key(i), i));
    let mark: usize = want.iter().enumerate().map(|(place, pos)| (place + 1) * pos).sum();
    let names: Vec<String> = (0..count).map(|i| format!("r{}", i)).collect();
    let given: Vec<(&str, usize, Option<f64>)> = (0..count)
        .map(|i| (names[i].as_str(), i, Some(if 0 == i % step { f64::NAN } else { key(i) as f64 })))
        .collect();
    let refs: Vec<&str> = want.iter().map(|&i| names[i].as_str()).collect();
    format!("{} {}", rank(&given) == refs.join(" "), mark)
}

// A priority JSON cannot state, so the corpus holds none of these.
#[test]
fn a_priority_json_cannot_state() {
    let nan = f64::NAN;
    let inf = f64::INFINITY;
    let n = Some;

    type Case<'a> = (&'a str, &'a str, Box<dyn Fn() -> String + 'a>);
    let cases: Vec<Case> = vec![
        ("NaN then -1", "b a", Box::new(|| rank(&[("a", 0, n(nan)), ("b", 1, n(-1.0))]))),
        ("NaN then 1", "a b", Box::new(|| rank(&[("a", 0, n(nan)), ("b", 1, n(1.0))]))),
        ("1 then NaN", "b a", Box::new(|| rank(&[("a", 0, n(1.0)), ("b", 1, n(nan))]))),
        ("-1 then NaN", "a b", Box::new(|| rank(&[("a", 0, n(-1.0)), ("b", 1, n(nan))]))),
        ("NaN twice", "a b", Box::new(|| rank(&[("b", 1, n(nan)), ("a", 0, n(nan))]))),
        ("NaN and none", "a b", Box::new(|| rank(&[("b", 1, n(nan)), ("a", 0, None)]))),
        ("none and NaN", "a b", Box::new(|| rank(&[("b", 1, None), ("a", 0, n(nan))]))),
        (
            "1, NaN, -1",
            "c b a",
            Box::new(|| rank(&[("a", 0, n(1.0)), ("b", 1, n(nan)), ("c", 2, n(-1.0))])),
        ),
        ("infinite then 1e308", "b a", Box::new(|| rank(&[("a", 0, n(inf)), ("b", 1, n(1e308))]))),
        ("1e308 then infinite", "a b", Box::new(|| rank(&[("a", 0, n(1e308)), ("b", 1, n(inf))]))),
        ("-1e308 then -infinite", "b a", Box::new(|| rank(&[("a", 0, n(-1e308)), ("b", 1, n(-inf))]))),
        ("-infinite then -1e308", "a b", Box::new(|| rank(&[("a", 0, n(-inf)), ("b", 1, n(-1e308))]))),
        ("infinite twice", "a b", Box::new(|| rank(&[("b", 1, n(inf)), ("a", 0, n(inf))]))),
        ("-infinite twice", "a b", Box::new(|| rank(&[("b", 1, n(-inf)), ("a", 0, n(-inf))]))),
        ("infinite then -infinite", "b a", Box::new(|| rank(&[("a", 0, n(inf)), ("b", 1, n(-inf))]))),
        ("-infinite then infinite", "a b", Box::new(|| rank(&[("a", 0, n(-inf)), ("b", 1, n(inf))]))),
        ("0 then -0", "a b", Box::new(|| rank(&[("b", 1, n(-0.0)), ("a", 0, n(0.0))]))),
        ("-0 then 0", "a b", Box::new(|| rank(&[("b", 1, n(0.0)), ("a", 0, n(-0.0))]))),
        (
            "-0 among fractions",
            "d b c a",
            Box::new(|| rank(&[("a", 0, n(0.5)), ("b", 1, n(-0.0)), ("c", 2, n(0.0)), ("d", 3, n(-0.5))])),
        ),
        ("96, every third NaN", "true 250013", Box::new(|| long_rank(96, 3))),
        ("40, every third NaN", "true 14902", Box::new(|| long_rank(40, 3))),
        ("128, every second NaN", "true 563670", Box::new(|| long_rank(128, 2))),
        ("200, every fifth NaN", "true 2007400", Box::new(|| long_rank(200, 5))),
    ];

    let mut failures = Vec::new();
    for (name, want, run) in &cases {
        let got = std::panic::catch_unwind(std::panic::AssertUnwindSafe(run))
            .unwrap_or_else(|_| "panicked".to_string());
        if *want != got {
            failures.push(format!("priority: {}: got {}, want {}", name, got, want));
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}
