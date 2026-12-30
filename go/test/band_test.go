package plugintest

import (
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
