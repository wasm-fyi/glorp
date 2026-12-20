package main

MAX_N :: 96
MAX_M :: 32

KrylovSchurWS :: struct {
	A:        [MAX_N * MAX_N]f64,
	V:        [MAX_N * (MAX_M + 1)]f64, // column-major: col c at V[c*MAX_N .. (c+1)*MAX_N]
	V_tmp:    [MAX_N * MAX_M]f64,
	H:        [MAX_M * MAX_M]f64,
	Q:        [MAX_M * MAX_M]f64,
	b_row:    [MAX_M]f64,
	w_vec:    [MAX_N]f64,
	ritz_re:  [MAX_M]f64,
	ritz_im:  [MAX_M]f64,
	ritz_res: [MAX_M]f64,
	ritz_vec: [MAX_N * MAX_M]f64,
}

KrylovSchurResult :: struct {
	restarts:  int,
	k_conv:    int,
	max_res:   f64,
	converged: bool,
}

matvec_dense :: proc "contextless" (n: int, A: []f64, x: []f64, y: []f64) {
	for i := 0; i < n; i += 1 {
		s: f64 = 0.0
		row := i * n
		for j := 0; j < n; j += 1 {
			s += A[row+j] * x[j]
		}
		y[i] = s
	}
}

vec_dot :: proc "contextless" (n: int, a: []f64, b: []f64) -> f64 {
	s: f64 = 0.0
	for i := 0; i < n; i += 1 {
		s += a[i] * b[i]
	}
	return s
}

mat_frobenius :: proc "contextless" (n: int, A: []f64) -> f64 {
	s: f64 = 0.0
	for i := 0; i < n*n; i += 1 {
		s += A[i] * A[i]
	}
	return sqrt_f64(s)
}

// Run Arnoldi expansion from column k_start to m-1 with 2-pass Modified Gram-Schmidt (DGKS).
// Stores residual direction in V[:, m] and returns residual norm beta = ||f_m||_2.
arnoldi_expand :: proc "contextless" (ws: ^KrylovSchurWS, n: int, m: int, k_start: int) -> f64 {
	beta: f64 = 0.0
	for j := k_start; j < m; j += 1 {
		vj := ws.V[j*n : (j+1)*n]
		matvec_dense(n, ws.A[:], vj, ws.w_vec[:n])

		// 2-pass MGS orthogonalization against V[:, 0..j]
		for pass := 0; pass < 2; pass += 1 {
			for i := 0; i <= j; i += 1 {
				vi := ws.V[i*n : (i+1)*n]
				h_ij := vec_dot(n, vi, ws.w_vec[:n])
				ws.H[i*m+j] += h_ij
				for r := 0; r < n; r += 1 {
					ws.w_vec[r] -= h_ij * vi[r]
				}
			}
		}

		nrm := sqrt_f64(vec_dot(n, ws.w_vec[:n], ws.w_vec[:n]))
		if j + 1 < m {
			ws.H[(j+1)*m+j] = nrm
		} else {
			beta = nrm
		}

		next_col := ws.V[(j+1)*n : (j+2)*n]
		if nrm > 1e-15 {
			inv := 1.0 / nrm
			for r := 0; r < n; r += 1 {
				next_col[r] = ws.w_vec[r] * inv
			}
		} else {
			// Deterministic restart perturbation vector orthogonalized against V[:, 0..j]
			for r := 0; r < n; r += 1 {
				next_col[r] = sin_f64(0.71 * f64(r + j + 1)) + 0.3 * cos_f64(0.37 * f64(r + 1))
			}
			for i := 0; i <= j; i += 1 {
				vi := ws.V[i*n : (i+1)*n]
				d := vec_dot(n, vi, next_col)
				for r := 0; r < n; r += 1 { next_col[r] -= d * vi[r] }
			}
			rn := sqrt_f64(vec_dot(n, next_col, next_col))
			if rn > 0.0 {
				inv := 1.0 / rn
				for r := 0; r < n; r += 1 { next_col[r] *= inv }
			}
			if j + 1 == m { beta = 0.0 }
		}
	}
	return beta
}

// Compute right eigenvector of real Schur block S[0..k, 0..k] for real eigenvalue at col j,
// then lift to R^n via V[:, 0..k] * Q[:, 0..k] and check ||A*x - lam*x||_2.
verify_schur_eigenpairs :: proc "contextless" (
	ws: ^KrylovSchurWS,
	n: int,
	m: int,
	k_eff: int,
	normA: f64,
) -> (int, f64) {
	// Lift V_k = V[:, 0..m] * Q[:, 0..k_eff] into ritz_vec[0..n*k_eff] temporarily
	for r := 0; r < n; r += 1 {
		for c := 0; c < k_eff; c += 1 {
			acc: f64 = 0.0
			for p := 0; p < m; p += 1 {
				acc += ws.V[p*n+r] * ws.Q[p*m+c]
			}
			ws.ritz_vec[c*n+r] = acc
		}
	}

	eps := 1e-12
	y: [MAX_M]f64
	y2: [MAX_M]f64
	x_re: [MAX_N]f64
	x_im: [MAX_N]f64
	ax_re: [MAX_N]f64
	ax_im: [MAX_N]f64

	worst_res: f64 = 0.0
	idx := 0
	for idx < k_eff {
		is_2x2 := idx + 1 < k_eff && abs_f64(ws.H[(idx+1)*m+idx]) > eps * (abs_f64(ws.H[idx*m+idx]) + abs_f64(ws.H[(idx+1)*m+(idx+1)]) + 1.0)
		if !is_2x2 {
			lam := ws.H[idx*m+idx]
			ws.ritz_re[idx] = lam
			ws.ritz_im[idx] = 0.0

			// Back-substitute (S[0..idx, 0..idx] - lam*I) * y = 0 with y[idx] = 1
			for p := 0; p <= idx; p += 1 { y[p] = 0.0 }
			y[idx] = 1.0
			p := idx - 1
			for p >= 0 {
				if p > 0 && abs_f64(ws.H[p*m+(p-1)]) > eps * (abs_f64(ws.H[(p-1)*m+(p-1)]) + abs_f64(ws.H[p*m+p]) + 1.0) {
					// 2x2 block [p-1, p]
					rhs0: f64 = 0.0
					rhs1: f64 = 0.0
					for q := p + 1; q <= idx; q += 1 {
						rhs0 -= ws.H[(p-1)*m+q] * y[q]
						rhs1 -= ws.H[p*m+q] * y[q]
					}
					a00 := ws.H[(p-1)*m+(p-1)] - lam
					a01 := ws.H[(p-1)*m+p]
					a10 := ws.H[p*m+(p-1)]
					a11 := ws.H[p*m+p] - lam
					det := a00*a11 - a01*a10
					if abs_f64(det) > 1e-30 {
						y[p-1] = (rhs0*a11 - rhs1*a01) / det
						y[p]   = (a00*rhs1 - a10*rhs0) / det
					}
					p -= 2
				} else {
					rhs: f64 = 0.0
					for q := p + 1; q <= idx; q += 1 { rhs -= ws.H[p*m+q] * y[q] }
					d := ws.H[p*m+p] - lam
					y[p] = (abs_f64(d) > 1e-30) ? (rhs / d) : 0.0
					p -= 1
				}
			}
			// Lift x_re = V_k * y[0..idx]
			for r := 0; r < n; r += 1 {
				acc: f64 = 0.0
				for c := 0; c <= idx; c += 1 { acc += ws.ritz_vec[c*n+r] * y[c] }
				x_re[r] = acc
			}
			nrm := sqrt_f64(vec_dot(n, x_re[:n], x_re[:n]))
			if nrm > 0.0 {
				inv := 1.0 / nrm
				for r := 0; r < n; r += 1 { x_re[r] *= inv }
			}
			matvec_dense(n, ws.A[:], x_re[:n], ax_re[:n])
			res2: f64 = 0.0
			for r := 0; r < n; r += 1 {
				d := ax_re[r] - lam * x_re[r]
				res2 += d * d
			}
			rel := sqrt_f64(res2) / normA
			ws.ritz_res[idx] = rel
			if rel > worst_res { worst_res = rel }
			idx += 1
		} else {
			// 2x2 complex conjugate pair at [idx, idx+1]
			a := ws.H[idx*m+idx]
			b := ws.H[idx*m+(idx+1)]
			c := ws.H[(idx+1)*m+idx]
			d := ws.H[(idx+1)*m+(idx+1)]
			re := 0.5 * (a + d)
			disc := 0.25*(a-d)*(a-d) + b*c
			im := sqrt_f64(abs_f64(disc))
			ws.ritz_re[idx] = re
			ws.ritz_im[idx] = im
			ws.ritz_re[idx+1] = re
			ws.ritz_im[idx+1] = -im

			// Complex eigenvector of 2x2 block: [b, i*im - (a - re)] = [b, 0.5*(d-a) + i*im]
			for p := 0; p <= idx + 1; p += 1 { y[p] = 0.0; y2[p] = 0.0 }
			y[idx] = b
			y2[idx] = 0.0
			y[idx+1] = re - a
			y2[idx+1] = im
			// Complex back-substitution for (S - (re + i*im)*I) * (y + i*y2) = 0
			p := idx - 1
			for p >= 0 {
				if p > 0 && abs_f64(ws.H[p*m+(p-1)]) > eps * (abs_f64(ws.H[(p-1)*m+(p-1)]) + abs_f64(ws.H[p*m+p]) + 1.0) {
					// 2x2 block complex linear solve (4x4 real)
					r0_re, r0_im: f64 = 0.0, 0.0
					r1_re, r1_im: f64 = 0.0, 0.0
					for q := p + 1; q <= idx + 1; q += 1 {
						r0_re -= ws.H[(p-1)*m+q] * y[q]
						r0_im -= ws.H[(p-1)*m+q] * y2[q]
						r1_re -= ws.H[p*m+q] * y[q]
						r1_im -= ws.H[p*m+q] * y2[q]
					}
					// Solve 4x4 real system for [y[p-1], y2[p-1], y[p], y2[p]]
					M4: [16]f64
					b4 := [4]f64{r0_re, r0_im, r1_re, r1_im}
					s00 := ws.H[(p-1)*m+(p-1)] - re
					s01 := ws.H[(p-1)*m+p]
					s10 := ws.H[p*m+(p-1)]
					s11 := ws.H[p*m+p] - re
					M4 = [16]f64{
						s00,  im, s01, 0.0,
						-im, s00, 0.0, s01,
						s10, 0.0, s11,  im,
						0.0, s10, -im, s11,
					}
					for kk := 0; kk < 4; kk += 1 {
						pv := kk
						mv := abs_f64(M4[kk*4+kk])
						for ii := kk + 1; ii < 4; ii += 1 {
							if abs_f64(M4[ii*4+kk]) > mv { mv = abs_f64(M4[ii*4+kk]); pv = ii }
						}
						if mv < 1e-30 { break }
						if pv != kk {
							for jj := kk; jj < 4; jj += 1 { t := M4[kk*4+jj]; M4[kk*4+jj] = M4[pv*4+jj]; M4[pv*4+jj] = t }
							t := b4[kk]; b4[kk] = b4[pv]; b4[pv] = t
						}
						dg := M4[kk*4+kk]
						for ii := kk + 1; ii < 4; ii += 1 {
							ff := M4[ii*4+kk] / dg
							for jj := kk + 1; jj < 4; jj += 1 { M4[ii*4+jj] -= ff * M4[kk*4+jj] }
							b4[ii] -= ff * b4[kk]
						}
					}
					sol4: [4]f64
					for kk := 3; kk >= 0; kk -= 1 {
						ss := b4[kk]
						for jj := kk + 1; jj < 4; jj += 1 { ss -= M4[kk*4+jj] * sol4[jj] }
						sol4[kk] = (abs_f64(M4[kk*4+kk]) > 1e-30) ? (ss / M4[kk*4+kk]) : 0.0
					}
					y[p-1] = sol4[0]; y2[p-1] = sol4[1]; y[p] = sol4[2]; y2[p] = sol4[3]
					p -= 2
				} else {
					rhs_re, rhs_im: f64 = 0.0, 0.0
					for q := p + 1; q <= idx + 1; q += 1 {
						rhs_re -= ws.H[p*m+q] * y[q]
						rhs_im -= ws.H[p*m+q] * y2[q]
					}
					dr := ws.H[p*m+p] - re
					di := -im
					den := dr*dr + di*di
					if den > 1e-30 {
						y[p]  = (rhs_re*dr + rhs_im*di) / den
						y2[p] = (rhs_im*dr - rhs_re*di) / den
					}
					p -= 1
				}
			}

			for r := 0; r < n; r += 1 {
				ar, ai: f64 = 0.0, 0.0
				for c := 0; c <= idx + 1; c += 1 {
					vr := ws.ritz_vec[c*n+r]
					ar += vr * y[c]
					ai += vr * y2[c]
				}
				x_re[r] = ar
				x_im[r] = ai
			}
			nrm := sqrt_f64(vec_dot(n, x_re[:n], x_re[:n]) + vec_dot(n, x_im[:n], x_im[:n]))
			if nrm > 0.0 {
				inv := 1.0 / nrm
				for r := 0; r < n; r += 1 { x_re[r] *= inv; x_im[r] *= inv }
			}
			matvec_dense(n, ws.A[:], x_re[:n], ax_re[:n])
			matvec_dense(n, ws.A[:], x_im[:n], ax_im[:n])
			res2: f64 = 0.0
			for r := 0; r < n; r += 1 {
				dr := ax_re[r] - (re*x_re[r] - im*x_im[r])
				di := ax_im[r] - (re*x_im[r] + im*x_re[r])
				res2 += dr*dr + di*di
			}
			rel := sqrt_f64(res2) / normA
			ws.ritz_res[idx] = rel
			ws.ritz_res[idx+1] = rel
			if rel > worst_res { worst_res = rel }
			idx += 2
		}
	}
	return k_eff, worst_res
}

krylov_schur_solve :: proc "contextless" (
	ws: ^KrylovSchurWS,
	n: int,
	m: int,
	k_wanted: int,
	crit: SortCriterion,
	max_restarts: int,
	tol: f64,
) -> KrylovSchurResult {
	res := KrylovSchurResult{}
	normA := mat_frobenius(n, ws.A[:n*n])

	// Deterministic normalized initial Krylov vector V[:, 0]
	for i := 0; i < n; i += 1 {
		ws.V[i] = sin_f64(0.41 * f64(i + 1)) + 0.5 * cos_f64(0.19 * f64(i + 1))
	}
	nrm0 := sqrt_f64(vec_dot(n, ws.V[:n], ws.V[:n]))
	inv0 := 1.0 / nrm0
	for i := 0; i < n; i += 1 { ws.V[i] *= inv0 }

	for i := 0; i < m*m; i += 1 { ws.H[i] = 0.0 }
	k_start := 0

	for r := 0; r < max_restarts; r += 1 {
		res.restarts = r + 1
		beta := arnoldi_expand(ws, n, m, k_start)

		// Compute real Schur form H = Q * S * Q^T
		// First reduce H (if k_start > 0, H has a non-zero bulge row at k_start) to Hessenberg
		reduce_to_hessenberg(m, ws.H[:m*m], ws.Q[:m*m])
		_ = francis_qr_schur(m, ws.H[:m*m], ws.Q[:m*m])

		// Reorder wanted eigenvalues to top-left of Schur matrix
		k_eff := reorder_schur(m, k_wanted, ws.H[:m*m], ws.Q[:m*m], crit)

		// Compute updated residual row b_row = beta * e_m^T * Q
		for c := 0; c < k_eff; c += 1 {
			ws.b_row[c] = beta * ws.Q[(m-1)*m+c]
		}

		// Quick residual estimate: check max |b_row[0..k_eff]| / normA
		max_b: f64 = 0.0
		for c := 0; c < k_eff; c += 1 {
			ab := abs_f64(ws.b_row[c])
			if ab > max_b { max_b = ab }
		}

		if max_b / normA <= tol * 0.5 || r == max_restarts - 1 {
			k_chk, worst := verify_schur_eigenpairs(ws, n, m, k_eff, normA)
			res.k_conv = k_chk
			res.max_res = worst
			if worst <= tol {
				res.converged = true
				break
			}
		}

		// Thick-restart truncation:
		// V_tmp = V[:, 0..m] * Q[:, 0..k_eff]
		for row := 0; row < n; row += 1 {
			for c := 0; c < k_eff; c += 1 {
				acc: f64 = 0.0
				for p := 0; p < m; p += 1 {
					acc += ws.V[p*n+row] * ws.Q[p*m+c]
				}
				ws.V_tmp[c*n+row] = acc
			}
		}
		for c := 0; c < k_eff; c += 1 {
			for row := 0; row < n; row += 1 {
				ws.V[c*n+row] = ws.V_tmp[c*n+row]
			}
		}
		// Copy residual direction V[:, m] -> V[:, k_eff]
		for row := 0; row < n; row += 1 {
			ws.V[k_eff*n+row] = ws.V[m*n+row]
		}

		// Re-orthonormalize V[:, 0..k_eff] to prevent drift across restarts
		for c := 0; c <= k_eff; c += 1 {
			vc := ws.V[c*n : (c+1)*n]
			for p := 0; p < c; p += 1 {
				vp := ws.V[p*n : (p+1)*n]
				d := vec_dot(n, vp, vc)
				for row := 0; row < n; row += 1 { vc[row] -= d * vp[row] }
			}
			cn := sqrt_f64(vec_dot(n, vc, vc))
			if cn > 1e-15 {
				inv := 1.0 / cn
				for row := 0; row < n; row += 1 { vc[row] *= inv }
			}
		}

		// Preserve leading k_eff x k_eff Schur block in H and clear rest, placing b_row in row k_eff
		for i := 0; i < m; i += 1 {
			for j := 0; j < m; j += 1 {
				if i < k_eff && j < k_eff {
					// keep H[i*m+j]
				} else if i == k_eff && j < k_eff {
					ws.H[i*m+j] = ws.b_row[j]
				} else {
					ws.H[i*m+j] = 0.0
				}
			}
		}
		k_start = k_eff
	}
	return res
}
