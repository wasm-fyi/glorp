package main

import (
	"encoding/binary"
	"hash/fnv"
)

var (
	gPts  [MaxVerts]Point2
	gTri  Triangulator
	gHM   HMWorkspace
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// Fixed-point integer sin/cos approximation via lookup-free Chebyshev/Taylor on radians?
// Even simpler & exact across engines: build deterministic CCW simple polygons using exact
// star-shaped polar angle tables + sawtooth/comb/staircase constructions in int64!
func genPolygon(kind int, n int, rng *uint64) {
	switch kind % 4 {
	case 0:
		// Star-shaped polygon with modulated radial spikes (strictly simple CCW)
		for i := 0; i < n; i++ {
			// Place vertex i on a diamond/octagonal unit frame scaled by modulated radius
			r := int64(2200 + int(splitmix64(rng)%2800))
			if (i & 1) == 0 {
				r += 1600
			}
			// Rational angle parametrization around unit square perimeter mapped to circle-ish octagon
			// Using exact integer quadrant interpolation guarantees strictly monotonic polar angle!
			seg := (i * 4) / n
			frac := int64((i*4)%n)*1024 / int64(n)
			var dx, dy int64
			switch seg {
			case 0:
				dx = 1024 - frac
				dy = frac
			case 1:
				dx = -frac
				dy = 1024 - frac
			case 2:
				dx = -1024 + frac
				dy = -frac
			default:
				dx = frac
				dy = -1024 + frac
			}
			gPts[i] = Point2{
				X: (dx * r) / 1024,
				Y: (dy * r) / 1024,
			}
		}
	case 1:
		// Comb / canyon polygon: flat bottom baseline, serrated deep teeth along top (strictly simple CCW)
		teeth := (n - 2) / 2
		// Bottom edge left-to-right
		gPts[0] = Point2{X: 0, Y: 0}
		gPts[1] = Point2{X: int64(teeth) * 400, Y: 0}
		pos := 2
		for t := teeth - 1; t >= 0 && pos+1 < n; t-- {
			baseX := int64(t) * 400
			peakY := int64(1800 + int(splitmix64(rng)%2400))
			valleyY := int64(350 + int(splitmix64(rng)%500))
			gPts[pos] = Point2{X: baseX + 260, Y: peakY}
			pos++
			if pos < n {
				gPts[pos] = Point2{X: baseX + 80, Y: valleyY}
				pos++
			}
		}
		// Ensure exact n vertices with strictly non-degenerate last vertex
		for pos < n {
			gPts[pos] = Point2{X: 20, Y: int64(200 + (n-pos)*40)}
			pos++
		}
	case 2:
		// Monotone wave-corridor polygon: upper sawtooth left-bound, lower sawtooth right-bound
		half := n / 2
		for i := 0; i < half; i++ {
			y := int64(i) * 180
			jit := int64(splitmix64(rng)%600)
			if (i & 1) == 1 {
				jit += 700
			}
			gPts[i] = Point2{X: 2600 + jit, Y: y}
		}
		for i := 0; i < n-half; i++ {
			idx := n - half - 1 - i
			y := int64(idx) * 180 + 40
			jit := int64(splitmix64(rng)%600)
			if (idx & 1) == 0 {
				jit += 700
			}
			gPts[half+i] = Point2{X: 400 + jit, Y: y}
		}
	default:
		// Nested concave staircase-diamond (CCW, alternating convex/reflex steps)
		q := n / 4
		pos := 0
		for i := 0; i < q && pos < n; i++ {
			step := (int64(i) * 3200) / int64(q)
			inward := int64(0)
			if (i & 1) == 1 {
				inward = 240 + int64(splitmix64(rng)%200)
			}
			gPts[pos] = Point2{X: 4000 - step - inward, Y: step}
			pos++
		}
		for i := 0; i < q && pos < n; i++ {
			step := (int64(i) * 3200) / int64(q)
			inward := int64(0)
			if (i & 1) == 1 {
				inward = 240 + int64(splitmix64(rng)%200)
			}
			gPts[pos] = Point2{X: -step, Y: 4000 - step - inward}
			pos++
		}
		for i := 0; i < q && pos < n; i++ {
			step := (int64(i) * 3200) / int64(q)
			inward := int64(0)
			if (i & 1) == 1 {
				inward = 240 + int64(splitmix64(rng)%200)
			}
			gPts[pos] = Point2{X: -4000 + step + inward, Y: -step}
			pos++
		}
		for pos < n {
			i := pos - 3*q
			step := (int64(i) * 3200) / int64(q)
			inward := int64(0)
			if (i & 1) == 1 {
				inward = 240 + int64(splitmix64(rng)%200)
			}
			gPts[pos] = Point2{X: step, Y: -4000 + step + inward}
			pos++
		}
	}

	if SignedArea2(gPts[:n]) < 0 {
		for l, r := 0, n-1; l < r; l, r = l+1, r-1 {
			gPts[l], gPts[r] = gPts[r], gPts[l]
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := fnv.New64a()
	var buf [8]byte

	var rng uint64 = 0x48455254454C4D48
	sizes := [12]int{36, 48, 64, 72, 84, 96, 108, 120, 132, 144, 156, 168}

	for round := 0; round < len(sizes); round++ {
		n := sizes[round]
		genPolygon(round, n, &rng)

		if !gTri.Triangulate(gPts[:n]) {
			return uint64(0xDEAD1000) + uint64(round)
		}
		stats := gHM.Decompose(gPts[:n], &gTri)
		if stats.Violations != 0 {
			return uint64(0xDEAD2000) + uint64(round)
		}

		vals := [7]uint64{
			uint64(stats.InitialTris),
			uint64(stats.FinalPieces),
			uint64(stats.PrunedDiags),
			uint64(stats.KeptDiags),
			uint64(stats.ReflexCount),
			uint64(stats.OriginalArea2),
			uint64(stats.PiecesArea2),
		}
		for i := 0; i < len(vals); i++ {
			binary.LittleEndian.PutUint64(buf[:], vals[i])
			_, _ = h.Write(buf[:])
		}

		for pi := 0; pi < gHM.PolyCount; pi++ {
			p := &gHM.Polys[pi]
			if !p.Alive {
				continue
			}
			binary.LittleEndian.PutUint64(buf[:], uint64(p.Len))
			_, _ = h.Write(buf[:])
			for k := 0; k < int(p.Len); k++ {
				binary.LittleEndian.PutUint64(buf[:], uint64(p.Verts[k]))
				_, _ = h.Write(buf[:])
			}
		}
	}

	return h.Sum64()
}

func main() {}
