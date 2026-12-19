package main

import "core:math"
import "core:simd"

MAX_N :: 12
MAX_M :: 6
MAX_2N :: 24
CAP_2N :: MAX_2N * MAX_2N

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

mat_zero :: proc "contextless" (a: []f64, len: int) {
	for i := 0; i < len; i += 1 {
		a[i] = 0.0
	}
}

mat_eye :: proc "contextless" (a: []f64, n: int) {
	mat_zero(a, n * n)
	for i := 0; i < n; i += 1 {
		a[i * n + i] = 1.0
	}
}

mat_copy :: proc "contextless" (dst: []f64, src: []f64, len: int) {
	for i := 0; i < len; i += 1 {
		dst[i] = src[i]
	}
}

// SIMD128 C = A * B (a is m x k, b is k x n, c is m x n, row-major)
mat_mul_rect :: proc "contextless" (c: []f64, a: []f64, b: []f64, m: int, k_dim: int, n: int) {
	mat_zero(c, m * n)
	for i := 0; i < m; i += 1 {
		cr := i * n
		ar := i * k_dim
		for k := 0; k < k_dim; k += 1 {
			aik := a[ar + k]
			if aik == 0.0 do continue
			va := F64x2{aik, aik}
			br := k * n
			j := 0
			for ; j + 1 < n; j += 2 {
				vc := F64x2{c[cr + j], c[cr + j + 1]}
				vb := F64x2{b[br + j], b[br + j + 1]}
				res := vc + va * vb
				arr := simd.to_array(res)
				c[cr + j] = arr[0]
				c[cr + j + 1] = arr[1]
			}
			if j < n {
				c[cr + j] += aik * b[br + j]
			}
		}
	}
}

// C = A^T * B (a is k x m, b is k x n, c is m x n)
mat_mul_at_b :: proc "contextless" (c: []f64, a: []f64, b: []f64, m: int, k_dim: int, n: int) {
	mat_zero(c, m * n)
	for k := 0; k < k_dim; k += 1 {
		ar := k * m
		br := k * n
		for i := 0; i < m; i += 1 {
			aki := a[ar + i]
			if aki == 0.0 do continue
			va := F64x2{aki, aki}
			cr := i * n
			j := 0
			for ; j + 1 < n; j += 2 {
				vc := F64x2{c[cr + j], c[cr + j + 1]}
				vb := F64x2{b[br + j], b[br + j + 1]}
				res := vc + va * vb
				arr := simd.to_array(res)
				c[cr + j] = arr[0]
				c[cr + j + 1] = arr[1]
			}
			if j < n {
				c[cr + j] += aki * b[br + j]
			}
		}
	}
}

// SIMD128 Givens rotation from left on rows (r1, r2) of n x n matrix, starting at col_start
apply_givens_left :: proc "contextless" (
	m: []f64,
	n: int,
	r1: int,
	r2: int,
	c: f64,
	s: f64,
	col_start: int,
) {
	vc := F64x2{c, c}
	vs := F64x2{s, s}
	p1 := r1 * n
	p2 := r2 * n
	j := col_start
	for ; j + 1 < n; j += 2 {
		v1 := F64x2{m[p1 + j], m[p1 + j + 1]}
		v2 := F64x2{m[p2 + j], m[p2 + j + 1]}
		n1 := vc * v1 + vs * v2
		n2 := vc * v2 - vs * v1
		a1 := simd.to_array(n1)
		a2 := simd.to_array(n2)
		m[p1 + j] = a1[0]
		m[p1 + j + 1] = a1[1]
		m[p2 + j] = a2[0]
		m[p2 + j + 1] = a2[1]
	}
	if j < n {
		x := m[p1 + j]
		y := m[p2 + j]
		m[p1 + j] = c * x + s * y
		m[p2 + j] = -s * x + c * y
	}
}

// SIMD128 Givens rotation from right on cols (c1, c2) of n x n matrix, rows 0..row_end-1
apply_givens_right :: proc "contextless" (
	m: []f64,
	n: int,
	c1: int,
	c2: int,
	c: f64,
	s: f64,
	row_end: int,
) {
	for i := 0; i < row_end; i += 1 {
		row := i * n
		x := m[row + c1]
		y := m[row + c2]
		m[row + c1] = c * x + s * y
		m[row + c2] = -s * x + c * y
	}
}

// Computes Givens rotation (c, s, r) such that [c s; -s c] * [a; b] = [r; 0]
givens_params :: proc "contextless" (a: f64, b: f64) -> (f64, f64, f64) {
	if b == 0.0 {
		return 1.0, 0.0, a
	}
	if a == 0.0 {
		s := 1.0 if b >= 0.0 else -1.0
		return 0.0, s, math.abs(b)
	}
	if math.abs(b) > math.abs(a) {
		t := a / b
		u := math.sqrt(1.0 + t * t)
		if b < 0.0 do u = -u
		s := 1.0 / u
		c := s * t
		r := b * u
		return c, s, r
	} else {
		t := b / a
		u := math.sqrt(1.0 + t * t)
		if a < 0.0 do u = -u
		c := 1.0 / u
		s := c * t
		r := a * u
		return c, s, r
	}
}

mat_frob_norm :: proc "contextless" (a: []f64, len: int) -> f64 {
	acc := F64x2{0.0, 0.0}
	i := 0
	for ; i + 1 < len; i += 2 {
		v := F64x2{a[i], a[i + 1]}
		acc += v * v
	}
	arr := simd.to_array(acc)
	s := arr[0] + arr[1]
	if i < len {
		s += a[i] * a[i]
	}
	return math.sqrt(s)
}

mat_frob_diff :: proc "contextless" (a: []f64, b: []f64, len: int) -> f64 {
	acc := F64x2{0.0, 0.0}
	i := 0
	for ; i + 1 < len; i += 2 {
		d := F64x2{a[i] - b[i], a[i + 1] - b[i + 1]}
		acc += d * d
	}
	arr := simd.to_array(acc)
	s := arr[0] + arr[1]
	if i < len {
		d := a[i] - b[i]
		s += d * d
	}
	return math.sqrt(s)
}

// Partial-pivoting LU solve M * X = B in-place (M is k x k, B is k x nrhs).
lu_solve_rect :: proc "contextless" (m_mat: []f64, b_mat: []f64, k: int, nrhs: int) -> bool {
	for col := 0; col < k; col += 1 {
		p_row := col
		max_val := math.abs(m_mat[col * k + col])
		for i := col + 1; i < k; i += 1 {
			v := math.abs(m_mat[i * k + col])
			if v > max_val {
				max_val = v
				p_row = i
			}
		}
		if max_val < 1e-16 do return false
		if p_row != col {
			for j := 0; j < k; j += 1 {
				m_mat[col*k+j], m_mat[p_row*k+j] = m_mat[p_row*k+j], m_mat[col*k+j]
			}
			for j := 0; j < nrhs; j += 1 {
				b_mat[col*nrhs+j], b_mat[p_row*nrhs+j] = b_mat[p_row*nrhs+j], b_mat[col*nrhs+j]
			}
		}
		inv_d := 1.0 / m_mat[col * k + col]
		for i := col + 1; i < k; i += 1 {
			mult := m_mat[i * k + col] * inv_d
			if mult == 0.0 do continue
			for j := col + 1; j < k; j += 1 {
				m_mat[i * k + j] -= mult * m_mat[col * k + j]
			}
			for j := 0; j < nrhs; j += 1 {
				b_mat[i * nrhs + j] -= mult * b_mat[col * nrhs + j]
			}
		}
	}
	for i := k - 1; i >= 0; i -= 1 {
		inv_d := 1.0 / m_mat[i * k + i]
		for j := 0; j < nrhs; j += 1 {
			s := b_mat[i * nrhs + j]
			for c := i + 1; c < k; c += 1 {
				s -= m_mat[i * k + c] * b_mat[c * nrhs + j]
			}
			b_mat[i * nrhs + j] = s * inv_d
		}
	}
	return true
}
