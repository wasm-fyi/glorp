package main

import "math"

var (
	gScene TriangleScene
	gBvh2  Bvh2Tree
	gBvh4  Bvh4Tree
	gWs    SahBinWorkspace
	gNodeVisits [512]int
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func hashF32Quant(h uint64, x, scale float32) uint64 {
	q := int64(x * scale)
	return fnv1a64(h, uint64(q))
}

// Verify exact equivalence between brute-force, BVH2, and BVH4 ray intersection on test rays
func verifyRayEquivalence(s *TriangleScene, bvh2 *Bvh2Tree, bvh4 *Bvh4Tree) uint64 {
	rng := xorshift32{state: 0x13579BDF}
	for k := 0; k < 24; k++ {
		ox := rng.rangeF32(-8.0, 8.0)
		oy := rng.rangeF32(-2.0, 6.0)
		oz := float32(9.5)
		tx := rng.rangeF32(-4.5, 4.5)
		ty := rng.rangeF32(-3.0, 4.0)
		tz := rng.rangeF32(-4.5, 4.5)
		ray := makeRay(ox, oy, oz, tx-ox, ty-oy, tz-oz)

		hRef := traceBruteForce(s, &ray)
		h2 := traceBvh2(s, bvh2, &ray)
		h4 := traceBvh4(s, bvh4, &ray)

		if hRef.PrimID != h2.PrimID || hRef.PrimID != h4.PrimID {
			return 0xDEAD2001
		}
		if hRef.PrimID >= 0 {
			d2 := float32(math.Abs(float64(hRef.T - h2.T)))
			d4 := float32(math.Abs(float64(hRef.T - h4.T)))
			if d2 > 1e-4 || d4 > 1e-4 {
				return 0xDEAD2002
			}
		}
	}
	return 0
}

func runScenePipeline(sceneID int, h uint64) uint64 {
	buildScene(&gScene, sceneID)
	buildBvh2Sah(&gScene, &gBvh2, &gWs)
	collapseBvh2ToBvh4(&gBvh2, &gBvh4)

	if err := verifyRayEquivalence(&gScene, &gBvh2, &gBvh4); err != 0 {
		return err
	}

	sah2 := computeBvh2SahCost(&gBvh2)
	sah4 := computeBvh4SahCost(&gBvh2, &gBvh4)

	h = fnv1a64(h, uint64(gScene.NumPrims))
	h = fnv1a64(h, uint64(gBvh2.NumNodes))
	h = fnv1a64(h, uint64(gBvh2.TotalLeafNodes))
	h = fnv1a64(h, uint64(gBvh2.MaxDepth))
	h = fnv1a64(h, uint64(gBvh2.TotalSahSplits))
	h = fnv1a64(h, uint64(gBvh4.NumNodes))
	h = fnv1a64(h, uint64(gBvh4.FilledSlots))
	h = hashF32Quant(h, sah2, 10000.0)
	h = hashF32Quant(h, sah4, 10000.0)

	// Cast 256 primary camera rays + 256 secondary shadow/AO rays through BVH4
	const numPrimary = 256
	totalHits := int32(0)
	totalVisited := int32(0)
	totalTriTests := int32(0)
	depthSum := float32(0)

	for py := 0; py < 16; py++ {
		v := (float32(py)+0.5)/16.0*2.0 - 1.0
		for px := 0; px < 16; px++ {
			u := (float32(px)+0.5)/16.0*2.0 - 1.0
			rayIdx := py*16 + px

			// Primary camera ray from (0, 2.2, 10.5)
			r := makeRay(0.0, 2.2, 10.5, u*0.72, v*0.55-0.18, -1.0)
			hit := traceBvh4(&gScene, &gBvh4, &r)
			totalVisited += hit.NodesVisited
			totalTriTests += hit.TriTests
			gNodeVisits[rayIdx] = int(hit.NodesVisited)

			if hit.PrimID >= 0 {
				totalHits++
				depthSum += hit.T
				h = fnv1a64(h, uint64(hit.PrimID))

				// Secondary shadow ray toward overhead key light (4.5, 9.5, 3.5)
				hx := r.Ox + r.Dx*hit.T
				hy := r.Oy + r.Dy*hit.T
				hz := r.Oz + r.Dz*hit.T
				sr := makeRay(hx, hy+1e-3, hz, 4.5-hx, 9.5-hy, 3.5-hz)
				sHit := traceBvh4(&gScene, &gBvh4, &sr)
				totalVisited += sHit.NodesVisited
				totalTriTests += sHit.TriTests
				gNodeVisits[numPrimary+rayIdx] = int(sHit.NodesVisited)
				if sHit.PrimID >= 0 {
					h = fnv1a64(h, uint64(sHit.PrimID)^0x5A5A)
				}
			} else {
				gNodeVisits[numPrimary+rayIdx] = 0
			}
		}
	}

	p50, p95, maxV := summarizeDepths(gNodeVisits[:512])
	h = fnv1a64(h, uint64(totalHits))
	h = fnv1a64(h, uint64(totalVisited))
	h = fnv1a64(h, uint64(totalTriTests))
	h = fnv1a64(h, uint64(p50))
	h = fnv1a64(h, uint64(p95))
	h = fnv1a64(h, uint64(maxV))
	h = hashF32Quant(h, depthSum, 1000.0)
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)
	h = runScenePipeline(0, h)
	if (h >> 32) == 0xDEAD {
		return h
	}
	h = runScenePipeline(1, h)
	return h
}

func main() {}
