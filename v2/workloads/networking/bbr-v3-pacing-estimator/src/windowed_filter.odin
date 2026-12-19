package main

// 10-round windowed extremum ring + 3-stage Nichols windowed extremum filter
// for BBRv3 bandwidth (max-BW) and RTT (min-RTT) tracking.

BW_RING_LEN :: 10
FILTER_STAGES :: 3

WindowSample :: struct {
	value: u64,
	time:  u64,
}

// 10-round windowed extremum ring storing per-round delivery-rate peaks
// and providing O(1) push and O(10) windowed maximum queries.
BwRoundRing :: struct {
	entries: [BW_RING_LEN]WindowSample,
	head:    u32,
	count:   u32,
}

bw_ring_reset :: proc "contextless" (r: ^BwRoundRing) {
	for i := 0; i < BW_RING_LEN; i += 1 {
		r.entries[i] = WindowSample{value = 0, time = 0}
	}
	r.head = 0
	r.count = 0
}

bw_ring_push :: proc "contextless" (r: ^BwRoundRing, bw: u64, round_id: u64) {
	r.entries[r.head] = WindowSample{value = bw, time = round_id}
	r.head = (r.head + 1) % BW_RING_LEN
	if r.count < BW_RING_LEN {
		r.count += 1
	}
}

bw_ring_update_current :: proc "contextless" (r: ^BwRoundRing, bw: u64, round_id: u64) {
	if r.count == 0 {
		bw_ring_push(r, bw, round_id)
		return
	}
	idx := (r.head + BW_RING_LEN - 1) % BW_RING_LEN
	if r.entries[idx].time == round_id {
		if bw > r.entries[idx].value {
			r.entries[idx].value = bw
		}
	} else {
		bw_ring_push(r, bw, round_id)
	}
}

// Returns (windowed_max_bw, second_max_bw) across the last `window_rounds` rounds.
bw_ring_query :: proc "contextless" (r: ^BwRoundRing, cur_round: u64, window_rounds: u64) -> (u64, u64) {
	best: u64 = 0
	second: u64 = 0
	n := int(r.count)
	for i := 0; i < n; i += 1 {
		e := r.entries[i]
		if cur_round >= e.time && (cur_round - e.time) <= window_rounds {
			if e.value >= best {
				second = best
				best = e.value
			} else if e.value > second {
				second = e.value
			}
		}
	}
	return best, second
}

// Kathleen Nichols' 3-stage windowed extremum filter (tracks either max or min).
ExtremumFilter :: struct {
	s:       [FILTER_STAGES]WindowSample,
	win_len: u64,
	is_max:  bool,
}

extremum_reset :: proc "contextless" (f: ^ExtremumFilter, win_len: u64, val: u64, t: u64, is_max: bool) {
	f.win_len = win_len
	f.is_max = is_max
	for i := 0; i < FILTER_STAGES; i += 1 {
		f.s[i] = WindowSample{value = val, time = t}
	}
}

extremum_better :: proc "contextless" (f: ^ExtremumFilter, a: u64, b: u64) -> bool {
	if f.is_max {
		return a >= b
	}
	return a <= b
}

extremum_update :: proc "contextless" (f: ^ExtremumFilter, val: u64, t: u64) -> u64 {
	// If new sample beats best or best has expired, reset all 3 stages.
	if extremum_better(f, val, f.s[0].value) || (t - f.s[2].time) > f.win_len {
		for i := 0; i < FILTER_STAGES; i += 1 {
			f.s[i] = WindowSample{value = val, time = t}
		}
		return val
	}

	if extremum_better(f, val, f.s[1].value) {
		f.s[1] = WindowSample{value = val, time = t}
		f.s[2] = WindowSample{value = val, time = t}
	} else if extremum_better(f, val, f.s[2].value) {
		f.s[2] = WindowSample{value = val, time = t}
	}

	dt := t - f.s[0].time
	if dt > f.win_len {
		// Expire oldest sample; shift stage 1 -> 0, stage 2 -> 1
		f.s[0] = f.s[1]
		f.s[1] = f.s[2]
		f.s[2] = WindowSample{value = val, time = t}
		if (t - f.s[0].time) > f.win_len {
			f.s[0] = f.s[1]
			f.s[1] = f.s[2]
		}
	} else if f.s[1].value == f.s[0].value && dt > (f.win_len >> 2) {
		// Quarter-window shift
		f.s[1] = WindowSample{value = val, time = t}
		f.s[2] = WindowSample{value = val, time = t}
	} else if f.s[2].value == f.s[1].value && dt > (f.win_len >> 1) {
		// Half-window shift
		f.s[2] = WindowSample{value = val, time = t}
	}

	return f.s[0].value
}
