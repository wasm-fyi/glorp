package main

MAX_N :: 80

Lu_Factors :: struct {
	n:   int,
	lu:  [MAX_N * MAX_N]f64,
	piv: [MAX_N]int,
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	bits := transmute(u64)x
	y := transmute(f64)((bits >> 1) + 0x1ff8000000000000)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

// Compute ||A||_1 = max_j sum_i |A[i, j]|
matrix_norm1 :: proc "contextless" (a: []f64, n: int) -> f64 {
	max_col := 0.0
	for j in 0 ..< n {
		col_sum := 0.0
		for i in 0 ..< n {
			col_sum += abs_f64(a[i * n + j])
		}
		if col_sum > max_col {
			max_col = col_sum
		}
	}
	return max_col
}

// Dense LU factorization with partial pivoting: P * A = L * U
lu_factor :: proc "contextless" (f: ^Lu_Factors, a: []f64, n: int) -> bool {
	f.n = n
	for i in 0 ..< n * n {
		f.lu[i] = a[i]
	}
	for i in 0 ..< n {
		f.piv[i] = i
	}

	for k in 0 ..< n {
		// Pivot search in column k, rows k..n-1
		piv_row := k
		piv_val := abs_f64(f.lu[k * n + k])
		for i in k + 1 ..< n {
			v := abs_f64(f.lu[i * n + k])
			if v > piv_val {
				piv_val = v
				piv_row = i
			}
		}
		f.piv[k] = piv_row
		if piv_val < 1e-30 {
			return false
		}

		if piv_row != k {
			for j in 0 ..< n {
				tmp := f.lu[k * n + j]
				f.lu[k * n + j] = f.lu[piv_row * n + j]
				f.lu[piv_row * n + j] = tmp
			}
		}

		inv_piv := 1.0 / f.lu[k * n + k]
		for i in k + 1 ..< n {
			mult := f.lu[i * n + k] * inv_piv
			f.lu[i * n + k] = mult
			for j in k + 1 ..< n {
				f.lu[i * n + j] -= mult * f.lu[k * n + j]
			}
		}
	}
	return true
}

// Solve A * x = b using P * A = L * U
lu_solve :: proc "contextless" (f: ^Lu_Factors, b: []f64, x: []f64) {
	n := f.n
	for i in 0 ..< n {
		x[i] = b[i]
	}
	// Apply row permutation P * b
	for i in 0 ..< n {
		p := f.piv[i]
		if p != i {
			tmp := x[i]
			x[i] = x[p]
			x[p] = tmp
		}
	}
	// Forward solve L * y = P * b (unit diagonal)
	for i in 0 ..< n {
		sum := x[i]
		for j in 0 ..< i {
			sum -= f.lu[i * n + j] * x[j]
		}
		x[i] = sum
	}
	// Backward solve U * x = y
	for i := n - 1; i >= 0; i -= 1 {
		sum := x[i]
		for j in i + 1 ..< n {
			sum -= f.lu[i * n + j] * x[j]
		}
		x[i] = sum / f.lu[i * n + i]
	}
}

// Solve A^T * z = c using A^T = U^T * L^T * P
lu_solve_transpose :: proc "contextless" (f: ^Lu_Factors, c: []f64, z: []f64) {
	n := f.n
	for i in 0 ..< n {
		z[i] = c[i]
	}
	// Forward solve U^T * w = c
	for i in 0 ..< n {
		sum := z[i]
		for j in 0 ..< i {
			sum -= f.lu[j * n + i] * z[j]
		}
		z[i] = sum / f.lu[i * n + i]
	}
	// Backward solve L^T * v = w (unit diagonal)
	for i := n - 1; i >= 0; i -= 1 {
		sum := z[i]
		for j in i + 1 ..< n {
			sum -= f.lu[j * n + i] * z[j]
		}
		z[i] = sum
	}
	// Apply P^T * v (reverse order of swaps)
	for i := n - 1; i >= 0; i -= 1 {
		p := f.piv[i]
		if p != i {
			tmp := z[i]
			z[i] = z[p]
			z[p] = tmp
		}
	}
}
