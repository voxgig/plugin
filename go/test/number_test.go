package plugintest

import (
	"encoding/json"
	"math"
	"strings"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

// The corpus cannot state NaN, an infinity or negative zero, and a decoder
// gives none of Go's whole number types, so they are tried here.
var written = []struct {
	value float64
	want  string
}{
	{math.NaN(), "null"},
	{math.Inf(1), "null"},
	{math.Inf(-1), "null"},
	{0, "0"},
	{math.Copysign(0, -1), "0"},
	{9007199254740992, "9007199254740992"},
	{9007199254740994, "9007199254740994"},
	{9223372036854775808, "9223372036854776000"},
	{18446744073709551616, "18446744073709552000"},
	{1e21, "1e+21"},
	{1e-7, "1e-7"},
	{5e-324, "5e-324"},
	{math.MaxFloat64, "1.7976931348623157e+308"},
	{1e20, "100000000000000000000"},
	{1e300, "1e+300"},
	{1e-6, "0.000001"},
	{0.30000000000000004, "0.30000000000000004"},
	{1.5, "1.5"},
	{100, "100"},
	{123456789012345680000, "123456789012345680000"},
	{1e16, "10000000000000000"},
	{999999999999999900000, "999999999999999900000"},
	{1e22, "1e+22"},
	{1e23, "1e+23"},
	{1.5e-10, "1.5e-10"},
	{4.35, "4.35"},
	{0.000001234, "0.000001234"},
	{1.2345e-7, "1.2345e-7"},
	{1.5e-323, "1.5e-323"},
	{2.2250738585072014e-308, "2.2250738585072014e-308"},
	{0.1, "0.1"},
	{1.0 / 3.0, "0.3333333333333333"},
	{5e-7, "5e-7"},
	{12345.678, "12345.678"},
}

func refused(value any) string {
	err := plugin.CheckShape(map[string]any{"m": map[string]any{"$MERGE": value}})
	if nil == err {
		return "no error"
	}
	return err.Error()
}

func checkwritten(t *testing.T, value any, want string) {
	t.Helper()

	head := "plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + want + " ["
	if got := refused(value); !strings.HasPrefix(got, head) {
		t.Errorf("%v (%T) in a message: %s, want %s", value, value, got, want)
	}
	detail := "plugin/x: t [match=" + want + "]"
	if got := plugin.Fail("x", "t", map[string]any{"match": value}).Error(); detail != got {
		t.Errorf("%v (%T) in a detail: %s, want %s", value, value, got, want)
	}

	deep := "plugin/plugin_shape_invalid: invalid $MERGE deep at m: " + want + " ["
	nested := map[string]any{"m": map[string]any{"$MERGE": map[string]any{"deep": value}}}
	if err := plugin.CheckShape(nested); nil != err && !strings.HasPrefix(err.Error(), deep) {
		t.Errorf("%v (%T) as a depth: %s, want %s", value, value, err.Error(), want)
	}
}

func TestNumberIsWrittenAsTheCanonicalWritesIt(t *testing.T) {
	for _, c := range written {
		signed := c.want
		if "null" != signed && "0" != signed {
			signed = "-" + signed
		}
		checkwritten(t, c.value, c.want)
		checkwritten(t, -c.value, signed)
	}
}

func TestWholeNumberOfGoIsWrittenAsItsNearestDouble(t *testing.T) {
	cases := []struct {
		value any
		want  string
	}{
		{int(5), "5"},
		{int8(-128), "-128"},
		{uint8(255), "255"},
		{int64(9007199254740993), "9007199254740992"},
		{int64(-9007199254740993), "-9007199254740992"},
		{int64(9007199254740995), "9007199254740996"},
		{int64(1152921504606846977), "1152921504606847000"},
		{int64(math.MaxInt64), "9223372036854776000"},
		{int64(math.MinInt64), "-9223372036854776000"},
		{uint64(math.MaxUint64), "18446744073709552000"},
		{uint64(9007199254740993), "9007199254740992"},
		{float32(0.5), "0.5"},
		{float32(0.1), "0.10000000149011612"},
		{float32(math.MaxFloat32), "3.4028234663852886e+38"},
		{float32(math.Inf(1)), "null"},
		{json.Number("1.0"), "1"},
		{json.Number("1e21"), "1e+21"},
		{json.Number("-0"), "0"},
		{json.Number("9007199254740993"), "9007199254740992"},
		{json.Number("1e400"), "null"},
		{json.Number("0.1E-6"), "1e-7"},
	}
	for _, c := range cases {
		checkwritten(t, c.value, c.want)
	}
}

func TestNumbersInsideAValueAreWritten(t *testing.T) {
	value := []any{
		1e300, -1e300, 2.0, 0.5, math.Copysign(0, -1), math.NaN(), math.Inf(1),
		map[string]any{"b": math.Copysign(0, -1), "a": []any{math.NaN(), int64(9007199254740993)}},
		"<a&b>", nil, true, []string{"x"},
	}
	want := `[1e+300,-1e+300,2,0.5,0,null,null,{"a":[null,9007199254740992],"b":0},"<a&b>",null,true,["x"]]`
	checkwritten(t, value, want)
}

// What a document does not hold is written as it was.
func TestOtherValuesAreWrittenAsBefore(t *testing.T) {
	var nomap map[string]any
	var nolist []any
	cases := []struct {
		value any
		want  string
	}{
		{nomap, "null"},
		{nolist, "null"},
		{map[string]any{}, "{}"},
		{[]any{}, "[]"},
		{[]any{nomap, nolist}, "[null,null]"},
		{[]string{"a", "b"}, `["a","b"]`},
		{map[string]int{"n": 9007199254740993}, `{"n":9007199254740993}`},
		{struct {
			N float64 `json:"n"`
		}{1e21}, `{"n":1e+21}`},
		{[]any{"\xff"}, `["\ufffd"]`},
	}
	for _, c := range cases {
		checkwritten(t, c.value, c.want)
	}
}

func TestOrderBlockEncodesItsBandAsANumberIsWritten(t *testing.T) {
	cases := map[float64]string{
		math.Copysign(0, -1): `{"band":0}`,
		math.NaN():           `{"band":null}`,
		math.Inf(1):          `{"band":null}`,
		math.Inf(-1):         `{"band":null}`,
		1e21:                 `{"band":1e+21}`,
		0.5:                  `{"band":0.5}`,
		1e-7:                 `{"band":1e-7}`,
	}
	for band, want := range cases {
		band := band
		got, err := json.Marshal(plugin.OrderBlock{Band: &band})
		if nil != err {
			t.Errorf("a band of %v is refused: %v", band, err)
			continue
		}
		if want != string(got) {
			t.Errorf("a band of %v encodes as %s, want %s", band, got, want)
		}
	}
}

func TestDeepValueIsWrittenAndACycleIsRefused(t *testing.T) {
	var deep any = 1e21
	for i := 0; i < 3000; i++ {
		deep = []any{deep}
	}
	got := refused(deep)
	head := "plugin/plugin_shape_invalid: invalid $MERGE directive at m: " + strings.Repeat("[", 3000)
	if !strings.HasPrefix(got, head) {
		t.Errorf("a list nested 3000 deep is written as %.80s", got)
	}

	band := 1.0
	block := plugin.OrderBlock{Band: &band, Before: plugin.NewOrderRef("a")}
	text, err := json.Marshal(block)
	if nil != err || `{"band":1,"before":"a"}` != string(text) {
		t.Errorf("an order block encodes as %s, %v", text, err)
	}
}
