package main

import "core:math"
import "core:simd"

MAX_D :: 16
MAX_N :: 256
F64x2 :: #simd[2]f64

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692

pure_sin :: proc "contextless" (x_in: f64) -> f64 {
	k := math.floor((x_in + PI) / TWO_PI)
	x := x_in - k * TWO_PI
	if x > PI * 0.5 {
		x = PI - x
	} else if x < -PI * 0.5 {
		x = -PI - x
	}
	x2 := x * x
	return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))))
}

pure_cos :: proc "contextless" (x_in: f64) -> f64 {
	return pure_sin(x_in + PI * 0.5)
}

simd_dot :: proc "contextless" (a: []f64, b: []f64, n: int) -> f64 {
	acc := F64x2{0.0, 0.0}
	i := 0
	for ; i + 1 < n; i += 2 {
		va := F64x2{a[i], a[i + 1]}
		vb := F64x2{b[i], b[i + 1]}
		acc += va * vb
	}
	arr := simd.to_array(acc)
	sum := arr[0] + arr[1]
	if i < n {
		sum += a[i] * b[i]
	}
	return sum
}

simd_norm2_sq :: proc "contextless" (a: []f64, n: int) -> f64 {
	return simd_dot(a, a, n)
}

simd_scale :: proc "contextless" (a: []f64, s: f64, n: int) {
	vs := F64x2{s, s}
	i := 0
	for ; i + 1 < n; i += 2 {
		v := F64x2{a[i], a[i + 1]} * vs
		arr := simd.to_array(v)
		a[i] = arr[0]
		a[i + 1] = arr[1]
	}
	if i < n {
		a[i] *= s
	}
}

simd_givens :: proc "contextless" (p: []f64, q: []f64, c: f64, s: f64, n: int) {
	vc := F64x2{c, c}
	vs := F64x2{s, s}
	i := 0
	for ; i + 1 < n; i += 2 {
		vp := F64x2{p[i], p[i + 1]}
		vq := F64x2{q[i], q[i + 1]}
		np := vc * vp + vs * vq
		nq := vc * vq - vs * vp
		ap := simd.to_array(np)
		aq := simd.to_array(nq)
		p[i] = ap[0]
		p[i + 1] = ap[1]
		q[i] = aq[0]
		q[i + 1] = aq[1]
	}
	if i < n {
		pi := p[i]
		qi := q[i]
		p[i] = c * pi + s * qi
		q[i] = -s * pi + c * qi
	}
}

// Matrix multiply C = A * B^T (A, B, C are d x d row-major)
mat_mul_ab_t :: proc "contextless" (c: []f64, a: []f64, b: []f64, d: int) {
	for i := 0; i < d; i += 1 {
		for j := 0; j < d; j += 1 {
			c[i * d + j] = simd_dot(a[i*d:(i+1)*d], b[j*d:(j+1)*d], d)
		}
	}
}

mat_ortho_err :: proc "contextless" (r: []f64, d: int) -> f64 {
	err_sq := 0.0
	for i := 0; i < d; i += 1 {
		for j := 0; j < d; j += 1 {
			dot := 0.0
			for k := 0; k < d; k += 1 {
				dot += r[k * d + i] * r[k * d + j]
			}
			target := 1.0 if i == j else 0.0
			diff := dot - target
			err_sq += diff * diff
		}
	}
	return math.sqrt(err_sq)
}
