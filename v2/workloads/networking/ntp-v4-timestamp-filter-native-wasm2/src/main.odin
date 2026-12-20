package main

g_peers: [MAX_PEERS]PeerFilter

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

hash_sec_q32 :: proc "contextless" (h: u64, x: f64) -> u64 {
	q := i64(x * 1000000.0 + (x >= 0.0 ? 0.5 : -0.5)) // microsecond quantized deterministic hash
	return fnv1a64_u64(h, u64(q))
}

xorshift64 :: proc "contextless" (state: ^u64) -> u64 {
	x := state^
	x ~= x << 13
	x ~= x >> 7
	x ~= x << 17
	state^ = x
	return x
}

verify_ntp_kat :: proc "contextless" () -> u64 {
	// 1. Packet encode/decode round-trip test
	raw: [NTP_PACKET_SIZE]u8
	tx := NtpPacket{
		li         = 0,
		vn         = 4,
		mode       = 4, // server
		stratum    = 1,
		poll       = 6,
		precision  = -20,
		root_delay = 0x00000280, // ~9.76 ms
		root_disp  = 0x00000100, // ~3.90 ms
		ref_id     = 0x47505300, // "GPS\0"
		ref_time   = sec_to_q32_32(3943400000.0),
		orig_time  = sec_to_q32_32(3943400010.100),
		recv_time  = sec_to_q32_32(3943400010.125), // +15ms offset, 10ms forward
		xmit_time  = sec_to_q32_32(3943400010.127), // 2ms server proc
	}
	if !encode_ntp_packet(&tx, raw[:]) do return 0xDEAD0001
	rx: NtpPacket
	if !parse_ntp_packet(raw[:], &rx) do return 0xDEAD0002
	if rx.stratum != 1 || rx.orig_time != tx.orig_time || rx.xmit_time != tx.xmit_time do return 0xDEAD0003

	// t4 = 3943400010.122 -> RTT = (122-100) - (127-125) = 20ms, offset = ((25) + (5))/2 = +15ms
	t4 := sec_to_q32_32(3943400010.122)
	s := compute_ntp_sample(&rx, t4, -20)
	if !s.valid do return 0xDEAD0004
	if m_abs(s.delay - 0.020) > 0.0001 do return 0xDEAD0005
	if m_abs(s.offset - 0.015) > 0.0001 do return 0xDEAD0006

	// 2. Marzullo truechimer vs falseticker KAT (3 truechimers around +12ms, 2 falsetickers at +90ms & -75ms)
	kat_peers: [5]PeerFilter
	kat_offsets := [5]f64{0.011, 0.012, 0.013, 0.090, -0.075}
	kat_dists := [5]f64{0.005, 0.004, 0.005, 0.003, 0.004}
	for i := 0; i < 5; i += 1 {
		kat_peers[i].valid = true
		kat_peers[i].offset = kat_offsets[i]
		kat_peers[i].root_dist = kat_dists[i]
	}
	mr := marzullo_select(kat_peers[:], 5)
	if !mr.valid || mr.truechimer_cnt != 3 || mr.falseticker_cnt != 2 do return 0xDEAD0007
	if mr.truechimer_mask != 0x07 do return 0xDEAD0008
	if m_abs(mr.combined_offset - 0.012) > 0.0005 do return 0xDEAD0009

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if err := verify_ntp_kat(); err != 0 {
		return err
	}

	h: u64 = 14695981039346656037
	rng: u64 = 0x9E3779B97F4A7C15

	num_peers :: 6
	for p := 0; p < num_peers; p += 1 {
		peer_filter_init(&g_peers[p])
	}

	raw: [NTP_PACKET_SIZE]u8
	pkt_tx: NtpPacket
	pkt_rx: NtpPacket

	base_epoch := 3943400000.0
	true_offset := 0.0145 // +14.5ms true local clock offset

	// Simulate 48 poll rounds across 6 stratum-1/2 peers (peer 4 has periodic falseticker drift)
	for round := 0; round < 48; round += 1 {
		base_epoch += 16.0
		for p := 0; p < num_peers; p += 1 {
			r := xorshift64(&rng)
			rtt_fwd := 0.004 + f64(r&0xFF)*0.00003
			rtt_rev := 0.004 + f64((r>>8)&0xFF)*0.00003
			proc_t := 0.00025

			peer_bias := 0.0
			if p == 4 && round >= 12 && round <= 28 {
				peer_bias = 0.085 // +85ms falseticker anomaly
			} else if p == 5 && round >= 32 {
				peer_bias = -0.065 // -65ms falseticker anomaly
			}

			t1_sec := base_epoch + f64(p)*0.1
			t2_sec := t1_sec + rtt_fwd + true_offset + peer_bias
			t3_sec := t2_sec + proc_t
			t4_sec := t1_sec + rtt_fwd + proc_t + rtt_rev

			pkt_tx = NtpPacket{
				li         = 0,
				vn         = 4,
				mode       = 4,
				stratum    = u8(1 + (p % 2)),
				poll       = 4,
				precision  = -20,
				root_delay = u32((0.002 + f64(p)*0.001) * 65536.0),
				root_disp  = u32((0.001 + f64(p)*0.0004) * 65536.0),
				ref_id     = 0x4E545030 + u32(p),
				ref_time   = sec_to_q32_32(t1_sec - 2.0),
				orig_time  = sec_to_q32_32(t1_sec),
				recv_time  = sec_to_q32_32(t2_sec),
				xmit_time  = sec_to_q32_32(t3_sec),
			}
			encode_ntp_packet(&pkt_tx, raw[:])
			if !parse_ntp_packet(raw[:], &pkt_rx) {
				return 0xDEAD0010
			}
			samp := compute_ntp_sample(&pkt_rx, sec_to_q32_32(t4_sec), -20)
			peer_filter_push(&g_peers[p], samp, &pkt_rx)

			h = hash_sec_q32(h, g_peers[p].offset)
			h = hash_sec_q32(h, g_peers[p].delay)
			h = hash_sec_q32(h, g_peers[p].root_dist)
		}

		mr := marzullo_select(g_peers[:], num_peers)
		h = fnv1a64_u64(h, u64(mr.truechimer_mask))
		h = fnv1a64_u64(h, u64(mr.truechimer_cnt))
		h = fnv1a64_u64(h, u64(mr.falseticker_cnt))
		if mr.valid {
			h = hash_sec_q32(h, mr.low)
			h = hash_sec_q32(h, mr.high)
			h = hash_sec_q32(h, mr.combined_offset)
		}
	}

	return h
}
