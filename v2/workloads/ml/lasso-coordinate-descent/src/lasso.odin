package main

import "core:math"

N_LAMBDAS :: 20
MAX_CD_ITERS :: 250
CONV_TOL :: f32(1e-5)

PathMetrics :: struct {
	lambdas:      [N_LAMBDAS]f32,
	nnz:          [N_LAMBDAS]u32,
	train_mse:    [N_LAMBDAS]f32,
	val_mse:      [N_LAMBDAS]f32,
	duality_gaps: [N_LAMBDAS]f32,
	screened_cnt: [N_LAMBDAS]u32,
	final_beta:   [P_FEATS]f32,
}

LassoWorkspace :: struct {
	beta:       [P_FEATS]f32,
	residual:   [N_TRAIN]f32,
	grad:       [P_FEATS]f32,
	strong_set: [P_FEATS]bool,
	ever_active:[P_FEATS]bool,
}

soft_threshold :: proc "contextless" (z: f32, gamma: f32) -> f32 {
	if z > gamma {
		return z - gamma
	}
	if z < -gamma {
		return z + gamma
	}
	return 0.0
}

compute_val_mse :: proc "contextless" (ds: ^Dataset, beta: ^[P_FEATS]f32) -> f32 {
	sse: f32 = 0.0
	for i := 0; i < N_VAL; i += 1 {
		pred: f32 = 0.0
		for j := 0; j < P_FEATS; j += 1 {
			if beta[j] != 0.0 {
				pred += ds.x_val[j][i] * beta[j]
			}
		}
		err := ds.y_val[i] - pred
		sse += err * err
	}
	return sse / f32(N_VAL)
}

// Compute Lasso / Elastic-Net dual gap for standardized columns (||x_j||_2^2 = N_TRAIN):
// Primal: 0.5/N ||r||_2^2 + alpha*lam*||beta||_1 + 0.5*(1-alpha)*lam*||beta||_2^2
// Dual point: theta = r / scale so ||X^T theta / N - (1-alpha)*lam*beta||_inf <= alpha*lam (for Lasso alpha=1).
compute_duality_gap :: proc "contextless" (
	ds: ^Dataset,
	ws: ^LassoWorkspace,
	lam: f32,
	alpha: f32,
) -> f32 {
	inv_n := f32(1.0) / f32(N_TRAIN)
	l1_pen := alpha * lam
	l2_pen := (1.0 - alpha) * lam

	r_sq := simd_dot_n(ws.residual[:], ws.residual[:], N_TRAIN)
	l1_norm: f32 = 0.0
	l2_sq: f32 = 0.0
	max_dual_viol: f32 = 0.0

	for j := 0; j < P_FEATS; j += 1 {
		bj := ws.beta[j]
		l1_norm += math.abs(bj)
		l2_sq += bj * bj
		// Correlation x_j^T r / N
		corr := simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n
		adj := math.abs(corr - l2_pen * bj)
		if adj > max_dual_viol {
			max_dual_viol = adj
		}
	}

	primal := 0.5 * inv_n * r_sq + l1_pen * l1_norm + 0.5 * l2_pen * l2_sq

	// Feasible dual scaling factor s = min(1, l1_pen / max_dual_viol) for Lasso;
	// for Elastic-Net dual conjugate is evaluated on scaled residual theta = s * r.
	s: f32 = 1.0
	if l1_pen > 1e-12 && max_dual_viol > l1_pen {
		s = l1_pen / max_dual_viol
	}

	// Dual objective: 0.5/N (||y||^2 - ||y - s*r||^2) - 0.5*l2_pen*sum(beta_dual^2)
	// Using dual vector nu = s * r:
	y_sq := simd_dot_n(ds.y_train[:], ds.y_train[:], N_TRAIN)
	diff_sq: f32 = 0.0
	for i := 0; i < N_TRAIN; i += 1 {
		d := ds.y_train[i] - s * ws.residual[i]
		diff_sq += d * d
	}
	dual := 0.5 * inv_n * (y_sq - diff_sq)
	if l2_pen > 0.0 {
		// Subtract conjugate contribution of L2 penalty on active coordinates
		dual_l2: f32 = 0.0
		for j := 0; j < P_FEATS; j += 1 {
			corr := simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n
			res_dual := soft_threshold(s * corr, l1_pen)
			dual_l2 += (res_dual * res_dual) / (2.0 * l2_pen)
		}
		dual -= dual_l2
	}

	gap := primal - dual
	if gap < 0.0 {
		gap = 0.0
	}
	return gap
}

// Run full Lasso / Elastic-Net path with SAFE/Strong-Rule screening + KKT check.
solve_elastic_net_path :: proc "contextless" (
	ds: ^Dataset,
	ws: ^LassoWorkspace,
	alpha: f32,
	out_metrics: ^PathMetrics,
) {
	inv_n := f32(1.0) / f32(N_TRAIN)

	// Initialize beta = 0, residual = y
	for j := 0; j < P_FEATS; j += 1 {
		ws.beta[j] = 0.0
		ws.strong_set[j] = false
		ws.ever_active[j] = false
	}
	for i := 0; i < N_TRAIN; i += 1 {
		ws.residual[i] = ds.y_train[i]
	}

	// Compute lambda_max = max_j |x_j^T y| / (N * alpha)
	max_corr: f32 = 0.0
	for j := 0; j < P_FEATS; j += 1 {
		c := math.abs(simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n)
		ws.grad[j] = c
		if c > max_corr {
			max_corr = c
		}
	}
	lam_max := max_corr / alpha
	if lam_max < 1e-6 {
		lam_max = 1.0
	}
	// Geometric lambda schedule from lam_max down to 0.02 * lam_max (factor ~0.8139^19 = 0.02)
	decay :: f32(0.813922)
	lam := lam_max
	prev_lam := lam_max

	for k := 0; k < N_LAMBDAS; k += 1 {
		out_metrics.lambdas[k] = lam
		l1_pen := alpha * lam
		l2_pen := (1.0 - alpha) * lam
		denom := f32(1.0) + l2_pen

		// Sequential Strong Rule (Tibshirani et al.) + SAFE screening bound:
		// Keep coordinate j in strong set if |x_j^T r / N| >= alpha * (2*lam - prev_lam) or beta[j] != 0
		screen_thresh := alpha * (2.0 * lam - prev_lam)
		if k == 0 {
			screen_thresh = l1_pen * 0.98
		}
		screened: u32 = 0
		for j := 0; j < P_FEATS; j += 1 {
			corr := simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n
			ws.grad[j] = corr
			if ws.beta[j] != 0.0 || math.abs(corr) >= screen_thresh {
				ws.strong_set[j] = true
			} else {
				ws.strong_set[j] = false
				screened += 1
			}
		}
		out_metrics.screened_cnt[k] = screened

		// Outer KKT verification loop around inner strong-set coordinate descent
		for outer := 0; outer < 6; outer += 1 {
			// Inner coordinate descent on strong_set (warm-started active set cycling)
			for iter := 0; iter < MAX_CD_ITERS; iter += 1 {
				max_diff: f32 = 0.0
				for j := 0; j < P_FEATS; j += 1 {
					if !ws.strong_set[j] {
						continue
					}
					// Every 8 iterations scan full strong set; otherwise focus on ever_active if populated
					if (iter & 7) != 0 && iter > 2 && !ws.ever_active[j] && ws.beta[j] == 0.0 {
						continue
					}
					old_b := ws.beta[j]
					// z_j = (x_j^T r)/N + old_b
					g := simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n
					z := g + old_b
					new_b := soft_threshold(z, l1_pen) / denom
					if new_b != old_b {
						delta := new_b - old_b
						ws.beta[j] = new_b
						if new_b != 0.0 {
							ws.ever_active[j] = true
						}
						// r_new = r_old - delta * x_j
						simd_axpy_n(ws.residual[:], -delta, ds.x_train[j][:], N_TRAIN)
						diff := math.abs(delta)
						if diff > max_diff {
							max_diff = diff
						}
					}
				}
				if max_diff < CONV_TOL && (iter & 7) == 0 {
					break
				}
			}

			// Exact KKT check over screened-out features:
			// Violation if !strong_set[j] and |x_j^T r / N - l2_pen * beta_j| > l1_pen + 1e-5
			kkt_violations := 0
			for j := 0; j < P_FEATS; j += 1 {
				if ws.strong_set[j] {
					continue
				}
				corr := simd_dot_n(ds.x_train[j][:], ws.residual[:], N_TRAIN) * inv_n
				if math.abs(corr) > l1_pen + 1e-5 {
					ws.strong_set[j] = true
					ws.ever_active[j] = true
					kkt_violations += 1
				}
			}
			if kkt_violations == 0 {
				break
			}
		}

		// Record metrics for this lambda
		nz: u32 = 0
		for j := 0; j < P_FEATS; j += 1 {
			if ws.beta[j] != 0.0 {
				nz += 1
			}
		}
		out_metrics.nnz[k] = nz
		r_sq := simd_dot_n(ws.residual[:], ws.residual[:], N_TRAIN)
		out_metrics.train_mse[k] = r_sq * inv_n
		out_metrics.val_mse[k] = compute_val_mse(ds, &ws.beta)
		out_metrics.duality_gaps[k] = compute_duality_gap(ds, ws, lam, alpha)

		prev_lam = lam
		lam *= decay
	}

	for j := 0; j < P_FEATS; j += 1 {
		out_metrics.final_beta[j] = ws.beta[j]
	}
}
