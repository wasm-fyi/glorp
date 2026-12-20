package main

import "core:simd"

PI :: f32(3.14159265358979323846)
TWO_PI :: f32(6.28318530717958647692)
HALF_PI :: f32(1.57079632679489661923)
INV_PI :: f32(0.31830988618379067154)

Vec3 :: [3]f32
F32x4 :: #simd[4]f32

ONB :: struct {
	t: Vec3,
	b: Vec3,
	n: Vec3,
}

Pcg32 :: struct {
	state: u64,
	inc:   u64,
}

f32_to_bits :: #force_inline proc "contextless" (f: f32) -> u32 {
	return transmute(u32)f
}

bits_to_f32 :: #force_inline proc "contextless" (u: u32) -> f32 {
	return transmute(f32)u
}

canonical_f32_bits :: #force_inline proc "contextless" (f: f32) -> u32 {
	c := f + 0.0
	return transmute(u32)c
}

abs_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return bits_to_f32(f32_to_bits(x) & 0x7FFFFFFF)
}

min_f32 :: #force_inline proc "contextless" (a, b: f32) -> f32 {
	return a < b ? a : b
}

max_f32 :: #force_inline proc "contextless" (a, b: f32) -> f32 {
	return a > b ? a : b
}

clamp_f32 :: #force_inline proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

// Pure deterministic IEEE-754 f32 sqrt (zero libm imports)
sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	i := f32_to_bits(x)
	y := bits_to_f32((i >> 1) + 0x1FC00000)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

sin_f32 :: proc "contextless" (x: f32) -> f32 {
	k := i32(x / TWO_PI)
	r := x - f32(k) * TWO_PI
	if r > PI do r -= TWO_PI
	if r < -PI do r += TWO_PI
	if r > HALF_PI do r = PI - r
	if r < -HALF_PI do r = -PI - r
	r2 := r * r
	return r * (1.0 + r2 * (-0.16666667 + r2 * (0.008333331 + r2 * (-0.000198409))))
}

cos_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	return sin_f32(x + HALF_PI)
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

v3_len_sq :: #force_inline proc "contextless" (v: Vec3) -> f32 {
	return v[0] * v[0] + v[1] * v[1] + v[2] * v[2]
}

v3_len :: #force_inline proc "contextless" (v: Vec3) -> f32 {
	return sqrt_f32(v3_len_sq(v))
}

v3_norm :: #force_inline proc "contextless" (v: Vec3) -> Vec3 {
	l2 := v3_len_sq(v)
	if l2 <= 1e-12 do return Vec3{0, 1, 0}
	inv := 1.0 / sqrt_f32(l2)
	return v * inv
}

v3_min :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{min_f32(a[0], b[0]), min_f32(a[1], b[1]), min_f32(a[2], b[2])}
}

v3_max :: #force_inline proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{max_f32(a[0], b[0]), max_f32(a[1], b[1]), max_f32(a[2], b[2])}
}

v3_max_comp :: #force_inline proc "contextless" (v: Vec3) -> f32 {
	return max_f32(v[0], max_f32(v[1], v[2]))
}

v3_reflect :: #force_inline proc "contextless" (v, n: Vec3) -> Vec3 {
	return v - n * (2.0 * v3_dot(v, n))
}

// Duff et al. (2017) branchless orthonormal basis from unit normal n
onb_from_normal :: #force_inline proc "contextless" (n: Vec3) -> ONB {
	sgn: f32 = n[2] >= 0.0 ? 1.0 : -1.0
	a := -1.0 / (sgn + n[2])
	b := n[0] * n[1] * a
	t := Vec3{1.0 + sgn * n[0] * n[0] * a, sgn * b, -sgn * n[0]}
	bt := Vec3{b, sgn + n[1] * n[1] * a, -n[1]}
	return ONB{t = t, b = bt, n = n}
}

onb_to_world :: #force_inline proc "contextless" (o: ONB, local: Vec3) -> Vec3 {
	return o.t * local[0] + o.b * local[1] + o.n * local[2]
}

onb_to_local :: #force_inline proc "contextless" (o: ONB, world: Vec3) -> Vec3 {
	return Vec3{v3_dot(world, o.t), v3_dot(world, o.b), v3_dot(world, o.n)}
}

// Veach Multiple Importance Sampling (MIS) Balance Heuristic: w(a, b) = a / (a + b)
mis_balance :: #force_inline proc "contextless" (pdf_a, pdf_b: f32) -> f32 {
	denom := pdf_a + pdf_b
	if denom <= 1e-12 do return 0.0
	return pdf_a / denom
}

// Veach Power Heuristic (beta = 2): w(a, b) = a^2 / (a^2 + b^2)
mis_power :: #force_inline proc "contextless" (pdf_a, pdf_b: f32) -> f32 {
	a2 := pdf_a * pdf_a
	b2 := pdf_b * pdf_b
	denom := a2 + b2
	if denom <= 1e-18 do return 0.0
	return a2 / denom
}

// PCG32 deterministic per-pixel PRNG
pcg_seed :: #force_inline proc "contextless" (seed, seq: u64) -> Pcg32 {
	rng := Pcg32{state = 0, inc = (seq << 1) | 1}
	_ = pcg_u32(&rng)
	rng.state += seed
	_ = pcg_u32(&rng)
	return rng
}

pcg_u32 :: #force_inline proc "contextless" (rng: ^Pcg32) -> u32 {
	old := rng.state
	rng.state = old * 6364136223846793005 + rng.inc
	xorshifted := u32(((old >> 18) ~ old) >> 27)
	rot := u32(old >> 59)
	return (xorshifted >> rot) | (xorshifted << ((-rot) & 31))
}

pcg_f32 :: #force_inline proc "contextless" (rng: ^Pcg32) -> f32 {
	// Uniform [0, 1) with 24-bit mantissa precision
	return f32(pcg_u32(rng) >> 8) * (1.0 / 16777216.0)
}

// SIMD128 4-lane ACES Filmic tone mapping + gamma sqrt + clamping
simd_aces_tonemap_4 :: proc "contextless" (v: F32x4) -> F32x4 {
	zero := F32x4{0.0, 0.0, 0.0, 0.0}
	one := F32x4{1.0, 1.0, 1.0, 1.0}
	a := F32x4{2.51, 2.51, 2.51, 2.51}
	b := F32x4{0.03, 0.03, 0.03, 0.03}
	c := F32x4{2.43, 2.43, 2.43, 2.43}
	d := F32x4{0.59, 0.59, 0.59, 0.59}
	e := F32x4{0.14, 0.14, 0.14, 0.14}

	x := simd.max(v, zero)
	num := x * (a * x + b)
	den := x * (c * x + d) + e
	mapped := simd.clamp(num / den, zero, one)
	return simd.sqrt(mapped)
}

mix64 :: #force_inline proc "contextless" (x_in: u64) -> u64 {
	x := x_in + 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}
