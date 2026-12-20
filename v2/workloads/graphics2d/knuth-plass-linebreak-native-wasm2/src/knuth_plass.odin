package main

MAX_DP_NODES :: 2048

DpNode :: struct {
	item_idx:      i32, // -1 for start of paragraph
	line:          u32,
	fitness_class: u8,
	total_demerit: f64,
	ratio:         f64,
	prev_node:     i32,
	active:        bool,
}

LineBreak :: struct {
	start_item:    u32,
	end_item:      u32,
	ratio:         f64,
	fitness_class: u8,
	demerit:       f64,
}

LayoutResult :: struct {
	lines:         [MAX_LINES]LineBreak,
	num_lines:     u32,
	total_demerit: f64,
	box_x_hash:    u64,
}

fabs_d :: proc "contextless" (v: f64) -> f64 {
	return v < 0.0 ? -v : v
}

fmin_d :: proc "contextless" (a, b: f64) -> f64 {
	return a < b ? a : b
}

is_feasible_break :: proc "contextless" (s: ^ItemStream, idx: u32) -> bool {
	it := s.items[idx]
	if it.kind == .Penalty {
		return it.penalty < INF_PENALTY
	}
	if it.kind == .Glue {
		return idx > 0 && s.items[idx - 1].kind == .Box
	}
	return false
}

// Compute sum of widths, stretch, shrink from break after `start_break` to break at `end_idx`
// Skipping leading glue/non-box items at start of new line.
measure_line_span :: proc "contextless" (
	s: ^ItemStream,
	start_break: i32,
	end_idx: u32,
) -> (
	first_non_glue: u32,
	w: f64,
	stretch: f64,
	shrink: f64,
) {
	pos := start_break < 0 ? u32(0) : u32(start_break + 1)
	for pos < end_idx {
		k := s.items[pos].kind
		if k == .Box || (k == .Penalty && s.items[pos].penalty <= -INF_PENALTY) {
			break
		}
		pos += 1
	}

	w = s.pref_w[end_idx] - s.pref_w[pos]
	stretch = s.pref_stretch[end_idx] - s.pref_stretch[pos]
	shrink = s.pref_shrink[end_idx] - s.pref_shrink[pos]

	if s.items[end_idx].kind == .Penalty {
		w += s.items[end_idx].width
	}
	return pos, w, stretch, shrink
}

compute_ratio :: proc "contextless" (avail_w, line_w, stretch, shrink: f64) -> f64 {
	diff := avail_w - line_w
	if diff > 0.0 {
		if stretch <= 1e-9 do return 1000.0
		return diff / stretch
	} else if diff < 0.0 {
		if shrink <= 1e-9 do return -1000.0
		return diff / shrink
	}
	return 0.0
}

classify_fitness :: proc "contextless" (r: f64) -> u8 {
	if r < -0.5 do return 0 // tight
	if r <= 0.5 do return 1 // normal
	if r <= 1.0 do return 2 // loose
	return 3                // very loose
}

compute_demerit :: proc "contextless" (
	r: f64,
	p: f64,
	flagged_cur: bool,
	flagged_prev: bool,
	fc_cur: u8,
	fc_prev: u8,
) -> f64 {
	ar := fabs_d(r)
	badness := 100.0 * ar * ar * ar
	if badness > 10000.0 do badness = 10000.0

	d: f64
	if p >= 0.0 {
		t := 1.0 + badness + p
		d = t * t
	} else if p > -INF_PENALTY {
		t := 1.0 + badness
		d = t * t - p * p
	} else {
		t := 1.0 + badness
		d = t * t
	}

	if flagged_cur && flagged_prev {
		d += FLAG_DEMERIT
	}
	diff_c := int(fc_cur) - int(fc_prev)
	if diff_c > 1 || diff_c < -1 {
		d += FITNESS_DEMERIT
	}
	return d
}

g_dp_nodes: [MAX_DP_NODES]DpNode

solve_knuth_plass_pass :: proc "contextless" (
	s: ^ItemStream,
	line_widths: []f64,
	tolerance: f64,
	emergency_stretch: f64,
	out: ^LayoutResult,
) -> bool {
	n_nodes: i32 = 1
	g_dp_nodes[0] = DpNode{
		item_idx = -1,
		line = 0,
		fitness_class = 1,
		total_demerit = 0.0,
		ratio = 0.0,
		prev_node = -1,
		active = true,
	}

	for idx: u32 = 0; idx < s.count; idx += 1 {
		if !is_feasible_break(s, idx) do continue

		it := s.items[idx]
		cur_flagged := it.kind == .Penalty && it.flagged
		cur_p := it.kind == .Penalty ? it.penalty : 0.0

		// Best candidate per fitness class 0..3 for this breakpoint
		best_dem: [4]f64 = {DEMERIT_INF, DEMERIT_INF, DEMERIT_INF, DEMERIT_INF}
		best_prev: [4]i32 = {-1, -1, -1, -1}
		best_ratio: [4]f64 = {0.0, 0.0, 0.0, 0.0}
		best_line: [4]u32 = {0, 0, 0, 0}

		for ni: i32 = 0; ni < n_nodes; ni += 1 {
			node := &g_dp_nodes[ni]
			if !node.active do continue

			line_idx := int(node.line)
			avail_w := line_idx < len(line_widths) ? line_widths[line_idx] : line_widths[len(line_widths) - 1]
			_, lw, st, sk := measure_line_span(s, node.item_idx, idx)
			r := compute_ratio(avail_w, lw, st + emergency_stretch, sk)

			if r < -1.0 || cur_p <= -INF_PENALTY {
				// Deactivate active node once line gets too compressed or forced break reached
				node.active = false
			}

			if r >= -1.0 && r <= tolerance {
				// Clamp ratio on final forced line if stretching to infinity
				eff_r := r
				if cur_p <= -INF_PENALTY && eff_r > 0.0 {
					eff_r = 0.0
				}
				fc := classify_fitness(eff_r)
				prev_flagged := node.item_idx >= 0 &&
					s.items[node.item_idx].kind == .Penalty &&
					s.items[node.item_idx].flagged
				d := node.total_demerit + compute_demerit(eff_r, cur_p, cur_flagged, prev_flagged, fc, node.fitness_class)
				if d < best_dem[fc] {
					best_dem[fc] = d
					best_prev[fc] = ni
					best_ratio[fc] = eff_r
					best_line[fc] = node.line + 1
				}
			}
		}

		// Find overall minimum demerit across classes to prune hopelessly bad classes
		min_d := DEMERIT_INF
		for c in 0 ..< 4 {
			if best_dem[c] < min_d do min_d = best_dem[c]
		}
		if min_d < DEMERIT_INF * 0.5 {
			for c in 0 ..< 4 {
				if best_prev[c] >= 0 && best_dem[c] <= min_d + FITNESS_DEMERIT * 2.0 {
					if n_nodes < MAX_DP_NODES {
						g_dp_nodes[n_nodes] = DpNode{
							item_idx = i32(idx),
							line = best_line[c],
							fitness_class = u8(c),
							total_demerit = best_dem[c],
							ratio = best_ratio[c],
							prev_node = best_prev[c],
							active = cur_p > -INF_PENALTY,
						}
						n_nodes += 1
					}
				}
			}
		}
	}

	// Select best terminal node at final item (s.count - 1)
	final_idx := i32(s.count - 1)
	best_final: i32 = -1
	best_total := DEMERIT_INF
	for ni: i32 = 0; ni < n_nodes; ni += 1 {
		if g_dp_nodes[ni].item_idx == final_idx && g_dp_nodes[ni].total_demerit < best_total {
			best_total = g_dp_nodes[ni].total_demerit
			best_final = ni
		}
	}
	if best_final < 0 do return false

	// Backtrack into temporary reverse list
	rev_nodes: [MAX_LINES]i32
	n_rev: u32 = 0
	cur := best_final
	for cur > 0 && n_rev < MAX_LINES {
		rev_nodes[n_rev] = cur
		n_rev += 1
		cur = g_dp_nodes[cur].prev_node
	}

	out.num_lines = n_rev
	out.total_demerit = best_total
	out.box_x_hash = 14695981039346656037

	for li: u32 = 0; li < n_rev; li += 1 {
		ni := rev_nodes[n_rev - 1 - li]
		node := g_dp_nodes[ni]
		prev := g_dp_nodes[node.prev_node]
		start_pos, _, _, _ := measure_line_span(s, prev.item_idx, u32(node.item_idx))
		out.lines[li] = LineBreak{
			start_item = start_pos,
			end_item = u32(node.item_idx),
			ratio = node.ratio,
			fitness_class = node.fitness_class,
			demerit = node.total_demerit - prev.total_demerit,
		}

		// Position every box and glue on the line using justified ratio
		xpos := 0.0
		for k := start_pos; k < u32(node.item_idx); k += 1 {
			it := s.items[k]
			if it.kind == .Box {
				qx := u64(i64(xpos * 256.0))
				out.box_x_hash ~= (u64(li) << 40) ~ qx
				out.box_x_hash *= 1099511628211
				xpos += it.width
			} else if it.kind == .Glue {
				adj := node.ratio >= 0.0 ? it.width + node.ratio * it.stretch : it.width + node.ratio * it.shrink
				if adj < 0.0 do adj = 0.0
				xpos += adj
			}
		}
	}

	return true
}

solve_knuth_plass :: proc "contextless" (s: ^ItemStream, line_widths: []f64, out: ^LayoutResult) -> bool {
	if solve_knuth_plass_pass(s, line_widths, 1.0, 0.0, out) do return true
	if solve_knuth_plass_pass(s, line_widths, 2.5, 0.0, out) do return true
	if solve_knuth_plass_pass(s, line_widths, 6.0, 24.0, out) do return true
	return solve_knuth_plass_pass(s, line_widths, 100.0, 250.0, out)
}

// Greedy first-fit baseline for comparison in golden tests
solve_greedy_baseline :: proc "contextless" (s: ^ItemStream, line_w: f64) -> f64 {
	total_d := 0.0
	prev_break: i32 = -1
	prev_fc: u8 = 1
	prev_flagged := false

	last_good: i32 = -1
	last_good_r := 0.0

	for idx: u32 = 0; idx < s.count; idx += 1 {
		if !is_feasible_break(s, idx) do continue
		_, lw, st, sk := measure_line_span(s, prev_break, idx)
		r := compute_ratio(line_w, lw, st, sk)

		if r < -1.0 && last_good > prev_break {
			// Emit break at last_good
			it := s.items[last_good]
			p := it.kind == .Penalty ? it.penalty : 0.0
			fl := it.kind == .Penalty && it.flagged
			fc := classify_fitness(last_good_r)
			total_d += compute_demerit(last_good_r, p, fl, prev_flagged, fc, prev_fc)
			prev_break = last_good
			prev_fc = fc
			prev_flagged = fl
			last_good = -1
			// Re-evaluate current idx from new prev_break
			_, lw, st, sk = measure_line_span(s, prev_break, idx)
			r = compute_ratio(line_w, lw, st, sk)
		}

		if s.items[idx].kind == .Penalty && s.items[idx].penalty <= -INF_PENALTY {
			fc := classify_fitness(0.0)
			total_d += compute_demerit(0.0, -INF_PENALTY, true, prev_flagged, fc, prev_fc)
			break
		}

		last_good = i32(idx)
		last_good_r = r
	}
	return total_d
}
