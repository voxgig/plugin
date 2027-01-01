/// The whole suite: pure sections by direct call, driver sections by command
/// list, and a coverage guard above both.
///
/// A plain runner rather than `package:test`, for the same reason the port
/// has no pubspec dependencies: a conformance suite whose only job is to run
/// one corpus and report which entries disagree does not need a framework,
/// and adding one would make `make test` depend on a `dart pub get` nobody
/// else in this repo has.
library;

import 'dart:io';

import '../lib/plugin.dart' as p;
import 'corpus.dart' as corpus;
import 'driver.dart' as driver;

final failures = <String>[];
var ranSections = 0;
var ranEntries = 0;

const pureSections = [
  'ref', 'env', 'version', 'capability', 'graph', 'resolve', 'config'
];
const driverSections = [
  'lifecycle', 'order', 'point', 'export', 'depend',
  'declare', 'state', 'resource', 'nest', 'trace', 'apply', 'error'
];

dynamic _in(dynamic e) => p.get(e, 'in');
dynamic _arg(dynamic e, int i) {
  final args = (p.get(e, 'args') ?? []) as List;
  return i < args.length ? args[i] : null;
}

/// Dispatch every group, and fail on a group the runner does not know - a
/// group silently not run is worse than a failure.
void runSection(dynamic spec, String name,
    dynamic Function(dynamic)? Function(String) subjectFor) {
  final groups = corpus.section(spec, name);
  ranSections++;
  for (final group in groups.keys.toList()..sort()) {
    final fn = subjectFor(group);
    if (fn == null) {
      failures.add('$name: corpus group with no subject: $group');
      continue;
    }
    final set = groups[group]!;
    for (var i = 0; i < set.length; i++) {
      ranEntries++;
      final why = corpus.check(set[i], fn);
      if (why != null) {
        failures.add('$name/${corpus.label(group, i, set[i])}: $why');
      }
    }
  }
}

/// The common case: a group name selects the subject directly.
void runMapped(dynamic spec, String name,
        Map<String, dynamic Function(dynamic)> subjects) =>
    runSection(spec, name, (group) => subjects[group]);

// No document states negative zero, and a caller can. It ties with zero,
// so position and ref decide.
void minusZero() {
  final order = p.resolveOrder([
    p.OrderNode('b', 0, {'band': 0.0}),
    p.OrderNode('a', 1, {'band': -0.0}),
  ]);
  if ('b,a' != order.join(',')) {
    failures.add('native: a band of negative zero orders as $order');
  }
  dynamic keep(dynamic next, dynamic arg) => arg;
  final tied = p.pointProvider([
    p.Binding('b', 'p', keep, 0.0),
    p.Binding('a', 'p', keep, -0.0),
  ], null);
  if ('a' != tied.winner?.ref) {
    failures.add('native: a band of negative zero picks ${tied.winner?.ref}');
  }
}

// JSON cannot state NaN, so the corpus holds no band of it.
void nanBand() {
  const nan = double.nan;
  dynamic keep(dynamic next, dynamic arg) => arg;

  String order(List<List<dynamic>> given) => p.resolveOrder([
        for (final one in given)
          p.OrderNode(one[0], one[1], 2 < one.length ? {'band': one[2]} : null)
      ]).join(' ');

  String pick(List<List<dynamic>> given) {
    final out = p.pointProvider(
        [for (final one in given) p.Binding(one[0], 'v', keep, one[1])],
        {'kind': 'provider'});
    return '${out.winner?.ref} over ${out.shadowed.join(' ')}';
  }

  String hosted(Map<String, num> bands, String last) {
    final result = driver.drive([
      {'do': 'host', 'points': {'v': {'kind': 'provider'}}},
      for (final name in bands.keys)
        {
          'do': 'ready', 'ref': 'provider\$$name', 'definition': 'provider',
          'options': {'point': 'v', 'value': name.toUpperCase()},
          'order': {'band': bands[name]},
        },
      {'do': last, 'point': 'v'},
    ])['result'];
    return result is List ? result.join(' ') : '$result';
  }

  final first = <String, num>{'a': nan, 'b': 1, 'c': 0};
  final second = <String, num>{'a': 1, 'b': nan, 'c': 0};
  final third = <String, num>{'a': nan, 'b': -1};

  final cases = <List<dynamic>>[
    ['order: 1 then NaN', 'a b', () => order([['b', 1, 1], ['a', 0, nan]])],
    ['order: NaN twice', 'a b', () => order([['b', 1, nan], ['a', 0, nan]])],
    ['order: 1, NaN, 0', 'b c a', () => order([['a', 0, 1], ['b', 1, nan], ['c', 2, 0]])],
    ['order: NaN twice and none', 'a b c', () => order([['b', 1, nan], ['c', 2, nan], ['a', 0]])],
    ['order: NaN then -1', 'b a', () => order([['a', 0, nan], ['b', 1, -1]])],
    ['pick: NaN twice', 'a over b', () => pick([['b', nan], ['a', nan]])],
    ['pick: 1, NaN, 2', 'b over c a', () => pick([['c', 1.0], ['a', nan], ['b', 2.0]])],
    ['pick: -1 then NaN', 'a over b', () => pick([['b', -1.0], ['a', nan]])],
    ['host NaN, 1, 0: order', 'provider\$a provider\$c provider\$b', () => hosted(first, 'order')],
    ['host NaN, 1, 0: provider', 'B', () => hosted(first, 'provider')],
    ['host NaN, 1, 0: shadowed', 'provider\$a provider\$c', () => hosted(first, 'shadowed')],
    ['host 1, NaN, 0: order', 'provider\$b provider\$c provider\$a', () => hosted(second, 'order')],
    ['host 1, NaN, 0: provider', 'A', () => hosted(second, 'provider')],
    ['host 1, NaN, 0: shadowed', 'provider\$b provider\$c', () => hosted(second, 'shadowed')],
    ['host NaN, -1: order', 'provider\$b provider\$a', () => hosted(third, 'order')],
    ['host NaN, -1: provider', 'A', () => hosted(third, 'provider')],
    ['host NaN, -1: shadowed', 'provider\$b', () => hosted(third, 'shadowed')],
  ];
  for (final c in cases) {
    String got;
    try {
      got = (c[2] as String Function())();
    } catch (e) {
      got = 'raised $e';
    }
    if (c[1] != got) failures.add('nan band: ${c[0]}: got $got, want ${c[1]}');
  }
}

// A priority JSON cannot state, so the corpus holds none of these.
void priorities() {
  const nan = double.nan;
  const inf = double.infinity;

  String rank(List<List<dynamic>> given) => [
        for (final c in p.resolveCapability({'name': 's'}, [
          for (final one in given)
            {
              'ref': one[0],
              'pos': one[1],
              'provides': {'name': 's', if (2 < one.length) 'priority': one[2]},
            }
        ]))
          c['ref']
      ].join(' ');

  // Every step-th priority is NaN, in a list long enough for any sort. The
  // want is worked out here, NaN as 0 and then by place, and the mark is
  // the same sum in every port.
  String long(int count, int step) {
    int key(int i) => 0 == i % step ? 0 : (i * 13) % 40 - 20;
    final want = [for (var i = 0; i < count; i++) i]
      ..sort((a, b) => key(a) != key(b) ? key(a) - key(b) : a - b);
    var mark = 0;
    for (var place = 0; place < count; place++) {
      mark += (place + 1) * want[place];
    }
    final got = rank([
      for (var i = 0; i < count; i++) ['r$i', i, 0 == i % step ? nan : key(i)]
    ]);
    return '${got == [for (final pos in want) 'r$pos'].join(' ')} $mark';
  }

  final cases = <List<dynamic>>[
    ['NaN then -1', 'b a', () => rank([['a', 0, nan], ['b', 1, -1]])],
    ['NaN then 1', 'a b', () => rank([['a', 0, nan], ['b', 1, 1]])],
    ['1 then NaN', 'b a', () => rank([['a', 0, 1], ['b', 1, nan]])],
    ['-1 then NaN', 'a b', () => rank([['a', 0, -1], ['b', 1, nan]])],
    ['NaN twice', 'a b', () => rank([['b', 1, nan], ['a', 0, nan]])],
    ['NaN and none', 'a b', () => rank([['b', 1, nan], ['a', 0]])],
    ['none and NaN', 'a b', () => rank([['b', 1], ['a', 0, nan]])],
    ['1, NaN, -1', 'c b a', () => rank([['a', 0, 1], ['b', 1, nan], ['c', 2, -1]])],
    ['infinite then 1e308', 'b a', () => rank([['a', 0, inf], ['b', 1, 1e308]])],
    ['1e308 then infinite', 'a b', () => rank([['a', 0, 1e308], ['b', 1, inf]])],
    ['-1e308 then -infinite', 'b a', () => rank([['a', 0, -1e308], ['b', 1, -inf]])],
    ['-infinite then -1e308', 'a b', () => rank([['a', 0, -inf], ['b', 1, -1e308]])],
    ['infinite twice', 'a b', () => rank([['b', 1, inf], ['a', 0, inf]])],
    ['-infinite twice', 'a b', () => rank([['b', 1, -inf], ['a', 0, -inf]])],
    ['infinite then -infinite', 'b a', () => rank([['a', 0, inf], ['b', 1, -inf]])],
    ['-infinite then infinite', 'a b', () => rank([['a', 0, -inf], ['b', 1, inf]])],
    ['0 then -0', 'a b', () => rank([['b', 1, -0.0], ['a', 0, 0]])],
    ['-0 then 0', 'a b', () => rank([['b', 1, 0], ['a', 0, -0.0]])],
    ['0.0 then -0', 'a b', () => rank([['b', 1, -0.0], ['a', 0, 0.0]])],
    ['-0 among fractions', 'd b c a',
      () => rank([['a', 0, 0.5], ['b', 1, -0.0], ['c', 2, 0], ['d', 3, -0.5]])],
    // Dart's own whole numbers, and one that is no `num`.
    ['two that share a double', 'a b',
      () => rank([['b', 1, 9007199254740992], ['a', 0, 9007199254740993]])],
    ['two that share a double, the other way', 'a b',
      () => rank([['b', 1, 9007199254740993], ['a', 0, 9007199254740992]])],
    ['the largest whole number, then 2^63', 'a b',
      () => rank([['b', 1, 9223372036854775808.0], ['a', 0, 9223372036854775807]])],
    ['a BigInt', 'd b c a',
      () => rank([['a', 0, 0.5], ['b', 1, BigInt.from(5)], ['c', 2, 0], ['d', 3, -0.5]])],
    ['96, every third NaN', 'true 250013', () => long(96, 3)],
    ['40, every third NaN', 'true 14902', () => long(40, 3)],
    ['128, every second NaN', 'true 563670', () => long(128, 2)],
    ['200, every fifth NaN', 'true 2007400', () => long(200, 5)],
  ];
  for (final c in cases) {
    String got;
    try {
      got = (c[2] as String Function())();
    } catch (e) {
      got = 'raised $e';
    }
    if (c[1] != got) failures.add('priority: ${c[0]}: got $got, want ${c[1]}');
  }
}

// A number is written as `JSON.stringify` writes it. The corpus cannot
// state NaN, an infinity or negative zero, and no JSON reader gives a whole
// number of Dart's own past 2^53.
void numbersWritten() {
  String refused(num n) {
    try {
      p.resolveOptions({
        'ref': 'r',
        'shape': {
          'm': {r'$MERGE': n}
        }
      });
      return 'no error';
    } on p.PluginError catch (e) {
      return e.message;
    } catch (e) {
      return 'another error: $e';
    }
  }

  final cases = <List<dynamic>>[
    [double.nan, 'null'], [double.infinity, 'null'], [-double.infinity, 'null'],
    [0.0, '0'], [-0.0, '0'], [0, '0'],
    [9007199254740992.0, '9007199254740992'], [9007199254740994.0, '9007199254740994'],
    [9223372036854775808.0, '9223372036854776000'], [18446744073709551616.0, '18446744073709552000'],
    [1e21, '1e+21'], [1e-7, '1e-7'], [5e-324, '5e-324'],
    [1.7976931348623157e308, '1.7976931348623157e+308'],
    [1e20, '100000000000000000000'], [1e300, '1e+300'], [1e-6, '0.000001'],
    [0.30000000000000004, '0.30000000000000004'], [1.5, '1.5'], [100.0, '100'], [100, '100'],
    [123456789012345680000.0, '123456789012345680000'], [1e16, '10000000000000000'],
    [999999999999999900000.0, '999999999999999900000'], [1e22, '1e+22'], [1e23, '1e+23'],
    [1.5e-10, '1.5e-10'], [4.35, '4.35'], [0.000001234, '0.000001234'], [1.2345e-7, '1.2345e-7'],
    [1.5e-323, '1.5e-323'], [2.2250738585072014e-308, '2.2250738585072014e-308'],
    [0.1, '0.1'], [1 / 3, '0.3333333333333333'], [5e-7, '5e-7'], [12345.678, '12345.678'],
    // Dart's own whole numbers.
    [9007199254740993, '9007199254740992'], [9007199254740995, '9007199254740996'],
    [9223372036854775807, '9223372036854776000'], [1000000000000000000, '1000000000000000000'],
    [1152921504606846977, '1152921504606847000'],
  ];
  for (final c in cases) {
    final num n = c[0];
    final String text = c[1];
    final signed = 'null' == text || '0' == text ? text : '-$text';
    for (final one in [
      [n, text],
      [-n, signed]
    ]) {
      final want = one[1] as String;
      String got;
      try {
        got = p.encode(one[0]);
      } catch (e) {
        got = 'raised $e';
      }
      if (want != got) failures.add('number: $want is written as $got');
      final message = refused(one[0] as num);
      if (!message.startsWith('plugin/plugin_shape_invalid: invalid \$MERGE directive at m: $want [')) {
        failures.add('number: $want in a message: $message');
      }
    }
  }

  // A number where text is wanted is joined in as the canonical's `+` joins
  // it, which names NaN and an infinity.
  final joined = <List<dynamic>>[
    [1e21, '1e+21'], [1e-7, '1e-7'], [100.0, '100'], [100, '100'],
    [0.30000000000000004, '0.30000000000000004'],
    [123456789012345680000.0, '123456789012345680000'], [1e300, '1e+300'],
    [5e-324, '5e-324'], [-2.5e-7, '-2.5e-7'], [-0.0, '0'],
    [9007199254740993, '9007199254740992'],
    [double.nan, 'NaN'], [double.infinity, 'Infinity'], [-double.infinity, '-Infinity'],
  ];
  for (final c in joined) {
    final num value = c[0];
    final String text = c[1];
    final sites = <String, dynamic Function()>{
      'plugin/plugin_bad_range: invalid range: ': () => p.parseRange(value),
      'plugin/plugin_bad_range: invalid version: ': () => p.parseVersion(value),
      'plugin/plugin_bad_name: invalid plugin name: ': () => p.formatRef(value, ''),
      'plugin/plugin_bad_tag: invalid plugin tag: ': () => p.formatRef('a', value),
      'plugin/plugin_definition_name: invalid definition name: ': () =>
          p.makeCatalog().add({'name': value}),
    };
    sites.forEach((head, run) {
      String got;
      try {
        run();
        got = 'no error';
      } on p.PluginError catch (e) {
        got = e.message;
      } catch (e) {
        got = 'another error: $e';
      }
      if (head + text != got.split(' [')[0]) failures.add('number: $head$text is $got');
    });
  }
}

void main() {
  final spec = corpus.corpus();

  runMapped(spec, 'ref', {
    'parse': (e) => p.parseRef(_in(e)),
    'parsebad': (e) => p.parseRef(_in(e)),
    'format': (e) => p.formatRef(_arg(e, 0), _arg(e, 1)),
    'formatbad': (e) => p.formatRef(_arg(e, 0), _arg(e, 1)),
    'canon': (e) => p.canonRef(_in(e)),
    'name': (e) => p.checkName(_in(e)),
    'tag': (e) => p.checkTag(_in(e)),
    'bound': (e) => p.checkName(_in(e)),
    'boundtag': (e) => p.checkTag(_in(e)),
  });

  dynamic env(dynamic e) => p.applyEnv(_in(e));
  runMapped(spec, 'env', {
    'option': env, 'value': env, 'toggle': env,
    'profile': env, 'ambiguous': env, 'reserved': env,
  });

  dynamic rng(dynamic e) => p.parseRange(_in(e));
  runMapped(spec, 'version', {
    'range': rng,
    'rangebad': rng,
    'satisfies': (e) =>
        p.satisfies(p.get(_in(e), 'version'), p.get(_in(e), 'range')),
  });

  dynamic cap(dynamic e) =>
      p.resolveCapability(p.get(_in(e), 'req'), p.get(_in(e), 'candidates'));
  runMapped(spec, 'capability', {'match': cap, 'nested': cap, 'rank': cap});

  dynamic graph(dynamic e) => p.resolveGraph(_in(e));
  runMapped(spec, 'graph', {'resolve': graph, 'blocked': graph});

  runMapped(spec, 'resolve', {
    'candidates': (e) =>
        p.resolveCandidates(p.get(_in(e), 'name') as String,
            p.get(_in(e), 'sources')),
    'from': (e) => p.resolveFrom(_in(e)),
  });

  // `config` picks its subject by group PREFIX rather than by name, because
  // the two functions split the section cleanly.
  runSection(spec, 'config', (group) {
    if (group.startsWith('norm')) return (e) => p.normalizeConfig(_in(e));
    if (group.startsWith('opt')) return (e) => p.resolveOptions(_in(e));
    return null;
  });

  for (final name in driverSections) {
    runSection(spec, name, (_) => (e) => driver.drive(p.get(e, 'in') as List));
  }

  // EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
  // GROUP with no subject; this closes the level above, because a whole
  // SECTION the runner never mentions is a section silently not run.
  final primary = p.get(spec, 'primary') ?? {};
  final ran = [...pureSections, ...driverSections];

  // The corpus metadata block is what turns on strict entry validation in
  // every runner, so a corpus that lost it must not silently downgrade this
  // port's checking.
  if (p.get(p.get(spec, 'PLUGIN') ?? {}, 'version') != 1) {
    failures.add('corpus PLUGIN.version must be 1');
  }

  final missing =
      p.sortedKeys(primary).where((n) => !ran.contains(n)).toList()..sort();
  if (missing.isNotEmpty) {
    failures.add('corpus sections no test runs: ${missing.join(', ')}');
  }
  final extra = ran.where((n) => !p.has(primary, n)).toList()..sort();
  if (extra.isNotEmpty) {
    failures.add(
        'tests name sections the corpus does not have: ${extra.join(', ')}');
  }

  // A floor, not a fixture: the corpus grows, and a run that suddenly covers
  // a fraction of it is the failure worth catching.
  if (ranEntries < 400) {
    failures.add('only $ranEntries corpus entries reachable');
  }

  minusZero();
  nanBand();
  priorities();
  numbersWritten();

  if (failures.isEmpty) {
    print('dart: $ranEntries corpus entries across $ranSections sections, '
        'all pass');
    exit(0);
  }
  for (final f in failures) {
    stderr.writeln(f);
  }
  stderr.writeln('\ndart: ${failures.length} failure(s) of $ranEntries entries');
  exit(1);
}
