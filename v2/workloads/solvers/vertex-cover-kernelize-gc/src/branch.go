package main

type BranchSolver struct {
	G           *VCGraph
	Stats       KernelStats
	BestCover   [MaxN]bool
	BranchCalls int32
}

// Picks highest-degree active vertex using degree-bucket scan (tie-broken by index).
func (bs *BranchSolver) pickBranchVertex() (int32, int32) {
	var buckets [MaxDeg + 1]int32
	for d := int32(0); d <= MaxDeg; d++ {
		buckets[d] = -1
	}
	maxDeg := int32(0)
	for v := int32(0); v < bs.G.N; v++ {
		if !bs.G.Active[v] {
			continue
		}
		d := bs.G.ActDeg[v]
		if d > MaxDeg {
			d = MaxDeg
		}
		if buckets[d] < 0 {
			buckets[d] = v
		}
		if d > maxDeg {
			maxDeg = d
		}
	}
	if maxDeg == 0 {
		return -1, 0
	}
	return buckets[maxDeg], maxDeg
}

func (bs *BranchSolver) solveRec(kRem int32, depth int32) bool {
	bs.BranchCalls++
	mark := bs.G.TrailTop
	k := kRem

	// Use full LP kernelization at shallow depths and lightweight reductions deeper
	feasible, _ := bs.G.Kernelize(&k, &bs.Stats, depth <= 10)
	if !feasible {
		bs.G.Rollback(mark)
		return false
	}

	v, deg := bs.pickBranchVertex()
	if v < 0 {
		// All edges covered! Save exact cover
		for i := int32(0); i < bs.G.N; i++ {
			bs.BestCover[i] = bs.G.InCover[i]
		}
		bs.G.Rollback(mark)
		return true
	}

	if k == 0 {
		bs.G.Rollback(mark)
		return false
	}

	// Branch 1: Include v in vertex cover
	mark1 := bs.G.TrailTop
	bs.G.SelectInCover(v)
	if bs.solveRec(k-1, depth+1) {
		bs.G.Rollback(mark)
		return true
	}
	bs.G.Rollback(mark1)

	// Branch 2: Exclude v -> ALL active neighbors of v must be in cover
	if deg <= k {
		mark2 := bs.G.TrailTop
		var nbrs [MaxDeg]int32
		nCnt := int32(0)
		for i := int32(0); i < bs.G.AdjLen[v]; i++ {
			u := bs.G.Adj[v][i]
			if bs.G.Active[u] {
				nbrs[nCnt] = u
				nCnt++
			}
		}
		bs.G.RemoveVertex(v)
		for i := int32(0); i < nCnt; i++ {
			bs.G.SelectInCover(nbrs[i])
		}
		if bs.solveRec(k-nCnt, depth+1) {
			bs.G.Rollback(mark)
			return true
		}
		bs.G.Rollback(mark2)
	}

	bs.G.Rollback(mark)
	return false
}

// Finds exact minimum vertex cover starting from greedy/LP lower bound upward.
func SolveExactMinVertexCover(g *VCGraph) (int32, KernelStats, int32, [MaxN]bool) {
	bs := BranchSolver{G: g}

	// Compute fast initial lower bound via NT half-integral LP
	mark0 := g.TrailTop
	kProbe := g.N
	_, lb := g.Kernelize(&kProbe, &bs.Stats, true)
	kInit := g.CoverSize + lb
	g.Rollback(mark0)

	bs.Stats = KernelStats{}
	bs.BranchCalls = 0

	for k := kInit; k <= g.N; k++ {
		if bs.solveRec(k, 0) {
			// Restore best cover onto g for verification
			for i := int32(0); i < g.N; i++ {
				g.InCover[i] = bs.BestCover[i]
			}
			return k, bs.Stats, bs.BranchCalls, bs.BestCover
		}
	}
	return -1, bs.Stats, bs.BranchCalls, bs.BestCover
}
