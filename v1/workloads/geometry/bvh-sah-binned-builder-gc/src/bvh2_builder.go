package main

// Contiguous Structure-of-Arrays (SoA) binary BVH2 tree
type Bvh2Tree struct {
	NumNodes int32

	MinX [MaxBvh2Nodes]float32
	MinY [MaxBvh2Nodes]float32
	MinZ [MaxBvh2Nodes]float32
	MaxX [MaxBvh2Nodes]float32
	MaxY [MaxBvh2Nodes]float32
	MaxZ [MaxBvh2Nodes]float32

	// If PrimCount > 0: leaf node, LeftFirst = first primitive index in PrimIdx
	// If PrimCount == 0: internal node, LeftFirst = left child index (right child = LeftFirst + 1)
	LeftFirst [MaxBvh2Nodes]int32
	PrimCount [MaxBvh2Nodes]int32
	SplitAxis [MaxBvh2Nodes]int8

	// Primitive index indirection + scratch buffers for bulk-memory partitioning
	PrimIdx  [MaxPrims]int32
	ScratchL [MaxPrims]int32
	ScratchR [MaxPrims]int32

	// Diagnostics
	TotalLeafNodes int32
	MaxDepth       int32
	TotalSahSplits int32
	FallbackSplits int32
}

// Contiguous SoA 16-bin SAH sweep workspace (aligned for 4-wide SIMD sweeps)
type SahBinWorkspace struct {
	MinX  [NumBins]float32
	MinY  [NumBins]float32
	MinZ  [NumBins]float32
	MaxX  [NumBins]float32
	MaxY  [NumBins]float32
	MaxZ  [NumBins]float32
	Count [NumBins]int32

	// Prefix/suffix swept surface areas and counts for split planes 0..NumBins-1
	LeftArea   [NumBins]float32
	RightArea  [NumBins]float32
	LeftCount  [NumBins]float32
	RightCount [NumBins]float32
	SplitCost  [NumBins]float32
}

type buildTask struct {
	nodeIdx int32
	start   int32
	count   int32
	depth   int32
}

func aabbHalfArea(mnx, mny, mnz, mxx, mxy, mxz float32) float32 {
	dx := mxx - mnx
	dy := mxy - mny
	dz := mxz - mnz
	if dx < 0 {
		dx = 0
	}
	if dy < 0 {
		dy = 0
	}
	if dz < 0 {
		dz = 0
	}
	return dx*dy + dy*dz + dz*dx
}

// Compute tight geometry bounds & centroid bounds over primIdx[start : start+count]
func computeNodeBounds(
	s *TriangleScene,
	primIdx []int32,
	start, count int32,
) (mnx, mny, mnz, mxx, mxy, mxz, cmnx, cmny, cmnz, cmxx, cmxy, cmxz float32) {
	mnx, mny, mnz = InfPos, InfPos, InfPos
	mxx, mxy, mxz = InfNeg, InfNeg, InfNeg
	cmnx, cmny, cmnz = InfPos, InfPos, InfPos
	cmxx, cmxy, cmxz = InfNeg, InfNeg, InfNeg

	end := start + count
	for i := start; i < end; i++ {
		p := primIdx[i]
		if s.MinX[p] < mnx {
			mnx = s.MinX[p]
		}
		if s.MinY[p] < mny {
			mny = s.MinY[p]
		}
		if s.MinZ[p] < mnz {
			mnz = s.MinZ[p]
		}
		if s.MaxX[p] > mxx {
			mxx = s.MaxX[p]
		}
		if s.MaxY[p] > mxy {
			mxy = s.MaxY[p]
		}
		if s.MaxZ[p] > mxz {
			mxz = s.MaxZ[p]
		}
		cx := s.CenX[p]
		cy := s.CenY[p]
		cz := s.CenZ[p]
		if cx < cmnx {
			cmnx = cx
		}
		if cy < cmny {
			cmny = cy
		}
		if cz < cmnz {
			cmnz = cz
		}
		if cx > cmxx {
			cmxx = cx
		}
		if cy > cmxy {
			cmxy = cy
		}
		if cz > cmxz {
			cmxz = cz
		}
	}
	return
}

// Evaluate all 16 SAH bins along one axis using vectorizable SoA prefix/suffix sweeps
func evalAxisSahBins(
	s *TriangleScene,
	primIdx []int32,
	ws *SahBinWorkspace,
	start, count int32,
	axis int,
	cMin, cMax float32,
) (bestBin int32, bestCost float32) {
	extent := cMax - cMin
	if extent < 1e-6 {
		return -1, InfPos
	}

	// Reset 16 bins in contiguous 4-wide vectorizable sweeps
	for b := 0; b < NumBins; b++ {
		ws.MinX[b] = InfPos
		ws.MinY[b] = InfPos
		ws.MinZ[b] = InfPos
		ws.MaxX[b] = InfNeg
		ws.MaxY[b] = InfNeg
		ws.MaxZ[b] = InfNeg
		ws.Count[b] = 0
	}

	scale := float32(NumBins) / extent
	end := start + count
	for i := start; i < end; i++ {
		p := primIdx[i]
		var c float32
		if axis == 0 {
			c = s.CenX[p]
		} else if axis == 1 {
			c = s.CenY[p]
		} else {
			c = s.CenZ[p]
		}
		bin := int((c - cMin) * scale)
		if bin < 0 {
			bin = 0
		} else if bin >= NumBins {
			bin = NumBins - 1
		}
		ws.Count[bin]++
		if s.MinX[p] < ws.MinX[bin] {
			ws.MinX[bin] = s.MinX[p]
		}
		if s.MinY[p] < ws.MinY[bin] {
			ws.MinY[bin] = s.MinY[p]
		}
		if s.MinZ[p] < ws.MinZ[bin] {
			ws.MinZ[bin] = s.MinZ[p]
		}
		if s.MaxX[p] > ws.MaxX[bin] {
			ws.MaxX[bin] = s.MaxX[p]
		}
		if s.MaxY[p] > ws.MaxY[bin] {
			ws.MaxY[bin] = s.MaxY[p]
		}
		if s.MaxZ[p] > ws.MaxZ[bin] {
			ws.MaxZ[bin] = s.MaxZ[p]
		}
	}

	// Forward prefix sweep: accumulate left AABB and count for split planes 0..NumBins-2
	lmnx, lmny, lmnz := InfPos, InfPos, InfPos
	lmxx, lmxy, lmxz := InfNeg, InfNeg, InfNeg
	lCnt := int32(0)
	for b := 0; b < NumBins-1; b++ {
		if ws.Count[b] > 0 {
			if ws.MinX[b] < lmnx {
				lmnx = ws.MinX[b]
			}
			if ws.MinY[b] < lmny {
				lmny = ws.MinY[b]
			}
			if ws.MinZ[b] < lmnz {
				lmnz = ws.MinZ[b]
			}
			if ws.MaxX[b] > lmxx {
				lmxx = ws.MaxX[b]
			}
			if ws.MaxY[b] > lmxy {
				lmxy = ws.MaxY[b]
			}
			if ws.MaxZ[b] > lmxz {
				lmxz = ws.MaxZ[b]
			}
			lCnt += ws.Count[b]
		}
		if lCnt > 0 {
			ws.LeftArea[b] = aabbHalfArea(lmnx, lmny, lmnz, lmxx, lmxy, lmxz)
		} else {
			ws.LeftArea[b] = 0
		}
		ws.LeftCount[b] = float32(lCnt)
	}
	ws.LeftArea[NumBins-1] = 0
	ws.LeftCount[NumBins-1] = 0

	// Backward suffix sweep: accumulate right AABB and count
	rmnx, rmny, rmnz := InfPos, InfPos, InfPos
	rmxx, rmxy, rmxz := InfNeg, InfNeg, InfNeg
	rCnt := int32(0)
	for b := NumBins - 2; b >= 0; b-- {
		rb := b + 1
		if ws.Count[rb] > 0 {
			if ws.MinX[rb] < rmnx {
				rmnx = ws.MinX[rb]
			}
			if ws.MinY[rb] < rmny {
				rmny = ws.MinY[rb]
			}
			if ws.MinZ[rb] < rmnz {
				rmnz = ws.MinZ[rb]
			}
			if ws.MaxX[rb] > rmxx {
				rmxx = ws.MaxX[rb]
			}
			if ws.MaxY[rb] > rmxy {
				rmxy = ws.MaxY[rb]
			}
			if ws.MaxZ[rb] > rmxz {
				rmxz = ws.MaxZ[rb]
			}
			rCnt += ws.Count[rb]
		}
		if rCnt > 0 {
			ws.RightArea[b] = aabbHalfArea(rmnx, rmny, rmnz, rmxx, rmxy, rmxz)
		} else {
			ws.RightArea[b] = 0
		}
		ws.RightCount[b] = float32(rCnt)
	}
	ws.RightArea[NumBins-1] = 0
	ws.RightCount[NumBins-1] = 0

	// Vectorizable 16-wide SAH cost evaluation: SplitCost[b] = LeftArea[b]*LeftCount[b] + RightArea[b]*RightCount[b]
	for b := 0; b < NumBins; b++ {
		ws.SplitCost[b] = ws.LeftArea[b]*ws.LeftCount[b] + ws.RightArea[b]*ws.RightCount[b]
	}

	bestBin = -1
	bestCost = InfPos
	for b := 0; b < NumBins-1; b++ {
		if ws.LeftCount[b] > 0 && ws.RightCount[b] > 0 {
			c := ws.SplitCost[b]
			if c < bestCost {
				bestCost = c
				bestBin = int32(b)
			}
		}
	}
	return bestBin, bestCost
}

var gBuildStack [128]buildTask

// Build complete 16-bin SAH BVH2 with bulk-memory partitioning and leaf-contiguous primitive reordering
func buildBvh2Sah(s *TriangleScene, bvh *Bvh2Tree, ws *SahBinWorkspace) {
	bvh.NumNodes = 1
	bvh.TotalLeafNodes = 0
	bvh.MaxDepth = 0
	bvh.TotalSahSplits = 0
	bvh.FallbackSplits = 0

	n := s.NumPrims
	for i := int32(0); i < n; i++ {
		bvh.PrimIdx[i] = i
	}

	sp := 0
	gBuildStack[sp] = buildTask{nodeIdx: 0, start: 0, count: n, depth: 0}
	sp++

	for sp > 0 {
		sp--
		task := gBuildStack[sp]
		ni := task.nodeIdx
		if task.depth > bvh.MaxDepth {
			bvh.MaxDepth = task.depth
		}

		mnx, mny, mnz, mxx, mxy, mxz, cmnx, cmny, cmnz, cmxx, cmxy, cmxz :=
			computeNodeBounds(s, bvh.PrimIdx[:], task.start, task.count)

		bvh.MinX[ni] = mnx
		bvh.MinY[ni] = mny
		bvh.MinZ[ni] = mnz
		bvh.MaxX[ni] = mxx
		bvh.MaxY[ni] = mxy
		bvh.MaxZ[ni] = mxz

		if task.count <= MaxLeafPrims || task.depth >= 28 || bvh.NumNodes+2 > MaxBvh2Nodes {
			bvh.LeftFirst[ni] = task.start
			bvh.PrimCount[ni] = task.count
			bvh.SplitAxis[ni] = -1
			bvh.TotalLeafNodes++
			continue
		}

		// Sweep all 3 axes with 16 SAH bins and choose minimum surface-area-heuristic split
		bestAxis := -1
		bestBin := int32(-1)
		bestSah := InfPos

		cMins := [3]float32{cmnx, cmny, cmnz}
		cMaxs := [3]float32{cmxx, cmxy, cmxz}

		for axis := 0; axis < 3; axis++ {
			bin, cost := evalAxisSahBins(s, bvh.PrimIdx[:], ws, task.start, task.count, axis, cMins[axis], cMaxs[axis])
			if bin >= 0 && cost < bestSah {
				bestSah = cost
				bestAxis = axis
				bestBin = bin
			}
		}

		parentArea := aabbHalfArea(mnx, mny, mnz, mxx, mxy, mxz)
		leafCost := parentArea * float32(task.count)
		// Traversal overhead factor: C_trav = 0.25 * C_isect
		splitTotalCost := 0.25*parentArea + bestSah

		// Terminate into a leaf if SAH says splitting doesn't beat intersecting leaf directly (for small counts)
		if bestAxis >= 0 && task.count <= 8 && splitTotalCost >= leafCost {
			bvh.LeftFirst[ni] = task.start
			bvh.PrimCount[ni] = task.count
			bvh.SplitAxis[ni] = -1
			bvh.TotalLeafNodes++
			continue
		}

		var leftCount int32
		if bestAxis >= 0 {
			// Stable bulk-memory partition into ScratchL / ScratchR based on chosen SAH bin
			cMin := cMins[bestAxis]
			scale := float32(NumBins) / (cMaxs[bestAxis] - cMin)
			lLen := int32(0)
			rLen := int32(0)
			end := task.start + task.count
			for i := task.start; i < end; i++ {
				p := bvh.PrimIdx[i]
				var c float32
				if bestAxis == 0 {
					c = s.CenX[p]
				} else if bestAxis == 1 {
					c = s.CenY[p]
				} else {
					c = s.CenZ[p]
				}
				bin := int32((c - cMin) * scale)
				if bin < 0 {
					bin = 0
				} else if bin >= NumBins {
					bin = NumBins - 1
				}
				if bin <= bestBin {
					bvh.ScratchL[lLen] = p
					lLen++
				} else {
					bvh.ScratchR[rLen] = p
					rLen++
				}
			}

			if lLen > 0 && rLen > 0 {
				// Bulk-memory copy (emits Wasm 2.0 memory.copy!)
				copy(bvh.PrimIdx[task.start:task.start+lLen], bvh.ScratchL[:lLen])
				copy(bvh.PrimIdx[task.start+lLen:task.start+task.count], bvh.ScratchR[:rLen])
				leftCount = lLen
				bvh.TotalSahSplits++
			} else {
				leftCount = task.count / 2
				bvh.FallbackSplits++
			}
		} else {
			// All centroids coincident: equal split fallback
			leftCount = task.count / 2
			bestAxis = 0
			bvh.FallbackSplits++
		}

		leftNode := bvh.NumNodes
		rightNode := leftNode + 1
		bvh.NumNodes += 2

		bvh.LeftFirst[ni] = leftNode
		bvh.PrimCount[ni] = 0
		bvh.SplitAxis[ni] = int8(bestAxis)

		// Push right then left so left subtree is built depth-first
		gBuildStack[sp] = buildTask{nodeIdx: rightNode, start: task.start + leftCount, count: task.count - leftCount, depth: task.depth + 1}
		sp++
		gBuildStack[sp] = buildTask{nodeIdx: leftNode, start: task.start, count: leftCount, depth: task.depth + 1}
		sp++
	}

	// Reorder triangle SoA geometry into leaf-contiguous traversal order
	for i := int32(0); i < n; i++ {
		p := bvh.PrimIdx[i]
		s.OrigID[i] = p
		s.OrdV0X[i] = s.V0X[p]
		s.OrdV0Y[i] = s.V0Y[p]
		s.OrdV0Z[i] = s.V0Z[p]
		s.OrdE1X[i] = s.E1X[p]
		s.OrdE1Y[i] = s.E1Y[p]
		s.OrdE1Z[i] = s.E1Z[p]
		s.OrdE2X[i] = s.E2X[p]
		s.OrdE2Y[i] = s.E2Y[p]
		s.OrdE2Z[i] = s.E2Z[p]
	}
}

// Compute analytical SAH tree cost (Expected Ray Traversal Cost) of the constructed BVH2
func computeBvh2SahCost(bvh *Bvh2Tree) float32 {
	if bvh.NumNodes == 0 {
		return 0
	}
	rootArea := aabbHalfArea(
		bvh.MinX[0], bvh.MinY[0], bvh.MinZ[0],
		bvh.MaxX[0], bvh.MaxY[0], bvh.MaxZ[0],
	)
	if rootArea < 1e-8 {
		return 0
	}
	invRoot := 1.0 / rootArea
	total := float32(0)
	for i := int32(0); i < bvh.NumNodes; i++ {
		sa := aabbHalfArea(
			bvh.MinX[i], bvh.MinY[i], bvh.MinZ[i],
			bvh.MaxX[i], bvh.MaxY[i], bvh.MaxZ[i],
		)
		prob := sa * invRoot
		if bvh.PrimCount[i] > 0 {
			total += prob * float32(bvh.PrimCount[i])
		} else {
			total += prob * 1.2
		}
	}
	return total
}
