package main

import "core:math"
import "core:simd"

F64x2 :: #simd[2]f64

CoxResult :: struct {
	beta:       [MAX_COVS]f64,
	se:         [MAX_COVS]f64,
	loglik_0:   f64,
	loglik_opt: f64,
	lrt_chi2:   f64,
	c_index:    f64,
	iters:      i32,
	converged:  bool,
}

// SIMD128 dot product of two MAX_COVS (= 8) f64 covariate vectors.
dot_covs_simd :: proc "contextless" (a, b: ^[MAX_COVS]f64) -> f64 {
	acc := F64x2{0.0, 0.0}
	for k := 0; k < MAX_COVS; k += 2 {
		va := F64x2{a[k], a[k + 1]}
		vb := F64x2{b[k], b[k + 1]}
		acc += va * vb
	}
	arr := simd.to_array(acc)
	return arr[0] + arr[1]
}

// SIMD128 accumulate S1 += w * x and S2[row] += (w * x[row]) * x
accum_risk_simd :: proc "contextless" (
	w: f64,
	x: ^[MAX_COVS]f64,
	s1: ^[MAX_COVS]f64,
	s2: ^[MAX_COVS][MAX_COVS]f64,
	p: int,
) {
	vw := F64x2{w, w}
	for j := 0; j < p; j += 2 {
		vx := F64x2{x[j], x[j + 1]}
		vs1 := F64x2{s1[j], s1[j + 1]}
		upd := vs1 + vw * vx
		arr := simd.to_array(upd)
		s1[j] = arr[0]
		s1[j + 1] = arr[1]
	}
	for r := 0; r < p; r += 1 {
		wr := F64x2{w * x[r], w * x[r]}
		for c := 0; c < p; c += 2 {
			vc := F64x2{x[c], x[c + 1]}
			cur := F64x2{s2[r][c], s2[r][c + 1]}
			upd := cur + wr * vc
			arr := simd.to_array(upd)
			s2[r][c] = arr[0]
			s2[r][c + 1] = arr[1]
		}
	}
}

// Evaluate Breslow partial log-likelihood, score vector U, and Fisher information I.
eval_cox_breslow :: proc "contextless" (
	subs: []Subject,
	p: int,
	beta: ^[MAX_COVS]f64,
	score: ^[MAX_COVS]f64,
	info: ^[MAX_COVS][MAX_COVS]f64,
	eta_buf: ^[MAX_OBS]f64,
) -> f64 {
	n := len(subs)
	max_eta: f64 = -1.0e300
	for i := 0; i < n; i += 1 {
		eta := dot_covs_simd(beta, &subs[i].x)
		if eta > 50.0 {
			eta = 50.0
		} else if eta < -50.0 {
			eta = -50.0
		}
		eta_buf[i] = eta
		if eta > max_eta {
			max_eta = eta
		}
	}

	for r := 0; r < p; r += 1 {
		score[r] = 0.0
		for c := 0; c < p; c += 1 {
			info[r][c] = 0.0
		}
	}

	s0 := 0.0
	s1: [MAX_COVS]f64
	s2: [MAX_COVS][MAX_COVS]f64
	loglik := 0.0

	// Scan from largest time down to smallest time so risk set accumulates in O(N).
	// Handle tied event times via Breslow approximation.
	idx := n - 1
	for idx >= 0 {
		t_cur := subs[idx].time
		// Find start of tied block [blk_start .. idx]
		blk_start := idx
		for blk_start > 0 && subs[blk_start - 1].time == t_cur {
			blk_start -= 1
		}

		// Add all subjects in [blk_start .. idx] to the risk set first
		d_k := 0
		x_event_sum: [MAX_COVS]f64
		eta_event_sum := 0.0
		for j := blk_start; j <= idx; j += 1 {
			w := pure_exp(eta_buf[j] - max_eta)
			s0 += w
			accum_risk_simd(w, &subs[j].x, &s1, &s2, p)
			if subs[j].event != 0 {
				d_k += 1
				eta_event_sum += eta_buf[j]
				for r := 0; r < p; r += 1 {
					x_event_sum[r] += subs[j].x[r]
				}
			}
		}

		if d_k > 0 && s0 > 1.0e-300 {
			dk := f64(d_k)
			log_s0 := pure_ln(s0) + max_eta
			loglik += eta_event_sum - dk * log_s0

			mean_x: [MAX_COVS]f64
			inv_s0 := 1.0 / s0
			for r := 0; r < p; r += 1 {
				mean_x[r] = s1[r] * inv_s0
				score[r] += x_event_sum[r] - dk * mean_x[r]
			}
			for r := 0; r < p; r += 1 {
				for c := 0; c < p; c += 1 {
					cov_rc := s2[r][c] * inv_s0 - mean_x[r] * mean_x[c]
					info[r][c] += dk * cov_rc
				}
			}
		}

		idx = blk_start - 1
	}

	return loglik
}

solve_spd_linear :: proc "contextless" (
	a_in: ^[MAX_COVS][MAX_COVS]f64,
	b_in: ^[MAX_COVS]f64,
	p: int,
	x_out: ^[MAX_COVS]f64,
	inv_diag: ^[MAX_COVS]f64,
) -> bool {
	// Gaussian elimination with partial pivoting + inverse diagonal extraction for SEs
	aug: [MAX_COVS][2 * MAX_COVS]f64
	for r := 0; r < p; r += 1 {
		for c := 0; c < p; c += 1 {
			aug[r][c] = a_in[r][c]
			aug[r][p + c] = 1.0 if r == c else 0.0
		}
		aug[r][r] += 1.0e-9 // tiny Levenberg-Marquardt ridge for strict SPD safety
		x_out[r] = b_in[r]
	}

	rhs: [MAX_COVS]f64
	for r := 0; r < p; r += 1 {
		rhs[r] = b_in[r]
	}

	for k := 0; k < p; k += 1 {
		piv := k
		max_v := math.abs(aug[k][k])
		for i := k + 1; i < p; i += 1 {
			v := math.abs(aug[i][k])
			if v > max_v {
				max_v = v
				piv = i
			}
		}
		if max_v < 1.0e-14 {
			return false
		}
		if piv != k {
			for j := 0; j < 2 * p; j += 1 {
				tmp := aug[k][j]
				aug[k][j] = aug[piv][j]
				aug[piv][j] = tmp
			}
			tb := rhs[k]
			rhs[k] = rhs[piv]
			rhs[piv] = tb
		}
		diag := aug[k][k]
		inv_d := 1.0 / diag
		for j := 0; j < 2 * p; j += 1 {
			aug[k][j] *= inv_d
		}
		rhs[k] *= inv_d

		for i := 0; i < p; i += 1 {
			if i == k {
				continue
			}
			f := aug[i][k]
			if f != 0.0 {
				for j := 0; j < 2 * p; j += 1 {
					aug[i][j] -= f * aug[k][j]
				}
				rhs[i] -= f * rhs[k]
			}
		}
	}

	for r := 0; r < p; r += 1 {
		x_out[r] = rhs[r]
		inv_diag[r] = aug[r][p + r]
	}
	return true
}

compute_c_index :: proc "contextless" (subs: []Subject, beta: ^[MAX_COVS]f64) -> f64 {
	n := len(subs)
	risk: [MAX_OBS]f64
	for i := 0; i < n; i += 1 {
		risk[i] = dot_covs_simd(beta, &subs[i].x)
	}
	concordant := 0.0
	permissible := 0.0
	for i := 0; i < n; i += 1 {
		if subs[i].event == 0 {
			continue
		}
		ti := subs[i].time
		ri := risk[i]
		for j := i + 1; j < n; j += 1 {
			if subs[j].time == ti {
				if subs[j].event == 0 {
					permissible += 1.0
					if ri > risk[j] {
						concordant += 1.0
					} else if ri == risk[j] {
						concordant += 0.5
					}
				}
			} else {
				permissible += 1.0
				if ri > risk[j] {
					concordant += 1.0
				} else if ri == risk[j] {
					concordant += 0.5
				}
			}
		}
	}
	return concordant / permissible if permissible > 0.0 else 0.5
}

fit_cox_ph :: proc "contextless" (subs: []Subject, p: int) -> CoxResult {
	res: CoxResult
	score: [MAX_COVS]f64
	info: [MAX_COVS][MAX_COVS]f64
	delta: [MAX_COVS]f64
	inv_diag: [MAX_COVS]f64
	eta_buf: [MAX_OBS]f64

	ll_cur := eval_cox_breslow(subs, p, &res.beta, &score, &info, &eta_buf)
	res.loglik_0 = ll_cur

	for iter := 0; iter < 30; iter += 1 {
		res.iters = i32(iter + 1)
		max_g := 0.0
		for r := 0; r < p; r += 1 {
			g := math.abs(score[r])
			if g > max_g {
				max_g = g
			}
		}
		if max_g < 1.0e-8 {
			res.converged = true
			break
		}

		if !solve_spd_linear(&info, &score, p, &delta, &inv_diag) {
			break
		}

		// Step-halving backtracking line search ensuring partial log-likelihood increases
		step := 1.0
		accepted := false
		cand_beta: [MAX_COVS]f64
		for _ls := 0; _ls < 12; _ls += 1 {
			for r := 0; r < p; r += 1 {
				cand_beta[r] = res.beta[r] + step * delta[r]
			}
			ll_try := eval_cox_breslow(subs, p, &cand_beta, &score, &info, &eta_buf)
			if ll_try >= ll_cur - 1.0e-10 {
				for r := 0; r < p; r += 1 {
					res.beta[r] = cand_beta[r]
				}
				ll_cur = ll_try
				accepted = true
				break
			}
			step *= 0.5
		}
		if !accepted {
			break
		}
		if step * max_g < 1.0e-10 {
			res.converged = true
			break
		}
	}

	ll_final := eval_cox_breslow(subs, p, &res.beta, &score, &info, &eta_buf)
	_ = solve_spd_linear(&info, &score, p, &delta, &inv_diag)
	for r := 0; r < p; r += 1 {
		res.se[r] = math.sqrt(inv_diag[r]) if inv_diag[r] > 0.0 else 0.0
	}
	res.loglik_opt = ll_final
	res.lrt_chi2 = 2.0 * (ll_final - res.loglik_0)
	res.c_index = compute_c_index(subs, &res.beta)
	return res
}
