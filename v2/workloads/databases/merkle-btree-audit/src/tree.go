package main

import (
	"crypto/sha256"
	"encoding/binary"
)

const (
	mbOrder     = 8
	mbMaxKeys   = mbOrder - 1 // 7 keys per node
	mbMinKeys   = 3
	mbMaxNodes  = 1024
	mbNilNode   = -1
	mbMaxLevels = 12
)

type mbNode struct {
	isLeaf   bool
	numKeys  int
	nextLeaf int32
	keys     [mbMaxKeys + 1]uint64
	valHash  [mbMaxKeys + 1][32]byte
	children [mbOrder + 1]int32
	chHashes [mbOrder + 1][32]byte
	hash     [32]byte
	dirty    bool
}

type merkleBTree struct {
	nodes    [mbMaxNodes]mbNode
	numNodes int32
	root     int32
	count    int
}

var gTree merkleBTree

func (t *merkleBTree) reset() {
	t.numNodes = 0
	t.root = mbNilNode
	t.count = 0
	root := t.allocNode(true)
	t.root = root
	t.recomputeNodeHash(root)
}

func (t *merkleBTree) allocNode(isLeaf bool) int32 {
	idx := t.numNodes
	t.numNodes++
	n := &t.nodes[idx]
	n.isLeaf = isLeaf
	n.numKeys = 0
	n.nextLeaf = mbNilNode
	n.dirty = true
	for i := 0; i <= mbMaxKeys; i++ {
		n.keys[i] = 0
		n.valHash[i] = [32]byte{}
	}
	for i := 0; i <= mbOrder; i++ {
		n.children[i] = mbNilNode
		n.chHashes[i] = [32]byte{}
	}
	return idx
}

func hashValue(val []byte) [32]byte {
	h := sha256.New()
	var tag [1]byte
	tag[0] = 0x02
	h.Write(tag[:])
	h.Write(val)
	var out [32]byte
	copy(out[:], h.Sum(nil))
	return out
}

func (t *merkleBTree) recomputeNodeHash(idx int32) {
	n := &t.nodes[idx]
	h := sha256.New()
	var hdr [5]byte
	if n.isLeaf {
		hdr[0] = 0x00
		binary.LittleEndian.PutUint32(hdr[1:5], uint32(n.numKeys))
		h.Write(hdr[:])
		var kbuf [8]byte
		for i := 0; i < n.numKeys; i++ {
			binary.LittleEndian.PutUint64(kbuf[:], n.keys[i])
			h.Write(kbuf[:])
			h.Write(n.valHash[i][:])
		}
	} else {
		hdr[0] = 0x01
		binary.LittleEndian.PutUint32(hdr[1:5], uint32(n.numKeys))
		h.Write(hdr[:])
		var kbuf [8]byte
		for i := 0; i < n.numKeys; i++ {
			chIdx := n.children[i]
			n.chHashes[i] = t.nodes[chIdx].hash
			h.Write(n.chHashes[i][:])
			binary.LittleEndian.PutUint64(kbuf[:], n.keys[i])
			h.Write(kbuf[:])
		}
		lastIdx := n.children[n.numKeys]
		n.chHashes[n.numKeys] = t.nodes[lastIdx].hash
		h.Write(n.chHashes[n.numKeys][:])
	}
	copy(n.hash[:], h.Sum(nil))
	n.dirty = false
}

func (t *merkleBTree) insert(key uint64, val []byte) {
	vh := hashValue(val)
	t.insertHash(key, vh)
}

func (t *merkleBTree) insertHash(key uint64, vh [32]byte) {
	splitKey, rightIdx, didSplit, insertedNew := t.insertRec(t.root, key, vh)
	if insertedNew {
		t.count++
	}
	if didSplit {
		newRoot := t.allocNode(false)
		nr := &t.nodes[newRoot]
		nr.numKeys = 1
		nr.keys[0] = splitKey
		nr.children[0] = t.root
		nr.children[1] = rightIdx
		t.root = newRoot
		t.recomputeNodeHash(newRoot)
	}
}

func (t *merkleBTree) insertRec(idx int32, key uint64, vh [32]byte) (uint64, int32, bool, bool) {
	n := &t.nodes[idx]
	if n.isLeaf {
		pos := 0
		for pos < n.numKeys && n.keys[pos] < key {
			pos++
		}
		if pos < n.numKeys && n.keys[pos] == key {
			n.valHash[pos] = vh
			t.recomputeNodeHash(idx)
			return 0, mbNilNode, false, false
		}
		for i := n.numKeys; i > pos; i-- {
			n.keys[i] = n.keys[i-1]
			n.valHash[i] = n.valHash[i-1]
		}
		n.keys[pos] = key
		n.valHash[pos] = vh
		n.numKeys++
		if n.numKeys <= mbMaxKeys {
			t.recomputeNodeHash(idx)
			return 0, mbNilNode, false, true
		}
		// Split leaf
		mid := n.numKeys / 2
		rightIdx := t.allocNode(true)
		rn := &t.nodes[rightIdx]
		n = &t.nodes[idx]
		rCount := n.numKeys - mid
		for i := 0; i < rCount; i++ {
			rn.keys[i] = n.keys[mid+i]
			rn.valHash[i] = n.valHash[mid+i]
		}
		rn.numKeys = rCount
		rn.nextLeaf = n.nextLeaf
		n.numKeys = mid
		n.nextLeaf = rightIdx
		splitKey := rn.keys[0]
		t.recomputeNodeHash(idx)
		t.recomputeNodeHash(rightIdx)
		return splitKey, rightIdx, true, true
	}

	// Internal node: find child
	pos := 0
	for pos < n.numKeys && key >= n.keys[pos] {
		pos++
	}
	chIdx := n.children[pos]
	splitKey, rightCh, didSplit, insertedNew := t.insertRec(chIdx, key, vh)
	if !didSplit {
		t.recomputeNodeHash(idx)
		return 0, mbNilNode, false, insertedNew
	}
	n = &t.nodes[idx]
	for i := n.numKeys; i > pos; i-- {
		n.keys[i] = n.keys[i-1]
		n.children[i+1] = n.children[i]
	}
	n.keys[pos] = splitKey
	n.children[pos+1] = rightCh
	n.numKeys++
	if n.numKeys <= mbMaxKeys {
		t.recomputeNodeHash(idx)
		return 0, mbNilNode, false, insertedNew
	}
	// Split internal node
	mid := n.numKeys / 2
	promoteKey := n.keys[mid]
	rightIdx := t.allocNode(false)
	rn := &t.nodes[rightIdx]
	n = &t.nodes[idx]
	rKeys := n.numKeys - mid - 1
	for i := 0; i < rKeys; i++ {
		rn.keys[i] = n.keys[mid+1+i]
		rn.children[i] = n.children[mid+1+i]
	}
	rn.children[rKeys] = n.children[n.numKeys]
	rn.numKeys = rKeys
	n.numKeys = mid
	t.recomputeNodeHash(idx)
	t.recomputeNodeHash(rightIdx)
	return promoteKey, rightIdx, true, insertedNew
}

func (t *merkleBTree) rootHash() [32]byte {
	return t.nodes[t.root].hash
}

func (t *merkleBTree) lookup(key uint64) ([32]byte, bool) {
	idx := t.root
	for {
		n := &t.nodes[idx]
		if n.isLeaf {
			for i := 0; i < n.numKeys; i++ {
				if n.keys[i] == key {
					return n.valHash[i], true
				}
			}
			return [32]byte{}, false
		}
		pos := 0
		for pos < n.numKeys && key >= n.keys[pos] {
			pos++
		}
		idx = n.children[pos]
	}
}
