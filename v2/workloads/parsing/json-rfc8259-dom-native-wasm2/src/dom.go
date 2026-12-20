package main

import (
	"math"
)

type NodeKind uint8

const (
	KindNull NodeKind = iota
	KindFalse
	KindTrue
	KindInt
	KindFloat
	KindString
	KindArray
	KindObject
)

const (
	MaxNodes   = 8192
	MaxStrBuf  = 131072
	MaxDepth   = 64
)

type DomNode struct {
	Kind        NodeKind
	KeyOff      uint32
	KeyLen      uint32
	StrOff      uint32
	StrLen      uint32
	IntVal      int64
	FloatBits   uint64
	FirstChild  int32
	LastChild   int32
	NextSibling int32
	ChildCount  uint32
}

type DomArena struct {
	Nodes     [MaxNodes]DomNode
	NodeCount int32
	StrData   [MaxStrBuf]byte
	StrLen    uint32
}

func (a *DomArena) Reset() {
	a.NodeCount = 0
	a.StrLen = 0
}

func (a *DomArena) AllocNode(kind NodeKind) (int32, bool) {
	if a.NodeCount >= MaxNodes {
		return -1, false
	}
	id := a.NodeCount
	a.NodeCount++
	a.Nodes[id] = DomNode{
		Kind:        kind,
		FirstChild:  -1,
		LastChild:   -1,
		NextSibling: -1,
	}
	return id, true
}

func (a *DomArena) AppendChild(parent, child int32) {
	p := &a.Nodes[parent]
	if p.FirstChild == -1 {
		p.FirstChild = child
		p.LastChild = child
	} else {
		a.Nodes[p.LastChild].NextSibling = child
		p.LastChild = child
	}
	p.ChildCount++
}

func (a *DomArena) Str(off, length uint32) []byte {
	return a.StrData[off : off+length]
}

func fnvU64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= v & 0xFF
		h *= 1099511628211
		v >>= 8
	}
	return h
}

func fnvBytes(h uint64, b []byte) uint64 {
	h = fnvU64(h, uint64(len(b)))
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func (a *DomArena) HashSubtree(nodeID int32, h uint64) uint64 {
	if nodeID < 0 || nodeID >= a.NodeCount {
		return fnvU64(h, 0xBAD)
	}
	n := &a.Nodes[nodeID]
	h = fnvU64(h, uint64(n.Kind))
	if n.KeyLen > 0 {
		h = fnvBytes(h, a.Str(n.KeyOff, n.KeyLen))
	}
	switch n.Kind {
	case KindNull, KindFalse, KindTrue:
		// kind already hashed
	case KindInt:
		h = fnvU64(h, uint64(n.IntVal))
	case KindFloat:
		f := math.Float64frombits(n.FloatBits)
		if f == 0 {
			h = fnvU64(h, 0)
		} else {
			h = fnvU64(h, n.FloatBits)
		}
	case KindString:
		h = fnvBytes(h, a.Str(n.StrOff, n.StrLen))
	case KindArray, KindObject:
		h = fnvU64(h, uint64(n.ChildCount))
		ch := n.FirstChild
		for ch != -1 {
			h = a.HashSubtree(ch, h)
			ch = a.Nodes[ch].NextSibling
		}
	}
	return h
}

func matchPointerSegment(key []byte, seg string) bool {
	// Compare unescaped RFC 6901 segment (~1 -> /, ~0 -> ~) against key bytes
	ki := 0
	for si := 0; si < len(seg); si++ {
		var want byte = seg[si]
		if want == '~' && si+1 < len(seg) {
			if seg[si+1] == '1' {
				want = '/'
				si++
			} else if seg[si+1] == '0' {
				want = '~'
				si++
			}
		}
		if ki >= len(key) || key[ki] != want {
			return false
		}
		ki++
	}
	return ki == len(key)
}

func (a *DomArena) QueryPointer(root int32, ptr string) int32 {
	if root < 0 {
		return -1
	}
	if ptr == "" {
		return root
	}
	if ptr[0] != '/' {
		return -1
	}
	cur := root
	i := 1
	for i <= len(ptr) {
		end := i
		for end < len(ptr) && ptr[end] != '/' {
			end++
		}
		seg := ptr[i:end]
		node := &a.Nodes[cur]
		if node.Kind == KindObject {
			ch := node.FirstChild
			found := int32(-1)
			for ch != -1 {
				if matchPointerSegment(a.Str(a.Nodes[ch].KeyOff, a.Nodes[ch].KeyLen), seg) {
					found = ch
					break
				}
				ch = a.Nodes[ch].NextSibling
			}
			if found == -1 {
				return -1
			}
			cur = found
		} else if node.Kind == KindArray {
			if len(seg) == 0 || (len(seg) > 1 && seg[0] == '0') {
				return -1
			}
			idx := uint32(0)
			for k := 0; k < len(seg); k++ {
				if seg[k] < '0' || seg[k] > '9' {
					return -1
				}
				idx = idx*10 + uint32(seg[k]-'0')
			}
			if idx >= node.ChildCount {
				return -1
			}
			ch := node.FirstChild
			for step := uint32(0); step < idx && ch != -1; step++ {
				ch = a.Nodes[ch].NextSibling
			}
			if ch == -1 {
				return -1
			}
			cur = ch
		} else {
			return -1
		}
		if end == len(ptr) {
			break
		}
		i = end + 1
	}
	return cur
}
