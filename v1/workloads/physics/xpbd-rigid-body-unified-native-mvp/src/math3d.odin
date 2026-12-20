package main

import "core:math"
import "core:simd"

F32x4 :: #simd[4]f32

Vec3 :: [3]f32
Quat :: [4]f32 // x, y, z, w
Mat3 :: [9]f32

v3_dot :: proc "contextless" (a, b: Vec3) -> f32 {
	return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]
}

v3_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a[1]*b[2] - a[2]*b[1],
		a[2]*b[0] - a[0]*b[2],
		a[0]*b[1] - a[1]*b[0],
	}
}

v3_len_sq :: proc "contextless" (a: Vec3) -> f32 {
	return v3_dot(a, a)
}

v3_len :: proc "contextless" (a: Vec3) -> f32 {
	return math.sqrt(v3_len_sq(a))
}

v3_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l := v3_len(a)
	if l < 1e-8 {
		return Vec3{0, 1, 0}
	}
	inv := f32(1.0) / l
	return Vec3{a[0] * inv, a[1] * inv, a[2] * inv}
}

absf :: proc "contextless" (x: f32) -> f32 {
	return -x if x < 0 else x
}

minf :: proc "contextless" (a, b: f32) -> f32 {
	return a if a < b else b
}

maxf :: proc "contextless" (a, b: f32) -> f32 {
	return a if a > b else b
}

clampf :: proc "contextless" (v, lo, hi: f32) -> f32 {
	if v < lo { return lo }
	if v > hi { return hi }
	return v
}

quat_identity :: proc "contextless" () -> Quat {
	return Quat{0, 0, 0, 1}
}

quat_conj :: proc "contextless" (q: Quat) -> Quat {
	return Quat{-q[0], -q[1], -q[2], q[3]}
}

quat_mul :: proc "contextless" (a, b: Quat) -> Quat {
	return Quat{
		a[3]*b[0] + a[0]*b[3] + a[1]*b[2] - a[2]*b[1],
		a[3]*b[1] - a[0]*b[2] + a[1]*b[3] + a[2]*b[0],
		a[3]*b[2] + a[0]*b[1] - a[1]*b[0] + a[2]*b[3],
		a[3]*b[3] - a[0]*b[0] - a[1]*b[1] - a[2]*b[2],
	}
}

quat_norm :: proc "contextless" (q: Quat) -> Quat {
	l := math.sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3])
	if l < 1e-8 {
		return quat_identity()
	}
	inv := f32(1.0) / l
	return Quat{q[0] * inv, q[1] * inv, q[2] * inv, q[3] * inv}
}

quat_rotate_vec :: proc "contextless" (q: Quat, v: Vec3) -> Vec3 {
	qv := Vec3{q[0], q[1], q[2]}
	t := v3_cross(qv, v) * f32(2.0)
	return v + t * q[3] + v3_cross(qv, t)
}

quat_inv_rotate_vec :: proc "contextless" (q: Quat, v: Vec3) -> Vec3 {
	return quat_rotate_vec(quat_conj(q), v)
}

quat_to_mat3 :: proc "contextless" (q: Quat) -> Mat3 {
	xx, yy, zz := q[0]*q[0], q[1]*q[1], q[2]*q[2]
	xy, xz, yz := q[0]*q[1], q[0]*q[2], q[1]*q[2]
	wx, wy, wz := q[3]*q[0], q[3]*q[1], q[3]*q[2]
	return Mat3{
		1 - 2*(yy + zz), 2 * (xy - wz), 2 * (xz + wy),
		2 * (xy + wz), 1 - 2*(xx + zz), 2 * (yz - wx),
		2 * (xz - wy), 2 * (yz + wx), 1 - 2*(xx + yy),
	}
}

mat3_mul_vec :: proc "contextless" (m: Mat3, v: Vec3) -> Vec3 {
	return Vec3{
		m[0]*v[0] + m[1]*v[1] + m[2]*v[2],
		m[3]*v[0] + m[4]*v[1] + m[5]*v[2],
		m[6]*v[0] + m[7]*v[1] + m[8]*v[2],
	}
}

// SIMD128 AABB overlap test for 4 candidate bounding boxes simultaneously
aabb_overlap_4 :: proc "contextless" (
	a_min: Vec3, a_max: Vec3,
	b_min_x, b_min_y, b_min_z: F32x4,
	b_max_x, b_max_y, b_max_z: F32x4,
) -> [4]bool {
	ax0 := F32x4{a_min[0], a_min[0], a_min[0], a_min[0]}
	ay0 := F32x4{a_min[1], a_min[1], a_min[1], a_min[1]}
	az0 := F32x4{a_min[2], a_min[2], a_min[2], a_min[2]}
	ax1 := F32x4{a_max[0], a_max[0], a_max[0], a_max[0]}
	ay1 := F32x4{a_max[1], a_max[1], a_max[1], a_max[1]}
	az1 := F32x4{a_max[2], a_max[2], a_max[2], a_max[2]}

	ox := simd.lanes_le(ax0, b_max_x) & simd.lanes_ge(ax1, b_min_x)
	oy := simd.lanes_le(ay0, b_max_y) & simd.lanes_ge(ay1, b_min_y)
	oz := simd.lanes_le(az0, b_max_z) & simd.lanes_ge(az1, b_min_z)
	mask := ox & oy & oz
	arr := simd.to_array(mask)
	return [4]bool{arr[0] != 0, arr[1] != 0, arr[2] != 0, arr[3] != 0}
}
