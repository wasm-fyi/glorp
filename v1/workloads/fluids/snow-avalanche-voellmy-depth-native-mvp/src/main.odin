package main

import "core:simd"

g_dem: DemTerrain
g_state: AvalancheState

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

run_avalanche :: proc "contextless" (has_deflector: bool, mu, xi: f32, steps: int) -> (hash: u64, vol0: f32, vol1: f32, max_p: f32) {
	dem_build(&g_dem, has_deflector)
	avalanche_seed_slab(&g_state)

	for i in 0 ..< NCELLS {
		vol0 += g_state.h[i]
	}

	dt: f32 = 0.22
	for _ in 0 ..< steps {
		voellmy_step(&g_state, &g_dem, dt, mu, xi)
	}

	h := u64(14695981039346656037)
	scale4 := f32x4(4096.0)
	lo4 := f32x4(-1e6)
	hi4 := f32x4(1e6)

	for i := 0; i < NCELLS; i += 4 {
		hv := (^f32x4)(&g_state.h[i])^
		pv := (^f32x4)(&g_state.pmax[i])^

		vol1 += simd.reduce_add_ordered(hv)
		for lane in 0 ..< 4 {
			pv_l := simd.extract(pv, uint(lane))
			if pv_l > max_p { max_p = pv_l }
		}

		// Quantize depth & pressure using clamped SIMD -> i32x4 saturating float-to-int
		hq := simd.clamp(hv * scale4, lo4, hi4)
		pq := simd.clamp(pv * f32x4(64.0), lo4, hi4)
		hi := i32x4(hq)
		pi := i32x4(pq)
		for lane in 0 ..< 4 {
			h = fnv1a64(h, u64(u32(simd.extract(hi, uint(lane)))))
			h = fnv1a64(h, u64(u32(simd.extract(pi, uint(lane)))))
		}
	}

	return h, vol0, vol1, max_p
}

@(export)
benchmark :: proc "c" () -> u64 {
	// Scenario 1: Dry dense snow avalanche with deflection berm (mu=0.22, xi=1800)
	h1, v0, v1, p1 := run_avalanche(true, 0.22, 1800.0, 55)
	if v0 <= 0 || v1 <= 0 || p1 <= 1.0 { return 0xDEAD0001 }
	// Volume conservation within boundary tolerance
	rel_err := (v1 - v0) / v0
	if rel_err < -0.02 || rel_err > 0.02 { return 0xDEAD0002 }

	// Scenario 2: Wet heavy snow avalanche on open fan (mu=0.42, xi=600)
	h2, w0, w1, p2 := run_avalanche(false, 0.42, 600.0, 55)
	if w0 <= 0 || w1 <= 0 || p2 <= 0.5 || p2 >= p1 { return 0xDEAD0003 }

	h := fnv1a64(14695981039346656037, h1)
	h = fnv1a64(h, h2)
	return h
}
