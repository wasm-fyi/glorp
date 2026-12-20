package main

const (
	MaxOrder2Contexts = 16384
	TotalContexts     = 1 + 256 + MaxOrder2Contexts
	MaxFreqEntries    = 131072
	MaxContextTotal   = 4096
	Order2HashSize    = 32768 // power of 2
)

type FreqEntry struct {
	sym  byte
	pad  byte
	freq uint16
	next int32
}

type ContextNode struct {
	key        uint32 // (prev2 << 8) | prev1 for order-2
	listHead   int32
	totalFreq  uint16
	numSymbols uint16
}

// ExclMask is a 256-bit exclusion bitset across context fallback levels.
type ExclMask [4]uint64

func (m *ExclMask) Clear() {
	m[0], m[1], m[2], m[3] = 0, 0, 0, 0
}

func (m *ExclMask) Set(s byte) {
	m[s>>6] |= uint64(1) << (s & 63)
}

func (m *ExclMask) Has(s byte) bool {
	return (m[s>>6] & (uint64(1) << (s & 63))) != 0
}

func (m *ExclMask) RemainingCount() uint32 {
	var used int
	for i := 0; i < 4; i++ {
		x := m[i]
		for x != 0 {
			x &= x - 1
			used++
		}
	}
	return uint32(256 - used)
}

// PPMModel implements order-2-to-order-(-1) PPM-C modeling in fixed memory pools.
type PPMModel struct {
	nodes       [TotalContexts]ContextNode
	entries     [MaxFreqEntries]FreqEntry
	o2Hash      [Order2HashSize]int32
	nextNode    int32
	nextEntry   int32
	excl        ExclMask
	order2Count int32
	escapeCount uint32
	orderM1Hits uint32
}

func (m *PPMModel) Reset() {
	for i := 0; i < 257; i++ {
		m.nodes[i] = ContextNode{listHead: -1}
	}
	for i := 0; i < Order2HashSize; i++ {
		m.o2Hash[i] = -1
	}
	m.nextNode = 257
	m.nextEntry = 0
	m.order2Count = 0
	m.escapeCount = 0
	m.orderM1Hits = 0
}

func hashOrder2Key(key uint32) uint32 {
	x := key * 0x9E3779B1
	x ^= x >> 16
	return x & (Order2HashSize - 1)
}

func (m *PPMModel) findOrder2(prev2, prev1 byte) int32 {
	key := (uint32(prev2) << 8) | uint32(prev1)
	slot := hashOrder2Key(key)
	for probe := uint32(0); probe < 64; probe++ {
		idx := m.o2Hash[(slot+probe)&(Order2HashSize-1)]
		if idx < 0 {
			return -1
		}
		if m.nodes[idx].key == key {
			return idx
		}
	}
	return -1
}

func (m *PPMModel) getOrCreateOrder2(prev2, prev1 byte) int32 {
	key := (uint32(prev2) << 8) | uint32(prev1)
	slot := hashOrder2Key(key)
	for probe := uint32(0); probe < 64; probe++ {
		pos := (slot + probe) & (Order2HashSize - 1)
		idx := m.o2Hash[pos]
		if idx < 0 {
			if m.nextNode >= TotalContexts {
				return -1
			}
			newIdx := m.nextNode
			m.nextNode++
			m.order2Count++
			m.nodes[newIdx] = ContextNode{key: key, listHead: -1}
			m.o2Hash[pos] = newIdx
			return newIdx
		}
		if m.nodes[idx].key == key {
			return idx
		}
	}
	return -1
}

func (m *PPMModel) incrementContext(ctxIdx int32, sym byte) {
	if ctxIdx < 0 {
		return
	}
	node := &m.nodes[ctxIdx]
	prev := int32(-1)
	cur := node.listHead
	for cur != -1 {
		if m.entries[cur].sym == sym {
			m.entries[cur].freq++
			node.totalFreq++
			// Move-to-front heuristic for faster lookup on frequent symbols
			if prev != -1 {
				m.entries[prev].next = m.entries[cur].next
				m.entries[cur].next = node.listHead
				node.listHead = cur
			}
			if node.totalFreq >= MaxContextTotal {
				m.rescaleContext(node)
			}
			return
		}
		prev = cur
		cur = m.entries[cur].next
	}

	if m.nextEntry >= MaxFreqEntries {
		return
	}
	eIdx := m.nextEntry
	m.nextEntry++
	m.entries[eIdx] = FreqEntry{
		sym:  sym,
		freq: 1,
		next: node.listHead,
	}
	node.listHead = eIdx
	node.numSymbols++
	node.totalFreq++
	if node.totalFreq >= MaxContextTotal {
		m.rescaleContext(node)
	}
}

func (m *PPMModel) rescaleContext(node *ContextNode) {
	var newTotal uint16
	cur := node.listHead
	for cur != -1 {
		f := (m.entries[cur].freq + 1) >> 1
		if f == 0 {
			f = 1
		}
		m.entries[cur].freq = f
		newTotal += f
		cur = m.entries[cur].next
	}
	node.totalFreq = newTotal
}

func (m *PPMModel) collectContextSum(ctxIdx int32) uint32 {
	var sum uint32
	cur := m.nodes[ctxIdx].listHead
	for cur != -1 {
		e := m.entries[cur]
		if !m.excl.Has(e.sym) {
			sum += uint32(e.freq)
		}
		cur = e.next
	}
	return sum
}

func (m *PPMModel) excludeContextSymbols(ctxIdx int32) {
	cur := m.nodes[ctxIdx].listHead
	for cur != -1 {
		m.excl.Set(m.entries[cur].sym)
		cur = m.entries[cur].next
	}
}

func (m *PPMModel) gatherContexts(pos int, prev2, prev1 byte) ([3]int32, int) {
	var ctxs [3]int32
	n := 0
	if pos >= 2 {
		if idx := m.findOrder2(prev2, prev1); idx >= 0 {
			ctxs[n] = idx
			n++
		}
	}
	if pos >= 1 {
		ctxs[n] = 1 + int32(prev1)
		n++
	}
	ctxs[n] = 0
	n++
	return ctxs, n
}

func (m *PPMModel) updateContexts(pos int, prev2, prev1, sym byte) {
	m.incrementContext(0, sym)
	if pos >= 1 {
		m.incrementContext(1+int32(prev1), sym)
	}
	if pos >= 2 {
		o2 := m.getOrCreateOrder2(prev2, prev1)
		if o2 >= 0 {
			m.incrementContext(o2, sym)
		}
	}
}

func (m *PPMModel) EncodeSymbol(enc *ArithEncoder, pos int, prev2, prev1, sym byte) {
	m.excl.Clear()
	ctxs, n := m.gatherContexts(pos, prev2, prev1)

	matched := false
	for i := 0; i < n; i++ {
		cIdx := ctxs[i]
		node := &m.nodes[cIdx]
		if node.numSymbols == 0 {
			continue
		}
		nonExclTotal := m.collectContextSum(cIdx)
		if nonExclTotal == 0 {
			continue
		}
		esc := uint32(node.numSymbols)
		tot := nonExclTotal + esc

		var cum uint32
		found := false
		cur := node.listHead
		for cur != -1 {
			e := m.entries[cur]
			if !m.excl.Has(e.sym) {
				f := uint32(e.freq)
				if e.sym == sym {
					enc.Encode(cum, cum+f, tot)
					found = true
					break
				}
				cum += f
			}
			cur = e.next
		}
		if found {
			matched = true
			break
		}
		enc.Encode(nonExclTotal, tot, tot)
		m.escapeCount++
		m.excludeContextSymbols(cIdx)
	}

	if !matched {
		rem := m.excl.RemainingCount()
		var rank uint32
		for s := 0; s < int(sym); s++ {
			if !m.excl.Has(byte(s)) {
				rank++
			}
		}
		enc.Encode(rank, rank+1, rem)
		m.orderM1Hits++
	}

	m.updateContexts(pos, prev2, prev1, sym)
}

func (m *PPMModel) DecodeSymbol(dec *ArithDecoder, pos int, prev2, prev1 byte) byte {
	m.excl.Clear()
	ctxs, n := m.gatherContexts(pos, prev2, prev1)

	var sym byte
	matched := false
	for i := 0; i < n; i++ {
		cIdx := ctxs[i]
		node := &m.nodes[cIdx]
		if node.numSymbols == 0 {
			continue
		}
		nonExclTotal := m.collectContextSum(cIdx)
		if nonExclTotal == 0 {
			continue
		}
		esc := uint32(node.numSymbols)
		tot := nonExclTotal + esc
		target := dec.GetTarget(tot)

		if target >= nonExclTotal {
			dec.Decode(nonExclTotal, tot, tot)
			m.excludeContextSymbols(cIdx)
			continue
		}

		var cum uint32
		cur := node.listHead
		for cur != -1 {
			e := m.entries[cur]
			if !m.excl.Has(e.sym) {
				f := uint32(e.freq)
				if target < cum+f {
					dec.Decode(cum, cum+f, tot)
					sym = e.sym
					matched = true
					break
				}
				cum += f
			}
			cur = e.next
		}
		if matched {
			break
		}
	}

	if !matched {
		rem := m.excl.RemainingCount()
		rank := dec.GetTarget(rem)
		dec.Decode(rank, rank+1, rem)
		var count uint32
		for s := 0; s < 256; s++ {
			if !m.excl.Has(byte(s)) {
				if count == rank {
					sym = byte(s)
					break
				}
				count++
			}
		}
	}

	m.updateContexts(pos, prev2, prev1, sym)
	return sym
}

func (m *PPMModel) Compress(src, dst []byte, enc *ArithEncoder) int {
	m.Reset()
	enc.Reset(dst)
	var prev1, prev2 byte
	for i, b := range src {
		m.EncodeSymbol(enc, i, prev2, prev1, b)
		prev2 = prev1
		prev1 = b
	}
	return enc.Finish()
}

func (m *PPMModel) Decompress(src []byte, dst []byte, outLen int, dec *ArithDecoder) {
	m.Reset()
	dec.Reset(src)
	var prev1, prev2 byte
	for i := 0; i < outLen; i++ {
		b := m.DecodeSymbol(dec, i, prev2, prev1)
		dst[i] = b
		prev2 = prev1
		prev1 = b
	}
}
