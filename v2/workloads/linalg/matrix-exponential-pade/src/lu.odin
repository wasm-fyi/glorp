package main

import "core:math"
import "core:simd"

// Solves M * X = B in-place (M is overwritten with LU, B is overwritten with X).
// Returns (swaps, ok) and optionally computes log|det(M)|.
lu_solve_multi :: proc "contextless" (m_mat: []f64, rhs: []f64, n: int) -> (int, bool) {
	swaps := 0
	for k := 0; k < n; k += 1 {
		p_row := k
		max_val := math.abs(m_mat[k * n + k])
		for i := k + 1; i < n; i += 1 {
			v := math.abs(m_mat[i * n + k])
			if v > max_val {
				max_val = v
				p_row = i
			}
		}
		if max_val < 1e-18 {
			return swaps, false
		}
		if p_row != k {
			swaps += 1
			rk := k * n
			rp := p_row * n
			j := 0
			for ; j + 1 < n; j += 2 {
				vk := F64x2{m_mat[rk + j], m_mat[rk + j + 1]}
				vp := F64x2{m_mat[rp + j], m_mat[rp + j + 1]}
				ak := simd.to_array(vk)
				ap := simd.to_array(vp)
				m_mat[rk + j] = ap[0]
				m_mat[rk + j + 1] = ap[1]
				m_mat[rp + j] = ak[0]
				m_mat[rp + j + 1] = ak[1]
				bk := F64x2{rhs[rk + j], rhs[rk + j + 1]}
				bp := F64x2{rhs[rp + j], rhs[rp + j + 1]}
				abk := simd.to_array(bk)
				abp := simd.to_array(bp)
				rhs[rk + j] = abp[0]
				rhs[rk + j + 1] = abp[1]
				rhs[rp + j] = abk[0]
				rhs[rp + j + 1] = abk[1]
			}
			if j < n {
				m_mat[rk + j], m_mat[rp + j] = m_mat[rp + j], m_mat[rk + j]
				rhs[rk + j], rhs[rp + j] = rhs[rp + j], rhs[rk + j]
			}
		}

		inv_diag := 1.0 / m_mat[k * n + k]
		rk := k * n
		for i := k + 1; i < n; i += 1 {
			ri := i * n
			mult := m_mat[ri + k] * inv_diag
			m_mat[ri + k] = mult
			if mult == 0.0 do continue
			vm := F64x2{mult, mult}
			j := k + 1
			for ; j + 1 < n; j += 2 {
				vi := F64x2{m_mat[ri + j], m_mat[ri + j + 1]}
				vk := F64x2{m_mat[rk + j], m_mat[rk + j + 1]}
				res := vi - vm * vk
				arr := simd.to_array(res)
				m_mat[ri + j] = arr[0]
				m_mat[ri + j + 1] = arr[1]
			}
			if j < n {
				m_mat[ri + j] -= mult * m_mat[rk + j]
			}
			// Forward elimination on all RHS columns in lockstep
			c := 0
			for ; c + 1 < n; c += 2 {
				vi := F64x2{rhs[ri + c], rhs[ri + c + 1]}
				vk := F64x2{rhs[rk + c], rhs[rk + c + 1]}
				res := vi - vm * vk
				arr := simd.to_array(res)
				rhs[ri + c] = arr[0]
				rhs[ri + c + 1] = arr[1]
			}
			if c < n {
				rhs[ri + c] -= mult * rhs[rk + c]
			}
		}
	}

	// Backward substitution U * X = Y across all RHS columns
	for i := n - 1; i >= 0; i -= 1 {
		ri := i * n
		for k := i + 1; k < n; k += 1 {
			uik := m_mat[ri + k]
			if uik == 0.0 do continue
			vu := F64x2{uik, uik}
			rk := k * n
			c := 0
			for ; c + 1 < n; c += 2 {
				vi := F64x2{rhs[ri + c], rhs[ri + c + 1]}
				vk := F64x2{rhs[rk + c], rhs[rk + c + 1]}
				res := vi - vu * vk
				arr := simd.to_array(res)
				rhs[ri + c] = arr[0]
				rhs[ri + c + 1] = arr[1]
			}
			if c < n {
				rhs[ri + c] -= uik * rhs[rk + c]
			}
		}
		inv_d := 1.0 / m_mat[ri + i]
		vd := F64x2{inv_d, inv_d}
		c := 0
		for ; c + 1 < n; c += 2 {
			vi := F64x2{rhs[ri + c], rhs[ri + c + 1]} * vd
			arr := simd.to_array(vi)
			rhs[ri + c] = arr[0]
			rhs[ri + c + 1] = arr[1]
		}
		if c < n {
			rhs[ri + c] *= inv_d
		}
	}

	return swaps, true
}

// Computes log|det(A)| and sign of det(A) via LU (destructively modifies scratch).
lu_logdet :: proc "contextless" (scratch: []f64, n: int) -> (f64, f64, bool) {
	sign := 1.0
	for k := 0; k < n; k += 1 {
		p_row := k
		max_val := math.abs(scratch[k * n + k])
		for i := k + 1; i < n; i += 1 {
			v := math.abs(scratch[i * n + k])
			if v > max_val {
				max_val = v
				p_row = i
			}
		}
		if max_val < 1e-18 {
			return 0.0, 0.0, false
		}
		if p_row != k {
			sign = -sign
			rk := k * n
			rp := p_row * n
			for j := 0; j < n; j += 1 {
				scratch[rk + j], scratch[rp + j] = scratch[rp + j], scratch[rk + j]
			}
		}
		inv_d := 1.0 / scratch[k * n + k]
		for i := k + 1; i < n; i += 1 {
			mult := scratch[i * n + k] * inv_d
			if mult == 0.0 do continue
			for j := k + 1; j < n; j += 1 {
				scratch[i * n + j] -= mult * scratch[k * n + j]
			}
		}
	}
	log_abs := 0.0
	for i := 0; i < n; i += 1 {
		d := scratch[i * n + i]
		if d < 0.0 {
			sign = -sign
			log_abs += math.ln(-d)
		} else {
			log_abs += math.ln(d)
		}
	}
	return log_abs, sign, true
}
