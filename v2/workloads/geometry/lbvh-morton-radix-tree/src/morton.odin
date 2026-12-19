package main

import "core:simd"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32

MAX_TRIS :: 2048
MAX_NODES :: 2 * MAX_TRIS - 1

AABB :: struct {
	bmin: F32x4,
	bmax: F32x4,
}

Triangle :: struct {
	v0: F32x4,
	v1: F32x4,
	v2: F32x4,
}

MortonEntry :: struct {
	code:     u32,
	prim_idx: u32,
}

aabb_empty :: proc "contextless" () -> AABB {
	inf_pos := F32x4{1e30, 1e30, 1e30, 0.0}
	inf_neg := F32x4{-1e30, -1e30, -1e30, 0.0}
	return AABB{bmin = inf_pos, bmax = inf_neg}
}

aabb_union :: proc "contextless" (a, b: AABB) -> AABB {
	return AABB{
		bmin = simd.min(a.bmin, b.bmin),
		bmax = simd.max(a.bmax, b.bmax),
	}
}

tri_aabb :: proc "contextless" (t: Triangle) -> AABB {
	mn := simd.min(t.v0, simd.min(t.v1, t.v2))
	mx := simd.max(t.v0, simd.max(t.v1, t.v2))
	return AABB{bmin = mn, bmax = mx}
}

tri_centroid :: proc "contextless" (t: Triangle) -> F32x4 {
	third := F32x4{1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0, 0.0}
	return (t.v0 + t.v1 + t.v2) * third
}

// Expands a 10-bit integer into 30 bits by inserting 2 zeros after each bit.
expand_bits_10 :: proc "contextless" (v_in: u32) -> u32 {
	v := v_in & 0x3FF
	v = (v * 0x00010001) & 0xFF0000FF
	v = (v * 0x00000101) & 0x0F00F00F
	v = (v * 0x00000011) & 0xC30C30C3
	v = (v * 0x00000005) & 0x49249249
	return v
}

morton_3d :: proc "contextless" (x, y, z: u32) -> u32 {
	return (expand_bits_10(x) << 2) | (expand_bits_10(y) << 1) | expand_bits_10(z)
}

compute_morton_codes :: proc "contextless" (
	tris: []Triangle,
	prim_aabbs: []AABB,
	entries: []MortonEntry,
) -> AABB {
	n := len(tris)
	centroid_bounds := aabb_empty()
	for i in 0 ..< n {
		pa := tri_aabb(tris[i])
		prim_aabbs[i] = pa
		c := (pa.bmin + pa.bmax) * F32x4{0.5, 0.5, 0.5, 0.0}
		centroid_bounds.bmin = simd.min(centroid_bounds.bmin, c)
		centroid_bounds.bmax = simd.max(centroid_bounds.bmax, c)
	}

	ext_arr := simd.to_array(centroid_bounds.bmax - centroid_bounds.bmin)
	inv_x := ext_arr[0] > 1e-8 ? (1023.0 / ext_arr[0]) : 0.0
	inv_y := ext_arr[1] > 1e-8 ? (1023.0 / ext_arr[1]) : 0.0
	inv_z := ext_arr[2] > 1e-8 ? (1023.0 / ext_arr[2]) : 0.0
	inv_scale := F32x4{inv_x, inv_y, inv_z, 0.0}
	zero4 := F32x4{0.0, 0.0, 0.0, 0.0}
	max1023 := F32x4{1023.0, 1023.0, 1023.0, 0.0}

	for i in 0 ..< n {
		c := tri_centroid(tris[i])
		scaled := (c - centroid_bounds.bmin) * inv_scale
		clamped := simd.min(simd.max(scaled, zero4), max1023)
		// Saturating float-to-int SIMD conversion
		q := simd.to_array(cast(I32x4)clamped)
		qx := u32(clamp(q[0], 0, 1023))
		qy := u32(clamp(q[1], 0, 1023))
		qz := u32(clamp(q[2], 0, 1023))
		entries[i] = MortonEntry{
			code     = morton_3d(qx, qy, qz),
			prim_idx = u32(i),
		}
	}

	return centroid_bounds
}
