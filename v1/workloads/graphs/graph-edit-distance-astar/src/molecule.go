package main

const (
	maxAtoms = 14
	infCost  = 1_000_000_000
)

type AtomKind uint8

const (
	AtomC AtomKind = iota
	AtomN
	AtomO
	AtomS
	AtomF
	AtomCl
	AtomP
	AtomB
)

type MolGraph struct {
	N     int
	Atoms [maxAtoms]AtomKind
	Deg   [maxAtoms]int
	Bonds [maxAtoms][maxAtoms]uint8 // 0=none, 1=single, 2=double, 3=triple, 4=aromatic
}

type CostModel struct {
	NodeSubBase int
	NodeDel     int
	NodeIns     int
	EdgeSub     int
	EdgeDel     int
	EdgeIns     int
}

func defaultCostModel() CostModel {
	return CostModel{
		NodeSubBase: 4,
		NodeDel:     6,
		NodeIns:     6,
		EdgeSub:     2,
		EdgeDel:     4,
		EdgeIns:     4,
	}
}

func (m *MolGraph) Reset(n int) {
	m.N = n
	for i := 0; i < maxAtoms; i++ {
		m.Atoms[i] = AtomC
		m.Deg[i] = 0
		for j := 0; j < maxAtoms; j++ {
			m.Bonds[i][j] = 0
		}
	}
}

func (m *MolGraph) AddBond(u, v int, order uint8) {
	if u < 0 || u >= m.N || v < 0 || v >= m.N || u == v {
		return
	}
	if m.Bonds[u][v] == 0 && order > 0 {
		m.Deg[u]++
		m.Deg[v]++
	}
	m.Bonds[u][v] = order
	m.Bonds[v][u] = order
}

func atomSubCost(cm CostModel, a, b AtomKind) int {
	if a == b {
		return 0
	}
	// Chemically motivated substitution penalties (scaled integer costs)
	if (a == AtomN && b == AtomO) || (a == AtomO && b == AtomN) ||
		(a == AtomO && b == AtomS) || (a == AtomS && b == AtomO) ||
		(a == AtomF && b == AtomCl) || (a == AtomCl && b == AtomF) {
		return cm.NodeSubBase - 1
	}
	if (a == AtomC && b == AtomN) || (a == AtomN && b == AtomC) {
		return cm.NodeSubBase
	}
	return cm.NodeSubBase + 1
}

func bondSubCost(cm CostModel, b1, b2 uint8) int {
	if b1 == b2 {
		return 0
	}
	if b1 == 0 {
		return cm.EdgeIns
	}
	if b2 == 0 {
		return cm.EdgeDel
	}
	diff := int(b1) - int(b2)
	if diff < 0 {
		diff = -diff
	}
	if diff*cm.EdgeSub < cm.EdgeDel+cm.EdgeIns {
		return diff * cm.EdgeSub
	}
	return cm.EdgeDel + cm.EdgeIns
}

// Compute exact full graph edit distance of a complete mapping map1to2 (length g1.N, -1 means deleted).
func evaluateCompleteMapping(cm CostModel, g1, g2 *MolGraph, map1to2 *[maxAtoms]int8) int {
	cost := 0
	var used2 [maxAtoms]bool

	for u := 0; u < g1.N; u++ {
		v := int(map1to2[u])
		if v < 0 {
			cost += cm.NodeDel
		} else {
			used2[v] = true
			cost += atomSubCost(cm, g1.Atoms[u], g2.Atoms[v])
		}
	}
	for v := 0; v < g2.N; v++ {
		if !used2[v] {
			cost += cm.NodeIns
		}
	}

	// Induced edge edits between g1 vertices
	for i := 0; i < g1.N; i++ {
		vi := int(map1to2[i])
		for j := i + 1; j < g1.N; j++ {
			vj := int(map1to2[j])
			b1 := g1.Bonds[i][j]
			if vi < 0 || vj < 0 {
				if b1 != 0 {
					cost += cm.EdgeDel
				}
			} else {
				b2 := g2.Bonds[vi][vj]
				cost += bondSubCost(cm, b1, b2)
			}
		}
	}

	// Edges in g2 whose endpoints are not both mapped from g1
	var inv2 [maxAtoms]int8
	for v := 0; v < g2.N; v++ {
		inv2[v] = -1
	}
	for u := 0; u < g1.N; u++ {
		if map1to2[u] >= 0 {
			inv2[map1to2[u]] = int8(u)
		}
	}
	for v1 := 0; v1 < g2.N; v1++ {
		for v2 := v1 + 1; v2 < g2.N; v2++ {
			if g2.Bonds[v1][v2] != 0 && (inv2[v1] < 0 || inv2[v2] < 0) {
				cost += cm.EdgeIns
			}
		}
	}
	return cost
}
