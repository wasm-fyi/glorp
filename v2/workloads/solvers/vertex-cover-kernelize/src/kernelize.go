package main

type KernelStats struct {
	PendantElims  int32
	TriangleElims int32
	BussElims     int32
	NTForcedIn    int32
	NTForcedOut   int32
	CrownElims    int32
	HalfIntLB     int32
}

const infDist = int32(1 << 28)

// Hopcroft-Karp BFS on doubled bipartite graph (or restricted L/R masks).
func (g *VCGraph) hkBFS(useLRMasks bool) bool {
	qh := int32(0)
	qt := int32(0)
	for u := int32(0); u < g.N; u++ {
		if !g.Active[u] || (useLRMasks && !g.InIndep[u]) {
			g.Dist[u] = infDist
			continue
		}
		if g.PairL[u] < 0 {
			g.Dist[u] = 0
			g.Queue[qt] = u
			qt++
		} else {
			g.Dist[u] = infDist
		}
	}
	found := false
	for qh < qt {
		u := g.Queue[qh]
		qh++
		du := g.Dist[u]
		for i := int32(0); i < g.AdjLen[u]; i++ {
			v := g.Adj[u][i]
			if !g.Active[v] || (useLRMasks && !g.InNeigh[v]) {
				continue
			}
			pu := g.PairR[v]
			if pu < 0 {
				found = true
			} else if g.Dist[pu] == infDist {
				g.Dist[pu] = du + 1
				g.Queue[qt] = pu
				qt++
			}
		}
	}
	return found
}

func (g *VCGraph) hkDFS(u int32, useLRMasks bool) bool {
	du := g.Dist[u]
	for i := int32(0); i < g.AdjLen[u]; i++ {
		v := g.Adj[u][i]
		if !g.Active[v] || (useLRMasks && !g.InNeigh[v]) {
			continue
		}
		pu := g.PairR[v]
		if pu < 0 || (g.Dist[pu] == du+1 && g.hkDFS(pu, useLRMasks)) {
			g.PairL[u] = v
			g.PairR[v] = u
			return true
		}
	}
	g.Dist[u] = infDist
	return false
}

func (g *VCGraph) hopcroftKarp(useLRMasks bool) int32 {
	for i := int32(0); i < g.N; i++ {
		g.PairL[i] = -1
		g.PairR[i] = -1
	}
	matching := int32(0)
	for g.hkBFS(useLRMasks) {
		for u := int32(0); u < g.N; u++ {
			if !g.Active[u] || (useLRMasks && !g.InIndep[u]) {
				continue
			}
			if g.PairL[u] < 0 && g.hkDFS(u, useLRMasks) {
				matching++
			}
		}
	}
	return matching
}

// Nemhauser-Trotter half-integral LP kernelization using Konig's theorem
// on the doubled bipartite graph B = (L, R, E_B).
// Returns (changed, halfIntegralLowerBound).
func (g *VCGraph) applyNemhauserTrotter(kRem *int32, stats *KernelStats) (bool, int32) {
	matching := g.hopcroftKarp(false)
	if matching == 0 {
		return false, 0
	}

	// Alternating BFS from unmatched vertices in L to find Z = Z_L U Z_R
	for i := int32(0); i < g.N; i++ {
		g.VisL[i] = false
		g.VisR[i] = false
	}
	qh := int32(0)
	qt := int32(0)
	for u := int32(0); u < g.N; u++ {
		if g.Active[u] && g.PairL[u] < 0 {
			g.VisL[u] = true
			g.Queue[qt] = u
			qt++
		}
	}
	for qh < qt {
		u := g.Queue[qh]
		qh++
		for i := int32(0); i < g.AdjLen[u]; i++ {
			v := g.Adj[u][i]
			if !g.Active[v] || g.PairL[u] == v || g.VisR[v] {
				continue
			}
			g.VisR[v] = true
			mu := g.PairR[v]
			if mu >= 0 && !g.VisL[mu] {
				g.VisL[mu] = true
				g.Queue[qt] = mu
				qt++
			}
		}
	}

	// Konig minimum vertex cover of B: C_L = L \ VisL, C_R = VisR
	changed := false
	halfCount := int32(0)
	for v := int32(0); v < g.N; v++ {
		if !g.Active[v] {
			continue
		}
		inCL := !g.VisL[v]
		inCR := g.VisR[v]
		if inCL && inCR {
			// x_v = 1 -> forced IN vertex cover
			g.SelectInCover(v)
			*kRem--
			stats.NTForcedIn++
			changed = true
		} else if !inCL && !inCR {
			// x_v = 0 -> forced OUT (all neighbors are in V_1)
			g.RemoveVertex(v)
			stats.NTForcedOut++
			changed = true
		} else {
			halfCount++
		}
	}
	lb := (halfCount + 1) / 2
	if lb > stats.HalfIntLB {
		stats.HalfIntLB = lb
	}
	return changed, lb
}

// Crown reduction: greedily construct a maximal independent set I among
// low-degree active vertices, let H = N(I), compute max matching (I, H),
// and peel any crown (I_c, H_c) where unmatched I_0 reaches H_c and M saturates H_c.
func (g *VCGraph) applyCrownReduction(kRem *int32, stats *KernelStats) bool {
	for i := int32(0); i < g.N; i++ {
		g.InIndep[i] = false
		g.InNeigh[i] = false
	}
	// Greedy independent set favoring low-degree vertices
	for degTarget := int32(1); degTarget <= 6; degTarget++ {
		for u := int32(0); u < g.N; u++ {
			if !g.Active[u] || g.InIndep[u] || g.InNeigh[u] || g.ActDeg[u] > degTarget {
				continue
			}
			ok := true
			for i := int32(0); i < g.AdjLen[u]; i++ {
				nb := g.Adj[u][i]
				if g.Active[nb] && g.InIndep[nb] {
					ok = false
					break
				}
			}
			if ok {
				g.InIndep[u] = true
				for i := int32(0); i < g.AdjLen[u]; i++ {
					nb := g.Adj[u][i]
					if g.Active[nb] {
						g.InNeigh[nb] = true
					}
				}
			}
		}
	}

	m := g.hopcroftKarp(true)
	if m == 0 {
		return false
	}

	for i := int32(0); i < g.N; i++ {
		g.VisL[i] = false
		g.VisR[i] = false
	}
	qh := int32(0)
	qt := int32(0)
	for u := int32(0); u < g.N; u++ {
		if g.Active[u] && g.InIndep[u] && g.PairL[u] < 0 {
			g.VisL[u] = true
			g.Queue[qt] = u
			qt++
		}
	}
	if qt == 0 {
		return false
	}

	for qh < qt {
		u := g.Queue[qh]
		qh++
		for i := int32(0); i < g.AdjLen[u]; i++ {
			v := g.Adj[u][i]
			if !g.Active[v] || !g.InNeigh[v] || g.VisR[v] {
				continue
			}
			g.VisR[v] = true
			mu := g.PairR[v]
			if mu >= 0 && !g.VisL[mu] {
				g.VisL[mu] = true
				g.Queue[qt] = mu
				qt++
			}
		}
	}

	// Verify every vertex in VisR is matched inside VisL (crown witness)
	crownCount := int32(0)
	for v := int32(0); v < g.N; v++ {
		if g.VisR[v] {
			if g.PairR[v] < 0 || !g.VisL[g.PairR[v]] {
				return false
			}
			crownCount++
		}
	}
	if crownCount == 0 {
		return false
	}

	for v := int32(0); v < g.N; v++ {
		if g.VisR[v] && g.Active[v] {
			g.SelectInCover(v)
			*kRem--
			stats.CrownElims++
		}
	}
	for u := int32(0); u < g.N; u++ {
		if g.VisL[u] && g.Active[u] {
			g.RemoveVertex(u)
		}
	}
	return true
}

// Applies Buss, Degree-0/1/Triangle, Crown, and Nemhauser-Trotter reductions to fixpoint.
// Returns (feasible, halfIntegralLowerBound).
func (g *VCGraph) Kernelize(kRem *int32, stats *KernelStats, useLP bool) (bool, int32) {
	lb := int32(0)
	for {
		if *kRem < 0 {
			return false, lb
		}
		changed := false

		// 1. Degree-0, Degree-1 (pendant), Degree-2 triangle, and Buss rules
		for v := int32(0); v < g.N; v++ {
			if !g.Active[v] {
				continue
			}
			d := g.ActDeg[v]
			if d == 0 {
				g.RemoveVertex(v)
				changed = true
			} else if d == 1 {
				u := g.FirstActiveNeighbor(v)
				if u >= 0 {
					g.SelectInCover(u)
					g.RemoveVertex(v)
					*kRem--
					stats.PendantElims++
					changed = true
					if *kRem < 0 {
						return false, lb
					}
				}
			} else if d == 2 {
				u, w := g.TwoActiveNeighbors(v)
				if u >= 0 && w >= 0 && g.HasEdge(u, w) {
					g.SelectInCover(u)
					g.SelectInCover(w)
					g.RemoveVertex(v)
					*kRem -= 2
					stats.TriangleElims++
					changed = true
					if *kRem < 0 {
						return false, lb
					}
				}
			} else if d > *kRem {
				g.SelectInCover(v)
				*kRem--
				stats.BussElims++
				changed = true
				if *kRem < 0 {
					return false, lb
				}
			}
		}

		if changed {
			continue
		}

		// 2. Crown reduction
		if g.applyCrownReduction(kRem, stats) {
			if *kRem < 0 {
				return false, lb
			}
			continue
		}

		// 3. Nemhauser-Trotter half-integral LP kernelization
		if useLP {
			ntChanged, ntLB := g.applyNemhauserTrotter(kRem, stats)
			if ntLB > lb {
				lb = ntLB
			}
			if *kRem < 0 || lb > *kRem {
				return false, lb
			}
			if ntChanged {
				continue
			}
		}
		break
	}
	return *kRem >= 0 && lb <= *kRem, lb
}
