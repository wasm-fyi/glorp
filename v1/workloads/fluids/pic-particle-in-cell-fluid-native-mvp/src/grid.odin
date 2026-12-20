package main

import "core:simd"

NX :: 48
NY :: 48
NCELLS :: NX * NY
NU :: (NX + 1) * NY
NV :: NX * (NY + 1)

// Pad SIMD-swept grid arrays to multiple of 4
NCELLS4 :: ((NCELLS + 3) / 4) * 4
NU4 :: ((NU + 3) / 4) * 4
NV4 :: ((NV + 3) / 4) * 4

CELL_AIR :: i8(0)
CELL_FLUID :: i8(1)
CELL_SOLID :: i8(-1)

f32x4 :: simd.f32x4

MacGrid :: struct {
	u:       [NU4]f32,
	v:       [NV4]f32,
	u_prev:  [NU4]f32,
	v_prev:  [NV4]f32,
	u_w:     [NU4]f32,
	v_w:     [NV4]f32,
	u_tmp:   [NU4]f32,
	v_tmp:   [NV4]f32,
	p:       [NCELLS4]f32,
	p_tmp:   [NCELLS4]f32,
	div:     [NCELLS4]f32,
	ctype:   [NCELLS]i8,
}

clear_f32_simd :: proc "contextless" (arr: [^]f32, count4: int) {
	z := f32x4(0)
	for i := 0; i < count4; i += 4 {
		(^f32x4)(&arr[i])^ = z
	}
}

copy_f32_simd :: proc "contextless" (dst, src: [^]f32, count4: int) {
	for i := 0; i < count4; i += 4 {
		(^f32x4)(&dst[i])^ = (^f32x4)(&src[i])^
	}
}

grid_init :: proc "contextless" (g: ^MacGrid, has_step_obstacle: bool) {
	clear_f32_simd(&g.u[0], NU4)
	clear_f32_simd(&g.v[0], NV4)
	clear_f32_simd(&g.u_prev[0], NU4)
	clear_f32_simd(&g.v_prev[0], NV4)
	clear_f32_simd(&g.p[0], NCELLS4)
	clear_f32_simd(&g.div[0], NCELLS4)

	for y in 0 ..< NY {
		for x in 0 ..< NX {
			idx := y * NX + x
			if x == 0 || x == NX - 1 || y == 0 || y == NY - 1 {
				g.ctype[idx] = CELL_SOLID
			} else if has_step_obstacle && x >= 16 && x <= 31 && y >= 1 && y <= 10 {
				g.ctype[idx] = CELL_SOLID
			} else {
				g.ctype[idx] = CELL_AIR
			}
		}
	}
}

// Normalize P2G accumulated momentum by accumulated spline weights & save u_prev/v_prev
grid_normalize_and_save :: proc "contextless" (g: ^MacGrid) {
	eps := f32x4(1e-7)
	zero := f32x4(0)
	for i := 0; i < NU4; i += 4 {
		w := (^f32x4)(&g.u_w[i])^
		u := (^f32x4)(&g.u[i])^
		valid := simd.lanes_gt(w, eps)
		safe_w := simd.select(valid, w, f32x4(1.0))
		norm_u := simd.select(valid, u / safe_w, zero)
		(^f32x4)(&g.u[i])^ = norm_u
		(^f32x4)(&g.u_prev[i])^ = norm_u
	}
	for i := 0; i < NV4; i += 4 {
		w := (^f32x4)(&g.v_w[i])^
		v := (^f32x4)(&g.v[i])^
		valid := simd.lanes_gt(w, eps)
		safe_w := simd.select(valid, w, f32x4(1.0))
		norm_v := simd.select(valid, v / safe_w, zero)
		(^f32x4)(&g.v[i])^ = norm_v
		(^f32x4)(&g.v_prev[i])^ = norm_v
	}
}

grid_apply_gravity :: proc "contextless" (g: ^MacGrid, grav_dt: f32) {
	gvec := f32x4(grav_dt)
	for i := 0; i < NV4; i += 4 {
		v := (^f32x4)(&g.v[i])^
		(^f32x4)(&g.v[i])^ = v + gvec
	}
}

grid_enforce_bc :: proc "contextless" (g: ^MacGrid) {
	for y in 0 ..< NY {
		for x in 0 ..= NX {
			left_solid := (x == 0) || (g.ctype[y * NX + (x - 1)] == CELL_SOLID)
			right_solid := (x == NX) || (g.ctype[y * NX + x] == CELL_SOLID)
			if left_solid || right_solid {
				g.u[y * (NX + 1) + x] = 0
			}
		}
	}
	for y in 0 ..= NY {
		for x in 0 ..< NX {
			bot_solid := (y == 0) || (g.ctype[(y - 1) * NX + x] == CELL_SOLID)
			top_solid := (y == NY) || (g.ctype[y * NX + x] == CELL_SOLID)
			if bot_solid || top_solid {
				g.v[y * NX + x] = 0
			}
		}
	}
}

// Explicit viscous diffusion (4-6 Jacobi substeps for viscous liquid pouring)
grid_diffuse_viscosity :: proc "contextless" (g: ^MacGrid, alpha: f32, iters: int) {
	if alpha <= 0 { return }
	inv_denom := 1.0 / (1.0 + 4.0 * alpha)
	copy_f32_simd(&g.u_tmp[0], &g.u[0], NU4)
	copy_f32_simd(&g.v_tmp[0], &g.v[0], NV4)

	for _ in 0 ..< iters {
		// Diffuse u
		for y in 1 ..< NY - 1 {
			row := y * (NX + 1)
			for x := 1; x <= NX - 1; x += 4 {
				if x + 3 < NX {
					uc := (^f32x4)(&g.u[row + x])^
					ul := (^f32x4)(&g.u[row + x - 1])^
					ur := (^f32x4)(&g.u[row + x + 1])^
					ud := (^f32x4)(&g.u[(y - 1) * (NX + 1) + x])^
					uu := (^f32x4)(&g.u[(y + 1) * (NX + 1) + x])^
					rhs := (^f32x4)(&g.u_tmp[row + x])^
					res := (rhs + f32x4(alpha) * (ul + ur + ud + uu)) * f32x4(inv_denom)
					_ = uc
					(^f32x4)(&g.u[row + x])^ = res
				} else {
					for xx in x ..< NX {
						idx := row + xx
						sum := g.u[idx - 1] + g.u[idx + 1] + g.u[idx - (NX + 1)] + g.u[idx + (NX + 1)]
						g.u[idx] = (g.u_tmp[idx] + alpha * sum) * inv_denom
					}
				}
			}
		}
		// Diffuse v
		for y in 1 ..< NY {
			row := y * NX
			for x := 1; x < NX - 1; x += 4 {
				if x + 3 < NX - 1 {
					vl := (^f32x4)(&g.v[row + x - 1])^
					vr := (^f32x4)(&g.v[row + x + 1])^
					vd := (^f32x4)(&g.v[(y - 1) * NX + x])^
					vu := (^f32x4)(&g.v[(y + 1) * NX + x])^
					rhs := (^f32x4)(&g.v_tmp[row + x])^
					res := (rhs + f32x4(alpha) * (vl + vr + vd + vu)) * f32x4(inv_denom)
					(^f32x4)(&g.v[row + x])^ = res
				} else {
					for xx in x ..< NX - 1 {
						idx := row + xx
						sum := g.v[idx - 1] + g.v[idx + 1] + g.v[idx - NX] + g.v[idx + NX]
						g.v[idx] = (g.v_tmp[idx] + alpha * sum) * inv_denom
					}
				}
			}
		}
		grid_enforce_bc(g)
	}
}

grid_compute_divergence :: proc "contextless" (g: ^MacGrid, inv_dx: f32) -> f32 {
	max_div: f32 = 0
	for y in 1 ..< NY - 1 {
		for x in 1 ..< NX - 1 {
			cidx := y * NX + x
			if g.ctype[cidx] != CELL_FLUID {
				g.div[cidx] = 0
				continue
			}
			u_r := g.u[y * (NX + 1) + (x + 1)]
			u_l := g.u[y * (NX + 1) + x]
			v_t := g.v[(y + 1) * NX + x]
			v_b := g.v[y * NX + x]
			d := (u_r - u_l + v_t - v_b) * inv_dx
			g.div[cidx] = d
			ad := d < 0 ? -d : d
			if ad > max_div { max_div = ad }
		}
	}
	return max_div
}

grid_project_pressure :: proc "contextless" (g: ^MacGrid, dx: f32, dt: f32, iters: int) {
	inv_dx := 1.0 / dx
	scale := dx * dx / dt

	_ = grid_compute_divergence(g, inv_dx)
	clear_f32_simd(&g.p[0], NCELLS4)

	// Red-Black SOR pressure Poisson solver with free-surface Dirichlet (p=0 in air)
	omega: f32 = 1.65
	for _ in 0 ..< iters {
		for color in 0 ..< 2 {
			for y in 1 ..< NY - 1 {
				for x := 1 + ((y + color) & 1); x < NX - 1; x += 2 {
					cidx := y * NX + x
					if g.ctype[cidx] != CELL_FLUID { continue }

					diag: f32 = 0
					sum_p: f32 = 0

					if g.ctype[cidx - 1] != CELL_SOLID {
						diag += 1.0
						if g.ctype[cidx - 1] == CELL_FLUID { sum_p += g.p[cidx - 1] }
					}
					if g.ctype[cidx + 1] != CELL_SOLID {
						diag += 1.0
						if g.ctype[cidx + 1] == CELL_FLUID { sum_p += g.p[cidx + 1] }
					}
					if g.ctype[cidx - NX] != CELL_SOLID {
						diag += 1.0
						if g.ctype[cidx - NX] == CELL_FLUID { sum_p += g.p[cidx - NX] }
					}
					if g.ctype[cidx + NX] != CELL_SOLID {
						diag += 1.0
						if g.ctype[cidx + NX] == CELL_FLUID { sum_p += g.p[cidx + NX] }
					}

					if diag > 0 {
						target := (sum_p - scale * g.div[cidx]) / diag
						g.p[cidx] = g.p[cidx] + omega * (target - g.p[cidx])
					}
				}
			}
		}
	}

	// Subtract pressure gradient from staggered velocities
	dt_inv_dx := dt * inv_dx
	for y in 1 ..< NY - 1 {
		for x in 1 ..< NX {
			cl := g.ctype[y * NX + (x - 1)]
			cr := g.ctype[y * NX + x]
			if cl == CELL_SOLID || cr == CELL_SOLID {
				g.u[y * (NX + 1) + x] = 0
			} else if cl == CELL_FLUID || cr == CELL_FLUID {
				pl := cl == CELL_FLUID ? g.p[y * NX + (x - 1)] : 0
				pr := cr == CELL_FLUID ? g.p[y * NX + x] : 0
				g.u[y * (NX + 1) + x] -= dt_inv_dx * (pr - pl)
			}
		}
	}
	for y in 1 ..< NY {
		for x in 1 ..< NX - 1 {
			cb := g.ctype[(y - 1) * NX + x]
			ct := g.ctype[y * NX + x]
			if cb == CELL_SOLID || ct == CELL_SOLID {
				g.v[y * NX + x] = 0
			} else if cb == CELL_FLUID || ct == CELL_FLUID {
				pb := cb == CELL_FLUID ? g.p[(y - 1) * NX + x] : 0
				pt := ct == CELL_FLUID ? g.p[y * NX + x] : 0
				g.v[y * NX + x] -= dt_inv_dx * (pt - pb)
			}
		}
	}
	grid_enforce_bc(g)
}
