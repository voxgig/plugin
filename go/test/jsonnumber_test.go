package plugintest

import (
	"bytes"
	"encoding/json"
	"math"
	"math/big"
	"strings"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

func decodeas(t *testing.T, text string, usenumber bool) any {
	t.Helper()

	dec := json.NewDecoder(bytes.NewReader([]byte(text)))
	if usenumber {
		dec.UseNumber()
	}
	var out any
	if err := dec.Decode(&out); nil != err {
		t.Fatal(err)
	}
	return out
}

func orderof(t *testing.T, doc any) string {
	t.Helper()

	norm, err := plugin.NormalizeConfig(plugin.NormalizeInput{Doc: doc})
	if nil != err {
		t.Fatal(err)
	}
	bindings := []plugin.Binding{}
	for _, ref := range norm.Order {
		ent := norm.Instance[ref]
		bindings = append(bindings, plugin.Binding{Ref: ref, Pos: ent.Pos, Order: ent.Order})
	}
	order, err := plugin.ResolveOrder(bindings, nil)
	if nil != err {
		t.Fatal(err)
	}
	return strings.Join(order, " ")
}

var decoders = map[string]bool{"json.Unmarshal": false, "UseNumber": true}

func TestUseNumberDocumentOrdersByBand(t *testing.T) {
	cases := map[string]string{
		`{"instance":{"a":{"order":{"band":5}},"b":{"order":{"band":1}}},"order":["a","b"]}`:       "b a",
		`{"instance":{"a":{"order":{"band":0.5}},"b":{"order":{"band":0.25}}},"order":["a","b"]}`:  "b a",
		`{"instance":{"a":{"order":{"band":1e2}},"b":{"order":{"band":99}}},"order":["a","b"]}`:    "b a",
		`{"instance":{"a":{"order":{"band":-1}},"b":{"order":{"band":-1.5E0}}},"order":["a","b"]}`: "b a",
		`{"instance":{"a":{"order":{"band":1}},"b":{"order":{"band":2}}},"order":["a","b"]}`:       "a b",
	}
	for text, want := range cases {
		for label, usenumber := range decoders {
			if got := orderof(t, decodeas(t, text, usenumber)); want != got {
				t.Errorf("%s of %s orders %q, want %q", label, text, got, want)
			}
		}
	}
}

func TestUseNumberDocumentMergeDepth(t *testing.T) {
	cases := map[string]bool{
		`{"m":{"$MERGE":{"deep":2}}}`:   true,
		`{"m":{"$MERGE":{"deep":1}}}`:   true,
		`{"m":{"$MERGE":{"deep":0}}}`:   false,
		`{"m":{"$MERGE":{"deep":1.5}}}`: false,
		`{"m":{"$MERGE":{"deep":-2}}}`:  false,
	}
	for text, valid := range cases {
		for label, usenumber := range decoders {
			err := plugin.CheckShape(decodeas(t, text, usenumber))
			if valid != (nil == err) {
				t.Errorf("%s of %s: valid %v, got error %v", label, text, valid, err)
			}
		}
	}
}

func TestMergeDepthIsAnyNumberType(t *testing.T) {
	for _, deep := range []any{2, int8(2), int16(2), int32(2), int64(2),
		uint(2), uint8(2), uint16(2), uint32(2), uint64(2), float32(2), 2.0, json.Number("2")} {
		shape := map[string]any{"m": map[string]any{"$MERGE": map[string]any{"deep": deep}}}
		if err := plugin.CheckShape(shape); nil != err {
			t.Errorf("a depth of %T(2) is refused: %v", deep, err)
		}
	}
}

func TestUseNumberDocumentMatchesByValue(t *testing.T) {
	for label, usenumber := range decoders {
		req := decodeas(t, `{"name":"s","match":{"max":5}}`, usenumber).(map[string]any)
		cands := []plugin.Candidate{
			{Ref: "a", Pos: 0, Provides: plugin.Provided{Name: "s", Attrs: map[string]any{"max": 5}}},
			{Ref: "b", Pos: 1, Provides: plugin.Provided{Name: "s", Attrs: map[string]any{"max": 5.0}}},
			{Ref: "c", Pos: 2, Provides: plugin.Provided{Name: "s",
				Attrs: decodeas(t, `{"max":5}`, usenumber).(map[string]any)}},
			{Ref: "d", Pos: 3, Provides: plugin.Provided{Name: "s",
				Attrs: decodeas(t, `{"max":5.0}`, usenumber).(map[string]any)}},
			{Ref: "e", Pos: 4, Provides: plugin.Provided{Name: "s",
				Attrs: decodeas(t, `{"max":6}`, usenumber).(map[string]any)}},
			{Ref: "f", Pos: 5, Provides: plugin.Provided{Name: "s",
				Attrs: decodeas(t, `{"max":"5"}`, usenumber).(map[string]any)}},
		}
		refs := []string{}
		required := plugin.Required{Name: "s", Match: req["match"].(map[string]any)}
		for _, c := range plugin.ResolveCapability(required, cands) {
			refs = append(refs, c.Ref)
		}
		if got := strings.Join(refs, " "); "a b c d" != got {
			t.Errorf("%s: a match of 5 takes %q, want \"a b c d\"", label, got)
		}
	}
}

func TestJSONNumberReadsAsItsNearestDouble(t *testing.T) {
	cases := map[string]float64{
		"2":                    2,
		"-0.5":                 -0.5,
		"1E3":                  1000,
		"1e-2":                 0.01,
		"9007199254740993":     9007199254740992,
		"18455751272964294657": 18455751272964296704,
		"5e-324":               5e-324,
		"1e-999":               0,
	}
	for text, want := range cases {
		if got, ok := bandof(t, json.Number(text)); !ok || want != got {
			t.Errorf("a band of json.Number(%q) is read as %v, stated %v, want %v", text, got, ok, want)
		}
	}
}

// JSON.parse reads a numeral past a double's range as an infinity.
func TestJSONNumberPastADoubleIsInfinite(t *testing.T) {
	cases := map[string]float64{
		"1e999":                         math.Inf(1),
		"-1e999":                        math.Inf(-1),
		"1" + strings.Repeat("0", 400):  math.Inf(1),
		"-1" + strings.Repeat("0", 400): math.Inf(-1),
		"1.7976931348623159e308":        math.Inf(1),
		"1.797693134862315808e308":      math.Inf(1),
		"1.797693134862315807e308":      math.MaxFloat64,
	}
	for text, want := range cases {
		if got, ok := bandof(t, json.Number(text)); !ok || want != got {
			t.Errorf("a band of json.Number(%q) is read as %v, stated %v, want %v", text, got, ok, want)
		}
	}

	doc := decodeas(t,
		`{"instance":{"a":{"order":{"band":1e999}},"b":{"order":{"band":1e308}},"c":{"order":{"band":-1e999}}},"order":["a","b","c"]}`,
		true)
	if got := orderof(t, doc); "c b a" != got {
		t.Errorf("bands 1e999, 1e308, -1e999 order %q, want \"c b a\"", got)
	}
}

func TestJSONNumberThatIsNoNumeralIsNoNumber(t *testing.T) {
	for _, text := range []string{"", "abc", "0x10", "0x1p3", "1_000", "+5", ".5", "5.", "05", "-",
		"Inf", "+Inf", "Infinity", "NaN", " 5", "5 ", "1e", "1e+", "--5", "1.e3", "5,0", "٥",
		strings.Repeat("9", 1000) + "x"} {
		if got, ok := bandof(t, json.Number(text)); ok {
			t.Errorf("a band of json.Number(%q) is read as %v", text, got)
		}
		shape := map[string]any{"m": map[string]any{"$MERGE": map[string]any{"deep": json.Number(text)}}}
		if err := plugin.CheckShape(shape); nil == err {
			t.Errorf("a depth of json.Number(%q) is taken", text)
		}
	}
}

func TestABigNumberObjectIsNoNumber(t *testing.T) {
	for _, band := range []any{big.NewInt(5), big.NewFloat(5), big.NewRat(5, 1)} {
		if got, ok := bandof(t, band); ok {
			t.Errorf("a band of %T is read as %v", band, got)
		}
	}
}
