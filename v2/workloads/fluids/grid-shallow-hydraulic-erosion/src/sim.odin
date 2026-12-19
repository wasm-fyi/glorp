package main

default_erosion_params :: proc "contextless" () -> ErosionParams {
	return ErosionParams{
		dt = 0.045,
		pipe_area = 1.0,
		gravity = 9.81,
		cell_len = 1.0,
		rain_rate = 0.085,
		evap_rate = 0.045,
		kc_capacity = 1.25,
		ks_dissolve = 0.48,
		kd_deposit = 0.42,
		talus_angle = 0.62,
		thermal_k = 0.35,
	}
}

step_erosion_pipeline :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams, rain_scale: f32) {
	apply_rainfall_and_springs(g, params, rain_scale)
	update_virtual_pipes(g, params)
	update_depth_and_velocity(g, params)
	erode_and_deposit(g, params)
	advect_sediment_and_evaporate(g, params)
	thermal_weathering(g, params)
}

/// Applies a tectonic fault uplift pulse along the upper-diagonal mountain block.
apply_tectonic_uplift :: proc "contextless" (g: ^ErosionGrid, uplift_m: f32) {
	for y in 0..<GRID_H {
		for x in 0..<GRID_W {
			idx := y * GRID_W + x
			diag := f32(x) / f32(GRID_W) + f32(y) / f32(GRID_H)
			if diag < 0.92 {
				t := clamp_f32((0.92 - diag) * 5.0, 0.0, 1.0)
				g.b[idx] += uplift_m * t
			}
		}
	}
}

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in ~ v
	h *= 1099511628211
	return h
}

quantize_f32 :: proc "contextless" (v: f32) -> u32 {
	clean := v
	if clean == 0.0 { clean = 0.0 }
	clamped := clamp_f32(clean, -512.0, 512.0)
	return u32(i32(clamped * 4096.0))
}

run_erosion_simulation :: proc "contextless" (g: ^ErosionGrid) -> (u64, bool) {
	init_terrain(g, 0x517cc1b7)
	params := default_erosion_params()
	h: u64 = 14695981039346656037

	// Regime A: Heavy alpine monsoon & dendritic canyon carving (36 steps)
	for step in 0..<36 {
		step_erosion_pipeline(g, params, 1.15)
		if (step & 7) == 7 {
			st := compute_terrain_stats(g)
			h = fnv1a64(h, u64(quantize_f32(st.total_water * 0.01)))
			h = fnv1a64(h, u64(quantize_f32(st.total_eroded * 0.01)))
			h = fnv1a64(h, u64(quantize_f32(st.total_deposit * 0.01)))
			h = fnv1a64(h, u64(st.wet_cells))
		}
	}

	st_monsoon := compute_terrain_stats(g)
	if st_monsoon.total_eroded < 5.0 || st_monsoon.total_water < 1.0 {
		return 0xDEAD1001, false
	}

	// Regime B: Dry-season drainage & alluvial fan settling (20 steps)
	for step in 0..<20 {
		step_erosion_pipeline(g, params, 0.12)
		if (step & 3) == 3 {
			st := compute_terrain_stats(g)
			h = fnv1a64(h, u64(quantize_f32(st.total_silt * 0.1)))
			h = fnv1a64(h, u64(quantize_f32(st.max_speed)))
		}
	}

	// Regime C: Tectonic fault uplift + post-uplift gorge incision (28 steps)
	apply_tectonic_uplift(g, 2.4)
	for step in 0..<28 {
		step_erosion_pipeline(g, params, 0.90)
		if (step & 7) == 7 {
			st := compute_terrain_stats(g)
			h = fnv1a64(h, u64(quantize_f32(st.total_water * 0.01)))
			h = fnv1a64(h, u64(quantize_f32(st.total_eroded * 0.01)))
		}
	}

	st_final := compute_terrain_stats(g)
	if st_final.total_deposit < 1.0 || st_final.wet_cells == 0 {
		return 0xDEAD2001, false
	}

	h = fnv1a64(h, u64(quantize_f32(st_final.total_water * 0.01)))
	h = fnv1a64(h, u64(quantize_f32(st_final.total_silt * 0.1)))
	h = fnv1a64(h, u64(quantize_f32(st_final.total_eroded * 0.01)))
	h = fnv1a64(h, u64(quantize_f32(st_final.total_deposit * 0.01)))

	// Digest final bedrock, water depth, suspended silt, and pipe flux fields
	for i := 0; i < CELLS; i += 2 {
		p0 := u64(quantize_f32(g.b[i])) | (u64(quantize_f32(g.d[i])) << 32)
		p1 := u64(quantize_f32(g.s[i])) | (u64(quantize_f32(g.fR[i] + g.fB[i])) << 32)
		h = fnv1a64(h, p0)
		h = fnv1a64(h, p1)
	}

	return h, true
}
