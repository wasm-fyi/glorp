package main

import "bytes"

// Hexary Merkle Patricia Trie (Ethereum Yellow Paper Appendix D) using a fixed-capacity arena
// with zero heap allocations so repeated benchmark() calls are 100% bounded and idempotent.

type nodeKind uint8

const (
	kindEmpty nodeKind = iota
	kindLeaf
	kindExtension
	kindBranch
)

const (
	maxNodes     = 2048
	maxProofSize = 64
)

type mptNode struct {
	kind     nodeKind
	pathLen  uint8
	path     [66]byte
	valLen   uint16
	val      [128]byte
	children [16]int32 // node index or -1
}

type proofNode struct {
	hash [32]byte
	len  uint16
	rlp  [768]byte
}

type mptTrie struct {
	nodes     [maxNodes]mptNode
	nodeCount int32
	root      int32
	dirty     bool

	// Reusable encoding scratch buffers
	rlpArena [maxNodes][768]byte
	rlpLens  [maxNodes]uint16
	payBufs  [72][768]byte
	tmpNib   [128]byte
	tmpHP    [64]byte
}

var (
	gEmptyRLP    = [1]byte{0x80}
	gProveNib    [128]byte
	gVerifyNib   [128]byte
	gVerifyHP    [128]byte
	gVerifyItems [17]rlpItem
)

func (t *mptTrie) reset() {
	t.nodeCount = 0
	t.root = -1
	t.dirty = true
}

func (t *mptTrie) allocNode(k nodeKind) int32 {
	if t.nodeCount >= maxNodes {
		return -1
	}
	idx := t.nodeCount
	t.nodeCount++
	n := &t.nodes[idx]
	n.kind = k
	n.pathLen = 0
	n.valLen = 0
	for i := 0; i < 16; i++ {
		n.children[i] = -1
	}
	return idx
}

func commonPrefixLen(a, b []byte) int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	i := 0
	for i < n && a[i] == b[i] {
		i++
	}
	return i
}

func (t *mptTrie) insert(key, val []byte) {
	nlen := keyToNibbles(key, t.tmpNib[:])
	t.root = t.insertNode(t.root, t.tmpNib[:nlen], val)
	t.dirty = true
}

func (t *mptTrie) insertNode(nodeIdx int32, path []byte, val []byte) int32 {
	if nodeIdx == -1 {
		leaf := t.allocNode(kindLeaf)
		t.nodes[leaf].pathLen = uint8(len(path))
		copy(t.nodes[leaf].path[:], path)
		t.nodes[leaf].valLen = uint16(len(val))
		copy(t.nodes[leaf].val[:], val)
		return leaf
	}

	n := &t.nodes[nodeIdx]
	switch n.kind {
	case kindLeaf:
		nPath := n.path[:n.pathLen]
		cpl := commonPrefixLen(nPath, path)
		if cpl == len(nPath) && cpl == len(path) {
			n.valLen = uint16(len(val))
			copy(n.val[:], val)
			return nodeIdx
		}
		branch := t.allocNode(kindBranch)
		if cpl == len(nPath) {
			t.nodes[branch].valLen = n.valLen
			copy(t.nodes[branch].val[:], n.val[:n.valLen])
		} else {
			rem := nPath[cpl+1:]
			cLeaf := t.allocNode(kindLeaf)
			t.nodes[cLeaf].pathLen = uint8(len(rem))
			copy(t.nodes[cLeaf].path[:], rem)
			t.nodes[cLeaf].valLen = n.valLen
			copy(t.nodes[cLeaf].val[:], n.val[:n.valLen])
			t.nodes[branch].children[nPath[cpl]] = cLeaf
		}
		if cpl == len(path) {
			t.nodes[branch].valLen = uint16(len(val))
			copy(t.nodes[branch].val[:], val)
		} else {
			rem := path[cpl+1:]
			cLeaf := t.allocNode(kindLeaf)
			t.nodes[cLeaf].pathLen = uint8(len(rem))
			copy(t.nodes[cLeaf].path[:], rem)
			t.nodes[cLeaf].valLen = uint16(len(val))
			copy(t.nodes[cLeaf].val[:], val)
			t.nodes[branch].children[path[cpl]] = cLeaf
		}
		if cpl > 0 {
			ext := t.allocNode(kindExtension)
			t.nodes[ext].pathLen = uint8(cpl)
			copy(t.nodes[ext].path[:], path[:cpl])
			t.nodes[ext].children[0] = branch
			return ext
		}
		return branch

	case kindExtension:
		nPath := n.path[:n.pathLen]
		cpl := commonPrefixLen(nPath, path)
		if cpl == len(nPath) {
			n.children[0] = t.insertNode(n.children[0], path[cpl:], val)
			return nodeIdx
		}
		branch := t.allocNode(kindBranch)
		if cpl+1 < len(nPath) {
			subExt := t.allocNode(kindExtension)
			rem := nPath[cpl+1:]
			t.nodes[subExt].pathLen = uint8(len(rem))
			copy(t.nodes[subExt].path[:], rem)
			t.nodes[subExt].children[0] = n.children[0]
			t.nodes[branch].children[nPath[cpl]] = subExt
		} else {
			t.nodes[branch].children[nPath[cpl]] = n.children[0]
		}
		if cpl == len(path) {
			t.nodes[branch].valLen = uint16(len(val))
			copy(t.nodes[branch].val[:], val)
		} else {
			cLeaf := t.allocNode(kindLeaf)
			rem := path[cpl+1:]
			t.nodes[cLeaf].pathLen = uint8(len(rem))
			copy(t.nodes[cLeaf].path[:], rem)
			t.nodes[cLeaf].valLen = uint16(len(val))
			copy(t.nodes[cLeaf].val[:], val)
			t.nodes[branch].children[path[cpl]] = cLeaf
		}
		if cpl > 0 {
			n.pathLen = uint8(cpl)
			n.children[0] = branch
			return nodeIdx
		}
		return branch

	case kindBranch:
		if len(path) == 0 {
			n.valLen = uint16(len(val))
			copy(n.val[:], val)
			return nodeIdx
		}
		nib := path[0]
		n.children[nib] = t.insertNode(n.children[nib], path[1:], val)
		return nodeIdx
	}
	return nodeIdx
}

func (t *mptTrie) delete(key []byte) {
	nlen := keyToNibbles(key, t.tmpNib[:])
	t.root = t.deleteNode(t.root, t.tmpNib[:nlen])
	t.dirty = true
}

func (t *mptTrie) deleteNode(nodeIdx int32, path []byte) int32 {
	if nodeIdx == -1 {
		return -1
	}
	n := &t.nodes[nodeIdx]
	switch n.kind {
	case kindLeaf:
		if bytes.Equal(n.path[:n.pathLen], path) {
			return -1
		}
		return nodeIdx

	case kindExtension:
		nPath := n.path[:n.pathLen]
		if len(path) < len(nPath) || !bytes.Equal(nPath, path[:len(nPath)]) {
			return nodeIdx
		}
		child := t.deleteNode(n.children[0], path[len(nPath):])
		if child == -1 {
			return -1
		}
		cNode := &t.nodes[child]
		if cNode.kind == kindLeaf {
			merged := t.allocNode(kindLeaf)
			copy(t.nodes[merged].path[:], nPath)
			copy(t.nodes[merged].path[n.pathLen:], cNode.path[:cNode.pathLen])
			t.nodes[merged].pathLen = n.pathLen + cNode.pathLen
			t.nodes[merged].valLen = cNode.valLen
			copy(t.nodes[merged].val[:], cNode.val[:cNode.valLen])
			return merged
		}
		if cNode.kind == kindExtension {
			merged := t.allocNode(kindExtension)
			copy(t.nodes[merged].path[:], nPath)
			copy(t.nodes[merged].path[n.pathLen:], cNode.path[:cNode.pathLen])
			t.nodes[merged].pathLen = n.pathLen + cNode.pathLen
			t.nodes[merged].children[0] = cNode.children[0]
			return merged
		}
		n.children[0] = child
		return nodeIdx

	case kindBranch:
		if len(path) == 0 {
			n.valLen = 0
		} else {
			nib := path[0]
			n.children[nib] = t.deleteNode(n.children[nib], path[1:])
		}
		nonEmpty := 0
		lastIdx := -1
		for i := 0; i < 16; i++ {
			if n.children[i] != -1 {
				nonEmpty++
				lastIdx = i
			}
		}
		if n.valLen > 0 {
			nonEmpty++
		}
		if nonEmpty == 0 {
			return -1
		}
		if nonEmpty == 1 {
			if n.valLen > 0 {
				leaf := t.allocNode(kindLeaf)
				t.nodes[leaf].pathLen = 0
				t.nodes[leaf].valLen = n.valLen
				copy(t.nodes[leaf].val[:], n.val[:n.valLen])
				return leaf
			}
			child := n.children[lastIdx]
			cNode := &t.nodes[child]
			if cNode.kind == kindLeaf {
				leaf := t.allocNode(kindLeaf)
				t.nodes[leaf].path[0] = byte(lastIdx)
				copy(t.nodes[leaf].path[1:], cNode.path[:cNode.pathLen])
				t.nodes[leaf].pathLen = 1 + cNode.pathLen
				t.nodes[leaf].valLen = cNode.valLen
				copy(t.nodes[leaf].val[:], cNode.val[:cNode.valLen])
				return leaf
			}
			if cNode.kind == kindExtension {
				ext := t.allocNode(kindExtension)
				t.nodes[ext].path[0] = byte(lastIdx)
				copy(t.nodes[ext].path[1:], cNode.path[:cNode.pathLen])
				t.nodes[ext].pathLen = 1 + cNode.pathLen
				t.nodes[ext].children[0] = cNode.children[0]
				return ext
			}
			ext := t.allocNode(kindExtension)
			t.nodes[ext].path[0] = byte(lastIdx)
			t.nodes[ext].pathLen = 1
			t.nodes[ext].children[0] = child
			return ext
		}
		return nodeIdx
	}
	return nodeIdx
}

func (t *mptTrie) encodeNode(nodeIdx int32, depth int) []byte {
	if nodeIdx < 0 || nodeIdx >= t.nodeCount || depth >= 72 {
		return nil
	}
	n := &t.nodes[nodeIdx]
	pay := t.payBufs[depth][:]
	pos := 0

	switch n.kind {
	case kindLeaf:
		hpLen := compactEncode(n.path[:n.pathLen], true, t.tmpHP[:])
		pos = writeRLPBytes(pay, pos, t.tmpHP[:hpLen])
		pos = writeRLPBytes(pay, pos, n.val[:n.valLen])

	case kindExtension:
		hpLen := compactEncode(n.path[:n.pathLen], false, t.tmpHP[:])
		pos = writeRLPBytes(pay, pos, t.tmpHP[:hpLen])
		childRLP := t.encodeNode(n.children[0], depth+1)
		if len(childRLP) < 32 {
			copy(pay[pos:], childRLP)
			pos += len(childRLP)
		} else {
			h := keccak256(childRLP)
			pos = writeRLPBytes(pay, pos, h[:])
		}

	case kindBranch:
		for i := 0; i < 16; i++ {
			if n.children[i] == -1 {
				pay[pos] = 0x80
				pos++
			} else {
				childRLP := t.encodeNode(n.children[i], depth+1)
				if len(childRLP) < 32 {
					copy(pay[pos:], childRLP)
					pos += len(childRLP)
				} else {
					h := keccak256(childRLP)
					pos = writeRLPBytes(pay, pos, h[:])
				}
			}
		}
		pos = writeRLPBytes(pay, pos, n.val[:n.valLen])
	}

	totalLen := writeRLPList(t.rlpArena[nodeIdx][:], pay[:pos])
	t.rlpLens[nodeIdx] = uint16(totalLen)
	return t.rlpArena[nodeIdx][:totalLen]
}

func (t *mptTrie) rootHash() [32]byte {
	if t.root == -1 {
		t.dirty = false
		return keccak256(gEmptyRLP[:])
	}
	enc := t.encodeNode(t.root, 0)
	t.dirty = false
	return keccak256(enc)
}

func (t *mptTrie) prove(key []byte, proofOut *[maxProofSize]proofNode) int {
	if t.root == -1 {
		return 0
	}
	if t.dirty {
		t.encodeNode(t.root, 0)
		t.dirty = false
	}
	nlen := keyToNibbles(key, gProveNib[:])
	path := gProveNib[:nlen]

	cnt := 0
	cur := t.root
	isRoot := true

	for cur != -1 {
		enc := t.rlpArena[cur][:t.rlpLens[cur]]
		if isRoot || len(enc) >= 32 {
			if cnt < maxProofSize {
				proofOut[cnt].hash = keccak256(enc)
				proofOut[cnt].len = uint16(len(enc))
				copy(proofOut[cnt].rlp[:], enc)
				cnt++
			}
		}
		isRoot = false

		n := &t.nodes[cur]
		switch n.kind {
		case kindLeaf:
			cur = -1
		case kindExtension:
			nPath := n.path[:n.pathLen]
			if len(path) < len(nPath) || !bytes.Equal(nPath, path[:len(nPath)]) {
				cur = -1
			} else {
				path = path[len(nPath):]
				cur = n.children[0]
			}
		case kindBranch:
			if len(path) == 0 {
				cur = -1
			} else {
				c := n.children[path[0]]
				path = path[1:]
				cur = c
			}
		}
	}
	return cnt
}

func findProofNode(proof []proofNode, hash [32]byte) ([]byte, bool) {
	for i := range proof {
		if proof[i].hash == hash {
			return proof[i].rlp[:proof[i].len], true
		}
	}
	return nil, false
}

// verifyMPTProof verifies an Ethereum MPT inclusion or exclusion proof against rootHash.
func verifyMPTProof(rootHash [32]byte, key []byte, proof []proofNode) ([]byte, bool, bool) {
	emptyRoot := keccak256(gEmptyRLP[:])
	if rootHash == emptyRoot {
		return nil, false, true
	}

	nlen := keyToNibbles(key, gVerifyNib[:])
	path := gVerifyNib[:nlen]

	wantHash := rootHash
	var inlineRLP []byte
	useInline := false

	for {
		var nodeRLP []byte
		if useInline {
			nodeRLP = inlineRLP
			useInline = false
		} else {
			var ok bool
			nodeRLP, ok = findProofNode(proof, wantHash)
			if !ok {
				return nil, false, false
			}
			if keccak256(nodeRLP) != wantHash {
				return nil, false, false
			}
		}

		cnt, ok := decodeRLPListItems(nodeRLP, gVerifyItems[:])
		if !ok {
			return nil, false, false
		}

		if cnt == 2 {
			hpLen, isLeaf, ok2 := compactDecode(gVerifyItems[0].payload, gVerifyHP[:])
			if !ok2 {
				return nil, false, false
			}
			nodePath := gVerifyHP[:hpLen]
			if isLeaf {
				if bytes.Equal(path, nodePath) {
					return gVerifyItems[1].payload, true, true
				}
				return nil, false, true
			}
			if len(path) < len(nodePath) || !bytes.Equal(nodePath, path[:len(nodePath)]) {
				return nil, false, true
			}
			path = path[len(nodePath):]
			child := gVerifyItems[1]
			if child.isList {
				inlineRLP = child.raw
				useInline = true
			} else if len(child.payload) == 32 {
				copy(wantHash[:], child.payload)
			} else {
				return nil, false, false
			}
		} else if cnt == 17 {
			if len(path) == 0 {
				val := gVerifyItems[16].payload
				if len(val) == 0 {
					return nil, false, true
				}
				return val, true, true
			}
			slot := path[0]
			path = path[1:]
			child := gVerifyItems[slot]
			if !child.isList && len(child.payload) == 0 {
				return nil, false, true
			}
			if child.isList {
				inlineRLP = child.raw
				useInline = true
			} else if len(child.payload) == 32 {
				copy(wantHash[:], child.payload)
			} else {
				return nil, false, false
			}
		} else {
			return nil, false, false
		}
	}
}
