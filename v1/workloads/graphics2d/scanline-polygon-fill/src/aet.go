package main

import (
	"math"
	"sort"
)

type FillRule uint8

const (
	RuleEvenOdd FillRule = 0
	RuleNonZero FillRule = 1
)

const (
	CanvasW  = 256
	CanvasH  = 256
	MaxEdges = 2048
)

type Point struct {
	X float64
	Y float64
}

type Edge struct {
	yMax int
	x    float64
	dx   float64
	dir  int
	next int
}

type AETSort struct {
	edges  *[MaxEdges]Edge
	active []int
}

func (s AETSort) Len() int { return len(s.active) }
func (s AETSort) Less(i, j int) bool {
	ei := &s.edges[s.active[i]]
	ej := &s.edges[s.active[j]]
	if ei.x != ej.x {
		return ei.x < ej.x
	}
	return ei.dx < ej.dx
}
func (s AETSort) Swap(i, j int) {
	s.active[i], s.active[j] = s.active[j], s.active[i]
}

type ScanlineFiller struct {
	width    int
	height   int
	buckets  [CanvasH]int
	edges    [MaxEdges]Edge
	edgeCnt  int
	active   [MaxEdges]int
	activeN  int
}

func (f *ScanlineFiller) Reset(w, h int) {
	f.width = w
	f.height = h
	f.edgeCnt = 0
	f.activeN = 0
	for y := 0; y < h; y++ {
		f.buckets[y] = -1
	}
}

func (f *ScanlineFiller) AddContour(pts []Point, closed bool) {
	n := len(pts)
	if n < 2 {
		return
	}
	limit := n
	if !closed {
		limit = n - 1
	}
	for i := 0; i < limit; i++ {
		p0 := pts[i]
		p1 := pts[(i+1)%n]
		if p0.Y == p1.Y {
			continue
		}

		var x0, y0, x1, y1 float64
		var dir int
		if p0.Y < p1.Y {
			x0, y0 = p0.X, p0.Y
			x1, y1 = p1.X, p1.Y
			dir = 1
		} else {
			x0, y0 = p1.X, p1.Y
			x1, y1 = p0.X, p0.Y
			dir = -1
		}

		yStart := int(math.Ceil(y0 - 0.5))
		yEnd := int(math.Ceil(y1 - 0.5))
		if yEnd <= 0 || yStart >= f.height || yStart >= yEnd {
			continue
		}
		if yStart < 0 {
			yStart = 0
		}
		if yEnd > f.height {
			yEnd = f.height
		}
		if f.edgeCnt >= MaxEdges {
			continue
		}

		dx := (x1 - x0) / (y1 - y0)
		xAtStart := x0 + ((float64(yStart) + 0.5) - y0)*dx

		idx := f.edgeCnt
		f.edgeCnt++
		f.edges[idx] = Edge{
			yMax: yEnd,
			x:    xAtStart,
			dx:   dx,
			dir:  dir,
			next: f.buckets[yStart],
		}
		f.buckets[yStart] = idx
	}
}

func (f *ScanlineFiller) Rasterize(canvas []byte, rule FillRule, color byte) int {
	filledPixels := 0
	f.activeN = 0

	for y := 0; y < f.height; y++ {
		// 1. Insert edges starting on scanline y from Y-bucketed Edge Table
		for idx := f.buckets[y]; idx >= 0; idx = f.edges[idx].next {
			if f.activeN < MaxEdges {
				f.active[f.activeN] = idx
				f.activeN++
			}
		}

		// 2. Retire edges whose yMax <= y
		write := 0
		for i := 0; i < f.activeN; i++ {
			ei := f.active[i]
			if f.edges[ei].yMax > y {
				f.active[write] = ei
				write++
			}
		}
		f.activeN = write

		if f.activeN == 0 {
			continue
		}

		// 3. Sort active edge table by current X intersection
		sort.Sort(AETSort{edges: &f.edges, active: f.active[:f.activeN]})

		// 4. Emit spans according to Even-Odd or Non-Zero winding rule
		rowBase := y * f.width
		if rule == RuleEvenOdd {
			for i := 0; i+1 < f.activeN; i += 2 {
				xL := int(math.Ceil(f.edges[f.active[i]].x - 0.5))
				xR := int(math.Ceil(f.edges[f.active[i+1]].x - 0.5))
				if xL < 0 {
					xL = 0
				}
				if xR > f.width {
					xR = f.width
				}
				for x := xL; x < xR; x++ {
					canvas[rowBase+x] = color
					filledPixels++
				}
			}
		} else {
			winding := 0
			spanStart := 0
			for i := 0; i < f.activeN; i++ {
				e := &f.edges[f.active[i]]
				xPos := int(math.Ceil(e.x - 0.5))
				prevW := winding
				winding += e.dir
				if prevW == 0 && winding != 0 {
					spanStart = xPos
				} else if prevW != 0 && winding == 0 {
					xL := spanStart
					xR := xPos
					if xL < 0 {
						xL = 0
					}
					if xR > f.width {
						xR = f.width
					}
					for x := xL; x < xR; x++ {
						canvas[rowBase+x] = color
						filledPixels++
					}
				}
			}
		}

		// 5. Step active edges to next scanline
		for i := 0; i < f.activeN; i++ {
			f.edges[f.active[i]].x += f.edges[f.active[i]].dx
		}
	}

	return filledPixels
}
