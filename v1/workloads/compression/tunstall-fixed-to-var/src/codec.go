package main

// Encode parses src variable-length phrases through the Tunstall trie and
// packs fixed-width K-bit codewords into dst.
func (t *TunstallTree) Encode(src, dst []byte) (compBytes int, numCodewords int) {
	var bitAcc uint32
	var bitCnt int
	outPos := 0

	emitCodeword := func(cw uint16) bool {
		bitAcc = (bitAcc << uint(t.codeBits)) | uint32(cw)
		bitCnt += t.codeBits
		for bitCnt >= 8 {
			bitCnt -= 8
			if outPos >= len(dst) {
				return false
			}
			dst[outPos] = byte((bitAcc >> uint(bitCnt)) & 0xFF)
			outPos++
		}
		numCodewords++
		return true
	}

	node := int32(0)
	for _, b := range src {
		idx := t.symToIdx[b]
		if idx < 0 {
			return -1, 0
		}
		node = t.children[node][idx]
		if node < 0 {
			return -1, 0
		}
		if t.nodes[node].isLeaf {
			if !emitCodeword(uint16(t.nodes[node].codeword)) {
				return -1, 0
			}
			node = 0
		}
	}

	// Flush any partial phrase by descending child 0 to a valid leaf
	if node != 0 {
		for !t.nodes[node].isLeaf {
			node = t.children[node][0]
			if node < 0 {
				return -1, 0
			}
		}
		if !emitCodeword(uint16(t.nodes[node].codeword)) {
			return -1, 0
		}
	}

	if bitCnt > 0 {
		if outPos >= len(dst) {
			return -1, 0
		}
		dst[outPos] = byte((bitAcc << uint(8-bitCnt)) & 0xFF)
		outPos++
	}

	return outPos, numCodewords
}

// Decode unpacks fixed-width K-bit codewords and expands dictionary phrases up to origLen.
func (t *TunstallTree) Decode(comp []byte, dst []byte, origLen int) bool {
	var bitAcc uint32
	var bitCnt int
	inPos := 0
	outPos := 0
	mask := uint32((1 << t.codeBits) - 1)

	for outPos < origLen {
		for bitCnt < t.codeBits {
			if inPos >= len(comp) {
				return false
			}
			bitAcc = (bitAcc << 8) | uint32(comp[inPos])
			inPos++
			bitCnt += 8
		}
		bitCnt -= t.codeBits
		cw := int((bitAcc >> uint(bitCnt)) & mask)
		if cw >= t.numLeaves {
			return false
		}
		pe := t.phrases[cw]
		take := int(pe.length)
		if outPos+take > origLen {
			take = origLen - outPos
		}
		for k := 0; k < take; k++ {
			dst[outPos] = t.phraseMem[pe.offset+uint32(k)]
			outPos++
		}
	}
	return true
}
