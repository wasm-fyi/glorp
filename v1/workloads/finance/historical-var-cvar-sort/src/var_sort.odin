package main

WINDOW_MAX :: 512

WeightedPnl :: struct {
	pnl:    f64,
	weight: f64,
	day:    int,
}

VarMetrics :: struct {
	var_loss:  f64, // positive loss magnitude at confidence alpha
	cvar_loss: f64, // positive expected shortfall >= var_loss
}

insertion_sort_f64 :: proc "contextless" (a: []f64, lo, hi: int) {
	for i := lo + 1; i <= hi; i += 1 {
		key := a[i]
		j := i - 1
		for j >= lo && a[j] > key {
			a[j + 1] = a[j]
			j -= 1
		}
		a[j + 1] = key
	}
}

median3_partition_f64 :: proc "contextless" (a: []f64, lo, hi: int) -> int {
	mid := lo + (hi - lo) / 2
	if a[mid] < a[lo] { a[lo], a[mid] = a[mid], a[lo] }
	if a[hi] < a[lo]  { a[lo], a[hi]  = a[hi], a[lo] }
	if a[hi] < a[mid] { a[mid], a[hi] = a[hi], a[mid] }
	a[mid], a[hi - 1] = a[hi - 1], a[mid]
	pivot := a[hi - 1]

	i := lo
	j := hi - 1
	for {
		i += 1
		for a[i] < pivot { i += 1 }
		j -= 1
		for a[j] > pivot { j -= 1 }
		if i >= j { break }
		a[i], a[j] = a[j], a[i]
	}
	a[i], a[hi - 1] = a[hi - 1], a[i]
	return i
}

quicksort_f64 :: proc "contextless" (a: []f64, lo_in, hi_in: int) {
	lo := lo_in
	hi := hi_in
	for hi - lo > 16 {
		p := median3_partition_f64(a, lo, hi)
		if p - lo < hi - p {
			quicksort_f64(a, lo, p - 1)
			lo = p + 1
		} else {
			quicksort_f64(a, p + 1, hi)
			hi = p - 1
		}
	}
	if hi > lo {
		insertion_sort_f64(a, lo, hi)
	}
}

// O(N) expected-time Quickselect placing k-th smallest element at a[k] and partitioning a[0..<k] <= a[k] <= a[k+1..]
quickselect_f64 :: proc "contextless" (a: []f64, n, k: int) -> f64 {
	lo := 0
	hi := n - 1
	for hi - lo > 16 {
		p := median3_partition_f64(a, lo, hi)
		if p == k {
			return a[k]
		} else if k < p {
			hi = p - 1
		} else {
			lo = p + 1
		}
	}
	insertion_sort_f64(a, lo, hi)
	return a[k]
}

// Computes Historical Simulation VaR and Acerbi-Tasche Expected Shortfall (CVaR) using Quickselect
compute_var_cvar_quickselect :: proc "contextless" (pnl: []f64, scratch: []f64, n: int, confidence: f64) -> VarMetrics {
	for i in 0 ..< n {
		scratch[i] = pnl[i]
	}
	tail_mass := 1.0 - confidence
	pos := tail_mass * f64(n)
	k_floor := int(pos)
	if k_floor < 1 { k_floor = 1 }
	if k_floor >= n { k_floor = n - 1 }

	// Partition around k_floor so scratch[0..<k_floor] are the k_floor worst PnLs
	q_val := quickselect_f64(scratch, n, k_floor)
	// Also find max of scratch[0..<k_floor] for linear interpolation when pos is non-integer
	q_prev := scratch[0]
	tail_sum := 0.0
	for i in 0 ..< k_floor {
		v := scratch[i]
		tail_sum += v
		if v > q_prev { q_prev = v }
	}
	frac := pos - f64(int(pos))
	// Interpolated VaR quantile
	var_pnl := q_prev + frac * (q_val - q_prev)
	// Acerbi-Tasche continuous ES = (sum_{i < floor(pos)} pnl[i] + frac * q_val) / pos
	es_pnl := (tail_sum + frac * q_val) / pos

	return VarMetrics{
		var_loss  = -var_pnl,
		cvar_loss = -es_pnl,
	}
}

// Reference full-sort VaR/CVaR for exact cross-verification
compute_var_cvar_sorted :: proc "contextless" (pnl: []f64, scratch: []f64, n: int, confidence: f64) -> VarMetrics {
	for i in 0 ..< n {
		scratch[i] = pnl[i]
	}
	quicksort_f64(scratch, 0, n - 1)
	tail_mass := 1.0 - confidence
	pos := tail_mass * f64(n)
	k_floor := int(pos)
	if k_floor < 1 { k_floor = 1 }
	if k_floor >= n { k_floor = n - 1 }

	q_prev := scratch[k_floor - 1]
	q_val := scratch[k_floor]
	frac := pos - f64(int(pos))
	var_pnl := q_prev + frac * (q_val - q_prev)

	tail_sum := 0.0
	for i in 0 ..< k_floor {
		tail_sum += scratch[i]
	}
	es_pnl := (tail_sum + frac * q_val) / pos
	return VarMetrics{
		var_loss  = -var_pnl,
		cvar_loss = -es_pnl,
	}
}

// Age-weighted (Boudoukh-Richardson-Whitelaw) VaR & CVaR
quicksort_weighted :: proc "contextless" (a: []WeightedPnl, lo_in, hi_in: int) {
	lo := lo_in
	hi := hi_in
	for lo < hi {
		pivot := a[lo + (hi - lo) / 2].pnl
		i := lo
		j := hi
		for i <= j {
			for a[i].pnl < pivot { i += 1 }
			for a[j].pnl > pivot { j -= 1 }
			if i <= j {
				a[i], a[j] = a[j], a[i]
				i += 1
				j -= 1
			}
		}
		if j - lo < hi - i {
			if lo < j { quicksort_weighted(a, lo, j) }
			lo = i
		} else {
			if i < hi { quicksort_weighted(a, i, hi) }
			hi = j
		}
	}
}

compute_brw_var_cvar :: proc "contextless" (pnl: []f64, wbuf: []WeightedPnl, n: int, lambda: f64, confidence: f64) -> VarMetrics {
	// Weight w_age = (1 - lambda) / (1 - lambda^n) * lambda^(n - 1 - age_idx)
	pow_lam := 1.0
	w_sum := 0.0
	for i := n - 1; i >= 0; i -= 1 {
		wbuf[i] = WeightedPnl{pnl = pnl[i], weight = pow_lam, day = i}
		w_sum += pow_lam
		pow_lam *= lambda
	}
	inv_sum := 1.0 / w_sum
	for i in 0 ..< n {
		wbuf[i].weight *= inv_sum
	}

	quicksort_weighted(wbuf, 0, n - 1)

	alpha_tail := 1.0 - confidence
	cum_w := 0.0
	es_num := 0.0
	var_pnl := wbuf[0].pnl
	for i in 0 ..< n {
		w := wbuf[i].weight
		if cum_w + w >= alpha_tail {
			rem := alpha_tail - cum_w
			es_num += rem * wbuf[i].pnl
			var_pnl = wbuf[i].pnl
			break
		}
		cum_w += w
		es_num += w * wbuf[i].pnl
	}
	return VarMetrics{
		var_loss  = -var_pnl,
		cvar_loss = -(es_num / alpha_tail),
	}
}
