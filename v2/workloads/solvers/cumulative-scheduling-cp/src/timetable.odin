package main

import "core:simd"

I32x4 :: #simd[4]i32

// Precedence DAG propagation: est[succ] >= est[pred] + dur[pred], lct[pred] <= lct[succ] - dur[succ]
propagate_precedence :: proc "contextless" (
	prob: ^SchedProblem,
	st: ^SchedState,
	stats: ^SchedStats,
) -> (ok: bool, changed: bool) {
	ok = true
	changed = false
	for iter := 0; iter < int(prob.n_tasks); iter += 1 {
		step_changed := false
		for ei := 0; ei < int(prob.n_prec); ei += 1 {
			e := prob.precs[ei]
			u := e.pred
			v := e.succ
			new_est := st.est[u] + prob.tasks[u].dur
			if new_est > st.est[v] {
				st.est[v] = new_est
				stats.prec_pushes += 1
				step_changed = true
				changed = true
			}
			new_lct := st.lct[v] - prob.tasks[v].dur
			if new_lct < st.lct[u] {
				st.lct[u] = new_lct
				stats.prec_pushes += 1
				step_changed = true
				changed = true
			}
			if st.est[u] + prob.tasks[u].dur > st.lct[u] || st.est[v] + prob.tasks[v].dur > st.lct[v] {
				return false, changed
			}
		}
		if !step_changed {
			break
		}
	}
	return true, changed
}

// Time-Tabling mandatory-part profile propagation with SIMD128 vector accumulation & checking
propagate_timetable :: proc "contextless" (
	prob: ^SchedProblem,
	st: ^SchedState,
	profile: ^[MAX_HORIZON]i32,
	stats: ^SchedStats,
) -> (ok: bool, changed: bool) {
	n := int(prob.n_tasks)
	cap := prob.capacity
	h := int(prob.horizon)
	if h > MAX_HORIZON {
		h = MAX_HORIZON
	}

	// Zero profile via SIMD128
	z4 := I32x4{0, 0, 0, 0}
	for t := 0; t + 3 < h; t += 4 {
		(^I32x4)(&profile[t])^ = z4
	}
	for t := (h / 4) * 4; t < h; t += 1 {
		profile[t] = 0
	}

	// Accumulate mandatory parts [lst, ect) where lst < ect
	for i := 0; i < n; i += 1 {
		dur := prob.tasks[i].dur
		dem := prob.tasks[i].demand
		est := st.est[i]
		lct := st.lct[i]
		if est + dur > lct {
			return false, false
		}
		ect := est + dur
		lst := lct - dur
		if lst < ect {
			s := int(lst)
			e := int(ect)
			if s < 0 { s = 0 }
			if e > h { e = h }
			d4 := I32x4{dem, dem, dem, dem}
			t := s
			for ; t < e && (t & 3) != 0; t += 1 {
				profile[t] += dem
			}
			for ; t + 3 < e; t += 4 {
				pv := (^I32x4)(&profile[t])^
				(^I32x4)(&profile[t])^ = pv + d4
			}
			for ; t < e; t += 1 {
				profile[t] += dem
			}
		}
	}

	// SIMD overload check across time-table profile
	cap4 := I32x4{cap, cap, cap, cap}
	for t := 0; t + 3 < h; t += 4 {
		pv := (^I32x4)(&profile[t])^
		ov := simd.lanes_gt(pv, cap4)
		arr := simd.to_array(ov)
		if (arr[0] | arr[1] | arr[2] | arr[3]) != 0 {
			stats.overload_fails += 1
			return false, false
		}
	}
	for t := (h / 4) * 4; t < h; t += 1 {
		if profile[t] > cap {
			stats.overload_fails += 1
			return false, false
		}
	}

	// Push est forward and lct backward past incompatible profile peaks
	changed = false
	for i := 0; i < n; i += 1 {
		dur := int(prob.tasks[i].dur)
		dem := prob.tasks[i].demand
		est := int(st.est[i])
		lct := int(st.lct[i])
		ect := est + dur
		lst := lct - dur

		// Advance est to earliest feasible window [t, t + dur)
		cur := est
		for cur + dur <= lct {
			bad_t := -1
			for t := cur; t < cur + dur; t += 1 {
				in_own_mand := (lst < ect) && (t >= lst) && (t < ect)
				avail := cap - profile[t]
				if in_own_mand {
					avail += dem
				}
				if avail < dem {
					bad_t = t
				}
			}
			if bad_t == -1 {
				break
			}
			cur = bad_t + 1
		}
		if cur + dur > lct {
			return false, changed
		}
		if i32(cur) > st.est[i] {
			st.est[i] = i32(cur)
			stats.tt_pushes += 1
			changed = true
		}

		// Retract lct to latest feasible window [t - dur, t)
		est = int(st.est[i])
		ect = est + dur
		cur_end := lct
		for cur_end - dur >= est {
			bad_t := -1
			for t := cur_end - 1; t >= cur_end - dur; t -= 1 {
				in_own_mand := (lst < ect) && (t >= lst) && (t < ect)
				avail := cap - profile[t]
				if in_own_mand {
					avail += dem
				}
				if avail < dem {
					bad_t = t
				}
			}
			if bad_t == -1 {
				break
			}
			cur_end = bad_t
		}
		if cur_end - dur < est {
			return false, changed
		}
		if i32(cur_end) < st.lct[i] {
			st.lct[i] = i32(cur_end)
			stats.tt_pushes += 1
			changed = true
		}
	}

	return true, changed
}
