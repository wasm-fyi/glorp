package main

import "core:simd"

F64x2 :: #simd[2]f64

PI    :: 3.14159265358979323846
LN2   :: 0.69314718055994530942
LN3   :: 1.09861228866810969140
EULER :: 0.57721566490153286061

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

max_f64 :: proc "contextless" (a, b: f64) -> f64 {
	return a > b ? a : b
}

min_f64 :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

round_i64 :: proc "contextless" (v: f64) -> i64 {
	return v >= 0.0 ? i64(v + 0.5) : i64(v - 0.5)
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return 0.0
	}
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 16; i += 1 {
		next := 0.5 * (g + x / g)
		if abs_f64(next - g) <= 1e-15 * next {
			return next
		}
		g = next
	}
	return g
}

exp_f64 :: proc "contextless" (x_in: f64) -> f64 {
	if x_in < -700.0 {
		return 0.0
	}
	if x_in > 700.0 {
		return 1e300
	}
	k := round_i64(x_in / LN2)
	r := x_in - f64(k) * LN2
	term := 1.0
	sum := 1.0
	for i := 1; i <= 18; i += 1 {
		term = term * r / f64(i)
		sum += term
	}
	pow2 := 1.0
	if k > 0 {
		for i := i64(0); i < k; i += 1 {
			pow2 *= 2.0
		}
	} else if k < 0 {
		for i := i64(0); i < -k; i += 1 {
			pow2 *= 0.5
		}
	}
	return sum * pow2
}

ln_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 {
		return -1e300
	}
	v := x
	k := 0
	for v >= 1.5 {
		v *= 0.5
		k += 1
	}
	for v < 0.75 {
		v *= 2.0
		k -= 1
	}
	u := v - 1.0
	y := u / (2.0 + u)
	y2 := y * y
	term := y
	sum := y
	for i := 1; i <= 14; i += 1 {
		term *= y2
		sum += term / f64(2 * i + 1)
	}
	return 2.0 * sum + f64(k) * LN2
}

pow_pos :: proc "contextless" (x, p: f64) -> f64 {
	if x <= 0.0 {
		return 0.0
	}
	return exp_f64(p * ln_f64(x))
}

// Lanczos approximation for Gamma(z), z > 0.5
gamma_pos :: proc "contextless" (z_in: f64) -> f64 {
	z := z_in - 1.0
	x := 0.99999999999980993
	x += 676.5203681218851 / (z + 1.0)
	x -= 1259.1392167224028 / (z + 2.0)
	x += 771.32342877765313 / (z + 3.0)
	x -= 176.61502916214059 / (z + 4.0)
	x += 12.507343278686905 / (z + 5.0)
	x -= 0.13857109526572012 / (z + 6.0)
	x += 9.9843695780195716e-6 / (z + 7.0)
	x += 1.5056327351493116e-7 / (z + 8.0)
	t := z + 7.5
	return sqrt_f64(2.0 * PI) * pow_pos(t, z + 0.5) * exp_f64(-t) * x
}

// SIMD128 f64x2 sum-of-squares and dot-product helper for BFGS & diagnostics
simd_vec2_reduce_sum :: proc "contextless" (v: F64x2) -> f64 {
	arr := simd.to_array(v)
	return arr[0] + arr[1]
}
