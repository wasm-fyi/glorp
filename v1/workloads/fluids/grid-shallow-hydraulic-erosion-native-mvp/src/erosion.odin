package main

import "core:simd"

/// Step 4: Hydraulic dissolution & alluvial deposition based on slope-velocity transport capacity.
erode_and_deposit :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams) {
	dt := params.dt
	inv_2l := 0.5 / params.cell_len
	sin_min: f32 = 0.035

	for y in 1..<(GRID_H - 1) {
		row := y * GRID_W
		row_m := (y - 1) * GRID_W
		row_p := (y + 1) * GRID_W

		for x in 1..<(GRID_W - 1) {
			idx := row + x
			depth := g.d[idx]
			if depth < 1e-4 {
				// Dry cell slowly deposits remaining silt
				dep := min(g.s[idx], params.kd_deposit * g.s[idx] * dt)
				g.b[idx] += dep
				g.s[idx] -= dep
				continue
			}

			bx := (g.b[idx + 1] - g.b[idx - 1]) * inv_2l
			by := (g.b[row_p + x] - g.b[row_m + x]) * inv_2l
			grad2 := bx * bx + by * by
			sin_alpha := max(sin_min, sqrt_f32(grad2 / (grad2 + 1.0)))

			spd := sqrt_f32(g.u[idx] * g.u[idx] + g.v[idx] * g.v[idx])
			depth_factor := clamp_f32(depth * 14.0, 0.05, 1.0)
			capacity := params.kc_capacity * sin_alpha * spd * depth_factor

			silt := g.s[idx]
			if capacity > silt {
				ds := params.ks_dissolve * g.hardness[idx] * (capacity - silt) * dt
				ds = min(ds, max(0.0, g.b[idx] - 0.1))
				g.b[idx] -= ds
				g.s[idx] += ds
			} else {
				ds := min(silt, params.kd_deposit * (silt - capacity) * dt)
				g.b[idx] += ds
				g.s[idx] -= ds
			}
		}
	}
}

/// Step 5: Semi-Lagrangian bilinear advection of suspended silt + evaporation.
advect_sediment_and_evaporate :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams) {
	dt := params.dt
	inv_l := 1.0 / params.cell_len
	max_x := f32(GRID_W - 1) - 0.001
	max_y := f32(GRID_H - 1) - 0.001

	for y in 0..<GRID_H {
		row := y * GRID_W
		for x in 0..<GRID_W {
			idx := row + x
			px := clamp_f32(f32(x) - g.u[idx] * dt * inv_l, 0.0, max_x)
			py := clamp_f32(f32(y) - g.v[idx] * dt * inv_l, 0.0, max_y)

			x0 := int(px)
			y0 := int(py)
			x1 := min(x0 + 1, GRID_W - 1)
			y1 := min(y0 + 1, GRID_H - 1)
			tx := px - f32(x0)
			ty := py - f32(y0)

			s00 := g.s[y0 * GRID_W + x0]
			s10 := g.s[y0 * GRID_W + x1]
			s01 := g.s[y1 * GRID_W + x0]
			s11 := g.s[y1 * GRID_W + x1]

			s0 := s00 + tx * (s10 - s00)
			s1 := s01 + tx * (s11 - s01)
			g.s_next[idx] = s0 + ty * (s1 - s0)
		}
	}

	// Copy advected sediment back & apply SIMD128 evaporation
	v_evap := f32x4(1.0 - params.evap_rate * dt)
	for idx := 0; idx < CELLS; idx += 4 {
		(cast(^f32x4)&g.s[idx])^ = (cast(^f32x4)&g.s_next[idx])^
		(cast(^f32x4)&g.d[idx])^ = (cast(^f32x4)&g.d[idx])^ * v_evap
	}
}

/// Step 6: Thermal talus-angle regolith slippage (prevents vertical cliffs, feeds canyon walls).
thermal_weathering :: proc "contextless" (g: ^ErosionGrid, params: ErosionParams) {
	talus := params.talus_angle * params.cell_len
	rate := params.thermal_k * params.dt

	v_zero := f32x4(0.0)
	for idx := 0; idx < CELLS; idx += 4 {
		(cast(^f32x4)&g.slip[idx])^ = v_zero
	}

	for y in 1..<(GRID_H - 1) {
		row := y * GRID_W
		row_m := (y - 1) * GRID_W
		row_p := (y + 1) * GRID_W

		for x in 1..<(GRID_W - 1) {
			idx := row + x
			h := g.b[idx]

			dL := h - g.b[idx - 1]
			dR := h - g.b[idx + 1]
			dT := h - g.b[row_m + x]
			dB := h - g.b[row_p + x]

			eL := max(0.0, dL - talus)
			eR := max(0.0, dR - talus)
			eT := max(0.0, dT - talus)
			eB := max(0.0, dB - talus)

			sum_e := eL + eR + eT + eB
			if sum_e > 1e-5 {
				max_d := max(max(dL, dR), max(dT, dB))
				move_tot := rate * 0.5 * (max_d - talus)
				inv_sum := move_tot / sum_e

				g.slip[idx] -= move_tot
				g.slip[idx - 1] += eL * inv_sum
				g.slip[idx + 1] += eR * inv_sum
				g.slip[row_m + x] += eT * inv_sum
				g.slip[row_p + x] += eB * inv_sum
			}
		}
	}

	for idx := 0; idx < CELLS; idx += 4 {
		(cast(^f32x4)&g.b[idx])^ += (cast(^f32x4)&g.slip[idx])^
	}
}
