package main

import "math"

func buildStarPolygon(dst []Point, cx, cy, rOuter float64, points int, step int) int {
	n := points
	if n > len(dst) {
		n = len(dst)
	}
	for i := 0; i < n; i++ {
		idx := (i * step) % n
		ang := -math.Pi*0.5 + (2.0*math.Pi*float64(idx))/float64(n)
		dst[i] = Point{
			X: cx + rOuter*math.Cos(ang),
			Y: cy + rOuter*math.Sin(ang),
		}
	}
	return n
}

func buildGearContours(outer []Point, hole []Point, cx, cy, rOuter, rInner, rHole float64, teeth int) (int, int) {
	steps := teeth * 4
	if steps > len(outer) {
		steps = len(outer)
	}
	for i := 0; i < steps; i++ {
		ang := (2.0 * math.Pi * float64(i)) / float64(steps)
		phase := i & 3
		r := rInner
		if phase == 1 || phase == 2 {
			r = rOuter
		}
		outer[i] = Point{
			X: cx + r*math.Cos(ang),
			Y: cy + r*math.Sin(ang),
		}
	}

	holeN := 24
	if holeN > len(hole) {
		holeN = len(hole)
	}
	// Opposite winding (clockwise vs outer CCW) for non-zero hole subtraction
	for i := 0; i < holeN; i++ {
		ang := -(2.0 * math.Pi * float64(i)) / float64(holeN)
		hole[i] = Point{
			X: cx + rHole*math.Cos(ang),
			Y: cy + rHole*math.Sin(ang),
		}
	}
	return steps, holeN
}

func buildSpiralRibbon(dst []Point, cx, cy, rMin, rMax float64, segs int) int {
	half := segs
	total := half * 2
	if total > len(dst) {
		return 0
	}
	for i := 0; i < half; i++ {
		t := float64(i) / float64(half-1)
		ang := t * 4.0 * math.Pi
		r := rMin + (rMax-rMin)*t
		dst[i] = Point{
			X: cx + r*math.Cos(ang),
			Y: cy + r*math.Sin(ang),
		}
		rBack := r - 9.0
		if rBack < 4.0 {
			rBack = 4.0
		}
		dst[total-1-i] = Point{
			X: cx + rBack*math.Cos(ang),
			Y: cy + rBack*math.Sin(ang),
		}
	}
	return total
}

func buildConcaveSawtooth(dst []Point, x0, y0, w, h float64, spikes int) int {
	idx := 0
	dst[idx] = Point{X: x0, Y: y0 + h}
	idx++
	for i := 0; i <= spikes; i++ {
		t := float64(i) / float64(spikes)
		px := x0 + w*t
		py := y0
		if (i & 1) == 1 {
			py = y0 + h*0.62
		}
		dst[idx] = Point{X: px, Y: py}
		idx++
	}
	dst[idx] = Point{X: x0 + w, Y: y0 + h}
	idx++
	return idx
}
