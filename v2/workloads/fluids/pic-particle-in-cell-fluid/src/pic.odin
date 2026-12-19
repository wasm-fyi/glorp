package main

import "core:simd"

MAX_PARTICLES :: 1024

ParticleSystem :: struct {
	px:    [MAX_PARTICLES]f32,
	py:    [MAX_PARTICLES]f32,
	vx:    [MAX_PARTICLES]f32,
	vy:    [MAX_PARTICLES]f32,
	count: int,
}

// Quadratic B-spline 3-point stencil weights in f32x4 lanes (lane 3 = 0):
// Given fx in [base .. base+1], d = fx - floor(fx + 0.5) in [-0.5, 0.5]:
//   w[-1] = 0.5 * (0.5 - d)^2
//   w[ 0] = 0.75 - d^2
//   w[+1] = 0.5 * (0.5 + d)^2
bspline_weights_simd :: #force_inline proc "contextless" (coord: f32) -> (base: int, w: f32x4) {
	// Nearest node index
	ci := int(coord + 0.5)
	d := coord - f32(ci)
	dm := 0.5 - d
	dp := 0.5 + d
	w = f32x4{0.5 * dm * dm, 0.75 - d * d, 0.5 * dp * dp, 0.0}
	base = ci - 1
	return base, w
}

clamp_int :: #force_inline proc "contextless" (v, lo, hi: int) -> int {
	if v < lo { return lo }
	if v > hi { return hi }
	return v
}

clamp_f32 :: #force_inline proc "contextless" (v, lo, hi: f32) -> f32 {
	if v < lo { return lo }
	if v > hi { return hi }
	return v
}

// Transfer particle velocities onto staggered MAC grid using quadratic B-spline splats
particles_to_grid :: proc "contextless" (ps: ^ParticleSystem, g: ^MacGrid) {
	clear_f32_simd(&g.u[0], NU4)
	clear_f32_simd(&g.v[0], NV4)
	clear_f32_simd(&g.u_w[0], NU4)
	clear_f32_simd(&g.v_w[0], NV4)

	// Mark fluid cells
	for i in 0 ..< NCELLS {
		if g.ctype[i] != CELL_SOLID {
			g.ctype[i] = CELL_AIR
		}
	}

	for p in 0 ..< ps.count {
		x := ps.px[p]
		y := ps.py[p]
		u_p := ps.vx[p]
		v_p := ps.vy[p]

		cx := clamp_int(int(x), 1, NX - 2)
		cy := clamp_int(int(y), 1, NY - 2)
		if g.ctype[cy * NX + cx] != CELL_SOLID {
			g.ctype[cy * NX + cx] = CELL_FLUID
		}

		// Staggered u faces lie at (i, j + 0.5)
		bx_u, wx_u := bspline_weights_simd(x)
		by_u, wy_u := bspline_weights_simd(y - 0.5)

		wx0 := simd.extract(wx_u, 0)
		wx1 := simd.extract(wx_u, 1)
		wx2 := simd.extract(wx_u, 2)
		wx_vec := f32x4{wx0, wx1, wx2, 0.0}

		for dy in 0 ..< 3 {
			gy := by_u + dy
			if gy < 0 || gy >= NY { continue }
			wy := simd.extract(wy_u, uint(dy))
			w_row := wx_vec * f32x4(wy)
			row := gy * (NX + 1)

			if bx_u >= 0 && bx_u + 2 <= NX {
				// Fast unmasked 3-lane splat via SIMD extract
				w0 := simd.extract(w_row, 0)
				w1 := simd.extract(w_row, 1)
				w2 := simd.extract(w_row, 2)
				idx := row + bx_u
				g.u[idx + 0] += w0 * u_p
				g.u[idx + 1] += w1 * u_p
				g.u[idx + 2] += w2 * u_p
				g.u_w[idx + 0] += w0
				g.u_w[idx + 1] += w1
				g.u_w[idx + 2] += w2
			} else {
				for dx in 0 ..< 3 {
					gx := bx_u + dx
					if gx < 0 || gx > NX { continue }
					w := simd.extract(w_row, uint(dx))
					idx := row + gx
					g.u[idx] += w * u_p
					g.u_w[idx] += w
				}
			}
		}

		// Staggered v faces lie at (i + 0.5, j)
		bx_v, wx_v := bspline_weights_simd(x - 0.5)
		by_v, wy_v := bspline_weights_simd(y)

		vx0 := simd.extract(wx_v, 0)
		vx1 := simd.extract(wx_v, 1)
		vx2 := simd.extract(wx_v, 2)
		vx_vec := f32x4{vx0, vx1, vx2, 0.0}

		for dy in 0 ..< 3 {
			gy := by_v + dy
			if gy < 0 || gy > NY { continue }
			wy := simd.extract(wy_v, uint(dy))
			w_row := vx_vec * f32x4(wy)
			row := gy * NX

			if bx_v >= 0 && bx_v + 2 < NX {
				w0 := simd.extract(w_row, 0)
				w1 := simd.extract(w_row, 1)
				w2 := simd.extract(w_row, 2)
				idx := row + bx_v
				g.v[idx + 0] += w0 * v_p
				g.v[idx + 1] += w1 * v_p
				g.v[idx + 2] += w2 * v_p
				g.v_w[idx + 0] += w0
				g.v_w[idx + 1] += w1
				g.v_w[idx + 2] += w2
			} else {
				for dx in 0 ..< 3 {
					gx := bx_v + dx
					if gx < 0 || gx >= NX { continue }
					w := simd.extract(w_row, uint(dx))
					idx := row + gx
					g.v[idx] += w * v_p
					g.v_w[idx] += w
				}
			}
		}
	}

	grid_normalize_and_save(g)
}

sample_mac_velocity :: proc "contextless" (g: ^MacGrid, x, y: f32) -> (u_pic, v_pic, du, dv: f32) {
	bx_u, wx_u := bspline_weights_simd(x)
	by_u, wy_u := bspline_weights_simd(y - 0.5)

	u_acc := f32x4(0)
	du_acc := f32x4(0)
	for dy in 0 ..< 3 {
		gy := clamp_int(by_u + dy, 0, NY - 1)
		wy := simd.extract(wy_u, uint(dy))
		row := gy * (NX + 1)
		u_vals := f32x4{
			g.u[row + clamp_int(bx_u + 0, 0, NX)],
			g.u[row + clamp_int(bx_u + 1, 0, NX)],
			g.u[row + clamp_int(bx_u + 2, 0, NX)],
			0.0,
		}
		up_vals := f32x4{
			g.u_prev[row + clamp_int(bx_u + 0, 0, NX)],
			g.u_prev[row + clamp_int(bx_u + 1, 0, NX)],
			g.u_prev[row + clamp_int(bx_u + 2, 0, NX)],
			0.0,
		}
		w := wx_u * f32x4(wy)
		u_acc += w * u_vals
		du_acc += w * (u_vals - up_vals)
	}
	u_pic = simd.reduce_add_ordered(u_acc)
	du = simd.reduce_add_ordered(du_acc)

	bx_v, wx_v := bspline_weights_simd(x - 0.5)
	by_v, wy_v := bspline_weights_simd(y)

	v_acc := f32x4(0)
	dv_acc := f32x4(0)
	for dy in 0 ..< 3 {
		gy := clamp_int(by_v + dy, 0, NY)
		wy := simd.extract(wy_v, uint(dy))
		row := gy * NX
		v_vals := f32x4{
			g.v[row + clamp_int(bx_v + 0, 0, NX - 1)],
			g.v[row + clamp_int(bx_v + 1, 0, NX - 1)],
			g.v[row + clamp_int(bx_v + 2, 0, NX - 1)],
			0.0,
		}
		vp_vals := f32x4{
			g.v_prev[row + clamp_int(bx_v + 0, 0, NX - 1)],
			g.v_prev[row + clamp_int(bx_v + 1, 0, NX - 1)],
			g.v_prev[row + clamp_int(bx_v + 2, 0, NX - 1)],
			0.0,
		}
		w := wx_v * f32x4(wy)
		v_acc += w * v_vals
		dv_acc += w * (v_vals - vp_vals)
	}
	v_pic = simd.reduce_add_ordered(v_acc)
	dv = simd.reduce_add_ordered(dv_acc)
	return u_pic, v_pic, du, dv
}

// G2P transfer (PIC/FLIP blend) + RK2 midpoint particle advection + solid collision
grid_to_particles_and_advect :: proc "contextless" (
	ps: ^ParticleSystem,
	g: ^MacGrid,
	dt: f32,
	flip_blend: f32,
	has_step_obstacle: bool,
) {
	pic_blend := 1.0 - flip_blend
	for p in 0 ..< ps.count {
		x0 := ps.px[p]
		y0 := ps.py[p]
		u_pic, v_pic, du, dv := sample_mac_velocity(g, x0, y0)

		vx_new := pic_blend * u_pic + flip_blend * (ps.vx[p] + du)
		vy_new := pic_blend * v_pic + flip_blend * (ps.vy[p] + dv)
		ps.vx[p] = vx_new
		ps.vy[p] = vy_new

		// RK2 midpoint advection
		xm := clamp_f32(x0 + 0.5 * dt * u_pic, 1.05, f32(NX) - 1.05)
		ym := clamp_f32(y0 + 0.5 * dt * v_pic, 1.05, f32(NY) - 1.05)
		um, vm, _, _ := sample_mac_velocity(g, xm, ym)

		xn := x0 + dt * um
		yn := y0 + dt * vm

		// Outer solid boundaries
		if xn < 1.05 { xn = 1.05; if ps.vx[p] < 0 { ps.vx[p] = -0.1 * ps.vx[p] } }
		if xn > f32(NX) - 1.05 { xn = f32(NX) - 1.05; if ps.vx[p] > 0 { ps.vx[p] = -0.1 * ps.vx[p] } }
		if yn < 1.05 { yn = 1.05; if ps.vy[p] < 0 { ps.vy[p] = -0.1 * ps.vy[p] } }
		if yn > f32(NY) - 1.05 { yn = f32(NY) - 1.05; if ps.vy[p] > 0 { ps.vy[p] = -0.1 * ps.vy[p] } }

		// Optional stepped obstacle [16..31] x [1..10]
		if has_step_obstacle && xn >= 16.0 && xn <= 32.0 && yn >= 1.0 && yn <= 11.0 {
			dl := xn - 16.0
			dr := 32.0 - xn
			dt_obs := 11.0 - yn
			if dt_obs <= dl && dt_obs <= dr {
				yn = 11.02
				if ps.vy[p] < 0 { ps.vy[p] = 0 }
				ps.vx[p] *= 0.85
			} else if dl < dr {
				xn = 15.98
				if ps.vx[p] > 0 { ps.vx[p] = 0 }
			} else {
				xn = 32.02
				if ps.vx[p] < 0 { ps.vx[p] = 0 }
			}
		}

		ps.px[p] = xn
		ps.py[p] = yn
	}
}
