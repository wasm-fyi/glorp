package main

import "core:simd"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

PartitionWorkspace :: struct {
	n:       int,
	seq:     [MAX_N]u8,
	q:       [MAX_N][MAX_N]f32, // total exterior log partition
	qb:      [MAX_N][MAX_N]f32, // paired log partition
	qm:      [MAX_N][MAX_N]f32, // multibranch >= 1 stem
	qm1:     [MAX_N][MAX_N]f32, // multibranch exactly 1 stem (left-anchored)
	log_p:   [MAX_N][MAX_N]f32, // backward log base-pair probability
	log_pm:  [MAX_N][MAX_N]f32, // backward outside log weight for qm
	log_pm1: [MAX_N][MAX_N]f32, // backward outside log weight for qm1
	prob:    [MAX_N][MAX_N]f32, // equilibrium base-pair probability P(i, j)
}

logsumexp2 :: proc "contextless" (a, b: f32) -> f32 {
	if a <= NEG_INF * 0.5 { return b }
	if b <= NEG_INF * 0.5 { return a }
	m := a if a >= b else b
	diff := (b - a) if a >= b else (a - b)
	return m + ln_approx(1.0 + exp_approx(diff))
}

// SIMD128 4-lane approximate exp(x) for x <= 0 (used in log-sum-exp reductions)
exp_neg_simd4 :: proc "contextless" (x: F32x4) -> F32x4 {
	// Range-clamp to [-20, 0] and evaluate 2^k * polynomial approximation
	clamped := simd.clamp(x, F32x4{-20.0, -20.0, -20.0, -20.0}, F32x4{0.0, 0.0, 0.0, 0.0})
	arr := simd.to_array(clamped)
	return F32x4{
		exp_approx(arr[0]),
		exp_approx(arr[1]),
		exp_approx(arr[2]),
		exp_approx(arr[3]),
	}
}

// Horizontal log-sum-exp over a slice of scores using SIMD128 4-lane max + exp accumulation
logsumexp_slice_simd :: proc "contextless" (vals: []f32) -> f32 {
	count := len(vals)
	if count == 0 { return NEG_INF }

	vmax := F32x4{NEG_INF, NEG_INF, NEG_INF, NEG_INF}
	i := 0
	for ; i + 4 <= count; i += 4 {
		v := F32x4{vals[i], vals[i + 1], vals[i + 2], vals[i + 3]}
		vmax = simd.max(vmax, v)
	}
	marr := simd.to_array(vmax)
	m := marr[0]
	if marr[1] > m { m = marr[1] }
	if marr[2] > m { m = marr[2] }
	if marr[3] > m { m = marr[3] }
	for ; i < count; i += 1 {
		if vals[i] > m { m = vals[i] }
	}
	if m <= NEG_INF * 0.5 { return NEG_INF }

	vm := F32x4{m, m, m, m}
	vacc := F32x4{0.0, 0.0, 0.0, 0.0}
	i = 0
	for ; i + 4 <= count; i += 4 {
		v := F32x4{vals[i], vals[i + 1], vals[i + 2], vals[i + 3]}
		vacc += exp_neg_simd4(v - vm)
	}
	sarr := simd.to_array(vacc)
	sum := sarr[0] + sarr[1] + sarr[2] + sarr[3]
	for ; i < count; i += 1 {
		d := vals[i] - m
		if d > -25.0 {
			sum += exp_approx(d)
		}
	}
	if sum <= 0.0 { return m }
	return m + ln_approx(sum)
}

init_workspace :: proc "contextless" (ws: ^PartitionWorkspace, seq: []u8) {
	n := len(seq)
	ws.n = n
	for i := 0; i < n; i += 1 {
		ws.seq[i] = seq[i]
		for j := 0; j < n; j += 1 {
			ws.q[i][j] = 0.0 if i > j else 0.0
			ws.qb[i][j] = NEG_INF
			ws.qm[i][j] = NEG_INF
			ws.qm1[i][j] = NEG_INF
			ws.log_p[i][j] = NEG_INF
			ws.log_pm[i][j] = NEG_INF
			ws.log_pm1[i][j] = NEG_INF
			ws.prob[i][j] = 0.0
		}
	}
}

forward_partition :: proc "contextless" (ws: ^PartitionWorkspace) {
	n := ws.n
	scratch: [512]f32

	// Base case: short intervals (span < MIN_HAIRPIN + 1) have q[i][j] = 0.0 (log(1) = empty structure)
	for d := 0; d <= MIN_HAIRPIN; d += 1 {
		for i := 0; i + d < n; i += 1 {
			ws.q[i][i + d] = 0.0
		}
	}

	for d := MIN_HAIRPIN + 1; d < n; d += 1 {
		for i := 0; i + d < n; i += 1 {
			j := i + d
			pt := pair_type(ws.seq[i], ws.seq[j])

			// 1. qb[i][j] if (i, j) can base-pair
			if pt >= 0 {
				cnt := 0
				// Hairpin loop
				scratch[cnt] = -hairpin_energy(ws.seq[:n], i, j) * INV_RT
				cnt += 1

				// Stack + Internal/bulge loops
				max_p := i + 1 + MAX_LOOP
				if max_p > j - MIN_HAIRPIN - 1 { max_p = j - MIN_HAIRPIN - 1 }
				for p := i + 1; p <= max_p; p += 1 {
					l1 := p - i - 1
					min_q := j - 1 - (MAX_LOOP - l1)
					if min_q < p + MIN_HAIRPIN + 1 { min_q = p + MIN_HAIRPIN + 1 }
					for q := min_q; q < j; q += 1 {
						if ws.qb[p][q] > NEG_INF * 0.5 {
							e := loop_energy(ws.seq[:n], i, j, p, q)
							scratch[cnt] = ws.qb[p][q] - e * INV_RT
							cnt += 1
						}
					}
				}

				// Multibranch closed by (i, j): >= 2 stems in [i+1, j-1]
				ml_base := -(ML_A + ML_C + au_gu_penalty(pt)) * INV_RT
				if j - i >= 2 * (MIN_HAIRPIN + 2) + 1 {
					for k := i + MIN_HAIRPIN + 2; k <= j - MIN_HAIRPIN - 3; k += 1 {
						v1 := ws.qm[i + 1][k]
						v2 := ws.qm1[k + 1][j - 1]
						if v1 > NEG_INF * 0.5 && v2 > NEG_INF * 0.5 {
							scratch[cnt] = ml_base + v1 + v2
							cnt += 1
						}
					}
				}

				ws.qb[i][j] = logsumexp_slice_simd(scratch[:cnt])
			}

			// 2. qm1[i][j]: single branch anchored at i, optional unpaired bases at right
			qm1_val := NEG_INF
			if pt >= 0 && ws.qb[i][j] > NEG_INF * 0.5 {
				qm1_val = ws.qb[i][j] - (ML_C + au_gu_penalty(pt)) * INV_RT
			}
			if j - 1 >= i + MIN_HAIRPIN + 1 && ws.qm1[i][j - 1] > NEG_INF * 0.5 {
				qm1_val = logsumexp2(qm1_val, ws.qm1[i][j - 1] - ML_B * INV_RT)
			}
			ws.qm1[i][j] = qm1_val

			// 3. qm[i][j]: >= 1 branches inside [i, j]
			mcnt := 0
			if ws.qm[i + 1][j] > NEG_INF * 0.5 {
				scratch[mcnt] = ws.qm[i + 1][j] - ML_B * INV_RT
				mcnt += 1
			}
			if ws.qm1[i][j] > NEG_INF * 0.5 {
				scratch[mcnt] = ws.qm1[i][j]
				mcnt += 1
			}
			for k := i + MIN_HAIRPIN + 1; k <= j - MIN_HAIRPIN - 2; k += 1 {
				v1 := ws.qm[i][k]
				v2 := ws.qm1[k + 1][j]
				if v1 > NEG_INF * 0.5 && v2 > NEG_INF * 0.5 {
					scratch[mcnt] = v1 + v2
					mcnt += 1
				}
			}
			ws.qm[i][j] = logsumexp_slice_simd(scratch[:mcnt])

			// 4. Exterior q[i][j]
			qcnt := 0
			scratch[qcnt] = ws.q[i][j - 1]
			qcnt += 1
			for k := i; k <= j - MIN_HAIRPIN - 1; k += 1 {
				if ws.qb[k][j] > NEG_INF * 0.5 {
					left_q := ws.q[i][k - 1] if k > i else f32(0.0)
					au := au_gu_penalty(pair_type(ws.seq[k], ws.seq[j])) * INV_RT
					scratch[qcnt] = left_q + ws.qb[k][j] - au
					qcnt += 1
				}
			}
			ws.q[i][j] = logsumexp_slice_simd(scratch[:qcnt])
		}
	}
}

backward_probabilities :: proc "contextless" (ws: ^PartitionWorkspace) {
	n := ws.n
	q_total := ws.q[0][n - 1]

	// 1. Exterior loop base-pair contributions
	for i := 0; i < n; i += 1 {
		left_q := ws.q[0][i - 1] if i > 0 else f32(0.0)
		for j := i + MIN_HAIRPIN + 1; j < n; j += 1 {
			if ws.qb[i][j] <= NEG_INF * 0.5 { continue }
			right_q := ws.q[j + 1][n - 1] if j + 1 < n else f32(0.0)
			au := au_gu_penalty(pair_type(ws.seq[i], ws.seq[j])) * INV_RT
			ws.log_p[i][j] = left_q + ws.qb[i][j] - au + right_q - q_total
		}
	}

	// 2. Outside DP from longest spans down to shortest
	for d := n - 1; d >= MIN_HAIRPIN + 1; d -= 1 {
		for i := 0; i + d < n; i += 1 {
			j := i + d

			// Propagate log_p[i][j] into inner loops and multibranch splits
			if ws.log_p[i][j] > NEG_INF * 0.5 && ws.qb[i][j] > NEG_INF * 0.5 {
				pt := pair_type(ws.seq[i], ws.seq[j])
				base_out := ws.log_p[i][j] - ws.qb[i][j]

				// Inner stack / bulge / internal loops
				max_p := i + 1 + MAX_LOOP
				if max_p > j - MIN_HAIRPIN - 1 { max_p = j - MIN_HAIRPIN - 1 }
				for p := i + 1; p <= max_p; p += 1 {
					l1 := p - i - 1
					min_q := j - 1 - (MAX_LOOP - l1)
					if min_q < p + MIN_HAIRPIN + 1 { min_q = p + MIN_HAIRPIN + 1 }
					for q := min_q; q < j; q += 1 {
						if ws.qb[p][q] > NEG_INF * 0.5 {
							e := loop_energy(ws.seq[:n], i, j, p, q)
							contrib := base_out + ws.qb[p][q] - e * INV_RT
							ws.log_p[p][q] = logsumexp2(ws.log_p[p][q], contrib)
						}
					}
				}

				// Multibranch splits enclosed by (i, j)
				if j - i >= 2 * (MIN_HAIRPIN + 2) + 1 {
					ml_base := base_out - (ML_A + ML_C + au_gu_penalty(pt)) * INV_RT
					for k := i + MIN_HAIRPIN + 2; k <= j - MIN_HAIRPIN - 3; k += 1 {
						v1 := ws.qm[i + 1][k]
						v2 := ws.qm1[k + 1][j - 1]
						if v1 > NEG_INF * 0.5 && v2 > NEG_INF * 0.5 {
							ws.log_pm[i + 1][k] = logsumexp2(ws.log_pm[i + 1][k], ml_base + v2)
							ws.log_pm1[k + 1][j - 1] = logsumexp2(ws.log_pm1[k + 1][j - 1], ml_base + v1)
						}
					}
				}
			}

			// Propagate log_pm[i][j] down
			if ws.log_pm[i][j] > NEG_INF * 0.5 {
				out_m := ws.log_pm[i][j]
				if ws.qm[i + 1][j] > NEG_INF * 0.5 {
					ws.log_pm[i + 1][j] = logsumexp2(ws.log_pm[i + 1][j], out_m - ML_B * INV_RT)
				}
				if ws.qm1[i][j] > NEG_INF * 0.5 {
					ws.log_pm1[i][j] = logsumexp2(ws.log_pm1[i][j], out_m)
				}
				for k := i + MIN_HAIRPIN + 1; k <= j - MIN_HAIRPIN - 2; k += 1 {
					v1 := ws.qm[i][k]
					v2 := ws.qm1[k + 1][j]
					if v1 > NEG_INF * 0.5 && v2 > NEG_INF * 0.5 {
						ws.log_pm[i][k] = logsumexp2(ws.log_pm[i][k], out_m + v2)
						ws.log_pm1[k + 1][j] = logsumexp2(ws.log_pm1[k + 1][j], out_m + v1)
					}
				}
			}

			// Propagate log_pm1[i][j] down
			if ws.log_pm1[i][j] > NEG_INF * 0.5 {
				out_m1 := ws.log_pm1[i][j]
				if j - 1 >= i + MIN_HAIRPIN + 1 && ws.qm1[i][j - 1] > NEG_INF * 0.5 {
					ws.log_pm1[i][j - 1] = logsumexp2(ws.log_pm1[i][j - 1], out_m1 - ML_B * INV_RT)
				}
				pt := pair_type(ws.seq[i], ws.seq[j])
				if pt >= 0 && ws.qb[i][j] > NEG_INF * 0.5 {
					contrib := out_m1 + ws.qb[i][j] - (ML_C + au_gu_penalty(pt)) * INV_RT
					ws.log_p[i][j] = logsumexp2(ws.log_p[i][j], contrib)
				}
			}
		}
	}

	// 3. Convert log probabilities to [0, 1] probabilities
	for i := 0; i < n; i += 1 {
		for j := i + MIN_HAIRPIN + 1; j < n; j += 1 {
			lp := ws.log_p[i][j]
			if lp > NEG_INF * 0.5 {
				p := exp_approx(lp)
				if p > 1.0 { p = 1.0 }
				if p < 0.0 { p = 0.0 }
				ws.prob[i][j] = p
				ws.prob[j][i] = p
			}
		}
	}
}
