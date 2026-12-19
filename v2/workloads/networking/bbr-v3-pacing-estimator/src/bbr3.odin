package main

// BBRv3 Congestion-Control FSM & Loss/ECN-aware Pacing Estimator
// Implements Startup, Drain, ProbeBW (Down/Cruise/Refill/Up), and ProbeRTT
// with 10-round max-BW ring, min-RTT tracking, inflight_hi/lo bounds,
// bw_hi/lo bounds, ECN alpha adaptation, and pacing quantum calculation.

MSS :: u64(1460)
INIT_CWND :: u64(10 * MSS)
MIN_PIPE_CWND :: u64(4 * MSS)
PROBE_RTT_WIN_US :: u64(5_000_000)   // 5s min_rtt expiration window
PROBE_RTT_DUR_US :: u64(200_000)     // 200ms ProbeRTT hold
STARTUP_GROWTH_THRESH :: f64(1.25)   // 25% bandwidth increase per round
FULL_BW_ROUNDS :: u32(3)
BBR_PACING_MARGIN :: f64(0.01)       // 1% pacing headroom
BBR_BETA :: f64(0.7)                 // multiplicative decrease factor on loss (1 - 0.3)
BBR_LOSS_THRESH :: f64(0.02)         // 2% packet loss threshold per round
BBR_ECN_THRESH :: f64(0.50)          // 50% CE fraction threshold
BBR_ECN_ALPHA_GAIN :: f64(0.0625)    // 1/16 EWMA gain for ecn_alpha
BBR_HEADROOM :: f64(0.85)            // 15% inflight_hi headroom

BbrMode :: enum u8 {
	STARTUP   = 0,
	DRAIN     = 1,
	PROBE_BW  = 2,
	PROBE_RTT = 3,
}

AckPhase :: enum u8 {
	PROBE_STARTING  = 0,
	PROBE_FEEDBACK  = 1,
	PROBE_STOPPING  = 2,
	INIT_PHASE      = 3,
}

ProbeBwSubstate :: enum u8 {
	DOWN   = 0,
	CRUISE = 1,
	REFILL = 2,
	UP     = 3,
}

RateSample :: struct {
	delivered:       u64, // bytes delivered over sample interval
	delivered_ce:    u64, // CE-marked bytes in interval
	lost:            u64, // bytes lost in interval
	newly_acked:     u64, // bytes newly ACKed in this event
	interval_us:     u64, // delivery interval (max of send/ack elapsed)
	rtt_us:          u64, // measured RTT sample
	prior_inflight:  u64,
	is_app_limited:  bool,
}

PacingOutput :: struct {
	pacing_rate_bps: u64,
	cwnd_bytes:      u64,
	send_quantum:    u64,
	next_send_us:    u64,
	target_bdp:      u64,
}

Bbr3State :: struct {
	mode:               BbrMode,
	substate:           ProbeBwSubstate,
	ack_phase:          AckPhase,

	// Bandwidth & RTT filters
	bw_ring:            BwRoundRing,
	max_bw_filter:      ExtremumFilter,
	min_rtt_filter:     ExtremumFilter,

	bw_hi:              u64, // upper bound on ProbeBW bandwidth (bytes/sec)
	bw_lo:              u64, // loss/ECN-capped short-term bandwidth
	bw_latest:          u64, // max delivery rate in current round
	max_bw:             u64, // long-term filtered max BW

	min_rtt_us:         u64,
	min_rtt_stamp_us:   u64,
	probe_rtt_done_us:  u64,
	probe_rtt_round_done: bool,

	// Round counting
	round_count:        u64,
	next_round_delivered: u64,
	delivered_total:    u64,
	round_start:        bool,

	// Full pipe detection (Startup)
	full_bw:            u64,
	full_bw_count:      u32,
	full_bw_reached:    bool,

	// Inflight & loss/ECN state
	cwnd:               u64,
	prior_cwnd:         u64,
	inflight:           u64,
	inflight_hi:        u64,
	inflight_lo:        u64,
	inflight_latest:    u64,

	round_delivered:    u64,
	round_delivered_ce: u64,
	round_lost:         u64,

	ecn_alpha:          f64,
	ecn_eligible:       bool,
	loss_in_round:      bool,
	ecn_in_round:       bool,

	// Gains & cycle timing
	pacing_gain:        f64,
	cwnd_gain:          f64,
	cycle_stamp_us:     u64,
	cycle_count:        u32,
	bw_probe_up_rounds: u32,
	bw_probe_up_acks:   u64,
	bw_probe_samples:   u32,

	// Pacer state
	pacing_rate_bps:    u64,
	next_send_us:       u64,
	idle_restart:       bool,
}

INF_U64 :: u64(0x3FFF_FFFF_FFFF_FFFF)

bbr3_init :: proc "contextless" (b: ^Bbr3State, now_us: u64, init_rtt_us: u64) {
	b.mode = .STARTUP
	b.substate = .DOWN
	b.ack_phase = .INIT_PHASE

	bw_ring_reset(&b.bw_ring)
	init_bw := (INIT_CWND * 1_000_000) / max(init_rtt_us, 100)
	extremum_reset(&b.max_bw_filter, 2, init_bw, 0, true)
	extremum_reset(&b.min_rtt_filter, PROBE_RTT_WIN_US, init_rtt_us, now_us, false)

	b.bw_hi = INF_U64
	b.bw_lo = INF_U64
	b.bw_latest = init_bw
	b.max_bw = init_bw
	bw_ring_push(&b.bw_ring, init_bw, 0)

	b.min_rtt_us = init_rtt_us
	b.min_rtt_stamp_us = now_us
	b.probe_rtt_done_us = 0
	b.probe_rtt_round_done = false

	b.round_count = 0
	b.next_round_delivered = 0
	b.delivered_total = 0
	b.round_start = false

	b.full_bw = init_bw
	b.full_bw_count = 0
	b.full_bw_reached = false

	b.cwnd = INIT_CWND
	b.prior_cwnd = INIT_CWND
	b.inflight = 0
	b.inflight_hi = INF_U64
	b.inflight_lo = INF_U64
	b.inflight_latest = 0

	b.round_delivered = 0
	b.round_delivered_ce = 0
	b.round_lost = 0

	b.ecn_alpha = 0.0
	b.ecn_eligible = true
	b.loss_in_round = false
	b.ecn_in_round = false

	b.pacing_gain = 2.77
	b.cwnd_gain = 2.0
	b.cycle_stamp_us = now_us
	b.cycle_count = 0
	b.bw_probe_up_rounds = 0
	b.bw_probe_up_acks = 0
	b.bw_probe_samples = 0

	b.pacing_rate_bps = u64(f64(init_bw) * 2.77)
	b.next_send_us = now_us
	b.idle_restart = false
}

// Compute effective BBRv3 bandwidth & inflight BDP using float-to-int saturating casts.
bbr3_bw :: proc "contextless" (b: ^Bbr3State) -> u64 {
	return min(b.max_bw, b.bw_lo)
}

bbr3_bdp :: proc "contextless" (b: ^Bbr3State, bw: u64, gain: f64) -> u64 {
	if b.min_rtt_us == INF_U64 || b.min_rtt_us == 0 {
		return INIT_CWND
	}
	// w = bw * min_rtt_us / 1e6 * gain
	bdp_f := (f64(bw) * f64(b.min_rtt_us) * 1e-6) * gain
	bdp_u := u64(bdp_f) // nontrapping-fptoint
	return max(bdp_u, MIN_PIPE_CWND)
}

bbr3_quantization_budget :: proc "contextless" (b: ^Bbr3State, inflight: u64) -> u64 {
	q := max(u64(2 * MSS), min(u64(64 * 1024), b.pacing_rate_bps / 1000))
	inflight_q := inflight + 3 * q
	if b.mode == .PROBE_BW && b.substate == .UP {
		inflight_q += 2 * MSS
	}
	return inflight_q
}

bbr3_set_gains :: proc "contextless" (b: ^Bbr3State) {
	switch b.mode {
	case .STARTUP:
		b.pacing_gain = 2.77
		b.cwnd_gain = 2.0
	case .DRAIN:
		b.pacing_gain = 0.35
		b.cwnd_gain = 2.0
	case .PROBE_BW:
		switch b.substate {
		case .DOWN:
			b.pacing_gain = 0.91
			b.cwnd_gain = 2.0
		case .CRUISE:
			b.pacing_gain = 1.0
			b.cwnd_gain = 2.0
		case .REFILL:
			b.pacing_gain = 1.0
			b.cwnd_gain = 2.0
		case .UP:
			b.pacing_gain = 1.25
			b.cwnd_gain = 2.25
		}
	case .PROBE_RTT:
		b.pacing_gain = 1.0
		b.cwnd_gain = 0.5
	}
}

bbr3_start_probe_bw_down :: proc "contextless" (b: ^Bbr3State, now_us: u64) {
	b.mode = .PROBE_BW
	b.substate = .DOWN
	b.cycle_stamp_us = now_us
	b.ack_phase = .PROBE_STOPPING
	b.bw_probe_samples = 0
	b.bw_probe_up_rounds = 0
	b.bw_probe_up_acks = 0
	bbr3_set_gains(b)
}

bbr3_start_probe_bw_cruise :: proc "contextless" (b: ^Bbr3State) {
	b.substate = .CRUISE
	bbr3_set_gains(b)
}

bbr3_start_probe_bw_refill :: proc "contextless" (b: ^Bbr3State) {
	b.bw_lo = INF_U64
	b.inflight_lo = INF_U64
	b.bw_probe_up_rounds = 0
	b.bw_probe_up_acks = 0
	b.ack_phase = .PROBE_STARTING
	b.substate = .REFILL
	bbr3_set_gains(b)
}

bbr3_start_probe_bw_up :: proc "contextless" (b: ^Bbr3State, now_us: u64) {
	b.ack_phase = .PROBE_STARTING
	b.cycle_stamp_us = now_us
	b.substate = .UP
	b.bw_probe_up_rounds = 0
	b.bw_probe_up_acks = 0
	bbr3_set_gains(b)
}

bbr3_check_loss_or_ecn_in_round :: proc "contextless" (b: ^Bbr3State) -> (bool, bool) {
	// Return (loss_exceeded, ecn_exceeded) using multivalue
	loss_hit := false
	ecn_hit := false
	if b.round_delivered + b.round_lost > 0 {
		loss_frac := f64(b.round_lost) / f64(b.round_delivered + b.round_lost)
		loss_hit = loss_frac > BBR_LOSS_THRESH
	}
	if b.round_delivered > 0 && b.ecn_eligible {
		ecn_frac := f64(b.round_delivered_ce) / f64(b.round_delivered)
		ecn_hit = ecn_frac > BBR_ECN_THRESH
	}
	return loss_hit, ecn_hit
}

bbr3_adapt_lower_bounds :: proc "contextless" (b: ^Bbr3State, rs: ^RateSample) {
	if b.mode == .PROBE_BW && b.substate == .UP {
		return
	}
	if b.loss_in_round {
		if b.bw_lo == INF_U64 {
			b.bw_lo = b.max_bw
		}
		if b.inflight_lo == INF_U64 {
			b.inflight_lo = b.cwnd
		}
		bw_beta := u64(f64(b.bw_lo) * BBR_BETA)
		b.bw_lo = max(b.bw_latest, bw_beta)
		inf_beta := u64(f64(b.inflight_lo) * BBR_BETA)
		b.inflight_lo = max(b.inflight_latest, inf_beta)
	}
	if b.ecn_in_round && b.ecn_eligible {
		ecn_factor := 1.0 - 0.5 * b.ecn_alpha
		if b.inflight_lo == INF_U64 {
			b.inflight_lo = b.cwnd
		}
		b.inflight_lo = max(MIN_PIPE_CWND, u64(f64(b.inflight_lo) * ecn_factor))
	}
	_ = rs
}

bbr3_adapt_upper_bounds :: proc "contextless" (b: ^Bbr3State, rs: ^RateSample) -> bool {
	if b.ack_phase == .PROBE_STARTING && b.round_start {
		b.ack_phase = .PROBE_FEEDBACK
	}
	if b.ack_phase == .PROBE_STOPPING && b.round_start {
		b.ack_phase = .INIT_PHASE
		b.bw_probe_samples = 0
	}

	loss_high, ecn_high := bbr3_check_loss_or_ecn_in_round(b)
	if loss_high || ecn_high {
		// Cap inflight_hi to safe headroom below queue saturation point
		inflight_at_loss := max(rs.prior_inflight, b.inflight_latest)
		if b.inflight_hi == INF_U64 {
			b.inflight_hi = max(inflight_at_loss, bbr3_bdp(b, b.max_bw, 1.0))
		} else {
			b.inflight_hi = min(b.inflight_hi, max(MIN_PIPE_CWND, u64(f64(inflight_at_loss) * BBR_HEADROOM)))
		}
		b.bw_hi = max(b.bw_latest, u64(f64(b.max_bw) * BBR_HEADROOM))
		return true
	}

	// Probe succeeded without excess loss/ECN -> raise inflight_hi smoothly
	if b.substate == .UP && rs.newly_acked > 0 {
		b.bw_probe_up_acks += rs.newly_acked
		delta := (b.bw_probe_up_acks * MSS) / max(b.cwnd, MSS)
		if delta >= MSS && b.inflight_hi != INF_U64 {
			b.inflight_hi += delta
			b.bw_probe_up_acks = 0
		}
	}
	return false
}

bbr3_update_model :: proc "contextless" (b: ^Bbr3State, rs: ^RateSample, now_us: u64) -> PacingOutput {
	// 1. Track delivered bytes & round transitions
	b.delivered_total += rs.newly_acked
	b.round_delivered += rs.newly_acked
	b.round_delivered_ce += rs.delivered_ce
	b.round_lost += rs.lost

	if rs.lost > 0 {
		b.loss_in_round = true
	}
	if rs.delivered_ce > 0 {
		b.ecn_in_round = true
	}

	b.round_start = false
	if b.delivered_total >= b.next_round_delivered {
		b.next_round_delivered = b.delivered_total + max(b.cwnd, INIT_CWND)
		b.round_count += 1
		b.round_start = true
		b.bw_latest = 0
		b.inflight_latest = 0

		// Update ECN alpha EWMA at round boundary
		if b.round_delivered > 0 && b.ecn_eligible {
			ce_ratio := f64(b.round_delivered_ce) / f64(b.round_delivered)
			b.ecn_alpha = (1.0 - BBR_ECN_ALPHA_GAIN) * b.ecn_alpha + BBR_ECN_ALPHA_GAIN * ce_ratio
		}
	}

	// 2. Compute delivery rate sample (bytes/sec)
	delivery_rate: u64 = 0
	if rs.interval_us > 0 && rs.delivered > 0 {
		delivery_rate = u64((f64(rs.delivered) * 1_000_000.0) / f64(rs.interval_us))
	}
	if delivery_rate > b.bw_latest {
		b.bw_latest = delivery_rate
	}
	if rs.prior_inflight > b.inflight_latest {
		b.inflight_latest = rs.prior_inflight
	}

	// 3. Update 10-round windowed max-BW ring & 2-round max-BW filter
	if delivery_rate > 0 && (!rs.is_app_limited || delivery_rate >= b.max_bw) {
		bw_ring_update_current(&b.bw_ring, delivery_rate, b.round_count)
		ring_max, _ := bw_ring_query(&b.bw_ring, b.round_count, BW_RING_LEN)
		short_max := extremum_update(&b.max_bw_filter, delivery_rate, b.round_count)
		b.max_bw = min(max(ring_max, short_max), b.bw_hi)
	}

	// 4. Update min-RTT filter & check ProbeRTT trigger
	if rs.rtt_us > 0 {
		min_r := extremum_update(&b.min_rtt_filter, rs.rtt_us, now_us)
		if rs.rtt_us <= b.min_rtt_us || (now_us - b.min_rtt_stamp_us) > PROBE_RTT_WIN_US {
			b.min_rtt_us = min_r
			b.min_rtt_stamp_us = now_us
		}
	}

	// 5. Phase state machine transitions
	switch b.mode {
	case .STARTUP:
		if b.round_start {
			// Check full-pipe plateau (less than 25% BW growth for 3 rounds)
			thresh := u64(f64(b.full_bw) * STARTUP_GROWTH_THRESH)
			if b.max_bw >= thresh {
				b.full_bw = b.max_bw
				b.full_bw_count = 0
			} else {
				b.full_bw_count += 1
				if b.full_bw_count >= FULL_BW_ROUNDS {
					b.full_bw_reached = true
				}
			}
			loss_hi, ecn_hi := bbr3_check_loss_or_ecn_in_round(b)
			if loss_hi || ecn_hi {
				b.full_bw_reached = true
				b.inflight_hi = max(bbr3_bdp(b, b.max_bw, 1.0), rs.prior_inflight)
			}
		}
		if b.full_bw_reached {
			b.mode = .DRAIN
			bbr3_set_gains(b)
		}

	case .DRAIN:
		bdp := bbr3_bdp(b, bbr3_bw(b), 1.0)
		if b.inflight <= bdp {
			bbr3_start_probe_bw_down(b, now_us)
		}

	case .PROBE_BW:
		if bbr3_adapt_upper_bounds(b, rs) && b.substate == .UP {
			bbr3_start_probe_bw_down(b, now_us)
		} else {
			bdp := bbr3_bdp(b, bbr3_bw(b), 1.0)
			elapsed := now_us - b.cycle_stamp_us
			switch b.substate {
			case .DOWN:
				if b.inflight <= bdp || elapsed > max(b.min_rtt_us, 10_000) {
					bbr3_start_probe_bw_cruise(b)
				}
			case .CRUISE:
				// Hold cruise until time for probe refill (~min_rtt * 4 or random-free schedule)
				if elapsed > max(b.min_rtt_us * 3, 40_000) {
					bbr3_start_probe_bw_refill(b)
				}
			case .REFILL:
				if b.round_start {
					bbr3_start_probe_bw_up(b, now_us)
				}
			case .UP:
				if b.round_start {
					b.bw_probe_up_rounds += 1
				}
				headroom_cap := u64(f64(b.inflight_hi) * BBR_HEADROOM)
				if b.inflight >= headroom_cap || elapsed > max(b.min_rtt_us * 2, 25_000) || b.bw_probe_up_rounds >= 2 {
					bbr3_start_probe_bw_down(b, now_us)
				}
			}
		}

		// Enter ProbeRTT if min_rtt window expired
		if (now_us - b.min_rtt_stamp_us) > PROBE_RTT_WIN_US {
			b.mode = .PROBE_RTT
			b.prior_cwnd = b.cwnd
			b.probe_rtt_done_us = 0
			b.probe_rtt_round_done = false
			bbr3_set_gains(b)
		}

	case .PROBE_RTT:
		target_prtt := max(MIN_PIPE_CWND, bbr3_bdp(b, bbr3_bw(b), 0.5))
		if b.probe_rtt_done_us == 0 && b.inflight <= target_prtt {
			b.probe_rtt_done_us = now_us + PROBE_RTT_DUR_US
			b.probe_rtt_round_done = false
		} else if b.probe_rtt_done_us != 0 {
			if b.round_start {
				b.probe_rtt_round_done = true
			}
			if b.probe_rtt_round_done && now_us >= b.probe_rtt_done_us {
				b.min_rtt_stamp_us = now_us
				b.cwnd = max(b.cwnd, b.prior_cwnd)
				bbr3_start_probe_bw_down(b, now_us)
			}
		}
	}

	// 6. Adapt lower bounds on round boundary and reset round accumulators
	if b.round_start {
		bbr3_adapt_lower_bounds(b, rs)
		b.round_delivered = 0
		b.round_delivered_ce = 0
		b.round_lost = 0
		b.loss_in_round = false
		b.ecn_in_round = false
	}

	// 7. Compute target pacing rate and congestion window
	bw := bbr3_bw(b)
	rate_f := f64(bw) * b.pacing_gain * (1.0 - BBR_PACING_MARGIN)
	b.pacing_rate_bps = max(u64(rate_f), u64(MSS * 10))

	target_bdp := bbr3_bdp(b, bw, b.cwnd_gain)
	budget := bbr3_quantization_budget(b, target_bdp)
	if b.mode == .PROBE_RTT {
		b.cwnd = min(b.cwnd, max(MIN_PIPE_CWND, bbr3_bdp(b, bw, 0.5)))
	} else {
		if b.full_bw_reached {
			b.cwnd = min(b.cwnd + rs.newly_acked, budget)
		} else if b.cwnd < budget || b.delivered_total < INIT_CWND {
			b.cwnd += rs.newly_acked
		}
		b.cwnd = min(b.cwnd, min(b.inflight_hi, b.inflight_lo))
		b.cwnd = max(b.cwnd, MIN_PIPE_CWND)
	}

	// 8. Compute send quantum & next paced transmission timestamp
	quantum := min(u64(64 * 1024), max(u64(2 * MSS), b.pacing_rate_bps / 1000))
	send_interval_us := u64((f64(quantum) * 1_000_000.0) / f64(max(b.pacing_rate_bps, 1)))
	b.next_send_us = max(b.next_send_us, now_us) + send_interval_us

	return PacingOutput{
		pacing_rate_bps = b.pacing_rate_bps,
		cwnd_bytes      = b.cwnd,
		send_quantum    = quantum,
		next_send_us    = b.next_send_us,
		target_bdp      = target_bdp,
	}
}
