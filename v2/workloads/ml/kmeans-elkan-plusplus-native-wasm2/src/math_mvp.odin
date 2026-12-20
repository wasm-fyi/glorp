package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rand_unit_f64 :: proc "contextless" (state: ^u64) -> f64 {
	r := splitmix64(state) >> 11
	return f64(r) * (1.0 / 9007199254740992.0)
}

mvp_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

mvp_max :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

mvp_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 16; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

mvp_sin :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI do r -= TWO_PI
	for r < -PI do r += TWO_PI
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for i := 1; i <= 9; i += 1 {
		term *= -r2 / f64((2 * i) * (2 * i + 1))
		sum += term
	}
	return sum
}

mvp_cos :: proc "contextless" (x: f64) -> f64 {
	return mvp_sin(x + HALF_PI)
}

sq_dist :: proc "contextless" (a: [^]f64, b: [^]f64, dims: int) -> f64 {
	sum := 0.0
	for d := 0; d < dims; d += 1 {
		diff := a[d] - b[d]
		sum += diff * diff
	}
	return sum
}

euclid_dist :: proc "contextless" (a: [^]f64, b: [^]f64, dims: int) -> f64 {
	return mvp_sqrt(sq_dist(a, b, dims))
}

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	res ~= v
	res *= 1099511628211
	return res
}

fnv1a64_f64 :: proc "contextless" (h: u64, v: f64) -> u64 {
	q := i64(v * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5))
	return fnv1a64_u64(h, transmute(u64)q)
}
