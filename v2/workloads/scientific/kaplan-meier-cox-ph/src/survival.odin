package main

import "core:math"

MAX_OBS :: 512
MAX_COVS :: 8

Subject :: struct {
	time:  f64,
	event: i32,
	arm:   i32,
	x:     [MAX_COVS]f64,
}

KmResult :: struct {
	n_events:     i32,
	n_censored:   i32,
	s_final:      f64,
	se_final:     f64,
	median_time:  f64,
	rmst:         f64,
	na_cumhaz:    f64,
	logrank_chi2: f64,
}

sort_subjects_by_time :: proc "contextless" (subs: []Subject) {
	n := len(subs)
	// Bottom-up heapsort (O(N log N), zero recursion, deterministic)
	for start := n / 2 - 1; start >= 0; start -= 1 {
		root := start
		for root * 2 + 1 < n {
			child := root * 2 + 1
			swap_idx := root
			if subj_less(subs[swap_idx], subs[child]) {
				swap_idx = child
			}
			if child + 1 < n && subj_less(subs[swap_idx], subs[child + 1]) {
				swap_idx = child + 1
			}
			if swap_idx == root {
				break
			}
			tmp := subs[root]
			subs[root] = subs[swap_idx]
			subs[swap_idx] = tmp
			root = swap_idx
		}
	}
	for end := n - 1; end > 0; end -= 1 {
		tmp := subs[0]
		subs[0] = subs[end]
		subs[end] = tmp
		root := 0
		for root * 2 + 1 < end {
			child := root * 2 + 1
			swap_idx := root
			if subj_less(subs[swap_idx], subs[child]) {
				swap_idx = child
			}
			if child + 1 < end && subj_less(subs[swap_idx], subs[child + 1]) {
				swap_idx = child + 1
			}
			if swap_idx == root {
				break
			}
			t2 := subs[root]
			subs[root] = subs[swap_idx]
			subs[swap_idx] = t2
			root = swap_idx
		}
	}
}

subj_less :: proc "contextless" (a, b: Subject) -> bool {
	if a.time != b.time {
		return a.time < b.time
	}
	// Events before censored at tied time
	return a.event > b.event
}

compute_km_and_logrank :: proc "contextless" (subs: []Subject) -> KmResult {
	n := len(subs)
	n_events: i32 = 0
	n_cens: i32 = 0

	n_at_risk := n
	n_risk0 := 0
	n_risk1 := 0
	for i := 0; i < n; i += 1 {
		if subs[i].event != 0 {
			n_events += 1
		} else {
			n_cens += 1
		}
		if subs[i].arm == 0 {
			n_risk0 += 1
		} else {
			n_risk1 += 1
		}
	}

	surv := 1.0
	gw_sum := 0.0
	na_h := 0.0
	rmst := 0.0
	prev_t := 0.0
	median_t := -1.0

	oe_diff := 0.0
	lr_var := 0.0

	i := 0
	for i < n {
		t_cur := subs[i].time
		rmst += surv * (t_cur - prev_t)
		prev_t = t_cur

		d_k := 0
		d0_k := 0
		d1_k := 0
		m_k := 0
		m0_k := 0
		m1_k := 0

		j := i
		for j < n && subs[j].time == t_cur {
			m_k += 1
			if subs[j].arm == 0 {
				m0_k += 1
			} else {
				m1_k += 1
			}
			if subs[j].event != 0 {
				d_k += 1
				if subs[j].arm == 0 {
					d0_k += 1
				} else {
					d1_k += 1
				}
			}
			j += 1
		}

		if d_k > 0 && n_at_risk > 0 {
			nr := f64(n_at_risk)
			dk := f64(d_k)
			surv *= (1.0 - dk / nr)
			na_h += dk / nr
			if n_at_risk > d_k {
				gw_sum += dk / (nr * f64(n_at_risk - d_k))
			}
			if median_t < 0.0 && surv <= 0.5 {
				median_t = t_cur
			}

			// Two-sample Log-Rank hypergeometric contribution
			if n_at_risk > 1 {
				e1 := f64(n_risk1) * (dk / nr)
				v_k := (f64(n_risk1) * f64(n_risk0) * dk * f64(n_at_risk - d_k)) / (nr * nr * f64(n_at_risk - 1))
				oe_diff += f64(d1_k) - e1
				lr_var += v_k
			}
		}

		n_at_risk -= m_k
		n_risk0 -= m0_k
		n_risk1 -= m1_k
		i = j
	}

	if median_t < 0.0 {
		median_t = subs[n - 1].time
	}
	se := surv * math.sqrt(gw_sum)
	chi2 := (oe_diff * oe_diff) / lr_var if lr_var > 1.0e-12 else 0.0

	return KmResult{
		n_events = n_events,
		n_censored = n_cens,
		s_final = surv,
		se_final = se,
		median_time = median_t,
		rmst = rmst,
		na_cumhaz = na_h,
		logrank_chi2 = chi2,
	}
}
