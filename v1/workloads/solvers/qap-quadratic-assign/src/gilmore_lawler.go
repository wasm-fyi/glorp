package main

const infCost int64 = 1 << 60

func sortInt64Asc(a []int64) {
	for i := 1; i < len(a); i++ {
		key := a[i]
		j := i - 1
		for j >= 0 && a[j] > key {
			a[j+1] = a[j]
			j--
		}
		a[j+1] = key
	}
}

func sortInt64Desc(a []int64) {
	for i := 1; i < len(a); i++ {
		key := a[i]
		j := i - 1
		for j >= 0 && a[j] < key {
			a[j+1] = a[j]
			j--
		}
		a[j+1] = key
	}
}

func sortChildrenAsc(a []bnbChild) {
	for i := 1; i < len(a); i++ {
		key := a[i]
		j := i - 1
		for j >= 0 && a[j].bound > key.bound {
			a[j+1] = a[j]
			j--
		}
		a[j+1] = key
	}
}

// lapWorkspace holds reusable arrays for the O(m^3) Hungarian / Jonker-Volgenant LAP solver.
type lapWorkspace struct {
	u    [maxN + 1]int64
	v    [maxN + 1]int64
	p    [maxN + 1]int
	way  [maxN + 1]int
	minv [maxN + 1]int64
	used [maxN + 1]bool
}

var globalLAP lapWorkspace

// SolveLAP solves a square m x m linear assignment problem (min sum_i cost[i*m + match[i]])
// using the O(m^3) shortest-augmenting-path Hungarian algorithm.
func SolveLAP(cost []int64, m int, match []int) int64 {
	if m == 0 {
		return 0
	}
	ws := &globalLAP
	for i := 0; i <= m; i++ {
		ws.u[i] = 0
		ws.v[i] = 0
		ws.p[i] = 0
		ws.way[i] = 0
	}

	for i := 1; i <= m; i++ {
		ws.p[0] = i
		j0 := 0
		for j := 0; j <= m; j++ {
			ws.minv[j] = infCost
			ws.used[j] = false
		}
		for {
			ws.used[j0] = true
			i0 := ws.p[j0]
			delta := infCost
			j1 := 0
			rowOff := (i0 - 1) * m
			for j := 1; j <= m; j++ {
				if !ws.used[j] {
					cur := cost[rowOff+(j-1)] - ws.u[i0] - ws.v[j]
					if cur < ws.minv[j] {
						ws.minv[j] = cur
						ws.way[j] = j0
					}
					if ws.minv[j] < delta {
						delta = ws.minv[j]
						j1 = j
					}
				}
			}
			for j := 0; j <= m; j++ {
				if ws.used[j] {
					ws.u[ws.p[j]] += delta
					ws.v[j] -= delta
				} else {
					ws.minv[j] -= delta
				}
			}
			j0 = j1
			if ws.p[j0] == 0 {
				break
			}
		}
		for {
			j1 := ws.way[j0]
			ws.p[j0] = ws.p[j1]
			j0 = j1
			if j0 == 0 {
				break
			}
		}
	}

	for j := 1; j <= m; j++ {
		if ws.p[j] > 0 {
			match[ws.p[j]-1] = j - 1
		}
	}
	return -ws.v[0]
}

type glWorkspace struct {
	unfixedFac [maxN]int
	unfixedLoc [maxN]int
	locUsed    [maxN]bool
	fVec       [maxN]int64
	dVec       [maxN]int64
	lapCost    [maxN * maxN]int64
	lapMatch   [maxN]int
}

var globalGL glWorkspace

// GilmoreLawlerBound computes a valid Gilmore-Lawler lower bound for a partial assignment
// where facilities 0..fixedLen-1 are assigned to fixedLocs[0..fixedLen-1].
// It also writes a valid completion permutation into suggestedPerm[0..n-1].
func GilmoreLawlerBound(q *QAPInstance, fixedLocs []int, fixedLen int, suggestedPerm []int) int64 {
	n := q.N
	ws := &globalGL

	for k := 0; k < n; k++ {
		ws.locUsed[k] = false
	}
	var fixedCost int64
	for i := 0; i < fixedLen; i++ {
		li := fixedLocs[i]
		ws.locUsed[li] = true
		suggestedPerm[i] = li
		fixedCost += q.C[i*n+li]
		for j := 0; j < fixedLen; j++ {
			fixedCost += q.F[i*n+j] * q.D[li*n+fixedLocs[j]]
		}
	}

	m := n - fixedLen
	if m == 0 {
		return fixedCost
	}

	uIdx := 0
	for i := fixedLen; i < n; i++ {
		ws.unfixedFac[uIdx] = i
		uIdx++
	}
	lIdx := 0
	for k := 0; k < n; k++ {
		if !ws.locUsed[k] {
			ws.unfixedLoc[lIdx] = k
			lIdx++
		}
	}

	offCount := m - 1
	for fi := 0; fi < m; fi++ {
		i := ws.unfixedFac[fi]
		fc := 0
		for fj := 0; fj < m; fj++ {
			if fj == fi {
				continue
			}
			ws.fVec[fc] = q.F[i*n+ws.unfixedFac[fj]]
			fc++
		}
		fSlice := ws.fVec[:offCount]
		sortInt64Asc(fSlice)

		for lk := 0; lk < m; lk++ {
			k := ws.unfixedLoc[lk]
			linearPart := q.C[i*n+k] + q.F[i*n+i]*q.D[k*n+k]
			for j := 0; j < fixedLen; j++ {
				lj := fixedLocs[j]
				linearPart += q.F[i*n+j]*q.D[k*n+lj] + q.F[j*n+i]*q.D[lj*n+k]
			}

			dc := 0
			for ll := 0; ll < m; ll++ {
				if ll == lk {
					continue
				}
				ws.dVec[dc] = q.D[k*n+ws.unfixedLoc[ll]]
				dc++
			}
			dSlice := ws.dVec[:offCount]
			sortInt64Desc(dSlice)

			var minDot int64
			for t := 0; t < offCount; t++ {
				minDot += fSlice[t] * dSlice[t]
			}
			ws.lapCost[fi*m+lk] = linearPart + minDot
		}
	}

	lapVal := SolveLAP(ws.lapCost[:m*m], m, ws.lapMatch[:m])
	for fi := 0; fi < m; fi++ {
		suggestedPerm[ws.unfixedFac[fi]] = ws.unfixedLoc[ws.lapMatch[fi]]
	}
	return fixedCost + lapVal
}

type bnbWorkspace struct {
	partial   [maxN]int
	usedLoc   [maxN]bool
	candPerm  [maxN]int
	bestPerm  [maxN]int
	children  [maxN][maxN]bnbChild
	bestCost  int64
	nodes     int
	maxNodes  int
	provenOpt bool
}

var globalBnB bnbWorkspace

type bnbChild struct {
	loc   int
	bound int64
}

func bnbRecurse(q *QAPInstance, depth int) {
	ws := &globalBnB
	n := q.N
	if depth == n {
		cost := EvaluateObjective(q, ws.partial[:n])
		if cost < ws.bestCost {
			ws.bestCost = cost
			copy(ws.bestPerm[:n], ws.partial[:n])
		}
		return
	}
	if ws.nodes >= ws.maxNodes {
		ws.provenOpt = false
		return
	}

	cnt := 0
	for k := 0; k < n; k++ {
		if ws.usedLoc[k] {
			continue
		}
		ws.nodes++
		ws.partial[depth] = k
		lb := GilmoreLawlerBound(q, ws.partial[:], depth+1, ws.candPerm[:n])
		candCost := EvaluateObjective(q, ws.candPerm[:n])
		if candCost < ws.bestCost {
			ws.bestCost = candCost
			copy(ws.bestPerm[:n], ws.candPerm[:n])
		}
		if lb < ws.bestCost {
			ws.children[depth][cnt] = bnbChild{loc: k, bound: lb}
			cnt++
		}
		if ws.nodes >= ws.maxNodes {
			ws.provenOpt = false
			break
		}
	}

	cSlice := ws.children[depth][:cnt]
	sortChildrenAsc(cSlice)

	for idx := 0; idx < cnt; idx++ {
		if ws.children[depth][idx].bound >= ws.bestCost {
			break
		}
		if ws.nodes >= ws.maxNodes {
			ws.provenOpt = false
			break
		}
		k := ws.children[depth][idx].loc
		ws.partial[depth] = k
		ws.usedLoc[k] = true
		bnbRecurse(q, depth+1)
		ws.usedLoc[k] = false
	}
}

type BnBResult struct {
	RootGLB   int64
	BestCost  int64
	Nodes     int
	ProvenOpt bool
	BestPerm  [maxN]int
}

// SolveBnBWithGLB computes the root Gilmore-Lawler bound and runs a bounded
// best-first/DFS Branch-and-Bound search using GLB pruning.
func SolveBnBWithGLB(q *QAPInstance, maxNodes int) BnBResult {
	ws := &globalBnB
	n := q.N
	for k := 0; k < n; k++ {
		ws.usedLoc[k] = false
		ws.partial[k] = k
	}
	ws.nodes = 1
	ws.maxNodes = maxNodes
	ws.provenOpt = true

	rootGLB := GilmoreLawlerBound(q, ws.partial[:], 0, ws.bestPerm[:n])
	ws.bestCost = EvaluateObjective(q, ws.bestPerm[:n])

	if maxNodes > 1 && rootGLB < ws.bestCost {
		bnbRecurse(q, 0)
	}

	var res BnBResult
	res.RootGLB = rootGLB
	res.BestCost = ws.bestCost
	res.Nodes = ws.nodes
	res.ProvenOpt = ws.provenOpt || (ws.bestCost == rootGLB)
	copy(res.BestPerm[:n], ws.bestPerm[:n])
	return res
}
