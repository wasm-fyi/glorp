package main

FILTER_SIZE :: 8
MAX_PEERS :: 8

PeerFilter :: struct {
	samples:    [FILTER_SIZE]NtpSample,
	head:       int,
	count:      int,
	root_delay: f64,
	root_disp:  f64,
	stratum:    u8,
	offset:     f64,
	delay:      f64,
	dispersion: f64,
	jitter:     f64,
	root_dist:  f64,
	valid:      bool,
}

MarzulloEndpoint :: struct {
	coord: f64,
	kind:  i32, // -1 = start, +1 = end
}

MarzulloResult :: struct {
	low:            f64,
	high:           f64,
	combined_offset: f64,
	truechimer_mask: u32,
	truechimer_cnt: int,
	falseticker_cnt: int,
	valid:          bool,
}

peer_filter_init :: proc "contextless" (pf: ^PeerFilter) {
	pf^ = PeerFilter{}
}

peer_filter_push :: proc "contextless" (pf: ^PeerFilter, s: NtpSample, pkt: ^NtpPacket) {
	pf.samples[pf.head] = s
	pf.head = (pf.head + 1) % FILTER_SIZE
	if pf.count < FILTER_SIZE {
		pf.count += 1
	}
	pf.root_delay = q16_16_to_sec(pkt.root_delay)
	pf.root_disp = q16_16_to_sec(pkt.root_disp)
	pf.stratum = pkt.stratum
	peer_filter_update(pf, s.epoch)
}

peer_filter_update :: proc "contextless" (pf: ^PeerFilter, now_epoch: f64) {
	ord: [FILTER_SIZE]NtpSample
	n := 0
	// Collect valid samples from newest to oldest, adding aging dispersion
	for age := 0; age < pf.count; age += 1 {
		idx := (pf.head - 1 - age + FILTER_SIZE) % FILTER_SIZE
		s := pf.samples[idx]
		if s.valid {
			dt := now_epoch - s.epoch
			if dt < 0.0 do dt = 0.0
			s.dispersion += NTP_PHI * dt
			ord[n] = s
			n += 1
		}
	}

	if n == 0 {
		pf.valid = false
		return
	}

	// RFC 5905 filter dispersion over shift register (oldest/invalid slots penalized by NTP_MAX_DISP)
	disp_sum := 0.0
	weight := 0.5
	for i := 0; i < FILTER_SIZE; i += 1 {
		d := NTP_MAX_DISP
		if i < n {
			d = ord[i].dispersion
		}
		disp_sum += weight * d
		weight *= 0.5
	}

	// Sort valid samples by delay ascending (insertion sort on <= 8 items)
	for i := 1; i < n; i += 1 {
		key := ord[i]
		j := i - 1
		for j >= 0 && ord[j].delay > key.delay {
			ord[j + 1] = ord[j]
			j -= 1
		}
		ord[j + 1] = key
	}

	best := ord[0]
	pf.offset = best.offset
	pf.delay = best.delay
	pf.dispersion = disp_sum

	// RMS peer jitter relative to minimum-delay sample
	if n > 1 {
		sq_sum := 0.0
		for i := 1; i < n; i += 1 {
			diff := ord[i].offset - best.offset
			sq_sum += diff * diff
		}
		pf.jitter = m_sqrt(sq_sum / f64(n - 1))
	} else {
		pf.jitter = NTP_MIN_DISP
	}

	// Root distance Lambda = (root_delay + peer_delay)/2 + root_disp + peer_disp + peer_jitter
	pf.root_dist = 0.5 * (pf.root_delay + pf.delay) + pf.root_disp + pf.dispersion + pf.jitter
	pf.valid = true
}

// RFC 5905 §11.2.1 Marzullo's interval intersection + truechimer weighted combining
marzullo_select :: proc "contextless" (peers: []PeerFilter, count: int) -> MarzulloResult {
	res := MarzulloResult{}
	eps: [2 * MAX_PEERS]MarzulloEndpoint
	m := 0
	n_peers := count > MAX_PEERS ? MAX_PEERS : count

	for i := 0; i < n_peers; i += 1 {
		if !peers[i].valid do continue
		lo := peers[i].offset - peers[i].root_dist
		hi := peers[i].offset + peers[i].root_dist
		eps[m] = MarzulloEndpoint{coord = lo, kind = -1}
		eps[m + 1] = MarzulloEndpoint{coord = hi, kind = +1}
		m += 2
	}

	if m == 0 do return res

	// Sort endpoints by coord ascending, then kind ascending (-1 start before +1 end)
	for i := 1; i < m; i += 1 {
		key := eps[i]
		j := i - 1
		for j >= 0 && (eps[j].coord > key.coord || (eps[j].coord == key.coord && eps[j].kind > key.kind)) {
			eps[j + 1] = eps[j]
			j -= 1
		}
		eps[j + 1] = key
	}

	// Sweep to find maximum overlap interval [best_lo, best_hi]
	cur_overlap := 0
	best_overlap := 0
	best_lo := 0.0
	best_hi := 0.0
	in_best := false

	for i := 0; i < m; i += 1 {
		// Note: endpoint.kind == -1 adds a peer (+1 overlap), +1 removes a peer (-1 overlap)
		cur_overlap -= int(eps[i].kind)
		if cur_overlap > best_overlap {
			best_overlap = cur_overlap
			best_lo = eps[i].coord
			in_best = true
		} else if in_best && cur_overlap < best_overlap {
			best_hi = eps[i].coord
			in_best = false
		}
	}

	// Require strict majority if >= 2 peers, or at least 1
	valid_peers := m / 2
	if best_overlap == 0 || (valid_peers >= 3 && best_overlap * 2 <= valid_peers) {
		return res
	}

	res.low = best_lo
	res.high = best_hi

	// Classify truechimers (midpoints inside [best_lo, best_hi] or intervals overlapping it)
	w_sum := 0.0
	wo_sum := 0.0
	for i := 0; i < n_peers; i += 1 {
		if !peers[i].valid do continue
		lo := peers[i].offset - peers[i].root_dist
		hi := peers[i].offset + peers[i].root_dist
		if hi >= best_lo && lo <= best_hi && peers[i].offset >= best_lo && peers[i].offset <= best_hi {
			res.truechimer_mask |= (u32(1) << u32(i))
			res.truechimer_cnt += 1
			d := peers[i].root_dist > 1.0e-6 ? peers[i].root_dist : 1.0e-6
			w := 1.0 / d
			w_sum += w
			wo_sum += w * peers[i].offset
		} else {
			res.falseticker_cnt += 1
		}
	}

	if res.truechimer_cnt > 0 && w_sum > 0.0 {
		res.combined_offset = wo_sum / w_sum
		res.valid = true
	}
	return res
}
