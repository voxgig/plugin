package plugin

import (
	"encoding/json"
	"io"
	"sort"
	"strconv"
	"strings"
)

const envPrefix = "VOXGIG_PLUGIN_"

type EnvResult struct {
	Profile  string         `json:"profile,omitempty"`
	Options  map[string]any `json:"options"`
	Active   []string       `json:"active"`
	Inactive []string       `json:"inactive"`
}

type EnvInput struct {
	Env      map[string]string `json:"env"`
	Refs     []string          `json:"refs,omitempty"`
	Reserved []string          `json:"reserved,omitempty"`
}

func EncodeRef(ref string) string {
	s := strings.ReplaceAll(ref, "$", "__")
	s = strings.ReplaceAll(s, ".", "_")
	return strings.ToUpper(s)
}

func ApplyEnv(input EnvInput) (EnvResult, error) {
	out := EnvResult{Options: map[string]any{}, Active: []string{}, Inactive: []string{}}

	refs := []string{}
	for _, r := range input.Refs {
		c, err := CanonRef(r)
		if nil != err {
			return out, err
		}
		refs = append(refs, c)
	}

	// Encode every ref the host holds, and refuse a key that two of them
	// claim. Done up front so the collision is reported even when no
	// environment variable exercises it — a latent ambiguity is still an
	// ambiguity, and finding it at deploy time is the failure this
	// exists to prevent.
	byencoded := map[string][]string{}
	for _, r := range refs {
		e := EncodeRef(r)
		byencoded[e] = append(byencoded[e], r)
	}
	for _, e := range sortedkeys(byencoded) {
		if 1 < len(byencoded[e]) {
			pair := append([]string{}, byencoded[e]...)
			sort.Strings(pair)
			return out, Fail("plugin_env_ambiguous",
				"refs collide in the environment encoding as "+e+": "+strings.Join(pair, ", "),
				map[string]any{"encoded": e, "refs": pair})
		}
	}

	encoded := sortedkeys(byencoded)
	sort.SliceStable(encoded, func(i, j int) bool {
		return len(encoded[i]) > len(encoded[j])
	})

	for _, key := range sortedkeys(input.Env) {
		if !strings.HasPrefix(key, envPrefix) {
			continue
		}
		rest := key[len(envPrefix):]

		if "PROFILE" == rest {
			out.Profile = input.Env[key]
			continue
		}

		if "ACTIVE" == rest || "INACTIVE" == rest {
			for _, r := range splitlist(input.Env[key]) {
				c, err := CanonRef(r)
				if nil != err {
					return out, err
				}
				if err := checkreservedref(c, input.Reserved); nil != err {
					return out, err
				}
				if "ACTIVE" == rest {
					out.Active = append(out.Active, c)
				} else {
					out.Inactive = append(out.Inactive, c)
				}
			}
			continue
		}

		enc := ""
		for _, e := range encoded {
			if rest == e || strings.HasPrefix(rest, e+"_") {
				enc = e
				break
			}
		}
		if "" == enc {
			continue // not for any ref this host holds
		}
		ref := byencoded[enc][0]
		if err := checkreservedref(ref, input.Reserved); nil != err {
			return out, err
		}

		if rest == enc {
			continue // a ref with no path sets nothing
		}
		path := strings.Split(strings.ToLower(rest[len(enc)+1:]), "_")

		node, ok := out.Options[ref].(map[string]any)
		if !ok {
			node = map[string]any{}
			out.Options[ref] = node
		}
		for i := 0; i < len(path)-1; i++ {
			child, ok := node[path[i]].(map[string]any)
			if !ok {
				child = map[string]any{}
				node[path[i]] = child
			}
			node = child
		}
		node[path[len(path)-1]] = parsevalue(input.Env[key])
	}

	return out, nil
}

func splitlist(v string) []string {
	out := []string{}
	for _, s := range strings.Split(v, ",") {
		if t := strings.TrimSpace(s); 0 < len(t) {
			out = append(out, t)
		}
	}
	return out
}

func parsevalue(v string) any {
	dec := json.NewDecoder(strings.NewReader(v))
	dec.UseNumber()

	var out any
	if err := dec.Decode(&out); nil != err {
		return v
	}
	if _, err := dec.Token(); io.EOF != err {
		return v
	}
	return doubles(out)
}

// doubles reads each number as JSON.parse does. encoding/json refuses a
// document that holds one past a double's range, which is infinite there.
func doubles(v any) any {
	switch n := v.(type) {
	case json.Number:
		f, _ := strconv.ParseFloat(string(n), 64)
		return f
	case []any:
		for i := range n {
			n[i] = doubles(n[i])
		}
	case map[string]any:
		for k := range n {
			n[k] = doubles(n[k])
		}
	}
	return v
}
