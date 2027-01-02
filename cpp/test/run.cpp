/* The cpp port's test runner.
 *
 * NO TEST FRAMEWORK (§16): a `main` that counts. It reports the entry
 * count as well as the pass, because "all pass" over zero entries is
 * the failure doc/plan/handover.md §4 warns about. */

#include <algorithm>
#include <clocale>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <string>
#include <utility>
#include <vector>

#include "../src/capability.hpp"
#include "../src/config.hpp"
#include "../src/env.hpp"
#include "../src/graph.hpp"
#include "../src/order.hpp"
#include "../src/point.hpp"
#include "../src/ref.hpp"
#include "../src/resolve.hpp"
#include "../src/version.hpp"
#include "corpus.hpp"
#include "driver.hpp"

using namespace plugin;

/* §15.3's `ref` section, group by group. EVERY group must have a
 * subject: a group the runner does not know is a group silently not
 * run, which is worse than a failure. */
static Subject refsubject(const std::string& group) {
  if ("name" == group || "bound" == group) {
    return [](const V& e) { return vbool(checkname(get(e, "in"))); };
  }
  if ("tag" == group || "boundtag" == group) {
    return [](const V& e) { return vbool(checktag(get(e, "in"))); };
  }
  if ("parse" == group || "parsebad" == group) {
    return [](const V& e) { return parseref(get(e, "in")); };
  }
  if ("format" == group || "formatbad" == group) {
    return [](const V& e) {
      V args = get(e, "args");
      return vstr(formatref(at(args, 0), at(args, 1)));
    };
  }
  if ("canon" == group) {
    return [](const V& e) { return vstr(canonref(get(e, "in"))); };
  }
  return nullptr;
}

/* --- version: the range grammar and the one predicate --------------- */

static Subject versionsubject(const std::string& group) {
  if ("range" == group || "rangebad" == group) {
    return [](const V& e) { return parserange(get(e, "in")); };
  }
  if ("satisfies" == group) {
    return [](const V& e) {
      V in = get(e, "in");
      return vbool(satisfies(get(in, "version"), get(in, "range")));
    };
  }
  return nullptr;
}

/* --- capability: matching and the total rank ------------------------ */

static Subject capabilitysubject(const std::string& group) {
  if ("match" == group || "nested" == group || "rank" == group) {
    return [](const V& e) {
      V in = get(e, "in");
      return resolvecapability(get(in, "req"), get(in, "candidates"));
    };
  }
  return nullptr;
}

/* --- resolve: name to candidate module ids -------------------------- */

static Subject resolvesubject(const std::string& group) {
  if ("candidates" == group) {
    return [](const V& e) {
      V in = get(e, "in");
      return resolvecandidates(get(in, "name"), get(in, "sources"));
    };
  }
  if ("from" == group) {
    return [](const V& e) { return resolvefrom(get(e, "in")); };
  }
  return nullptr;
}

/* --- env: the lossy encoding, and its collision --------------------- */

static Subject envsubject(const std::string&) {
  /* Every group in `env` is one call: the section is a single pure
   * function over the whole input. */
  return [](const V& e) { return applyenv(get(e, "in")); };
}

/* --- config: normalization and the ten-level ladder ------------------ */

/* The prefix IS the dispatch: `norm*` groups normalize, `opt*` groups
 * resolve. A group with neither prefix gets no subject and fails
 * loudly, rather than being silently skipped. */
static Subject configsubject(const std::string& group) {
  if (0 == group.compare(0, 4, "norm")) {
    return [](const V& e) { return normalizeconfig(get(e, "in")); };
  }
  if (0 == group.compare(0, 3, "opt")) {
    return [](const V& e) { return resolveoptions(get(e, "in")); };
  }
  return nullptr;
}

/* --- graph: resolved/blocked, and the explanation ------------------- */

static Subject graphsubject(const std::string& group) {
  if ("resolve" == group || "blocked" == group) {
    return [](const V& e) { return resolvegraph(get(e, "in")); };
  }
  return nullptr;
}

/* --- the twelve DRIVER sections ------------------------------------- */

/* Every entry carries `in`, and a port needs DOCS.md §4 to run them —
 * the probe catalog, the command vocabulary, and the canonical
 * observable {status, open, log, result}. Corpus files alone are not
 * enough, which is why C2 shipped both together. */
static Subject driversubject(const std::string&) {
  return [](const V& e) { return drive(get(e, "in")); };
}

/* --- json: an escaped surrogate, paired or alone -------------------- */

/* JSON libraries differ on a lone half, so the corpus holds none and the
 * reader is asked here. */
static void surrogates(Tally& t) {
  const std::string face = "\xF0\x9F\x98\x80";
  const std::string lone = "\xEF\xBF\xBD";

  const std::vector<std::pair<std::string, std::string>> cases = {
    { "\\ud83d\\ude00", face },
    { "\\ud83d", lone },
    { "\\ude00", lone },
    { "\\ud83d\\n", lone + "\n" },
    { "\\ud83d\\u0041", lone + "A" },
    { "\\ud83dA", lone + "A" },
    { "\\ud83d\\ud83d\\ude00", lone + face },
    { "\\ud83d\\u00", "refused" },
  };

  for (const auto& [escaped, want] : cases) {
    std::string err;
    V read = parsejson("\"" + escaped + "\"", err);
    const std::string got = read ? asstr(read) : "refused";
    if (want == got) continue;
    t.failures++;
    std::cout << "json: \"" << escaped << "\" is read as " << got
              << ", want " << want << "\n";
  }
}

/* The sections driven by a direct function call. */
static const std::vector<std::string> PURE = {
  "ref", "version", "capability", "resolve", "env", "config", "graph"
};

/* The driver sections, in §15.3's order. Each entry is a command list
 * against a fresh host. */
static const std::vector<std::string> DRIVER = {
  "lifecycle", "order", "point", "export", "depend", "declare",
  "state", "resource", "nest", "trace", "apply", "error"
};

/* EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").
 *
 * `corpusrunsection` already fails on a GROUP with no subject. This
 * closes the level above: a whole SECTION the runner never mentions is
 * a section silently not run, and it would pass a suite that claims all
 * 572 entries. Sixteen of the seventeen earlier ports carry this check;
 * this port shipped without it.
 *
 * It also refuses a corpus with no PLUGIN.version, because that block
 * is what turns on strict entry validation in every runner and a corpus
 * that lost it must not silently downgrade this port's checking. */
static void coverage(Tally& t) {
  const V& spec = corpus();
  V primary = get(spec, "primary");
  V meta = get(spec, "PLUGIN");

  if (!ismap(meta) || 1 != asnum(get(meta, "version"))) {
    t.failures++;
    std::cout << "coverage: corpus PLUGIN.version must be 1\n";
  }

  auto listed = [](const std::vector<std::string>& ns, const std::string& w) {
    return std::find(ns.begin(), ns.end(), w) != ns.end();
  };

  for (const std::string& name : sortedkeys(primary)) {
    if (listed(PURE, name) || listed(DRIVER, name)) continue;
    t.failures++;
    std::cout << "coverage: corpus section no test runs: " << name << "\n";
  }

  for (const auto* list : { &PURE, &DRIVER }) {
    for (const std::string& name : *list) {
      if (has(primary, name)) continue;
      t.failures++;
      std::cout << "coverage: tests name a section the corpus does not have: "
                << name << "\n";
    }
  }

  /* A floor, not a fixture: the corpus grows, and a run that suddenly
   * covers a fraction of it is the failure worth catching. */
  if (400 > t.entries) {
    t.failures++;
    std::cout << "coverage: only " << t.entries
              << " corpus entries ran; the corpus has far more\n";
  }
}

/* --- numbers: the reader's own, which the corpus's whole numbers do
 * not reach. The expected side is a literal the compiler read, so the
 * reader is not its own judge. */

using Number = std::pair<double, std::string>;

static const std::vector<Number> WRITTEN = {
  { 0.1, "0.1" },
  { 1.5, "1.5" },
  { -2.25, "-2.25" },
  { 0.30000000000000004, "0.30000000000000004" },
  { 100, "100" },
  { -0.0, "0" },
  { 0.000001, "0.000001" },
  { 1e-7, "1e-7" },
  { 123456789012345680000.0, "123456789012345680000" },
  { 1e21, "1e+21" },
  { 9007199254740993.0, "9007199254740992" },
  { 5612636093129420800.0, "5612636093129421000" },
  { 1.7976931348623157e308, "1.7976931348623157e+308" },
  { 5e-324, "5e-324" },
};

static const std::vector<Number> READ = {
  { 1.5, "1.5" },
  { 0.1, "0.1" },
  { 100, "1e2" },
  { -2.25, "-2.25" },
  { 0.015, "1.5E-2" },
  { 0.000001, "0.000001" },
  { 1e21, "1000000000000000000000" },
  { 1.2345678901234567e29, "123456789012345678901234567890" },
  { 0.1, "0.1000000000000000055511151231257827" },
  { 5e-324, "4.9406564584124654e-324" },
  { 0, "1e-999" },
};

static const std::vector<std::string> REFUSED = {
  "1.", ".5", "01", "+1", "1e", "1.e2", "-",
};

static void numbers(Tally& t) {
  const char* point = std::getenv("PLUGIN_DECIMAL_POINT");
  const std::string used = std::localeconv()->decimal_point;
  size_t before = t.failures;
  size_t checks = 0;

  /* A locale that did not load would pass for the C one. */
  if (nullptr != point && used != point) {
    t.failures++;
    std::cout << "numbers: the locale's decimal point is '" << used
              << "', and this run asks for '" << point << "'\n";
  }

  for (const Number& want : WRITTEN) {
    checks++;
    std::string got = numstr(want.first);
    if (want.second == got) continue;
    t.failures++;
    std::cout << "numbers: written " << got << ", want " << want.second << "\n";
  }

  for (const Number& want : READ) {
    checks++;
    std::string err;
    V read = parsejson("[" + want.second + "]", err);
    if (read && err.empty() && Kind::List == read->kind &&
        1 == read->items.size() && Kind::Num == read->items[0]->kind &&
        want.first == read->items[0]->num) {
      continue;
    }
    t.failures++;
    std::cout << "numbers: " << want.second << " is read as "
              << (read ? json(read) : "nothing: " + err) << "\n";
  }

  for (const std::string& text : REFUSED) {
    checks++;
    std::string err;
    V read = parsejson("[" + text + "]", err);
    if (!read || !err.empty()) continue;
    t.failures++;
    std::cout << "numbers: " << text << " is read, as " << json(read) << "\n";
  }

  {
    checks++;
    std::string err;
    V read = parsejson("[1e999,-1e999,0.1,1E+2]", err);
    std::string got = read ? json(read) : "nothing: " + err;
    if ("[null,null,0.1,100]" != got) {
      t.failures++;
      std::cout << "numbers: [1e999,-1e999,0.1,1E+2] is written back as "
                << got << "\n";
    }
  }

  if (before == t.failures) {
    std::cout << "cpp: " << checks
              << " number checks pass, where the decimal point is '" << used
              << "'\n";
  }
}

/* --- order: a band of NaN ------------------------------------------- */

struct NanGiven {
  std::string ref;
  double band;
  bool bare = false;
};

static std::string nanjoined(const V& list) {
  std::string out;
  for (size_t i = 0; i < len(list); i++) {
    out += (0 < i ? " " : "") + asstr(at(list, i));
  }
  return out;
}

static std::string nanorder(const std::vector<NanGiven>& given) {
  V bindings = vlist();
  for (const NanGiven& one : given) {
    V b = vmap();
    set(b, "ref", vstr(one.ref));
    set(b, "pos", vnum(static_cast<double>(one.ref[0] - 'a')));
    if (!one.bare) {
      V block = vmap();
      set(block, "band", vnum(one.band));
      set(b, "order", block);
    }
    push(bindings, b);
  }
  return nanjoined(resolveorder(bindings, vnull()));
}

static std::string nanpick(const std::vector<NanGiven>& given) {
  std::vector<Bound> bindings;
  for (const NanGiven& one : given) {
    Bound b;
    b.ref = one.ref;
    b.point = "v";
    b.band = one.band;
    bindings.push_back(b);
  }
  V shadowed = vlist();
  long winner = pointprovider(bindings, false, shadowed);
  return bindings[static_cast<size_t>(winner)].ref + " over " + nanjoined(shadowed);
}

static std::string nanhost(const std::vector<NanGiven>& given, const std::string& last) {
  V cmds = vlist();
  V host = vmap(), points = vmap(), kind = vmap(), ask = vmap();
  set(kind, "kind", vstr("provider"));
  set(points, "v", kind);
  set(host, "do", vstr("host"));
  set(host, "points", points);
  push(cmds, host);
  for (const NanGiven& one : given) {
    V ready = vmap(), options = vmap(), block = vmap();
    set(options, "point", vstr("v"));
    set(options, "value", vstr(std::string(1, static_cast<char>(one.ref[0] - 'a' + 'A'))));
    set(block, "band", vnum(one.band));
    set(ready, "do", vstr("ready"));
    set(ready, "ref", vstr("provider$" + one.ref));
    set(ready, "definition", vstr("provider"));
    set(ready, "options", options);
    set(ready, "order", block);
    push(cmds, ready);
  }
  set(ask, "do", vstr(last));
  set(ask, "point", vstr("v"));
  push(cmds, ask);
  V result = get(drive(cmds), "result");
  Kind tag = result ? result->kind : Kind::Null;
  return Kind::List == tag ? nanjoined(result) : Kind::Str == tag ? result->str : "?";
}

/* JSON cannot state NaN, so the corpus holds no band of it. */
static void nanbands(Tally& t) {
  const double nan = std::nan("");
  const std::vector<NanGiven> first = { { "a", nan }, { "b", 1 }, { "c", 0 } };
  const std::vector<NanGiven> second = { { "a", 1 }, { "b", nan }, { "c", 0 } };
  const std::vector<NanGiven> third = { { "a", nan }, { "b", -1 } };

  const std::vector<std::vector<std::string>> cases = {
    { "order: 1 then NaN", "a b", nanorder({ { "b", 1 }, { "a", nan } }) },
    { "order: NaN then 1", "a b", nanorder({ { "a", nan }, { "b", 1 } }) },
    { "order: NaN twice", "a b", nanorder({ { "b", nan }, { "a", nan } }) },
    { "order: 1, NaN, 0", "b c a", nanorder({ { "a", 1 }, { "b", nan }, { "c", 0 } }) },
    { "order: NaN twice and none", "a b c",
      nanorder({ { "b", nan }, { "c", nan }, { "a", 0, true } }) },
    { "order: NaN then -1", "b a", nanorder({ { "a", nan }, { "b", -1 } }) },
    { "pick: NaN twice", "a over b", nanpick({ { "b", nan }, { "a", nan } }) },
    { "pick: 1, NaN, 2", "b over c a", nanpick({ { "c", 1 }, { "a", nan }, { "b", 2 } }) },
    { "pick: -1 then NaN", "a over b", nanpick({ { "b", -1 }, { "a", nan } }) },
    { "pick: NaN then -1", "a over b", nanpick({ { "a", nan }, { "b", -1 } }) },
    { "host NaN, 1, 0: order", "provider$a provider$c provider$b", nanhost(first, "order") },
    { "host NaN, 1, 0: provider", "B", nanhost(first, "provider") },
    { "host NaN, 1, 0: shadowed", "provider$a provider$c", nanhost(first, "shadowed") },
    { "host 1, NaN, 0: order", "provider$b provider$c provider$a", nanhost(second, "order") },
    { "host 1, NaN, 0: provider", "A", nanhost(second, "provider") },
    { "host 1, NaN, 0: shadowed", "provider$b provider$c", nanhost(second, "shadowed") },
    { "host NaN, -1: order", "provider$b provider$a", nanhost(third, "order") },
    { "host NaN, -1: provider", "A", nanhost(third, "provider") },
    { "host NaN, -1: shadowed", "provider$b", nanhost(third, "shadowed") },
  };
  for (const std::vector<std::string>& c : cases) {
    if (c[1] == c[2]) continue;
    t.failures++;
    std::cout << "nan band: " << c[0] << ": got " << c[2] << ", want " << c[1] << "\n";
  }
}

/* --- capability: a priority JSON cannot state ------------------------ */

struct PriGiven {
  std::string ref;
  int pos;
  double priority;
  bool bare = false;
};

static std::string prirank(const std::vector<PriGiven>& given) {
  V candidates = vlist(), req = vmap();
  for (const PriGiven& one : given) {
    V c = vmap(), provides = vmap();
    set(provides, "name", vstr("s"));
    if (!one.bare) set(provides, "priority", vnum(one.priority));
    set(c, "ref", vstr(one.ref));
    set(c, "pos", vnum(static_cast<double>(one.pos)));
    set(c, "provides", provides);
    push(candidates, c);
  }
  set(req, "name", vstr("s"));
  V ranked = resolvecapability(req, candidates);
  std::string out;
  for (size_t i = 0; i < len(ranked); i++) {
    out += (0 < i ? " " : "") + asstr(get(at(ranked, i), "ref"));
  }
  return out;
}

/* Every step-th priority is NaN, in a list long enough for any sort. The
 * want is worked out here, NaN as 0 and then by place, and the mark is
 * the same sum in every port. */
static std::string prilong(int count, int step) {
  auto key = [step](int i) { return 0 == i % step ? 0 : (i * 13) % 40 - 20; };
  std::vector<PriGiven> given;
  std::vector<int> want;
  for (int i = 0; i < count; i++) {
    given.push_back({ "r" + std::to_string(i), i,
                      0 == i % step ? std::nan("") : static_cast<double>(key(i)) });
    want.push_back(i);
  }
  std::stable_sort(want.begin(), want.end(),
                   [&key](int a, int b) { return key(a) < key(b); });
  std::string refs;
  long mark = 0;
  for (int place = 0; place < count; place++) {
    refs += (0 < place ? " " : "") + ("r" + std::to_string(want[place]));
    mark += static_cast<long>(place + 1) * want[place];
  }
  return (prirank(given) == refs ? "true " : "false ") + std::to_string(mark);
}

/* The corpus holds none of these. */
static void priorities(Tally& t) {
  const double nan = std::nan("");
  const double inf = HUGE_VAL;

  const std::vector<std::vector<std::string>> cases = {
    { "NaN then -1", "b a", prirank({ { "a", 0, nan }, { "b", 1, -1 } }) },
    { "NaN then 1", "a b", prirank({ { "a", 0, nan }, { "b", 1, 1 } }) },
    { "1 then NaN", "b a", prirank({ { "a", 0, 1 }, { "b", 1, nan } }) },
    { "-1 then NaN", "a b", prirank({ { "a", 0, -1 }, { "b", 1, nan } }) },
    { "NaN twice", "a b", prirank({ { "b", 1, nan }, { "a", 0, nan } }) },
    { "NaN and none", "a b", prirank({ { "b", 1, nan }, { "a", 0, 0, true } }) },
    { "none and NaN", "a b", prirank({ { "b", 1, 0, true }, { "a", 0, nan } }) },
    { "1, NaN, -1", "c b a", prirank({ { "a", 0, 1 }, { "b", 1, nan }, { "c", 2, -1 } }) },
    { "infinite then 1e308", "b a", prirank({ { "a", 0, inf }, { "b", 1, 1e308 } }) },
    { "1e308 then infinite", "a b", prirank({ { "a", 0, 1e308 }, { "b", 1, inf } }) },
    { "-1e308 then -infinite", "b a", prirank({ { "a", 0, -1e308 }, { "b", 1, -inf } }) },
    { "-infinite then -1e308", "a b", prirank({ { "a", 0, -inf }, { "b", 1, -1e308 } }) },
    { "infinite twice", "a b", prirank({ { "b", 1, inf }, { "a", 0, inf } }) },
    { "-infinite twice", "a b", prirank({ { "b", 1, -inf }, { "a", 0, -inf } }) },
    { "infinite then -infinite", "b a", prirank({ { "a", 0, inf }, { "b", 1, -inf } }) },
    { "-infinite then infinite", "a b", prirank({ { "a", 0, -inf }, { "b", 1, inf } }) },
    { "0 then -0", "a b", prirank({ { "b", 1, -0.0 }, { "a", 0, 0 } }) },
    { "-0 then 0", "a b", prirank({ { "b", 1, 0 }, { "a", 0, -0.0 } }) },
    { "-0 among fractions", "d b c a",
      prirank({ { "a", 0, 0.5 }, { "b", 1, -0.0 }, { "c", 2, 0 }, { "d", 3, -0.5 } }) },
    { "96, every third NaN", "true 250013", prilong(96, 3) },
    { "40, every third NaN", "true 14902", prilong(40, 3) },
    { "128, every second NaN", "true 563670", prilong(128, 2) },
    { "200, every fifth NaN", "true 2007400", prilong(200, 5) },
  };
  for (const std::vector<std::string>& c : cases) {
    if (c[1] == c[2]) continue;
    t.failures++;
    std::cout << "priority: " << c[0] << ": got " << c[2] << ", want " << c[1] << "\n";
  }
}

/* --- a number in a message ------------------------------------------- */

/* The corpus cannot state NaN, an infinity or negative zero. Each of
 * these is tried with its sign turned too. */
static const std::vector<Number> SHOWN = {
  { NAN, "null" },
  { INFINITY, "null" },
  { 0, "0" },
  { 9007199254740992.0, "9007199254740992" },
  { 9007199254740994.0, "9007199254740994" },
  { 9223372036854775808.0, "9223372036854776000" },
  { 18446744073709551616.0, "18446744073709552000" },
  { 1e21, "1e+21" },
  { 1e-7, "1e-7" },
  { 5e-324, "5e-324" },
  { 1.7976931348623157e308, "1.7976931348623157e+308" },
  { 1e20, "100000000000000000000" },
  { 1e300, "1e+300" },
  { 1e-6, "0.000001" },
  { 0.30000000000000004, "0.30000000000000004" },
  { 1.5, "1.5" },
  { 100, "100" },
  { 123456789012345680000.0, "123456789012345680000" },
  { 1e16, "10000000000000000" },
  { 999999999999999900000.0, "999999999999999900000" },
  { 1e22, "1e+22" },
  { 1e23, "1e+23" },
  { 1.5e-10, "1.5e-10" },
  { 4.35, "4.35" },
  { 0.000001234, "0.000001234" },
  { 1.2345e-7, "1.2345e-7" },
  { 1.5e-323, "1.5e-323" },
  { 2.2250738585072014e-308, "2.2250738585072014e-308" },
  { 0.1, "0.1" },
  { 1.0 / 3.0, "0.3333333333333333" },
  { 5e-7, "5e-7" },
  { 12345.678, "12345.678" },
};

/* The message resolveoptions refuses a $MERGE directive with. */
static std::string unmerged(const V& directive) {
  V merge = vmap(), shape = vmap(), input = vmap();
  set(merge, "$MERGE", directive);
  set(shape, "m", merge);
  set(input, "ref", vstr("r"));
  set(input, "shape", shape);
  try {
    resolveoptions(input);
    return "no error";
  }
  catch (const PluginError& raised) {
    return raised.message;
  }
  catch (const std::exception& other) {
    return std::string("raised ") + other.what();
  }
}

static void shown(Tally& t, const V& given, const std::string& want) {
  std::string got = json(given);
  if (want != got) {
    t.failures++;
    std::cout << "number: " << want << " is written as " << got << "\n";
  }
  got = formaterror("x", "t", details1("match", given));
  if ("plugin/x: t [match=" + want + "]" != got) {
    t.failures++;
    std::cout << "number: " << want << " in a detail: " << got << "\n";
  }
  got = unmerged(given);
  if (0 != got.rfind("plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + want + " [", 0)) {
    t.failures++;
    std::cout << "number: " << want << " in a message: " << got << "\n";
  }
}

static void shownnumber(Tally& t, double given, const std::string& want) {
  V deep = vmap();
  shown(t, vnum(given), want);
  set(deep, "deep", vnum(given));
  std::string got = unmerged(deep);
  if ("no error" != got &&
      0 != got.rfind("plugin/plugin_shape_invalid: invalid $MERGE deep at m: " + want + " [", 0)) {
    t.failures++;
    std::cout << "number: " << want << " as a depth: " << got << "\n";
  }
}

static void shownnumbers(Tally& t) {
  for (const Number& one : SHOWN) {
    bool bare = "null" == one.second || "0" == one.second;
    shownnumber(t, one.first, one.second);
    shownnumber(t, -one.first, bare ? one.second : "-" + one.second);
  }

  V inside = vlist(), held = vmap(), deeper = vlist();
  for (double part : { 1e300, -1e300, 2.0, 0.5, -0.0, static_cast<double>(NAN) }) {
    push(inside, vnum(part));
  }
  push(deeper, vnum(INFINITY));
  push(deeper, vnum(9007199254740992.0));
  set(held, "b", vnum(-0.0));
  set(held, "a", deeper);
  push(inside, held);
  shown(t, inside, "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]");
}

int main() {
  Tally t;

  /* Only the run that asks for a locale takes one: a program starts in
   * the C locale, and the first run is that. */
  if (nullptr != std::getenv("PLUGIN_DECIMAL_POINT")) std::setlocale(LC_ALL, "");

  corpusrunsection(t, "ref", refsubject);
  corpusrunsection(t, "version", versionsubject);
  corpusrunsection(t, "capability", capabilitysubject);
  corpusrunsection(t, "resolve", resolvesubject);
  corpusrunsection(t, "env", envsubject);
  corpusrunsection(t, "config", configsubject);
  corpusrunsection(t, "graph", graphsubject);
  surrogates(t);

  for (const std::string& name : DRIVER) {
    corpusrunsection(t, name, driversubject);
  }

  coverage(t);
  numbers(t);
  nanbands(t);
  priorities(t);
  shownnumbers(t);

  if (0 == t.entries) {
    std::cout << "cpp: no corpus entries ran\n";
    return 1;
  }
  if (0 < t.failures) {
    std::cout << "\ncpp: " << t.failures << " failure(s) of " << t.entries
              << " entries\n";
    return 1;
  }
  std::cout << "cpp: " << t.entries << " corpus entries, all pass\n";
  return 0;
}
