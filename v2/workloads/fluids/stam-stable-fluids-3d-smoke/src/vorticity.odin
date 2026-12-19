package main

import "core:simd"

// Interpolate staggered MAC velocities (u, v, w) to cell centers (uc, vc, wc) in 4-wide SIMD
interpolate_vel_to_centers_simd :: proc "contextless" (g: ^SmokeGrid) {
	v_half := F32x4{0.5, 0.5, 0.5, 0.5}
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			c_base := cell_idx(0, y, z)
			u_base := u_idx(0, y, z)
			v_lo   := v_idx(0, y, z)
			v_hi   := v_idx(0, y + 1, z)
			w_lo   := w_idx(0, y, z)
			w_hi   := w_idx(0, y, z + 1)
			for x: i32 = 0; x < NX; x += 4 {
				u0 := load_f4(g.u[:], u_base + x)
				u1 := load_f4(g.u[:], u_base + x + 1)
				store_f4(g.uc[:], c_base + x, (u0 + u1) * v_half)

				v0 := load_f4(g.v[:], v_lo + x)
				v1 := load_f4(g.v[:], v_hi + x)
				store_f4(g.vc[:], c_base + x, (v0 + v1) * v_half)

				w0 := load_f4(g.w[:], w_lo + x)
				w1 := load_f4(g.w[:], w_hi + x)
				store_f4(g.wc[:], c_base + x, (w0 + w1) * v_half)
			}
		}
	}
}

// Fedkiw, Stam & Jensen (2001) 3D Vorticity Confinement:
// 1. Compute cell-centered vorticity omega = curl(u) and magnitude |omega|
// 2. Compute normalized vorticity gradient N = grad(|omega|) / (|grad(|omega|)| + eps)
// 3. Inject confinement force f_conf = eps_vort * (N x omega) onto staggered u/v/w faces
apply_vorticity_confinement_simd :: proc "contextless" (g: ^SmokeGrid, p: ^SimParams) {
	interpolate_vel_to_centers_simd(g)

	v_half := F32x4{0.5, 0.5, 0.5, 0.5}
	v_zero := F32x4{0, 0, 0, 0}

	// Zero boundary curl cells
	for i: i32 = 0; i < NCELLS; i += 4 {
		store_f4(g.curl_x[:], i, v_zero)
		store_f4(g.curl_y[:], i, v_zero)
		store_f4(g.curl_z[:], i, v_zero)
		store_f4(g.curl_mag[:], i, v_zero)
	}

	// Pass 1: 3D central-difference curl omega = (dw/dy - dv/dz, du/dz - dw/dx, dv/dx - du/dy)
	for z: i32 = 1; z < NZ - 1; z += 1 {
		for y: i32 = 1; y < NY - 1; y += 1 {
			c_row := cell_idx(0, y, z)
			ym_row := cell_idx(0, y - 1, z)
			yp_row := cell_idx(0, y + 1, z)
			zm_row := cell_idx(0, y, z - 1)
			zp_row := cell_idx(0, y, z + 1)

			// Interior x in [1..NX-2], process 4-wide chunks for x in [4..NX-5] and scalar edges
			for x: i32 = 1; x < NX - 1; x += 1 {
				idx := c_row + x
				if g.solid[idx] != 0 {
					continue
				}
				dwdy := 0.5 * (g.wc[yp_row + x] - g.wc[ym_row + x])
				dvdz := 0.5 * (g.vc[zp_row + x] - g.vc[zm_row + x])
				dudz := 0.5 * (g.uc[zp_row + x] - g.uc[zm_row + x])
				dwdx := 0.5 * (g.wc[idx + 1]    - g.wc[idx - 1])
				dvdx := 0.5 * (g.vc[idx + 1]    - g.vc[idx - 1])
				dudy := 0.5 * (g.uc[yp_row + x] - g.uc[ym_row + x])

				ox := dwdy - dvdz
				oy := dudz - dwdx
				oz := dvdx - dudy
				g.curl_x[idx] = ox
				g.curl_y[idx] = oy
				g.curl_z[idx] = oz
			}

			// Compute |omega| in 4-wide SIMD across the full X row
			for x: i32 = 0; x < NX; x += 4 {
				ox := load_f4(g.curl_x[:], c_row + x)
				oy := load_f4(g.curl_y[:], c_row + x)
				oz := load_f4(g.curl_z[:], c_row + x)
				mag2 := ox*ox + oy*oy + oz*oz
				store_f4(g.curl_mag[:], c_row + x, simd.sqrt(mag2))
			}
		}
	}

	// Pass 2: Compute N = grad(|omega|) / |grad(|omega|)| and add f_conf = eps_vort * dt * (N x omega)
	scale := p.eps_vort * p.dt
	v_scale := F32x4{scale, scale, scale, scale}
	v_eps := F32x4{1e-5, 1e-5, 1e-5, 1e-5}

	for z: i32 = 1; z < NZ - 1; z += 1 {
		for y: i32 = 1; y < NY - 1; y += 1 {
			c_row  := cell_idx(0, y, z)
			ym_row := cell_idx(0, y - 1, z)
			yp_row := cell_idx(0, y + 1, z)
			zm_row := cell_idx(0, y, z - 1)
			zp_row := cell_idx(0, y, z + 1)

			// Vectorized interior slices x = 4, 8, 12, 16 (safely inside [1..NX-2])
			for x: i32 = 4; x <= NX - 8; x += 4 {
				gx := (load_f4(g.curl_mag[:], c_row + x + 1) - load_f4(g.curl_mag[:], c_row + x - 1)) * v_half
				gy := (load_f4(g.curl_mag[:], yp_row + x)    - load_f4(g.curl_mag[:], ym_row + x)) * v_half
				gz := (load_f4(g.curl_mag[:], zp_row + x)    - load_f4(g.curl_mag[:], zm_row + x)) * v_half

				glen := simd.sqrt(gx*gx + gy*gy + gz*gz) + v_eps
				nx := gx / glen
				ny := gy / glen
				nz := gz / glen

				ox := load_f4(g.curl_x[:], c_row + x)
				oy := load_f4(g.curl_y[:], c_row + x)
				oz := load_f4(g.curl_z[:], c_row + x)

				// Cross product N x omega
				fx := (ny*oz - nz*oy) * v_scale
				fy := (nz*ox - nx*oz) * v_scale
				fz := (nx*oy - ny*ox) * v_scale

				// Scatter cell force symmetrically onto adjacent staggered faces
				fhx := fx * v_half
				fhy := fy * v_half
				fhz := fz * v_half

				u_lo := u_idx(x, y, z)
				store_f4(g.u[:], u_lo,     load_f4(g.u[:], u_lo)     + fhx)
				store_f4(g.u[:], u_lo + 1, load_f4(g.u[:], u_lo + 1) + fhx)

				v_lo := v_idx(x, y, z)
				v_hi := v_idx(x, y + 1, z)
				store_f4(g.v[:], v_lo, load_f4(g.v[:], v_lo) + fhy)
				store_f4(g.v[:], v_hi, load_f4(g.v[:], v_hi) + fhy)

				w_lo := w_idx(x, y, z)
				w_hi := w_idx(x, y, z + 1)
				store_f4(g.w[:], w_lo, load_f4(g.w[:], w_lo) + fhz)
				store_f4(g.w[:], w_hi, load_f4(g.w[:], w_hi) + fhz)
			}

			// Handle left/right edge bands (x in 1..3 and NX-4..NX-2)
			for x: i32 = 1; x < NX - 1; x += 1 {
				if x >= 4 && x <= NX - 5 {
					continue
				}
				idx := c_row + x
				if g.solid[idx] != 0 {
					continue
				}
				gx := 0.5 * (g.curl_mag[idx + 1] - g.curl_mag[idx - 1])
				gy := 0.5 * (g.curl_mag[yp_row + x] - g.curl_mag[ym_row + x])
				gz := 0.5 * (g.curl_mag[zp_row + x] - g.curl_mag[zm_row + x])
				glen := sqrt_f32(gx*gx + gy*gy + gz*gz) + 1e-5
				nx := gx / glen
				ny := gy / glen
				nz := gz / glen
				ox := g.curl_x[idx]
				oy := g.curl_y[idx]
				oz := g.curl_z[idx]
				fx := (ny*oz - nz*oy) * scale * 0.5
				fy := (nz*ox - nx*oz) * scale * 0.5
				fz := (nx*oy - ny*ox) * scale * 0.5

				g.u[u_idx(x, y, z)]     += fx
				g.u[u_idx(x + 1, y, z)] += fx
				g.v[v_idx(x, y, z)]     += fy
				g.v[v_idx(x, y + 1, z)] += fy
				g.w[w_idx(x, y, z)]     += fz
				g.w[w_idx(x, y, z + 1)] += fz
			}
		}
	}
}
