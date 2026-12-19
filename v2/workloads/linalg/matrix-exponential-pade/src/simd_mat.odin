package main

import "core:math"
import "core:simd"

MAX_N :: 40
MAT_CAP :: MAX_N * MAX_N

F64x2 :: #simd[2]f64

mat_zero :: proc "contextless" (a: []f64, n: int) {
	nn := n * n
	for i := 0; i < nn; i += 1 {
		a[i] = 0.0
	}
}

mat_copy :: proc "contextless" (dst: []f64, src: []f64, n: int) {
	nn := n * n
	i := 0
	for ; i + 1 < nn; i += 2 {
		v := F64x2{src[i], src[i + 1]}
		arr := simd.to_array(v)
		dst[i] = arr[0]
		dst[i + 1] = arr[1]
	}
	if i < nn {
		dst[i] = src[i]
	}
}

mat_identity :: proc "contextless" (a: []f64, n: int) {
	mat_zero(a, n)
	for i := 0; i < n; i += 1 {
		a[i * n + i] = 1.0
	}
}

mat_scale :: proc "contextless" (dst: []f64, src: []f64, s: f64, n: int) {
	nn := n * n
	vs := F64x2{s, s}
	i := 0
	for ; i + 1 < nn; i += 2 {
		v := F64x2{src[i], src[i + 1]} * vs
		arr := simd.to_array(v)
		dst[i] = arr[0]
		dst[i + 1] = arr[1]
	}
	if i < nn {
		dst[i] = src[i] * s
	}
}

mat_axpy :: proc "contextless" (y: []f64, alpha: f64, x: []f64, n: int) {
	nn := n * n
	va := F64x2{alpha, alpha}
	i := 0
	for ; i + 1 < nn; i += 2 {
		vx := F64x2{x[i], x[i + 1]}
		vy := F64x2{y[i], y[i + 1]}
		res := vy + va * vx
		arr := simd.to_array(res)
		y[i] = arr[0]
		y[i + 1] = arr[1]
	}
	if i < nn {
		y[i] += alpha * x[i]
	}
}

mat_add_diag :: proc "contextless" (a: []f64, d: f64, n: int) {
	for i := 0; i < n; i += 1 {
		a[i * n + i] += d
	}
}

// SIMD128 C = A * B (row-major n x n) using i-k-j row broadcast + f64x2 FMA
mat_mul :: proc "contextless" (c: []f64, a: []f64, b: []f64, n: int) {
	mat_zero(c, n)
	for i := 0; i < n; i += 1 {
		c_row := i * n
		a_row := i * n
		for k := 0; k < n; k += 1 {
			aik := a[a_row + k]
			if aik == 0.0 do continue
			va := F64x2{aik, aik}
			b_row := k * n
			j := 0
			for ; j + 1 < n; j += 2 {
				vc := F64x2{c[c_row + j], c[c_row + j + 1]}
				vb := F64x2{b[b_row + j], b[b_row + j + 1]}
				res := vc + va * vb
				arr := simd.to_array(res)
				c[c_row + j] = arr[0]
				c[c_row + j + 1] = arr[1]
			}
			if j < n {
				c[c_row + j] += aik * b[b_row + j]
			}
		}
	}
}

mat_norm1 :: proc "contextless" (a: []f64, n: int) -> f64 {
	max_col := 0.0
	for j := 0; j < n; j += 1 {
		col_sum := 0.0
		for i := 0; i < n; i += 1 {
			col_sum += math.abs(a[i * n + j])
		}
		if col_sum > max_col {
			max_col = col_sum
		}
	}
	return max_col
}

mat_frob_norm :: proc "contextless" (a: []f64, n: int) -> f64 {
	nn := n * n
	acc := F64x2{0.0, 0.0}
	i := 0
	for ; i + 1 < nn; i += 2 {
		v := F64x2{a[i], a[i + 1]}
		acc += v * v
	}
	arr := simd.to_array(acc)
	sum := arr[0] + arr[1]
	if i < nn {
		sum += a[i] * a[i]
	}
	return math.sqrt(sum)
}

mat_frob_diff :: proc "contextless" (a: []f64, b: []f64, n: int) -> f64 {
	nn := n * n
	acc := F64x2{0.0, 0.0}
	i := 0
	for ; i + 1 < nn; i += 2 {
		d := F64x2{a[i] - b[i], a[i + 1] - b[i + 1]}
		acc += d * d
	}
	arr := simd.to_array(acc)
	sum := arr[0] + arr[1]
	if i < nn {
		d := a[i] - b[i]
		sum += d * d
	}
	return math.sqrt(sum)
}

mat_trace :: proc "contextless" (a: []f64, n: int) -> f64 {
	tr := 0.0
	for i := 0; i < n; i += 1 {
		tr += a[i * n + i]
	}
	return tr
}
