package main

type Diagonal struct {
	U      int32
	V      int32
	PolyA  int32
	PolyB  int32
	Pruned bool
}

type ConvexPoly struct {
	Len   int32
	Alive bool
	Verts [MaxVerts]int32
}

type HMWorkspace struct {
	Polys     [MaxTriangles]ConvexPoly
	PolyCount int
	Diags     [MaxDiagonals]Diagonal
	DiagCount int
	EdgeTri   [MaxVerts][MaxVerts]int32
	Merged    [MaxVerts]int32
	TmpPoly   [MaxVerts]Point2
}

type HMStats struct {
	InitialTris   int
	FinalPieces   int
	PrunedDiags   int
	KeptDiags     int
	ReflexCount   int
	OriginalArea2 int64
	PiecesArea2   int64
	Violations    int
}

func (w *HMWorkspace) Reset(n int) {
	w.PolyCount = 0
	w.DiagCount = 0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			w.EdgeTri[i][j] = -1
		}
	}
}

func findNeighborIndices(p *ConvexPoly, u, v int32) (posU int, posV int, ok bool) {
	m := int(p.Len)
	posU = -1
	posV = -1
	for i := 0; i < m; i++ {
		next := i + 1
		if next == m {
			next = 0
		}
		if p.Verts[i] == u && p.Verts[next] == v {
			return i, next, true
		}
	}
	return -1, -1, false
}

// Decompose runs Hertel-Mehlhorn diagonal pruning over a triangulated CCW polygon.
func (w *HMWorkspace) Decompose(pts []Point2, tri *Triangulator) HMStats {
	n := len(pts)
	w.Reset(n)

	w.PolyCount = tri.TriCount
	for ti := 0; ti < tri.TriCount; ti++ {
		t := tri.Tris[ti]
		p := &w.Polys[ti]
		p.Len = 3
		p.Alive = true
		p.Verts[0] = t.V[0]
		p.Verts[1] = t.V[1]
		p.Verts[2] = t.V[2]

		for e := 0; e < 3; e++ {
			a := int(t.V[e])
			b := int(t.V[(e+1)%3])
			w.EdgeTri[a][b] = int32(ti)
		}
	}

	// Collect internal diagonals (shared by two oppositely oriented triangle half-edges)
	for ti := 0; ti < tri.TriCount; ti++ {
		t := tri.Tris[ti]
		for e := 0; e < 3; e++ {
			u := t.V[e]
			v := t.V[(e+1)%3]
			opp := w.EdgeTri[v][u]
			if opp >= 0 && int(opp) > ti {
				w.Diags[w.DiagCount] = Diagonal{
					U:      u,
					V:      v,
					PolyA:  int32(ti), // contains directed edge u -> v
					PolyB:  opp,       // contains directed edge v -> u
					Pruned: false,
				}
				w.DiagCount++
			}
		}
	}

	// Hertel-Mehlhorn greedy diagonal pruning:
	// Remove diagonal (u, v) iff merging PolyA (with u->v) and PolyB (with v->u)
	// produces non-reflex angles at both u and v.
	pruned := 0
	for di := 0; di < w.DiagCount; di++ {
		d := &w.Diags[di]
		if d.Pruned || d.PolyA == d.PolyB {
			continue
		}
		pa := &w.Polys[d.PolyA]
		pb := &w.Polys[d.PolyB]
		if !pa.Alive || !pb.Alive {
			continue
		}

		// Find u -> v in PolyA and v -> u in PolyB
		au, av, okA := findNeighborIndices(pa, d.U, d.V)
		bv, bu, okB := findNeighborIndices(pb, d.V, d.U)
		if !okA || !okB {
			continue
		}

		ma := int(pa.Len)
		mb := int(pb.Len)

		// At u: prev in PolyA is (au - 1 + ma) % ma; next in PolyB is (bu + 1) % mb
		uPrev := pa.Verts[(au-1+ma)%ma]
		uNext := pb.Verts[(bu+1)%mb]
		if Cross2(pts[uPrev], pts[d.U], pts[uNext]) < 0 {
			continue
		}

		// At v: prev in PolyB is (bv - 1 + mb) % mb; next in PolyA is (av + 1) % ma
		vPrev := pb.Verts[(bv-1+mb)%mb]
		vNext := pa.Verts[(av+1)%ma]
		if Cross2(pts[vPrev], pts[d.V], pts[vNext]) < 0 {
			continue
		}

		// Diagonal is inessential: merge PolyB into PolyA in CCW order.
		// Merged ring: from av (v) around PolyA to au (u), then from (bu+1) around PolyB to (bv-1).
		mLen := 0
		for k := 0; k < ma; k++ {
			idx := (av + k) % ma
			w.Merged[mLen] = pa.Verts[idx]
			mLen++
		}
		// Now w.Merged[mLen-1] == u, and w.Merged[0] == v.
		// Append vertices of PolyB strictly between u (bu) and v (bv)
		for k := 1; k < mb-1; k++ {
			idx := (bu + k) % mb
			w.Merged[mLen] = pb.Verts[idx]
			mLen++
		}

		pa.Len = int32(mLen)
		for k := 0; k < mLen; k++ {
			pa.Verts[k] = w.Merged[k]
		}
		pb.Alive = false
		d.Pruned = true
		pruned++

		// Redirect all remaining diagonals referencing PolyB to PolyA
		oldB := d.PolyB
		newA := d.PolyA
		for dj := 0; dj < w.DiagCount; dj++ {
			if w.Diags[dj].Pruned {
				continue
			}
			if w.Diags[dj].PolyA == oldB {
				w.Diags[dj].PolyA = newA
			}
			if w.Diags[dj].PolyB == oldB {
				w.Diags[dj].PolyB = newA
			}
		}
	}

	// Verify convexity of all surviving pieces and area conservation
	var stats HMStats
	stats.InitialTris = tri.TriCount
	stats.PrunedDiags = pruned
	stats.KeptDiags = w.DiagCount - pruned
	stats.ReflexCount = CountReflexVertices(pts)
	stats.OriginalArea2 = SignedArea2(pts)

	for pi := 0; pi < w.PolyCount; pi++ {
		p := &w.Polys[pi]
		if !p.Alive {
			continue
		}
		stats.FinalPieces++
		m := int(p.Len)
		for k := 0; k < m; k++ {
			w.TmpPoly[k] = pts[p.Verts[k]]
			prev := k - 1
			if prev < 0 {
				prev = m - 1
			}
			next := k + 1
			if next == m {
				next = 0
			}
			if Cross2(pts[p.Verts[prev]], pts[p.Verts[k]], pts[p.Verts[next]]) < 0 {
				stats.Violations++
			}
		}
		stats.PiecesArea2 += SignedArea2(w.TmpPoly[:m])
	}
	if stats.PiecesArea2 != stats.OriginalArea2 {
		stats.Violations++
	}
	if stats.FinalPieces > 4*stats.ReflexCount+1 {
		stats.Violations++
	}
	return stats
}
