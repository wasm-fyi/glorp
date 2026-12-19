package main

// Initializes solver at t0 with initial state y0 and estimates initial step h0.
bdf_init :: proc "contextless" (s: ^Bdf_Solver, sys: Chem_System_Id, y0: ^[MAX_DIM]f64, t0, t1, rtol, atol: f64) {
	s.sys = sys
	s.dim = system_dim(sys)
	s.t = t0
	s.q = 1
	s.q_wait = 2
	s.rtol = rtol
	s.atol = atol
	s.h_min = 1.0e-13 * w_max(1.0, w_abs(t1 - t0))
	s.h_max = w_abs(t1 - t0) * 0.2
	s.j_cur = false
	s.steps_since_j = 0
	s.gamma_lu = 0.0
	s.stats = Solver_Stats{max_ord = 1}

	for i := 0; i < MAX_DIM; i += 1 {
		s.y_cur[i] = y0[i]
		s.acn[i] = 0.0
		s.acn_prev[i] = 0.0
		for k := 0; k <= MAX_ORDER; k += 1 {
			s.z[k][i] = 0.0
		}
	}

	eval_rhs(sys, t0, &s.y_cur, &s.f_cur)
	s.stats.nfevals += 1

	for i := 0; i < s.dim; i += 1 {
		s.ewt[i] = 1.0 / (rtol * w_abs(s.y_cur[i]) + atol)
	}

	// Estimate initial step size h0 from ||f(t0, y0)||_WRMS and tolerance
	fnorm := wrms_norm(&s.f_cur, &s.ewt, s.dim)
	h0 := 1.0e-6
	if fnorm > 1.0e-12 {
		h0 = 0.5 / fnorm
	} else {
		h0 = 1.0e-3 * w_abs(t1 - t0)
	}
	h0 = w_clamp(h0, 1.0e-9, w_min(1.0e-2, 0.01 * w_abs(t1 - t0)))
	s.h = h0

	for i := 0; i < s.dim; i += 1 {
		s.z[0][i] = s.y_cur[i]
		s.z[1][i] = s.h * s.f_cur[i]
	}
}

update_ewt :: proc "contextless" (s: ^Bdf_Solver) {
	for i := 0; i < s.dim; i += 1 {
		s.ewt[i] = 1.0 / (s.rtol * w_abs(s.z[0][i]) + s.atol)
	}
}

// Computes finite-difference Jacobian J = df/dy into s.jac
compute_jacobian_fd :: proc "contextless" (s: ^Bdf_Solver, t_next: f64) {
	n := s.dim
	eval_rhs(s.sys, t_next, &s.y_cur, &s.f_cur)
	s.stats.nfevals += 1

	uround :: 2.220446049250313e-16
	srur := w_sqrt(uround)
	fnorm := wrms_norm(&s.f_cur, &s.ewt, n)
	min_inc := srur * w_max(1.0, s.h * fnorm)

	for col := 0; col < n; col += 1 {
		y_save := s.y_cur[col]
		r_inc := w_max(srur * w_abs(y_save), min_inc / s.ewt[col])
		s.y_cur[col] = y_save + r_inc
		eval_rhs(s.sys, t_next, &s.y_cur, &s.f_pert)
		s.stats.nfevals += 1
		s.y_cur[col] = y_save

		inv_inc := 1.0 / r_inc
		for row := 0; row < n; row += 1 {
			s.jac[row * MAX_DIM + col] = (s.f_pert[row] - s.f_cur[row]) * inv_inc
		}
	}
	s.stats.njevals += 1
	s.j_cur = true
	s.steps_since_j = 0
}

// Builds M = I - gamma*h*J and factors LU
setup_newton_matrix :: proc "contextless" (s: ^Bdf_Solver, t_next: f64, force_jac: bool) -> bool {
	if force_jac || !s.j_cur || s.steps_since_j >= 25 {
		compute_jacobian_fd(s, t_next)
	}

	gh := BDF_GAMMA[s.q] * s.h
	n := s.dim
	for r := 0; r < n; r += 1 {
		for c := 0; c < n; c += 1 {
			val := -gh * s.jac[r * MAX_DIM + c]
			if r == c {
				val += 1.0
			}
			s.lu_mat[r * MAX_DIM + c] = val
		}
	}

	s.stats.nlu += 1
	s.gamma_lu = gh
	return lu_factor(&s.lu_mat, &s.piv, n)
}

// Solves nonlinear BDF equation via Chord-Newton iterations.
// Returns (converged, newton_rate)
solve_chord_newton :: proc "contextless" (s: ^Bdf_Solver, t_next: f64) -> (bool, f64) {
	n := s.dim
	gh := BDF_GAMMA[s.q] * s.h
	gamma := BDF_GAMMA[s.q]

	// Refactorize M if gamma*h changed by > 25% or Jacobian stale
	if !s.j_cur || w_abs(gh - s.gamma_lu) > 0.25 * w_abs(s.gamma_lu) {
		for i := 0; i < n; i += 1 {
			s.y_cur[i] = s.z[0][i]
		}
		if !setup_newton_matrix(s, t_next, !s.j_cur) {
			return false, 1.0
		}
	}

	crate := 0.5
	tol_newt := 0.1 / BDF_LTE_C[s.q]
	for i := 0; i < n; i += 1 {
		s.acn[i] = 0.0
	}

	del_prev := 0.0
	for m := 0; m < 4; m += 1 {
		for i := 0; i < n; i += 1 {
			s.y_cur[i] = s.z[0][i] + s.acn[i]
		}
		eval_rhs(s.sys, t_next, &s.y_cur, &s.f_cur)
		s.stats.nfevals += 1

		for i := 0; i < n; i += 1 {
			s.del[i] = gamma * (s.h * s.f_cur[i] - s.z[1][i]) - s.acn[i]
		}
		lu_solve(&s.lu_mat, &s.piv, &s.del, n)

		// Scale by 2 / (1 + gh / gamma_lu) for slightly stale M
		d_scale := 2.0 / (1.0 + gh / s.gamma_lu)
		if d_scale != 1.0 {
			for i := 0; i < n; i += 1 {
				s.del[i] *= d_scale
			}
		}

		del_norm := wrms_norm(&s.del, &s.ewt, n)
		for i := 0; i < n; i += 1 {
			s.acn[i] += s.del[i]
		}

		if m > 0 {
			crate = w_max(0.2 * crate, del_norm / w_max(del_prev, 1.0e-15))
		}
		if crate > 0.9 {
			return false, crate
		}
		if del_norm * w_min(1.0, crate) / w_max(1.0 - crate, 0.1) <= tol_newt {
			return true, crate
		}
		del_prev = del_norm
	}
	return false, crate
}

// Performs one adaptive BDF(1..5) step, updating Nordsieck state & selecting next order/step.
bdf_step :: proc "contextless" (s: ^Bdf_Solver) -> bool {
	n := s.dim
	ncf := 0
	nef := 0

	for {
		t_next := s.t + s.h
		nordsieck_predict(s)
		update_ewt(s)

		conv, _ := solve_chord_newton(s, t_next)
		if !conv {
			s.stats.ncfn += 1
			ncf += 1
			nordsieck_unpredict(s)
			if !s.j_cur {
				for i := 0; i < n; i += 1 {
					s.y_cur[i] = s.z[0][i]
				}
				_ = setup_newton_matrix(s, s.t, true)
			} else {
				s.j_cur = false
				nordsieck_rescale(s, 0.25)
			}
			if ncf >= 12 || s.h <= s.h_min {
				return false
			}
			continue
		}

		// Local truncation error test
		err_norm := wrms_norm(&s.acn, &s.ewt, n)
		dsm := BDF_LTE_C[s.q] * err_norm

		if dsm <= 1.0 {
			// Accept step
			s.t = t_next
			s.stats.nsteps += 1
			s.steps_since_j += 1
			if s.q > s.stats.max_ord {
				s.stats.max_ord = s.q
			}

			nordsieck_complete(s)
			for i := 0; i < n; i += 1 {
				s.y_cur[i] = s.z[0][i]
			}

			// Consider order / step-size change when q_wait reaches 0
			s.q_wait -= 1
			eta_same := 1.0 / (1.2 * w_pow_frac(w_max(dsm, 1.0e-10), 1.0 / f64(s.q + 1)) + 1.0e-6)
			eta_down := 0.0
			eta_up := 0.0

			if s.q_wait <= 0 {
				if s.q > 1 {
					err_down := BDF_GAMMA[s.q - 1] * FACTORIAL_PREV[s.q] * wrms_norm(&s.z[s.q], &s.ewt, n)
					eta_down = 1.0 / (1.3 * w_pow_frac(w_max(err_down, 1.0e-10), 1.0 / f64(s.q)) + 1.0e-6)
				}
				if s.q < MAX_ORDER && s.stats.nsteps > 2 {
					diff_acn: [MAX_DIM]f64
					for i := 0; i < n; i += 1 {
						diff_acn[i] = s.acn[i] - s.acn_prev[i]
					}
					err_up := (BDF_GAMMA[s.q + 1] / f64(s.q + 2)) * wrms_norm(&diff_acn, &s.ewt, n)
					eta_up = 1.0 / (1.4 * w_pow_frac(w_max(err_up, 1.0e-10), 1.0 / f64(s.q + 2)) + 1.0e-6)
				}

				best_eta := eta_same
				new_q := s.q
				if eta_up > best_eta * 1.05 {
					best_eta = eta_up
					new_q = s.q + 1
				}
				if eta_down > best_eta * 1.05 {
					best_eta = eta_down
					new_q = s.q - 1
				}

				if new_q > s.q {
					// Add zero higher-order column for q+1
					for i := 0; i < n; i += 1 {
						s.z[new_q][i] = (s.acn[i] - s.acn_prev[i]) * BDF_L[s.q][s.q] / f64(new_q + 1)
					}
					s.q = new_q
					s.q_wait = s.q + 1
				} else if new_q < s.q {
					s.q = new_q
					s.q_wait = s.q + 1
				} else {
					s.q_wait = s.q + 1
				}
				eta_same = best_eta
			}

			for i := 0; i < n; i += 1 {
				s.acn_prev[i] = s.acn[i]
			}

			// Step size rescaling (with CVODE hysteresis: avoid tiny rescalings near 1.0)
			eta := w_clamp(eta_same, 0.2, 5.0)
			if s.h * eta > s.h_max {
				eta = s.h_max / s.h
			}
			if eta >= 1.4 || eta < 0.9 {
				nordsieck_rescale(s, eta)
			}
			return true
		}

		// Error test failed: undo prediction, reduce step (and lower order if persistent)
		s.stats.netf += 1
		nef += 1
		nordsieck_unpredict(s)

		if nef >= 3 && s.q > 1 {
			s.q -= 1
			s.q_wait = s.q + 1
		}
		eta := w_clamp(1.0 / (1.4 * w_pow_frac(dsm, 1.0 / f64(s.q + 1)) + 1.0e-6), 0.1, 0.5)
		if s.h * eta < s.h_min {
			return false
		}
		nordsieck_rescale(s, eta)
		if nef >= 10 {
			return false
		}
	}
}
