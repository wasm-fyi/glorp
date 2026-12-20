package main

import (
	"math"
	"slices"
)

type bvh4StackEntry struct {
	nodeIdx int32
	tMin    float32
}

var (
	gBvh2Stack [128]int32
	gBvh4Stack [256]bvh4StackEntry
)

type Ray struct {
	Ox, Oy, Oz       float32
	Dx, Dy, Dz       float32
	InvDx, InvDy, InvDz float32
	TMax             float32
}

type RayHit struct {
	T           float32
	PrimID      int32
	NodesVisited int32
	TriTests    int32
}

func makeRay(ox, oy, oz, dx, dy, dz float32) Ray {
	lenSq := dx*dx + dy*dy + dz*dz
	invLen := float32(1.0 / math.Sqrt(float64(lenSq)))
	dx *= invLen
	dy *= invLen
	dz *= invLen
	// Avoid zero denominators cleanly for deterministic slab clipping
	const eps = float32(1e-7)
	if dx >= 0 && dx < eps {
		dx = eps
	} else if dx < 0 && dx > -eps {
		dx = -eps
	}
	if dy >= 0 && dy < eps {
		dy = eps
	} else if dy < 0 && dy > -eps {
		dy = -eps
	}
	if dz >= 0 && dz < eps {
		dz = eps
	} else if dz < 0 && dz > -eps {
		dz = -eps
	}
	return Ray{
		Ox: ox, Oy: oy, Oz: oz,
		Dx: dx, Dy: dy, Dz: dz,
		InvDx: 1.0 / dx, InvDy: 1.0 / dy, InvDz: 1.0 / dz,
		TMax: 1e20,
	}
}

// Moller-Trumbore ray-triangle intersection against reordered SoA triangle index `idx`
func intersectTriOrd(s *TriangleScene, idx int32, r *Ray, tBest float32) (float32, bool) {
	e1x, e1y, e1z := s.OrdE1X[idx], s.OrdE1Y[idx], s.OrdE1Z[idx]
	e2x, e2y, e2z := s.OrdE2X[idx], s.OrdE2Y[idx], s.OrdE2Z[idx]

	px := r.Dy*e2z - r.Dz*e2y
	py := r.Dz*e2x - r.Dx*e2z
	pz := r.Dx*e2y - r.Dy*e2x

	det := e1x*px + e1y*py + e1z*pz
	if det > -1e-7 && det < 1e-7 {
		return tBest, false
	}
	invDet := 1.0 / det

	tx := r.Ox - s.OrdV0X[idx]
	ty := r.Oy - s.OrdV0Y[idx]
	tz := r.Oz - s.OrdV0Z[idx]

	u := (tx*px + ty*py + tz*pz) * invDet
	if u < 0.0 || u > 1.0 {
		return tBest, false
	}

	qx := ty*e1z - tz*e1y
	qy := tz*e1x - tx*e1z
	qz := tx*e1y - ty*e1x

	v := (r.Dx*qx + r.Dy*qy + r.Dz*qz) * invDet
	if v < 0.0 || u+v > 1.0 {
		return tBest, false
	}

	t := (e2x*qx + e2y*qy + e2z*qz) * invDet
	if t > 1e-4 && t < tBest {
		return t, true
	}
	return tBest, false
}

// Scalar slab ray-AABB intersection returning entry distance tNear (or InfPos on miss)
func intersectBoxScalar(mnx, mny, mnz, mxx, mxy, mxz float32, r *Ray, tMax float32) (float32, bool) {
	tx0 := (mnx - r.Ox) * r.InvDx
	tx1 := (mxx - r.Ox) * r.InvDx
	tNear := minF32(tx0, tx1)
	tFar := maxF32(tx0, tx1)

	ty0 := (mny - r.Oy) * r.InvDy
	ty1 := (mxy - r.Oy) * r.InvDy
	tNear = maxF32(tNear, minF32(ty0, ty1))
	tFar = minF32(tFar, maxF32(ty0, ty1))

	tz0 := (mnz - r.Oz) * r.InvDz
	tz1 := (mxz - r.Oz) * r.InvDz
	tNear = maxF32(tNear, minF32(tz0, tz1))
	tFar = minF32(tFar, maxF32(tz0, tz1))

	if tFar >= maxF32(tNear, 0.0) && tNear < tMax {
		return tNear, true
	}
	return InfPos, false
}

// Reference brute-force ray intersection across all triangles (used for KAT verification)
func traceBruteForce(s *TriangleScene, r *Ray) RayHit {
	hit := RayHit{T: r.TMax, PrimID: -1}
	for i := int32(0); i < s.NumPrims; i++ {
		t, ok := intersectTriOrd(s, i, r, hit.T)
		hit.TriTests++
		if ok {
			hit.T = t
			hit.PrimID = s.OrigID[i]
		}
	}
	return hit
}

// Ordered front-to-back BVH2 ray traversal
func traceBvh2(s *TriangleScene, bvh *Bvh2Tree, r *Ray) RayHit {
	hit := RayHit{T: r.TMax, PrimID: -1}
	if _, ok := intersectBoxScalar(bvh.MinX[0], bvh.MinY[0], bvh.MinZ[0], bvh.MaxX[0], bvh.MaxY[0], bvh.MaxZ[0], r, hit.T); !ok {
		return hit
	}

	sp := 0
	gBvh2Stack[sp] = 0
	sp++

	for sp > 0 {
		sp--
		ni := gBvh2Stack[sp]
		hit.NodesVisited++

		cnt := bvh.PrimCount[ni]
		if cnt > 0 {
			first := bvh.LeftFirst[ni]
			for i := first; i < first+cnt; i++ {
				t, ok := intersectTriOrd(s, i, r, hit.T)
				hit.TriTests++
				if ok {
					hit.T = t
					hit.PrimID = s.OrigID[i]
				}
			}
			continue
		}

		left := bvh.LeftFirst[ni]
		right := left + 1
		tl, hl := intersectBoxScalar(bvh.MinX[left], bvh.MinY[left], bvh.MinZ[left], bvh.MaxX[left], bvh.MaxY[left], bvh.MaxZ[left], r, hit.T)
		tr, hr := intersectBoxScalar(bvh.MinX[right], bvh.MinY[right], bvh.MinZ[right], bvh.MaxX[right], bvh.MaxY[right], bvh.MaxZ[right], r, hit.T)

		if hl && hr {
			if tl < tr {
				gBvh2Stack[sp] = right
				sp++
				gBvh2Stack[sp] = left
				sp++
			} else {
				gBvh2Stack[sp] = left
				sp++
				gBvh2Stack[sp] = right
				sp++
			}
		} else if hl {
			gBvh2Stack[sp] = left
			sp++
		} else if hr {
			gBvh2Stack[sp] = right
			sp++
		}
	}
	return hit
}

// 4-wide vectorizable Kay-Kajiya slab clipping of all 4 child AABBs in a BVH4 node simultaneously
func clipBvh4Children(node *Bvh4Node, r *Ray, tMax float32) (tNear [4]float32, tFar [4]float32) {
	var tx0, tx1, ty0, ty1, tz0, tz1 [4]float32
	for k := 0; k < 4; k++ {
		tx0[k] = (node.MinX[k] - r.Ox) * r.InvDx
		tx1[k] = (node.MaxX[k] - r.Ox) * r.InvDx
		ty0[k] = (node.MinY[k] - r.Oy) * r.InvDy
		ty1[k] = (node.MaxY[k] - r.Oy) * r.InvDy
		tz0[k] = (node.MinZ[k] - r.Oz) * r.InvDz
		tz1[k] = (node.MaxZ[k] - r.Oz) * r.InvDz
	}
	for k := 0; k < 4; k++ {
		nx := minF32(tx0[k], tx1[k])
		fx := maxF32(tx0[k], tx1[k])
		ny := minF32(ty0[k], ty1[k])
		fy := maxF32(ty0[k], ty1[k])
		nz := minF32(tz0[k], tz1[k])
		fz := maxF32(tz0[k], tz1[k])

		tn := maxF32(maxF32(nx, ny), maxF32(nz, 0.0))
		tf := minF32(minF32(fx, fy), minF32(fz, tMax))
		tNear[k] = tn
		tFar[k] = tf
	}
	return
}

// High-throughput BVH4 ray traversal with 4-wide child slab clipping and front-to-back child ordering
func traceBvh4(s *TriangleScene, bvh4 *Bvh4Tree, r *Ray) RayHit {
	hit := RayHit{T: r.TMax, PrimID: -1}
	if bvh4.NumNodes == 0 {
		return hit
	}

	sp := 0
	gBvh4Stack[sp] = bvh4StackEntry{nodeIdx: 0, tMin: 0.0}
	sp++

	for sp > 0 {
		sp--
		entry := gBvh4Stack[sp]
		if entry.tMin >= hit.T {
			continue
		}

		node := &bvh4.Nodes[entry.nodeIdx]
		hit.NodesVisited++

		tNear, tFar := clipBvh4Children(node, r, hit.T)

		// Collect hit children and push farthest first (so closest pops first)
		var hitIdx [4]int32
		var hitDist [4]float32
		nHits := 0

		for k := int32(0); k < node.NumValid; k++ {
			if tFar[k] >= tNear[k] && tNear[k] < hit.T {
				if node.ChildCount[k] > 0 {
					// Leaf child: intersect triangles immediately to tighten hit.T early!
					first := node.ChildRef[k]
					cnt := node.ChildCount[k]
					for i := first; i < first+cnt; i++ {
						t, ok := intersectTriOrd(s, i, r, hit.T)
						hit.TriTests++
						if ok {
							hit.T = t
							hit.PrimID = s.OrigID[i]
						}
					}
				} else if node.ChildRef[k] >= 0 {
					hitIdx[nHits] = node.ChildRef[k]
					hitDist[nHits] = tNear[k]
					nHits++
				}
			}
		}

		// Insertion sort up to 4 internal children descending by tNear (push farthest first)
		for a := 1; a < nHits; a++ {
			keyD := hitDist[a]
			keyI := hitIdx[a]
			b := a - 1
			for b >= 0 && hitDist[b] < keyD {
				hitDist[b+1] = hitDist[b]
				hitIdx[b+1] = hitIdx[b]
				b--
			}
			hitDist[b+1] = keyD
			hitIdx[b+1] = keyI
		}

		for h := 0; h < nHits; h++ {
			if hitDist[h] < hit.T {
				gBvh4Stack[sp] = bvh4StackEntry{nodeIdx: hitIdx[h], tMin: hitDist[h]}
				sp++
			}
		}
	}
	return hit
}

// Compute percentile ray traversal statistics using Go stdlib slices.Sort (zero-alloc)
func summarizeDepths(depths []int) (p50, p95, maxVal int) {
	if len(depths) == 0 {
		return 0, 0, 0
	}
	slices.Sort(depths)
	p50 = depths[len(depths)/2]
	p95 = depths[(len(depths)*95)/100]
	maxVal = depths[len(depths)-1]
	return
}
