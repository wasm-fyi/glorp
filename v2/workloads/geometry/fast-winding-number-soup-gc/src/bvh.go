package main

import "math"

type BVHNode struct {
	BMin     Vec3
	BMax     Vec3
	P        Vec3       // Area-weighted centroid (multipole expansion center)
	R        float64    // Bounding radius around P
	Dipole   Vec3       // Zeroth/Dipole area-normal sum: N = sum(A_t * n_t)
	Quad     [9]float64 // Quadrupole tensor Q_{ij} = sum(A_t * (c_{t,i} - P_i) * n_{t,j})
	Left     int32
	Right    int32
	TriStart int32
	TriCount int32
}

type WindingBVH struct {
	Soup    *SoupBuffer
	Indices [MaxTris]int32
	Nodes   [MaxNodes]BVHNode
	Stack   [128]int32
	NumN    int32
}

func (b *WindingBVH) centroidCoord(triIdx int32, axis int) float64 {
	c := b.Soup.Tris[triIdx].Centroid
	if axis == 0 {
		return c.X
	} else if axis == 1 {
		return c.Y
	}
	return c.Z
}

// In-place Quickselect / Median partition around `mid` along `axis` in O(n) average (zero alloc!)
func (b *WindingBVH) partitionAxis(lo, hi, target int32, axis int) {
	for lo < hi {
		pivotIdx := lo + (hi-lo)/2
		pivotVal := b.centroidCoord(b.Indices[pivotIdx], axis)
		b.Indices[pivotIdx], b.Indices[hi] = b.Indices[hi], b.Indices[pivotIdx]
		store := lo
		for i := lo; i < hi; i++ {
			if b.centroidCoord(b.Indices[i], axis) < pivotVal {
				b.Indices[store], b.Indices[i] = b.Indices[i], b.Indices[store]
				store++
			}
		}
		b.Indices[store], b.Indices[hi] = b.Indices[hi], b.Indices[store]
		if store == target {
			return
		} else if store < target {
			lo = store + 1
		} else {
			hi = store - 1
		}
	}
}

func (b *WindingBVH) Build(soup *SoupBuffer) {
	b.Soup = soup
	b.NumN = 0
	n := soup.NumT
	for i := 0; i < n; i++ {
		b.Indices[i] = int32(i)
	}
	if n == 0 {
		return
	}
	b.buildRec(0, int32(n))
}

func (b *WindingBVH) buildRec(start, end int32) int32 {
	nodeID := b.NumN
	b.NumN++
	node := &b.Nodes[nodeID]

	first := &b.Soup.Tris[b.Indices[start]]
	bmin := first.A.Min(first.B).Min(first.C)
	bmax := first.A.Max(first.B).Max(first.C)
	var sumArea float64
	var sumP Vec3
	var sumN Vec3

	for k := start; k < end; k++ {
		t := &b.Soup.Tris[b.Indices[k]]
		bmin = bmin.Min(t.A).Min(t.B).Min(t.C)
		bmax = bmax.Max(t.A).Max(t.B).Max(t.C)
		sumArea += t.Area
		sumP = sumP.Add(t.Centroid.Scale(t.Area))
		sumN = sumN.Add(t.AreaVec)
	}

	var P Vec3
	if sumArea > 1e-18 {
		P = sumP.Scale(1.0 / sumArea)
	} else {
		P = bmin.Add(bmax).Scale(0.5)
	}

	var maxR2 float64
	var q [9]float64
	for k := start; k < end; k++ {
		t := &b.Soup.Tris[b.Indices[k]]
		da := t.A.Sub(P).Len2()
		db := t.B.Sub(P).Len2()
		dc := t.C.Sub(P).Len2()
		if da > maxR2 {
			maxR2 = da
		}
		if db > maxR2 {
			maxR2 = db
		}
		if dc > maxR2 {
			maxR2 = dc
		}
		off := t.Centroid.Sub(P)
		nv := t.AreaVec
		q[0] += off.X * nv.X
		q[1] += off.X * nv.Y
		q[2] += off.X * nv.Z
		q[3] += off.Y * nv.X
		q[4] += off.Y * nv.Y
		q[5] += off.Y * nv.Z
		q[6] += off.Z * nv.X
		q[7] += off.Z * nv.Y
		q[8] += off.Z * nv.Z
	}

	node.BMin = bmin
	node.BMax = bmax
	node.P = P
	node.R = math.Sqrt(maxR2)
	node.Dipole = sumN
	node.Quad = q

	count := end - start
	if count <= 8 || b.NumN+2 >= MaxNodes {
		node.Left = -1
		node.Right = -1
		node.TriStart = start
		node.TriCount = count
		return nodeID
	}

	ext := bmax.Sub(bmin)
	axis := 0
	if ext.Y > ext.X && ext.Y >= ext.Z {
		axis = 1
	} else if ext.Z > ext.X && ext.Z >= ext.Y {
		axis = 2
	}

	mid := start + count/2
	b.partitionAxis(start, end-1, mid, axis)
	node.TriStart = start
	node.TriCount = 0
	leftID := b.buildRec(start, mid)
	rightID := b.buildRec(mid, end)
	node.Left = leftID
	node.Right = rightID
	return nodeID
}

// Evaluate Barill-Dickson dipole + quadrupole Taylor approximation of winding number
func evalMultipole(node *BVHNode, q Vec3) float64 {
	d := node.P.Sub(q)
	r2 := d.Len2()
	if r2 < 1e-18 {
		return 0.0
	}
	r := math.Sqrt(r2)
	r3 := r2 * r
	r5 := r3 * r2

	dipole := d.Dot(node.Dipole) / r3

	qt := &node.Quad
	trace := qt[0] + qt[4] + qt[8]
	dqd := d.X*(qt[0]*d.X+qt[1]*d.Y+qt[2]*d.Z) +
		d.Y*(qt[3]*d.X+qt[4]*d.Y+qt[5]*d.Z) +
		d.Z*(qt[6]*d.X+qt[7]*d.Y+qt[8]*d.Z)
	quad := trace/r3 - 3.0*dqd/r5

	return (dipole + quad) * (1.0 / (4.0 * math.Pi))
}

func (b *WindingBVH) FastWindingNumber(q Vec3, beta float64) float64 {
	if b.NumN == 0 {
		return 0.0
	}
	sp := 0
	b.Stack[sp] = 0
	sp++

	beta2 := beta * beta
	var total float64

	for sp > 0 {
		sp--
		nid := b.Stack[sp]
		node := &b.Nodes[nid]

		if node.Left < 0 {
			end := node.TriStart + node.TriCount
			for k := node.TriStart; k < end; k++ {
				total += triangleWinding(&b.Soup.Tris[b.Indices[k]], q)
			}
			continue
		}

		dist2 := q.Sub(node.P).Len2()
		if dist2 > beta2*node.R*node.R {
			total += evalMultipole(node, q)
			continue
		}

		if sp+2 <= 128 {
			b.Stack[sp] = node.Right
			b.Stack[sp+1] = node.Left
			sp += 2
		}
	}
	return total
}

func (b *WindingBVH) ExactWindingNumber(q Vec3) float64 {
	var total float64
	for i := 0; i < b.Soup.NumT; i++ {
		total += triangleWinding(&b.Soup.Tris[i], q)
	}
	return total
}
