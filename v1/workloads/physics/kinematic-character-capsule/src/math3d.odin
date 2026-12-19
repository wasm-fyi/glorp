package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

Vec3 :: struct {
	x: f64,
	y: f64,
	z: f64,
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

min_f64 :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

max_f64 :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

clamp_f64 :: proc "contextless" (x, lo, hi: f64) -> f64 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 16; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

reduce_pi :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI {
		r -= TWO_PI
	}
	for r < -PI {
		r += TWO_PI
	}
	return r
}

sin_f64 :: proc "contextless" (x: f64) -> f64 {
	r := reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 10; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
	}
	return sum
}

cos_f64 :: proc "contextless" (x: f64) -> f64 {
	return sin_f64(x + HALF_PI)
}

v_add :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x + b.x, a.y + b.y, a.z + b.z}
}

v_sub :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}
}

v_scale :: proc "contextless" (a: Vec3, s: f64) -> Vec3 {
	return Vec3{a.x * s, a.y * s, a.z * s}
}

v_dot :: proc "contextless" (a, b: Vec3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

v_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x,
	}
}

v_len_sq :: proc "contextless" (a: Vec3) -> f64 {
	return a.x * a.x + a.y * a.y + a.z * a.z
}

v_len :: proc "contextless" (a: Vec3) -> f64 {
	return sqrt_f64(v_len_sq(a))
}

v_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l2 := v_len_sq(a)
	if l2 < 1e-24 do return Vec3{0.0, 1.0, 0.0}
	inv := 1.0 / sqrt_f64(l2)
	return Vec3{a.x * inv, a.y * inv, a.z * inv}
}
