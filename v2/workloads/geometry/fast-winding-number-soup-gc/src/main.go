package main

import (
	"encoding/binary"
	"math"
)

var (
	gSoup SoupBuffer
	gBVH  WindingBVH
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func quantize(v float64) uint64 {
	return uint64(int64(math.Round(v * 10000.0)))
}

func runSceneQueries(bvh *WindingBVH, extent float64, gridN int, beta float64, h uint64) (uint64, bool) {
	var buf [8]byte
	insideCnt := uint64(0)
	sampleChecked := 0

	for ix := 0; ix < gridN; ix++ {
		x := -extent + 2.0*extent*float64(ix)/float64(gridN-1)
		for iy := 0; iy < gridN; iy++ {
			y := -extent + 2.0*extent*float64(iy)/float64(gridN-1)
			for iz := 0; iz < gridN; iz++ {
				z := -extent + 2.0*extent*float64(iz)/float64(gridN-1)
				q := Vec3{x, y, z}
				w := bvh.FastWindingNumber(q, beta)

				// Cross-check fast Barnes-Hut multipole against exact solid angle every 29th probe
				if (ix*gridN*gridN+iy*gridN+iz)%29 == 0 {
					wExact := bvh.ExactWindingNumber(q)
					if math.Abs(w-wExact) > 0.02 {
						return 0xDEAD0001, false
					}
					sampleChecked++
				}

				cls := uint64(0)
				if w >= 0.5 {
					cls = 1
					insideCnt++
				}
				binary.LittleEndian.PutUint64(buf[:], quantize(w))
				h = fnv1a64(h, binary.BigEndian.Uint64(buf[:])^cls)
			}
		}
	}
	h = fnv1a64(h, insideCnt)
	h = fnv1a64(h, uint64(sampleChecked))
	return h, true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)

	// Scene 1: Cracked non-watertight sphere (radius 8.0)
	gSoup.Reset()
	buildCrackedSphereSoup(&gSoup, 20, 32, 8.0, Vec3{0, 0, 0}, 101, 9)
	gBVH.Build(&gSoup)
	var ok bool
	h, ok = runSceneQueries(&gBVH, 11.0, 9, 2.1, h)
	if !ok {
		return 0xDEAD1000
	}
	h = fnv1a64(h, uint64(gSoup.NumT))
	h = fnv1a64(h, uint64(gBVH.NumN))

	// Scene 2: Nested double-walled torus + cracked cavity sphere
	buildNestedTorusSoup(&gSoup, 2026)
	gBVH.Build(&gSoup)
	h, ok = runSceneQueries(&gBVH, 14.0, 9, 2.1, h)
	if !ok {
		return 0xDEAD2000
	}
	h = fnv1a64(h, uint64(gSoup.NumT))
	h = fnv1a64(h, uint64(gBVH.NumN))

	// Scene 3: Open 5-sided box with missing top face + holes
	buildOpenBoxSoup(&gSoup, 6.0, 10, 777)
	gBVH.Build(&gSoup)
	h, ok = runSceneQueries(&gBVH, 9.0, 9, 2.0, h)
	if !ok {
		return 0xDEAD3000
	}
	h = fnv1a64(h, uint64(gSoup.NumT))
	h = fnv1a64(h, uint64(gBVH.NumN))

	return h
}

func main() {}
