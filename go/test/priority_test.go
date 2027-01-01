package plugintest

import (
	"encoding/json"
	"math"
	"sort"
	"strconv"
	"strings"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

type ranked struct {
	ref      string
	pos      int
	priority any
}

// rankof ranks candidates built in Go. A priority of nil is none given.
func rankof(given ...ranked) string {
	cands := []plugin.Candidate{}
	for _, g := range given {
		prov := plugin.Provided{Name: "s"}
		if f, ok := g.priority.(float64); ok {
			prov.Priority = &f
		}
		cands = append(cands, plugin.Candidate{Ref: g.ref, Pos: g.pos, Provides: prov})
	}
	refs := []string{}
	for _, c := range plugin.ResolveCapability(plugin.Required{Name: "s"}, cands) {
		refs = append(refs, c.Ref)
	}
	return strings.Join(refs, " ")
}

// longrank gives every step-th candidate a priority of NaN, in a list long
// enough for any sort. The want is worked out here, NaN as 0 and then by
// place, and the mark is the same sum in every port.
func longrank(count int, step int) (bool, int) {
	given := []ranked{}
	keys := make([]float64, count)
	want := make([]int, count)
	for i := 0; i < count; i++ {
		priority := float64((i*13)%40 - 20)
		keys[i] = priority
		if 0 == i%step {
			priority, keys[i] = math.NaN(), 0
		}
		given = append(given, ranked{"r" + strconv.Itoa(i), i, priority})
		want[i] = i
	}
	sort.Slice(want, func(i, j int) bool {
		if keys[want[i]] != keys[want[j]] {
			return keys[want[i]] < keys[want[j]]
		}
		return want[i] < want[j]
	})
	refs := []string{}
	mark := 0
	for place, pos := range want {
		refs = append(refs, "r"+strconv.Itoa(pos))
		mark += (place + 1) * pos
	}
	return rankof(given...) == strings.Join(refs, " "), mark
}

// JSON cannot state these, so the corpus holds none of them.
func TestPriorityJSONCannotState(t *testing.T) {
	nan, inf, zero := math.NaN(), math.Inf(1), 0.0
	negzero := math.Copysign(0, -1)
	cases := []struct {
		name  string
		want  string
		given []ranked
	}{
		{"NaN then -1", "b a", []ranked{{"a", 0, nan}, {"b", 1, -1.0}}},
		{"NaN then 1", "a b", []ranked{{"a", 0, nan}, {"b", 1, 1.0}}},
		{"1 then NaN", "b a", []ranked{{"a", 0, 1.0}, {"b", 1, nan}}},
		{"-1 then NaN", "a b", []ranked{{"a", 0, -1.0}, {"b", 1, nan}}},
		{"NaN twice", "a b", []ranked{{"b", 1, nan}, {"a", 0, nan}}},
		{"NaN and none", "a b", []ranked{{"b", 1, nan}, {"a", 0, nil}}},
		{"none and NaN", "a b", []ranked{{"b", 1, nil}, {"a", 0, nan}}},
		{"1, NaN, -1", "c b a", []ranked{{"a", 0, 1.0}, {"b", 1, nan}, {"c", 2, -1.0}}},
		{"infinite then 1e308", "b a", []ranked{{"a", 0, inf}, {"b", 1, 1e308}}},
		{"1e308 then infinite", "a b", []ranked{{"a", 0, 1e308}, {"b", 1, inf}}},
		{"-1e308 then -infinite", "b a", []ranked{{"a", 0, -1e308}, {"b", 1, -inf}}},
		{"-infinite then -1e308", "a b", []ranked{{"a", 0, -inf}, {"b", 1, -1e308}}},
		{"infinite twice", "a b", []ranked{{"b", 1, inf}, {"a", 0, inf}}},
		{"-infinite twice", "a b", []ranked{{"b", 1, -inf}, {"a", 0, -inf}}},
		{"infinite then -infinite", "b a", []ranked{{"a", 0, inf}, {"b", 1, -inf}}},
		{"-infinite then infinite", "a b", []ranked{{"a", 0, -inf}, {"b", 1, inf}}},
		{"0 then -0", "a b", []ranked{{"b", 1, negzero}, {"a", 0, zero}}},
		{"-0 then 0", "a b", []ranked{{"b", 1, zero}, {"a", 0, negzero}}},
		{"-0 among fractions", "d b c a", []ranked{{"a", 0, 0.5}, {"b", 1, negzero}, {"c", 2, zero}, {"d", 3, -0.5}}},
	}
	for _, c := range cases {
		if got := rankof(c.given...); c.want != got {
			t.Errorf("%s: got %s, want %s", c.name, got, c.want)
		}
	}

	for _, long := range [][3]int{{96, 3, 250013}, {40, 3, 14902}, {128, 2, 563670}, {200, 5, 2007400}} {
		if same, mark := longrank(long[0], long[1]); !same || long[2] != mark {
			t.Errorf("%d candidates, NaN at every %d: same %v, mark %d, want %d", long[0], long[1], same, mark, long[2])
		}
	}
}

// A document's priority that is no number is none given, and decodes.
func TestPriorityInADocument(t *testing.T) {
	none := []string{`"5"`, `"abc"`, `""`, `true`, `false`, `[5]`, `[]`, `{}`, `{"a":1}`, `null`, `"1e3"`, `[[1]]`}
	for _, text := range none {
		var got plugin.Provided
		err := json.Unmarshal([]byte(`{"name":"s","priority":`+text+`,"version":"1.0"}`), &got)
		if nil != err || nil != got.Priority || "s" != got.Name || "1.0" != got.Version {
			t.Errorf("a priority of %s: %v, %+v", text, err, got)
		}

		held := 7.0
		got = plugin.Provided{Priority: &held}
		if err := json.Unmarshal([]byte(`{"priority":`+text+`}`), &got); nil != err || nil != got.Priority {
			t.Errorf("a priority of %s over one held: %v, %+v", text, err, got)
		}
	}

	numbers := map[string]float64{
		`5`: 5, `5.0`: 5, `5e0`: 5, `0.7`: 0.7, `-0.5`: -0.5, `1.5e300`: 1.5e300, `1E2`: 100, `-0`: 0, `0`: 0,
		`100000000000000000000`: 1e20, `9007199254740993`: 9007199254740992, `5e-324`: 5e-324,
		`1e999`: math.Inf(1), `-1e999`: math.Inf(-1), `1.7976931348623157e308`: math.MaxFloat64,
	}
	for text, want := range numbers {
		var got plugin.Provided
		err := json.Unmarshal([]byte(`{"name":"s","priority": `+text+` }`), &got)
		if nil != err || nil == got.Priority || want != *got.Priority {
			t.Errorf("a priority of %s: %v, %+v", text, err, got)
		}
	}

	// One the document leaves out keeps what the value held.
	held := 7.0
	kept := plugin.Provided{Priority: &held}
	if err := json.Unmarshal([]byte(`{"name":"s"}`), &kept); nil != err || nil == kept.Priority || 7 != *kept.Priority {
		t.Errorf("a priority left out: %v, %+v", err, kept)
	}

	for text, want := range map[string]string{
		`{"name":"s","priority":0.5}`:     `{"name":"s","priority":0.5}`,
		`{"name":"s","priority":5}`:       `{"name":"s","priority":5}`,
		`{"name":"s","priority":1.5e300}`: `{"name":"s","priority":1.5e+300}`,
		`{"name":"s","priority":"5"}`:     `{"name":"s"}`,
	} {
		var got plugin.Provided
		if err := json.Unmarshal([]byte(text), &got); nil != err {
			t.Errorf("%s: %v", text, err)
		}
		if back, err := json.Marshal(got); nil != err || want != string(back) {
			t.Errorf("%s: written back as %s (%v), want %s", text, back, err, want)
		}
	}

	// Decoded, then ranked.
	var cands []plugin.Candidate
	doc := `[{"ref":"a","pos":0,"provides":{"name":"s","priority":0.5}},` +
		`{"ref":"b","pos":1,"provides":{"name":"s","priority":"5"}},` +
		`{"ref":"c","pos":2,"provides":{"name":"s","priority":0}},` +
		`{"ref":"d","pos":3,"provides":{"name":"s","priority":-0.5}},` +
		`{"ref":"e","pos":4,"provides":{"name":"s","priority":-1e999}}]`
	if err := json.Unmarshal([]byte(doc), &cands); nil != err {
		t.Fatal(err)
	}
	refs := []string{}
	for _, c := range plugin.ResolveCapability(plugin.Required{Name: "s"}, cands) {
		refs = append(refs, c.Ref)
	}
	if got := strings.Join(refs, " "); "e d b c a" != got {
		t.Errorf("a document's candidates rank as %s", got)
	}
}
