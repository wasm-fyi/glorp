package main

const (
	MaxArity = 4
	btT      = 8
	btMaxKey = 2*btT - 1 // 15
	btMaxChd = 2 * btT   // 16
)

type Tuple struct {
	Cols [MaxArity]int32
}

type BTreeNode struct {
	leaf     bool
	n        int32
	keys     [btMaxKey]Tuple
	children [btMaxChd]int32
}

const MaxPoolNodes = 4096

type BTreePool struct {
	nodes    [MaxPoolNodes]BTreeNode
	len      int32
	freeHead int32
}

func (p *BTreePool) Reset() {
	p.len = 0
	p.freeHead = -1
}

func (p *BTreePool) allocNode(leaf bool) int32 {
	if p.freeHead >= 0 {
		id := p.freeHead
		p.freeHead = p.nodes[id].children[0]
		n := &p.nodes[id]
		n.leaf = leaf
		n.n = 0
		return id
	}
	id := p.len
	if id >= MaxPoolNodes {
		return -1
	}
	p.len++
	n := &p.nodes[id]
	n.leaf = leaf
	n.n = 0
	return id
}

func (p *BTreePool) freeSubtree(idx int32) {
	if idx < 0 {
		return
	}
	n := &p.nodes[idx]
	if !n.leaf {
		k := int(n.n)
		for i := 0; i <= k; i++ {
			p.freeSubtree(n.children[i])
		}
	}
	p.nodes[idx].children[0] = p.freeHead
	p.freeHead = idx
}

type BTree struct {
	pool  *BTreePool
	root  int32
	arity int
	count int
}

func NewBTree(pool *BTreePool, arity int) *BTree {
	return &BTree{
		pool:  pool,
		root:  -1,
		arity: arity,
		count: 0,
	}
}

func (bt *BTree) Clear() {
	if bt.root >= 0 && bt.pool != nil {
		bt.pool.freeSubtree(bt.root)
	}
	bt.root = -1
	bt.count = 0
}

func cmpTuple(a, b Tuple, arity int) int {
	for i := 0; i < arity; i++ {
		if a.Cols[i] < b.Cols[i] {
			return -1
		}
		if a.Cols[i] > b.Cols[i] {
			return 1
		}
	}
	return 0
}

func cmpPrefix(t Tuple, prefix [MaxArity]int32, prefixLen int) int {
	for i := 0; i < prefixLen; i++ {
		if t.Cols[i] < prefix[i] {
			return -1
		}
		if t.Cols[i] > prefix[i] {
			return 1
		}
	}
	return 0
}

func (bt *BTree) Contains(t Tuple) bool {
	cur := bt.root
	for cur >= 0 {
		node := &bt.pool.nodes[cur]
		lo := 0
		hi := int(node.n)
		for lo < hi {
			mid := (lo + hi) >> 1
			c := cmpTuple(node.keys[mid], t, bt.arity)
			if c == 0 {
				return true
			}
			if c < 0 {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		if node.leaf {
			return false
		}
		cur = node.children[lo]
	}
	return false
}

func (bt *BTree) splitChild(parentIdx int32, childSlot int, childIdx int32) {
	zIdx := bt.pool.allocNode(bt.pool.nodes[childIdx].leaf)
	y := &bt.pool.nodes[childIdx]
	z := &bt.pool.nodes[zIdx]
	p := &bt.pool.nodes[parentIdx]

	z.n = btT - 1
	for j := 0; j < btT-1; j++ {
		z.keys[j] = y.keys[j+btT]
	}
	if !y.leaf {
		for j := 0; j < btT; j++ {
			z.children[j] = y.children[j+btT]
		}
	}
	y.n = btT - 1

	for j := int(p.n); j >= childSlot+1; j-- {
		p.children[j+1] = p.children[j]
	}
	p.children[childSlot+1] = zIdx

	for j := int(p.n) - 1; j >= childSlot; j-- {
		p.keys[j+1] = p.keys[j]
	}
	p.keys[childSlot] = y.keys[btT-1]
	p.n++
}

func (bt *BTree) insertNonFull(nodeIdx int32, t Tuple) bool {
	for {
		node := &bt.pool.nodes[nodeIdx]
		lo := 0
		hi := int(node.n)
		for lo < hi {
			mid := (lo + hi) >> 1
			c := cmpTuple(node.keys[mid], t, bt.arity)
			if c == 0 {
				return false
			}
			if c < 0 {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		if node.leaf {
			for j := int(node.n); j > lo; j-- {
				node.keys[j] = node.keys[j-1]
			}
			node.keys[lo] = t
			node.n++
			bt.count++
			return true
		}
		childIdx := node.children[lo]
		if bt.pool.nodes[childIdx].n == btMaxKey {
			bt.splitChild(nodeIdx, lo, childIdx)
			node = &bt.pool.nodes[nodeIdx]
			c := cmpTuple(node.keys[lo], t, bt.arity)
			if c == 0 {
				return false
			}
			if c < 0 {
				lo++
			}
		}
		nodeIdx = bt.pool.nodes[nodeIdx].children[lo]
	}
}

func (bt *BTree) Insert(t Tuple) bool {
	if bt.root < 0 {
		r := bt.pool.allocNode(true)
		bt.pool.nodes[r].keys[0] = t
		bt.pool.nodes[r].n = 1
		bt.root = r
		bt.count = 1
		return true
	}
	if bt.Contains(t) {
		return false
	}
	if bt.pool.nodes[bt.root].n == btMaxKey {
		s := bt.pool.allocNode(false)
		bt.pool.nodes[s].children[0] = bt.root
		bt.splitChild(s, 0, bt.root)
		bt.root = s
	}
	return bt.insertNonFull(bt.root, t)
}

type iterFrame struct {
	nodeIdx int32
	pos     int32
	step    uint8
}

type BTreeIter struct {
	bt        *BTree
	prefix    [MaxArity]int32
	prefixLen int
	frames    [8]iterFrame
	sp        int
}

func (it *BTreeIter) Init(bt *BTree, prefix [MaxArity]int32, prefixLen int) {
	it.bt = bt
	it.prefix = prefix
	it.prefixLen = prefixLen
	it.sp = 0
	if bt.root < 0 {
		return
	}
	if prefixLen == 0 {
		it.frames[0] = iterFrame{nodeIdx: bt.root, pos: 0, step: 0}
		it.sp = 1
		return
	}
	cur := bt.root
	for cur >= 0 {
		n := &bt.pool.nodes[cur]
		k := int(n.n)
		lo := 0
		hi := k
		for lo < hi {
			mid := (lo + hi) >> 1
			if cmpPrefix(n.keys[mid], prefix, prefixLen) < 0 {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		it.frames[it.sp] = iterFrame{nodeIdx: cur, pos: int32(lo), step: 1}
		it.sp++
		if n.leaf {
			break
		}
		cur = n.children[lo]
	}
}

func (it *BTreeIter) Next() (Tuple, bool) {
	for it.sp > 0 {
		f := &it.frames[it.sp-1]
		n := &it.bt.pool.nodes[f.nodeIdx]
		if f.step == 0 {
			f.step = 1
			if !n.leaf {
				it.frames[it.sp] = iterFrame{nodeIdx: n.children[f.pos], pos: 0, step: 0}
				it.sp++
				continue
			}
		}
		if int(f.pos) >= int(n.n) {
			it.sp--
			continue
		}
		key := n.keys[f.pos]
		if it.prefixLen > 0 && cmpPrefix(key, it.prefix, it.prefixLen) > 0 {
			it.sp = 0
			return Tuple{}, false
		}
		f.pos++
		f.step = 0
		return key, true
	}
	return Tuple{}, false
}
