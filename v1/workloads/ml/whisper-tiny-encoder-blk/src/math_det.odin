package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923
LN2 :: 0.69314718055994530942
SQRT_2_OVER_PI :: 0.7978845608028654

det_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

det_abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

det_clamp_f32 :: proc "contextless" (x, lo, hi: f32) -> f32 {
	if x < lo do return lo
	if x > hi do return hi
	return x
}

det_sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return 0.0
	t := x
	s: f32 = 1.0
	for t > 4.0 {
		t *= 0.25
		s *= 2.0
	}
	for t > 0.0 && t < 0.25 {
		t *= 4.0
		s *= 0.5
	}
	g := s * (0.5 + 0.5 * t)
	for i := 0; i < 6; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

det_reduce_pi :: proc "contextless" (x: f64) -> f64 {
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

det_sin :: proc "contextless" (x: f64) -> f64 {
	r := det_reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 8; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
	}
	return sum
}

det_cos :: proc "contextless" (x: f64) -> f64 {
	return det_sin(x + HALF_PI)
}

det_exp_f32 :: proc "contextless" (x: f32) -> f32 {
	cx := x
	if cx > 30.0 do cx = 30.0
	if cx < -30.0 do return 0.0
	ln2_f := f32(LN2)
	k := i32(cx / ln2_f + (cx >= 0.0 ? 0.5 : -0.5))
	r := cx - f32(k) * ln2_f
	term: f32 = 1.0
	sum: f32 = 1.0
	for i := 1; i <= 10; i += 1 {
		term *= r / f32(i)
		sum += term
	}
	for k > 0 {
		sum *= 2.0
		k -= 1
	}
	for k < 0 {
		sum *= 0.5
		k += 1
	}
	return sum
}

det_log_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 do return -30.0
	v := x
	e: i32 = 0
	for v >= 2.0 {
		v *= 0.5
		e += 1
	}
	for v < 1.0 {
		v *= 2.0
		e -= 1
	}
	u := (v - 1.0) / (v + 1.0)
	u2 := u * u
	term := u
	sum := u
	for k := 1; k <= 8; k += 1 {
		term *= u2
		sum += term / f32(2 * k + 1)
	}
	return 2.0 * sum + f32(e) * f32(LN2)
}

det_tanh_f32 :: proc "contextless" (x: f32) -> f32 {
	if x > 10.0 do return 1.0
	if x < -10.0 do return -1.0
	e2 := det_exp_f32(2.0 * x)
	return (e2 - 1.0) / (e2 + 1.0)
}

det_gelu_f32 :: proc "contextless" (x: f32) -> f32 {
	x3 := x * x * x
	inner := f32(SQRT_2_OVER_PI) * (x + 0.044715 * x3)
	return 0.5 * x * (1.0 + det_tanh_f32(inner))
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

prng_weight :: proc "contextless" (state: ^u64, scale: f32) -> f32 {
	r := splitmix64(state) >> 40
	u := (f32(r) / 16777216.0) - 0.5
	return u * 2.0 * scale
}

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	for s: u32 = 0; s < 32; s += 8 {
		acc ~= u64((v >> s) & 0xFF)
		acc *= 1099511628211
	}
	return acc
}

fnv1a64_f32 :: proc "contextless" (h: u64, x: f32) -> u64 {
	c := det_clamp_f32(x, -100.0, 100.0)
	q := u32(i32(c * 131072.0))
	return fnv1a64_u32(h, q)
}
