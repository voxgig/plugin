# frozen_string_literal: true

# The whole suite: pure sections by direct call, driver sections by
# command list, and a coverage guard above both.
#
# A plain runner rather than minitest, for the same reason the port has
# no gems: a conformance suite whose only job is to run one corpus and
# report which entries disagree does not need a framework, and adding one
# would make `make test` depend on a bundle nobody else in this repo has.

require 'json'
require 'voxgig_plugin'
require 'corpus'
require 'driver'

FAILURES = []
RAN = { sections: 0, entries: 0 }

def report(name, group, i, entry, why)
  FAILURES << "#{name}/#{Corpus.label(group, i, entry)}: #{why}"
end

# Dispatch every group, and fail on a group the runner does not know - a
# group silently not run is worse than a failure.
def run_section(name, subject)
  groups = Corpus.section(name)
  RAN[:sections] += 1
  groups.keys.sort.each do |group|
    fn = subject[group]
    if fn.nil?
      FAILURES << "#{name}: corpus group with no subject: #{group}"
      next
    end
    groups[group].each_with_index do |entry, i|
      RAN[:entries] += 1
      why = Corpus.check(entry) { |e| fn.call(e) }
      report(name, group, i, entry, why) if why
    end
  end
end

# ---- pure sections --------------------------------------------------

run_section('ref', {
              'parse' => ->(e) { VoxgigPlugin.parse_ref(e['in']) },
              'parsebad' => ->(e) { VoxgigPlugin.parse_ref(e['in']) },
              'format' => ->(e) { VoxgigPlugin.format_ref((e['args'] || [])[0], (e['args'] || [])[1]) },
              'formatbad' => ->(e) { VoxgigPlugin.format_ref((e['args'] || [])[0], (e['args'] || [])[1]) },
              'canon' => ->(e) { VoxgigPlugin.canon_ref(e['in']) },
              'name' => ->(e) { VoxgigPlugin.check_name(e['in']) },
              'tag' => ->(e) { VoxgigPlugin.check_tag(e['in']) },
              'bound' => ->(e) { VoxgigPlugin.check_name(e['in']) },
              'boundtag' => ->(e) { VoxgigPlugin.check_tag(e['in']) }
            })

env = ->(e) { VoxgigPlugin.apply_env(e['in']) }
run_section('env', {
              'option' => env, 'value' => env, 'toggle' => env,
              'profile' => env, 'ambiguous' => env, 'reserved' => env
            })

rng = ->(e) { VoxgigPlugin.parse_range(e['in']) }
run_section('version', {
              'range' => rng, 'rangebad' => rng,
              'satisfies' => ->(e) { VoxgigPlugin.satisfies(e['in']['version'], e['in']['range']) }
            })

cap = ->(e) { VoxgigPlugin.resolve_capability(e['in']['req'], e['in']['candidates']) }
run_section('capability', { 'match' => cap, 'nested' => cap, 'rank' => cap })

graph = ->(e) { VoxgigPlugin.resolve_graph(e['in']) }
run_section('graph', { 'resolve' => graph, 'blocked' => graph })

run_section('resolve', {
              'candidates' => ->(e) { VoxgigPlugin.resolve_candidates(e['in']['name'], e['in']['sources']) },
              'from' => ->(e) { VoxgigPlugin.resolve_from(e['in']) }
            })

# `config` picks its subject by group PREFIX rather than by name, because
# the two functions split the section cleanly.
configgroups = Corpus.section('config')
RAN[:sections] += 1
configgroups.keys.sort.each do |group|
  fn = if group.start_with?('norm')
         ->(e) { VoxgigPlugin.normalize_config(e['in']) }
       elsif group.start_with?('opt')
         ->(e) { VoxgigPlugin.resolve_options(e['in']) }
       end
  if fn.nil?
    FAILURES << "config: corpus group with no subject: #{group}"
    next
  end
  configgroups[group].each_with_index do |entry, i|
    RAN[:entries] += 1
    why = Corpus.check(entry) { |e| fn.call(e) }
    report('config', group, i, entry, why) if why
  end
end

# ---- driver sections ------------------------------------------------

DRIVER_SECTIONS = %w[
  lifecycle order point export depend
  declare state resource nest trace apply error
].freeze

DRIVER_SECTIONS.each do |name|
  groups = Corpus.section(name)
  RAN[:sections] += 1
  groups.keys.sort.each do |group|
    groups[group].each_with_index do |entry, i|
      RAN[:entries] += 1
      unless entry['in'].is_a?(Array)
        report(name, group, i, entry, 'driver entry without a command list in `in`')
        next
      end
      why = Corpus.check(entry) { |e| Driver.drive(e['in']) }
      report(name, group, i, entry, why) if why
    end
  end
end

# ---- coverage -------------------------------------------------------
#
# EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on
# a GROUP with no subject; this closes the level above, because a whole
# SECTION the runner never mentions is a section silently not run.

PURE_SECTIONS = %w[ref env version capability graph resolve config].freeze
spec = Corpus.corpus
primary = spec['primary'] || {}

# The corpus metadata block is what turns on strict entry validation in
# every runner, so a corpus that lost it must not silently downgrade this
# port's checking.
unless (spec['PLUGIN'] || {})['version'] == 1
  FAILURES << 'corpus PLUGIN.version must be 1'
end

run = PURE_SECTIONS + DRIVER_SECTIONS
missing = primary.keys.reject { |n| run.include?(n) }.sort
FAILURES << "corpus sections no test runs: #{missing.join(', ')}" unless missing.empty?
extra = run.reject { |n| primary.key?(n) }.sort
unless extra.empty?
  FAILURES << "tests name sections the corpus does not have: #{extra.join(', ')}"
end

# A floor, not a fixture: the corpus grows, and a run that suddenly
# covers a fraction of it is the failure worth catching.
if RAN[:entries] < 400
  FAILURES << "only #{RAN[:entries]} corpus entries reachable"
end

# ---- the port's own case --------------------------------------------

# The corpus cannot state a whole number that no double holds, and a
# host's own document can. Two that one double holds tie.
tied = VoxgigPlugin.resolve_order([
  { 'ref' => 'a', 'pos' => 0, 'order' => { 'band' => 9007199254740993 } },
  { 'ref' => 'b', 'pos' => 1, 'order' => { 'band' => 9007199254740992 } }
])
unless %w[a b] == tied
  FAILURES << "native: bands past 2^53 that one double holds order as #{tied}"
end

# JSON cannot state NaN, so the corpus holds no band of it.
nan = Float::NAN

nan_order = lambda do |*given|
  VoxgigPlugin.resolve_order(given.map do |ref, pos, *band|
    binding = { 'ref' => ref, 'pos' => pos }
    binding['order'] = { 'band' => band[0] } unless band.empty?
    binding
  end).join(' ')
end

nan_pick = lambda do |*given|
  out = VoxgigPlugin.point_provider(given.map do |ref, band|
    { 'ref' => ref, 'point' => 'v', 'fn' => nil, 'band' => band }
  end, { 'kind' => 'provider' })
  "#{out['winner']['ref']} over #{out['shadowed'].join(' ')}"
end

nan_host = lambda do |bands, last|
  cmds = [{ 'do' => 'host', 'points' => { 'v' => { 'kind' => 'provider' } } }]
  bands.each do |name, band|
    cmds << { 'do' => 'ready', 'ref' => "provider$#{name}", 'definition' => 'provider',
              'options' => { 'point' => 'v', 'value' => name.upcase },
              'order' => { 'band' => band } }
  end
  cmds << { 'do' => last, 'point' => 'v' }
  result = Driver.drive(cmds)['result']
  result.is_a?(Array) ? result.join(' ') : result.to_s
end

first = { 'a' => nan, 'b' => 1, 'c' => 0 }
second = { 'a' => 1, 'b' => nan, 'c' => 0 }
third = { 'a' => nan, 'b' => -1 }

[
  ['order: 1 then NaN', 'a b', -> { nan_order.call(['b', 1, 1], ['a', 0, nan]) }],
  ['order: NaN twice', 'a b', -> { nan_order.call(['b', 1, nan], ['a', 0, nan]) }],
  ['order: 1, NaN, 0', 'b c a', -> { nan_order.call(['a', 0, 1], ['b', 1, nan], ['c', 2, 0]) }],
  ['order: NaN twice and none', 'a b c', -> { nan_order.call(['b', 1, nan], ['c', 2, nan], ['a', 0]) }],
  ['order: NaN then -1', 'b a', -> { nan_order.call(['a', 0, nan], ['b', 1, -1]) }],
  ['pick: NaN twice', 'a over b', -> { nan_pick.call(['b', nan], ['a', nan]) }],
  ['pick: 1, NaN, 2', 'b over c a', -> { nan_pick.call(['c', 1], ['a', nan], ['b', 2]) }],
  ['pick: -1 then NaN', 'a over b', -> { nan_pick.call(['b', -1], ['a', nan]) }],
  ['host NaN, 1, 0: order', 'provider$a provider$c provider$b', -> { nan_host.call(first, 'order') }],
  ['host NaN, 1, 0: provider', 'B', -> { nan_host.call(first, 'provider') }],
  ['host NaN, 1, 0: shadowed', 'provider$a provider$c', -> { nan_host.call(first, 'shadowed') }],
  ['host 1, NaN, 0: order', 'provider$b provider$c provider$a', -> { nan_host.call(second, 'order') }],
  ['host 1, NaN, 0: provider', 'A', -> { nan_host.call(second, 'provider') }],
  ['host 1, NaN, 0: shadowed', 'provider$b provider$c', -> { nan_host.call(second, 'shadowed') }],
  ['host NaN, -1: order', 'provider$b provider$a', -> { nan_host.call(third, 'order') }],
  ['host NaN, -1: provider', 'A', -> { nan_host.call(third, 'provider') }],
  ['host NaN, -1: shadowed', 'provider$b', -> { nan_host.call(third, 'shadowed') }]
].each do |name, want, run|
  got = begin
    run.call
  rescue StandardError => e
    "raised #{e.class}: #{e.message}"
  end
  FAILURES << "nan band: #{name}: got #{got}, want #{want}" unless want == got
end

# A priority JSON cannot state, so the corpus holds none of these.
rank = lambda do |*given|
  VoxgigPlugin.resolve_capability({ 'name' => 's' }, given.map do |ref, pos, *priority|
    provides = { 'name' => 's' }
    provides['priority'] = priority[0] unless priority.empty?
    { 'ref' => ref, 'pos' => pos, 'provides' => provides }
  end).map { |c| c['ref'] }.join(' ')
end

# Every step-th priority is NaN, in a list long enough for any sort. The
# want is worked out here, NaN as 0 and then by place, and the mark is the
# same sum in every port.
long_rank = lambda do |count, step|
  keys = (0...count).map { |i| [(i % step).zero? ? 0 : (i * 13) % 40 - 20, i] }
  given = keys.map { |key, i| ["r#{i}", i, (i % step).zero? ? nan : key] }
  want = keys.sort.map { |_, i| i }
  mark = want.each_with_index.sum { |pos, place| (place + 1) * pos }
  "#{rank.call(*given) == want.map { |pos| "r#{pos}" }.join(' ')} #{mark}"
end

inf = Float::INFINITY

[
  ['NaN then -1', 'b a', -> { rank.call(['a', 0, nan], ['b', 1, -1]) }],
  ['NaN then 1', 'a b', -> { rank.call(['a', 0, nan], ['b', 1, 1]) }],
  ['1 then NaN', 'b a', -> { rank.call(['a', 0, 1], ['b', 1, nan]) }],
  ['-1 then NaN', 'a b', -> { rank.call(['a', 0, -1], ['b', 1, nan]) }],
  ['NaN twice', 'a b', -> { rank.call(['b', 1, nan], ['a', 0, nan]) }],
  ['NaN and none', 'a b', -> { rank.call(['b', 1, nan], ['a', 0]) }],
  ['none and NaN', 'a b', -> { rank.call(['b', 1], ['a', 0, nan]) }],
  ['1, NaN, -1', 'c b a', -> { rank.call(['a', 0, 1], ['b', 1, nan], ['c', 2, -1]) }],
  ['infinite then 1e308', 'b a', -> { rank.call(['a', 0, inf], ['b', 1, 1e308]) }],
  ['1e308 then infinite', 'a b', -> { rank.call(['a', 0, 1e308], ['b', 1, inf]) }],
  ['-1e308 then -infinite', 'b a', -> { rank.call(['a', 0, -1e308], ['b', 1, -inf]) }],
  ['-infinite then -1e308', 'a b', -> { rank.call(['a', 0, -inf], ['b', 1, -1e308]) }],
  ['infinite twice', 'a b', -> { rank.call(['b', 1, inf], ['a', 0, inf]) }],
  ['-infinite twice', 'a b', -> { rank.call(['b', 1, -inf], ['a', 0, -inf]) }],
  ['infinite then -infinite', 'b a', -> { rank.call(['a', 0, inf], ['b', 1, -inf]) }],
  ['-infinite then infinite', 'a b', -> { rank.call(['a', 0, -inf], ['b', 1, inf]) }],
  ['0 then -0', 'a b', -> { rank.call(['b', 1, -0.0], ['a', 0, 0]) }],
  ['-0 then 0', 'a b', -> { rank.call(['b', 1, 0], ['a', 0, -0.0]) }],
  ['-0 among fractions', 'd b c a',
   -> { rank.call(['a', 0, 0.5], ['b', 1, -0.0], ['c', 2, 0], ['d', 3, -0.5]) }],
  # Ruby's own whole numbers, of any size.
  ['two that share a double', 'a b', -> { rank.call(['b', 1, 2**53], ['a', 0, 2**53 + 1]) }],
  ['two that share a double, the other way', 'a b', -> { rank.call(['b', 1, 2**53 + 1], ['a', 0, 2**53]) }],
  ['past a double, twice', 'a b', -> { rank.call(['b', 1, 10**400], ['a', 0, 10**401]) }],
  ['past a double, then 1e308', 'b a', -> { rank.call(['a', 0, 10**400], ['b', 1, 1e308]) }],
  ['below every double, then -1e308', 'b a', -> { rank.call(['a', 0, -1e308], ['b', 1, -10**400]) }],
  ['96, every third NaN', 'true 250013', -> { long_rank.call(96, 3) }],
  ['40, every third NaN', 'true 14902', -> { long_rank.call(40, 3) }],
  ['128, every second NaN', 'true 563670', -> { long_rank.call(128, 2) }],
  ['200, every fifth NaN', 'true 2007400', -> { long_rank.call(200, 5) }]
].each do |name, want, run|
  got = begin
    run.call
  rescue StandardError => e
    "raised #{e.class}: #{e.message}"
  end
  FAILURES << "priority: #{name}: got #{got}, want #{want}" unless want == got
end

# A number is written as JSON.stringify writes it. The corpus cannot state
# NaN, an infinity or negative zero, and a whole number past 2^53 is ruby's
# own, so they are tried here.
refused = lambda do |shape|
  VoxgigPlugin.resolve_options({ 'ref' => 'r', 'shape' => shape })
  'no error'
rescue VoxgigPlugin::PluginError => e
  e.message
rescue StandardError => e
  "raised #{e.class}: #{e.message}"
end

attempt = lambda do |run|
  run.call
rescue StandardError => e
  "raised #{e.class}: #{e.message}"
end

tiny = Float::MIN * Float::EPSILON
[
  [Float::NAN, 'null'], [Float::INFINITY, 'null'], [-Float::INFINITY, 'null'],
  [0.0, '0'], [-0.0, '0'], [0, '0'],
  [9007199254740992.0, '9007199254740992'], [9007199254740994.0, '9007199254740994'],
  [9223372036854775808.0, '9223372036854776000'], [18446744073709551616.0, '18446744073709552000'],
  [1e21, '1e+21'], [1e-7, '1e-7'], [tiny, '5e-324'],
  [Float::MAX, '1.7976931348623157e+308'],
  [1e20, '100000000000000000000'], [1e300, '1e+300'], [1e-6, '0.000001'],
  [0.30000000000000004, '0.30000000000000004'], [1.5, '1.5'], [100.0, '100'], [100, '100'],
  [123456789012345680000.0, '123456789012345680000'], [1e16, '10000000000000000'],
  [999999999999999900000.0, '999999999999999900000'], [1e22, '1e+22'], [1e23, '1e+23'],
  [1.5e-10, '1.5e-10'], [4.35, '4.35'], [0.000001234, '0.000001234'], [1.2345e-7, '1.2345e-7'],
  [3 * tiny, '1.5e-323'], [2.2250738585072014e-308, '2.2250738585072014e-308'],
  [0.1, '0.1'], [1.0 / 3.0, '0.3333333333333333'], [5e-7, '5e-7'], [12345.678, '12345.678'],
  # Whole numbers of ruby's own.
  [9007199254740993, '9007199254740992'], [9007199254740995, '9007199254740996'],
  [1152921504606846977, '1152921504606847000'], [9223372036854775807, '9223372036854776000'],
  [18446744073709551615, '18446744073709552000'], [10**21, '1e+21'], [10**400, 'null'],
  [2**1024 - 2**971, '1.7976931348623157e+308'],
  [2**1024 - 2**970 - 1, '1.7976931348623157e+308'],
  [2**1024 - 2**970, 'null']
].each do |value, text|
  signed = %w[null 0].include?(text) ? text : "-#{text}"
  [[value, text], [-value, signed]].each do |given, want|
    got = attempt.call(-> { VoxgigPlugin.compactjson(given) })
    FAILURES << "number: #{want} is written as #{got}" unless want == got

    detail = attempt.call(-> { VoxgigPlugin.formaterror('x', 't', { 'match' => given }) })
    FAILURES << "number: #{want} in a detail: #{detail}" unless "plugin/x: t [match=#{want}]" == detail

    message = refused.call({ 'm' => { '$MERGE' => given } })
    head = "plugin/plugin_shape_invalid: invalid $MERGE directive at m: #{want} ["
    FAILURES << "number: #{want} in a message: #{message}" unless message.start_with?(head)

    message = refused.call({ 'm' => { '$MERGE' => { 'deep' => given } } })
    head = "plugin/plugin_shape_invalid: invalid $MERGE deep at m: #{want} ["
    FAILURES << "number: #{want} as a depth: #{message}" unless 'no error' == message || message.start_with?(head)
  end
end

# A number where text is wanted is joined in as the canonical's `+` joins
# it, which names NaN and an infinity.
[
  [1e21, '1e+21'], [1e-7, '1e-7'], [100.0, '100'], [100, '100'],
  [0.30000000000000004, '0.30000000000000004'],
  [123456789012345680000.0, '123456789012345680000'], [1e300, '1e+300'],
  [tiny, '5e-324'], [-2.5e-7, '-2.5e-7'], [-0.0, '0'],
  [9007199254740993, '9007199254740992'],
  [Float::NAN, 'NaN'], [Float::INFINITY, 'Infinity'], [-Float::INFINITY, '-Infinity'],
  [10**400, 'Infinity'], [-(10**400), '-Infinity']
].each do |value, want|
  [
    ['plugin/plugin_bad_range: invalid range: ', -> { VoxgigPlugin.parse_range(value) }],
    ['plugin/plugin_bad_range: invalid version: ', -> { VoxgigPlugin.parse_version(value) }],
    ['plugin/plugin_bad_name: invalid plugin name: ', -> { VoxgigPlugin.format_ref(value, '') }],
    ['plugin/plugin_bad_tag: invalid plugin tag: ', -> { VoxgigPlugin.format_ref('a', value) }],
    ['plugin/plugin_definition_name: invalid definition name: ',
     -> { VoxgigPlugin::Catalog.new.add({ 'name' => value }) }]
  ].each do |head, run|
    got = begin
      run.call
      'no error'
    rescue VoxgigPlugin::PluginError => e
      e.message
    rescue StandardError => e
      "raised #{e.class}: #{e.message}"
    end
    FAILURES << "number: #{head}#{want} is #{got}" unless head + want == got.split(' [')[0]
  end
end

# Numbers inside a value are written, and what is no number is written as
# it was.
held = []
held << { 'again' => held }
[
  [[1e300, -1e300, 2.0, 0.5, -0.0, Float::NAN, { 'b' => -0.0, 'a' => [Float::INFINITY, 9007199254740993] }],
   '[1e+300,-1e+300,2,0.5,0,null,{"b":0,"a":[null,9007199254740992]}]'],
  [{}, '{}'], [[], '[]'], [{ 'a' => { 'b' => [] } }, '{"a":{"b":[]}}'],
  [['<a&b>', nil, true, 'é', :sym], '["<a&b>",null,true,"é","sym"]'],
  [{ 2 => 'x', :k => 'y', nil => 'z' }, '{"2":"x","k":"y","":"z"}'],
  [held, 'raised JSON::NestingError']
].each do |value, want|
  got = begin
    VoxgigPlugin.formaterror('x', 't', { 'match' => value }).sub('plugin/x: t [match=', '').chomp(']')
  rescue StandardError => e
    "raised #{e.class}"
  end
  FAILURES << "number: #{want} in a detail is written as #{got}" unless want == got
end

# ---- report ---------------------------------------------------------

if FAILURES.empty?
  puts "ruby: #{RAN[:entries]} corpus entries across #{RAN[:sections]} sections, all pass"
  exit 0
end

FAILURES.each { |f| warn f }
warn "\nruby: #{FAILURES.length} failure(s) of #{RAN[:entries]} entries"
exit 1
