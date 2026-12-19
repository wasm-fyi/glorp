package main

import "core:simd"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32
U32x4 :: #simd[4]u32

NUM_PACKS :: 512 // 512 * 4 = 2048 4D homogeneous vertices

Mat4Col :: struct {
	c0: F32x4,
	c1: F32x4,
	c2: F32x4,
	c3: F32x4,
}

SoaVertices :: struct {
	x: [NUM_PACKS]F32x4,
	y: [NUM_PACKS]F32x4,
	z: [NUM_PACKS]F32x4,
	w: [NUM_PACKS]F32x4,
}

splat_lane :: proc "contextless" (v: F32x4, $lane: u32) -> F32x4 {
	return simd.swizzle(v, lane, lane, lane, lane)
}

mat4_mul_vec4_splat :: proc "contextless" (m: Mat4Col, v: F32x4) -> F32x4 {
	vx := splat_lane(v, 0)
	vy := splat_lane(v, 1)
	vz := splat_lane(v, 2)
	vw := splat_lane(v, 3)
	return m.c0 * vx + m.c1 * vy + m.c2 * vz + m.c3 * vw
}

mat4_mul :: proc "contextless" (a, b: Mat4Col) -> Mat4Col {
	return Mat4Col{
		c0 = mat4_mul_vec4_splat(a, b.c0),
		c1 = mat4_mul_vec4_splat(a, b.c1),
		c2 = mat4_mul_vec4_splat(a, b.c2),
		c3 = mat4_mul_vec4_splat(a, b.c3),
	}
}

make_perspective :: proc "contextless" (tan_half_fov, aspect, near, far: f32) -> Mat4Col {
	f := 1.0 / tan_half_fov
	inv_nf := 1.0 / (near - far)
	return Mat4Col{
		c0 = F32x4{f / aspect, 0.0, 0.0, 0.0},
		c1 = F32x4{0.0, f, 0.0, 0.0},
		c2 = F32x4{0.0, 0.0, (far + near) * inv_nf, -1.0},
		c3 = F32x4{0.0, 0.0, (2.0 * far * near) * inv_nf, 0.0},
	}
}

make_model_view :: proc "contextless" (cos_a, sin_a, tx, ty, tz, scale: f32) -> Mat4Col {
	return Mat4Col{
		c0 = F32x4{scale * cos_a, scale * sin_a, 0.0, 0.0},
		c1 = F32x4{-scale * sin_a, scale * cos_a * 0.8660254, scale * 0.5, 0.0},
		c2 = F32x4{scale * sin_a * 0.5, -scale * cos_a * 0.5, scale * 0.8660254, 0.0},
		c3 = F32x4{tx, ty, tz, 1.0},
	}
}

transform_batch_soa :: proc "contextless" (m: Mat4Col, src: ^SoaVertices, dst: ^SoaVertices, n_packs: int) {
	m00 := splat_lane(m.c0, 0); m01 := splat_lane(m.c1, 0); m02 := splat_lane(m.c2, 0); m03 := splat_lane(m.c3, 0)
	m10 := splat_lane(m.c0, 1); m11 := splat_lane(m.c1, 1); m12 := splat_lane(m.c2, 1); m13 := splat_lane(m.c3, 1)
	m20 := splat_lane(m.c0, 2); m21 := splat_lane(m.c1, 2); m22 := splat_lane(m.c2, 2); m23 := splat_lane(m.c3, 2)
	m30 := splat_lane(m.c0, 3); m31 := splat_lane(m.c1, 3); m32 := splat_lane(m.c2, 3); m33 := splat_lane(m.c3, 3)

	for i := 0; i < n_packs; i += 1 {
		vx := src.x[i]
		vy := src.y[i]
		vz := src.z[i]
		vw := src.w[i]

		dst.x[i] = m00 * vx + m01 * vy + m02 * vz + m03 * vw
		dst.y[i] = m10 * vx + m11 * vy + m12 * vz + m13 * vw
		dst.z[i] = m20 * vx + m21 * vy + m22 * vz + m23 * vw
		dst.w[i] = m30 * vx + m31 * vy + m32 * vz + m33 * vw
	}
}

quantize_and_clip_soa :: proc "contextless" (dst: ^SoaVertices, n_packs: int) -> (u64, u32) {
	half_w := F32x4{960.0, 960.0, 960.0, 960.0}
	half_h := F32x4{540.0, 540.0, 540.0, 540.0}
	z_scale := F32x4{65535.0, 65535.0, 65535.0, 65535.0}
	eps := F32x4{1e-5, 1e-5, 1e-5, 1e-5}
	one := F32x4{1.0, 1.0, 1.0, 1.0}

	acc: u64 = 14695981039346656037
	inside_count: u32 = 0

	for i := 0; i < n_packs; i += 1 {
		cx := dst.x[i]
		cy := dst.y[i]
		cz := dst.z[i]
		cw := dst.w[i]

		safe_w := simd.max(cw, eps)
		inv_w := one / safe_w

		ndc_x := cx * inv_w
		ndc_y := cy * inv_w
		ndc_z := cz * inv_w

		sx := simd.to_array(ndc_x * half_w + half_w)
		sy := simd.to_array(ndc_y * half_h + half_h)
		sz := simd.to_array(ndc_z * z_scale)
		ax := simd.to_array(cx)
		ay := simd.to_array(cy)
		aw := simd.to_array(cw)

		for lane := 0; lane < 4; lane += 1 {
			w := aw[lane]
			in_frustum := (w > 0.001) && (ax[lane] >= -w) && (ax[lane] <= w) && (ay[lane] >= -w) && (ay[lane] <= w)
			if in_frustum {
				inside_count += 1
			}
			// Saturating float-to-int conversions (nontrapping-fptoint)
			qx := u32(i32(sx[lane]))
			qy := u32(i32(sy[lane]))
			qz := u32(i32(sz[lane]))
			packed := (u64(qx) << 40) ~ (u64(qy) << 20) ~ u64(qz)
			acc = (acc ~ packed) * 1099511628211
		}
	}

	return acc, inside_count
}
