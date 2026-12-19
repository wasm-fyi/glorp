package main

// Dense LU factorization with partial pivoting on an n x n matrix (row-major in MAX_DIM*MAX_DIM).
lu_factor :: proc "contextless" (a: ^[MAX_DIM * MAX_DIM]f64, piv: ^[MAX_DIM]int, n: int) -> bool {
	for i := 0; i < n; i += 1 {
		piv[i] = i
	}
	for k := 0; k < n; k += 1 {
		best_row := k
		best_val := w_abs(a[k * MAX_DIM + k])
		for r := k + 1; r < n; r += 1 {
			v := w_abs(a[r * MAX_DIM + k])
			if v > best_val {
				best_val = v
				best_row = r
			}
		}
		if best_val < 1e-18 {
			return false
		}
		if best_row != k {
			for c := 0; c < n; c += 1 {
				tmp := a[k * MAX_DIM + c]
				a[k * MAX_DIM + c] = a[best_row * MAX_DIM + c]
				a[best_row * MAX_DIM + c] = tmp
			}
			tmp_p := piv[k]
			piv[k] = piv[best_row]
			piv[best_row] = tmp_p
		}

		inv_diag := 1.0 / a[k * MAX_DIM + k]
		for r := k + 1; r < n; r += 1 {
			mult := a[r * MAX_DIM + k] * inv_diag
			a[r * MAX_DIM + k] = mult
			for c := k + 1; c < n; c += 1 {
				a[r * MAX_DIM + c] -= mult * a[k * MAX_DIM + c]
			}
		}
	}
	return true
}

// Solves (LU) x = P b in place on vector x (which initially holds b).
lu_solve :: proc "contextless" (lu: ^[MAX_DIM * MAX_DIM]f64, piv: ^[MAX_DIM]int, x: ^[MAX_DIM]f64, n: int) {
	tmp: [MAX_DIM]f64
	for i := 0; i < n; i += 1 {
		tmp[i] = x[piv[i]]
	}
	// Forward substitution L y = P b (unit lower triangular)
	for i := 0; i < n; i += 1 {
		sum := tmp[i]
		for j := 0; j < i; j += 1 {
			sum -= lu[i * MAX_DIM + j] * tmp[j]
		}
		tmp[i] = sum
	}
	// Back substitution U x = y
	for i := n - 1; i >= 0; i -= 1 {
		sum := tmp[i]
		for j := i + 1; j < n; j += 1 {
			sum -= lu[i * MAX_DIM + j] * x[j]
		}
		x[i] = sum / lu[i * MAX_DIM + i]
	}
}

// Weighted Root Mean Square norm: sqrt((1/n) * sum_i (v[i] * ewt[i])^2)
wrms_norm :: proc "contextless" (v: ^[MAX_DIM]f64, ewt: ^[MAX_DIM]f64, n: int) -> f64 {
	sum := 0.0
	for i := 0; i < n; i += 1 {
		prod := v[i] * ewt[i]
		sum += prod * prod
	}
	return w_sqrt(sum / f64(n))
}
