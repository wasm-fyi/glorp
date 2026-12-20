package main

import "math"

var (
	nbrDX = [8]int{1, 1, 0, -1, -1, -1, 0, 1}
	nbrDY = [8]int{0, 1, 1, 1, 0, -1, -1, -1}
)

type PathResult struct {
	Found       bool
	PathLen     float64
	Waypoints   int
	Expanded    int
	LosChecks   int
	Shortcuts   int
	LosVerified bool
}

type SearchWorkspace struct {
	Map     GridMap
	Heap    MinHeap
	GScore  [MaxNodes]float64
	Parent  [MaxNodes]int
	Closed  [MaxNodes]bool
	PathBuf [MaxNodes]int
}

var gTS SearchWorkspace

func euclid(a, b int) float64 {
	dx := float64(a%GridW - b%GridW)
	dy := float64(a/GridW - b/GridW)
	return math.Sqrt(dx*dx + dy*dy)
}

func runSearch(startIdx, goalIdx int, useTheta bool) PathResult {
	var res PathResult
	gTS.Heap.Reset()
	for i := 0; i < MaxNodes; i++ {
		gTS.GScore[i] = 1e30
		gTS.Parent[i] = -1
		gTS.Closed[i] = false
	}

	gTS.GScore[startIdx] = 0.0
	gTS.Parent[startIdx] = startIdx
	gTS.Heap.PushOrUpdate(startIdx, euclid(startIdx, goalIdx))

	for gTS.Heap.Size > 0 {
		s := gTS.Heap.Pop()
		if s == goalIdx {
			res.Found = true
			break
		}
		gTS.Closed[s] = true
		res.Expanded++

		sx, sy := s%GridW, s/GridW
		ps := gTS.Parent[s]

		for d := 0; d < 8; d++ {
			dx, dy := nbrDX[d], nbrDY[d]
			nx, ny := sx+dx, sy+dy
			if !isFree(&gTS.Map, nx, ny) {
				continue
			}
			// Prevent corner-cutting on diagonal steps
			if dx != 0 && dy != 0 {
				if !isFree(&gTS.Map, sx+dx, sy) || !isFree(&gTS.Map, sx, sy+dy) {
					continue
				}
			}

			sPrime := ny*GridW + nx
			if gTS.Closed[sPrime] {
				continue
			}

			if useTheta && ps >= 0 && ps != s {
				res.LosChecks++
				if LineOfSight(&gTS.Map, ps, sPrime) {
					// Path 2: shortcut directly from parent(s)
					candG := gTS.GScore[ps] + euclid(ps, sPrime)
					if candG < gTS.GScore[sPrime] {
						gTS.GScore[sPrime] = candG
						gTS.Parent[sPrime] = ps
						gTS.Heap.PushOrUpdate(sPrime, candG+euclid(sPrime, goalIdx))
						res.Shortcuts++
					}
					continue
				}
			}

			// Path 1: standard A* edge from s
			candG := gTS.GScore[s] + euclid(s, sPrime)
			if candG < gTS.GScore[sPrime] {
				gTS.GScore[sPrime] = candG
				gTS.Parent[sPrime] = s
				gTS.Heap.PushOrUpdate(sPrime, candG+euclid(sPrime, goalIdx))
			}
		}
	}

	if !res.Found {
		return res
	}

	// Reconstruct path in reverse into PathBuf
	cnt := 0
	cur := goalIdx
	for {
		gTS.PathBuf[cnt] = cur
		cnt++
		p := gTS.Parent[cur]
		if cur == startIdx || p < 0 || cnt >= MaxNodes {
			break
		}
		cur = p
	}
	for i := 0; i < cnt/2; i++ {
		gTS.PathBuf[i], gTS.PathBuf[cnt-1-i] = gTS.PathBuf[cnt-1-i], gTS.PathBuf[i]
	}

	res.Waypoints = cnt
	res.PathLen = 0.0
	res.LosVerified = true
	for i := 0; i+1 < cnt; i++ {
		a := gTS.PathBuf[i]
		b := gTS.PathBuf[i+1]
		res.PathLen += euclid(a, b)
		if !LineOfSight(&gTS.Map, a, b) {
			res.LosVerified = false
		}
	}
	return res
}
