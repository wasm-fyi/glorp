package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923
LN2 :: 0.69314718055994530942
INV_LN2 :: 1.44269504088896340736
SQRT2 :: 1.41421356237309504880

fabs_d :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_d :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 14; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

ln_d :: proc "contextless" (x_in: f64) -> f64 {
	if x_in <= 0.0 do return -1.0e300
	x := x_in
	k := 0
	for x >= SQRT2 {
		x *= 0.5
		k += 1
	}
	for x < 0.5 * SQRT2 {
		x *= 2.0
		k -= 1
	}
	u := (x - 1.0) / (x + 1.0)
	u2 := u * u
	sum := 0.0
	term := u
	for n := 1; n <= 19; n += 2 {
		sum += term / f64(n)
		term *= u2
	}
	return 2.0 * sum + f64(k) * LN2
}

exp_d :: proc "contextless" (x_in: f64) -> f64 {
	x := x_in
	if x < -700.0 do return 0.0
	if x > 700.0 do x = 700.0
	k := i32(x * INV_LN2 + (x >= 0.0 ? 0.5 : -0.5))
	r := x - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for n := 1; n <= 16; n += 1 {
		term *= r / f64(n)
		sum += term
	}
	if k > 0 {
		for i: i32 = 0; i < k; i += 1 { sum *= 2.0 }
	} else if k < 0 {
		for i: i32 = 0; i < -k; i += 1 { sum *= 0.5 }
	}
	return sum
}

sin_d :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI { r -= TWO_PI }
	for r < -PI { r += TWO_PI }
	if r > HALF_PI { r = PI - r } else if r < -HALF_PI { r = -PI - r }
	r2 := r * r
	term := r
	sum := r
	for n := 1; n <= 9; n += 1 {
		term *= -r2 / f64((2 * n) * (2 * n + 1))
		sum += term
	}
	return sum
}

cos_d :: proc "contextless" (x: f64) -> f64 {
	return sin_d(x + HALF_PI)
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

next_uniform :: proc "contextless" (state: ^u64) -> f64 {
	u := splitmix64(state) >> 11
	return (f64(u) + 0.5) * (1.0 / 9007199254740992.0)
}

next_normal :: proc "contextless" (state: ^u64) -> f64 {
	u1 := next_uniform(state)
	if u1 < 1e-12 do u1 = 1e-12
	u2 := next_uniform(state)
	return sqrt_d(-2.0 * ln_d(u1)) * cos_d(TWO_PI * u2)
}

fnv64 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

fnv64_f64_quant :: proc "contextless" (h: u64, v: f64, scale: f64) -> u64 {
	c := v
	if c > 1.0e9 do c = 1.0e9
	if c < -1.0e9 do c = -1.0e9
	q := i64(c * scale + (c >= 0.0 ? 0.5 : -0.5))
	return fnv64(h, u64(q))
}
