package main

const MaxPoints = 512

type kdNode struct {
	pointIdx int32
	axis     uint8
	left     int32
	right    int32
	splitVal float64
}

// KDTree stores a flat balanced 3D KD-tree over SoA point arrays.
type KDTree struct {
	nodes    [MaxPoints]kdNode
	perm     [MaxPoints]int32
	numNodes int32
	root     int32
	px       []float64
	py       []float64
	pz       []float64
}

func (t *KDTree) Build(x, y, z []float64, n int) {
	t.px = x
	t.py = y
	t.pz = z
	t.numNodes = 0
	for i := 0; i < n; i++ {
		t.perm[i] = int32(i)
	}
	t.root = t.buildRange(0, n)
}

func (t *KDTree) coord(ptIdx int32, axis uint8) float64 {
	switch axis {
	case 0:
		return t.px[ptIdx]
	case 1:
		return t.py[ptIdx]
	default:
		return t.pz[ptIdx]
	}
}

func (t *KDTree) buildRange(lo, hi int) int32 {
	if lo >= hi {
		return -1
	}
	if hi-lo == 1 {
		id := t.numNodes
		t.numNodes++
		pt := t.perm[lo]
		t.nodes[id] = kdNode{
			pointIdx: pt,
			axis:     0,
			left:     -1,
			right:    -1,
			splitVal: t.px[pt],
		}
		return id
	}

	// Compute bounding box span across x, y, z to pick widest split axis
	minX, maxX := 1e30, -1e30
	minY, maxY := 1e30, -1e30
	minZ, maxZ := 1e30, -1e30
	for i := lo; i < hi; i++ {
		p := t.perm[i]
		x, y, z := t.px[p], t.py[p], t.pz[p]
		if x < minX {
			minX = x
		}
		if x > maxX {
			maxX = x
		}
		if y < minY {
			minY = y
		}
		if y > maxY {
			maxY = y
		}
		if z < minZ {
			minZ = z
		}
		if z > maxZ {
			maxZ = z
		}
	}

	axis := uint8(0)
	span := maxX - minX
	if sy := maxY - minY; sy > span {
		span = sy
		axis = 1
	}
	if sz := maxZ - minZ; sz > span {
		axis = 2
	}

	mid := (lo + hi) >> 1
	t.nthElement(lo, mid, hi, axis)

	id := t.numNodes
	t.numNodes++
	pt := t.perm[mid]
	t.nodes[id] = kdNode{
		pointIdx: pt,
		axis:     axis,
		splitVal: t.coord(pt, axis),
		left:     t.buildRange(lo, mid),
		right:    t.buildRange(mid+1, hi),
	}
	return id
}

func (t *KDTree) nthElement(lo, nth, hi int, axis uint8) {
	l, r := lo, hi-1
	for l < r {
		piv := t.coord(t.perm[(l+r)>>1], axis)
		i, j := l, r
		for i <= j {
			for t.coord(t.perm[i], axis) < piv {
				i++
			}
			for t.coord(t.perm[j], axis) > piv {
				j--
			}
			if i <= j {
				t.perm[i], t.perm[j] = t.perm[j], t.perm[i]
				i++
				j--
			}
		}
		if j < nth {
			l = i
		}
		if nth < i {
			r = j
		}
	}
}

// Nearest finds the closest point index and squared Euclidean distance to (qx, qy, qz).
func (t *KDTree) Nearest(qx, qy, qz float64) (bestIdx int32, bestDist2 float64) {
	bestIdx = -1
	bestDist2 = 1e30
	if t.root < 0 {
		return
	}

	var stack [64]int32
	sp := 0
	stack[sp] = t.root
	sp++

	for sp > 0 {
		sp--
		nodeIdx := stack[sp]
		nd := &t.nodes[nodeIdx]
		p := nd.pointIdx

		dx := qx - t.px[p]
		dy := qy - t.py[p]
		dz := qz - t.pz[p]
		d2 := dx*dx + dy*dy + dz*dz
		if d2 < bestDist2 {
			bestDist2 = d2
			bestIdx = p
		}

		var diff float64
		switch nd.axis {
		case 0:
			diff = qx - nd.splitVal
		case 1:
			diff = qy - nd.splitVal
		default:
			diff = qz - nd.splitVal
		}

		nearChild, farChild := nd.left, nd.right
		if diff >= 0 {
			nearChild, farChild = nd.right, nd.left
		}
		// Push far first so near is popped first
		if farChild >= 0 && diff*diff < bestDist2 {
			stack[sp] = farChild
			sp++
		}
		if nearChild >= 0 {
			stack[sp] = nearChild
			sp++
		}
	}
	return bestIdx, bestDist2
}
