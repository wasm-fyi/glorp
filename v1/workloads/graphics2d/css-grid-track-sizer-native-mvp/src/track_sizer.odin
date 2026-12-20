package main

resolve_min_fn :: proc "contextless" (spec: TrackSpec, avail: f32, definite: bool) -> f32 {
	switch spec.min_kind {
	case .FixedPx:
		return spec.min_val
	case .Percent:
		return (spec.min_val * 0.01 * avail) if definite else 0.0
	case .MinContent, .MaxContent, .Auto, .FlexFr, .MinMax, .FitContent:
		return 0.0
	}
	return 0.0
}

resolve_max_fn :: proc "contextless" (spec: TrackSpec, avail: f32, definite: bool) -> (f32, bool) {
	switch spec.max_kind {
	case .FixedPx:
		return spec.max_val, false
	case .Percent:
		if definite {
			return spec.max_val * 0.01 * avail, false
		}
		return 0.0, true
	case .FitContent:
		return spec.max_val, false
	case .MinContent, .MaxContent, .Auto, .FlexFr, .MinMax:
		return 0.0, true
	}
	return 0.0, true
}

track_is_intrinsic_min :: proc "contextless" (spec: TrackSpec) -> bool {
	return spec.min_kind == .MinContent || spec.min_kind == .MaxContent || spec.min_kind == .Auto
}

track_is_intrinsic_max :: proc "contextless" (spec: TrackSpec) -> bool {
	return spec.max_kind == .MinContent || spec.max_kind == .MaxContent || spec.max_kind == .Auto || spec.max_kind == .FitContent
}

// Distribute extra space across selected tracks in [start, end)
distribute_extra :: proc "contextless" (
	tracks: []GridTrack,
	start, end: i32,
	needed: f32,
	update_growth: bool,
	only_unbounded: bool,
) {
	if needed <= 0.0 { return }
	for t := start; t < end; t += 1 {
		tracks[t].item_incur = 0.0
		tracks[t].in_work = false
	}

	eligible: i32 = 0
	for t := start; t < end; t += 1 {
		sp := tracks[t].spec
		ok := false
		if !update_growth {
			ok = track_is_intrinsic_min(sp)
		} else {
			ok = track_is_intrinsic_max(sp) && (!only_unbounded || tracks[t].inf_limit)
		}
		if ok {
			tracks[t].in_work = true
			eligible += 1
		}
	}
	if eligible == 0 { return }

	rem := needed
	// Phase A: grow base_size up to growth_limit (when !update_growth), or grow growth_limit directly
	if !update_growth {
		for rem > 1e-4 {
			active: i32 = 0
			min_room: f32 = 1e12
			for t := start; t < end; t += 1 {
				if !tracks[t].in_work { continue }
				if tracks[t].inf_limit {
					active += 1
					continue
				}
				room := tracks[t].growth_limit - (tracks[t].base_size + tracks[t].item_incur)
				if room > 1e-4 {
					active += 1
					if room < min_room { min_room = room }
				} else {
					tracks[t].in_work = false
				}
			}
			if active == 0 { break }
			share := rem / f32(active)
			step := share if share < min_room else min_room
			if step <= 1e-5 { break }
			for t := start; t < end; t += 1 {
				if tracks[t].in_work {
					tracks[t].item_incur += step
					rem -= step
				}
			}
			if share <= min_room { break }
		}
		// If space still remains, distribute evenly to unbounded/max-content/auto tracks
		if rem > 1e-4 {
			grow_cnt: i32 = 0
			for t := start; t < end; t += 1 {
				if track_is_intrinsic_min(tracks[t].spec) {
					grow_cnt += 1
				}
			}
			if grow_cnt > 0 {
				share := rem / f32(grow_cnt)
				for t := start; t < end; t += 1 {
					if track_is_intrinsic_min(tracks[t].spec) {
						tracks[t].item_incur += share
					}
				}
			}
		}
		for t := start; t < end; t += 1 {
			tracks[t].base_size += tracks[t].item_incur
		}
	} else {
		// Growing growth_limits
		share := rem / f32(eligible)
		for t := start; t < end; t += 1 {
			if tracks[t].in_work {
				if tracks[t].inf_limit {
					tracks[t].growth_limit = tracks[t].base_size + share
					tracks[t].inf_limit = false
				} else {
					tracks[t].growth_limit += share
				}
				if tracks[t].spec.kind == .FitContent && tracks[t].growth_limit > tracks[t].spec.max_val {
					tracks[t].growth_limit = tracks[t].spec.max_val
				}
			}
		}
	}
}

solve_axis_tracks :: proc "contextless" (
	g: ^GridEngine,
	is_col: bool,
) {
	n := g.num_cols if is_col else g.num_rows
	if n <= 0 { return }
	tracks := g.cols[:n] if is_col else g.rows[:n]
	avail := g.container_w if is_col else g.container_h
	definite := g.definite_w if is_col else g.definite_h
	gap := g.col_gap if is_col else g.row_gap

	// Step 1: Initialize track sizes
	for t := i32(0); t < n; t += 1 {
		tr := &tracks[t]
		tr.base_size = resolve_min_fn(tr.spec, avail, definite)
		lim, inf := resolve_max_fn(tr.spec, avail, definite)
		tr.growth_limit = lim
		tr.inf_limit = inf
		tr.frozen = false
		if !tr.inf_limit && tr.growth_limit < tr.base_size {
			tr.growth_limit = tr.base_size
		}
	}

	// Step 2: Resolve intrinsic track sizes
	// 2a. Single-span items
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		span := it.col_span if is_col else it.row_span
		if span != 1 { continue }
		idx := it.col if is_col else it.row
		tr := &tracks[idx]
		min_c := it.min_w if is_col else it.min_h
		max_c := it.max_w if is_col else it.max_h

		if tr.spec.min_kind == .MinContent || tr.spec.min_kind == .Auto {
			if min_c > tr.base_size { tr.base_size = min_c }
		} else if tr.spec.min_kind == .MaxContent {
			if max_c > tr.base_size { tr.base_size = max_c }
		}

		if tr.spec.max_kind == .MinContent {
			if tr.inf_limit || min_c > tr.growth_limit {
				tr.growth_limit = min_c
				tr.inf_limit = false
			}
		} else if tr.spec.max_kind == .MaxContent || tr.spec.max_kind == .Auto {
			if tr.inf_limit || max_c > tr.growth_limit {
				tr.growth_limit = max_c
				tr.inf_limit = false
			}
		} else if tr.spec.max_kind == .FitContent {
			capped := max_c if max_c < tr.spec.max_val else tr.spec.max_val
			if capped < min_c { capped = min_c }
			if tr.inf_limit || capped > tr.growth_limit {
				tr.growth_limit = capped
				tr.inf_limit = false
			}
		}
		if !tr.inf_limit && tr.growth_limit < tr.base_size {
			tr.growth_limit = tr.base_size
		}
	}

	// 2b. Multi-span items sorted by increasing span
	max_span: i32 = 1
	for i := i32(0); i < g.num_items; i += 1 {
		sp := g.items[i].col_span if is_col else g.items[i].row_span
		if sp > max_span { max_span = sp }
	}
	for s := i32(2); s <= max_span; s += 1 {
		for i := i32(0); i < g.num_items; i += 1 {
			it := &g.items[i]
			sp := it.col_span if is_col else it.row_span
			if sp != s { continue }
			start := it.col if is_col else it.row
			end := start + sp
			min_c := it.min_w if is_col else it.min_h
			max_c := it.max_w if is_col else it.max_h
			gap_sum := f32(sp - 1) * gap

			// Update base sizes for minimum contribution
			cur_base: f32 = gap_sum
			for t := start; t < end; t += 1 { cur_base += tracks[t].base_size }
			if min_c > cur_base {
				distribute_extra(tracks, start, end, min_c - cur_base, false, false)
			}

			// Update growth limits for max contribution
			cur_lim: f32 = gap_sum
			has_inf := false
			for t := start; t < end; t += 1 {
				if tracks[t].inf_limit { has_inf = true } else { cur_lim += tracks[t].growth_limit }
			}
			if !has_inf && max_c > cur_lim {
				distribute_extra(tracks, start, end, max_c - cur_lim, true, false)
			} else if has_inf {
				// Grow finite-or-inf tracks against base_size sum
				cur_b2: f32 = gap_sum
				for t := start; t < end; t += 1 { cur_b2 += tracks[t].base_size }
				if max_c > cur_b2 {
					distribute_extra(tracks, start, end, max_c - cur_b2, true, true)
				}
			}
			for t := start; t < end; t += 1 {
				if !tracks[t].inf_limit && tracks[t].growth_limit < tracks[t].base_size {
					tracks[t].growth_limit = tracks[t].base_size
				}
			}
		}
	}

	// Ensure no remaining inf_limit tracks
	for t := i32(0); t < n; t += 1 {
		if tracks[t].inf_limit {
			tracks[t].growth_limit = tracks[t].base_size
			tracks[t].inf_limit = false
		}
	}

	// Step 3: Maximize Tracks using free space
	total_gaps := f32(n - 1) * gap
	if definite {
		used_base: f32 = total_gaps
		for t := i32(0); t < n; t += 1 { used_base += tracks[t].base_size }
		free_space := avail - used_base
		if free_space > 1e-4 {
			for free_space > 1e-4 {
				grow_cnt: i32 = 0
				min_room: f32 = 1e12
				for t := i32(0); t < n; t += 1 {
					room := tracks[t].growth_limit - tracks[t].base_size
					if room > 1e-4 {
						grow_cnt += 1
						if room < min_room { min_room = room }
					}
				}
				if grow_cnt == 0 { break }
				share := free_space / f32(grow_cnt)
				step := share if share < min_room else min_room
				for t := i32(0); t < n; t += 1 {
					if tracks[t].growth_limit - tracks[t].base_size > 1e-4 {
						tracks[t].base_size += step
						free_space -= step
					}
				}
				if share <= min_room { break }
			}
		}
	}

	// Step 4: Expand Flexible (fr) Tracks (§12.7 iterative freezing)
	if definite {
		for iter := 0; iter < MAX_TRACKS; iter += 1 {
			flex_sum: f32 = 0.0
			non_flex_used: f32 = total_gaps
			flex_cnt: i32 = 0
			for t := i32(0); t < n; t += 1 {
				if tracks[t].spec.max_kind == .FlexFr && !tracks[t].frozen {
					flex_sum += tracks[t].spec.max_val
					flex_cnt += 1
				} else {
					non_flex_used += tracks[t].base_size
				}
			}
			if flex_cnt == 0 || flex_sum <= 1e-6 { break }
			leftover := avail - non_flex_used
			if leftover < 0.0 { leftover = 0.0 }
			denom := flex_sum if flex_sum > 1.0 else 1.0
			flex_frac := leftover / denom

			froze_any := false
			for t := i32(0); t < n; t += 1 {
				if tracks[t].spec.max_kind == .FlexFr && !tracks[t].frozen {
					hyp := tracks[t].spec.max_val * flex_frac
					if hyp < tracks[t].base_size {
						tracks[t].frozen = true
						froze_any = true
					}
				}
			}
			if !froze_any {
				for t := i32(0); t < n; t += 1 {
					if tracks[t].spec.max_kind == .FlexFr && !tracks[t].frozen {
						hyp := tracks[t].spec.max_val * flex_frac
						if hyp > tracks[t].base_size {
							tracks[t].base_size = hyp
						}
					}
				}
				break
			}
		}
	} else {
		// Indefinite container: compute flex fraction from max(base_size / fr)
		flex_frac: f32 = 0.0
		for t := i32(0); t < n; t += 1 {
			if tracks[t].spec.max_kind == .FlexFr && tracks[t].spec.max_val > 1e-6 {
				cand := tracks[t].base_size / tracks[t].spec.max_val
				if cand > flex_frac { flex_frac = cand }
			}
		}
		for t := i32(0); t < n; t += 1 {
			if tracks[t].spec.max_kind == .FlexFr {
				hyp := tracks[t].spec.max_val * flex_frac
				if hyp > tracks[t].base_size {
					tracks[t].base_size = hyp
				}
			}
		}
	}

	// Step 5: Stretch auto tracks if definite space remains
	if definite {
		used: f32 = total_gaps
		auto_cnt: i32 = 0
		for t := i32(0); t < n; t += 1 {
			used += tracks[t].base_size
			if tracks[t].spec.kind == .Auto {
				auto_cnt += 1
			}
		}
		if auto_cnt > 0 && avail > used + 1e-4 {
			extra := (avail - used) / f32(auto_cnt)
			for t := i32(0); t < n; t += 1 {
				if tracks[t].spec.kind == .Auto {
					tracks[t].base_size += extra
				}
			}
		}
	}

	// Compute cumulative offsets
	pos: f32 = 0.0
	for t := i32(0); t < n; t += 1 {
		tracks[t].offset = pos
		pos += tracks[t].base_size + gap
	}
}

solve_grid_layout :: proc "contextless" (g: ^GridEngine) -> bool {
	if !place_grid_items(g) { return false }

	// 1. Solve column tracks
	solve_axis_tracks(g, true)

	// 2. Reflow text_area items against resolved column track span width -> update min_h/max_h
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		if it.text_area > 0.0 {
			c0 := it.col
			c1 := it.col + it.col_span - 1
			span_w := (g.cols[c1].offset + g.cols[c1].base_size) - g.cols[c0].offset
			if span_w < 16.0 { span_w = 16.0 }
			reflow_h := it.text_area / span_w
			if reflow_h > it.min_h { it.min_h = reflow_h }
			if reflow_h > it.max_h { it.max_h = reflow_h }
		}
	}

	// 3. Solve row tracks
	solve_axis_tracks(g, false)

	// 4. Compute final item rectangles [x, y, w, h] with alignment
	for i := i32(0); i < g.num_items; i += 1 {
		it := &g.items[i]
		c0 := it.col
		c1 := it.col + it.col_span - 1
		r0 := it.row
		r1 := it.row + it.row_span - 1

		area_x := g.cols[c0].offset
		area_w := (g.cols[c1].offset + g.cols[c1].base_size) - area_x
		area_y := g.rows[r0].offset
		area_h := (g.rows[r1].offset + g.rows[r1].base_size) - area_y

		iw := area_w
		ix := area_x
		if it.justify_self != .Stretch {
			pref := it.max_w if it.max_w < area_w else area_w
			iw = pref
			switch it.justify_self {
			case .Start:
				ix = area_x
			case .Center:
				ix = area_x + (area_w - iw) * 0.5
			case .End:
				ix = area_x + (area_w - iw)
			case .Stretch:
			}
		}

		ih := area_h
		iy := area_y
		if it.align_self != .Stretch {
			pref := it.max_h if it.max_h < area_h else area_h
			ih = pref
			switch it.align_self {
			case .Start:
				iy = area_y
			case .Center:
				iy = area_y + (area_h - ih) * 0.5
			case .End:
				iy = area_y + (area_h - ih)
			case .Stretch:
			}
		}

		it.rect = F32x4{ix, iy, iw, ih}
	}
	return true
}
