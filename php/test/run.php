<?php

/**
 * The whole suite: pure sections by direct call, driver sections by
 * command list, and a coverage guard above both.
 *
 * A plain runner rather than PHPUnit, for the same reason the port has no
 * composer manifest: a conformance suite whose only job is to run one
 * corpus and report which entries disagree does not need a framework, and
 * adding one would make `make test` depend on a vendor tree nobody else in
 * this repo has.
 */

declare(strict_types=1);

namespace Voxgig\Plugin\Test;

use Voxgig\Plugin\Bag;
use Voxgig\Plugin\PluginError;
use Voxgig\Plugin\Util;

use function Voxgig\Plugin\apply_env;
use function Voxgig\Plugin\canon_ref;
use function Voxgig\Plugin\check_name;
use function Voxgig\Plugin\check_tag;
use function Voxgig\Plugin\format_ref;
use function Voxgig\Plugin\normalize_config;
use function Voxgig\Plugin\parse_range;
use function Voxgig\Plugin\parse_ref;
use function Voxgig\Plugin\resolve_candidates;
use function Voxgig\Plugin\resolve_capability;
use function Voxgig\Plugin\resolve_from;
use function Voxgig\Plugin\resolve_graph;
use function Voxgig\Plugin\resolve_options;
use function Voxgig\Plugin\satisfies;

require_once __DIR__ . '/../src/plugin.php';
require_once __DIR__ . '/corpus.php';
require_once __DIR__ . '/driver.php';

// A PHP notice is a failure here, not a footnote: reading an absent index
// yields null and the corpus then disagrees three functions away.
set_error_handler(static function (int $no, string $msg, string $file, int $line): bool {
    throw new \ErrorException($msg, 0, $no, $file, $line);
});

$FAILURES = [];
$RAN = ['sections' => 0, 'entries' => 0];

function report(string $name, string $group, int $i, array $entry, string $why): void
{
    global $FAILURES;
    $FAILURES[] = $name . '/' . Corpus::label($group, $i, $entry) . ': ' . $why;
}

/**
 * Dispatch every group, and fail on a group the runner does not know - a
 * group silently not run is worse than a failure.
 *
 * @param array<string,callable> $subject
 */
function run_section(string $name, array $subject): void
{
    global $FAILURES, $RAN;
    $groups = Corpus::section($name);
    $RAN['sections']++;
    $names = array_keys($groups);
    sort($names, SORT_STRING);
    foreach ($names as $group) {
        $fn = $subject[$group] ?? null;
        if (null === $fn) {
            $FAILURES[] = $name . ': corpus group with no subject: ' . $group;
            continue;
        }
        foreach ($groups[$group] as $i => $entry) {
            $RAN['entries']++;
            $why = Corpus::check($entry, $fn);
            if (null !== $why) {
                report($name, $group, $i, $entry, $why);
            }
        }
    }
}

// ---- pure sections --------------------------------------------------

$parse = static function (array $e) {
    return parse_ref($e['in'] ?? null);
};
$format = static function (array $e) {
    $args = $e['args'] ?? [];
    return format_ref($args[0] ?? null, $args[1] ?? null);
};
$name = static function (array $e) {
    return check_name($e['in'] ?? null);
};
$tag = static function (array $e) {
    return check_tag($e['in'] ?? null);
};
run_section('ref', [
    'parse' => $parse,
    'parsebad' => $parse,
    'format' => $format,
    'formatbad' => $format,
    'canon' => static function (array $e) {
        return canon_ref($e['in'] ?? null);
    },
    'name' => $name,
    'tag' => $tag,
    'bound' => $name,
    'boundtag' => $tag,
]);

$env = static function (array $e) {
    return apply_env($e['in'] ?? null);
};
run_section('env', [
    'option' => $env, 'value' => $env, 'toggle' => $env,
    'profile' => $env, 'ambiguous' => $env, 'reserved' => $env,
]);

$rng = static function (array $e) {
    return parse_range($e['in'] ?? null);
};
run_section('version', [
    'range' => $rng, 'rangebad' => $rng,
    'satisfies' => static function (array $e) {
        return satisfies($e['in']['version'] ?? null, $e['in']['range'] ?? null);
    },
]);

$cap = static function (array $e) {
    return resolve_capability($e['in']['req'], $e['in']['candidates']);
};
run_section('capability', ['match' => $cap, 'nested' => $cap, 'rank' => $cap]);

$graph = static function (array $e) {
    return resolve_graph($e['in']);
};
run_section('graph', ['resolve' => $graph, 'blocked' => $graph]);

run_section('resolve', [
    'candidates' => static function (array $e) {
        return resolve_candidates($e['in']['name'], $e['in']['sources'] ?? null);
    },
    'from' => static function (array $e) {
        return resolve_from($e['in']);
    },
]);

// `config` picks its subject by group PREFIX rather than by name, because
// the two functions split the section cleanly.
$configgroups = Corpus::section('config');
$RAN['sections']++;
$confignames = array_keys($configgroups);
sort($confignames, SORT_STRING);
foreach ($confignames as $group) {
    $fn = null;
    if (str_starts_with($group, 'norm')) {
        $fn = static function (array $e) {
            return normalize_config($e['in'] ?? null);
        };
    } elseif (str_starts_with($group, 'opt')) {
        $fn = static function (array $e) {
            return resolve_options($e['in'] ?? []);
        };
    }
    if (null === $fn) {
        $FAILURES[] = 'config: corpus group with no subject: ' . $group;
        continue;
    }
    foreach ($configgroups[$group] as $i => $entry) {
        $RAN['entries']++;
        $why = Corpus::check($entry, $fn);
        if (null !== $why) {
            report('config', $group, $i, $entry, $why);
        }
    }
}

// ---- driver sections ------------------------------------------------

const DRIVER_SECTIONS = [
    'lifecycle', 'order', 'point', 'export', 'depend',
    'declare', 'state', 'resource', 'nest', 'trace', 'apply', 'error',
];

foreach (DRIVER_SECTIONS as $section) {
    $groups = Corpus::section($section);
    $RAN['sections']++;
    $names = array_keys($groups);
    sort($names, SORT_STRING);
    foreach ($names as $group) {
        foreach ($groups[$group] as $i => $entry) {
            $RAN['entries']++;
            if (!is_array($entry['in'] ?? null)) {
                report($section, $group, $i, $entry, 'driver entry without a command list in `in`');
                continue;
            }
            $why = Corpus::check($entry, static function (array $e) {
                return Driver::drive($e['in']);
            });
            if (null !== $why) {
                report($section, $group, $i, $entry, $why);
            }
        }
    }
}

// ---- coverage -------------------------------------------------------
//
// EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
// GROUP with no subject; this closes the level above, because a whole
// SECTION the runner never mentions is a section silently not run.

const PURE_SECTIONS = ['ref', 'env', 'version', 'capability', 'graph',
                       'resolve', 'config'];

$spec = Corpus::corpus();
$primary = $spec['primary'] ?? [];

// The corpus metadata block is what turns on strict entry validation in
// every runner, so a corpus that lost it must not silently downgrade this
// port's checking.
if (1 !== (($spec['PLUGIN'] ?? [])['version'] ?? null)) {
    $FAILURES[] = 'corpus PLUGIN.version must be 1';
}

$run = array_merge(PURE_SECTIONS, DRIVER_SECTIONS);
$missing = [];
foreach (array_keys($primary) as $n) {
    if (!in_array($n, $run, true)) {
        $missing[] = $n;
    }
}
sort($missing, SORT_STRING);
if (!empty($missing)) {
    $FAILURES[] = 'corpus sections no test runs: ' . implode(', ', $missing);
}
$extra = [];
foreach ($run as $n) {
    if (!array_key_exists($n, $primary)) {
        $extra[] = $n;
    }
}
sort($extra, SORT_STRING);
if (!empty($extra)) {
    $FAILURES[] = 'tests name sections the corpus does not have: '
        . implode(', ', $extra);
}

// A floor, not a fixture: the corpus grows, and a run that suddenly covers
// a fraction of it is the failure worth catching.
if ($RAN['entries'] < 400) {
    $FAILURES[] = 'only ' . $RAN['entries'] . ' corpus entries reachable';
}

// ---- the port's own case --------------------------------------------

// The corpus cannot state a whole number that no double holds, and a
// host's own document can. Two that one double holds tie.
$tied = \Voxgig\Plugin\resolve_order([
    ['ref' => 'a', 'pos' => 0, 'order' => ['band' => 9007199254740993]],
    ['ref' => 'b', 'pos' => 1, 'order' => ['band' => 9007199254740992]],
]);
if (['a', 'b'] !== $tied) {
    $FAILURES[] = 'native: bands past 2^53 that one double holds order as '
        . implode(',', $tied);
}

// JSON cannot state NaN, so the corpus holds no band of it.
$nanorder = static function (array ...$given): string {
    $bindings = [];
    foreach ($given as $one) {
        $binding = ['ref' => $one[0], 'pos' => $one[1]];
        if (2 < count($one)) {
            $binding['order'] = ['band' => $one[2]];
        }
        $bindings[] = $binding;
    }
    return implode(' ', \Voxgig\Plugin\resolve_order($bindings));
};

$nanpick = static function (array ...$given): string {
    $bindings = [];
    foreach ($given as $one) {
        $bindings[] = ['ref' => $one[0], 'point' => 'v', 'fn' => null, 'band' => $one[1]];
    }
    $out = \Voxgig\Plugin\point_provider($bindings, ['kind' => 'provider']);
    return $out['winner']['ref'] . ' over ' . implode(' ', $out['shadowed']);
};

$nanhost = static function (array $bands, string $last): string {
    $cmds = [['do' => 'host', 'points' => ['v' => ['kind' => 'provider']]]];
    foreach ($bands as $name => $band) {
        $cmds[] = ['do' => 'ready', 'ref' => 'provider$' . $name, 'definition' => 'provider',
                   'options' => ['point' => 'v', 'value' => strtoupper($name)],
                   'order' => ['band' => $band]];
    }
    $cmds[] = ['do' => $last, 'point' => 'v'];
    $result = Driver::drive($cmds)['result'];
    return is_array($result) ? implode(' ', $result) : (string) $result;
};

$first = ['a' => NAN, 'b' => 1, 'c' => 0];
$second = ['a' => 1, 'b' => NAN, 'c' => 0];
$third = ['a' => NAN, 'b' => -1];

foreach ([
    ['order: 1 then NaN', 'a b', static fn () => $nanorder(['b', 1, 1], ['a', 0, NAN])],
    ['order: NaN twice', 'a b', static fn () => $nanorder(['b', 1, NAN], ['a', 0, NAN])],
    ['order: 1, NaN, 0', 'b c a', static fn () => $nanorder(['a', 0, 1], ['b', 1, NAN], ['c', 2, 0])],
    ['order: NaN twice and none', 'a b c', static fn () => $nanorder(['b', 1, NAN], ['c', 2, NAN], ['a', 0])],
    ['order: NaN then -1', 'b a', static fn () => $nanorder(['a', 0, NAN], ['b', 1, -1])],
    ['pick: NaN twice', 'a over b', static fn () => $nanpick(['b', NAN], ['a', NAN])],
    ['pick: 1, NaN, 2', 'b over c a', static fn () => $nanpick(['c', 1], ['a', NAN], ['b', 2])],
    ['pick: -1 then NaN', 'a over b', static fn () => $nanpick(['b', -1], ['a', NAN])],
    ['host NaN, 1, 0: order', 'provider$a provider$c provider$b', static fn () => $nanhost($first, 'order')],
    ['host NaN, 1, 0: provider', 'B', static fn () => $nanhost($first, 'provider')],
    ['host NaN, 1, 0: shadowed', 'provider$a provider$c', static fn () => $nanhost($first, 'shadowed')],
    ['host 1, NaN, 0: order', 'provider$b provider$c provider$a', static fn () => $nanhost($second, 'order')],
    ['host 1, NaN, 0: provider', 'A', static fn () => $nanhost($second, 'provider')],
    ['host 1, NaN, 0: shadowed', 'provider$b provider$c', static fn () => $nanhost($second, 'shadowed')],
    ['host NaN, -1: order', 'provider$b provider$a', static fn () => $nanhost($third, 'order')],
    ['host NaN, -1: provider', 'A', static fn () => $nanhost($third, 'provider')],
    ['host NaN, -1: shadowed', 'provider$b', static fn () => $nanhost($third, 'shadowed')],
] as [$name, $want, $run]) {
    try {
        $got = $run();
    } catch (\Throwable $e) {
        $got = 'raised ' . get_class($e) . ': ' . $e->getMessage();
    }
    if ($want !== $got) {
        $FAILURES[] = 'nan band: ' . $name . ': got ' . $got . ', want ' . $want;
    }
}

// A priority JSON cannot state, so the corpus holds none of these.
$rank = static function (array ...$given): string {
    $candidates = [];
    foreach ($given as $one) {
        $provides = ['name' => 's'];
        if (2 < count($one)) {
            $provides['priority'] = $one[2];
        }
        $candidates[] = ['ref' => $one[0], 'pos' => $one[1], 'provides' => $provides];
    }
    $refs = [];
    foreach (resolve_capability(['name' => 's'], $candidates) as $c) {
        $refs[] = $c['ref'];
    }
    return implode(' ', $refs);
};

// Every step-th priority is NaN, in a list long enough for any sort. The
// want is worked out here, NaN as 0 and then by place, and the mark is the
// same sum in every port.
$longrank = static function (int $count, int $step) use ($rank): string {
    $given = [];
    $keys = [];
    for ($i = 0; $i < $count; $i++) {
        $key = ($i * 13) % 40 - 20;
        $given[] = ['r' . $i, $i, 0 === $i % $step ? NAN : $key];
        $keys[] = [0 === $i % $step ? 0 : $key, $i];
    }
    usort($keys, static fn (array $a, array $b): int => [$a[0], $a[1]] <=> [$b[0], $b[1]]);
    $refs = [];
    $mark = 0;
    foreach ($keys as $place => $key) {
        $refs[] = 'r' . $key[1];
        $mark += ($place + 1) * $key[1];
    }
    return ($rank(...$given) === implode(' ', $refs) ? 'true ' : 'false ') . $mark;
};

foreach ([
    ['NaN then -1', 'b a', static fn () => $rank(['a', 0, NAN], ['b', 1, -1])],
    ['NaN then 1', 'a b', static fn () => $rank(['a', 0, NAN], ['b', 1, 1])],
    ['1 then NaN', 'b a', static fn () => $rank(['a', 0, 1], ['b', 1, NAN])],
    ['-1 then NaN', 'a b', static fn () => $rank(['a', 0, -1], ['b', 1, NAN])],
    ['NaN twice', 'a b', static fn () => $rank(['b', 1, NAN], ['a', 0, NAN])],
    ['NaN and none', 'a b', static fn () => $rank(['b', 1, NAN], ['a', 0])],
    ['none and NaN', 'a b', static fn () => $rank(['b', 1], ['a', 0, NAN])],
    ['1, NaN, -1', 'c b a', static fn () => $rank(['a', 0, 1], ['b', 1, NAN], ['c', 2, -1])],
    ['infinite then 1e308', 'b a', static fn () => $rank(['a', 0, INF], ['b', 1, 1e308])],
    ['1e308 then infinite', 'a b', static fn () => $rank(['a', 0, 1e308], ['b', 1, INF])],
    ['-1e308 then -infinite', 'b a', static fn () => $rank(['a', 0, -1e308], ['b', 1, -INF])],
    ['-infinite then -1e308', 'a b', static fn () => $rank(['a', 0, -INF], ['b', 1, -1e308])],
    ['infinite twice', 'a b', static fn () => $rank(['b', 1, INF], ['a', 0, INF])],
    ['-infinite twice', 'a b', static fn () => $rank(['b', 1, -INF], ['a', 0, -INF])],
    ['infinite then -infinite', 'b a', static fn () => $rank(['a', 0, INF], ['b', 1, -INF])],
    ['-infinite then infinite', 'a b', static fn () => $rank(['a', 0, -INF], ['b', 1, INF])],
    ['0 then -0', 'a b', static fn () => $rank(['b', 1, -0.0], ['a', 0, 0])],
    ['-0 then 0', 'a b', static fn () => $rank(['b', 1, 0], ['a', 0, -0.0])],
    ['-0 among fractions', 'd b c a',
     static fn () => $rank(['a', 0, 0.5], ['b', 1, -0.0], ['c', 2, 0], ['d', 3, -0.5])],
    // PHP's own whole numbers.
    ['two that share a double', 'a b',
     static fn () => $rank(['b', 1, 9007199254740992], ['a', 0, 9007199254740993])],
    ['two that share a double, the other way', 'a b',
     static fn () => $rank(['b', 1, 9007199254740993], ['a', 0, 9007199254740992])],
    ['the largest whole number, then 2^63', 'a b',
     static fn () => $rank(['b', 1, 9223372036854775808.0], ['a', 0, PHP_INT_MAX])],
    ['the least whole number, then -2^63', 'a b',
     static fn () => $rank(['b', 1, -9223372036854775808.0], ['a', 0, PHP_INT_MIN])],
    ['96, every third NaN', 'true 250013', static fn () => $longrank(96, 3)],
    ['40, every third NaN', 'true 14902', static fn () => $longrank(40, 3)],
    ['128, every second NaN', 'true 563670', static fn () => $longrank(128, 2)],
    ['200, every fifth NaN', 'true 2007400', static fn () => $longrank(200, 5)],
] as [$name, $want, $run]) {
    try {
        $got = $run();
    } catch (\Throwable $e) {
        $got = 'raised ' . get_class($e) . ': ' . $e->getMessage();
    }
    if ($want !== $got) {
        $FAILURES[] = 'priority: ' . $name . ': got ' . $got . ', want ' . $want;
    }
}

// A number is written as JSON.stringify writes it. The corpus cannot state
// NaN, an infinity or negative zero, and a whole number past 2^53 is PHP's
// own, so they are tried here.
$refused = static function (array $shape): string {
    try {
        resolve_options(['ref' => 'r', 'shape' => $shape]);
        return 'no error';
    } catch (PluginError $e) {
        return $e->getMessage();
    } catch (\Throwable $e) {
        return 'raised ' . get_class($e) . ': ' . $e->getMessage();
    }
};

$tiny = 5e-324;
$written = [
    [NAN, 'null'], [INF, 'null'], [-INF, 'null'], [0.0, '0'], [-0.0, '0'], [0, '0'],
    [9007199254740992.0, '9007199254740992'], [9007199254740994.0, '9007199254740994'],
    [9223372036854775808.0, '9223372036854776000'], [18446744073709551616.0, '18446744073709552000'],
    [1e21, '1e+21'], [1e-7, '1e-7'], [$tiny, '5e-324'],
    [PHP_FLOAT_MAX, '1.7976931348623157e+308'],
    [1e20, '100000000000000000000'], [1e300, '1e+300'], [1e-6, '0.000001'],
    [0.30000000000000004, '0.30000000000000004'], [1.5, '1.5'], [100.0, '100'], [100, '100'],
    [123456789012345680000.0, '123456789012345680000'], [1e16, '10000000000000000'],
    [999999999999999900000.0, '999999999999999900000'], [1e22, '1e+22'], [1e23, '1e+23'],
    [1.5e-10, '1.5e-10'], [4.35, '4.35'], [0.000001234, '0.000001234'], [1.2345e-7, '1.2345e-7'],
    [3 * $tiny, '1.5e-323'], [2.2250738585072014e-308, '2.2250738585072014e-308'],
    [0.1, '0.1'], [1.0 / 3.0, '0.3333333333333333'], [5e-7, '5e-7'], [12345.678, '12345.678'],
    // Whole numbers of PHP's own.
    [9007199254740993, '9007199254740992'], [9007199254740995, '9007199254740996'],
    [1152921504606846977, '1152921504606847000'], [PHP_INT_MAX, '9223372036854776000'],
];
$written[] = [PHP_INT_MIN, '-9223372036854776000'];
foreach ($written as [$value, $text]) {
    $signed = 'null' === $text || '0' === $text || '-' === $text[0] ? $text : '-' . $text;
    // The least whole number has no negative that is whole.
    $pairs = PHP_INT_MIN === $value ? [[$value, $text]] : [[$value, $text], [-$value, $signed]];
    foreach ($pairs as [$given, $want]) {
        $got = Util::json($given);
        if ($want !== $got) {
            $FAILURES[] = 'number: ' . $want . ' is written as ' . $got;
        }
        $detail = (new PluginError('x', 't', ['match' => $given]))->getMessage();
        if ('plugin/x: t [match=' . $want . ']' !== $detail) {
            $FAILURES[] = 'number: ' . $want . ' in a detail: ' . $detail;
        }
        $message = $refused(['m' => ['$MERGE' => $given]]);
        if (!str_starts_with($message, 'plugin/plugin_shape_invalid: invalid $MERGE directive at m: ' . $want . ' [')) {
            $FAILURES[] = 'number: ' . $want . ' in a message: ' . $message;
        }
        $message = $refused(['m' => ['$MERGE' => ['deep' => $given]]]);
        if ('no error' !== $message
            && !str_starts_with($message, 'plugin/plugin_shape_invalid: invalid $MERGE deep at m: ' . $want . ' [')) {
            $FAILURES[] = 'number: ' . $want . ' as a depth: ' . $message;
        }
    }
}

// Numbers inside a value are written, and what is no number is written as
// it was: a value json_encode refuses is `""`.
$nested = static function (int $levels, $value) {
    for ($i = 0; $i < $levels; $i++) {
        $value = [$value];
    }
    return $value;
};
$says = static fn($value) => new class ($value) implements \JsonSerializable {
    public function __construct(private $value)
    {
    }

    public function jsonSerialize(): mixed
    {
        return $this->value;
    }
};
$held = [];
$held['again'] = &$held;
$inside = [
    [[1e300, -1e300, 2.0, 0.5, -0.0, NAN, ['b' => -0.0, 'a' => [INF, 9007199254740993]]],
     '[1e+300,-1e+300,2,0.5,0,null,{"b":0,"a":[null,9007199254740992]}]'],
    [[], '[]'], [['a' => ['b' => []]], '{"a":{"b":[]}}'],
    [['<a&b>/', null, true, 'é'], '["<a&b>/",null,true,"\\u00e9"]'],
    [[2 => 'x', 'k' => 'y'], '{"2":"x","k":"y"}'],
    [new Bag(['x' => 'y']), '{"x":"y"}'], [new Bag([]), '[]'],
    ["\xff", '""'], [['a' => "\xff"], '""'],
    [$says(1e300), '1e+300'], [[$says(NAN), $says([2.0])], '[null,[2]]'],
    [$nested(512, 1.5), str_repeat('[', 512) . '1.5' . str_repeat(']', 512)],
    [$nested(513, 1.5), '""'], [$held, '""'],
];
foreach ($inside as [$value, $want]) {
    $got = Util::json($value);
    if ($want !== $got) {
        $FAILURES[] = 'number: ' . $want . ' is written as ' . $got;
    }
}

// Xdebug ends a script whose calls nest past a limit, so a value's depth
// costs no calls.
$calls = new class implements \JsonSerializable {
    public function jsonSerialize(): mixed
    {
        return count(debug_backtrace());
    }
};
if (Util::json($calls) !== trim(Util::json($nested(500, $calls)), '[]')) {
    $FAILURES[] = 'number: a nested value is written in nested calls';
}

// ---- report ---------------------------------------------------------

if (empty($FAILURES)) {
    echo 'php: ' . $RAN['entries'] . ' corpus entries across '
        . $RAN['sections'] . " sections, all pass\n";
    exit(0);
}

foreach ($FAILURES as $f) {
    fwrite(STDERR, $f . "\n");
}
fwrite(STDERR, "\nphp: " . count($FAILURES) . ' failure(s) of '
    . $RAN['entries'] . " entries\n");
exit(1);
