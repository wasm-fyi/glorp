package main

Partition :: struct {
	start: int,
	end:   int,
}

g_min_dq: MonoDeque
g_max_dq: MonoDeque

find_partitions :: proc "contextless" (rows: []Row, out_parts: []Partition) -> int {
	n := len(rows)
	if n == 0 do return 0
	count := 0
	start := 0
	for i := 1; i <= n; i += 1 {
		if i == n || rows[i].partition_key != rows[start].partition_key {
			out_parts[count] = Partition{start = start, end = i}
			count += 1
			start = i
		}
	}
	return count
}

eval_partition_window :: proc "contextless" (
	part: []Row,
	out: []WindowResult,
	rows_pre: int,
	rows_fol: int,
	range_pre: i64,
	range_fol: i64,
) {
	m := len(part)
	if m == 0 do return

	// 1. Ranking, Navigation (LAG/LEAD/FIRST_VALUE/LAST_VALUE), and Running Sum
	first_v := part[0].value
	last_v := part[m - 1].value
	run_sum: i64 = 0
	cur_rank: u32 = 1
	cur_dense: u32 = 1

	for i := 0; i < m; i += 1 {
		if i > 0 && part[i].order_key != part[i - 1].order_key {
			cur_rank = u32(i + 1)
			cur_dense += 1
		}
		run_sum += part[i].value

		lag_v: i64 = -999999
		if i >= 2 {
			lag_v = part[i - 2].value
		}
		lead_v: i64 = 999999
		if i + 2 < m {
			lead_v = part[i + 2].value
		}

		out[i].row_number = u32(i + 1)
		out[i].rank = cur_rank
		out[i].dense_rank = cur_dense
		out[i].lag2 = lag_v
		out[i].lead2 = lead_v
		out[i].first_val = first_v
		out[i].last_val = last_v
		out[i].running_sum = run_sum
	}

	// 2. Sliding ROWS BETWEEN rows_pre PRECEDING AND rows_fol FOLLOWING
	deque_reset(&g_min_dq)
	deque_reset(&g_max_dq)

	win_l := 0
	win_r := 0
	cur_sum: i64 = 0

	for i := 0; i < m; i += 1 {
		target_l := i - rows_pre
		if target_l < 0 do target_l = 0
		target_r := i + rows_fol + 1
		if target_r > m do target_r = m

		for win_r < target_r {
			v := part[win_r].value
			cur_sum += v
			for !deque_empty(&g_min_dq) && part[deque_back(&g_min_dq)].value >= v {
				deque_pop_back(&g_min_dq)
			}
			deque_push_back(&g_min_dq, win_r)

			for !deque_empty(&g_max_dq) && part[deque_back(&g_max_dq)].value <= v {
				deque_pop_back(&g_max_dq)
			}
			deque_push_back(&g_max_dq, win_r)
			win_r += 1
		}

		for win_l < target_l {
			cur_sum -= part[win_l].value
			win_l += 1
		}

		for !deque_empty(&g_min_dq) && deque_front(&g_min_dq) < win_l {
			deque_pop_front(&g_min_dq)
		}
		for !deque_empty(&g_max_dq) && deque_front(&g_max_dq) < win_l {
			deque_pop_front(&g_max_dq)
		}

		out[i].rows_sum = cur_sum
		out[i].rows_count = u32(win_r - win_l)
		out[i].rows_min = part[deque_front(&g_min_dq)].value
		out[i].rows_max = part[deque_front(&g_max_dq)].value
	}

	// 3. Sliding RANGE BETWEEN range_pre PRECEDING AND range_fol FOLLOWING
	deque_reset(&g_min_dq)
	deque_reset(&g_max_dq)

	win_l = 0
	win_r = 0
	cur_sum = 0

	for i := 0; i < m; i += 1 {
		lo_key := part[i].order_key - range_pre
		hi_key := part[i].order_key + range_fol

		for win_r < m && part[win_r].order_key <= hi_key {
			v := part[win_r].value
			cur_sum += v
			for !deque_empty(&g_min_dq) && part[deque_back(&g_min_dq)].value >= v {
				deque_pop_back(&g_min_dq)
			}
			deque_push_back(&g_min_dq, win_r)

			for !deque_empty(&g_max_dq) && part[deque_back(&g_max_dq)].value <= v {
				deque_pop_back(&g_max_dq)
			}
			deque_push_back(&g_max_dq, win_r)
			win_r += 1
		}

		for win_l < win_r && part[win_l].order_key < lo_key {
			cur_sum -= part[win_l].value
			win_l += 1
		}

		for !deque_empty(&g_min_dq) && deque_front(&g_min_dq) < win_l {
			deque_pop_front(&g_min_dq)
		}
		for !deque_empty(&g_max_dq) && deque_front(&g_max_dq) < win_l {
			deque_pop_front(&g_max_dq)
		}

		out[i].range_sum = cur_sum
		out[i].range_count = u32(win_r - win_l)
		if win_r > win_l {
			out[i].range_min = part[deque_front(&g_min_dq)].value
			out[i].range_max = part[deque_front(&g_max_dq)].value
		} else {
			out[i].range_min = 0
			out[i].range_max = 0
		}
	}
}

// Reference brute-force verifier on a single partition
verify_partition_naive :: proc "contextless" (
	part: []Row,
	got: []WindowResult,
	rows_pre: int,
	rows_fol: int,
	range_pre: i64,
	range_fol: i64,
) -> bool {
	m := len(part)
	for i := 0; i < m; i += 1 {
		// ROWS frame
		rl := i - rows_pre
		if rl < 0 do rl = 0
		rr := i + rows_fol + 1
		if rr > m do rr = m

		rsum: i64 = 0
		rmin := part[rl].value
		rmax := part[rl].value
		for k := rl; k < rr; k += 1 {
			v := part[k].value
			rsum += v
			if v < rmin do rmin = v
			if v > rmax do rmax = v
		}
		if got[i].rows_sum != rsum || got[i].rows_count != u32(rr - rl) ||
		   got[i].rows_min != rmin || got[i].rows_max != rmax {
			return false
		}

		// RANGE frame
		lo_k := part[i].order_key - range_pre
		hi_k := part[i].order_key + range_fol
		gsum: i64 = 0
		gcnt: u32 = 0
		gmin: i64 = 0
		gmax: i64 = 0
		for k := 0; k < m; k += 1 {
			ok := part[k].order_key
			if ok >= lo_k && ok <= hi_k {
				v := part[k].value
				if gcnt == 0 {
					gmin = v
					gmax = v
				} else {
					if v < gmin do gmin = v
					if v > gmax do gmax = v
				}
				gsum += v
				gcnt += 1
			}
		}
		if got[i].range_sum != gsum || got[i].range_count != gcnt ||
		   got[i].range_min != gmin || got[i].range_max != gmax {
			return false
		}
	}
	return true
}
