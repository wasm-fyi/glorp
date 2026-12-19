package main

import (
	"math"
)

const maxChildren = 12
const maxTreeNodes = 64

type TreeNode struct {
	ID         int
	TargetVal  float64
	ChildStart int
	ChildCount int
	Cell       Poly
	ActualArea float64
	Centroid   Pt
	Weight     float64
}

type TreemapWorkspace struct {
	Nodes     [maxTreeNodes]TreeNode
	NodeCount int
	SitesBuf  [maxChildren]Site
	CellsBuf  [maxChildren]Poly
	AreasBuf  [maxChildren]float64
	CentsBuf  [maxChildren]Pt
	TargetBuf [maxChildren]float64
	OrderBuf  [maxChildren]int
	Scratch   Poly
}

func (ws *TreemapWorkspace) reset() {
	ws.NodeCount = 0
	for i := 0; i < maxTreeNodes; i++ {
		ws.Nodes[i].ID = 0
		ws.Nodes[i].TargetVal = 0
		ws.Nodes[i].ChildStart = -1
		ws.Nodes[i].ChildCount = 0
		ws.Nodes[i].Cell.N = 0
		ws.Nodes[i].ActualArea = 0
		ws.Nodes[i].Centroid = Pt{}
		ws.Nodes[i].Weight = 0
	}
}

func (ws *TreemapWorkspace) addNode(id int, val float64) int {
	idx := ws.NodeCount
	ws.NodeCount++
	nd := &ws.Nodes[idx]
	nd.ID = id
	nd.TargetVal = val
	nd.ChildStart = -1
	nd.ChildCount = 0
	nd.Cell.N = 0
	nd.ActualArea = 0
	nd.Centroid = Pt{}
	nd.Weight = 0
	return idx
}
func (ws *TreemapWorkspace) buildHierarchy() {
	ws.reset()
	root := ws.addNode(0, 1000.0)
	ws.Nodes[root].ChildStart = 1
	ws.Nodes[root].ChildCount = 6

	groupVals := [6]float64{310.0, 225.0, 175.0, 130.0, 95.0, 65.0}
	groupStart := [6]int{0, 0, 0, 0, 0, 0}
	for g := 0; g < 6; g++ {
		groupStart[g] = ws.addNode(10+g, groupVals[g])
	}

	childCounts := [6]int{7, 6, 6, 5, 5, 4}
	seed := uint64(0x9E3779B97F4A7C15)
	for g := 0; g < 6; g++ {
		cnt := childCounts[g]
		ws.Nodes[groupStart[g]].ChildStart = ws.NodeCount
		ws.Nodes[groupStart[g]].ChildCount = cnt
		sum := 0.0
		var raw [8]float64
		for c := 0; c < cnt; c++ {
			seed ^= seed << 13
			seed ^= seed >> 7
			seed ^= seed << 17
			raw[c] = 10.0 + float64(seed%90)
			sum += raw[c]
		}
		for c := 0; c < cnt; c++ {
			val := groupVals[g] * (raw[c] / sum)
			ws.addNode(100+g*16+c, val)
		}
	}
}

// layoutChildren solves the weighted Voronoi treemap for a node's direct children
func (ws *TreemapWorkspace) layoutChildren(nodeIdx int, maxIter int) float64 {
	n := &ws.Nodes[nodeIdx]
	cnt := n.ChildCount
	if cnt <= 0 {
		return 0.0
	}
	if cnt == 1 {
		cIdx := n.ChildStart
		ws.Nodes[cIdx].Cell = n.Cell
		a, cent := polyAreaAndCentroid(&n.Cell)
		ws.Nodes[cIdx].ActualArea = a
		ws.Nodes[cIdx].Centroid = cent
		ws.Nodes[cIdx].Weight = 0.0
		return 0.0
	}

	parentArea, parentCent := polyAreaAndCentroid(&n.Cell)
	if parentArea < 1e-9 {
		return 1.0
	}

	// Sort child indices by descending target weight (canonical deterministic ordering)
	for i := 0; i < cnt; i++ {
		ws.OrderBuf[i] = i
	}
	for i := 1; i < cnt; i++ {
		key := ws.OrderBuf[i]
		kv := ws.Nodes[n.ChildStart+key].TargetVal
		j := i - 1
		for j >= 0 {
			jv := ws.Nodes[n.ChildStart+ws.OrderBuf[j]].TargetVal
			if jv > kv || (jv == kv && ws.OrderBuf[j] < key) {
				break
			}
			ws.OrderBuf[j+1] = ws.OrderBuf[j]
			j--
		}
		ws.OrderBuf[j+1] = key
	}

	totalVal := 0.0
	for i := 0; i < cnt; i++ {
		totalVal += ws.Nodes[n.ChildStart+ws.OrderBuf[i]].TargetVal
	}

	// Bounding radius estimate from parent polygon vertices
	maxR := 0.0
	for v := 0; v < n.Cell.N; v++ {
		dx := n.Cell.V[v].X - parentCent.X
		dy := n.Cell.V[v].Y - parentCent.Y
		d := math.Hypot(dx, dy)
		if d > maxR {
			maxR = d
		}
	}

	// Initialize sites along a golden-angle spiral strictly inside the convex parent polygon
	golden := math.Pi * (3.0 - math.Sqrt(5.0))
	for i := 0; i < cnt; i++ {
		origIdx := ws.OrderBuf[i]
		childVal := ws.Nodes[n.ChildStart+origIdx].TargetVal
		ws.TargetBuf[i] = parentArea * (childVal / totalVal)

		r := maxR * 0.42 * math.Sqrt(float64(i+1)/float64(cnt+1))
		ang := float64(i)*golden + float64(nodeIdx)*0.37
		ws.SitesBuf[i] = Site{
			Pos:    Pt{X: parentCent.X + r*math.Cos(ang), Y: parentCent.Y + r*math.Sin(ang)},
			Weight: math.Sqrt(ws.TargetBuf[i] / math.Pi) * 0.25,
		}
	}

	sites := ws.SitesBuf[:cnt]
	lastErr := 1.0

	for iter := 0; iter < maxIter; iter++ {
		// 1. Compute power cells & centroids
		totalErr := 0.0
		for i := 0; i < cnt; i++ {
			computePowerCell(&n.Cell, sites, i, &ws.Scratch, &ws.CellsBuf[i])
			area, cent := polyAreaAndCentroid(&ws.CellsBuf[i])
			ws.AreasBuf[i] = area
			ws.CentsBuf[i] = cent
			totalErr += math.Abs(area - ws.TargetBuf[i])
		}
		lastErr = totalErr / parentArea
		if lastErr < 0.008 && iter > 10 {
			break
		}

		// 2. Lloyd relaxation: move each site toward its cell centroid
		for i := 0; i < cnt; i++ {
			if ws.AreasBuf[i] > 1e-6 {
				sites[i].Pos.X += 0.65 * (ws.CentsBuf[i].X - sites[i].Pos.X)
				sites[i].Pos.Y += 0.65 * (ws.CentsBuf[i].Y - sites[i].Pos.Y)
			} else {
				// Rescue collapsed cell by pulling slightly toward parent centroid
				sites[i].Pos.X += 0.25 * (parentCent.X - sites[i].Pos.X)
				sites[i].Pos.Y += 0.25 * (parentCent.Y - sites[i].Pos.Y)
			}
		}

		// 3. Nocaj-Brandes multiplicative/additive weight update + neighbor distance cap
		stepScale := 0.45 * math.Pow(0.96, float64(iter))
		for i := 0; i < cnt; i++ {
			relErr := (ws.TargetBuf[i] - ws.AreasBuf[i]) / math.Max(ws.TargetBuf[i], 1e-6)
			if relErr > 1.5 {
				relErr = 1.5
			} else if relErr < -0.75 {
				relErr = -0.75
			}
			curRad := math.Sqrt(math.Max(ws.AreasBuf[i], ws.TargetBuf[i]*0.05) / math.Pi)
			sites[i].Weight += stepScale * relErr * curRad * curRad
		}

		// Normalize mean weight and cap against nearest neighbor squared distance
		meanW := 0.0
		for i := 0; i < cnt; i++ {
			meanW += sites[i].Weight
		}
		meanW /= float64(cnt)
		for i := 0; i < cnt; i++ {
			sites[i].Weight -= meanW
		}
		for i := 0; i < cnt; i++ {
			minD2 := 1e18
			for j := 0; j < cnt; j++ {
				if i == j {
					continue
				}
				dx := sites[i].Pos.X - sites[j].Pos.X
				dy := sites[i].Pos.Y - sites[j].Pos.Y
				d2 := dx*dx + dy*dy - sites[j].Weight
				if d2 < minD2 {
					minD2 = d2
				}
			}
			if sites[i].Weight > minD2*0.92 {
				sites[i].Weight = minD2 * 0.92
			}
		}
	}

	// Final cell evaluation & store onto child TreeNodes
	for i := 0; i < cnt; i++ {
		computePowerCell(&n.Cell, sites, i, &ws.Scratch, &ws.CellsBuf[i])
		area, cent := polyAreaAndCentroid(&ws.CellsBuf[i])
		origIdx := ws.OrderBuf[i]
		cNode := &ws.Nodes[n.ChildStart+origIdx]
		cNode.Cell = ws.CellsBuf[i]
		cNode.ActualArea = area
		cNode.Centroid = cent
		cNode.Weight = sites[i].Weight
	}

	// Recurse into children
	for i := 0; i < cnt; i++ {
		cIdx := n.ChildStart + i
		if ws.Nodes[cIdx].ChildCount > 0 {
			ws.layoutChildren(cIdx, maxIter)
		}
	}
	return lastErr
}
