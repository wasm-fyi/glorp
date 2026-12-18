package main

import "math"

type Matrix [6]float64

func identMatrix() Matrix {
	return Matrix{1, 0, 0, 1, 0, 0}
}

func mulMatrix(a, b Matrix) Matrix {
	// Transforms point p by a then b: p * a * b
	return Matrix{
		a[0]*b[0] + a[1]*b[2],
		a[0]*b[1] + a[1]*b[3],
		a[2]*b[0] + a[3]*b[2],
		a[2]*b[1] + a[3]*b[3],
		a[4]*b[0] + a[5]*b[2] + b[4],
		a[4]*b[1] + a[5]*b[3] + b[5],
	}
}

func transformPt(m Matrix, x, y float64) (float64, float64) {
	return m[0]*x + m[2]*y + m[4], m[1]*x + m[3]*y + m[5]
}

type GState struct {
	ctm       Matrix
	curX      float64
	curY      float64
	hasCur    bool
	subStartX float64
	subStartY float64
}

type SegKind uint8

const (
	SegMove SegKind = iota
	SegLine
	SegCurve
	SegClose
)

type PathSeg struct {
	kind   SegKind
	x1, y1 float64
	x2, y2 float64
	x3, y3 float64
}

type BBox struct {
	valid bool
	minX  float64
	minY  float64
	maxX  float64
	maxY  float64
}

func (b *BBox) addPt(x, y float64) {
	if !b.valid {
		b.valid = true
		b.minX, b.maxX = x, x
		b.minY, b.maxY = y, y
		return
	}
	if x < b.minX {
		b.minX = x
	}
	if x > b.maxX {
		b.maxX = x
	}
	if y < b.minY {
		b.minY = y
	}
	if y > b.maxY {
		b.maxY = y
	}
}

type PathStats struct {
	bbox      BBox
	segCount  int
	flatPts   int
	arcLen    float64
	signedA2  float64
}

func flattenCubic(
	x0, y0, x1, y1, x2, y2, x3, y3 float64,
	tol2 float64, depth int,
	stats *PathStats, lastX, lastY *float64,
) {
	// Distance of control points from chord (x0,y0)-(x3,y3)
	dx := x3 - x0
	dy := y3 - y0
	d2 := dx*dx + dy*dy
	flat := false
	if depth >= 10 {
		flat = true
	} else if d2 < 1e-12 {
		c1 := (x1-x0)*(x1-x0) + (y1-y0)*(y1-y0)
		c2 := (x2-x0)*(x2-x0) + (y2-y0)*(y2-y0)
		if c1 <= tol2 && c2 <= tol2 {
			flat = true
		}
	} else {
		cross1 := (x1-x0)*dy - (y1-y0)*dx
		cross2 := (x2-x0)*dy - (y2-y0)*dx
		if cross1*cross1 <= tol2*d2 && cross2*cross2 <= tol2*d2 {
			flat = true
		}
	}

	if flat {
		stats.bbox.addPt(x3, y3)
		stats.flatPts++
		sdx := x3 - *lastX
		sdy := y3 - *lastY
		stats.arcLen += math.Sqrt(sdx*sdx + sdy*sdy)
		stats.signedA2 += (*lastX)*y3 - x3*(*lastY)
		*lastX = x3
		*lastY = y3
		return
	}

	x01 := 0.5 * (x0 + x1)
	y01 := 0.5 * (y0 + y1)
	x12 := 0.5 * (x1 + x2)
	y12 := 0.5 * (y1 + y2)
	x23 := 0.5 * (x2 + x3)
	y23 := 0.5 * (y2 + y3)
	x012 := 0.5 * (x01 + x12)
	y012 := 0.5 * (y01 + y12)
	x123 := 0.5 * (x12 + x23)
	y123 := 0.5 * (y12 + y23)
	x0123 := 0.5 * (x012 + x123)
	y0123 := 0.5 * (y012 + y123)

	flattenCubic(x0, y0, x01, y01, x012, y012, x0123, y0123, tol2, depth+1, stats, lastX, lastY)
	flattenCubic(x0123, y0123, x123, y123, x23, y23, x3, y3, tol2, depth+1, stats, lastX, lastY)
}

func computePathStats(segs []PathSeg) PathStats {
	var stats PathStats
	stats.segCount = len(segs)
	tol := 0.05
	tol2 := tol * tol

	var curX, curY float64
	var subX, subY float64
	for _, s := range segs {
		switch s.kind {
		case SegMove:
			curX, curY = s.x1, s.y1
			subX, subY = s.x1, s.y1
			stats.bbox.addPt(curX, curY)
			stats.flatPts++
		case SegLine:
			stats.bbox.addPt(s.x1, s.y1)
			stats.flatPts++
			dx := s.x1 - curX
			dy := s.y1 - curY
			stats.arcLen += math.Sqrt(dx*dx + dy*dy)
			stats.signedA2 += curX*s.y1 - s.x1*curY
			curX, curY = s.x1, s.y1
		case SegCurve:
			lx, ly := curX, curY
			flattenCubic(curX, curY, s.x1, s.y1, s.x2, s.y2, s.x3, s.y3, tol2, 0, &stats, &lx, &ly)
			curX, curY = lx, ly
		case SegClose:
			if curX != subX || curY != subY {
				dx := subX - curX
				dy := subY - curY
				stats.arcLen += math.Sqrt(dx*dx + dy*dy)
				stats.signedA2 += curX*subY - subX*curY
				curX, curY = subX, subY
			}
		}
	}
	return stats
}
