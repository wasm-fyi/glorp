package main

import "math"

var (
	gMesh Mesh
	gPack MeshletPack
)

func fnv1a64U64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func quantU64(x, scale float32) uint64 {
	v := x * scale
	if v > 1e8 {
		v = 1e8
	} else if v < -1e8 {
		v = -1e8
	}
	if v >= 0 {
		return uint64(int64(v + 0.5))
	}
	return uint64(int64(v - 0.5))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	buildProceduralTorusMesh(&gMesh)
	buildMeshlets(&gMesh, &gPack)

	if gPack.Count < 16 {
		return 0xDEAD0060
	}

	proj := mat4Perspective(1.04719755, 1.3333333, 0.5, 60.0)
	h := uint64(14695981039346656037)
	h = fnv1a64U64(h, uint64(gPack.Count))

	totalConeCulled := uint64(0)
	totalFrusCulled := uint64(0)
	totalVisible := uint64(0)

	for view := 0; view < 8; view++ {
		ang := float64(view) * (2.0 * math.Pi / 8.0)
		eye := Vec3{
			float32(11.5 * math.Cos(ang)),
			float32(3.5 + 2.5*math.Sin(ang*2.0)),
			float32(11.5 * math.Sin(ang)),
		}
		target := Vec3{
			float32(2.0 * math.Cos(ang+0.5)),
			0.0,
			float32(2.0 * math.Sin(ang+0.5)),
		}
		vm := mat4LookAt(eye, target, Vec3{0, 1, 0})
		vp := mat4Mul(proj, vm)
		planes := extractFrustumPlanes(vp)

		var visTris uint64
		for mi := int32(0); mi < gPack.Count; mi++ {
			ml := &gPack.Meshlets[mi]
			if isFrustumCulled(planes, ml.SphereCenter, ml.SphereRadius) {
				totalFrusCulled++
				h = fnv1a64U64(h, (uint64(view)<<16)|uint64(mi)<<2|1)
			} else if isConeBackfaceCulled(ml, eye) {
				if !verifyNoFalseConeCull(&gMesh, ml, eye) {
					return 0xDEAD0061
				}
				totalConeCulled++
				h = fnv1a64U64(h, (uint64(view)<<16)|uint64(mi)<<2|2)
			} else {
				totalVisible++
				visTris += uint64(ml.TriCount)
				h = fnv1a64U64(h, (uint64(view)<<16)|uint64(mi)<<2|3)
			}
		}
		h = fnv1a64U64(h, visTris)
	}

	if totalConeCulled == 0 || totalVisible == 0 {
		return 0xDEAD0062
	}

	for mi := int32(0); mi < gPack.Count; mi++ {
		ml := &gPack.Meshlets[mi]
		h = fnv1a64U64(h, uint64(ml.VertCount)|(uint64(ml.TriCount)<<8))
		h = fnv1a64U64(h, quantU64(ml.SphereRadius, 1000.0))
		h = fnv1a64U64(h, quantU64(ml.ConeCutoff, 10000.0))
	}

	h = fnv1a64U64(h, totalConeCulled)
	h = fnv1a64U64(h, totalFrusCulled)
	h = fnv1a64U64(h, totalVisible)
	return h
}

func main() {}
