package main

import (
	"strings"
)

type NodeType uint8

const (
	NodeStatic NodeType = iota
	NodeRoot
	NodeParam
	NodeCatchAll
)

type Method uint8

const (
	MethodGET Method = iota
	MethodPOST
	MethodPUT
	MethodDELETE
	MethodPATCH
	MethodOPTIONS
	MethodHEAD
	NumMethods
)

const (
	MaxNodes       = 2048
	MaxChildren    = 48
	MaxParams      = 12
	MaxPathBytes   = 256
	MaxIndicesLen  = 48
	MaxChildSlots  = 48
	NoHandler      = uint32(0xFFFFFFFF)
	NoNode         = int16(-1)
)

type Param struct {
	Key   string
	Value string
}

type MatchResult struct {
	HandlerID uint32
	Params    [MaxParams]Param
	NumParams int
	Matched   bool
}

type RadixNode struct {
	path      string
	indices   [MaxIndicesLen]byte
	children  [MaxChildSlots]int16
	numChild  uint8
	wildChild bool
	nType     NodeType
	priority  uint32
	handlerID uint32
}

type Router struct {
	nodes    [MaxNodes]RadixNode
	numNodes int16
	roots    [NumMethods]int16
	errCount uint32
}

func (r *Router) Reset() {
	r.numNodes = 0
	r.errCount = 0
	for i := 0; i < int(NumMethods); i++ {
		r.roots[i] = NoNode
	}
}

func (r *Router) allocNode(path string, nType NodeType) int16 {
	if int(r.numNodes) >= MaxNodes {
		r.errCount++
		return NoNode
	}
	id := r.numNodes
	r.numNodes++
	n := &r.nodes[id]
	n.path = path
	n.numChild = 0
	n.wildChild = false
	n.nType = nType
	n.priority = 0
	n.handlerID = NoHandler
	return id
}

func longestCommonPrefix(a, b string) int {
	maxLen := len(a)
	if len(b) < maxLen {
		maxLen = len(b)
	}
	i := 0
	for i < maxLen && a[i] == b[i] {
		i++
	}
	return i
}

// findWildcard locates the first `:param` or `*catchall` segment in path.
// Returns (wildcard substring, start index, valid).
func findWildcard(path string) (string, int, bool) {
	for start := 0; start < len(path); start++ {
		c := path[start]
		if c != ':' && c != '*' {
			continue
		}
		valid := true
		for end := start + 1; end < len(path); end++ {
			ec := path[end]
			if ec == '/' {
				return path[start:end], start, valid
			}
			if ec == ':' || ec == '*' {
				valid = false
			}
		}
		return path[start:], start, valid
	}
	return "", -1, false
}

func (n *RadixNode) incrementChildPrio(pos int) int {
	cid := n.children[pos]
	// Caller increments priority on child node directly via router.
	return int(cid)
}

func (r *Router) reorderChild(parentID int16, pos int) int {
	p := &r.nodes[parentID]
	cid := p.children[pos]
	r.nodes[cid].priority++
	prio := r.nodes[cid].priority

	newPos := pos
	for newPos > 0 && r.nodes[p.children[newPos-1]].priority < prio {
		p.children[newPos] = p.children[newPos-1]
		newPos--
	}
	if newPos != pos {
		p.children[newPos] = cid
		// Rebuild static indices to match child order (excluding trailing wild child).
		hasWild := p.wildChild
		limit := int(p.numChild)
		if hasWild {
			limit--
		}
		if newPos < limit {
			saved := p.indices[pos]
			for i := pos; i > newPos; i-- {
				p.indices[i] = p.indices[i-1]
			}
			p.indices[newPos] = saved
		}
	}
	return newPos
}

func (r *Router) addChild(parentID int16, idxByte byte, childID int16) {
	p := &r.nodes[parentID]
	if int(p.numChild) >= MaxChildSlots {
		r.errCount++
		return
	}
	pos := int(p.numChild)
	if p.wildChild && pos > 0 {
		// Keep wildcard child at the very end so static children always precede it.
		wildID := p.children[pos-1]
		p.children[pos-1] = childID
		p.children[pos] = wildID
		p.indices[pos-1] = idxByte
		p.numChild++
	} else {
		p.children[pos] = childID
		if idxByte != 0 {
			p.indices[pos] = idxByte
		}
		p.numChild++
	}
}

func (r *Router) AddRoute(method Method, path string, handlerID uint32) bool {
	if len(path) == 0 || path[0] != '/' || int(method) >= int(NumMethods) {
		r.errCount++
		return false
	}
	if r.roots[method] == NoNode {
		rootID := r.allocNode("", NodeRoot)
		if rootID == NoNode {
			return false
		}
		r.roots[method] = rootID
		return r.insertChild(rootID, path, handlerID)
	}

	curID := r.roots[method]
	rem := path

	for {
		cur := &r.nodes[curID]
		cur.priority++

		lcp := longestCommonPrefix(rem, cur.path)

		// Split current node if longest common prefix is shorter than cur.path.
		if lcp < len(cur.path) {
			childID := r.allocNode(cur.path[lcp:], NodeStatic)
			if childID == NoNode {
				return false
			}
			child := &r.nodes[childID]
			child.wildChild = cur.wildChild
			child.numChild = cur.numChild
			child.handlerID = cur.handlerID
			child.priority = cur.priority - 1
			for i := 0; i < int(cur.numChild); i++ {
				child.children[i] = cur.children[i]
				child.indices[i] = cur.indices[i]
			}

			cur.path = cur.path[:lcp]
			cur.children[0] = childID
			cur.indices[0] = r.nodes[childID].path[0]
			cur.numChild = 1
			cur.wildChild = false
			cur.handlerID = NoHandler
		}

		if lcp < len(rem) {
			rem = rem[lcp:]

			if cur.wildChild {
				wildChildID := cur.children[cur.numChild-1]
				wc := &r.nodes[wildChildID]
				// If rem starts with wildcard matching existing wildcard child, descend.
				if rem[0] == ':' || rem[0] == '*' {
					if len(rem) >= len(wc.path) && wc.path == rem[:len(wc.path)] &&
						(len(wc.path) == len(rem) || rem[len(wc.path)] == '/') {
						curID = wildChildID
						continue
					}
					// Conflicting param names at same segment.
					r.errCount++
					return false
				}
			}

			idxc := rem[0]
			// Handle trailing slash after param node.
			if cur.nType == NodeParam && idxc == '/' && cur.numChild == 1 {
				curID = cur.children[0]
				continue
			}

			// Search static children by first byte.
			limit := int(cur.numChild)
			if cur.wildChild {
				limit--
			}
			found := false
			for i := 0; i < limit; i++ {
				if cur.indices[i] == idxc {
					newPos := r.reorderChild(curID, i)
					curID = r.nodes[curID].children[newPos]
					found = true
					break
				}
			}
			if found {
				continue
			}

			// Not found in static children; insert new child if not starting with wildcard.
			if idxc != ':' && idxc != '*' && cur.nType != NodeCatchAll {
				newChildID := r.allocNode("", NodeStatic)
				if newChildID == NoNode {
					return false
				}
				r.addChild(curID, idxc, newChildID)
				curID = newChildID
			} else if cur.wildChild {
				curID = cur.children[cur.numChild-1]
				continue
			}

			return r.insertChild(curID, rem, handlerID)
		}

		// Exact match at cur.
		if cur.handlerID != NoHandler {
			r.errCount++
			return false
		}
		cur.handlerID = handlerID
		return true
	}
}

func (r *Router) insertChild(nodeID int16, path string, handlerID uint32) bool {
	curID := nodeID
	rem := path

	for {
		wild, i, valid := findWildcard(rem)
		if i < 0 {
			break
		}
		if !valid || len(wild) < 2 {
			r.errCount++
			return false
		}

		if wild[0] == ':' {
			if i > 0 {
				r.nodes[curID].path = rem[:i]
				rem = rem[i:]
			}

			if r.nodes[curID].wildChild {
				// Reuse existing param child if name matches.
				existID := r.nodes[curID].children[r.nodes[curID].numChild-1]
				if r.nodes[existID].path == wild {
					curID = existID
					if len(wild) < len(rem) {
						rem = rem[len(wild):]
						nextID := r.allocNode("", NodeStatic)
						if nextID == NoNode {
							return false
						}
						r.addChild(curID, rem[0], nextID)
						curID = nextID
						continue
					}
					break
				}
				r.errCount++
				return false
			}

			paramID := r.allocNode(wild, NodeParam)
			if paramID == NoNode {
				return false
			}
			r.nodes[paramID].priority = 1
			r.addChild(curID, 0, paramID)
			r.nodes[curID].wildChild = true
			curID = paramID

			if len(wild) < len(rem) {
				rem = rem[len(wild):]
				subID := r.allocNode("", NodeStatic)
				if subID == NoNode {
					return false
				}
				r.nodes[subID].priority = 1
				r.addChild(curID, rem[0], subID)
				curID = subID
				continue
			}
			r.nodes[curID].handlerID = handlerID
			return true
		}

		// Catch-all `*name` must be at the end of the path.
		if i+len(wild) != len(rem) {
			r.errCount++
			return false
		}
		if i > 0 && rem[i-1] == '/' {
			// Split at `/` right before `*catchall` (standard httprouter convention).
			r.nodes[curID].path = rem[:i]
			rem = rem[i:]
		} else {
			if i > 0 {
				r.nodes[curID].path = rem[:i]
				rem = rem[i:]
			}
		}

		catchID := r.allocNode(wild, NodeCatchAll)
		if catchID == NoNode {
			return false
		}
		r.nodes[catchID].priority = 1
		r.nodes[catchID].handlerID = handlerID
		r.addChild(curID, 0, catchID)
		r.nodes[curID].wildChild = true
		return true
	}

	r.nodes[curID].path = rem
	r.nodes[curID].handlerID = handlerID
	return true
}

func (r *Router) Lookup(method Method, path string, res *MatchResult) bool {
	res.Matched = false
	res.HandlerID = NoHandler
	res.NumParams = 0
	if int(method) >= int(NumMethods) {
		return false
	}
	rootID := r.roots[method]
	if rootID == NoNode {
		return false
	}
	return r.matchNode(rootID, path, res)
}

// matchNode performs compressed radix lookup with backtracking to wildChild
// when a static branch does not yield a full match.
func (r *Router) matchNode(nodeID int16, rem string, res *MatchResult) bool {
	n := &r.nodes[nodeID]

	switch n.nType {
	case NodeRoot, NodeStatic:
		if len(rem) < len(n.path) || rem[:len(n.path)] != n.path {
			return false
		}
		if len(rem) == len(n.path) {
			if n.handlerID != NoHandler {
				res.HandlerID = n.handlerID
				res.Matched = true
				return true
			}
			// Check if a trailing catchall child (e.g. `*rest` matching empty) exists.
			if n.wildChild {
				wildID := n.children[n.numChild-1]
				wn := &r.nodes[wildID]
				if wn.nType == NodeCatchAll && wn.handlerID != NoHandler {
					if res.NumParams < MaxParams {
						res.Params[res.NumParams] = Param{Key: wn.path[1:], Value: ""}
						res.NumParams++
					}
					res.HandlerID = wn.handlerID
					res.Matched = true
					return true
				}
			}
			return false
		}

		sub := rem[len(n.path):]
		limit := int(n.numChild)
		if n.wildChild {
			limit--
		}
		first := sub[0]
		savedParams := res.NumParams
		for i := 0; i < limit; i++ {
			if n.indices[i] == first {
				if r.matchNode(n.children[i], sub, res) {
					return true
				}
				res.NumParams = savedParams
				break
			}
		}
		if n.wildChild {
			return r.matchNode(n.children[n.numChild-1], sub, res)
		}
		return false

	case NodeParam:
		end := strings.IndexByte(rem, '/')
		if end < 0 {
			end = len(rem)
		}
		if end == 0 {
			return false
		}
		val := rem[:end]
		if res.NumParams < MaxParams {
			res.Params[res.NumParams] = Param{Key: n.path[1:], Value: val}
			res.NumParams++
		}
		if end == len(rem) {
			if n.handlerID != NoHandler {
				res.HandlerID = n.handlerID
				res.Matched = true
				return true
			}
			return false
		}
		sub := rem[end:]
		limit := int(n.numChild)
		if n.wildChild {
			limit--
		}
		first := sub[0]
		savedParams := res.NumParams
		for i := 0; i < limit; i++ {
			if n.indices[i] == first {
				if r.matchNode(n.children[i], sub, res) {
					return true
				}
				res.NumParams = savedParams
				break
			}
		}
		if n.wildChild {
			return r.matchNode(n.children[n.numChild-1], sub, res)
		}
		return false

	case NodeCatchAll:
		if res.NumParams < MaxParams {
			res.Params[res.NumParams] = Param{Key: n.path[1:], Value: rem}
			res.NumParams++
		}
		if n.handlerID != NoHandler {
			res.HandlerID = n.handlerID
			res.Matched = true
			return true
		}
		return false
	}

	return false
}
