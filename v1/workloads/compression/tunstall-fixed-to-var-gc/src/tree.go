package main

const (
	MaxAlphabet  = 32
	MaxCodewords = 4096
	MaxTreeNodes = 8192
	MaxPhraseBuf = 65536
	ProbOne      = uint64(1) << 30
)

type TreeNode struct {
	prob     uint64
	parent   int32
	symIdx   int32
	isLeaf   bool
	codeword int32
	depth    uint32
}

type PhraseEntry struct {
	offset uint32
	length uint32
}

type LeafHeap struct {
	nodes []int32
	tree  *TunstallTree
}

func (h *LeafHeap) Push(nodeIdx int32) {
	h.nodes = append(h.nodes, nodeIdx)
	i := len(h.nodes) - 1
	for i > 0 {
		p := (i - 1) >> 1
		if !h.greater(i, p) {
			break
		}
		h.nodes[i], h.nodes[p] = h.nodes[p], h.nodes[i]
		i = p
	}
}

func (h *LeafHeap) Pop() int32 {
	top := h.nodes[0]
	last := len(h.nodes) - 1
	h.nodes[0] = h.nodes[last]
	h.nodes = h.nodes[:last]
	n := len(h.nodes)
	i := 0
	for {
		left := (i << 1) + 1
		if left >= n {
			break
		}
		best := left
		right := left + 1
		if right < n && h.greater(right, left) {
			best = right
		}
		if !h.greater(best, i) {
			break
		}
		h.nodes[i], h.nodes[best] = h.nodes[best], h.nodes[i]
		i = best
	}
	return top
}

func (h *LeafHeap) greater(a, b int) bool {
	na := h.tree.nodes[h.nodes[a]]
	nb := h.tree.nodes[h.nodes[b]]
	if na.prob != nb.prob {
		return na.prob > nb.prob
	}
	return h.nodes[a] < h.nodes[b]
}

type TunstallTree struct {
	alphabetSize int
	codeBits     int
	maxCodewords int
	symToIdx     [256]int32
	idxToSym     [MaxAlphabet]byte
	symProb      [MaxAlphabet]uint64

	nodes     [MaxTreeNodes]TreeNode
	children  [MaxTreeNodes][MaxAlphabet]int32
	numNodes  int
	numLeaves int

	phrases   [MaxCodewords]PhraseEntry
	phraseMem [MaxPhraseBuf]byte
	phraseTop uint32

	heapBuf [MaxCodewords + MaxAlphabet]int32
}

func (t *TunstallTree) Build(src []byte, codeBits int) bool {
	if len(src) == 0 || codeBits < 4 || codeBits > 12 {
		return false
	}
	t.codeBits = codeBits
	t.maxCodewords = 1 << codeBits

	var counts [256]uint32
	for _, b := range src {
		counts[b]++
	}

	for i := 0; i < 256; i++ {
		t.symToIdx[i] = -1
	}

	// Collect active symbols sorted by descending frequency (so index 0 is most probable)
	type symFreq struct {
		sym  byte
		freq uint32
	}
	var active [MaxAlphabet]symFreq
	m := 0
	for s := 0; s < 256; s++ {
		if counts[s] > 0 {
			if m >= MaxAlphabet {
				return false
			}
			active[m] = symFreq{sym: byte(s), freq: counts[s]}
			m++
		}
	}
	if m < 2 || m > t.maxCodewords {
		return false
	}

	for i := 1; i < m; i++ {
		key := active[i]
		j := i - 1
		for j >= 0 && (active[j].freq < key.freq || (active[j].freq == key.freq && active[j].sym > key.sym)) {
			active[j+1] = active[j]
			j--
		}
		active[j+1] = key
	}

	t.alphabetSize = m
	total := uint64(len(src))
	for i := 0; i < m; i++ {
		sym := active[i].sym
		t.idxToSym[i] = sym
		t.symToIdx[sym] = int32(i)
		p := (uint64(active[i].freq) * ProbOne) / total
		if p == 0 {
			p = 1
		}
		t.symProb[i] = p
	}

	// Initialize root node 0 and its M initial leaf children
	t.nodes[0] = TreeNode{
		prob:     ProbOne,
		parent:   -1,
		symIdx:   -1,
		isLeaf:   false,
		codeword: -1,
		depth:    0,
	}
	for c := 0; c < m; c++ {
		t.children[0][c] = -1
	}
	t.numNodes = 1
	t.numLeaves = 0

	heap := LeafHeap{
		nodes: t.heapBuf[:0],
		tree:  t,
	}

	for c := 0; c < m; c++ {
		idx := int32(t.numNodes)
		t.numNodes++
		t.nodes[idx] = TreeNode{
			prob:     t.symProb[c],
			parent:   0,
			symIdx:   int32(c),
			isLeaf:   true,
			codeword: -1,
			depth:    1,
		}
		for k := 0; k < m; k++ {
			t.children[idx][k] = -1
		}
		t.children[0][c] = idx
		t.numLeaves++
		heap.Push(idx)
	}

	// Iteratively split highest-probability leaf while total leaves stays <= 2^K
	for t.numLeaves+(m-1) <= t.maxCodewords && t.numNodes+m <= MaxTreeNodes {
		best := heap.Pop()
		t.nodes[best].isLeaf = false
		parentProb := t.nodes[best].prob
		parentDepth := t.nodes[best].depth

		for c := 0; c < m; c++ {
			childIdx := int32(t.numNodes)
			t.numNodes++
			cp := (parentProb * t.symProb[c]) >> 30
			if cp == 0 {
				cp = 1
			}
			t.nodes[childIdx] = TreeNode{
				prob:     cp,
				parent:   best,
				symIdx:   int32(c),
				isLeaf:   true,
				codeword: -1,
				depth:    parentDepth + 1,
			}
			for k := 0; k < m; k++ {
				t.children[childIdx][k] = -1
			}
			t.children[best][c] = childIdx
			heap.Push(childIdx)
		}
		t.numLeaves += m - 1
	}

	// Assign fixed-width K-bit codewords to all leaves and materialize decoded phrase table
	t.phraseTop = 0
	cw := int32(0)
	var revBuf [512]byte
	for i := 1; i < t.numNodes; i++ {
		if !t.nodes[i].isLeaf {
			continue
		}
		t.nodes[i].codeword = cw
		d := int(t.nodes[i].depth)
		if d > len(revBuf) || t.phraseTop+uint32(d) > MaxPhraseBuf {
			return false
		}
		cur := int32(i)
		for k := d - 1; k >= 0; k-- {
			revBuf[k] = t.idxToSym[t.nodes[cur].symIdx]
			cur = t.nodes[cur].parent
		}
		t.phrases[cw] = PhraseEntry{
			offset: t.phraseTop,
			length: uint32(d),
		}
		for k := 0; k < d; k++ {
			t.phraseMem[t.phraseTop] = revBuf[k]
			t.phraseTop++
		}
		cw++
	}

	return int(cw) == t.numLeaves
}
