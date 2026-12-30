package plugintest

import (
	"math"
	"strings"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

func bandof(t *testing.T, band any) (float64, bool) {
	t.Helper()

	norm, err := plugin.NormalizeConfig(plugin.NormalizeInput{Doc: map[string]any{
		"instance": map[string]any{"a": map[string]any{"order": map[string]any{"band": band}}},
	}})
	if nil != err {
		t.Fatal(err)
	}

	ent := norm.Instance["a"]
	if nil == ent || nil == ent.Order || nil == ent.Order.Band {
		return 0, false
	}
	return float64(*ent.Order.Band), true
}

// A hand-built document may give a band as any of Go's number types.
func TestBandIsAnyNumberType(t *testing.T) {
	for _, band := range []any{2, int8(2), int16(2), int32(2), int64(2),
		uint(2), uint8(2), uint16(2), uint32(2), uint64(2), float32(2), 2.0} {
		if got, ok := bandof(t, band); !ok || 2 != got {
			t.Errorf("a band of %T(2) is read as %v, stated %v", band, got, ok)
		}
	}
}

func TestBandKeepsItsFractionAndItsSize(t *testing.T) {
	for _, band := range []float64{0.5, -0.5, 1.5e300, -1.5e300} {
		if got, ok := bandof(t, band); !ok || band != got {
			t.Errorf("a band of %v is read as %v, stated %v", band, got, ok)
		}
	}
	if got, ok := bandof(t, float32(0.5)); !ok || 0.5 != got {
		t.Errorf("a band of float32(0.5) is read as %v, stated %v", got, ok)
	}
}

func TestBandIsOnlyANumber(t *testing.T) {
	for _, band := range []any{"5", true, nil, []any{1}} {
		if got, ok := bandof(t, band); ok {
			t.Errorf("a band of %T(%v) is read as %v", band, band, got)
		}
	}
}

// Bind takes a number, as the canonical's does. The host keeps it and
// ranks by the instance's order block.
func TestBindTakesANumber(t *testing.T) {
	bands := map[string]float64{"probe$a": 7.5, "probe$b": 0.5}

	catalog, err := plugin.MakeCatalog(plugin.Definition{
		Name: "probe",
		Define: func(i *plugin.Inst) error {
			return i.Bind("p", func(args ...any) any { return nil }, bands[i.Ref()])
		},
	})
	if nil != err {
		t.Fatal(err)
	}

	host := plugin.MakeHost(plugin.HostOptions{
		Catalog: catalog, Points: map[string]plugin.Spec{"p": {Kind: plugin.KindHook}}})
	for _, ref := range []string{"probe$a", "probe$b"} {
		if _, err := host.Declare(ref, plugin.DeclareSpec{}); nil != err {
			t.Fatal(err)
		}
		if _, err := host.Ready(ref); nil != err {
			t.Fatal(err)
		}
	}

	order, err := host.Order("p")
	if nil != err {
		t.Fatal(err)
	}
	if 2 != len(order) || "probe$a" != order[0] || "probe$b" != order[1] {
		t.Errorf("bands of 7.5 and 0.5 given to Bind order as %v", order)
	}
}

func nanorder(t *testing.T, given ...plugin.Binding) string {
	t.Helper()
	out, err := plugin.ResolveOrder(given, nil)
	if nil != err {
		t.Fatal(err)
	}
	return strings.Join(out, " ")
}

func nanpick(t *testing.T, given ...plugin.Bound) string {
	t.Helper()
	out, err := plugin.Provider(given, plugin.Spec{Kind: plugin.KindProvider})
	if nil != err {
		t.Fatal(err)
	}
	return out.Winner.Ref + " over " + strings.Join(out.Shadowed, " ")
}

func nanhost(t *testing.T, names string, bands ...float64) [3]string {
	t.Helper()
	host := plugin.MakeHost(plugin.HostOptions{Catalog: withprobes(),
		Points: withpoints(map[string]plugin.Spec{"v": {Kind: plugin.KindProvider}})})
	for k := range bands {
		name := names[k : k+1]
		ref := "provider$" + name
		if _, err := host.Declare(ref, plugin.DeclareSpec{Definition: "provider",
			Options: map[string]any{"point": "v", "value": strings.ToUpper(name)},
			Order:   &plugin.OrderBlock{Band: &bands[k]}}); nil != err {
			t.Fatal(err)
		}
		if _, err := host.Ready(ref); nil != err {
			t.Fatal(err)
		}
	}

	order, err := host.Order("v")
	if nil != err {
		t.Fatal(err)
	}
	winner, err := host.Provide("v", nil)
	if nil != err {
		t.Fatal(err)
	}
	shadowed, err := host.Shadowed("v")
	if nil != err {
		t.Fatal(err)
	}
	return [3]string{strings.Join(order, " "), tostr(winner), strings.Join(shadowed, " ")}
}

// JSON cannot state NaN, so the corpus holds none.
func TestBandOfNaNIsNoBand(t *testing.T) {
	nan := math.NaN()
	band := func(n float64) *plugin.OrderBlock { return &plugin.OrderBlock{Band: &n} }
	bind := func(ref string, pos int, order *plugin.OrderBlock) plugin.Binding {
		return plugin.Binding{Ref: ref, Pos: pos, Order: order}
	}
	bound := func(ref string, n float64) plugin.Bound {
		return plugin.Bound{Ref: ref, Point: "v", Band: n}
	}

	first := nanhost(t, "abc", nan, 1, 0)
	second := nanhost(t, "abc", 1, nan, 0)
	third := nanhost(t, "ab", nan, -1)

	for _, c := range [][3]string{
		{"order: 1 then NaN", nanorder(t, bind("b", 1, band(1)), bind("a", 0, band(nan))), "a b"},
		{"order: NaN twice", nanorder(t, bind("b", 1, band(nan)), bind("a", 0, band(nan))), "a b"},
		{"order: 1, NaN, 0", nanorder(t, bind("a", 0, band(1)), bind("b", 1, band(nan)), bind("c", 2, band(0))), "b c a"},
		{"order: NaN twice and none", nanorder(t, bind("b", 1, band(nan)), bind("c", 2, band(nan)), bind("a", 0, nil)), "a b c"},
		{"order: NaN then -1", nanorder(t, bind("a", 0, band(nan)), bind("b", 1, band(-1))), "b a"},
		{"pick: NaN twice", nanpick(t, bound("b", nan), bound("a", nan)), "a over b"},
		{"pick: 1, NaN, 2", nanpick(t, bound("c", 1), bound("a", nan), bound("b", 2)), "b over c a"},
		{"pick: -1 then NaN", nanpick(t, bound("b", -1), bound("a", nan)), "a over b"},
		{"host NaN, 1, 0: order", first[0], "provider$a provider$c provider$b"},
		{"host NaN, 1, 0: provider", first[1], "B"},
		{"host NaN, 1, 0: shadowed", first[2], "provider$a provider$c"},
		{"host 1, NaN, 0: order", second[0], "provider$b provider$c provider$a"},
		{"host 1, NaN, 0: provider", second[1], "A"},
		{"host 1, NaN, 0: shadowed", second[2], "provider$b provider$c"},
		{"host NaN, -1: order", third[0], "provider$b provider$a"},
		{"host NaN, -1: provider", third[1], "A"},
		{"host NaN, -1: shadowed", third[2], "provider$b"},
	} {
		if c[1] != c[2] {
			t.Errorf("%s: got %q, want %q", c[0], c[1], c[2])
		}
	}
}
