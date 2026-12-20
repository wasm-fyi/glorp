package main

import "math"

func fnv1a64U64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

// White-Furnace Test: integrates BRDF over upper hemisphere with uniform unit radiance L_in = 1.0
func whiteFurnaceIntegral(mat *PbrMaterial, ndotv float64, useEnergyComp bool) float64 {
	v := v3(math.Sqrt(math.Max(0.0, 1.0-ndotv*ndotv)), 0.0, ndotv)
	n := v3(0.0, 0.0, 1.0)
	const samples = 64
	goldenAngle := math.Pi * (3.0 - math.Sqrt(5.0))
	sum := 0.0
	for i := 0; i < samples; i++ {
		z := (float64(i) + 0.5) / float64(samples)
		r := math.Sqrt(math.Max(0.0, 1.0-z*z))
		phi := float64(i) * goldenAngle
		l := v3(r*math.Cos(phi), r*math.Sin(phi), z)
		brdf := evalCookTorranceBRDF(mat, n, v, l, useEnergyComp)
		sum += brdf.Y
	}
	// Uniform hemisphere solid angle is 2*pi
	return sum * (2.0 * math.Pi / float64(samples))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	// 1. White Furnace Energy Conservation Check
	roughMetal := PbrMaterial{
		BaseColor:   v3(1.0, 1.0, 1.0),
		Metallic:    1.0,
		Roughness:   0.85,
		Reflectance: 0.5,
	}
	furnaceSS := whiteFurnaceIntegral(&roughMetal, 0.75, false)
	furnaceMS := whiteFurnaceIntegral(&roughMetal, 0.75, true)
	if furnaceSS >= 0.85 || furnaceMS <= furnaceSS || furnaceMS > 1.15 {
		return 0xDEAD0070
	}

	// 2. Render 96x96 multi-material, multi-light Cook-Torrance GGX scene
	renderPbrScene()

	h := uint64(14695981039346656037)
	h = fnv1a64U64(h, uint64(furnaceSS*100000.0+0.5))
	h = fnv1a64U64(h, uint64(furnaceMS*100000.0+0.5))

	nBytes := Pixels * 3
	for i := 0; i+8 <= nBytes; i += 8 {
		w := uint64(gFb[i+0]) |
			(uint64(gFb[i+1]) << 8) |
			(uint64(gFb[i+2]) << 16) |
			(uint64(gFb[i+3]) << 24) |
			(uint64(gFb[i+4]) << 32) |
			(uint64(gFb[i+5]) << 40) |
			(uint64(gFb[i+6]) << 48) |
			(uint64(gFb[i+7]) << 56)
		h = fnv1a64U64(h, w)
	}

	return h
}

func main() {}
