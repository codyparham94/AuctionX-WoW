package main

// Reads Lua data files: SavedVariables and the addon's generated tables
// (statements like `Name = {...}` or `AX.RECIPES = {...}`). Tables become
// map[string]any, or []any when the keys are exactly 1..n (positional nils kept as nil).

import (
	"fmt"
	"strconv"
	"strings"
)

type luaParser struct {
	s   string
	pos int
}

// parseLua returns every top-level assignment: {"AuctionXDB": ..., "AX.RECIPES": ...}.
// `local ...` lines are skipped.
func parseLua(src string) (map[string]any, error) {
	p := &luaParser{s: src}
	out := map[string]any{}
	for {
		p.space()
		if p.pos >= len(p.s) {
			return out, nil
		}
		name := p.name()
		if name == "" {
			return out, p.errf("expected a name")
		}
		if name == "local" { // `local _, AX = ...`
			for p.pos < len(p.s) && p.s[p.pos] != '\n' {
				p.pos++
			}
			continue
		}
		for p.peek() == '.' {
			p.pos++
			name += "." + p.name()
		}
		p.space()
		if p.peek() != '=' {
			return out, p.errf("expected = after " + name)
		}
		p.pos++
		v, err := p.value()
		if err != nil {
			return out, err
		}
		out[name] = v
	}
}

func (p *luaParser) errf(msg string) error {
	end := min(p.pos+40, len(p.s))
	return fmt.Errorf("lua: %s at %d near %q", msg, p.pos, p.s[p.pos:end])
}

func (p *luaParser) peek() byte {
	if p.pos < len(p.s) {
		return p.s[p.pos]
	}
	return 0
}

// space skips whitespace and comments.
func (p *luaParser) space() {
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		switch {
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
			p.pos++
		case c == '-' && strings.HasPrefix(p.s[p.pos:], "--[["):
			end := strings.Index(p.s[p.pos:], "]]")
			if end < 0 {
				p.pos = len(p.s)
			} else {
				p.pos += end + 2
			}
		case c == '-' && strings.HasPrefix(p.s[p.pos:], "--"):
			for p.pos < len(p.s) && p.s[p.pos] != '\n' {
				p.pos++
			}
		default:
			return
		}
	}
}

func isNameChar(c byte, first bool) bool {
	return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (!first && c >= '0' && c <= '9')
}

func (p *luaParser) name() string {
	start := p.pos
	for p.pos < len(p.s) && isNameChar(p.s[p.pos], p.pos == start) {
		p.pos++
	}
	return p.s[start:p.pos]
}

func (p *luaParser) value() (any, error) {
	p.space()
	c := p.peek()
	switch {
	case c == '{':
		p.pos++
		return p.table()
	case c == '"' || c == '\'':
		return p.str(c)
	case c == '-' || c == '.' || (c >= '0' && c <= '9'):
		return p.number()
	case isNameChar(c, true):
		switch n := p.name(); n {
		case "true":
			return true, nil
		case "false":
			return false, nil
		case "nil":
			return nil, nil
		default:
			return n, nil
		}
	}
	return nil, p.errf("unexpected character")
}

func (p *luaParser) number() (any, error) {
	start := p.pos
	if p.peek() == '-' {
		p.pos++
	}
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		if (c >= '0' && c <= '9') || c == '.' || c == 'x' || c == 'X' || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') ||
			((c == '+' || c == '-') && (p.s[p.pos-1] == 'e' || p.s[p.pos-1] == 'E')) {
			p.pos++
			continue
		}
		break
	}
	txt := p.s[start:p.pos]
	if i, err := strconv.ParseInt(txt, 0, 64); err == nil {
		return i, nil
	}
	f, err := strconv.ParseFloat(txt, 64)
	if err != nil {
		return nil, p.errf("bad number " + txt)
	}
	return f, nil
}

func (p *luaParser) str(q byte) (any, error) {
	p.pos++
	var b strings.Builder
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		if c == q {
			p.pos++
			return b.String(), nil
		}
		if c != '\\' {
			b.WriteByte(c)
			p.pos++
			continue
		}
		p.pos++
		e := p.peek()
		switch {
		case e >= '0' && e <= '9':
			n, k := 0, 0
			for k < 3 && p.peek() >= '0' && p.peek() <= '9' {
				n = n*10 + int(p.peek()-'0')
				p.pos++
				k++
			}
			b.WriteByte(byte(n)) // raw byte: SavedVariables are UTF-8 bytes
			continue
		case e == 'n':
			b.WriteByte('\n')
		case e == 't':
			b.WriteByte('\t')
		case e == 'r':
			b.WriteByte('\r')
		default:
			b.WriteByte(e)
		}
		p.pos++
	}
	return nil, p.errf("unterminated string")
}

func (p *luaParser) table() (any, error) {
	keyed := map[string]any{}
	var list []any
	allInt := true
	for {
		p.space()
		if p.peek() == '}' {
			p.pos++
			break
		}
		if p.pos >= len(p.s) {
			return nil, p.errf("unterminated table")
		}
		var key string
		hasKey := false
		if p.peek() == '[' {
			p.pos++
			k, err := p.value()
			if err != nil {
				return nil, err
			}
			p.space()
			if p.peek() != ']' {
				return nil, p.errf("expected ]")
			}
			p.pos++
			p.space()
			if p.peek() != '=' {
				return nil, p.errf("expected =")
			}
			p.pos++
			switch kv := k.(type) {
			case int64:
				key = strconv.FormatInt(kv, 10)
			case float64:
				key = strconv.FormatFloat(kv, 'f', -1, 64)
				allInt = false
			default:
				key = fmt.Sprint(kv)
				allInt = false
			}
			hasKey = true
		} else if isNameChar(p.peek(), true) {
			save := p.pos
			n := p.name()
			p.space()
			if p.peek() == '=' && n != "true" && n != "false" && n != "nil" {
				p.pos++
				key, hasKey, allInt = n, true, false
			} else {
				p.pos = save
			}
		}
		v, err := p.value()
		if err != nil {
			return nil, err
		}
		if hasKey {
			if v != nil {
				keyed[key] = v
			}
		} else {
			list = append(list, v)
		}
		p.space()
		if c := p.peek(); c == ',' || c == ';' {
			p.pos++
		}
	}
	if len(keyed) == 0 {
		if list == nil {
			return map[string]any{}, nil // empty table: an object, like the addon's keyed tables
		}
		return list, nil
	}
	// [1]=..,[2]=.. keys exactly 1..n (plus any positional ones) -> list
	if allInt {
		n := len(list) + len(keyed)
		arr := make([]any, n)
		copy(arr, list)
		ok := true
		for k, v := range keyed {
			i, _ := strconv.Atoi(k)
			if i < 1 || i > n || (i <= len(list)) {
				ok = false
				break
			}
			arr[i-1] = v
		}
		if ok {
			for i := len(list); i < n; i++ {
				if arr[i] == nil {
					ok = false
					break
				}
			}
		}
		if ok {
			return arr, nil
		}
	}
	for i, v := range list {
		keyed[strconv.Itoa(i+1)] = v
	}
	return keyed, nil
}
