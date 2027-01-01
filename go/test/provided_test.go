package plugintest

import (
	"encoding/json"
	"errors"
	"reflect"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

// Provided has a decoder of its own for its priority. Every other field
// decodes and encodes as encoding/json does it with none.
func TestProvidedDecodesItsOtherFields(t *testing.T) {
	nested := map[string]any{
		"region": "eu", "max": 5.0, "on": true, "none": nil,
		"tags": []any{"a", 1.5, []any{}, map[string]any{"deep": []any{nil, false}}},
	}
	cases := map[string]plugin.Provided{
		`{"name":"s"}`:                   {Name: "s"},
		`{"name":"s","version":"1.2.3"}`: {Name: "s", Version: "1.2.3"},
		`{"version":"1.2.3"}`:            {Version: "1.2.3"},
		`{}`:                             {},
		`{"name":"s","attrs":{}}`:        {Name: "s", Attrs: map[string]any{}},
		`{"name":"s","attrs":null,"version":null}`:       {Name: "s"},
		`{"name":"s","priority":null}`:                   {Name: "s"},
		`{"name":"s","extra":{"a":[1,2]},"more":"text"}`: {Name: "s"},
		`{"NAME":"s","Version":"2.0","ATTRS":{"a":1}}`:   {Name: "s", Version: "2.0", Attrs: map[string]any{"a": 1.0}},
		`{"name":"a","name":"b"}`:                        {Name: "b"},
		` { "name" : "s" , "version" : "1.0" } `:         {Name: "s", Version: "1.0"},
		`{"name":"s","version":"1.0","attrs":{"region":"eu","max":5,"on":true,"none":null,` +
			`"tags":["a",1.5,[],{"deep":[null,false]}]}}`: {Name: "s", Version: "1.0", Attrs: nested},
	}
	for text, want := range cases {
		var got plugin.Provided
		if err := json.Unmarshal([]byte(text), &got); nil != err {
			t.Errorf("%s: %v", text, err)
		} else if !reflect.DeepEqual(want, got) {
			t.Errorf("%s: got %+v, want %+v", text, got, want)
		}

		var cand plugin.Candidate
		if err := json.Unmarshal([]byte(`{"ref":"r","pos":3,"provides":`+text+`}`), &cand); nil != err {
			t.Errorf("in a candidate, %s: %v", text, err)
		} else if !reflect.DeepEqual(plugin.Candidate{Ref: "r", Pos: 3, Provides: want}, cand) {
			t.Errorf("in a candidate, %s: got %+v", text, cand)
		}

		var nodes []plugin.Node
		if err := json.Unmarshal([]byte(`[{"ref":"r","provides":[`+text+`,`+text+`]}]`), &nodes); nil != err {
			t.Errorf("in a node, %s: %v", text, err)
		} else if 1 != len(nodes) || !reflect.DeepEqual([]plugin.Provided{want, want}, nodes[0].Provides) {
			t.Errorf("in a node, %s: got %+v", text, nodes)
		}
	}

	// A key the document leaves out keeps what the value held.
	held := plugin.Provided{Name: "old", Version: "0.1", Attrs: map[string]any{"kept": true}}
	if err := json.Unmarshal([]byte(`{"name":"new"}`), &held); nil != err {
		t.Fatal(err)
	}
	if want := (plugin.Provided{Name: "new", Version: "0.1", Attrs: map[string]any{"kept": true}}); !reflect.DeepEqual(want, held) {
		t.Errorf("a key left out: got %+v", held)
	}

	// null for the whole value changes nothing.
	if err := json.Unmarshal([]byte(`null`), &held); nil != err || "new" != held.Name {
		t.Errorf("null: %v, %+v", err, held)
	}
}

func TestProvidedRefusesAnotherFieldOfTheWrongKind(t *testing.T) {
	cases := map[string][2]string{
		`{"name":5}`:               {"name", "number"},
		`{"name":"s","version":7}`: {"version", "number"},
		`{"name":"s","attrs":[1]}`: {"attrs", "array"},
		`{"name":["s"]}`:           {"name", "array"},
		`{"name":"s","attrs":"x"}`: {"attrs", "string"},
		`[1]`:                      {"", "array"},
		`"s"`:                      {"", "string"},
		`5`:                        {"", "number"},
	}
	for text, want := range cases {
		var got plugin.Provided
		var kind *json.UnmarshalTypeError
		err := json.Unmarshal([]byte(text), &got)
		if !errors.As(err, &kind) {
			t.Errorf("%s: got %v, want a type error", text, err)
			continue
		}
		if want[0] != kind.Field || want[1] != kind.Value {
			t.Errorf("%s: the error names field %q and value %q, want %q and %q", text, kind.Field, kind.Value, want[0], want[1])
		}
		if "" == want[0] && reflect.TypeOf(got) != kind.Type {
			t.Errorf("%s: the error names the type %v", text, kind.Type)
		}

		var cand plugin.Candidate
		err = json.Unmarshal([]byte(`{"ref":"r","pos":3,"provides":`+text+`}`), &cand)
		path := "provides"
		if "" != want[0] {
			path += "." + want[0]
		}
		if !errors.As(err, &kind) || path != kind.Field || want[1] != kind.Value {
			t.Errorf("in a candidate, %s: got %v, want a type error at %s", text, err, path)
		}
	}

	for _, text := range []string{`{"name":`, `{"name":"s",}`, `{"name":"s"}}`, ``, `{name:"s"}`} {
		var got plugin.Provided
		var syntax *json.SyntaxError
		if err := json.Unmarshal([]byte(text), &got); !errors.As(err, &syntax) {
			t.Errorf("%q: got %v, want a syntax error", text, err)
		}
	}
}

func TestProvidedEncodesItsOtherFields(t *testing.T) {
	cases := []struct {
		in   plugin.Provided
		want string
	}{
		{plugin.Provided{}, `{"name":""}`},
		{plugin.Provided{Name: "s"}, `{"name":"s"}`},
		{plugin.Provided{Name: "s", Version: "1.2.3"}, `{"name":"s","version":"1.2.3"}`},
		{plugin.Provided{Name: "s", Attrs: map[string]any{}}, `{"name":"s"}`},
		{plugin.Provided{Name: "s", Version: "1.0", Attrs: map[string]any{
			"region": "eu", "max": 5, "on": true, "none": nil,
			"tags": []any{"a", 1.5, []any{}, map[string]any{"deep": []any{nil, false}}},
		}}, `{"name":"s","version":"1.0","attrs":{"max":5,"none":null,"on":true,"region":"eu",` +
			`"tags":["a",1.5,[],{"deep":[null,false]}]}}`},
		{plugin.Provided{Name: "<s>&"}, `{"name":"\u003cs\u003e\u0026"}`},
	}
	for _, c := range cases {
		got, err := json.Marshal(c.in)
		if nil != err || c.want != string(got) {
			t.Errorf("%+v: got %s (%v), want %s", c.in, got, err, c.want)
		}

		got, err = json.Marshal(plugin.Candidate{Ref: "r", Pos: 3, Provides: c.in})
		if want := `{"ref":"r","pos":3,"provides":` + c.want + `}`; nil != err || want != string(got) {
			t.Errorf("in a candidate, %+v: got %s (%v), want %s", c.in, got, err, want)
		}

		got, err = json.Marshal(&c.in)
		if nil != err || c.want != string(got) {
			t.Errorf("by pointer, %+v: got %s (%v), want %s", c.in, got, err, c.want)
		}
	}
}
