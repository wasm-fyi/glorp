package main

import "core:simd"

// Enforce zero normal velocity on outer chamber walls and immersed solid obstacle faces
enforce_solid_bc :: proc "contextless" (g: ^SmokeGrid) {
	// Outer X walls (u=0 at x=0 and x=NX)
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			g.u[u_idx(0, y, z)]  = 0.0
			g.u[u_idx(NX, y, z)] = 0.0
		}
	}
	// Outer Y walls (floor closed v=0 at y=0, ceiling open-top outflow or closed)
	for z: i32 = 0; z < NZ; z += 1 {
		for x: i32 = 0; x < NX; x += 1 {
			g.v[v_idx(x, 0, z)]  = 0.0
			g.v[v_idx(x, NY, z)] = 0.0
		}
	}
	// Outer Z walls (w=0 at z=0 and z=NZ)
	for y: i32 = 0; y < NY; y += 1 {
		for x: i32 = 0; x < NX; x += 1 {
			g.w[w_idx(x, y, 0)]  = 0.0
			g.w[w_idx(x, y, NZ)] = 0.0
		}
	}

	// Immersed solid obstacle faces
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			for x: i32 = 0; x < NX; x += 1 {
				if g.solid[cell_idx(x, y, z)] != 0 {
					g.u[u_idx(x, y, z)]     = 0.0
					g.u[u_idx(x + 1, y, z)] = 0.0
					g.v[v_idx(x, y, z)]     = 0.0
					g.v[v_idx(x, y + 1, z)] = 0.0
					g.w[w_idx(x, y, z)]     = 0.0
					g.w[w_idx(x, y, z + 1)] = 0.0
				}
			}
		}
	}
}

// Compute 3D MAC velocity divergence in 4-wide SIMD:
// div[x,y,z] = (u[x+1] - u[x]) + (v[y+1] - v[y]) + (w[z+1] - w[z])
compute_divergence_simd :: proc "contextless" (g: ^SmokeGrid) {
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			c_row := cell_idx(0, y, z)
			u_row := u_idx(0, y, z)
			v_lo  := v_idx(0, y, z)
			v_hi  := v_idx(0, y + 1, z)
			w_lo  := w_idx(0, y, z)
			w_hi  := w_idx(0, y, z + 1)

			for x: i32 = 0; x < NX; x += 4 {
				du := load_f4(g.u[:], u_row + x + 1) - load_f4(g.u[:], u_row + x)
				dv := load_f4(g.v[:], v_hi + x)      - load_f4(g.v[:], v_lo + x)
				dw := load_f4(g.w[:], w_hi + x)      - load_f4(g.w[:], w_lo + x)
				store_f4(g.divergence[:], c_row + x, du + dv + dw)
			}
		}
	}
}

// Incompressible pressure projection using 3D Red-Black Gauss-Seidel SOR.
// Honors Neumann solid-wall neighbor counts so flow deflects cleanly around immersed obstacles.
project_incompressible_rb_sor :: proc "contextless" (g: ^SmokeGrid, omega: f32, iters: i32) {
	enforce_solid_bc(g)
	compute_divergence_simd(g)

	// Warm-start pressure with damped previous solution for faster convergence
	v_damp := F32x4{0.6, 0.6, 0.6, 0.6}
	for i: i32 = 0; i < NCELLS; i += 4 {
		store_f4(g.pressure[:], i, load_f4(g.pressure[:], i) * v_damp)
	}

	stride_y: i32 = NX
	stride_z: i32 = NX * NY

	for _ in 0..<iters {
		// Red-Black checkerboard sweep: color 0 (even x+y+z) then color 1 (odd x+y+z)
		for color: i32 = 0; color < 2; color += 1 {
			for z: i32 = 0; z < NZ; z += 1 {
				for y: i32 = 0; y < NY; y += 1 {
					x_start := (y + z + color) & 1
					row := cell_idx(0, y, z)
					for x := x_start; x < NX; x += 2 {
						idx := row + x
						if g.solid[idx] != 0 {
							g.pressure[idx] = 0.0
							continue
						}

						p_sum: f32 = 0.0
						n_open: f32 = 0.0

						if x > 0 && g.solid[idx - 1] == 0 {
							p_sum += g.pressure[idx - 1]
							n_open += 1.0
						}
						if x < NX - 1 && g.solid[idx + 1] == 0 {
							p_sum += g.pressure[idx + 1]
							n_open += 1.0
						}
						if y > 0 && g.solid[idx - stride_y] == 0 {
							p_sum += g.pressure[idx - stride_y]
							n_open += 1.0
						}
						if y < NY - 1 && g.solid[idx + stride_y] == 0 {
							p_sum += g.pressure[idx + stride_y]
							n_open += 1.0
						}
						if z > 0 && g.solid[idx - stride_z] == 0 {
							p_sum += g.pressure[idx - stride_z]
							n_open += 1.0
						}
						if z < NZ - 1 && g.solid[idx + stride_z] == 0 {
							p_sum += g.pressure[idx + stride_z]
							n_open += 1.0
						}

						if n_open > 0.0 {
							p_gs := (p_sum - g.divergence[idx]) / n_open
							p_old := g.pressure[idx]
							g.pressure[idx] = p_old + omega * (p_gs - p_old)
						}
					}
				}
			}
		}
	}

	// Subtract pressure gradient grad(p) from staggered MAC faces in 4-wide SIMD
	// 1. u faces (x in 1..NX-1)
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			c_row := cell_idx(0, y, z)
			u_row := u_idx(0, y, z)
			// Interior 4-wide chunks: x = 1, 5, 9, 13, 17, 21 (covers 1..24? 21..24 -> x=21..23 is 3 items, so stop at x<=NX-4)
			for x: i32 = 1; x <= NX - 4; x += 4 {
				dp := load_f4(g.pressure[:], c_row + x) - load_f4(g.pressure[:], c_row + x - 1)
				store_f4(g.u[:], u_row + x, load_f4(g.u[:], u_row + x) - dp)
			}
			for x: i32 = NX - 3; x < NX; x += 1 {
				g.u[u_row + x] -= g.pressure[c_row + x] - g.pressure[c_row + x - 1]
			}
		}
	}

	// 2. v faces (y in 1..NY-1)
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 1; y < NY; y += 1 {
			c_lo  := cell_idx(0, y - 1, z)
			c_hi  := cell_idx(0, y, z)
			v_row := v_idx(0, y, z)
			for x: i32 = 0; x < NX; x += 4 {
				dp := load_f4(g.pressure[:], c_hi + x) - load_f4(g.pressure[:], c_lo + x)
				store_f4(g.v[:], v_row + x, load_f4(g.v[:], v_row + x) - dp)
			}
		}
	}

	// 3. w faces (z in 1..NZ-1)
	for z: i32 = 1; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			c_lo  := cell_idx(0, y, z - 1)
			c_hi  := cell_idx(0, y, z)
			w_row := w_idx(0, y, z)
			for x: i32 = 0; x < NX; x += 4 {
				dp := load_f4(g.pressure[:], c_hi + x) - load_f4(g.pressure[:], c_lo + x)
				store_f4(g.w[:], w_row + x, load_f4(g.w[:], w_row + x) - dp)
			}
		}
	}

	enforce_solid_bc(g)
}
