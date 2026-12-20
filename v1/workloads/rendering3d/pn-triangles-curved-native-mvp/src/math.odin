package main

import "core:simd"

Vec3 :: [3]f32
F32x4 :: #simd[4]f32

abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	u := transmute(u32)x
	return transmute(f32)(u & 0x7FFFFFFF)
}

sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	i := transmute(u32)x
	y := transmute(f32)((i >> 1) + 0x1FC00000)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

clamp_f32 :: #force_inline proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

v3_add :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a[0] + b[0], a[1] + b[1], a[2] + b[2]}
}

v3_sub :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a[0] - b[0], a[1] - b[1], a[2] - b[2]}
}

v3_scale :: #force_inline proc "contextless" (a: Vec3, s: f32) -> Vec3 {
	return Vec3{a[0] * s, a[1] * s, a[2] * s}
}

v3_dot :: #force_inline proc "contextless" (a, b: Vec3) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

v3_cross :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

v3_len :: #force_inline proc "contextless" (a: Vec3) -> f32 {
	return sqrt_f32(v3_dot(a, a))
}

v3_norm :: #force_inline proc "contextless" (a: Vec3) -> Vec3 {
	l2 := v3_dot(a, a)
	if l2 <= 1e-20 do return Vec3{0.0, 1.0, 0.0}
	inv := 1.0 / sqrt_f32(l2)
	return Vec3{a[0] * inv, a[1] * inv, a[2] * inv}
}

v3_to_simd4 :: #force_inline proc "contextless" (v: Vec3) -> F32x4 {
	return F32x4{v[0], v[1], v[2], 0.0}
}

simd4_to_v3 :: #force_inline proc "contextless" (v: F32x4) -> Vec3 {
	a := simd.to_array(v)
	return Vec3{a[0], a[1], a[2]}
}

simd4_splat :: #force_inline proc "contextless" (s: f32) -> F32x4 {
	return F32x4{s, s, s, s}
}

simd4_norm3 :: #force_inline proc "contextless" (v: F32x4) -> F32x4 {
	a := simd.to_array(v)
	l2 := a[0] * a[0] + a[1] * a[1] + a[2] * a[2]
	if l2 <= 1e-20 do return F32x4{0.0, 1.0, 0.0, 0.0}
	inv := 1.0 / sqrt_f32(l2)
	return v * simd4_splat(inv)
}

mix64 :: #force_inline proc "contextless" (x_in: u64) -> u64 {
	x := x_in + 0x9e3779b97f4a7c15
	x = (x ~ (x >> 30)) * 0xbf58476d1ce4e5b9
	x = (x ~ (x >> 27)) * 0x94d049bb133111eb
	return x ~ (x >> 31)
}
