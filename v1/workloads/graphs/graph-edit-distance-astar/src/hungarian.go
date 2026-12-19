package main

const maxBip = maxAtoms * 2

// Reusable O(n^3) Kuhn-Munkres / Hungarian min-cost bipartite matching solver.
type HungarianWorkspace struct {
	Cost  [maxBip + 1][maxBip + 1]int
	U     [maxBip + 1]int
	V     [maxBip + 1]int
	P     [maxBip + 1]int
	Way   [maxBip + 1]int
	MinV  [maxBip + 1]int
	Used  [maxBip + 1]bool
	Match [maxBip]int
}

func (hw *HungarianWorkspace) Solve(n int) int {
	if n <= 0 {
		return 0
	}
	for i := 0; i <= n; i++ {
		hw.U[i] = 0
		hw.V[i] = 0
		hw.P[i] = 0
		hw.Way[i] = 0
	}
	for i := 1; i <= n; i++ {
		hw.P[0] = i
		j0 := 0
		for j := 0; j <= n; j++ {
			hw.MinV[j] = infCost
			hw.Used[j] = false
		}
		for {
			hw.Used[j0] = true
			i0 := hw.P[j0]
			delta := infCost
			j1 := 0
			for j := 1; j <= n; j++ {
				if !hw.Used[j] {
					cur := hw.Cost[i0][j] - hw.U[i0] - hw.V[j]
					if cur < hw.MinV[j] {
						hw.MinV[j] = cur
						hw.Way[j] = j0
					}
					if hw.MinV[j] < delta {
						delta = hw.MinV[j]
						j1 = j
					}
				}
			}
			for j := 0; j <= n; j++ {
				if hw.Used[j] {
					hw.U[hw.P[j]] += delta
					hw.V[j] -= delta
				} else {
					hw.MinV[j] -= delta
				}
			}
			j0 = j1
			if hw.P[j0] == 0 {
				break
			}
		}
		for {
			j1 := hw.Way[j0]
			hw.P[j0] = hw.P[j1]
			j0 = j1
			if j0 == 0 {
				break
			}
		}
	}
	for j := 1; j <= n; j++ {
		if hw.P[j] > 0 {
			hw.Match[hw.P[j]-1] = j - 1
		}
	}
	return -hw.V[0]
}

// Admissible Riesen-Bunke bipartite lower bound for unmapped vertices given partial mapping.
type BipartiteScratch struct {
	Unmapped1 [maxAtoms]int
	Unmapped2 [maxAtoms]int
	UnmapDeg1 [maxAtoms]int
	UnmapDeg2 [maxAtoms]int
	EdgeHW    HungarianWorkspace
	MainHW    HungarianWorkspace
}

func incidentEdgeLowerBound(
	cm CostModel,
	g1, g2 *MolGraph,
	u1, u2 int,
	unmap1 []int, unmap2 []int,
	hw *HungarianWorkspace,
) int {
	// Collect incident edges from u1 to unmapped vertices in g1, and from u2 to unmapped vertices in g2
	var e1 [maxAtoms]uint8
	var e2 [maxAtoms]uint8
	d1 := 0
	d2 := 0
	for _, x := range unmap1 {
		if x != u1 && g1.Bonds[u1][x] != 0 {
			e1[d1] = g1.Bonds[u1][x]
			d1++
		}
	}
	for _, y := range unmap2 {
		if y != u2 && g2.Bonds[u2][y] != 0 {
			e2[d2] = g2.Bonds[u2][y]
			d2++
		}
	}
	if d1 == 0 && d2 == 0 {
		return 0
	}
	dim := d1 + d2
	for i := 1; i <= dim; i++ {
		for j := 1; j <= dim; j++ {
			hw.Cost[i][j] = infCost / 4
		}
	}
	for i := 0; i < d1; i++ {
		for j := 0; j < d2; j++ {
			hw.Cost[i+1][j+1] = bondSubCost(cm, e1[i], e2[j])
		}
		for j := 0; j < d1; j++ {
			if i == j {
				hw.Cost[i+1][d2+j+1] = cm.EdgeDel
			}
		}
	}
	for i := 0; i < d2; i++ {
		for j := 0; j < d2; j++ {
			if i == j {
				hw.Cost[d1+i+1][j+1] = cm.EdgeIns
			}
		}
		for j := 0; j < d1; j++ {
			hw.Cost[d1+i+1][d2+j+1] = 0
		}
	}
	return hw.Solve(dim)
}

// Compute admissible lower bound on remaining edit cost from partial mapping `map1to2[order[0..depth-1]]`.
func riesenBunkeLowerBound(
	bs *BipartiteScratch,
	cm CostModel,
	g1, g2 *MolGraph,
	order *[maxAtoms]int,
	depth int,
	map1to2 *[maxAtoms]int8,
	used2 *[maxAtoms]bool,
) int {
	r := g1.N - depth
	u1Slice := bs.Unmapped1[:0]
	for k := depth; k < g1.N; k++ {
		u1Slice = append(u1Slice, order[k])
	}
	u2Slice := bs.Unmapped2[:0]
	for v := 0; v < g2.N; v++ {
		if !used2[v] {
			u2Slice = append(u2Slice, v)
		}
	}
	c := len(u2Slice)
	if r == 0 && c == 0 {
		return 0
	}

	// Count unmapped incident edges per unmapped vertex (each undirected unmapped edge counted twice -> divide by 2 at end)
	for idx, u := range u1Slice {
		cnt := 0
		for _, other := range u1Slice {
			if other != u && g1.Bonds[u][other] != 0 {
				cnt++
			}
		}
		bs.UnmapDeg1[idx] = cnt
	}
	for idx, v := range u2Slice {
		cnt := 0
		for _, other := range u2Slice {
			if other != v && g2.Bonds[v][other] != 0 {
				cnt++
			}
		}
		bs.UnmapDeg2[idx] = cnt
	}

	dim := r + c
	hw := &bs.MainHW
	for i := 1; i <= dim; i++ {
		for j := 1; j <= dim; j++ {
			hw.Cost[i][j] = infCost / 4
		}
	}

	// Scale costs by 2 internally so 0.5 * unmapped-edge-bound remains exact integer arithmetic!
	for i := 0; i < r; i++ {
		u := u1Slice[i]
		// Mapped-neighbor edge mismatch contribution if u maps to v (already certain once u->v chosen)
		for j := 0; j < c; j++ {
			v := u2Slice[j]
			knownEdgeCost := 0
			for pk := 0; pk < depth; pk++ {
				pu := order[pk]
				pv := int(map1to2[pu])
				b1 := g1.Bonds[u][pu]
				if pv < 0 {
					if b1 != 0 {
						knownEdgeCost += cm.EdgeDel
					}
				} else {
					knownEdgeCost += bondSubCost(cm, b1, g2.Bonds[v][pv])
				}
			}
			unmapEdgeLB := incidentEdgeLowerBound(cm, g1, g2, u, v, u1Slice, u2Slice, &bs.EdgeHW)
			nodeCost := atomSubCost(cm, g1.Atoms[u], g2.Atoms[v])
			hw.Cost[i+1][j+1] = 2*nodeCost + 2*knownEdgeCost + unmapEdgeLB
		}

		// Deletion of u
		delKnownEdge := 0
		for pk := 0; pk < depth; pk++ {
			pu := order[pk]
			if g1.Bonds[u][pu] != 0 {
				delKnownEdge += cm.EdgeDel
			}
		}
		hw.Cost[i+1][c+i+1] = 2*cm.NodeDel + 2*delKnownEdge + bs.UnmapDeg1[i]*cm.EdgeDel
	}

	for j := 0; j < c; j++ {
		v := u2Slice[j]
		insKnownEdge := 0
		for pk := 0; pk < depth; pk++ {
			pu := order[pk]
			pv := int(map1to2[pu])
			if pv >= 0 && g2.Bonds[v][pv] != 0 {
				insKnownEdge += cm.EdgeIns
			}
		}
		hw.Cost[r+j+1][j+1] = 2*cm.NodeIns + 2*insKnownEdge + bs.UnmapDeg2[j]*cm.EdgeIns
		for i := 0; i < r; i++ {
			hw.Cost[r+j+1][c+i+1] = 0
		}
	}

	totalScaled := hw.Solve(dim)
	// Floor division by 2 guarantees strict admissibility (lb <= exact remaining cost)
	return totalScaled / 2
}
