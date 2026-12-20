package main

import "base:intrinsics"
import "core:simd"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

// 3D MAC Grid dimensions (NX multiple of 4 for clean 4-wide SIMD along X)
NX :: 24
NY :: 32
NZ :: 24
NCELLS :: NX * NY * NZ // 18,432 cells

// Staggered velocity face grid counts:
// u: (NX+1) x NY x NZ
// v: NX x (NY+1) x NZ
// w: NX x NY x (NZ+1)
NU :: (NX + 1) * NY * NZ
NV :: NX * (NY + 1) * NZ
NW :: NX * NY * (NZ + 1)

SmokeGrid :: struct {
	// Staggered MAC velocities (primary and scratch)
	u:     [NU]f32,
	v:     [NV]f32,
	w:     [NW]f32,
	u_tmp: [NU]f32,
	v_tmp: [NV]f32,
	w_tmp: [NW]f32,

	// Cell-centered scalar fields + MacCormack scratch buffers
	density:     [NCELLS]f32,
	density_tmp: [NCELLS]f32,
	density_rev: [NCELLS]f32,
	temp:        [NCELLS]f32,
	temp_tmp:    [NCELLS]f32,

	// Pressure projection fields
	pressure:    [NCELLS]f32,
	divergence:  [NCELLS]f32,

	// Cell-centered velocity & vorticity confinement scratch
	uc:       [NCELLS]f32,
	vc:       [NCELLS]f32,
	wc:       [NCELLS]f32,
	curl_x:   [NCELLS]f32,
	curl_y:   [NCELLS]f32,
	curl_z:   [NCELLS]f32,
	curl_mag: [NCELLS]f32,

	// Solid obstacle mask (1 = solid, 0 = fluid)
	solid: [NCELLS]u8,
}

@(require_results)
cell_idx :: #force_inline proc "contextless" (x, y, z: i32) -> i32 {
	return (z * NY + y) * NX + x
}

@(require_results)
u_idx :: #force_inline proc "contextless" (x, y, z: i32) -> i32 {
	return (z * NY + y) * (NX + 1) + x
}

@(require_results)
v_idx :: #force_inline proc "contextless" (x, y, z: i32) -> i32 {
	return (z * (NY + 1) + y) * NX + x
}

@(require_results)
w_idx :: #force_inline proc "contextless" (x, y, z: i32) -> i32 {
	return (z * NY + y) * NX + x
}

@(require_results)
load_f4 :: #force_inline proc "contextless" (arr: []f32, offset: i32) -> F32x4 {
	return F32x4{arr[offset], arr[offset + 1], arr[offset + 2], arr[offset + 3]}
}

store_f4 :: #force_inline proc "contextless" (arr: []f32, offset: i32, v: F32x4) {
	a := simd.to_array(v)
	arr[offset + 0] = a[0]
	arr[offset + 1] = a[1]
	arr[offset + 2] = a[2]
	arr[offset + 3] = a[3]
}

@(require_results)
sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	return intrinsics.sqrt(x)
}

@(require_results)
abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

@(require_results)
clamp_f32 :: #force_inline proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo { return lo }
	if x > hi { return hi }
	return x
}

// Reset all MAC velocity, scalar, and pressure fields to clean quiescent initial state
reset_grid :: proc "contextless" (g: ^SmokeGrid) {
	zero := F32x4{0, 0, 0, 0}
	for i: i32 = 0; i < NCELLS; i += 4 {
		store_f4(g.density[:], i, zero)
		store_f4(g.density_tmp[:], i, zero)
		store_f4(g.density_rev[:], i, zero)
		store_f4(g.temp[:], i, zero)
		store_f4(g.temp_tmp[:], i, zero)
		store_f4(g.pressure[:], i, zero)
		store_f4(g.divergence[:], i, zero)
		store_f4(g.uc[:], i, zero)
		store_f4(g.vc[:], i, zero)
		store_f4(g.wc[:], i, zero)
		store_f4(g.curl_x[:], i, zero)
		store_f4(g.curl_y[:], i, zero)
		store_f4(g.curl_z[:], i, zero)
		store_f4(g.curl_mag[:], i, zero)
		g.solid[i + 0] = 0
		g.solid[i + 1] = 0
		g.solid[i + 2] = 0
		g.solid[i + 3] = 0
	}
	for i: i32 = 0; i < NU; i += 1 {
		g.u[i] = 0.0
		g.u_tmp[i] = 0.0
	}
	for i: i32 = 0; i < NV; i += 4 {
		store_f4(g.v[:], i, zero)
		store_f4(g.v_tmp[:], i, zero)
	}
	for i: i32 = 0; i < NW; i += 4 {
		store_f4(g.w[:], i, zero)
		store_f4(g.w_tmp[:], i, zero)
	}
}

// Rasterize solid obstacles suspended inside the 3D smoke chamber
// mode 0: Suspended sphere deflector above main plume + asymmetric fin
// mode 1: Dual tilted louver baffles forcing vortex-shedding plume split
build_obstacles :: proc "contextless" (g: ^SmokeGrid, mode: i32) -> i32 {
	solid_count: i32 = 0
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			for x: i32 = 0; x < NX; x += 1 {
				idx := cell_idx(x, y, z)
				is_solid := false
				if mode == 0 {
					// Elevated spherical deflector centered at (12.0, 15.0, 12.0), radius 3.4
					dx := f32(x) - 11.5
					dy := f32(y) - 14.5
					dz := f32(z) - 11.5
					if dx*dx + dy*dy + dz*dz <= 11.56 {
						is_solid = true
					}
					// Asymmetric side spoiler plate at y in [9..11], x in [15..18]
					if x >= 15 && x <= 18 && y >= 9 && y <= 10 && z >= 9 && z <= 14 {
						is_solid = true
					}
				} else {
					// Louver baffle 1 (tilted plate)
					if x >= 6 && x <= 11 && z >= 7 && z <= 16 {
						y_target := 11 + (x - 6) / 2
						if y == y_target || y == y_target + 1 {
							is_solid = true
						}
					}
					// Louver baffle 2 (opposing tilted plate higher up)
					if x >= 12 && x <= 17 && z >= 7 && z <= 16 {
						y_target := 19 - (x - 12) / 2
						if y == y_target || y == y_target + 1 {
							is_solid = true
						}
					}
				}
				if is_solid {
					g.solid[idx] = 1
					solid_count += 1
				} else {
					g.solid[idx] = 0
				}
			}
		}
	}
	return solid_count
}
