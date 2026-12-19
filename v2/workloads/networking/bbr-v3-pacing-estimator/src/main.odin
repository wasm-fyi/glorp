package main

// BBRv3 multi-scenario packet-level path simulator.
// Exercises Startup, Drain, ProbeBW (Down/Cruise/Refill/Up), and ProbeRTT
// across 4 deterministic network profiles with bottleneck shifts, loss bursts,
// and ECN CE marking.

PathProfile :: struct {
	base_bw_bps:   u64,
	base_rtt_us:   u64,
	shift_step:    u32,
	shifted_bw:    u64,
	loss_mod:      u32,
	ecn_mod:       u32,
	total_events:  u32,
}

g_bbr: Bbr3State

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 1099511628211
	return x
}

simulate_path :: proc "contextless" (p: PathProfile, seed_in: u64) -> (u64, u64) {
	now_us: u64 = 10_000
	bbr3_init(&g_bbr, now_us, p.base_rtt_us)

	seed := seed_in
	acc: u64 = 14695981039346656037
	queue_bytes: f64 = 0.0
	last_ack_us: u64 = now_us

	for step: u32 = 0; step < p.total_events; step += 1 {
		// Deterministic SplitMix-style PRNG
		seed += 0x9e3779b97f4a7c15
		z := (seed ~ (seed >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ~ (z >> 27)) * 0x94d049bb133111eb
		r := z ~ (z >> 31)

		cur_bw := p.base_bw_bps if step < p.shift_step else p.shifted_bw
		// Add periodic +/- 12% jitter to bottleneck capacity
		jitter_pct := 0.88 + 0.24 * (f64(r & 0xFF) / 255.0)
		link_bw := u64(f64(cur_bw) * jitter_pct)

		// Advance simulated time by ~1/4 RTT or pacing quantum
		dt_us := max(u64(500), p.base_rtt_us / 4)
		if step > 420 && step < 445 {
			// Force >5s idle/gap jump to trigger ProbeRTT expiration window
			dt_us = 280_000
		}
		now_us += dt_us

		// Update inflight packets sent at pacing_rate
		sent_f := (f64(g_bbr.pacing_rate_bps) * f64(dt_us)) * 1e-6
		sent_bytes := min(u64(sent_f), g_bbr.cwnd)
		if sent_bytes < MSS {
			sent_bytes = MSS
		}
		g_bbr.inflight = sent_bytes

		// Compute bottleneck drain + queue buildup
		drain_f := (f64(link_bw) * f64(dt_us)) * 1e-6
		total_demand := queue_bytes + f64(sent_bytes)
		delivered_f := min(total_demand, drain_f)
		queue_bytes = max(0.0, total_demand - delivered_f)
		delivered := max(u64(delivered_f), MSS)

		// Loss & ECN CE marking from queue overflow or random impairment
		lost: u64 = 0
		ce: u64 = 0
		bdp_bytes := (f64(link_bw) * f64(p.base_rtt_us)) * 1e-6
		if queue_bytes > bdp_bytes * 1.4 {
			overflow := u64(queue_bytes - bdp_bytes * 1.4)
			lost = min(overflow, MSS * 2)
			queue_bytes -= f64(lost)
		} else if p.loss_mod > 0 && (u32(r >> 16) % p.loss_mod) == 0 {
			lost = MSS
		}
		if queue_bytes > bdp_bytes * 0.45 || (p.ecn_mod > 0 && (u32(r >> 24) % p.ecn_mod) == 0) {
			ce = delivered / 3
		}

		// Queueing delay + base propagation RTT
		q_delay_us := u64((queue_bytes * 1_000_000.0) / f64(max(link_bw, 1)))
		sample_rtt := p.base_rtt_us + q_delay_us

		rs := RateSample{
			delivered      = delivered,
			delivered_ce   = ce,
			lost           = lost,
			newly_acked    = delivered,
			interval_us    = max(now_us - last_ack_us, 1),
			rtt_us         = sample_rtt,
			prior_inflight = g_bbr.inflight,
			is_app_limited = (step % 53) == 0,
		}
		last_ack_us = now_us

		out := bbr3_update_model(&g_bbr, &rs, now_us)
		g_bbr.inflight = g_bbr.inflight - min(g_bbr.inflight, delivered)

		acc = fnv1a64_u64(acc, out.pacing_rate_bps)
		acc = fnv1a64_u64(acc, out.cwnd_bytes)
		acc = fnv1a64_u64(acc, out.send_quantum)
		acc = fnv1a64_u64(acc, u64(g_bbr.mode) | (u64(g_bbr.substate) << 8) | (g_bbr.round_count << 16))
	}

	return acc, g_bbr.max_bw
}

@(export)
benchmark :: proc "c" () -> u64 {
	profiles := [4]PathProfile{
		// 1. High-BDP Datacenter (1 Gbps, 800us RTT, mid-flow drop to 400 Mbps)
		{base_bw_bps = 125_000_000, base_rtt_us = 800, shift_step = 300, shifted_bw = 50_000_000, loss_mod = 97, ecn_mod = 13, total_events = 650},
		// 2. Transcontinental WAN (80 Mbps, 42ms RTT, 1.2% random loss)
		{base_bw_bps = 10_000_000, base_rtt_us = 42_000, shift_step = 400, shifted_bw = 18_000_000, loss_mod = 41, ecn_mod = 29, total_events = 650},
		// 3. Variable LTE/5G Edge (25 Mbps -> 6 Mbps -> 40 Mbps step, high ECN)
		{base_bw_bps = 3_125_000, base_rtt_us = 28_000, shift_step = 240, shifted_bw = 900_000, loss_mod = 67, ecn_mod = 7, total_events = 650},
		// 4. Low-latency Metro Fiber (250 Mbps, 4ms RTT, bursty competing traffic)
		{base_bw_bps = 31_250_000, base_rtt_us = 4_000, shift_step = 350, shifted_bw = 16_000_000, loss_mod = 127, ecn_mod = 19, total_events = 650},
	}

	total_hash: u64 = 14695981039346656037
	for i: u64 = 0; i < 4; i += 1 {
		h, max_bw := simulate_path(profiles[i], 0x517cc1b727220a95 ~ (i * 0x9e3779b97f4a7c15))
		total_hash = fnv1a64_u64(total_hash, h)
		total_hash = fnv1a64_u64(total_hash, max_bw)
	}
	return total_hash
}
