package plugin

import (
	"bytes"
	"encoding/json"
	"math"
	"sort"
	"strconv"
	"strings"
)

func sortedkeys[V any](m map[string]V) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// marshal is json.Marshal WITHOUT HTML escaping, so a `<` in a value
// renders as itself and message parity holds against ports whose JSON
// writer never had an opinion about HTML. A number is written as
// JSON.stringify writes it.
func marshal(v any) ([]byte, error) {
	var buf bytes.Buffer
	if err := writejson(&buf, v, 0); nil != err {
		return nil, err
	}
	return buf.Bytes(), nil
}

// A value nested deeper than this is encoding/json's, which refuses a
// cycle where a walk of one would not return.
const walkdepth = 1000

// writejson walks the maps and lists a document holds, so that each
// number in them reaches numtext. Every other Go value is
// encoding/json's to write, as is a nil map or list.
func writejson(buf *bytes.Buffer, v any, depth int) error {
	if walkdepth < depth {
		return encode(buf, v)
	}
	switch t := v.(type) {
	case map[string]any:
		if nil == t {
			break
		}
		buf.WriteByte('{')
		for i, k := range sortedkeys(t) {
			if 0 < i {
				buf.WriteByte(',')
			}
			if err := encode(buf, k); nil != err {
				return err
			}
			buf.WriteByte(':')
			if err := writejson(buf, t[k], depth+1); nil != err {
				return err
			}
		}
		buf.WriteByte('}')
		return nil
	case []any:
		if nil == t {
			break
		}
		buf.WriteByte('[')
		for i, item := range t {
			if 0 < i {
				buf.WriteByte(',')
			}
			if err := writejson(buf, item, depth+1); nil != err {
				return err
			}
		}
		buf.WriteByte(']')
		return nil
	}
	if n, ok := numval(v); ok {
		buf.WriteString(numtext(n))
		return nil
	}
	return encode(buf, v)
}

func encode(buf *bytes.Buffer, v any) error {
	enc := json.NewEncoder(buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); nil != err {
		return err
	}
	buf.Truncate(buf.Len() - 1)
	return nil
}

// numtext writes a number as JSON.stringify does: the fewest digits that
// read back, plain from 1e-6 up to 1e21 and with an exponent outside
// that. NaN and the infinities are null, and negative zero is 0.
func numtext(n float64) string {
	if math.IsNaN(n) || math.IsInf(n, 0) {
		return "null"
	}
	if 0 == n {
		return "0"
	}

	text := strconv.FormatFloat(math.Abs(n), 'e', -1, 64)
	mark := strings.IndexByte(text, 'e')
	digits := strings.Replace(text[:mark], ".", "", 1)
	exp, _ := strconv.Atoi(text[mark+1:])
	point := exp + 1
	count := len(digits)

	sign := ""
	if n < 0 {
		sign = "-"
	}

	switch {
	case count <= point && point <= 21:
		return sign + digits + strings.Repeat("0", point-count)
	case 0 < point && point <= 21:
		return sign + digits[:point] + "." + digits[point:]
	case -6 < point && point <= 0:
		return sign + "0." + strings.Repeat("0", -point) + digits
	}

	mantissa := digits[:1]
	if 1 < count {
		mantissa += "." + digits[1:]
	}
	if point < 1 {
		return sign + mantissa + "e-" + strconv.Itoa(1-point)
	}
	return sign + mantissa + "e+" + strconv.Itoa(point-1)
}

// ismap is the canonical's `isMap`: a JSON object, and not a list.
func ismap(v any) bool {
	_, ok := v.(map[string]any)
	return ok
}

func aslist(v any) ([]any, bool) {
	l, ok := v.([]any)
	return l, ok
}

func clonevalue(v any) any {
	switch t := v.(type) {
	case map[string]any:
		out := map[string]any{}
		for k, e := range t {
			out[k] = clonevalue(e)
		}
		return out
	case []any:
		out := make([]any, len(t))
		for i, e := range t {
			out[i] = clonevalue(e)
		}
		return out
	default:
		return v
	}
}

// indexof is `Array.prototype.indexOf` for the string lists this port
// carries everywhere.
func indexof(l []string, s string) int {
	for i, e := range l {
		if e == s {
			return i
		}
	}
	return -1
}

func hasstring(l []string, s string) bool {
	return -1 != indexof(l, s)
}
