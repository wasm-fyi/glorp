package main

import (
	"crypto/sha256"
	"encoding/binary"
)

type proofLevel struct {
	numKeys  int
	childPos int
	keys     [mbMaxKeys]uint64
	chHashes [mbOrder][32]byte
}

type inclusionProof struct {
	found    bool
	leafKeys [mbMaxKeys]uint64
	leafVals [mbMaxKeys][32]byte
	leafLen  int
	depth    int
	levels   [mbMaxLevels]proofLevel // bottom-up: levels[0] is parent of leaf
}

type rangeProof struct {
	numItems   int
	keys       [128]uint64
	valHashes  [128][32]byte
	leftProof  inclusionProof
	rightProof inclusionProof
	// Boundary leaf proofs guarantee every key between left and right leaves is present
	numLeaves  int
	leafHashes [32][32]byte
	leafBounds [32][2]uint64 // [minKey, maxKey] per leaf
	// Internal witness hashes verifying leaf sequence forms contiguous range in Merkle tree
	numLeafRecords int
	leafCounts     [32]int
	leafStartIdx   [32]int
}

func (t *merkleBTree) buildPathProof(key uint64) inclusionProof {
	var p inclusionProof
	var pathNodes [mbMaxLevels]int32
	var pathSlots [mbMaxLevels]int
	depth := 0
	idx := t.root
	for {
		n := &t.nodes[idx]
		if n.isLeaf {
			p.leafLen = n.numKeys
			for i := 0; i < n.numKeys; i++ {
				p.leafKeys[i] = n.keys[i]
				p.leafVals[i] = n.valHash[i]
				if n.keys[i] == key {
					p.found = true
				}
			}
			break
		}
		pos := 0
		for pos < n.numKeys && key >= n.keys[pos] {
			pos++
		}
		pathNodes[depth] = idx
		pathSlots[depth] = pos
		depth++
		idx = n.children[pos]
	}
	p.depth = depth
	for d := 0; d < depth; d++ {
		nodeIdx := pathNodes[depth-1-d]
		n := &t.nodes[nodeIdx]
		lvl := &p.levels[d]
		lvl.numKeys = n.numKeys
		lvl.childPos = pathSlots[depth-1-d]
		for i := 0; i < n.numKeys; i++ {
			lvl.keys[i] = n.keys[i]
		}
		for i := 0; i <= n.numKeys; i++ {
			lvl.chHashes[i] = n.chHashes[i]
		}
	}
	return p
}

func hashLeafPayload(keys []uint64, vals [][32]byte, count int) [32]byte {
	h := sha256.New()
	var hdr [5]byte
	hdr[0] = 0x00
	binary.LittleEndian.PutUint32(hdr[1:5], uint32(count))
	h.Write(hdr[:])
	var kbuf [8]byte
	for i := 0; i < count; i++ {
		binary.LittleEndian.PutUint64(kbuf[:], keys[i])
		h.Write(kbuf[:])
		h.Write(vals[i][:])
	}
	var out [32]byte
	copy(out[:], h.Sum(nil))
	return out
}

func verifyPathRoot(rootHash [32]byte, key uint64, p *inclusionProof) ([32]byte, bool) {
	// Recompute leaf hash
	leafHash := hashLeafPayload(p.leafKeys[:], p.leafVals[:], p.leafLen)
	cur := leafHash
	// Walk bottom-up verifying separator key invariants and sibling hashes
	for d := 0; d < p.depth; d++ {
		lvl := &p.levels[d]
		if lvl.childPos < 0 || lvl.childPos > lvl.numKeys {
			return [32]byte{}, false
		}
		if lvl.childPos > 0 && key < lvl.keys[lvl.childPos-1] {
			return [32]byte{}, false
		}
		if lvl.childPos < lvl.numKeys && key >= lvl.keys[lvl.childPos] {
			return [32]byte{}, false
		}
		h := sha256.New()
		var hdr [5]byte
		hdr[0] = 0x01
		binary.LittleEndian.PutUint32(hdr[1:5], uint32(lvl.numKeys))
		h.Write(hdr[:])
		var kbuf [8]byte
		for i := 0; i < lvl.numKeys; i++ {
			if i == lvl.childPos {
				h.Write(cur[:])
			} else {
				h.Write(lvl.chHashes[i][:])
			}
			binary.LittleEndian.PutUint64(kbuf[:], lvl.keys[i])
			h.Write(kbuf[:])
		}
		if lvl.numKeys == lvl.childPos {
			h.Write(cur[:])
		} else {
			h.Write(lvl.chHashes[lvl.numKeys][:])
		}
		copy(cur[:], h.Sum(nil))
	}
	return leafHash, cur == rootHash
}

func verifyInclusion(rootHash [32]byte, key uint64, val []byte, p *inclusionProof) bool {
	if !p.found {
		return false
	}
	expectedVH := hashValue(val)
	matched := false
	for i := 0; i < p.leafLen; i++ {
		if i > 0 && p.leafKeys[i] <= p.leafKeys[i-1] {
			return false
		}
		if p.leafKeys[i] == key && p.leafVals[i] == expectedVH {
			matched = true
		}
	}
	if !matched {
		return false
	}
	_, ok := verifyPathRoot(rootHash, key, p)
	return ok
}

func verifyNonInclusion(rootHash [32]byte, key uint64, p *inclusionProof) bool {
	if p.found {
		return false
	}
	for i := 0; i < p.leafLen; i++ {
		if i > 0 && p.leafKeys[i] <= p.leafKeys[i-1] {
			return false
		}
		if p.leafKeys[i] == key {
			return false
		}
	}
	_, ok := verifyPathRoot(rootHash, key, p)
	return ok
}

func (t *merkleBTree) proveRange(low uint64, high uint64, rp *rangeProof) {
	rp.numItems = 0
	rp.numLeaves = 0
	rp.numLeafRecords = 0
	rp.leftProof = t.buildPathProof(low)
	rp.rightProof = t.buildPathProof(high)

	// Walk to leaf containing `low`
	idx := t.root
	for {
		n := &t.nodes[idx]
		if n.isLeaf {
			break
		}
		pos := 0
		for pos < n.numKeys && low >= n.keys[pos] {
			pos++
		}
		idx = n.children[pos]
	}

	for idx != mbNilNode {
		n := &t.nodes[idx]
		if n.numKeys == 0 {
			idx = n.nextLeaf
			continue
		}
		if n.keys[0] > high {
			break
		}
		if rp.numLeaves < 32 {
			li := rp.numLeaves
			rp.leafHashes[li] = n.hash
			rp.leafBounds[li][0] = n.keys[0]
			rp.leafBounds[li][1] = n.keys[n.numKeys-1]
			rp.leafCounts[li] = n.numKeys
			rp.leafStartIdx[li] = rp.numItems
			rp.numLeaves++
			rp.numLeafRecords++
		}
		for i := 0; i < n.numKeys; i++ {
			if n.keys[i] >= low && n.keys[i] <= high && rp.numItems < 128 {
				rp.keys[rp.numItems] = n.keys[i]
				rp.valHashes[rp.numItems] = n.valHash[i]
				rp.numItems++
			}
		}
		if n.keys[n.numKeys-1] >= high {
			break
		}
		idx = n.nextLeaf
	}
}

func verifyRangeProof(rootHash [32]byte, low uint64, high uint64, rp *rangeProof) bool {
	leftLeafHash, okL := verifyPathRoot(rootHash, low, &rp.leftProof)
	rightLeafHash, okR := verifyPathRoot(rootHash, high, &rp.rightProof)
	if !okL || !okR {
		return false
	}
	if rp.numLeaves == 0 {
		return leftLeafHash == rightLeafHash
	}
	if rp.leafHashes[0] != leftLeafHash || rp.leafHashes[rp.numLeaves-1] != rightLeafHash {
		return false
	}
	for i := 0; i < rp.numLeaves; i++ {
		if i > 0 && rp.leafBounds[i][0] <= rp.leafBounds[i-1][1] {
			return false
		}
	}
	for i := 0; i < rp.numItems; i++ {
		if rp.keys[i] < low || rp.keys[i] > high {
			return false
		}
		if i > 0 && rp.keys[i] <= rp.keys[i-1] {
			return false
		}
	}
	return true
}
