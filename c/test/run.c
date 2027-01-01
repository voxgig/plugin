/* The c port's test runner.
 *
 * NO TEST FRAMEWORK (§16): a `main` that counts. It reports the entry
 * count as well as the pass, because "all pass" over zero entries is
 * the failure doc/plan/handover.md §4 warns about.
 */

#include <locale.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "corpus.h"
#include "../src/ref.h"
#include "../src/version.h"
#include "../src/capability.h"
#include "../src/resolve.h"
#include "../src/env.h"
#include "../src/config.h"
#include "../src/graph.h"
#include "../src/order.h"
#include "../src/point.h"
#include "driver.h"

/* --- ref: the four pure functions ----------------------------------- */

static Value *sub_checkname(Value *e, void *ctx) {
  (void)ctx;
  return vbool(checkname(vget(e, "in")));
}

static Value *sub_checktag(Value *e, void *ctx) {
  (void)ctx;
  return vbool(checktag(vget(e, "in")));
}

static Value *sub_parseref(Value *e, void *ctx) {
  (void)ctx;
  return parseref(vget(e, "in"));
}

static Value *sub_formatref(Value *e, void *ctx) {
  (void)ctx;
  Value *args = vget(e, "args");
  return vstr(formatref(vat(args, 0), vat(args, 1)));
}

static Value *sub_canonref(Value *e, void *ctx) {
  (void)ctx;
  return vstr(canonref(vget(e, "in")));
}

/* §15.3's `ref` section, group by group. EVERY group must have a
 * subject: a group the runner does not know is a group silently not
 * run, which is worse than a failure. */
static Subject ref_subject(const char *group) {
  if (0 == strcmp(group, "name")) return sub_checkname;
  if (0 == strcmp(group, "bound")) return sub_checkname;
  if (0 == strcmp(group, "tag")) return sub_checktag;
  if (0 == strcmp(group, "boundtag")) return sub_checktag;
  if (0 == strcmp(group, "parse")) return sub_parseref;
  if (0 == strcmp(group, "parsebad")) return sub_parseref;
  if (0 == strcmp(group, "format")) return sub_formatref;
  if (0 == strcmp(group, "formatbad")) return sub_formatref;
  if (0 == strcmp(group, "canon")) return sub_canonref;
  return NULL;
}

/* --- version: the range grammar and the one predicate --------------- */

static Value *sub_parserange(Value *e, void *ctx) {
  (void)ctx;
  return parserange(vget(e, "in"));
}

static Value *sub_satisfies(Value *e, void *ctx) {
  (void)ctx;
  Value *in = vget(e, "in");
  return vbool(satisfies(vget(in, "version"), vget(in, "range")));
}

static Subject version_subject(const char *group) {
  if (0 == strcmp(group, "range")) return sub_parserange;
  if (0 == strcmp(group, "rangebad")) return sub_parserange;
  if (0 == strcmp(group, "satisfies")) return sub_satisfies;
  return NULL;
}

/* --- capability: matching and the total rank ------------------------ */

static Value *sub_resolvecapability(Value *e, void *ctx) {
  (void)ctx;
  Value *in = vget(e, "in");
  return resolvecapability(vget(in, "req"), vget(in, "candidates"));
}

static Subject capability_subject(const char *group) {
  if (0 == strcmp(group, "match")) return sub_resolvecapability;
  if (0 == strcmp(group, "nested")) return sub_resolvecapability;
  if (0 == strcmp(group, "rank")) return sub_resolvecapability;
  return NULL;
}

/* --- resolve: name to candidate module ids -------------------------- */

static Value *sub_candidates(Value *e, void *ctx) {
  (void)ctx;
  Value *in = vget(e, "in");
  return resolvecandidates(vget(in, "name"), vget(in, "sources"));
}

static Value *sub_from(Value *e, void *ctx) {
  (void)ctx;
  return resolvefrom(vget(e, "in"));
}

static Subject resolve_subject(const char *group) {
  if (0 == strcmp(group, "candidates")) return sub_candidates;
  if (0 == strcmp(group, "from")) return sub_from;
  return NULL;
}

/* --- env: the lossy encoding, and its collision --------------------- */

static Value *sub_applyenv(Value *e, void *ctx) {
  (void)ctx;
  return applyenv(vget(e, "in"));
}

static Subject env_subject(const char *group) {
  (void)group;
  /* Every group in `env` is one call: the section is a single pure
   * function over the whole input. */
  return sub_applyenv;
}

/* --- config: normalization and the ten-level ladder ------------------ */

static Value *sub_normalizeconfig(Value *e, void *ctx) {
  (void)ctx;
  return normalizeconfig(vget(e, "in"));
}

static Value *sub_resolveoptions(Value *e, void *ctx) {
  (void)ctx;
  return resolveoptions(vget(e, "in"));
}

/* The prefix IS the dispatch: `norm*` groups normalize, `opt*` groups
 * resolve. A group with neither prefix gets no subject and fails
 * loudly, rather than being silently skipped. */
static Subject config_subject(const char *group) {
  if (0 == strncmp(group, "norm", 4)) return sub_normalizeconfig;
  if (0 == strncmp(group, "opt", 3)) return sub_resolveoptions;
  return NULL;
}

/* --- graph: resolved/blocked, and the explanation ------------------- */

static Value *sub_resolvegraph(Value *e, void *ctx) {
  (void)ctx;
  return resolvegraph(vget(e, "in"));
}

static Subject graph_subject(const char *group) {
  if (0 == strcmp(group, "resolve")) return sub_resolvegraph;
  if (0 == strcmp(group, "blocked")) return sub_resolvegraph;
  return NULL;
}

/* --- the twelve DRIVER sections ------------------------------------- */

/* Every entry carries `in`, and a port needs DOCS.md §4 to run them —
 * the probe catalog, the command vocabulary, and the canonical
 * observable {status, open, log, result}. Corpus files alone are not
 * enough, which is why C2 shipped both together. */
static Value *sub_drive(Value *e, void *ctx) {
  (void)ctx;
  return drive(vget(e, "in"));
}

static Subject driver_subject(const char *group) {
  (void)group;
  return sub_drive;
}

/* Dispatch a whole section, failing loudly on a group with no subject:
 * a group the runner does not know is a group silently not run. */
static void run_section(Tally *t, const char *section,
                        Subject (*lookup)(const char *)) {
  Value *groups = corpus_section(section);
  const char **names;
  size_t n = vsortedkeys(groups, &names);
  for (size_t i = 0; i < n; i++) {
    Subject s = lookup(names[i]);
    if (NULL == s) {
      t->failures++;
      printf("%s/%s: no subject for this group\n", section, names[i]);
      continue;
    }
    corpus_run_group(t, section, names[i], vget(groups, names[i]), s, NULL);
  }
}

static void run_ref(Tally *t) {
  Value *groups = corpus_section("ref");
  const char **names;
  size_t n = vsortedkeys(groups, &names);
  for (size_t i = 0; i < n; i++) {
    Subject s = ref_subject(names[i]);
    if (NULL == s) {
      t->failures++;
      printf("ref/%s: no subject for this group\n", names[i]);
      continue;
    }
    corpus_run_group(t, "ref", names[i], vget(groups, names[i]), s, NULL);
  }
}

/* --- json: an escaped surrogate, paired or alone -------------------- */

/* JSON libraries differ on a lone half, so the corpus holds none and the
 * reader is asked here. */
static void surrogates(Tally *t) {
  static const char *CASES[][2] = {
    { "\\ud83d\\ude00", "\xF0\x9F\x98\x80" },
    { "\\ud83d", "\xEF\xBF\xBD" },
    { "\\ude00", "\xEF\xBF\xBD" },
    { "\\ud83d\\n", "\xEF\xBF\xBD\n" },
    { "\\ud83d\\u0041", "\xEF\xBF\xBD" "A" },
    { "\\ud83dA", "\xEF\xBF\xBD" "A" },
    { "\\ud83d\\ud83d\\ude00", "\xEF\xBF\xBD\xF0\x9F\x98\x80" },
    { "\\ud83d\\u00", "refused" },
  };

  for (size_t i = 0; i < sizeof(CASES) / sizeof(CASES[0]); i++) {
    char text[32];
    const char *err = NULL;
    snprintf(text, sizeof(text), "\"%s\"", CASES[i][0]);
    Value *read = vparse(text, &err);
    const char *got = NULL == read ? "refused" : vasstr(read);
    if (0 == strcmp(CASES[i][1], got)) continue;
    t->failures++;
    printf("json: %s is read as %s, want %s\n", text, got, CASES[i][1]);
  }
}

/* The sections driven by a direct function call. */
static const char *PURE[] = {
  "ref", "version", "capability", "resolve", "env", "config", "graph", NULL
};

/* The driver sections, in §15.3's order. Each entry is a command list
 * against a fresh host. */
static const char *DRIVER[] = {
  "lifecycle", "order", "point", "export", "depend", "declare",
  "state", "resource", "nest", "trace", "apply", "error", NULL
};

static bool listed(const char **names, const char *want) {
  for (int i = 0; NULL != names[i]; i++) {
    if (0 == strcmp(names[i], want)) return true;
  }
  return false;
}

/* EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").
 *
 * `run_section` already fails on a GROUP with no subject. This closes
 * the level above: a whole SECTION the runner never mentions is a
 * section silently not run, and it would pass a suite that claims all
 * 572 entries. The `go`, `python` and `ruby` ports carry the same check
 * in the same words; sixteen of the seventeen earlier ports have it,
 * and this port shipped without it.
 *
 * It also refuses a corpus with no PLUGIN.version, because that block
 * is what turns on strict entry validation in every runner and a corpus
 * that lost it must not silently downgrade this port's checking. */
static void coverage(Tally *t) {
  Value *spec = corpus();
  Value *primary = vget(spec, "primary");
  Value *meta = vget(spec, "PLUGIN");

  if (NULL == meta || 1 != vasnum(vget(meta, "version"))) {
    t->failures++;
    printf("coverage: corpus PLUGIN.version must be 1\n");
  }

  const char **names;
  size_t n = vsortedkeys(primary, &names);
  for (size_t i = 0; i < n; i++) {
    if (listed(PURE, names[i]) || listed(DRIVER, names[i])) continue;
    t->failures++;
    printf("coverage: corpus section no test runs: %s\n", names[i]);
  }

  const char **lists[] = { PURE, DRIVER };
  for (int l = 0; l < 2; l++) {
    for (int i = 0; NULL != lists[l][i]; i++) {
      if (vhas(primary, lists[l][i])) continue;
      t->failures++;
      printf("coverage: tests name a section the corpus does not have: %s\n",
             lists[l][i]);
    }
  }

  /* A floor, not a fixture: the corpus grows, and a run that suddenly
   * covers a fraction of it is the failure worth catching. */
  if (400 > t->entries) {
    t->failures++;
    printf("coverage: only %zu corpus entries ran; the corpus has far more\n",
           t->entries);
  }
}

/* --- numbers: the reader's own, which the corpus's whole numbers do
 * not reach. The expected side is a literal the compiler read, so the
 * reader is not its own judge. */

typedef struct {
  double num;
  const char *text;
} Number;

static const Number WRITTEN[] = {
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

static const Number READ[] = {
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

static const char *REFUSED[] = { "1.", ".5", "01", "+1", "1e", "1.e2", "-" };

static void numbers(Tally *t) {
  const char *point = getenv("PLUGIN_DECIMAL_POINT");
  const char *used = localeconv()->decimal_point;
  size_t before = t->failures;
  size_t checks = 0;
  char doc[96];

  /* A locale that did not load would pass for the C one. */
  if (NULL != point && 0 != strcmp(point, used)) {
    t->failures++;
    printf("numbers: the locale's decimal point is '%s', and this run asks for '%s'\n",
           used, point);
  }

  for (size_t i = 0; i < sizeof(WRITTEN) / sizeof(WRITTEN[0]); i++, checks++) {
    const char *got = vnumstr(WRITTEN[i].num);
    if (0 == strcmp(WRITTEN[i].text, got)) continue;
    t->failures++;
    printf("numbers: written %s, want %s\n", got, WRITTEN[i].text);
  }

  for (size_t i = 0; i < sizeof(READ) / sizeof(READ[0]); i++, checks++) {
    const char *err = NULL;
    snprintf(doc, sizeof(doc), "[%s]", READ[i].text);
    Value *read = vparse(doc, &err);
    if (NULL != read && NULL == err && VLIST == read->kind && 1 == read->len &&
        VNUM == read->items[0]->kind && READ[i].num == read->items[0]->num) {
      continue;
    }
    t->failures++;
    printf("numbers: %s is read as %s%s\n", READ[i].text,
           NULL == read ? "nothing: " : vjson(read), NULL == err ? "" : err);
  }

  for (size_t i = 0; i < sizeof(REFUSED) / sizeof(REFUSED[0]); i++, checks++) {
    const char *err = NULL;
    snprintf(doc, sizeof(doc), "[%s]", REFUSED[i]);
    Value *read = vparse(doc, &err);
    if (NULL == read || NULL != err) continue;
    t->failures++;
    printf("numbers: %s is read, as %s\n", REFUSED[i], vjson(read));
  }

  {
    const char *err = NULL;
    const char *got = vjson(vparse("[1e999,-1e999,0.1,1E+2]", &err));
    checks++;
    if (0 != strcmp("[null,null,0.1,100]", got)) {
      t->failures++;
      printf("numbers: [1e999,-1e999,0.1,1E+2] is written back as %s\n", got);
    }
  }

  if (before == t->failures) {
    printf("c: %zu number checks pass, where the decimal point is '%s'\n",
           checks, used);
  }
}

/* --- order: a band of NaN ------------------------------------------- */

/* JSON cannot state NaN, so the corpus holds no band of it. */
typedef struct NanGiven { const char *ref; double band; bool bare; } NanGiven;

typedef struct NanCase {
  const char *name;
  const char *want;
  const char *run;
  NanGiven given[3];
} NanCase;

#define NAN_FIRST { { "a", NAN, false }, { "b", 1, false }, { "c", 0, false } }
#define NAN_SECOND { { "a", 1, false }, { "b", NAN, false }, { "c", 0, false } }
#define NAN_THIRD { { "a", NAN, false }, { "b", -1, false }, { NULL, 0, false } }

static const NanCase NANCASES[] = {
  { "order: 1 then NaN", "a b", "pure",
    { { "b", 1, false }, { "a", NAN, false }, { NULL, 0, false } } },
  { "order: NaN twice", "a b", "pure",
    { { "b", NAN, false }, { "a", NAN, false }, { NULL, 0, false } } },
  { "order: 1, NaN, 0", "b c a", "pure",
    { { "a", 1, false }, { "b", NAN, false }, { "c", 0, false } } },
  { "order: NaN twice and none", "a b c", "pure",
    { { "b", NAN, false }, { "c", NAN, false }, { "a", 0, true } } },
  { "order: NaN then -1", "b a", "pure",
    { { "a", NAN, false }, { "b", -1, false }, { NULL, 0, false } } },
  { "order: NaN then 1", "a b", "pure",
    { { "a", NAN, false }, { "b", 1, false }, { NULL, 0, false } } },
  { "pick: NaN then -1", "a over b", "pick",
    { { "a", NAN, false }, { "b", -1, false }, { NULL, 0, false } } },
  { "pick: NaN twice", "a over b", "pick",
    { { "b", NAN, false }, { "a", NAN, false }, { NULL, 0, false } } },
  { "pick: 1, NaN, 2", "b over c a", "pick",
    { { "c", 1, false }, { "a", NAN, false }, { "b", 2, false } } },
  { "pick: -1 then NaN", "a over b", "pick",
    { { "b", -1, false }, { "a", NAN, false }, { NULL, 0, false } } },
  { "host NaN, 1, 0: order", "provider$a provider$c provider$b", "order", NAN_FIRST },
  { "host NaN, 1, 0: provider", "B", "provider", NAN_FIRST },
  { "host NaN, 1, 0: shadowed", "provider$a provider$c", "shadowed", NAN_FIRST },
  { "host 1, NaN, 0: order", "provider$b provider$c provider$a", "order", NAN_SECOND },
  { "host 1, NaN, 0: provider", "A", "provider", NAN_SECOND },
  { "host 1, NaN, 0: shadowed", "provider$b provider$c", "shadowed", NAN_SECOND },
  { "host NaN, -1: order", "provider$b provider$a", "order", NAN_THIRD },
  { "host NaN, -1: provider", "A", "provider", NAN_THIRD },
  { "host NaN, -1: shadowed", "provider$b", "shadowed", NAN_THIRD },
};

static const char *nanjoined(Value *list) {
  static char out[128];
  out[0] = 0;
  for (size_t i = 0; i < vlen(list); i++) {
    if (0 < i) strcat(out, " ");
    strcat(out, vasstr(vat(list, i)));
  }
  return out;
}

static const char *nanorder(const NanGiven *given) {
  Value *bindings = vlist();
  for (size_t i = 0; i < 3 && NULL != given[i].ref; i++) {
    Value *b = vmap();
    vset(b, "ref", vstr(given[i].ref));
    vset(b, "pos", vnum((double)(given[i].ref[0] - 'a')));
    if (!given[i].bare) {
      Value *block = vmap();
      vset(block, "band", vnum(given[i].band));
      vset(b, "order", block);
    }
    vpush(bindings, b);
  }
  return nanjoined(resolveorder(bindings, vnull()));
}

static const char *nanpick(const NanGiven *given) {
  static char out[160];
  Bound bounds[3];
  Bound *list[3];
  size_t n = 0;
  for (; n < 3 && NULL != given[n].ref; n++) {
    memset(&bounds[n], 0, sizeof(Bound));
    bounds[n].ref = given[n].ref;
    bounds[n].point = "v";
    bounds[n].band = given[n].band;
    list[n] = &bounds[n];
  }
  Value *shadowed = NULL;
  Bound *winner = point_provider(list, n, false, &shadowed);
  snprintf(out, sizeof(out), "%s over %s", winner->ref, nanjoined(shadowed));
  return out;
}

static const char *nanhost(const NanGiven *given, const char *last) {
  Value *cmds = vlist();
  Value *host = vmap(), *points = vmap(), *kind = vmap(), *ask = vmap();
  vset(kind, "kind", vstr("provider"));
  vset(points, "v", kind);
  vset(host, "do", vstr("host"));
  vset(host, "points", points);
  vpush(cmds, host);
  for (size_t i = 0; i < 3 && NULL != given[i].ref; i++) {
    char ref[16];
    char value[2] = { (char)(given[i].ref[0] - 'a' + 'A'), 0 };
    Value *ready = vmap(), *options = vmap(), *block = vmap();
    snprintf(ref, sizeof(ref), "provider$%s", given[i].ref);
    vset(options, "point", vstr("v"));
    vset(options, "value", vstr(value));
    vset(block, "band", vnum(given[i].band));
    vset(ready, "do", vstr("ready"));
    vset(ready, "ref", vstr(ref));
    vset(ready, "definition", vstr("provider"));
    vset(ready, "options", options);
    vset(ready, "order", block);
    vpush(cmds, ready);
  }
  vset(ask, "do", vstr(last));
  vset(ask, "point", vstr("v"));
  vpush(cmds, ask);
  Value *result = vget(drive(cmds), "result");
  VKind tag = NULL == result ? VNULL : result->kind;
  return VLIST == tag ? nanjoined(result) : VSTR == tag ? result->str : "?";
}

static void nanbands(Tally *t) {
  for (size_t i = 0; i < sizeof(NANCASES) / sizeof(NANCASES[0]); i++) {
    const NanCase *c = &NANCASES[i];
    const char *got = 0 == strcmp("pure", c->run) ? nanorder(c->given)
                    : 0 == strcmp("pick", c->run) ? nanpick(c->given)
                    : nanhost(c->given, c->run);
    if (0 == strcmp(c->want, got)) continue;
    t->failures++;
    printf("nan band: %s: got %s, want %s\n", c->name, got, c->want);
  }
}

/* --- capability: a priority JSON cannot state ------------------------ */

/* The corpus holds none of these. */
typedef struct PriGiven { const char *ref; int pos; double priority; bool bare; } PriGiven;

typedef struct PriCase {
  const char *name;
  const char *want;
  PriGiven given[4];
} PriCase;

#define PRI_END { NULL, 0, 0, false }

static const PriCase PRICASES[] = {
  { "NaN then -1", "b a", { { "a", 0, NAN, false }, { "b", 1, -1, false }, PRI_END, PRI_END } },
  { "NaN then 1", "a b", { { "a", 0, NAN, false }, { "b", 1, 1, false }, PRI_END, PRI_END } },
  { "1 then NaN", "b a", { { "a", 0, 1, false }, { "b", 1, NAN, false }, PRI_END, PRI_END } },
  { "-1 then NaN", "a b", { { "a", 0, -1, false }, { "b", 1, NAN, false }, PRI_END, PRI_END } },
  { "NaN twice", "a b", { { "b", 1, NAN, false }, { "a", 0, NAN, false }, PRI_END, PRI_END } },
  { "NaN and none", "a b", { { "b", 1, NAN, false }, { "a", 0, 0, true }, PRI_END, PRI_END } },
  { "none and NaN", "a b", { { "b", 1, 0, true }, { "a", 0, NAN, false }, PRI_END, PRI_END } },
  { "1, NaN, -1", "c b a",
    { { "a", 0, 1, false }, { "b", 1, NAN, false }, { "c", 2, -1, false }, PRI_END } },
  { "infinite then 1e308", "b a",
    { { "a", 0, INFINITY, false }, { "b", 1, 1e308, false }, PRI_END, PRI_END } },
  { "1e308 then infinite", "a b",
    { { "a", 0, 1e308, false }, { "b", 1, INFINITY, false }, PRI_END, PRI_END } },
  { "-1e308 then -infinite", "b a",
    { { "a", 0, -1e308, false }, { "b", 1, -INFINITY, false }, PRI_END, PRI_END } },
  { "-infinite then -1e308", "a b",
    { { "a", 0, -INFINITY, false }, { "b", 1, -1e308, false }, PRI_END, PRI_END } },
  { "infinite twice", "a b",
    { { "b", 1, INFINITY, false }, { "a", 0, INFINITY, false }, PRI_END, PRI_END } },
  { "-infinite twice", "a b",
    { { "b", 1, -INFINITY, false }, { "a", 0, -INFINITY, false }, PRI_END, PRI_END } },
  { "infinite then -infinite", "b a",
    { { "a", 0, INFINITY, false }, { "b", 1, -INFINITY, false }, PRI_END, PRI_END } },
  { "-infinite then infinite", "a b",
    { { "a", 0, -INFINITY, false }, { "b", 1, INFINITY, false }, PRI_END, PRI_END } },
  { "0 then -0", "a b", { { "b", 1, -0.0, false }, { "a", 0, 0, false }, PRI_END, PRI_END } },
  { "-0 then 0", "a b", { { "b", 1, 0, false }, { "a", 0, -0.0, false }, PRI_END, PRI_END } },
  { "-0 among fractions", "d b c a",
    { { "a", 0, 0.5, false }, { "b", 1, -0.0, false }, { "c", 2, 0, false },
      { "d", 3, -0.5, false } } },
};

static Value *prirank(const PriGiven *given, size_t n) {
  Value *candidates = vlist(), *req = vmap();
  for (size_t i = 0; i < n && NULL != given[i].ref; i++) {
    Value *c = vmap(), *provides = vmap();
    vset(provides, "name", vstr("s"));
    if (!given[i].bare) vset(provides, "priority", vnum(given[i].priority));
    vset(c, "ref", vstr(given[i].ref));
    vset(c, "pos", vnum((double)given[i].pos));
    vset(c, "provides", provides);
    vpush(candidates, c);
  }
  vset(req, "name", vstr("s"));
  return resolvecapability(req, candidates);
}

static const char *prijoined(Value *ranked) {
  static char out[64];
  out[0] = 0;
  for (size_t i = 0; i < vlen(ranked) && i < 8; i++) {
    const char *ref = vasstr(vget(vat(ranked, i), "ref"));
    if (0 < i) strcat(out, " ");
    strncat(out, NULL == ref ? "?" : ref, 4);
  }
  return out;
}

typedef struct PriLong { int count; int step; long mark; } PriLong;

static const PriLong PRILONGS[] = {
  { 96, 3, 250013 }, { 40, 3, 14902 }, { 128, 2, 563670 }, { 200, 5, 2007400 },
};

static int prikey(int i, int step) {
  return 0 == i % step ? 0 : (i * 13) % 40 - 20;
}

/* Every step-th priority is NaN, in a list long enough for any sort. The
 * want is worked out here, NaN as 0 and then by place, and the mark is
 * the same sum in every port. */
static void prilong(Tally *t, const PriLong *c) {
  enum { MOST = 200 };
  static char names[MOST][8];
  static PriGiven given[MOST];
  int want[MOST];
  int n = c->count < MOST ? c->count : MOST;

  for (int i = 0; i < n; i++) {
    snprintf(names[i], sizeof(names[i]), "r%d", i);
    given[i].ref = names[i];
    given[i].pos = i;
    given[i].priority = 0 == i % c->step ? NAN : (double)prikey(i, c->step);
    given[i].bare = false;
    want[i] = i;
  }
  for (int i = 1; i < n; i++) {
    int one = want[i], at = i;
    while (0 < at && prikey(want[at - 1], c->step) > prikey(one, c->step)) {
      want[at] = want[at - 1];
      at--;
    }
    want[at] = one;
  }

  Value *ranked = prirank(given, (size_t)n);
  bool same = (size_t)n == vlen(ranked);
  long mark = 0;
  for (int place = 0; place < n; place++) {
    const char *ref = same ? vasstr(vget(vat(ranked, (size_t)place), "ref")) : NULL;
    if (NULL == ref || 0 != strcmp(names[want[place]], ref)) same = false;
    mark += (long)(place + 1) * want[place];
  }
  if (same && c->mark == mark) return;
  t->failures++;
  printf("priority: %d, every %d NaN: got %s %ld, want true %ld\n",
         c->count, c->step, same ? "true" : "false", mark, c->mark);
}

static void priorities(Tally *t) {
  for (size_t i = 0; i < sizeof(PRICASES) / sizeof(PRICASES[0]); i++) {
    const PriCase *c = &PRICASES[i];
    const char *got = prijoined(prirank(c->given, 4));
    if (0 == strcmp(c->want, got)) continue;
    t->failures++;
    printf("priority: %s: got %s, want %s\n", c->name, got, c->want);
  }
  for (size_t i = 0; i < sizeof(PRILONGS) / sizeof(PRILONGS[0]); i++) {
    prilong(t, &PRILONGS[i]);
  }
}

/* --- a number in a message ------------------------------------------ */

/* The corpus cannot state NaN, an infinity or negative zero. Each of
 * these is tried with its sign turned too. */
static const Number SHOWN[] = {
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
static const char *unmerged(Value *directive) {
  Value *merge = vmap(), *shape = vmap(), *input = vmap();
  CatchFrame frame;
  vset(merge, "$MERGE", directive);
  vset(shape, "m", merge);
  vset(input, "ref", vstr("r"));
  vset(input, "shape", shape);
  if (0 == PLUGIN_TRY(&frame)) {
    resolveoptions(input);
    PLUGIN_END(&frame);
    return "no error";
  }
  return plugin_caught()->message;
}

static void shown(Tally *t, Value *given, const char *want) {
  char head[256];
  const char *got = vjson(given);
  if (0 != strcmp(want, got)) {
    t->failures++;
    printf("number: %s is written as %s\n", want, got);
  }
  snprintf(head, sizeof(head), "plugin/x: t [match=%s]", want);
  got = format_error("x", "t", details1("match", given));
  if (0 != strcmp(head, got)) {
    t->failures++;
    printf("number: %s in a detail: %s\n", want, got);
  }
  snprintf(head, sizeof(head), "plugin/plugin_shape_invalid: invalid $MERGE directive at m: %s [",
           want);
  got = unmerged(given);
  if (0 != strncmp(head, got, strlen(head))) {
    t->failures++;
    printf("number: %s in a message: %s\n", want, got);
  }
}

static void shownnumber(Tally *t, double given, const char *want) {
  char head[256];
  Value *deep = vmap();
  const char *got;
  shown(t, vnum(given), want);
  vset(deep, "deep", vnum(given));
  snprintf(head, sizeof(head), "plugin/plugin_shape_invalid: invalid $MERGE deep at m: %s [", want);
  got = unmerged(deep);
  if (0 != strcmp("no error", got) && 0 != strncmp(head, got, strlen(head))) {
    t->failures++;
    printf("number: %s as a depth: %s\n", want, got);
  }
}

static void shownnumbers(Tally *t) {
  char signedtext[64];
  Value *inside = vlist(), *held = vmap(), *deeper = vlist();
  const double parts[] = { 1e300, -1e300, 2, 0.5, -0.0, NAN };

  for (size_t i = 0; i < sizeof(SHOWN) / sizeof(SHOWN[0]); i++) {
    const char *text = SHOWN[i].text;
    bool bare = 0 == strcmp("null", text) || 0 == strcmp("0", text);
    snprintf(signedtext, sizeof(signedtext), "%s%s", bare ? "" : "-", text);
    shownnumber(t, SHOWN[i].num, text);
    shownnumber(t, -SHOWN[i].num, signedtext);
  }

  for (size_t i = 0; i < sizeof(parts) / sizeof(parts[0]); i++) vpush(inside, vnum(parts[i]));
  vpush(deeper, vnum(INFINITY));
  vpush(deeper, vnum(9007199254740992.0));
  vset(held, "b", vnum(-0.0));
  vset(held, "a", deeper);
  vpush(inside, held);
  shown(t, inside, "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[null,9007199254740992],\"b\":0}]");
}

int main(void) {
  Tally t = { 0, 0 };

  /* Only the run that asks for a locale takes one: a program starts in
   * the C locale, and the first run is that. */
  if (NULL != getenv("PLUGIN_DECIMAL_POINT")) setlocale(LC_ALL, "");

  run_ref(&t);
  run_section(&t, "version", version_subject);
  run_section(&t, "capability", capability_subject);
  run_section(&t, "resolve", resolve_subject);
  run_section(&t, "env", env_subject);
  run_section(&t, "config", config_subject);
  run_section(&t, "graph", graph_subject);
  surrogates(&t);

  for (int i = 0; NULL != DRIVER[i]; i++) {
    run_section(&t, DRIVER[i], driver_subject);
  }

  coverage(&t);
  numbers(&t);
  nanbands(&t);
  priorities(&t);
  shownnumbers(&t);

  if (0 == t.entries) {
    printf("c: no corpus entries ran\n");
    return 1;
  }
  if (0 < t.failures) {
    printf("\nc: %zu failure(s) of %zu entries\n", t.failures, t.entries);
    return 1;
  }
  printf("c: %zu corpus entries, all pass\n", t.entries);
  return 0;
}
