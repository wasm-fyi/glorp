package main

Vec3 :: [3]f32

sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for _ in 0 ..< 8 {
		g = 0.5 * (g + x / g)
	}
	return g
}

abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

min_f32 :: proc "contextless" (a, b: f32) -> f32 {
	return a < b ? a : b
}

max_f32 :: proc "contextless" (a, b: f32) -> f32 {
	return a > b ? a : b
}

clamp_f32 :: proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

lerp_f32 :: proc "contextless" (a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

smoothstep_f32 :: proc "contextless" (e0, e1, x: f32) -> f32 {
	t := clamp_f32((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

floor_int :: proc "contextless" (x: f32) -> i32 {
	i := i32(x)
	return f32(i) > x ? i - 1 : i
}

sin_f32 :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	TWO_PI :: f32(6.28318530717958647692)
	HALF_PI :: f32(1.57079632679489661923)
	k := f32(floor_int((x_in + PI) / TWO_PI))
	x := x_in - k * TWO_PI
	if x > HALF_PI {
		x = PI - x
	} else if x < -HALF_PI {
		x = -PI - x
	}
	x2 := x * x
	return x * (1.0 + x2 * (-0.16666667 + x2 * (0.008333331 + x2 * (-0.000198409 + x2 * 2.752556e-6))))
}

cos_f32 :: proc "contextless" (x: f32) -> f32 {
	return sin_f32(x + 1.57079632679489661923)
}

exp_f32 :: proc "contextless" (x_in: f32) -> f32 {
	x := clamp_f32(x_in, -20.0, 20.0)
	LN2 :: f32(0.6931471805599453)
	k := floor_int(x / LN2 + 0.5)
	r := x - f32(k) * LN2
	r2 := r * r
	er := 1.0 + r + 0.5 * r2 + (r2 * r) * (0.16666667 + r * (0.041666668 + r * 0.008333334))
	pow2: f32 = 1.0
	if k > 0 {
		for _ in 0 ..< k do pow2 *= 2.0
	} else if k < 0 {
		for _ in 0 ..< -k do pow2 *= 0.5
	}
	return er * pow2
}

v3_dot :: proc "contextless" (a, b: Vec3) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

v3_cross :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

v3_norm :: proc "contextless" (a: Vec3) -> Vec3 {
	l2 := v3_dot(a, a)
	if l2 <= 1e-18 do return Vec3{0.0, 0.0, 1.0}
	inv := 1.0 / sqrt_f32(l2)
	return Vec3{a[0] * inv, a[1] * inv, a[2] * inv}
}
