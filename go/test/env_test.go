package plugintest

import (
	"math"
	"testing"

	plugin "github.com/voxgig/plugin/go/plugin"
)

func envvalue(t *testing.T, text string) any {
	t.Helper()

	out, err := plugin.ApplyEnv(plugin.EnvInput{
		Env:  map[string]string{"VOXGIG_PLUGIN_R_N": text},
		Refs: []string{"r"},
	})
	if nil != err {
		t.Fatal(err)
	}

	r, _ := out.Options["r"].(map[string]any)
	return r["n"]
}

// JSON cannot state an infinite number, so the corpus holds none.
func TestEnvNumberPastTheRangeIsInfinite(t *testing.T) {
	for text, sign := range map[string]int{"1e999": 1, "-1e999": -1, "1E+400": 1} {
		if f, ok := envvalue(t, text).(float64); !ok || !math.IsInf(f, sign) {
			t.Errorf("%s is read as %#v", text, envvalue(t, text))
		}
	}

	list, _ := envvalue(t, "[1e999,-1e999]").([]any)
	if 2 != len(list) || list[0] != math.Inf(1) || list[1] != math.Inf(-1) {
		t.Errorf("[1e999,-1e999] is read as %#v", envvalue(t, "[1e999,-1e999]"))
	}

	held, _ := envvalue(t, `{"a":1e999}`).(map[string]any)
	if held["a"] != math.Inf(1) {
		t.Errorf(`{"a":1e999} is read as %#v`, envvalue(t, `{"a":1e999}`))
	}
}

func TestEnvValueThatIsNotJSONIsText(t *testing.T) {
	for _, text := range []string{"8080 x", "8080 9", "1e", "[1e999", "1e999x", ""} {
		if got := envvalue(t, text); text != got {
			t.Errorf("%q is read as %#v", text, got)
		}
	}
	if got := envvalue(t, " 8080 \n"); 8080.0 != got {
		t.Errorf("a padded number is read as %#v", got)
	}
}
