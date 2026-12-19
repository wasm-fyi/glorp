package main

import (
	"bytes"
	"sort"
)

type JsonKind uint8

const (
	JNull JsonKind = iota
	JBool
	JInt
	JStr
	JArray
	JObject
	JSet
)

type JsonField struct {
	Key string
	Val *JsonNode
}

type JsonNode struct {
	Kind   JsonKind
	Bool   bool
	Int    int64
	Str    string
	Arr    []*JsonNode
	Obj    []JsonField
	Hash   uint64
}

func fnvBytes(b []byte) uint64 {
	var h uint64 = 14695981039346656037
	for _, c := range b {
		h ^= uint64(c)
		h *= 1099511628211
	}
	return h
}

func (n *JsonNode) ComputeHash() uint64 {
	if n == nil {
		return 0x1111
	}
	var h uint64 = 14695981039346656037 ^ uint64(n.Kind)
	switch n.Kind {
	case JBool:
		if n.Bool {
			h ^= 0x9e3779b97f4a7c15
		}
	case JInt:
		h ^= uint64(n.Int) * 0xbf58476d1ce4e5b9
	case JStr:
		h ^= fnvBytes([]byte(n.Str))
	case JArray, JSet:
		for _, el := range n.Arr {
			h ^= el.ComputeHash()
			h *= 1099511628211
		}
	case JObject:
		for _, kv := range n.Obj {
			h ^= fnvBytes([]byte(kv.Key))
			h *= 1099511628211
			h ^= kv.Val.ComputeHash()
			h *= 1099511628211
		}
	}
	n.Hash = h
	return h
}

func (n *JsonNode) Equals(other *JsonNode) bool {
	if n == other {
		return true
	}
	if n == nil || other == nil || n.Kind != other.Kind {
		return false
	}
	switch n.Kind {
	case JNull:
		return true
	case JBool:
		return n.Bool == other.Bool
	case JInt:
		return n.Int == other.Int
	case JStr:
		return n.Str == other.Str
	case JArray, JSet:
		if len(n.Arr) != len(other.Arr) {
			return false
		}
		for i := range n.Arr {
			if !n.Arr[i].Equals(other.Arr[i]) {
				return false
			}
		}
		return true
	case JObject:
		if len(n.Obj) != len(other.Obj) {
			return false
		}
		for i := range n.Obj {
			if n.Obj[i].Key != other.Obj[i].Key || !n.Obj[i].Val.Equals(other.Obj[i].Val) {
				return false
			}
		}
		return true
	}
	return false
}

func (n *JsonNode) Get(key string) *JsonNode {
	if n == nil || n.Kind != JObject {
		return nil
	}
	for i := range n.Obj {
		if n.Obj[i].Key == key {
			return n.Obj[i].Val
		}
	}
	return nil
}

func (n *JsonNode) SetAdd(el *JsonNode) {
	if n.Kind != JSet {
		return
	}
	for _, cur := range n.Arr {
		if cur.Equals(el) {
			return
		}
	}
	n.Arr = append(n.Arr, el)
}

type jsonParser struct {
	src []byte
	pos int
}

func (p *jsonParser) skipWS() {
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			p.pos++
		} else {
			break
		}
	}
}

func (p *jsonParser) parseValue() (*JsonNode, bool) {
	p.skipWS()
	if p.pos >= len(p.src) {
		return nil, false
	}
	c := p.src[p.pos]
	switch {
	case c == '{':
		return p.parseObject()
	case c == '[':
		return p.parseArray()
	case c == '"':
		s, ok := p.parseString()
		if !ok {
			return nil, false
		}
		return &JsonNode{Kind: JStr, Str: s}, true
	case c == 't' && bytes.HasPrefix(p.src[p.pos:], []byte("true")):
		p.pos += 4
		return &JsonNode{Kind: JBool, Bool: true}, true
	case c == 'f' && bytes.HasPrefix(p.src[p.pos:], []byte("false")):
		p.pos += 5
		return &JsonNode{Kind: JBool, Bool: false}, true
	case c == 'n' && bytes.HasPrefix(p.src[p.pos:], []byte("null")):
		p.pos += 4
		return &JsonNode{Kind: JNull}, true
	case c == '-' || (c >= '0' && c <= '9'):
		return p.parseInt()
	default:
		return nil, false
	}
}

func (p *jsonParser) parseString() (string, bool) {
	p.pos++ // skip '"'
	start := p.pos
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		if c == '"' {
			s := string(p.src[start:p.pos])
			p.pos++
			return s, true
		}
		if c == '\\' && p.pos+1 < len(p.src) {
			p.pos += 2
			continue
		}
		p.pos++
	}
	return "", false
}

func (p *jsonParser) parseInt() (*JsonNode, bool) {
	neg := false
	if p.src[p.pos] == '-' {
		neg = true
		p.pos++
	}
	var val int64
	digits := 0
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		if c >= '0' && c <= '9' {
			val = val*10 + int64(c-'0')
			digits++
			p.pos++
		} else {
			break
		}
	}
	if digits == 0 {
		return nil, false
	}
	if neg {
		val = -val
	}
	return &JsonNode{Kind: JInt, Int: val}, true
}

func (p *jsonParser) parseArray() (*JsonNode, bool) {
	p.pos++ // '['
	arr := make([]*JsonNode, 0, 4)
	p.skipWS()
	if p.pos < len(p.src) && p.src[p.pos] == ']' {
		p.pos++
		return &JsonNode{Kind: JArray, Arr: arr}, true
	}
	for {
		el, ok := p.parseValue()
		if !ok {
			return nil, false
		}
		arr = append(arr, el)
		p.skipWS()
		if p.pos >= len(p.src) {
			return nil, false
		}
		if p.src[p.pos] == ']' {
			p.pos++
			return &JsonNode{Kind: JArray, Arr: arr}, true
		}
		if p.src[p.pos] != ',' {
			return nil, false
		}
		p.pos++
	}
}

func (p *jsonParser) parseObject() (*JsonNode, bool) {
	p.pos++ // '{'
	fields := make([]JsonField, 0, 4)
	p.skipWS()
	if p.pos < len(p.src) && p.src[p.pos] == '}' {
		p.pos++
		return &JsonNode{Kind: JObject, Obj: fields}, true
	}
	for {
		p.skipWS()
		if p.pos >= len(p.src) || p.src[p.pos] != '"' {
			return nil, false
		}
		k, ok := p.parseString()
		if !ok {
			return nil, false
		}
		p.skipWS()
		if p.pos >= len(p.src) || p.src[p.pos] != ':' {
			return nil, false
		}
		p.pos++
		v, ok := p.parseValue()
		if !ok {
			return nil, false
		}
		fields = append(fields, JsonField{Key: k, Val: v})
		p.skipWS()
		if p.pos >= len(p.src) {
			return nil, false
		}
		if p.src[p.pos] == '}' {
			p.pos++
			sort.Slice(fields, func(i, j int) bool { return fields[i].Key < fields[j].Key })
			return &JsonNode{Kind: JObject, Obj: fields}, true
		}
		if p.src[p.pos] != ',' {
			return nil, false
		}
		p.pos++
	}
}

func ParseJSON(raw []byte) (*JsonNode, bool) {
	p := jsonParser{src: raw}
	n, ok := p.parseValue()
	if ok {
		n.ComputeHash()
	}
	return n, ok
}
