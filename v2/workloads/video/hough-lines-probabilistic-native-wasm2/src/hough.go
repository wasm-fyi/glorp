package main

import (
	"math"
	"sort"
)

const (
	ImgW        = 160
	ImgH        = 120
	ImgPixels   = ImgW * ImgH
	MaxRho      = 200 // >= ceil(sqrt(160^2 + 120^2)) = 200
	NumRhos     = MaxRho*2 + 1
	NumAngles   = 180
	AccumSize   = NumAngles * NumRhos
	MaxEdges    = 8192
	MaxSegments = 256
)

type Point struct {
	x int32
	y int32
}

type LineSegment struct {
	x1       int32
	y1       int32
	x2       int32
	y2       int32
	votes    int32
	thetaDeg int32
}

type HoughEngine struct {
	cosQ16   [NumAngles]int32
	sinQ16   [NumAngles]int32
	accum    [AccumSize]int32
	edgeMap  [ImgPixels]uint8 // 0=none, 1=unvoted active edge, 2=voted active edge
	edgePts  [MaxEdges]Point
	numEdges int
	segments [MaxSegments]LineSegment
	numSegs  int
	lutReady bool
}

func (h *HoughEngine) ensureLUT() {
	if h.lutReady {
		return
	}
	for a := 0; a < NumAngles; a++ {
		rad := float64(a) * math.Pi / 180.0
		h.cosQ16[a] = int32(math.Round(math.Cos(rad) * 65536.0))
		h.sinQ16[a] = int32(math.Round(math.Sin(rad) * 65536.0))
	}
	h.lutReady = true
}

func (h *HoughEngine) Reset() {
	h.ensureLUT()
	for i := range h.accum {
		h.accum[i] = 0
	}
	for i := range h.edgeMap {
		h.edgeMap[i] = 0
	}
	h.numEdges = 0
	h.numSegs = 0
}

func (h *HoughEngine) SetEdgePixel(x, y int32) {
	if x < 0 || x >= ImgW || y < 0 || y >= ImgH {
		return
	}
	idx := int(y)*ImgW + int(x)
	if h.edgeMap[idx] == 0 && h.numEdges < MaxEdges {
		h.edgeMap[idx] = 1
		h.edgePts[h.numEdges] = Point{x: x, y: y}
		h.numEdges++
	}
}

func (h *HoughEngine) ExtractSobelEdges(gray []uint8, w, hh int, gradThresh int32) {
	for y := 1; y < hh-1; y++ {
		for x := 1; x < w-1; x++ {
			p00 := int32(gray[(y-1)*w+(x-1)])
			p01 := int32(gray[(y-1)*w+x])
			p02 := int32(gray[(y-1)*w+(x+1)])
			p10 := int32(gray[y*w+(x-1)])
			p12 := int32(gray[y*w+(x+1)])
			p20 := int32(gray[(y+1)*w+(x-1)])
			p21 := int32(gray[(y+1)*w+x])
			p22 := int32(gray[(y+1)*w+(x+1)])

			gx := -p00 + p02 - 2*p10 + 2*p12 - p20 + p22
			gy := -p00 - 2*p01 - p02 + p20 + 2*p21 + p22
			if gx < 0 {
				gx = -gx
			}
			if gy < 0 {
				gy = -gy
			}
			if gx+gy >= gradThresh {
				h.SetEdgePixel(int32(x), int32(y))
			}
		}
	}
}

func (h *HoughEngine) votePoint(x, y int32, delta int32) (bestTheta int32, bestVotes int32) {
	bestVotes = 0
	bestTheta = 0
	for t := 0; t < NumAngles; t++ {
		rho := ((x*h.cosQ16[t] + y*h.sinQ16[t] + 32768) >> 16) + MaxRho
		if rho >= 0 && rho < NumRhos {
			bin := t*NumRhos + int(rho)
			v := h.accum[bin] + delta
			if v < 0 {
				v = 0
			}
			h.accum[bin] = v
			if delta > 0 && v > bestVotes {
				bestVotes = v
				bestTheta = int32(t)
			}
		}
	}
	return bestTheta, bestVotes
}

func (h *HoughEngine) DetectLinesPPHT(w, hh int32, voteThresh int32, minLineLen int32, maxLineGap int32) int {
	if h.numEdges == 0 {
		return 0
	}

	// Deterministic Fisher-Yates shuffle of active edge pixel list
	rng := uint64(0x9E3779B97F4A7C15)
	for i := h.numEdges - 1; i > 0; i-- {
		rng ^= rng >> 12
		rng ^= rng << 25
		rng ^= rng >> 27
		j := int((rng * 2685821657736338717) % uint64(i+1))
		h.edgePts[i], h.edgePts[j] = h.edgePts[j], h.edgePts[i]
	}

	minLenSq := minLineLen * minLineLen

	for i := 0; i < h.numEdges; i++ {
		pt := h.edgePts[i]
		pidx := int(pt.y)*int(w) + int(pt.x)
		if h.edgeMap[pidx] != 1 {
			continue
		}

		// Vote into accumulator and mark pixel as voted (2)
		h.edgeMap[pidx] = 2
		bestTheta, maxVotes := h.votePoint(pt.x, pt.y, 1)
		if maxVotes < voteThresh {
			continue
		}

		// Walk along the line direction (-sin(theta), cos(theta)) in both directions
		// Line normal is (cos, sin), so tangent direction is (-sin, cos).
		a := -h.sinQ16[bestTheta]
		b := h.cosQ16[bestTheta]
		absA := a
		if absA < 0 {
			absA = -absA
		}
		absB := b
		if absB < 0 {
			absB = -absB
		}

		var dx0, dy0 int32
		xflag := absA >= absB
		if xflag {
			if a > 0 {
				dx0 = 1
			} else {
				dx0 = -1
			}
			dy0 = int32((int64(b) << 16) / int64(absA))
		} else {
			if b > 0 {
				dy0 = 1
			} else {
				dy0 = -1
			}
			dx0 = int32((int64(a) << 16) / int64(absB))
		}

		// Trace in +dir (k=0) and -dir (k=1) from (pt.x, pt.y)
		var endPts [2]Point
		for dir := 0; dir < 2; dir++ {
			stepX := dx0
			stepY := dy0
			if dir == 1 {
				stepX = -dx0
				stepY = -dy0
			}

			var fx, fy int32
			if xflag {
				fx = pt.x
				fy = (pt.y << 16) + 32768
			} else {
				fx = (pt.x << 16) + 32768
				fy = pt.y
			}

			gap := int32(0)
			lastGood := pt

			for {
				var cx, cy int32
				if xflag {
					cx = fx
					cy = fy >> 16
				} else {
					cx = fx >> 16
					cy = fy
				}
				if cx < 0 || cx >= w || cy < 0 || cy >= hh {
					break
				}

				hit := h.edgeMap[int(cy)*int(w)+int(cx)] != 0
				hitX, hitY := cx, cy
				if !hit {
					if xflag {
						if cy+1 < hh && h.edgeMap[int(cy+1)*int(w)+int(cx)] != 0 {
							hit = true
							hitY = cy + 1
						} else if cy-1 >= 0 && h.edgeMap[int(cy-1)*int(w)+int(cx)] != 0 {
							hit = true
							hitY = cy - 1
						}
					} else {
						if cx+1 < w && h.edgeMap[int(cy)*int(w)+int(cx+1)] != 0 {
							hit = true
							hitX = cx + 1
						} else if cx-1 >= 0 && h.edgeMap[int(cy)*int(w)+int(cx-1)] != 0 {
							hit = true
							hitX = cx - 1
						}
					}
				}

				if hit {
					gap = 0
					lastGood = Point{x: hitX, y: hitY}
				} else {
					gap++
					if gap > maxLineGap {
						break
					}
				}

				fx += stepX
				fy += stepY
			}
			endPts[dir] = lastGood
		}

		ldx := endPts[0].x - endPts[1].x
		ldy := endPts[0].y - endPts[1].y
		if ldx*ldx+ldy*ldy < minLenSq {
			continue
		}

		// Claim & unvote all active edge pixels along the confirmed segment [endPts[1] .. endPts[0]]
		var fx, fy int32
		if xflag {
			fx = endPts[1].x
			fy = (endPts[1].y << 16) + 32768
		} else {
			fx = (endPts[1].x << 16) + 32768
			fy = endPts[1].y
		}
		absLdx := ldx
		if absLdx < 0 {
			absLdx = -absLdx
		}
		absLdy := ldy
		if absLdy < 0 {
			absLdy = -absLdy
		}
		steps := absLdx
		if absLdy > steps {
			steps = absLdy
		}
		for s := int32(0); s <= steps; s++ {
			var cx, cy int32
			if xflag {
				cx = fx
				cy = fy >> 16
			} else {
				cx = fx >> 16
				cy = fy
			}
			if cx >= 0 && cx < w && cy >= 0 && cy < hh {
				// Clear center and 1-pixel perpendicular corridor
				for off := int32(-1); off <= 1; off++ {
					px, py := cx, cy
					if xflag {
						py += off
					} else {
						px += off
					}
					if px >= 0 && px < w && py >= 0 && py < hh {
						cidx := int(py)*int(w) + int(px)
						st := h.edgeMap[cidx]
						if st == 2 {
							h.votePoint(px, py, -1)
						}
						h.edgeMap[cidx] = 0
					}
				}
			}
			fx += dx0
			fy += dy0
		}

		// Canonicalize endpoint ordering
		p1, p2 := endPts[1], endPts[0]
		if p2.x < p1.x || (p2.x == p1.x && p2.y < p1.y) {
			p1, p2 = p2, p1
		}
		if h.numSegs < MaxSegments {
			h.segments[h.numSegs] = LineSegment{
				x1:       p1.x,
				y1:       p1.y,
				x2:       p2.x,
				y2:       p2.y,
				votes:    maxVotes,
				thetaDeg: bestTheta,
			}
			h.numSegs++
		}
	}

	// Deterministic sort using Go stdlib sort.Slice
	segs := h.segments[:h.numSegs]
	sort.Slice(segs, func(i, j int) bool {
		if segs[i].x1 != segs[j].x1 {
			return segs[i].x1 < segs[j].x1
		}
		if segs[i].y1 != segs[j].y1 {
			return segs[i].y1 < segs[j].y1
		}
		if segs[i].x2 != segs[j].x2 {
			return segs[i].x2 < segs[j].x2
		}
		return segs[i].y2 < segs[j].y2
	})

	return h.numSegs
}
