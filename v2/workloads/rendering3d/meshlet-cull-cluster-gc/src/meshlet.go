package main

import (
	"math"
	"sort"
)

type Meshlet struct {
	VertCount   uint8
	TriCount    uint8
	Verts       [MaxVtxPer]uint16
	LocalTris   [MaxTriPer * 3]uint8
	SphereCenter Vec3
	SphereRadius float32
	ConeAxis    Vec3
	ConeCutoff  float32 // sin(halfAngle) when front/back cone exists, else 1.0
}

type MeshletPack struct {
	Count    int32
	Meshlets [MaxMeshlets]Meshlet
}

type triOrder struct {
	idx int32
	key uint32
}

var (
	gTriEmitted [NumTris]bool
	gVertLocal  [NumVerts]int16
	gTriOrder   [NumTris]triOrder
	gCandTris   [512]int32
	gInCand     [NumTris]bool
)

func quantCoord10(v, minV, span float32) uint32 {
	t := (v - minV) / span
	if t < 0 {
		t = 0
	} else if t > 1 {
		t = 1
	}
	q := uint32(t * 1023.0)
	if q > 1023 {
		q = 1023
	}
	return q
}

func morton3D10(x, y, z uint32) uint32 {
	split := func(a uint32) uint32 {
		a &= 0x3ff
		a = (a | (a << 16)) & 0x030000ff
		a = (a | (a << 8)) & 0x0300f00f
		a = (a | (a << 4)) & 0x030c30c3
		a = (a | (a << 2)) & 0x09249249
		return a
	}
	return split(x) | (split(y) << 1) | (split(z) << 2)
}

func buildMeshlets(m *Mesh, pack *MeshletPack) {
	pack.Count = 0
	for i := 0; i < NumTris; i++ {
		gTriEmitted[i] = false
		gInCand[i] = false
	}
	for i := 0; i < NumVerts; i++ {
		gVertLocal[i] = -1
	}

	// Sort triangles by 3D Morton code for spatially coherent seed selection
	for i := 0; i < NumTris; i++ {
		c := m.TriCenter[i]
		mx := quantCoord10(c.X, -10.0, 20.0)
		my := quantCoord10(c.Y, -4.0, 8.0)
		mz := quantCoord10(c.Z, -10.0, 20.0)
		gTriOrder[i] = triOrder{idx: int32(i), key: morton3D10(mx, my, mz)}
	}
	orderSlice := gTriOrder[:]
	sort.Slice(orderSlice, func(i, j int) bool {
		return orderSlice[i].key < orderSlice[j].key
	})

	seedPtr := 0
	for {
		for seedPtr < NumTris && gTriEmitted[gTriOrder[seedPtr].idx] {
			seedPtr++
		}
		if seedPtr >= NumTris || pack.Count >= MaxMeshlets {
			break
		}

		ml := &pack.Meshlets[pack.Count]
		ml.VertCount = 0
		ml.TriCount = 0

		candCount := 0
		seed := gTriOrder[seedPtr].idx
		gCandTris[candCount] = seed
		gInCand[seed] = true
		candCount++

		clusterCenter := m.TriCenter[seed]

		for ml.TriCount < MaxTriPer && candCount > 0 {
			// Score frontier candidates: prefer maximal vertex reuse (fewest new vertices) + proximity
			bestPos := -1
			bestScore := float32(1e9)

			for ci := 0; ci < candCount; ci++ {
				t := gCandTris[ci]
				if gTriEmitted[t] {
					continue
				}
				newVerts := 0
				for k := 0; k < 3; k++ {
					if gVertLocal[m.Tris[t][k]] < 0 {
						newVerts++
					}
				}
				if int(ml.VertCount)+newVerts > MaxVtxPer {
					continue
				}
				d := v3Sub(m.TriCenter[t], clusterCenter)
				score := float32(newVerts)*10.0 + v3Dot(d, d)
				if score < bestScore {
					bestScore = score
					bestPos = ci
				}
			}

			if bestPos < 0 {
				break
			}

			t := gCandTris[bestPos]
			gCandTris[bestPos] = gCandTris[candCount-1]
			candCount--
			gInCand[t] = false
			gTriEmitted[t] = true

			ti := int(ml.TriCount)
			for k := 0; k < 3; k++ {
				gv := m.Tris[t][k]
				lv := gVertLocal[gv]
				if lv < 0 {
					lv = int16(ml.VertCount)
					ml.Verts[ml.VertCount] = gv
					gVertLocal[gv] = lv
					ml.VertCount++
				}
				ml.LocalTris[ti*3+k] = uint8(lv)
			}
			ml.TriCount++

			// Update running cluster center
			invN := 1.0 / float32(ml.TriCount)
			clusterCenter = v3Add(v3Scale(clusterCenter, float32(ml.TriCount-1)*invN), v3Scale(m.TriCenter[t], invN))

			// Push adjacent unemitted triangles into candidate frontier
			for k := 0; k < 3; k++ {
				gv := m.Tris[t][k]
				s := m.VertTriStart[gv]
				e := m.VertTriStart[gv+1]
				for p := s; p < e; p++ {
					nt := m.VertTris[p]
					if !gTriEmitted[nt] && !gInCand[nt] && candCount < len(gCandTris) {
						gCandTris[candCount] = nt
						gInCand[nt] = true
						candCount++
					}
				}
			}
		}

		// Clear candidate & vertex map flags for next meshlet
		for ci := 0; ci < candCount; ci++ {
			gInCand[gCandTris[ci]] = false
		}
		for vi := 0; vi < int(ml.VertCount); vi++ {
			gVertLocal[ml.Verts[vi]] = -1
		}

		computeMeshletBounds(m, ml)
		pack.Count++
	}
}

func computeMeshletBounds(m *Mesh, ml *Meshlet) {
	// 1. Ritter bounding sphere over meshlet vertices
	vc := int(ml.VertCount)
	center := Vec3{}
	for i := 0; i < vc; i++ {
		center = v3Add(center, m.Pos[ml.Verts[i]])
	}
	center = v3Scale(center, 1.0/float32(vc))

	radius := float32(0.0)
	for i := 0; i < vc; i++ {
		d := v3Len(v3Sub(m.Pos[ml.Verts[i]], center))
		if d > radius {
			radius = d
		}
	}
	// Grow Ritter sphere iteratively with extremal passes
	for i := 0; i < vc; i++ {
		p := m.Pos[ml.Verts[i]]
		diff := v3Sub(p, center)
		dist := v3Len(diff)
		if dist > radius {
			half := 0.5 * (dist - radius)
			radius += half
			center = v3Add(center, v3Scale(diff, half/dist))
		}
	}
	ml.SphereCenter = center
	ml.SphereRadius = radius + 1e-4

	// 2. Average normal cone axis + conservative sin(halfAngle) cutoff
	avgN := Vec3{}
	tc := int(ml.TriCount)
	for t := 0; t < tc; t++ {
		v0 := ml.Verts[ml.LocalTris[t*3+0]]
		v1 := ml.Verts[ml.LocalTris[t*3+1]]
		v2 := ml.Verts[ml.LocalTris[t*3+2]]
		p0, p1, p2 := m.Pos[v0], m.Pos[v1], m.Pos[v2]
		cr := v3Cross(v3Sub(p1, p0), v3Sub(p2, p0))
		avgN = v3Add(avgN, cr)
	}
	axis := v3Norm(avgN)
	ml.ConeAxis = axis

	minDot := float32(1.0)
	for t := 0; t < tc; t++ {
		v0 := ml.Verts[ml.LocalTris[t*3+0]]
		v1 := ml.Verts[ml.LocalTris[t*3+1]]
		v2 := ml.Verts[ml.LocalTris[t*3+2]]
		p0, p1, p2 := m.Pos[v0], m.Pos[v1], m.Pos[v2]
		tn := v3Norm(v3Cross(v3Sub(p1, p0), v3Sub(p2, p0)))
		d := v3Dot(tn, axis)
		if d < minDot {
			minDot = d
		}
	}

	if minDot <= 0.05 {
		ml.ConeCutoff = 1.0
	} else {
		sinA := math.Sqrt(math.Max(0.0, 1.0-float64(minDot*minDot)))
		ml.ConeCutoff = float32(sinA)
	}
}
