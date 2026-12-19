package main

Sp_Stats :: struct {
	sweeps:          u64,
	decimations:     u64,
	unit_props:      u64,
	paramagnetic:    bool,
	conflict_abort:  bool,
	max_bias:        f64,
}

g_w_pos: [MAX_VARS]f64
g_w_neg: [MAX_VARS]f64
g_w_zero: [MAX_VARS]f64
g_bias: [MAX_VARS]f64
g_polar_idx: [MAX_VARS]i32

sp_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

// One Survey Propagation sweep updating clause-to-variable warning messages `eta[e]`.
// Returns maximum update delta across active edges.
sp_sweep :: proc "contextless" (fg: ^Factor_Graph, damping: f64) -> f64 {
	max_diff: f64 = 0.0
	EPS :: 1e-12

	// Variable-side cavity products computed on the fly per variable
	pi_u: [3]f64
	pi_s: [3]f64
	pi_0: [3]f64
	pi_sum: [3]f64

	// Clause-by-clause update requires variable-to-clause cavity beliefs.
	// Precompute per-variable products P_pos, P_neg and zero counts so each cavity
	// product excludes edge e in O(1).
	prod_pos: [MAX_VARS]f64
	prod_neg: [MAX_VARS]f64
	zero_pos: [MAX_VARS]i32
	zero_neg: [MAX_VARS]i32

	for v: i32 = 0; v < fg.n_vars; v += 1 {
		if fg.var_fixed[v] do continue
		pp: f64 = 1.0
		pn: f64 = 1.0
		zp: i32 = 0
		zn: i32 = 0
		e := fg.var_head[v]
		for e >= 0 {
			c := fg.edge_cl[e]
			if !fg.clause_sat[c] {
				one_minus := 1.0 - fg.eta[e]
				if one_minus < EPS {
					if fg.edge_sign[e] > 0 do zp += 1
					else do zn += 1
				} else {
					if fg.edge_sign[e] > 0 do pp *= one_minus
					else do pn *= one_minus
				}
			}
			e = fg.edge_next[e]
		}
		prod_pos[v] = pp
		prod_neg[v] = pn
		zero_pos[v] = zp
		zero_neg[v] = zn
	}

	for c: i32 = 0; c < fg.n_clauses; c += 1 {
		if fg.clause_sat[c] do continue

		active_cnt: i32 = 0
		active_slots: [3]i32

		for k: i32 = 0; k < 3; k += 1 {
			v := fg.orig_var[c][k]
			if fg.var_fixed[v] do continue

			e := c * 3 + k
			s := fg.edge_sign[e]
			one_minus := 1.0 - fg.eta[e]

			p_same: f64
			p_opp: f64

			if s > 0 {
				if zero_pos[v] > 1 || (zero_pos[v] == 1 && one_minus >= EPS) {
					p_same = 0.0
				} else if zero_pos[v] == 1 && one_minus < EPS {
					p_same = prod_pos[v]
				} else {
					p_same = prod_pos[v] / one_minus
				}
				p_opp = zero_neg[v] > 0 ? 0.0 : prod_neg[v]
			} else {
				if zero_neg[v] > 1 || (zero_neg[v] == 1 && one_minus >= EPS) {
					p_same = 0.0
				} else if zero_neg[v] == 1 && one_minus < EPS {
					p_same = prod_neg[v]
				} else {
					p_same = prod_neg[v] / one_minus
				}
				p_opp = zero_pos[v] > 0 ? 0.0 : prod_pos[v]
			}

			if p_same > 1.0 do p_same = 1.0
			if p_opp > 1.0 do p_opp = 1.0

			pu := (1.0 - p_opp) * p_same
			ps := (1.0 - p_same) * p_opp
			p0 := p_same * p_opp
			tot := pu + ps + p0
			if tot < EPS {
				pu = 0.333333333333
				ps = 0.333333333333
				p0 = 0.333333333334
				tot = 1.0
			}
			pi_u[k] = pu
			pi_s[k] = ps
			pi_0[k] = p0
			pi_sum[k] = tot
			active_slots[active_cnt] = k
			active_cnt += 1
		}

		if active_cnt == 0 do continue

		for a_idx: i32 = 0; a_idx < active_cnt; a_idx += 1 {
			k := active_slots[a_idx]
			e := c * 3 + k
			new_eta: f64 = 1.0
			for b_idx: i32 = 0; b_idx < active_cnt; b_idx += 1 {
				if b_idx == a_idx do continue
				k2 := active_slots[b_idx]
				new_eta *= (pi_u[k2] / pi_sum[k2])
			}
			if new_eta < 0.0 do new_eta = 0.0
			if new_eta > 1.0 do new_eta = 1.0

			old_eta := fg.eta[e]
			blended := (1.0 - damping) * old_eta + damping * new_eta
			diff := sp_abs(blended - old_eta)
			if diff > max_diff do max_diff = diff
			fg.eta[e] = blended
		}
	}

	return max_diff
}

sp_compute_biases :: proc "contextless" (fg: ^Factor_Graph) -> (f64, i32) {
	EPS :: 1e-12
	max_bias: f64 = 0.0
	unfixed_cnt: i32 = 0

	for v: i32 = 0; v < fg.n_vars; v += 1 {
		if fg.var_fixed[v] {
			g_bias[v] = -1.0
			continue
		}
		unfixed_cnt += 1
		pp: f64 = 1.0
		pn: f64 = 1.0
		e := fg.var_head[v]
		for e >= 0 {
			c := fg.edge_cl[e]
			if !fg.clause_sat[c] {
				om := 1.0 - fg.eta[e]
				if om < 0.0 do om = 0.0
				if fg.edge_sign[e] > 0 do pp *= om
				else do pn *= om
			}
			e = fg.edge_next[e]
		}
		wp := (1.0 - pn) * pp
		wn := (1.0 - pp) * pn
		w0 := pp * pn
		norm := wp + wn + w0
		if norm < EPS {
			g_w_pos[v] = 0.5
			g_w_neg[v] = 0.5
			g_w_zero[v] = 0.0
		} else {
			g_w_pos[v] = wp / norm
			g_w_neg[v] = wn / norm
			g_w_zero[v] = w0 / norm
		}
		b := sp_abs(g_w_pos[v] - g_w_neg[v])
		g_bias[v] = b
		if b > max_bias do max_bias = b
	}
	return max_bias, unfixed_cnt
}

sp_decimate_run :: proc "contextless" (fg: ^Factor_Graph, max_rounds: i32) -> Sp_Stats {
	stats: Sp_Stats
	BIAS_STOP :: 0.015

	for round: i32 = 0; round < max_rounds; round += 1 {
		// Converge SP surveys on current simplified factor graph
		for sweep: i32 = 0; sweep < 35; sweep += 1 {
			stats.sweeps += 1
			delta := sp_sweep(fg, 0.85)
			if delta < 1e-3 do break
		}

		max_b, unfixed := sp_compute_biases(fg)
		stats.max_bias = max_b
		if unfixed == 0 do break

		// If SP converged to paramagnetic state (zero cavity biases), hand off to WalkSAT
		if max_b < BIAS_STOP {
			stats.paramagnetic = true
			break
		}

		// Collect unfixed variables and select top polarized variables (decimation batch)
		cnt: i32 = 0
		for v: i32 = 0; v < fg.n_vars; v += 1 {
			if !fg.var_fixed[v] {
				g_polar_idx[cnt] = v
				cnt += 1
			}
		}

		batch := unfixed / 24
		if batch < 1 do batch = 1
		if batch > 8 do batch = 8
		if batch > cnt do batch = cnt

		// Partial selection sort for top `batch` polarized variables
		for i: i32 = 0; i < batch; i += 1 {
			best_j := i
			best_val := g_bias[g_polar_idx[i]]
			for j := i + 1; j < cnt; j += 1 {
				b := g_bias[g_polar_idx[j]]
				if b > best_val {
					best_val = b
					best_j = j
				}
			}
			tmp := g_polar_idx[i]
			g_polar_idx[i] = g_polar_idx[best_j]
			g_polar_idx[best_j] = tmp
		}

		for i: i32 = 0; i < batch; i += 1 {
			v := g_polar_idx[i]
			if fg.var_fixed[v] do continue
			if g_bias[v] < BIAS_STOP do break
			val: i8 = g_w_pos[v] >= g_w_neg[v] ? 1 : -1
			stats.decimations += 1
			before_fixed: i32 = 0
			for u: i32 = 0; u < fg.n_vars; u += 1 {
				if fg.var_fixed[u] do before_fixed += 1
			}
			if !fg_assign_and_propagate(fg, v, val) {
				stats.conflict_abort = true
				return stats
			}
			after_fixed: i32 = 0
			for u: i32 = 0; u < fg.n_vars; u += 1 {
				if fg.var_fixed[u] do after_fixed += 1
			}
			if after_fixed > before_fixed + 1 {
				stats.unit_props += u64(after_fixed - before_fixed - 1)
			}
		}
	}

	return stats
}
