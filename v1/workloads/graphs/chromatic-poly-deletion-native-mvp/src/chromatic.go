package main

import (
	"encoding/binary"
	"math/bits"
)

type BitGraph struct {
	n   int
	adj [maxVerts]uint16
}

func (g *BitGraph) addEdge(u, v int) {
	if u == v || u < 0 || v < 0 || u >= g.n || v >= g.n {
		return
	}
	g.adj[u] |= 1 << uint(v)
	g.adj[v] |= 1 << uint(u)
}

func (g *BitGraph) removeEdge(u, v int) {
	g.adj[u] &^= 1 << uint(v)
	g.adj[v] &^= 1 << uint(u)
}

func (g *BitGraph) hasEdge(u, v int) bool {
	return (g.adj[u] & (1 << uint(v))) != 0
}

func contractEdgeInto(dst, g *BitGraph, u, v int) {
	if u > v {
		u, v = v, u
	}
	dst.n = g.n - 1
	mergedNeighbors := (g.adj[u] | g.adj[v]) &^ ((1 << uint(u)) | (1 << uint(v)))

	var mapIdx [maxVerts]int
	idx := 0
	for i := 0; i < g.n; i++ {
		if i == v {
			continue
		}
		mapIdx[i] = idx
		idx++
	}

	for i := 0; i < g.n; i++ {
		if i == v {
			continue
		}
		ni := mapIdx[i]
		mask := g.adj[i]
		if i == u {
			mask = mergedNeighbors
		}
		var newMask uint16
		m := mask
		for m != 0 {
			j := bits.TrailingZeros16(m)
			m &= m - 1
			if j == v {
				if i != u {
					newMask |= 1 << uint(mapIdx[u])
				}
			} else if j != i {
				newMask |= 1 << uint(mapIdx[j])
			}
		}
		dst.adj[ni] = newMask
	}
}

func canonicalizeInto(dst, g *BitGraph) {
	type vrank struct {
		idx int
		sig uint32
	}
	var ranks [maxVerts]vrank
	for i := 0; i < g.n; i++ {
		d1 := uint32(bits.OnesCount16(g.adj[i]))
		d2 := uint32(0)
		m := g.adj[i]
		for m != 0 {
			j := bits.TrailingZeros16(m)
			m &= m - 1
			d2 += uint32(bits.OnesCount16(g.adj[j]))
		}
		ranks[i] = vrank{idx: i, sig: (d1 << 16) | d2}
	}
	for i := 1; i < g.n; i++ {
		key := ranks[i]
		j := i - 1
		for j >= 0 && (ranks[j].sig < key.sig || (ranks[j].sig == key.sig && ranks[j].idx > key.idx)) {
			ranks[j+1] = ranks[j]
			j--
		}
		ranks[j+1] = key
	}

	var inv [maxVerts]int
	for ni := 0; ni < g.n; ni++ {
		inv[ranks[ni].idx] = ni
	}
	dst.n = g.n
	for ni := 0; ni < g.n; ni++ {
		oi := ranks[ni].idx
		m := g.adj[oi]
		var nm uint16
		for m != 0 {
			oj := bits.TrailingZeros16(m)
			m &= m - 1
			nm |= 1 << uint(inv[oj])
		}
		dst.adj[ni] = nm
	}
}

const memoCap = 8192

type memoEntry struct {
	epoch uint32
	key   BitGraph
	val   Poly
}

type bccState struct {
	g          BitGraph
	disc       [maxVerts]uint16
	low        [maxVerts]uint16
	edgeStackU [maxVerts * maxVerts]uint8
	edgeStackV [maxVerts * maxVerts]uint8
	esp        int
	timer      uint16
	blockMasks [maxVerts]uint16
	numBlocks  int
}

func (b *bccState) reset(g *BitGraph) {
	b.g = *g
	for i := 0; i < g.n; i++ {
		b.disc[i] = 0
		b.low[i] = 0
	}
	b.esp = 0
	b.timer = 0
	b.numBlocks = 0
}

func (b *bccState) dfs(u, p int) {
	b.timer++
	b.disc[u] = b.timer
	b.low[u] = b.timer
	nb := b.g.adj[u]
	for nb != 0 {
		v := bits.TrailingZeros16(nb)
		nb &= nb - 1
		if v == p {
			continue
		}
		if b.disc[v] == 0 {
			if b.esp < len(b.edgeStackU) {
				b.edgeStackU[b.esp] = uint8(u)
				b.edgeStackV[b.esp] = uint8(v)
				b.esp++
			}
			b.dfs(v, u)
			if b.low[v] < b.low[u] {
				b.low[u] = b.low[v]
			}
			if b.low[v] >= b.disc[u] {
				var bmask uint16
				for b.esp > 0 {
					b.esp--
					eu := int(b.edgeStackU[b.esp])
					ev := int(b.edgeStackV[b.esp])
					bmask |= (1 << uint(eu)) | (1 << uint(ev))
					if (eu == u && ev == v) || (eu == v && ev == u) {
						break
					}
				}
				if b.numBlocks < maxVerts {
					b.blockMasks[b.numBlocks] = bmask
					b.numBlocks++
				}
			}
		} else if b.disc[v] < b.disc[u] {
			if b.esp < len(b.edgeStackU) {
				b.edgeStackU[b.esp] = uint8(u)
				b.edgeStackV[b.esp] = uint8(v)
				b.esp++
			}
			if b.disc[v] < b.low[u] {
				b.low[u] = b.disc[v]
			}
		}
	}
}

type ChromaticSolver struct {
	memo      [memoCap]memoEntry
	bcc       bccState
	epoch     uint32
	memoHits  uint32
	recCalls  uint32
	bccSplits uint32
}

func (s *ChromaticSolver) reset() {
	s.epoch++
	if s.epoch == 0 {
		for i := range s.memo {
			s.memo[i].epoch = 0
		}
		s.epoch = 1
	}
	s.memoHits = 0
	s.recCalls = 0
	s.bccSplits = 0
}

func hashBitGraph(g *BitGraph) uint32 {
	var h uint32 = 2166136261
	var buf [2]byte
	h = (h ^ uint32(g.n)) * 16777619
	for i := 0; i < g.n; i++ {
		binary.LittleEndian.PutUint16(buf[:], g.adj[i])
		h = (h ^ uint32(buf[0])) * 16777619
		h = (h ^ uint32(buf[1])) * 16777619
	}
	return h
}

func (s *ChromaticSolver) memoLookup(g *BitGraph, out *Poly) bool {
	idx := hashBitGraph(g) & (memoCap - 1)
	for step := 0; step < 8; step++ {
		slot := (idx + uint32(step)) & (memoCap - 1)
		e := &s.memo[slot]
		if e.epoch != s.epoch {
			return false
		}
		if e.key.n == g.n {
			same := true
			for i := 0; i < g.n; i++ {
				if e.key.adj[i] != g.adj[i] {
					same = false
					break
				}
			}
			if same {
				*out = e.val
				return true
			}
		}
	}
	return false
}

func (s *ChromaticSolver) memoInsert(g *BitGraph, val *Poly) {
	idx := hashBitGraph(g) & (memoCap - 1)
	for step := 0; step < 8; step++ {
		slot := (idx + uint32(step)) & (memoCap - 1)
		e := &s.memo[slot]
		if e.epoch != s.epoch {
			e.epoch = s.epoch
			e.key = *g
			e.val = *val
			return
		}
	}
	s.memo[idx].epoch = s.epoch
	s.memo[idx].key = *g
	s.memo[idx].val = *val
}

func extractInducedSubgraphInto(dst, g *BitGraph, mask uint16) {
	dst.n = 0
	var mapIdx [maxVerts]int
	for m := mask; m != 0; {
		v := bits.TrailingZeros16(m)
		m &= m - 1
		mapIdx[v] = dst.n
		dst.n++
	}
	for m := mask; m != 0; {
		u := bits.TrailingZeros16(m)
		m &= m - 1
		nu := mapIdx[u]
		nb := g.adj[u] & mask
		var nm uint16
		for nb != 0 {
			v := bits.TrailingZeros16(nb)
			nb &= nb - 1
			nm |= 1 << uint(mapIdx[v])
		}
		dst.adj[nu] = nm
	}
}

func (s *ChromaticSolver) solveInto(g *BitGraph, out *Poly) {
	s.recCalls++
	if g.n == 0 {
		out.setOne()
		return
	}
	if g.n == 1 {
		out.setPowK(1)
		return
	}

	// 1. Strip isolated vertices and iteratively collapse degree-1 tree leaves
	active := uint16((uint32(1) << uint(g.n)) - 1)
	isolated := 0
	leaves := 0
	changed := true
	for changed {
		changed = false
		for m := active; m != 0; {
			v := bits.TrailingZeros16(m)
			m &= m - 1
			d := bits.OnesCount16(g.adj[v] & active)
			if d == 0 {
				active &^= 1 << uint(v)
				isolated++
				changed = true
			} else if d == 1 {
				active &^= 1 << uint(v)
				leaves++
				changed = true
			}
		}
	}
	if active == 0 {
		out.setPowK(isolated)
		for i := 0; i < leaves; i++ {
			polyMulLinearInPlace(out, 1, -1)
		}
		return
	}
	if isolated > 0 || leaves > 0 {
		var sub BitGraph
		extractInducedSubgraphInto(&sub, g, active)
		s.solveInto(&sub, out)
		polyMulPowKInPlace(out, isolated)
		for i := 0; i < leaves; i++ {
			polyMulLinearInPlace(out, 1, -1)
		}
		return
	}

	// 2. Split disconnected components
	var visited uint16
	var comps [maxVerts]uint16
	nComps := 0
	for i := 0; i < g.n; i++ {
		bit := uint16(1) << uint(i)
		if (visited & bit) != 0 {
			continue
		}
		var comp uint16
		var stack [maxVerts]uint8
		sp := 0
		stack[sp] = uint8(i)
		sp++
		visited |= bit
		for sp > 0 {
			sp--
			u := int(stack[sp])
			comp |= 1 << uint(u)
			nb := g.adj[u] &^ visited
			for nb != 0 {
				v := bits.TrailingZeros16(nb)
				nb &= nb - 1
				visited |= 1 << uint(v)
				stack[sp] = uint8(v)
				sp++
			}
		}
		comps[nComps] = comp
		nComps++
	}
	if nComps > 1 {
		out.setOne()
		var sub BitGraph
		var tmp Poly
		for c := 0; c < nComps; c++ {
			extractInducedSubgraphInto(&sub, g, comps[c])
			s.solveInto(&sub, &tmp)
			polyMulInPlace(out, &tmp)
		}
		return
	}

	// 3. Base cases on single connected component (all deg >= 2): K_n and C_n
	edgeDoubles := 0
	allDeg2 := true
	for i := 0; i < g.n; i++ {
		d := bits.OnesCount16(g.adj[i])
		edgeDoubles += d
		if d != 2 {
			allDeg2 = false
		}
	}
	if edgeDoubles == g.n*(g.n-1) {
		polyCompleteInto(out, g.n)
		return
	}
	if allDeg2 {
		polyCycleInto(out, g.n)
		return
	}

	// 4. Biconnected component decomposition (Tarjan)
	s.bcc.reset(g)
	s.bcc.dfs(0, -1)

	if s.bcc.numBlocks > 1 {
		s.bccSplits++
		numB := s.bcc.numBlocks
		var masks [maxVerts]uint16
		for b := 0; b < numB; b++ {
			masks[b] = s.bcc.blockMasks[b]
		}
		out.setOne()
		var sub BitGraph
		var tmp Poly
		for b := 0; b < numB; b++ {
			extractInducedSubgraphInto(&sub, g, masks[b])
			s.solveInto(&sub, &tmp)
			polyMulInPlace(out, &tmp)
		}
		for b := 1; b < numB; b++ {
			polyDivKInPlace(out)
		}
		return
	}

	// 5. Canonicalize and check memoization table
	var canon BitGraph
	canonicalizeInto(&canon, g)
	if s.memoLookup(&canon, out) {
		s.memoHits++
		return
	}

	// 6. Branch: addition-contraction for dense graphs (>=68% edges),
	//    otherwise deletion-contraction on highest-degree edge.
	maxEdges := canon.n * (canon.n - 1)
	var pLeft, pRight Poly
	if edgeDoubles*100 >= maxEdges*68 {
		bestU, bestV, bestScore := -1, -1, -1
		for u := 0; u < canon.n; u++ {
			du := bits.OnesCount16(canon.adj[u])
			for v := u + 1; v < canon.n; v++ {
				if !canon.hasEdge(u, v) {
					score := du + bits.OnesCount16(canon.adj[v])
					if score > bestScore {
						bestScore = score
						bestU = u
						bestV = v
					}
				}
			}
		}
		gAdd := canon
		gAdd.addEdge(bestU, bestV)
		var gCon BitGraph
		contractEdgeInto(&gCon, &canon, bestU, bestV)
		s.solveInto(&gAdd, &pLeft)
		s.solveInto(&gCon, &pRight)
		polyAddInto(out, &pLeft, &pRight)
	} else {
		bestU, bestV, bestScore := 0, 1, -1
		for u := 0; u < canon.n; u++ {
			du := bits.OnesCount16(canon.adj[u])
			m := canon.adj[u] >> uint(u+1)
			for m != 0 {
				off := bits.TrailingZeros16(m)
				m &= m - 1
				v := u + 1 + off
				score := du + bits.OnesCount16(canon.adj[v])
				if score > bestScore {
					bestScore = score
					bestU = u
					bestV = v
				}
			}
		}
		gDel := canon
		gDel.removeEdge(bestU, bestV)
		var gCon BitGraph
		contractEdgeInto(&gCon, &canon, bestU, bestV)
		s.solveInto(&gDel, &pLeft)
		s.solveInto(&gCon, &pRight)
		polySubInto(out, &pLeft, &pRight)
	}

	s.memoInsert(&canon, out)
}

func (s *ChromaticSolver) solve(g BitGraph) Poly {
	var res Poly
	s.solveInto(&g, &res)
	return res
}
