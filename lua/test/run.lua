-- The whole suite: pure sections by direct call, driver sections by
-- command list, and a coverage guard above both.
--
-- A plain script rather than busted, for the same reason the port has no
-- rocks: a conformance suite whose only job is to run one corpus and
-- report which entries disagree does not need a framework, and adding one
-- would make `make test` depend on a rock tree nobody else in this repo
-- has.

local P = require 'plugin'
local T = P.types
local Corpus = require 'corpus'
local Driver = require 'driver'

local FAILURES = {}
local RAN = { sections = 0, entries = 0 }

local function report(name, group, i, entry, why)
  FAILURES[#FAILURES + 1] = name .. '/' .. Corpus.label(group, i, entry)
      .. ': ' .. why
end

-- Dispatch every group, and fail on a group the runner does not know - a
-- group silently not run is worse than a failure.
local function run_section(name, subject)
  RAN.sections = RAN.sections + 1
  for _, g in ipairs(Corpus.section(name)) do
    local fn = subject[g.group]
    if nil == fn then
      FAILURES[#FAILURES + 1] = name .. ': corpus group with no subject: '
          .. g.group
    else
      for i = 1, #g.set do
        RAN.entries = RAN.entries + 1
        local why = Corpus.check(g.set[i], fn)
        if nil ~= why then report(name, g.group, i, g.set[i], why) end
      end
    end
  end
end

-- ---- pure sections -------------------------------------------------

local parse = function(e) return P.parse_ref(T.getv(e, 'in')) end
local format = function(e)
  local args = T.getv(e, 'args') or T.list {}
  return P.format_ref(args[1], args[2])
end
local name = function(e) return P.check_name(T.getv(e, 'in')) end
local tag = function(e) return P.check_tag(T.getv(e, 'in')) end

run_section('ref', {
  parse = parse, parsebad = parse,
  format = format, formatbad = format,
  canon = function(e) return P.canon_ref(T.getv(e, 'in')) end,
  name = name, tag = tag, bound = name, boundtag = tag,
})

local env = function(e) return P.apply_env(T.getv(e, 'in')) end
run_section('env', {
  option = env, value = env, toggle = env,
  profile = env, ambiguous = env, reserved = env,
})

local rng = function(e) return P.parse_range(T.getv(e, 'in')) end
run_section('version', {
  range = rng, rangebad = rng,
  satisfies = function(e)
    local input = T.getv(e, 'in')
    return P.satisfies(T.getv(input, 'version'), T.getv(input, 'range'))
  end,
})

local cap = function(e)
  local input = T.getv(e, 'in')
  return P.resolve_capability(T.getv(input, 'req'), T.getv(input, 'candidates'))
end
run_section('capability', { match = cap, nested = cap, rank = cap })

local graph = function(e) return P.resolve_graph(T.getv(e, 'in')) end
run_section('graph', { resolve = graph, blocked = graph })

run_section('resolve', {
  candidates = function(e)
    local input = T.getv(e, 'in')
    return P.resolve_candidates(T.getv(input, 'name'), T.getv(input, 'sources'))
  end,
  from = function(e) return P.resolve_from(T.getv(e, 'in')) end,
})

-- `config` picks its subject by group PREFIX rather than by name, because
-- the two functions split the section cleanly.
RAN.sections = RAN.sections + 1
for _, g in ipairs(Corpus.section('config')) do
  local fn
  if 'norm' == g.group:sub(1, 4) then
    fn = function(e) return P.normalize_config(T.getv(e, 'in')) end
  elseif 'opt' == g.group:sub(1, 3) then
    fn = function(e) return P.resolve_options(T.getv(e, 'in')) end
  end
  if nil == fn then
    FAILURES[#FAILURES + 1] = 'config: corpus group with no subject: ' .. g.group
  else
    for i = 1, #g.set do
      RAN.entries = RAN.entries + 1
      local why = Corpus.check(g.set[i], fn)
      if nil ~= why then report('config', g.group, i, g.set[i], why) end
    end
  end
end

-- ---- json: an escaped surrogate, paired or alone -------------------

-- JSON libraries differ on a lone half, so the corpus holds none and the
-- reader is asked here.
for _, case in ipairs({
  { '\\ud83d\\ude00', '\u{1F600}' },
  { '\\ud83d', '\u{FFFD}' },
  { '\\ude00', '\u{FFFD}' },
  { '\\ud83d\\n', '\u{FFFD}\n' },
  { '\\ud83d\\u0041', '\u{FFFD}A' },
  { '\\ud83dA', '\u{FFFD}A' },
  { '\\ud83d\\ud83d\\ude00', '\u{FFFD}\u{1F600}' },
  { '\\ud83d\\u00', 'refused' },
}) do
  local text = '"' .. case[1] .. '"'
  local read, got = pcall(P.json.parse, text)
  if not read then got = 'refused' end
  if case[2] ~= got then
    FAILURES[#FAILURES + 1] = 'json: ' .. text .. ' is read as ' .. got
        .. ', want ' .. case[2]
  end
end

-- ---- driver sections -----------------------------------------------

local DRIVER_SECTIONS = {
  'lifecycle', 'order', 'point', 'export', 'depend',
  'declare', 'state', 'resource', 'nest', 'trace', 'apply', 'error',
}

local drive = function(e) return Driver.drive(T.getv(e, 'in')) end
for _, name2 in ipairs(DRIVER_SECTIONS) do
  RAN.sections = RAN.sections + 1
  for _, g in ipairs(Corpus.section(name2)) do
    for i = 1, #g.set do
      RAN.entries = RAN.entries + 1
      if not T.islist(T.getv(g.set[i], 'in')) then
        report(name2, g.group, i, g.set[i], 'driver entry without a command list in `in`')
      else
        local why = Corpus.check(g.set[i], drive)
        if nil ~= why then report(name2, g.group, i, g.set[i], why) end
      end
    end
  end
end

-- ---- coverage ------------------------------------------------------
--
-- EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
-- GROUP with no subject; this closes the level above, because a whole
-- SECTION the runner never mentions is a section silently not run.

local PURE_SECTIONS = { 'ref', 'env', 'version', 'capability', 'graph',
                        'resolve', 'config' }

local spec = Corpus.corpus()
local primary = T.getv(spec, 'primary') or T.map {}

-- The corpus metadata block is what turns on strict entry validation in
-- every runner, so a corpus that lost it must not silently downgrade this
-- port's checking.
if 1 ~= T.getv(T.getv(spec, 'PLUGIN') or T.map {}, 'version') then
  FAILURES[#FAILURES + 1] = 'corpus PLUGIN.version must be 1'
end

local ran = {}
for _, n in ipairs(PURE_SECTIONS) do ran[n] = true end
for _, n in ipairs(DRIVER_SECTIONS) do ran[n] = true end

local missing = {}
for _, n in ipairs(T.keys(primary)) do
  if not ran[n] then missing[#missing + 1] = n end
end
if 0 < #missing then
  FAILURES[#FAILURES + 1] = 'corpus sections no test runs: '
      .. table.concat(missing, ', ')
end

local extra = {}
for n in pairs(ran) do
  if not T.has(primary, n) then extra[#extra + 1] = n end
end
table.sort(extra)
if 0 < #extra then
  FAILURES[#FAILURES + 1] = 'tests name sections the corpus does not have: '
      .. table.concat(extra, ', ')
end

-- A floor, not a fixture: the corpus grows, and a run that suddenly covers
-- a fraction of it is the failure worth catching.
if RAN.entries < 400 then
  FAILURES[#FAILURES + 1] = 'only ' .. RAN.entries .. ' corpus entries reachable'
end

-- ---- the port's own case -------------------------------------------

-- The corpus cannot state a whole number that no double holds, and a
-- host's own document can. Two that one double holds tie.
local tied = table.concat(require('plugin.order').resolve_order({
  { ref = 'a', pos = 0, order = T.map({ band = 9007199254740993 }) },
  { ref = 'b', pos = 1, order = T.map({ band = 9007199254740992 }) },
}), ',')
if 'a,b' ~= tied then
  FAILURES[#FAILURES + 1] = 'native: bands past 2^53 that one double holds order as ' .. tied
end

-- JSON cannot state NaN, so the corpus holds no band of it.
do
  local nan = 0 / 0

  local function order(...)
    local bindings = {}
    for _, one in ipairs({ ... }) do
      bindings[#bindings + 1] = {
        ref = one[1], pos = one[2],
        order = nil ~= one[3] and T.map({ band = one[3] }) or nil,
      }
    end
    return table.concat(require('plugin.order').resolve_order(bindings), ' ')
  end

  local function pick(...)
    local bindings = {}
    for _, one in ipairs({ ... }) do
      bindings[#bindings + 1] = { ref = one[1], point = 'v', band = one[2] }
    end
    local out = require('plugin.point').point_provider(bindings, T.map({ kind = 'provider' }))
    return out.winner.ref .. ' over ' .. table.concat(out.shadowed, ' ')
  end

  local function hosted(last, ...)
    local cmds = { T.map({ ['do'] = 'host', points = T.map({ v = T.map({ kind = 'provider' }) }) }) }
    for _, one in ipairs({ ... }) do
      cmds[#cmds + 1] = T.map({
        ['do'] = 'ready', ref = 'provider$' .. one[1], definition = 'provider',
        options = T.map({ point = 'v', value = one[1]:upper() }),
        order = T.map({ band = one[2] }),
      })
    end
    cmds[#cmds + 1] = T.map({ ['do'] = last, point = 'v' })
    local result = T.getv(Driver.drive(T.list(cmds)), 'result')
    return 'table' == type(result) and table.concat(result, ' ') or tostring(result)
  end

  local first = { { 'a', nan }, { 'b', 1 }, { 'c', 0 } }
  local second = { { 'a', 1 }, { 'b', nan }, { 'c', 0 } }
  local third = { { 'a', nan }, { 'b', -1 } }

  for _, case in ipairs({
    { 'order: 1 then NaN', 'a b', function() return order({ 'b', 1, 1 }, { 'a', 0, nan }) end },
    { 'order: NaN twice', 'a b', function() return order({ 'b', 1, nan }, { 'a', 0, nan }) end },
    { 'order: 1, NaN, 0', 'b c a', function() return order({ 'a', 0, 1 }, { 'b', 1, nan }, { 'c', 2, 0 }) end },
    { 'order: NaN twice and none', 'a b c', function() return order({ 'b', 1, nan }, { 'c', 2, nan }, { 'a', 0 }) end },
    { 'order: NaN then -1', 'b a', function() return order({ 'a', 0, nan }, { 'b', 1, -1 }) end },
    { 'pick: NaN twice', 'a over b', function() return pick({ 'b', nan }, { 'a', nan }) end },
    { 'pick: 1, NaN, 2', 'b over c a', function() return pick({ 'c', 1 }, { 'a', nan }, { 'b', 2 }) end },
    { 'pick: -1 then NaN', 'a over b', function() return pick({ 'b', -1 }, { 'a', nan }) end },
    { 'host NaN, 1, 0: order', 'provider$a provider$c provider$b', function() return hosted('order', table.unpack(first)) end },
    { 'host NaN, 1, 0: provider', 'B', function() return hosted('provider', table.unpack(first)) end },
    { 'host NaN, 1, 0: shadowed', 'provider$a provider$c', function() return hosted('shadowed', table.unpack(first)) end },
    { 'host 1, NaN, 0: order', 'provider$b provider$c provider$a', function() return hosted('order', table.unpack(second)) end },
    { 'host 1, NaN, 0: provider', 'A', function() return hosted('provider', table.unpack(second)) end },
    { 'host 1, NaN, 0: shadowed', 'provider$b provider$c', function() return hosted('shadowed', table.unpack(second)) end },
    { 'host NaN, -1: order', 'provider$b provider$a', function() return hosted('order', table.unpack(third)) end },
    { 'host NaN, -1: provider', 'A', function() return hosted('provider', table.unpack(third)) end },
    { 'host NaN, -1: shadowed', 'provider$b', function() return hosted('shadowed', table.unpack(third)) end },
  }) do
    local ok, got = pcall(case[3])
    if not ok then got = 'raised ' .. tostring(got) end
    if case[2] ~= got then
      FAILURES[#FAILURES + 1] = 'nan band: ' .. case[1] .. ': got ' .. got .. ', want ' .. case[2]
    end
  end
end

-- A priority JSON cannot state, so the corpus holds none of these.
do
  local nan, inf = 0 / 0, 1 / 0

  local function rank(...)
    local candidates = {}
    for _, one in ipairs({ ... }) do
      candidates[#candidates + 1] = T.map({
        ref = one[1], pos = one[2], provides = T.map({ name = 's', priority = one[3] }),
      })
    end
    local refs = {}
    for _, c in ipairs(P.resolve_capability(T.map({ name = 's' }), T.list(candidates))) do
      refs[#refs + 1] = T.getv(c, 'ref')
    end
    return table.concat(refs, ' ')
  end

  -- Every step-th priority is NaN, in a list long enough for any sort. The
  -- want is worked out here, NaN as 0 and then by place, and the mark is
  -- the same sum in every port.
  local function long(count, step)
    local given, keys = {}, {}
    for i = 0, count - 1 do
      local key = (i * 13) % 40 - 20
      given[#given + 1] = { 'r' .. i, i, 0 == i % step and nan or key }
      keys[#keys + 1] = { 0 == i % step and 0 or key, i }
    end
    table.sort(keys, function(a, b)
      if a[1] ~= b[1] then return a[1] < b[1] end
      return a[2] < b[2]
    end)
    local refs, mark = {}, 0
    for place, key in ipairs(keys) do
      refs[#refs + 1] = 'r' .. key[2]
      mark = mark + place * key[2]
    end
    return tostring(rank(table.unpack(given)) == table.concat(refs, ' ')) .. ' ' .. mark
  end

  for _, case in ipairs({
    { 'NaN then -1', 'b a', function() return rank({ 'a', 0, nan }, { 'b', 1, -1 }) end },
    { 'NaN then 1', 'a b', function() return rank({ 'a', 0, nan }, { 'b', 1, 1 }) end },
    { '1 then NaN', 'b a', function() return rank({ 'a', 0, 1 }, { 'b', 1, nan }) end },
    { '-1 then NaN', 'a b', function() return rank({ 'a', 0, -1 }, { 'b', 1, nan }) end },
    { 'NaN twice', 'a b', function() return rank({ 'b', 1, nan }, { 'a', 0, nan }) end },
    { 'NaN and none', 'a b', function() return rank({ 'b', 1, nan }, { 'a', 0 }) end },
    { 'none and NaN', 'a b', function() return rank({ 'b', 1 }, { 'a', 0, nan }) end },
    { '1, NaN, -1', 'c b a', function() return rank({ 'a', 0, 1 }, { 'b', 1, nan }, { 'c', 2, -1 }) end },
    { 'infinite then 1e308', 'b a', function() return rank({ 'a', 0, inf }, { 'b', 1, 1e308 }) end },
    { '1e308 then infinite', 'a b', function() return rank({ 'a', 0, 1e308 }, { 'b', 1, inf }) end },
    { '-1e308 then -infinite', 'b a', function() return rank({ 'a', 0, -1e308 }, { 'b', 1, -inf }) end },
    { '-infinite then -1e308', 'a b', function() return rank({ 'a', 0, -inf }, { 'b', 1, -1e308 }) end },
    { 'infinite twice', 'a b', function() return rank({ 'b', 1, inf }, { 'a', 0, inf }) end },
    { '-infinite twice', 'a b', function() return rank({ 'b', 1, -inf }, { 'a', 0, -inf }) end },
    { 'infinite then -infinite', 'b a', function() return rank({ 'a', 0, inf }, { 'b', 1, -inf }) end },
    { '-infinite then infinite', 'a b', function() return rank({ 'a', 0, -inf }, { 'b', 1, inf }) end },
    { '0 then -0', 'a b', function() return rank({ 'b', 1, -0.0 }, { 'a', 0, 0 }) end },
    { '-0 then 0', 'a b', function() return rank({ 'b', 1, 0 }, { 'a', 0, -0.0 }) end },
    { '-0 among fractions', 'd b c a', function()
      return rank({ 'a', 0, 0.5 }, { 'b', 1, -0.0 }, { 'c', 2, 0 }, { 'd', 3, -0.5 })
    end },
    -- Lua's own whole numbers.
    { 'two that share a double', 'a b', function()
      return rank({ 'b', 1, 9007199254740992 }, { 'a', 0, 9007199254740993 })
    end },
    { 'two that share a double, the other way', 'a b', function()
      return rank({ 'b', 1, 9007199254740993 }, { 'a', 0, 9007199254740992 })
    end },
    { 'the largest whole number, then 2^63', 'a b', function()
      return rank({ 'b', 1, 2.0 ^ 63 }, { 'a', 0, math.maxinteger })
    end },
    { 'the least whole number, then -2^63', 'a b', function()
      return rank({ 'b', 1, -(2.0 ^ 63) }, { 'a', 0, math.mininteger })
    end },
    { '96, every third NaN', 'true 250013', function() return long(96, 3) end },
    { '40, every third NaN', 'true 14902', function() return long(40, 3) end },
    { '128, every second NaN', 'true 563670', function() return long(128, 2) end },
    { '200, every fifth NaN', 'true 2007400', function() return long(200, 5) end },
  }) do
    local ok, got = pcall(case[3])
    if not ok then got = 'raised ' .. tostring(got) end
    if case[2] ~= got then
      FAILURES[#FAILURES + 1] = 'priority: ' .. case[1] .. ': got ' .. got .. ', want ' .. case[2]
    end
  end
end

-- ---- report --------------------------------------------------------

if 0 == #FAILURES then
  print('lua: ' .. RAN.entries .. ' corpus entries across ' .. RAN.sections
        .. ' sections, all pass')
  os.exit(0)
end

for _, f in ipairs(FAILURES) do io.stderr:write(f .. '\n') end
io.stderr:write('\nlua: ' .. #FAILURES .. ' failure(s) of ' .. RAN.entries
                .. ' entries\n')
os.exit(1)
