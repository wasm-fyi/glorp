package main

type Tri struct {
	V [3]int32
}

type Triangulator struct {
	Order    [MaxVerts]int32
	Tris     [MaxTriangles]Tri
	TriCount int
}

func (t *Triangulator) Triangulate(pts []Point2) bool {
	n := len(pts)
	if n < 3 || n > MaxVerts {
		return false
	}
	for i := 0; i < n; i++ {
		t.Order[i] = int32(i)
	}
	t.TriCount = 0
	rem := n

	guard := 0
	maxGuard := n * n * 2
	idx := 0
	for rem > 3 {
		if guard > maxGuard {
			return false
		}
		guard++
		if idx >= rem {
			idx = 0
		}
		prevIdx := idx - 1
		if prevIdx < 0 {
			prevIdx = rem - 1
		}
		nextIdx := idx + 1
		if nextIdx >= rem {
			nextIdx = 0
		}

		ia := int(t.Order[prevIdx])
		ib := int(t.Order[idx])
		ic := int(t.Order[nextIdx])
		a, b, c := pts[ia], pts[ib], pts[ic]

		// Ear must be strictly convex (CCW)
		if Cross2(a, b, c) <= 0 {
			idx++
			continue
		}

		// No other active reflex vertex may lie inside triangle (a, b, c)
		hasInside := false
		for k := 0; k < rem; k++ {
			if k == prevIdx || k == idx || k == nextIdx {
				continue
			}
			pk := int(t.Order[k])
			if PointInTriangle(pts[pk], a, b, c) {
				hasInside = true
				break
			}
		}
		if hasInside {
			idx++
			continue
		}

		t.Tris[t.TriCount] = Tri{V: [3]int32{int32(ia), int32(ib), int32(ic)}}
		t.TriCount++

		// Clip ear vertex idx
		for k := idx; k+1 < rem; k++ {
			t.Order[k] = t.Order[k+1]
		}
		rem--
		if idx >= rem {
			idx = 0
		}
	}

	if rem == 3 {
		t.Tris[t.TriCount] = Tri{V: [3]int32{t.Order[0], t.Order[1], t.Order[2]}}
		t.TriCount++
	}
	return t.TriCount == n-2
}
