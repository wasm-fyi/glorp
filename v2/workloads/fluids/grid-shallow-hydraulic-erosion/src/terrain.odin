package main

import "core:simd"

GRID_W :: 96
GRID_H :: 96
CELLS  :: GRID_W * GRID_H

f32x4 :: simd.f32x4

ErosionParams :: struct {
	dt:          f32,
	pipe_area:   f32,
	gravity:     f32,
	cell_len:    f32,
	rain_rate:   f32,
	evap_rate:   f32,
	kc_capacity: f32,
	ks_dissolve: f32,
	kd_deposit:  f32,
	talus_angle: f32,
	thermal_k:   f32,
}

ErosionGrid :: struct #align(16) {
	b:         [CELLS]f32, // Bedrock elevation
	b_init:    [CELLS]f32, // Initial elevation for incision/deposition accounting
	d:         [CELLS]f32, // Water depth
	d_prev:    [CELLS]f32, // Previous step water depth
	s:         [CELLS]f32, // Suspended silt mass
	s_next:    [CELLS]f32, // Advection scratch
	fL:        [CELLS]f32, // Virtual pipe outflow left
	fR:        [CELLS]f32, // Virtual pipe outflow right
	fT:        [CELLS]f32, // Virtual pipe outflow top (-y)
	fB:        [CELLS]f32, // Virtual pipe outflow bottom (+y)
	u:         [CELLS]f32, // Flow velocity X
	v:         [CELLS]f32, // Flow velocity Y
	slip:      [CELLS]f32, // Thermal talus net transfer buffer
	hardness:  [CELLS]f32, // Spatial erodibility (0.25 granite .. 1.0 alluvium)
	rain_mask: [CELLS]f32, // Orographic precipitation distribution
}

TerrainStats :: struct {
	total_water:   f32,
	total_silt:    f32,
	total_eroded:  f32,
	total_deposit: f32,
	max_speed:     f32,
	wet_cells:     u32,
}

clamp_f32 :: #force_inline proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo { return lo }
	if x > hi { return hi }
	return x
}

sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	if x <= 0 { return 0 }
	// 4-step Newton-Raphson from bit-level fast initial guess
	bits := transmute(u32)x
	guess := transmute(f32)((bits >> 1) + 0x1fbd1df5)
	guess = 0.5 * (guess + x / guess)
	guess = 0.5 * (guess + x / guess)
	guess = 0.5 * (guess + x / guess)
	return 0.5 * (guess + x / guess)
}

hash2d :: proc "contextless" (ix, iy: i32, seed: u32) -> f32 {
	h := u32(ix) * 374761393 + u32(iy) * 668265263 + seed * 1442695041
	h = (h ~ (h >> 13)) * 1274126177
	h ~= h >> 16
	return f32(h & 0x00FFFFFF) / f32(0x01000000)
}

value_noise_2d :: proc "contextless" (x, y: f32, seed: u32) -> f32 {
	ix := i32(x)
	if x < 0 && f32(ix) != x { ix -= 1 }
	iy := i32(y)
	if y < 0 && f32(iy) != y { iy -= 1 }

	fx := x - f32(ix)
	fy := y - f32(iy)
	ux := fx * fx * (3.0 - 2.0 * fx)
	uy := fy * fy * (3.0 - 2.0 * fy)

	n00 := hash2d(ix, iy, seed)
	n10 := hash2d(ix + 1, iy, seed)
	n01 := hash2d(ix, iy + 1, seed)
	n11 := hash2d(ix + 1, iy + 1, seed)

	nx0 := n00 + ux * (n10 - n00)
	nx1 := n01 + ux * (n11 - n01)
	return nx0 + uy * (nx1 - nx0)
}

ridged_fbm :: proc "contextless" (x, y: f32, seed: u32) -> f32 {
	sum: f32 = 0.0
	amp: f32 = 0.55
	freq: f32 = 1.0
	weight: f32 = 1.0

	for oct in 0..<5 {
		n := value_noise_2d(x * freq, y * freq, seed + u32(oct) * 97)
		signal := 1.0 - abs(2.0 * n - 1.0)
		signal = signal * signal * weight
		weight = clamp_f32(signal * 1.85, 0.2, 1.0)
		sum += signal * amp
		freq *= 2.03
		amp *= 0.50
	}
	return sum
}

init_terrain :: proc "contextless" (g: ^ErosionGrid, seed: u32) {
	inv_w := 1.0 / f32(GRID_W)
	inv_h := 1.0 / f32(GRID_H)

	for y in 0..<GRID_H {
		ny := f32(y) * inv_h
		for x in 0..<GRID_W {
			nx := f32(x) * inv_w
			idx := y * GRID_W + x

			// Sloping alpine ridge (high at top-left, draining toward bottom-right valley)
			macro_slope := 14.0 * (1.0 - 0.65 * nx) * (1.0 - 0.72 * ny)
			ridge := 12.5 * ridged_fbm(nx * 3.8 + 1.2, ny * 3.8 + 0.7, seed)
			cirque_dx := nx - 0.28
			cirque_dy := ny - 0.25
			cirque := -3.8 * (1.0 / (1.0 + 42.0 * (cirque_dx * cirque_dx + cirque_dy * cirque_dy)))

			// Braided alluvial basin near lower right
			basin_t := clamp_f32((nx + ny - 1.15) * 2.0, 0.0, 1.0)
			elev := max(0.5, macro_slope + ridge * (1.0 - 0.45 * basin_t) + cirque + 2.0)

			g.b[idx] = elev
			g.b_init[idx] = elev
			g.d[idx] = 0.04 * (1.0 - nx * 0.5)
			g.d_prev[idx] = g.d[idx]
			g.s[idx] = 0.0
			g.s_next[idx] = 0.0
			g.fL[idx] = 0.0
			g.fR[idx] = 0.0
			g.fT[idx] = 0.0
			g.fB[idx] = 0.0
			g.u[idx] = 0.0
			g.v[idx] = 0.0
			g.slip[idx] = 0.0

			// Granite ridges are harder; valley alluvium is softer
			strata := value_noise_2d(nx * 5.0, ny * 5.0, seed + 511)
			g.hardness[idx] = clamp_f32(0.30 + 0.70 * basin_t + 0.20 * strata, 0.22, 1.15)

			// Orographic precipitation: stronger on high upper-left peaks
			g.rain_mask[idx] = 0.45 + 0.95 * clamp_f32((elev - 6.0) / 16.0, 0.0, 1.0)
		}
	}
}

compute_terrain_stats :: proc "contextless" (g: ^ErosionGrid) -> TerrainStats {
	v_water := f32x4(0.0)
	v_silt := f32x4(0.0)
	v_eroded := f32x4(0.0)
	v_deposit := f32x4(0.0)
	v_zero := f32x4(0.0)

	max_spd: f32 = 0.0
	wet: u32 = 0

	for idx := 0; idx < CELLS; idx += 4 {
		vd := (cast(^f32x4)&g.d[idx])^
		vs := (cast(^f32x4)&g.s[idx])^
		vb := (cast(^f32x4)&g.b[idx])^
		vbi := (cast(^f32x4)&g.b_init[idx])^
		diff := vb - vbi

		v_water += vd
		v_silt += vs
		v_eroded += simd.max(v_zero - diff, v_zero)
		v_deposit += simd.max(diff, v_zero)

		for lane in 0..<4 {
			k := idx + lane
			if g.d[k] > 0.004 {
				wet += 1
			}
			spd2 := g.u[k] * g.u[k] + g.v[k] * g.v[k]
			if spd2 > max_spd {
				max_spd = spd2
			}
		}
	}

	return TerrainStats{
		total_water = simd.reduce_add_ordered(v_water),
		total_silt = simd.reduce_add_ordered(v_silt),
		total_eroded = simd.reduce_add_ordered(v_eroded),
		total_deposit = simd.reduce_add_ordered(v_deposit),
		max_speed = sqrt_f32(max_spd),
		wet_cells = wet,
	}
}
