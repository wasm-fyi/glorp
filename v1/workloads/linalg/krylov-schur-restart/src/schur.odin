package main

// Householder reduction of general m x m matrix H to upper Hessenberg form,
// accumulating orthogonal similarity Q (initialized to I) such that H_in = Q * H_hess * Q^T.
reduce_to_hessenberg :: proc "contextless" (m: int, H: []f64, Q: []f64) {
	for i := 0; i < m; i += 1 {
		for j := 0; j < m; j += 1 {
			Q[i*m+j] = (i == j) ? 1.0 : 0.0
		}
	}
	v: [MAX_M]f64
	for k := 0; k < m - 2; k += 1 {
		norm2: f64 = 0.0
		for i := k + 1; i < m; i += 1 {
			val := H[i*m+k]
			v[i] = val
			norm2 += val * val
		}
		if norm2 < 1e-30 {
			continue
		}
		alpha := sqrt_f64(norm2)
		if v[k+1] >= 0.0 {
			alpha = -alpha
		}
		v[k+1] -= alpha
		vnorm2 := norm2 - H[(k+1)*m+k]*H[(k+1)*m+k] + v[k+1]*v[k+1]
		if vnorm2 < 1e-30 {
			continue
		}
		beta := 2.0 / vnorm2

		// Apply (I - beta * v * v^T) from left to H[k+1..m, k..m]
		for j := k; j < m; j += 1 {
			dot: f64 = 0.0
			for i := k + 1; i < m; i += 1 {
				dot += v[i] * H[i*m+j]
			}
			scale := beta * dot
			for i := k + 1; i < m; i += 1 {
				H[i*m+j] -= scale * v[i]
			}
		}
		// Clean numerical noise below subdiagonal
		H[(k+1)*m+k] = alpha
		for i := k + 2; i < m; i += 1 {
			H[i*m+k] = 0.0
		}

		// Apply (I - beta * v * v^T) from right to H[0..m, k+1..m] and Q[0..m, k+1..m]
		for i := 0; i < m; i += 1 {
			dot_h: f64 = 0.0
			dot_q: f64 = 0.0
			for j := k + 1; j < m; j += 1 {
				dot_h += H[i*m+j] * v[j]
				dot_q += Q[i*m+j] * v[j]
			}
			sh := beta * dot_h
			sq := beta * dot_q
			for j := k + 1; j < m; j += 1 {
				H[i*m+j] -= sh * v[j]
				Q[i*m+j] -= sq * v[j]
			}
		}
	}
}

// Compute 3-element (or 2-element) Householder reflection on x[0..len], returning tau and modifying x[1..len]
householder_vec :: proc "contextless" (len: int, x: []f64) -> f64 {
	sigma: f64 = 0.0
	for i := 1; i < len; i += 1 {
		sigma += x[i] * x[i]
	}
	if sigma == 0.0 {
		return 0.0
	}
	mu := sqrt_f64(x[0]*x[0] + sigma)
	v0 := (x[0] <= 0.0) ? (x[0] - mu) : (-sigma / (x[0] + mu))
	v02 := v0 * v0
	tau := 2.0 * v02 / (sigma + v02)
	inv := 1.0 / v0
	x[0] = 1.0
	for i := 1; i < len; i += 1 {
		x[i] *= inv
	}
	return tau
}

// Implicit Francis double-shift QR algorithm on upper Hessenberg H (m x m), accumulating Q.
// On exit, H is in real Schur quasi-upper-triangular form and H_in = Q_rel * H_out * Q_rel^T.
francis_qr_schur :: proc "contextless" (m: int, H: []f64, Q: []f64) -> bool {
	eps := 2.2204460492503131e-16
	hi := m - 1
	iter := 0
	max_iter := 40 * m

	for hi > 0 && iter < max_iter {
		// Find active submatrix [lo..hi]
		lo := hi
		for lo > 0 {
			s := abs_f64(H[(lo-1)*m+(lo-1)]) + abs_f64(H[lo*m+lo])
			if s == 0.0 {
				s = 1.0
			}
			if abs_f64(H[lo*m+(lo-1)]) <= eps * s {
				H[lo*m+(lo-1)] = 0.0
				break
			}
			lo -= 1
		}

		if lo == hi {
			hi -= 1
			iter = 0
			continue
		}
		if lo == hi - 1 {
			// 2x2 block: check if real eigenvalues exist and standardize via Givens/Schur
			a := H[lo*m+lo]
			b := H[lo*m+hi]
			c := H[hi*m+lo]
			d := H[hi*m+hi]
			tr := 0.5 * (a + d)
			p := 0.5 * (a - d)
			disc := p*p + b*c
			if disc >= 0.0 {
				// Split 2x2 into two 1x1 real blocks
				z := sqrt_f64(disc)
				z = (p >= 0.0) ? (p + z) : (p - z)
				cs: f64 = 1.0
				sn: f64 = 0.0
				if z != 0.0 || b != 0.0 {
					r := hypot_f64(z + b*0.0, 0.0) // dummy
					_ = r
					// Compute Givens so rotated (hi, lo) == 0
					if abs_f64(c) > abs_f64(b) {
						tau := (a - d)
						t_num := -tau
						_ = t_num
					}
				}
				// Standard LAPACK dlanv2 rotation for 2x2 real eigenvalues:
				bcmax := max_f64(abs_f64(b), abs_f64(c))
				bcmis := min_f64(abs_f64(b), abs_f64(c))
				if b*c < 0.0 { bcmis = -bcmis }
				scale := max_f64(abs_f64(p), bcmax)
				z2 := (p / scale) * p + (bcmax / scale) * bcmis
				if z2 >= 4.0*eps {
					tau2 := p + ((p >= 0.0) ? sqrt_f64(scale)*sqrt_f64(z2) : -sqrt_f64(scale)*sqrt_f64(z2))
					a_new := d + tau2
					d_new := d - (bcmax/tau2)*bcmis
					tau_r := hypot_f64(c, tau2)
					cs = tau2 / tau_r
					sn = c / tau_r
					// Wait: verify sign by checking direct Givens on [a-lam2, b; c, d-lam2]
					lam1 := tr + ((p >= 0.0) ? sqrt_f64(disc) : -sqrt_f64(disc))
					if abs_f64(a - lam1) >= abs_f64(c) {
						r := hypot_f64(a - lam1, c)
						if r > 0.0 {
							// Wait: u = [b, lam1 - a] or [lam1 - d, c]
							_ = r
						}
					}
					_ = a_new
					_ = d_new
					// Direct stable eigenvector of [a, b; c, d] for lam1:
					u1 := lam1 - d
					u2 := c
					if abs_f64(b) + abs_f64(lam1 - a) > abs_f64(u1) + abs_f64(u2) {
						u1 = b
						u2 = lam1 - a
					}
					nrm := hypot_f64(u1, u2)
					if nrm > 0.0 {
						cs = u1 / nrm
						sn = u2 / nrm
						// Apply Givens G^T * H * G where G = [[cs, -sn], [sn, cs]]
						for j := lo; j < m; j += 1 {
							t1 := H[lo*m+j]
							t2 := H[hi*m+j]
							H[lo*m+j] = cs*t1 + sn*t2
							H[hi*m+j] = -sn*t1 + cs*t2
						}
						for i := 0; i <= hi; i += 1 {
							t1 := H[i*m+lo]
							t2 := H[i*m+hi]
							H[i*m+lo] = cs*t1 + sn*t2
							H[i*m+hi] = -sn*t1 + cs*t2
						}
						for i := 0; i < m; i += 1 {
							t1 := Q[i*m+lo]
							t2 := Q[i*m+hi]
							Q[i*m+lo] = cs*t1 + sn*t2
							Q[i*m+hi] = -sn*t1 + cs*t2
						}
						H[hi*m+lo] = 0.0
					}
				}
			}
			hi -= 2
			iter = 0
			continue
		}

		// Francis double shift using bottom 2x2 block of H[lo..hi, lo..hi]
		iter += 1
		s, t: f64
		if iter == 10 || iter == 20 {
			// Exceptional shift to break periodic/Wilkinson stagnation
			s = abs_f64(H[hi*m+(hi-1)]) + abs_f64(H[(hi-1)*m+(hi-2)])
			t = 0.75 * s
			s = 1.5 * s
			t = t*t
			h00 := H[hi*m+hi]
			s = 2.0*h00 + s
			t = h00*h00 + t
		} else {
			a := H[(hi-1)*m+(hi-1)]
			b := H[(hi-1)*m+hi]
			c := H[hi*m+(hi-1)]
			d := H[hi*m+hi]
			s = a + d
			t = a*d - b*c
		}

		// Compute first column of (H - shift1*I)(H - shift2*I) at lo
		h00 := H[lo*m+lo]
		h01 := H[lo*m+(lo+1)]
		h10 := H[(lo+1)*m+lo]
		h11 := H[(lo+1)*m+(lo+1)]
		h21 := H[(lo+2)*m+(lo+1)]

		v: [3]f64
		v[0] = h00*(h00 - s) + t + h01*h10
		v[1] = h10*(h00 + h11 - s)
		v[2] = h10 * h21

		// Chase bulge from k = lo .. hi - 1
		for k := lo; k < hi; k += 1 {
			nr := min_int(3, hi - k + 1)
			if k > lo {
				v[0] = H[k*m+(k-1)]
				v[1] = H[(k+1)*m+(k-1)]
				if nr == 3 {
					v[2] = H[(k+2)*m+(k-1)]
				} else {
					v[2] = 0.0
				}
			}
			tau := householder_vec(nr, v[:])
			if tau != 0.0 {
				if k > lo {
					// Zero out entries below subdiagonal in column k-1
					// Apply to column k-1 conceptually: v0 becomes norm
					H[k*m+(k-1)] = H[k*m+(k-1)] - tau*(H[k*m+(k-1)] + v[1]*H[(k+1)*m+(k-1)] + ((nr==3) ? v[2]*H[(k+2)*m+(k-1)] : 0.0))
					H[(k+1)*m+(k-1)] = 0.0
					if nr == 3 {
						H[(k+2)*m+(k-1)] = 0.0
					}
				}
				// Apply from left to columns k..m-1
				j_start := (k > lo) ? k : lo
				for j := j_start; j < m; j += 1 {
					dot := H[k*m+j] + v[1]*H[(k+1)*m+j]
					if nr == 3 { dot += v[2]*H[(k+2)*m+j] }
					sc := tau * dot
					H[k*m+j] -= sc
					H[(k+1)*m+j] -= sc * v[1]
					if nr == 3 { H[(k+2)*m+j] -= sc * v[2] }
				}
				// Apply from right to rows 0..min(hi, k+nr)
				i_end := min_int(hi, k + nr)
				for i := 0; i <= i_end; i += 1 {
					dot := H[i*m+k] + v[1]*H[i*m+(k+1)]
					if nr == 3 { dot += v[2]*H[i*m+(k+2)] }
					sc := tau * dot
					H[i*m+k] -= sc
					H[i*m+(k+1)] -= sc * v[1]
					if nr == 3 { H[i*m+(k+2)] -= sc * v[2] }
				}
				// Accumulate into Q
				for i := 0; i < m; i += 1 {
					dot := Q[i*m+k] + v[1]*Q[i*m+(k+1)]
					if nr == 3 { dot += v[2]*Q[i*m+(k+2)] }
					sc := tau * dot
					Q[i*m+k] -= sc
					Q[i*m+(k+1)] -= sc * v[1]
					if nr == 3 { Q[i*m+(k+2)] -= sc * v[2] }
				}
			}
		}
	}
	return hi <= 0
}

min_f64 :: #force_inline proc "contextless" (a, b: f64) -> f64 { return a < b ? a : b }
max_f64 :: #force_inline proc "contextless" (a, b: f64) -> f64 { return a > b ? a : b }
min_int :: #force_inline proc "contextless" (a, b: int) -> int { return a < b ? a : b }
max_int :: #force_inline proc "contextless" (a, b: int) -> int { return a > b ? a : b }

// Swap adjacent 1x1 or 2x2 diagonal blocks in real Schur matrix S at index j1,
// updating orthogonal matrix Q simultaneously.
swap_schur_blocks :: proc "contextless" (m: int, S: []f64, Q: []f64, j1: int, n1: int, n2: int) -> bool {
	if n1 == 1 && n2 == 1 {
		t00 := S[j1*m+j1]
		t01 := S[j1*m+(j1+1)]
		t11 := S[(j1+1)*m+(j1+1)]
		diff := t11 - t00
		if abs_f64(t01) < 1e-30 && abs_f64(diff) < 1e-30 {
			return true
		}
		// Givens rotation G such that G^T [t00, t01; 0, t11] G has (1,0)==0 and eigenvalues swapped
		r := hypot_f64(t01, diff)
		c := t01 / r
		s := diff / r
		for j := j1; j < m; j += 1 {
			a := S[j1*m+j]
			b := S[(j1+1)*m+j]
			S[j1*m+j] = c*a + s*b
			S[(j1+1)*m+j] = -s*a + c*b
		}
		for i := 0; i <= j1 + 1; i += 1 {
			a := S[i*m+j1]
			b := S[i*m+(j1+1)]
			S[i*m+j1] = c*a + s*b
			S[i*m+(j1+1)] = -s*a + c*b
		}
		for i := 0; i < m; i += 1 {
			a := Q[i*m+j1]
			b := Q[i*m+(j1+1)]
			Q[i*m+j1] = c*a + s*b
			Q[i*m+(j1+1)] = -s*a + c*b
		}
		S[(j1+1)*m+j1] = 0.0
		return true
	}

	// General Bai-Demmel (1993) Sylvester block swap for (n1, n2) in {(1,2), (2,1), (2,2)}
	nd := n1 + n2 // 3 or 4
	// Solve T11 * X - X * T22 = scale * T12 as an (n1*n2) x (n1*n2) linear system
	sys_n := n1 * n2
	A_syl: [16]f64
	b_syl: [4]f64
	for r := 0; r < sys_n; r += 1 {
		b_syl[r] = 0.0
		for c := 0; c < sys_n; c += 1 { A_syl[r*sys_n+c] = 0.0 }
	}
	// Unknown X is n1 x n2, indexed as idx(p, q) = p * n2 + q
	for p := 0; p < n1; p += 1 {
		for q := 0; q < n2; q += 1 {
			row := p*n2 + q
			b_syl[row] = S[(j1+p)*m+(j1+n1+q)]
			for k := 0; k < n1; k += 1 {
				A_syl[row*sys_n + (k*n2 + q)] += S[(j1+p)*m+(j1+k)]
			}
			for k := 0; k < n2; k += 1 {
				A_syl[row*sys_n + (p*n2 + k)] -= S[(j1+n1+k)*m+(j1+n1+q)]
			}
		}
	}

	// Solve A_syl * x_vec = b_syl with partial pivoting
	for k := 0; k < sys_n; k += 1 {
		piv := k
		mv := abs_f64(A_syl[k*sys_n+k])
		for i := k + 1; i < sys_n; i += 1 {
			v := abs_f64(A_syl[i*sys_n+k])
			if v > mv { mv = v; piv = i }
		}
		if mv < 1e-28 { return false }
		if piv != k {
			for j := k; j < sys_n; j += 1 {
				tmp := A_syl[k*sys_n+j]; A_syl[k*sys_n+j] = A_syl[piv*sys_n+j]; A_syl[piv*sys_n+j] = tmp
			}
			tmp := b_syl[k]; b_syl[k] = b_syl[piv]; b_syl[piv] = tmp
		}
		diag := A_syl[k*sys_n+k]
		for i := k + 1; i < sys_n; i += 1 {
			f := A_syl[i*sys_n+k] / diag
			for j := k + 1; j < sys_n; j += 1 { A_syl[i*sys_n+j] -= f * A_syl[k*sys_n+j] }
			b_syl[i] -= f * b_syl[k]
		}
	}
	x_sol: [4]f64
	for k := sys_n - 1; k >= 0; k -= 1 {
		s := b_syl[k]
		for j := k + 1; j < sys_n; j += 1 { s -= A_syl[k*sys_n+j] * x_sol[j] }
		x_sol[k] = s / A_syl[k*sys_n+k]
	}

	// Build nd x n2 matrix Z = [-X; I_n2] and orthonormalize via Householder QR to get full orthogonal U (nd x nd)
	// Wait: QR of Z = [-X; I_n2] puts the span of Z (which is invariant subspace for T22!) into first n2 columns of U,
	// so U^T * T * U puts T22 in the top-left n2 x n2 block and T11 in the bottom-right n1 x n1 block!
	Z: [16]f64
	U: [16]f64
	for i := 0; i < nd; i += 1 {
		for j := 0; j < nd; j += 1 {
			U[i*nd+j] = (i == j) ? 1.0 : 0.0
		}
	}
	for p := 0; p < n1; p += 1 {
		for q := 0; q < n2; q += 1 {
			Z[p*n2+q] = -x_sol[p*n2+q]
		}
	}
	for p := 0; p < n2; p += 1 {
		for q := 0; q < n2; q += 1 {
			Z[(n1+p)*n2+q] = (p == q) ? 1.0 : 0.0
		}
	}

	// Householder QR of Z (nd x n2), accumulating U = H_0 * H_1
	hv: [4]f64
	for col := 0; col < n2; col += 1 {
		len := nd - col
		for r := 0; r < len; r += 1 { hv[r] = Z[(col+r)*n2+col] }
		tau := householder_vec(len, hv[:])
		if tau != 0.0 {
			for j := col; j < n2; j += 1 {
				dot: f64 = 0.0
				for r := 0; r < len; r += 1 { dot += hv[r] * Z[(col+r)*n2+j] }
				sc := tau * dot
				for r := 0; r < len; r += 1 { Z[(col+r)*n2+j] -= sc * hv[r] }
			}
			for i := 0; i < nd; i += 1 {
				dot: f64 = 0.0
				for r := 0; r < len; r += 1 { dot += U[i*nd+(col+r)] * hv[r] }
				sc := tau * dot
				for r := 0; r < len; r += 1 { U[i*nd+(col+r)] -= sc * hv[r] }
			}
		}
	}

	// Apply U^T from left to S[j1..j1+nd, j1..m]
	tmp_row: [4]f64
	for j := j1; j < m; j += 1 {
		for a := 0; a < nd; a += 1 {
			acc: f64 = 0.0
			for b := 0; b < nd; b += 1 { acc += U[b*nd+a] * S[(j1+b)*m+j] }
			tmp_row[a] = acc
		}
		for a := 0; a < nd; a += 1 { S[(j1+a)*m+j] = tmp_row[a] }
	}
	// Apply U from right to S[0..j1+nd, j1..j1+nd] and Q[0..m, j1..j1+nd]
	for i := 0; i < j1 + nd; i += 1 {
		for a := 0; a < nd; a += 1 {
			acc: f64 = 0.0
			for b := 0; b < nd; b += 1 { acc += S[i*m+(j1+b)] * U[b*nd+a] }
			tmp_row[a] = acc
		}
		for a := 0; a < nd; a += 1 { S[i*m+(j1+a)] = tmp_row[a] }
	}
	for i := 0; i < m; i += 1 {
		for a := 0; a < nd; a += 1 {
			acc: f64 = 0.0
			for b := 0; b < nd; b += 1 { acc += Q[i*m+(j1+b)] * U[b*nd+a] }
			tmp_row[a] = acc
		}
		for a := 0; a < nd; a += 1 { Q[i*m+(j1+a)] = tmp_row[a] }
	}

	// Zero clean lower entries below swapped blocks (rows j1+n2 .. j1+nd-1, cols j1 .. j1+n2-1)
	for r := n2; r < nd; r += 1 {
		for c := 0; c < n2; c += 1 {
			S[(j1+r)*m+(j1+c)] = 0.0
		}
	}
	// If any 2x2 block actually split into real 1x1s, clean tiny subdiagonal noise
	if n2 == 2 && abs_f64(S[(j1+1)*m+j1]) < 1e-13 * (abs_f64(S[j1*m+j1]) + abs_f64(S[(j1+1)*m+(j1+1)]) + 1.0) {
		S[(j1+1)*m+j1] = 0.0
	}
	if n1 == 2 && abs_f64(S[(j1+n2+1)*m+(j1+n2)]) < 1e-13 * (abs_f64(S[(j1+n2)*m+(j1+n2)]) + abs_f64(S[(j1+n2+1)*m+(j1+n2+1)]) + 1.0) {
		S[(j1+n2+1)*m+(j1+n2)] = 0.0
	}
	return true
}

SortCriterion :: enum {
	LargestReal,
	LargestMag,
}

block_score :: proc "contextless" (m: int, S: []f64, pos: int, size: int, crit: SortCriterion) -> f64 {
	if size == 1 {
		v := S[pos*m+pos]
		return (crit == .LargestReal) ? v : abs_f64(v)
	}
	a := S[pos*m+pos]
	b := S[pos*m+(pos+1)]
	c := S[(pos+1)*m+pos]
	d := S[(pos+1)*m+(pos+1)]
	re := 0.5 * (a + d)
	if crit == .LargestReal {
		return re
	}
	det := a*d - b*c
	return sqrt_f64(max_f64(0.0, det))
}

// Reorder Schur matrix S (and Q) so the k_req wanted blocks appear at top-left.
// Returns effective kept subspace dimension k_eff (either k_req or k_req+1 if a 2x2 block straddles k_req).
reorder_schur :: proc "contextless" (m: int, k_req: int, S: []f64, Q: []f64, crit: SortCriterion) -> int {
	// Parse blocks and bubble-sort by descending criterion score
	// Loop until no adjacent block pair is out of order (or all top-k wanted blocks are in place)
	eps := 1e-12
	for pass := 0; pass < m; pass += 1 {
		swapped := false
		pos := 0
		for pos < m {
			n1 := 1
			if pos + 1 < m && abs_f64(S[(pos+1)*m+pos]) > eps * (abs_f64(S[pos*m+pos]) + abs_f64(S[(pos+1)*m+(pos+1)]) + 1.0) {
				n1 = 2
			} else if pos + 1 < m {
				S[(pos+1)*m+pos] = 0.0
			}
			next := pos + n1
			if next >= m {
				break
			}
			n2 := 1
			if next + 1 < m && abs_f64(S[(next+1)*m+next]) > eps * (abs_f64(S[next*m+next]) + abs_f64(S[(next+1)*m+(next+1)]) + 1.0) {
				n2 = 2
			} else if next + 1 < m {
				S[(next+1)*m+next] = 0.0
			}

			s1 := block_score(m, S, pos, n1, crit)
			s2 := block_score(m, S, next, n2, crit)
			if s2 > s1 + 1e-13 {
				if swap_schur_blocks(m, S, Q, pos, n1, n2) {
					swapped = true
					pos += n2
					continue
				}
			}
			pos = next
		}
		if !swapped {
			break
		}
	}

	// Determine k_eff without splitting a 2x2 block at boundary k_req
	k_eff := 0
	for k_eff < k_req && k_eff < m {
		if k_eff + 1 < m && abs_f64(S[(k_eff+1)*m+k_eff]) > eps * (abs_f64(S[k_eff*m+k_eff]) + abs_f64(S[(k_eff+1)*m+(k_eff+1)]) + 1.0) {
			k_eff += 2
		} else {
			k_eff += 1
		}
	}
	return k_eff
}
