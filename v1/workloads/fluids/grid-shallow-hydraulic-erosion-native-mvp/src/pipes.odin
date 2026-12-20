package main

import "core:simd"

/// Step 1: Orographic rainfall + alpine spring inflow (SIMD128 vectorized).
apply_rainfall_and_springs :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams, rain_scale: f32) {
	v_rain := f32x4(params.rain_rate * rain_scale * params.dt)
	for idx := 0; idx < CELLS; idx += 4 {
		vd := (cast(^f32x4)&g.d[idx])^
		vm := (cast(^f32x4)&g.rain_mask[idx])^
		(cast(^f32x4)&g.d[idx])^ = vd + v_rain * vm
	}

	// Steady alpine spring feeding main cirque headwater
	for sy in 18..<25 {
		for sx in 20..<27 {
			g.d[sy * GRID_W + sx] += 0.22 * params.dt
		}
	}
}

/// Step 2: Mei-Decaudin 4-pipe virtual hydrostatic outflow update with SIMD128 & exact volume cap K.
update_virtual_pipes :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams) {
	dt := params.dt
	pipe_k := dt * params.pipe_area * params.gravity / params.cell_len
	cell_area := params.cell_len * params.cell_len
	inv_dt := 1.0 / dt

	v_zero := f32x4(0.0)
	v_one := f32x4(1.0)
	v_pipe_k := f32x4(pipe_k)
	v_area_inv_dt := f32x4(cell_area * inv_dt)
	v_eps := f32x4(1e-7)

	// Interior rows [1 .. GRID_H-2] vectorized in chunks of 4 along X
	for y in 1..<(GRID_H - 1) {
		row := y * GRID_W
		row_m := (y - 1) * GRID_W
		row_p := (y + 1) * GRID_W

		for x := 0; x < GRID_W; x += 4 {
			idx := row + x
			vd := (cast(^f32x4)&g.d[idx])^
			vh := (cast(^f32x4)&g.b[idx])^ + vd

			vhT := (cast(^f32x4)&g.b[row_m + x])^ + (cast(^f32x4)&g.d[row_m + x])^
			vhB := (cast(^f32x4)&g.b[row_p + x])^ + (cast(^f32x4)&g.d[row_p + x])^

			// Unaligned horizontal neighbor loads (safe for x in [4..GRID_W-8]; clamp edge lanes)
			vhL: f32x4
			vhR: f32x4
			if x > 0 && x + 4 < GRID_W {
				vhL = (cast(^f32x4)&g.b[idx - 1])^ + (cast(^f32x4)&g.d[idx - 1])^
				vhR = (cast(^f32x4)&g.b[idx + 1])^ + (cast(^f32x4)&g.d[idx + 1])^
			} else {
				arrL, arrR: [4]f32
				for lane in 0..<4 {
					cx := x + lane
					lx := max(0, cx - 1)
					rx := min(GRID_W - 1, cx + 1)
					arrL[lane] = g.b[row + lx] + g.d[row + lx]
					arrR[lane] = g.b[row + rx] + g.d[row + rx]
				}
				vhL = transmute(f32x4)arrL
				vhR = transmute(f32x4)arrR
			}

			fL := simd.max(v_zero, (cast(^f32x4)&g.fL[idx])^ + v_pipe_k * (vh - vhL))
			fR := simd.max(v_zero, (cast(^f32x4)&g.fR[idx])^ + v_pipe_k * (vh - vhR))
			fT := simd.max(v_zero, (cast(^f32x4)&g.fT[idx])^ + v_pipe_k * (vh - vhT))
			fB := simd.max(v_zero, (cast(^f32x4)&g.fB[idx])^ + v_pipe_k * (vh - vhB))

			f_sum := fL + fR + fT + fB + v_eps
			k_scale := simd.min(v_one, (vd * v_area_inv_dt) / f_sum)

			(cast(^f32x4)&g.fL[idx])^ = fL * k_scale
			(cast(^f32x4)&g.fR[idx])^ = fR * k_scale
			(cast(^f32x4)&g.fT[idx])^ = fT * k_scale
			(cast(^f32x4)&g.fB[idx])^ = fB * k_scale
		}
	}

	// Enforce closed left/top walls and free-drainage outflow on bottom/right valley borders
	for x in 0..<GRID_W {
		g.fT[x] = 0.0
		g.fL[x] = 0.0
		g.fR[x] = 0.0
		g.fB[x] = 0.0
		b_idx := (GRID_H - 1) * GRID_W + x
		g.fL[b_idx] = 0.0
		g.fR[b_idx] = 0.0
		g.fT[b_idx] = 0.0
		g.fB[b_idx] = 0.0
	}
	for y in 0..<GRID_H {
		l_idx := y * GRID_W
		r_idx := y * GRID_W + (GRID_W - 1)
		g.fL[l_idx] = 0.0
		g.fR[r_idx] = 0.0
		g.fT[l_idx] = 0.0
		g.fB[l_idx] = 0.0
		g.fT[r_idx] = 0.0
		g.fB[r_idx] = 0.0
	}
}

/// Step 3: Update water depth from net pipe flux and compute 2D velocity field (u, v).
update_depth_and_velocity :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams) {
	dt := params.dt
	inv_area := 1.0 / (params.cell_len * params.cell_len)
	half_inv_len := 0.5 / params.cell_len

	// Save previous water depth for average depth velocity scaling (bulk-memory copy)
	for i in 0..<CELLS {
		g.d_prev[i] = g.d[i]
	}

	v_dt_inv_area := f32x4(dt * inv_area)
	v_zero := f32x4(0.0)
	v_half := f32x4(0.5)
	v_min_d := f32x4(0.015)
	v_half_inv_len := f32x4(half_inv_len)

	for y in 1..<(GRID_H - 1) {
		row := y * GRID_W
		row_m := (y - 1) * GRID_W
		row_p := (y + 1) * GRID_W

		for x := 0; x < GRID_W; x += 4 {
			idx := row + x

			fL_cur := (cast(^f32x4)&g.fL[idx])^
			fR_cur := (cast(^f32x4)&g.fR[idx])^
			fT_cur := (cast(^f32x4)&g.fT[idx])^
			fB_cur := (cast(^f32x4)&g.fB[idx])^

			in_T := (cast(^f32x4)&g.fB[row_m + x])^
			in_B := (cast(^f32x4)&g.fT[row_p + x])^

			in_L: f32x4
			in_R: f32x4
			if x > 0 && x + 4 < GRID_W {
				in_L = (cast(^f32x4)&g.fR[idx - 1])^
				in_R = (cast(^f32x4)&g.fL[idx + 1])^
			} else {
				arrL, arrR: [4]f32
				for lane in 0..<4 {
					cx := x + lane
					arrL[lane] = g.fR[row + cx - 1] if cx > 0 else 0.0
					arrR[lane] = g.fL[row + cx + 1] if cx + 1 < GRID_W else 0.0
				}
				in_L = transmute(f32x4)arrL
				in_R = transmute(f32x4)arrR
			}

			net_flux := (in_L + in_R + in_T + in_B) - (fL_cur + fR_cur + fT_cur + fB_cur)
			d_old := (cast(^f32x4)&g.d_prev[idx])^
			d_new := simd.max(v_zero, d_old + net_flux * v_dt_inv_area)
			(cast(^f32x4)&g.d[idx])^ = d_new

			d_avg := simd.max(v_min_d, v_half * (d_old + d_new))
			inv_d_len := v_half_inv_len / d_avg

			// Mei-Decaudin Eq. (7): u = (fR_left - fL + fR - fL_right) / (2 * l * d_avg)
			vx := (in_L - fL_cur + fR_cur - in_R) * inv_d_len
			vy := (in_T - fT_cur + fB_cur - in_B) * inv_d_len

			v_max_vel := f32x4(8.0)
			v_min_vel := f32x4(-8.0)
			(cast(^f32x4)&g.u[idx])^ = simd.max(v_min_vel, simd.min(v_max_vel, vx))
			(cast(^f32x4)&g.v[idx])^ = simd.max(v_min_vel, simd.min(v_max_vel, vy))
		}
	}

	// Open valley outlet drainage on bottom-right perimeter
	for x in (GRID_W / 2)..<GRID_W {
		b_idx := (GRID_H - 1) * GRID_W + x
		g.d[b_idx] *= 0.65
	}
	for y in (GRID_H / 2)..<GRID_H {
		r_idx := y * GRID_W + (GRID_W - 1)
		g.d[r_idx] *= 0.65
	}
}
