package main

import "sort"

type LoopKind uint8

const (
	LoopNone LoopKind = iota
	LoopNonHeader
	LoopReducible
	LoopSelf
	LoopIrreducible
)

type SimpleLoop struct {
	HeaderDfs int32
	Parent    int32 // index into HavlakEngine.Loops, -1 for root
	Kind      LoopKind
	Depth     int32
	Size      int32
	ChildCnt  int32
}

const MaxPredecessors = 64

type HavlakEngine struct {
	// DFS mapping
	DfsNum   [MaxNodes]int32 // bb -> dfs preorder (-1 if unvisited)
	DfsNodes [MaxNodes]int32 // dfs -> bb
	LastDfs  [MaxNodes]int32 // dfs -> max dfs in subtree
	NumVisit int32

	// Union-find & loop classification in DFS space
	UfParent [MaxNodes]int32
	Header   [MaxNodes]int32
	NodeType [MaxNodes]LoopKind
	LoopOf   [MaxNodes]int32 // dfs -> loop index (-1 if none)

	BackPreds    [MaxNodes][MaxPredecessors]int32
	NumBackPreds [MaxNodes]int32
	NonBackPreds [MaxNodes][MaxPredecessors]int32
	NumNonBack   [MaxNodes]int32

	// Loop discovery scratch
	NodePool  [MaxNodes]int32
	PoolLen   int32
	InPool    [MaxNodes]bool
	Worklist  [MaxNodes]int32
	WorkLen   int32

	// Output loop forest
	Loops    [MaxNodes]SimpleLoop
	NumLoops int32

	// Stats
	ReducibleCount   int32
	IrreducibleCount int32
	SelfCount        int32
	MaxNestDepth     int32
}

func (h *HavlakEngine) isAncestor(w, v int32) bool {
	return w <= v && v <= h.LastDfs[w]
}

func (h *HavlakEngine) ufFind(v int32) int32 {
	root := v
	for h.UfParent[root] != root {
		root = h.UfParent[root]
	}
	cur := v
	for cur != root {
		nxt := h.UfParent[cur]
		h.UfParent[cur] = root
		cur = nxt
	}
	return root
}

func (h *HavlakEngine) addNonBackPred(w, y int32) {
	n := h.NumNonBack[w]
	for i := int32(0); i < n; i++ {
		if h.NonBackPreds[w][i] == y {
			return
		}
	}
	if n < MaxPredecessors {
		h.NonBackPreds[w][n] = y
		h.NumNonBack[w] = n + 1
	}
}

func (h *HavlakEngine) addBackPred(w, y int32) {
	n := h.NumBackPreds[w]
	for i := int32(0); i < n; i++ {
		if h.BackPreds[w][i] == y {
			return
		}
	}
	if n < MaxPredecessors {
		h.BackPreds[w][n] = y
		h.NumBackPreds[w] = n + 1
	}
}

func (h *HavlakEngine) dfs(c *Cfg, bb int32) int32 {
	d := h.NumVisit
	h.NumVisit++
	h.DfsNum[bb] = d
	h.DfsNodes[d] = bb
	last := d

	ns := c.NumSucc[bb]
	for i := int32(0); i < ns; i++ {
		succ := c.Succ[bb][i]
		if h.DfsNum[succ] < 0 {
			subLast := h.dfs(c, succ)
			if subLast > last {
				last = subLast
			}
		}
	}
	h.LastDfs[d] = last
	return last
}

func (h *HavlakEngine) FindLoops(c *Cfg) {
	n := c.NumNodes
	for i := int32(0); i < MaxNodes; i++ {
		h.DfsNum[i] = -1
		h.LastDfs[i] = -1
		h.UfParent[i] = i
		h.Header[i] = 0
		h.NodeType[i] = LoopNonHeader
		h.LoopOf[i] = -1
		h.NumBackPreds[i] = 0
		h.NumNonBack[i] = 0
	}
	h.NumVisit = 0
	h.NumLoops = 0
	h.ReducibleCount = 0
	h.IrreducibleCount = 0
	h.SelfCount = 0
	h.MaxNestDepth = 0

	if n <= 0 {
		return
	}

	// Step 1: DFS spanning tree from entry 0
	h.dfs(c, 0)
	m := h.NumVisit

	// Step 2: Classify incoming edges of each reachable DFS node into back vs non-back predecessors
	for w := int32(0); w < m; w++ {
		bb := h.DfsNodes[w]
		np := c.NumPred[bb]
		for i := int32(0); i < np; i++ {
			predBB := c.Pred[bb][i]
			u := h.DfsNum[predBB]
			if u < 0 {
				continue // unreachable pred
			}
			if h.isAncestor(w, u) {
				h.addBackPred(w, u)
			} else {
				h.addNonBackPred(w, u)
			}
		}
	}

	// Step 3: Reverse preorder loop discovery (Havlak 1997)
	for w := m - 1; w >= 0; w-- {
		h.PoolLen = 0
		h.WorkLen = 0
		for i := int32(0); i < m; i++ {
			h.InPool[i] = false
		}

		nb := h.NumBackPreds[w]
		for i := int32(0); i < nb; i++ {
			v := h.BackPreds[w][i]
			if v != w {
				rep := h.ufFind(v)
				if !h.InPool[rep] && rep != w {
					h.InPool[rep] = true
					h.NodePool[h.PoolLen] = rep
					h.PoolLen++
					h.Worklist[h.WorkLen] = rep
					h.WorkLen++
				}
			} else {
				h.NodeType[w] = LoopSelf
			}
		}

		if h.PoolLen == 0 && h.NodeType[w] != LoopSelf {
			continue
		}

		if h.PoolLen > 0 {
			h.NodeType[w] = LoopReducible
		}

		// Worklist backward reachability through nonBackPreds
		for wi := int32(0); wi < h.WorkLen; wi++ {
			x := h.Worklist[wi]
			nn := h.NumNonBack[x]
			for j := int32(0); j < nn; j++ {
				y := h.NonBackPreds[x][j]
				ydash := h.ufFind(y)
				if !h.isAncestor(w, ydash) {
					// Multi-entry edge from outside w's DFS subtree => irreducible!
					h.NodeType[w] = LoopIrreducible
					h.addNonBackPred(w, ydash)
				} else if ydash != w && !h.InPool[ydash] {
					h.InPool[ydash] = true
					h.NodePool[h.PoolLen] = ydash
					h.PoolLen++
					h.Worklist[h.WorkLen] = ydash
					h.WorkLen++
				}
			}
		}

		// Create SimpleLoop and collapse loop body into header w via union-find
		loopIdx := h.NumLoops
		h.NumLoops++
		kind := h.NodeType[w]
		h.Loops[loopIdx] = SimpleLoop{
			HeaderDfs: w,
			Parent:    -1,
			Kind:      kind,
			Depth:     1,
			Size:      h.PoolLen + 1,
			ChildCnt:  0,
		}
		h.LoopOf[w] = loopIdx

		switch kind {
		case LoopReducible:
			h.ReducibleCount++
		case LoopIrreducible:
			h.IrreducibleCount++
		case LoopSelf:
			h.SelfCount++
		}

		for i := int32(0); i < h.PoolLen; i++ {
			x := h.NodePool[i]
			h.Header[x] = w
			h.UfParent[x] = w

			// Link any inner loop rooted at x as child of this loop
			inner := h.LoopOf[x]
			if inner >= 0 && inner != loopIdx && h.Loops[inner].Parent < 0 {
				h.Loops[inner].Parent = loopIdx
				h.Loops[loopIdx].ChildCnt++
			}
		}
	}

	// Step 4: Compute nesting depths & sort loop sizes for canonical verification
	for i := h.NumLoops - 1; i >= 0; i-- {
		p := h.Loops[i].Parent
		if p >= 0 {
			h.Loops[i].Depth = h.Loops[p].Depth + 1
		}
		if h.Loops[i].Depth > h.MaxNestDepth {
			h.MaxNestDepth = h.Loops[i].Depth
		}
	}
}

func (h *HavlakEngine) VerifyAndHash(digest uint64) (uint64, bool) {
	var sizes [MaxNodes]int
	count := int(h.NumLoops)
	for i := 0; i < count; i++ {
		l := &h.Loops[i]
		if l.Parent >= 0 {
			p := &h.Loops[l.Parent]
			// Parent loop header must strictly precede child loop header and contain it in DFS subtree
			if !(p.HeaderDfs < l.HeaderDfs && l.HeaderDfs <= h.LastDfs[p.HeaderDfs]) {
				return 0, false
			}
			if l.Depth != p.Depth+1 {
				return 0, false
			}
		}
		sizes[i] = int(l.Size)
	}
	if count > 1 {
		sort.Ints(sizes[:count])
	}
	for i := 0; i < count; i++ {
		l := &h.Loops[i]
		digest = mix64(digest, uint64(l.HeaderDfs)|(uint64(l.Kind)<<16)|(uint64(l.Depth)<<24)|(uint64(sizes[i])<<32))
	}
	digest = mix64(digest, uint64(h.ReducibleCount)|(uint64(h.IrreducibleCount)<<16)|(uint64(h.SelfCount)<<32)|(uint64(h.MaxNestDepth)<<48))
	return digest, true
}
