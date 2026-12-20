package main

import "core:simd"

// 4-wide SIMD trilinear sample of a cell-centered 3D scalar field at 4 backtraced positions (px, py, pz).
// Uses saturating float-to-int conversion (i32.trunc_sat_f32_s) for branchless index clamping.
@(require_results)
sample_trilinear_4 :: proc "contextless" (field: []f32, px, py, pz: F32x4) -> (val: F32x4, vmin: F32x4, vmax: F32x4) {
	v_lo := F32x4{0.0, 0.0, 0.0, 0.0}
	v_hx := F32x4{f32(NX) - 1.001, f32(NX) - 1.001, f32(NX) - 1.001, f32(NX) - 1.001}
	v_hy := F32x4{f32(NY) - 1.001, f32(NY) - 1.001, f32(NY) - 1.001, f32(NY) - 1.001}
	v_hz := F32x4{f32(NZ) - 1.001, f32(NZ) - 1.001, f32(NZ) - 1.001, f32(NZ) - 1.001}

	cx := simd.clamp(px, v_lo, v_hx)
	cy := simd.clamp(py, v_lo, v_hy)
	cz := simd.clamp(pz, v_lo, v_hz)

	// Convert clamped floats to integer cell base indices (emits saturating float-to-int!)
	ix_v := simd.to_array(I32x4(cx))
	iy_v := simd.to_array(I32x4(cy))
	iz_v := simd.to_array(I32x4(cz))

	fx := cx - F32x4{f32(ix_v[0]), f32(ix_v[1]), f32(ix_v[2]), f32(ix_v[3])}
	fy := cy - F32x4{f32(iy_v[0]), f32(iy_v[1]), f32(iy_v[2]), f32(iy_v[3])}
	fz := cz - F32x4{f32(iz_v[0]), f32(iz_v[1]), f32(iz_v[2]), f32(iz_v[3])}

	one := F32x4{1, 1, 1, 1}
	tx := one - fx
	ty := one - fy
	tz := one - fz

	// Gather 8 corners for each of the 4 lanes
	c000_a, c100_a, c010_a, c110_a: [4]f32
	c001_a, c101_a, c011_a, c111_a: [4]f32

	stride_y: i32 = NX
	stride_z: i32 = NX * NY

	#unroll for lane in 0..<4 {
		base := (iz_v[lane] * NY + iy_v[lane]) * NX + ix_v[lane]
		c000_a[lane] = field[base]
		c100_a[lane] = field[base + 1]
		c010_a[lane] = field[base + stride_y]
		c110_a[lane] = field[base + stride_y + 1]
		b1 := base + stride_z
		c001_a[lane] = field[b1]
		c101_a[lane] = field[b1 + 1]
		c011_a[lane] = field[b1 + stride_y]
		c111_a[lane] = field[b1 + stride_y + 1]
	}

	c000 := simd.from_array(c000_a)
	c100 := simd.from_array(c100_a)
	c010 := simd.from_array(c010_a)
	c110 := simd.from_array(c110_a)
	c001 := simd.from_array(c001_a)
	c101 := simd.from_array(c101_a)
	c011 := simd.from_array(c011_a)
	c111 := simd.from_array(c111_a)

	// 4-wide SIMD trilinear blend
	c00 := c000*tx + c100*fx
	c10 := c010*tx + c110*fx
	c01 := c001*tx + c101*fx
	c11 := c011*tx + c111*fx

	c0 := c00*ty + c10*fy
	c1 := c01*ty + c11*fy
	val = c0*tz + c1*fz

	// Local min/max stencil bounds for MacCormack overshoot clamping
	mn0 := simd.min(simd.min(c000, c100), simd.min(c010, c110))
	mn1 := simd.min(simd.min(c001, c101), simd.min(c011, c111))
	vmin = simd.min(mn0, mn1)

	mx0 := simd.max(simd.max(c000, c100), simd.max(c010, c110))
	mx1 := simd.max(simd.max(c001, c101), simd.max(c011, c111))
	vmax = simd.max(mx0, mx1)
	return
}

// Semi-Lagrangian scalar advection pass (forward or reverse dt) in 4-wide SIMD
advect_scalar_sl_simd :: proc "contextless" (g: ^SmokeGrid, src, dst: []f32, dt: f32) {
	v_dt := F32x4{dt, dt, dt, dt}
	v_lane := F32x4{0, 1, 2, 3}

	for z: i32 = 0; z < NZ; z += 1 {
		vz := F32x4{f32(z), f32(z), f32(z), f32(z)}
		for y: i32 = 0; y < NY; y += 1 {
			vy := F32x4{f32(y), f32(y), f32(y), f32(y)}
			row := cell_idx(0, y, z)
			for x: i32 = 0; x < NX; x += 4 {
				vx := F32x4{f32(x), f32(x), f32(x), f32(x)} + v_lane
				u := load_f4(g.uc[:], row + x)
				v := load_f4(g.vc[:], row + x)
				w := load_f4(g.wc[:], row + x)

				px := vx - v_dt * u
				py := vy - v_dt * v
				pz := vz - v_dt * w

				val, _, _ := sample_trilinear_4(src, px, py, pz)
				store_f4(dst, row + x, val)
			}
		}
	}
}

// Second-order MacCormack (BFECC) advection with local min/max extrema clamping for sharp smoke billows
advect_density_maccormack_simd :: proc "contextless" (g: ^SmokeGrid, dt: f32) {
	// Step 1: Forward semi-Lagrangian predictor: phi_hat = SL(phi, +dt)
	advect_scalar_sl_simd(g, g.density[:], g.density_tmp[:], dt)
	// Step 2: Reverse semi-Lagrangian error estimate: phi_rev = SL(phi_hat, -dt)
	advect_scalar_sl_simd(g, g.density_tmp[:], g.density_rev[:], -dt)

	// Step 3: Corrected update phi_new = clamp(phi_hat + 0.5*(phi - phi_rev), local_min, local_max)
	v_dt := F32x4{dt, dt, dt, dt}
	v_half := F32x4{0.5, 0.5, 0.5, 0.5}
	v_lane := F32x4{0, 1, 2, 3}
	v_zero := F32x4{0, 0, 0, 0}

	for z: i32 = 0; z < NZ; z += 1 {
		vz := F32x4{f32(z), f32(z), f32(z), f32(z)}
		for y: i32 = 0; y < NY; y += 1 {
			vy := F32x4{f32(y), f32(y), f32(y), f32(y)}
			row := cell_idx(0, y, z)
			for x: i32 = 0; x < NX; x += 4 {
				vx := F32x4{f32(x), f32(x), f32(x), f32(x)} + v_lane
				px := vx - v_dt * load_f4(g.uc[:], row + x)
				py := vy - v_dt * load_f4(g.vc[:], row + x)
				pz := vz - v_dt * load_f4(g.wc[:], row + x)

				_, vmin, vmax := sample_trilinear_4(g.density[:], px, py, pz)
				phi     := load_f4(g.density[:], row + x)
				phi_hat := load_f4(g.density_tmp[:], row + x)
				phi_rev := load_f4(g.density_rev[:], row + x)

				corrected := phi_hat + v_half * (phi - phi_rev)
				clamped := simd.max(v_zero, simd.clamp(corrected, vmin, vmax))

				// Zero out smoke inside solid obstacles
				ca := simd.to_array(clamped)
				for lane: i32 = 0; lane < 4; lane += 1 {
					if g.solid[row + x + lane] != 0 {
						ca[lane] = 0.0
					}
					g.density_tmp[row + x + lane] = ca[lane]
				}
			}
		}
	}

	// Copy updated density back
	for i: i32 = 0; i < NCELLS; i += 4 {
		store_f4(g.density[:], i, load_f4(g.density_tmp[:], i))
	}
}

// Generic scalar trilinear sampler for staggered MAC velocity grids (dim_x x dim_y x dim_z)
@(require_results)
sample_face_scalar :: proc "contextless" (field: []f32, dx, dy, dz: i32, px, py, pz: f32) -> f32 {
	cx := clamp_f32(px, 0.0, f32(dx) - 1.001)
	cy := clamp_f32(py, 0.0, f32(dy) - 1.001)
	cz := clamp_f32(pz, 0.0, f32(dz) - 1.001)

	ix := i32(cx)
	iy := i32(cy)
	iz := i32(cz)
	fx := cx - f32(ix)
	fy := cy - f32(iy)
	fz := cz - f32(iz)
	tx := 1.0 - fx
	ty := 1.0 - fy
	tz := 1.0 - fz

	sy := dx
	sz := dx * dy
	b0 := (iz * dy + iy) * dx + ix
	b1 := b0 + sz

	c00 := field[b0]*tx      + field[b0 + 1]*fx
	c10 := field[b0 + sy]*tx + field[b0 + sy + 1]*fx
	c01 := field[b1]*tx      + field[b1 + 1]*fx
	c11 := field[b1 + sy]*tx + field[b1 + sy + 1]*fx

	c0 := c00*ty + c10*fy
	c1 := c01*ty + c11*fy
	return c0*tz + c1*fz
}

// Semi-Lagrangian advection of staggered MAC velocities (u, v, w) using midpoint RK2 backtrace
advect_mac_velocity :: proc "contextless" (g: ^SmokeGrid, dt: f32) {
	half_dt := 0.5 * dt

	// 1. Advect u-faces: interior x in [1..NX-1], y in [0..NY-1], z in [0..NZ-1]
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			for x: i32 = 1; x < NX; x += 1 {
				ui := u_idx(x, y, z)
				u0 := g.u[ui]
				// Average surrounding v and w faces to the u-face location (x, y+0.5, z+0.5)
				v0 := 0.25 * (g.v[v_idx(x - 1, y, z)] + g.v[v_idx(x, y, z)] +
				              g.v[v_idx(x - 1, y + 1, z)] + g.v[v_idx(x, y + 1, z)])
				w0 := 0.25 * (g.w[w_idx(x - 1, y, z)] + g.w[w_idx(x, y, z)] +
				              g.w[w_idx(x - 1, y, z + 1)] + g.w[w_idx(x, y, z + 1)])

				// RK2 midpoint backtrace
				mx := f32(x) - half_dt * u0
				my := f32(y) - half_dt * v0
				mz := f32(z) - half_dt * w0
				um := sample_face_scalar(g.u[:], NX + 1, NY, NZ, mx, my, mz)
				vm := sample_face_scalar(g.v[:], NX, NY + 1, NZ, mx - 0.5, my + 0.5, mz)
				wm := sample_face_scalar(g.w[:], NX, NY, NZ + 1, mx - 0.5, my, mz + 0.5)

				g.u_tmp[ui] = sample_face_scalar(g.u[:], NX + 1, NY, NZ,
					f32(x) - dt*um, f32(y) - dt*vm, f32(z) - dt*wm)
			}
		}
	}

	// 2. Advect v-faces: x in [0..NX-1], interior y in [1..NY-1], z in [0..NZ-1]
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 1; y < NY; y += 1 {
			for x: i32 = 0; x < NX; x += 1 {
				vi := v_idx(x, y, z)
				v0 := g.v[vi]
				u0 := 0.25 * (g.u[u_idx(x, y - 1, z)] + g.u[u_idx(x + 1, y - 1, z)] +
				              g.u[u_idx(x, y, z)]     + g.u[u_idx(x + 1, y, z)])
				w0 := 0.25 * (g.w[w_idx(x, y - 1, z)] + g.w[w_idx(x, y - 1, z + 1)] +
				              g.w[w_idx(x, y, z)]     + g.w[w_idx(x, y, z + 1)])

				mx := f32(x) - half_dt * u0
				my := f32(y) - half_dt * v0
				mz := f32(z) - half_dt * w0
				um := sample_face_scalar(g.u[:], NX + 1, NY, NZ, mx + 0.5, my - 0.5, mz)
				vm := sample_face_scalar(g.v[:], NX, NY + 1, NZ, mx, my, mz)
				wm := sample_face_scalar(g.w[:], NX, NY, NZ + 1, mx, my - 0.5, mz + 0.5)

				g.v_tmp[vi] = sample_face_scalar(g.v[:], NX, NY + 1, NZ,
					f32(x) - dt*um, f32(y) - dt*vm, f32(z) - dt*wm)
			}
		}
	}

	// 3. Advect w-faces: x in [0..NX-1], y in [0..NY-1], interior z in [1..NZ-1]
	for z: i32 = 1; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			for x: i32 = 0; x < NX; x += 1 {
				wi := w_idx(x, y, z)
				w0 := g.w[wi]
				u0 := 0.25 * (g.u[u_idx(x, y, z - 1)] + g.u[u_idx(x + 1, y, z - 1)] +
				              g.u[u_idx(x, y, z)]     + g.u[u_idx(x + 1, y, z)])
				v0 := 0.25 * (g.v[v_idx(x, y, z - 1)] + g.v[v_idx(x, y + 1, z - 1)] +
				              g.v[v_idx(x, y, z)]     + g.v[v_idx(x, y + 1, z)])

				mx := f32(x) - half_dt * u0
				my := f32(y) - half_dt * v0
				mz := f32(z) - half_dt * w0
				um := sample_face_scalar(g.u[:], NX + 1, NY, NZ, mx + 0.5, my, mz - 0.5)
				vm := sample_face_scalar(g.v[:], NX, NY + 1, NZ, mx, my + 0.5, mz - 0.5)
				wm := sample_face_scalar(g.w[:], NX, NY, NZ + 1, mx, my, mz)

				g.w_tmp[wi] = sample_face_scalar(g.w[:], NX, NY, NZ + 1,
					f32(x) - dt*um, f32(y) - dt*vm, f32(z) - dt*wm)
			}
		}
	}

	// Commit advected velocities
	for i: i32 = 0; i < NU; i += 1 { g.u[i] = g.u_tmp[i] }
	for i: i32 = 0; i < NV; i += 4 { store_f4(g.v[:], i, load_f4(g.v_tmp[:], i)) }
	for i: i32 = 0; i < NW; i += 4 { store_f4(g.w[:], i, load_f4(g.w_tmp[:], i)) }
}
