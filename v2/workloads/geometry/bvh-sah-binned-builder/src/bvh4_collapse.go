package main

// Contiguous 4-wide SoA BVH4 node: stores 4 child AABBs in lane-contiguous [4]float32 vectors
// so 4-wide SIMD ray-box slab clipping tests all 4 children simultaneously!
type Bvh4Node struct {
	MinX [4]float32
	MinY [4]float32
	MinZ [4]float32
	MaxX [4]float32
	MaxY [4]float32
	MaxZ [4]float32

	// ChildRef[k]:
	//   if ChildCount[k] == 0: internal BVH4 child node index (>= 0) or empty (-1)
	//   if ChildCount[k] > 0:  leaf first primitive index in reordered scene arrays
	ChildRef   [4]int32
	ChildCount [4]int32
	NumValid   int32
}

type Bvh4Tree struct {
	NumNodes   int32
	Nodes      [MaxBvh4Nodes]Bvh4Node
	TotalSlots int32
	FilledSlots int32
}

type collapseTask struct {
	bvh4Idx int32
	bvh2Idx int32
}

var gCollapseStack [128]collapseTask

// Collapse binary BVH2 into wide 4-ary SoA BVH4 by greedily expanding the largest-surface-area
// internal child until up to 4 children occupy the BVH4 node (Embree/QBVH construction strategy).
func collapseBvh2ToBvh4(bvh2 *Bvh2Tree, bvh4 *Bvh4Tree) {
	bvh4.NumNodes = 1
	bvh4.TotalSlots = 0
	bvh4.FilledSlots = 0

	if bvh2.NumNodes == 0 {
		return
	}

	sp := 0
	gCollapseStack[sp] = collapseTask{bvh4Idx: 0, bvh2Idx: 0}
	sp++

	for sp > 0 {
		sp--
		task := gCollapseStack[sp]
		b4Idx := task.bvh4Idx
		root2 := task.bvh2Idx

		var children [4]int32
		nCh := int32(0)

		if bvh2.PrimCount[root2] > 0 {
			// Degenerate single-leaf root
			children[0] = root2
			nCh = 1
		} else {
			// Start with left and right children of root2
			lf := bvh2.LeftFirst[root2]
			children[0] = lf
			children[1] = lf + 1
			nCh = 2

			// Greedily expand largest surface-area internal child up to 4 children
			for nCh < 4 {
				bestSlot := int32(-1)
				bestArea := float32(-1.0)
				for k := int32(0); k < nCh; k++ {
					c2 := children[k]
					if bvh2.PrimCount[c2] == 0 {
						sa := aabbHalfArea(
							bvh2.MinX[c2], bvh2.MinY[c2], bvh2.MinZ[c2],
							bvh2.MaxX[c2], bvh2.MaxY[c2], bvh2.MaxZ[c2],
						)
						if sa > bestArea {
							bestArea = sa
							bestSlot = k
						}
					}
				}
				if bestSlot < 0 {
					break
				}
				expandNode := children[bestSlot]
				subL := bvh2.LeftFirst[expandNode]
				children[bestSlot] = subL
				children[nCh] = subL + 1
				nCh++
			}
		}

		// Populate 4-wide SoA BVH4 node (degenerate inverted bounds for unused lanes)
		node := &bvh4.Nodes[b4Idx]
		node.NumValid = nCh
		bvh4.TotalSlots += 4
		bvh4.FilledSlots += nCh

		for k := int32(0); k < 4; k++ {
			if k < nCh {
				c2 := children[k]
				node.MinX[k] = bvh2.MinX[c2]
				node.MinY[k] = bvh2.MinY[c2]
				node.MinZ[k] = bvh2.MinZ[c2]
				node.MaxX[k] = bvh2.MaxX[c2]
				node.MaxY[k] = bvh2.MaxY[c2]
				node.MaxZ[k] = bvh2.MaxZ[c2]

				if bvh2.PrimCount[c2] > 0 {
					// Leaf child
					node.ChildRef[k] = bvh2.LeftFirst[c2]
					node.ChildCount[k] = bvh2.PrimCount[c2]
				} else {
					// Allocate new BVH4 child node and enqueue collapse
					child4 := bvh4.NumNodes
					bvh4.NumNodes++
					node.ChildRef[k] = child4
					node.ChildCount[k] = 0
					gCollapseStack[sp] = collapseTask{bvh4Idx: child4, bvh2Idx: c2}
					sp++
				}
			} else {
				// Empty lane: impossible AABB so slab clip always rejects cleanly
				node.MinX[k] = InfPos
				node.MinY[k] = InfPos
				node.MinZ[k] = InfPos
				node.MaxX[k] = InfNeg
				node.MaxY[k] = InfNeg
				node.MaxZ[k] = InfNeg
				node.ChildRef[k] = -1
				node.ChildCount[k] = 0
			}
		}
	}
}

// Compute BVH4 SAH cost (wider fanout reduces internal traversal steps by ~2x)
func computeBvh4SahCost(bvh2 *Bvh2Tree, bvh4 *Bvh4Tree) float32 {
	if bvh2.NumNodes == 0 || bvh4.NumNodes == 0 {
		return 0
	}
	rootArea := aabbHalfArea(
		bvh2.MinX[0], bvh2.MinY[0], bvh2.MinZ[0],
		bvh2.MaxX[0], bvh2.MaxY[0], bvh2.MaxZ[0],
	)
	if rootArea < 1e-8 {
		return 0
	}
	invRoot := 1.0 / rootArea
	total := float32(1.0) // root node test

	for i := int32(0); i < bvh4.NumNodes; i++ {
		n := &bvh4.Nodes[i]
		for k := int32(0); k < n.NumValid; k++ {
			sa := aabbHalfArea(n.MinX[k], n.MinY[k], n.MinZ[k], n.MaxX[k], n.MaxY[k], n.MaxZ[k])
			prob := sa * invRoot
			if n.ChildCount[k] > 0 {
				total += prob * float32(n.ChildCount[k])
			} else {
				total += prob * 1.0
			}
		}
	}
	return total
}
