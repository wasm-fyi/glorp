package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for _ in 0 ..< 8 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

build_ipv4_udp_segment :: proc "contextless" (
	dst_buf: []u8,
	dst_mac: [6]u8,
	src_mac: [6]u8,
	udp_payload_len: int,
	seed: u32,
) -> (seg0_len: int, seg1_len: int) {
	// Segment 0: Ethernet header (14B) + IPv4 header (20B) + UDP header (8B) = 42B
	for i in 0 ..< 6 {
		dst_buf[i] = dst_mac[i]
		dst_buf[6 + i] = src_mac[i]
	}
	dst_buf[12] = 0x08
	dst_buf[13] = 0x00 // IPv4

	ip_tot := 20 + 8 + udp_payload_len
	dst_buf[14] = 0x45 // IPv4, IHL=5
	dst_buf[15] = 0x00
	dst_buf[16] = u8(ip_tot >> 8)
	dst_buf[17] = u8(ip_tot & 0xFF)
	dst_buf[18] = u8(seed >> 8)
	dst_buf[19] = u8(seed & 0xFF)
	dst_buf[20] = 0x40
	dst_buf[21] = 0x00
	dst_buf[22] = 64   // TTL
	dst_buf[23] = 17   // UDP
	dst_buf[24] = 0
	dst_buf[25] = 0
	// Src IP 10.0.1.2, Dst IP 10.0.1.99
	dst_buf[26] = 10; dst_buf[27] = 0; dst_buf[28] = 1; dst_buf[29] = 2
	dst_buf[30] = 10; dst_buf[31] = 0; dst_buf[32] = 1; dst_buf[33] = 99

	udp_tot := 8 + udp_payload_len
	dst_buf[34] = 0x13; dst_buf[35] = 0x88 // sport 5000
	dst_buf[36] = 0x1F; dst_buf[37] = 0x90 // dport 8080
	dst_buf[38] = u8(udp_tot >> 8)
	dst_buf[39] = u8(udp_tot & 0xFF)
	dst_buf[40] = 0
	dst_buf[41] = 0

	seg0_len = 42
	seg1_len = udp_payload_len
	s := seed * 1664525 + 1013904223
	for i in 0 ..< udp_payload_len {
		s = s * 1664525 + 1013904223
		dst_buf[64 + i] = u8((s >> 16) & 0xFF)
	}
	return
}

@(export)
benchmark :: proc "c" () -> u64 {
	m := &g_mac
	mac_reset(m)

	local_mac := [6]u8{0x02, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E}
	peer_mac := [6]u8{0x02, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE}
	mcast_mac := [6]u8{0x01, 0x00, 0x5E, 0x10, 0x20, 0x30}
	unmatched_mac := [6]u8{0x02, 0x99, 0x88, 0x77, 0x66, 0x55}
	pause_mac := [6]u8{0x01, 0x80, 0xC2, 0x00, 0x00, 0x01}

	mac_set_cam(m, 0, local_mac)
	// Enable multicast hash bit for mcast_mac
	mcast_crc := fcs32_compute(mcast_mac[:])
	m.mcast_hash = u64(1) << ((mcast_crc >> 26) & 63)

	// Arm all 64 RX descriptors (each 256B slot in rx_sram)
	for i in 0 ..< RING_SIZE {
		m.rx_ring[i] = DmaDesc{
			buf_addr = u32(i * 512),
			buf_len  = 512,
			ctrl     = DESC_OWN,
			vlan_tag = 0,
		}
	}

	h := u64(14695981039346656037)

	// Run 96 frames in batches of 16
	for batch in 0 ..< 6 {
		for k in 0 ..< 16 {
			fnum := batch * 16 + k
			dst := local_mac
			if k == 4 {
				dst = mcast_mac
			} else if k == 9 {
				dst = unmatched_mac // Should be dropped by MAC RX filter
			}

			sram_base := ((fnum & 31) * 1024)
			udp_len := 64 + (fnum % 7) * 32
			s0_len, s1_len := build_ipv4_udp_segment(
				m.tx_sram[sram_base : sram_base + 512],
				dst,
				peer_mac,
				udp_len,
				u32(fnum * 131 + 17),
			)

			// Enqueue 2 scatter-gather TX descriptors
			t0 := m.tx_tail & (RING_SIZE - 1)
			t1 := (m.tx_tail + 1) & (RING_SIZE - 1)
			m.tx_tail = (m.tx_tail + 2) & (RING_SIZE - 1)

			ctrl0 := DESC_OWN | DESC_FS | DESC_CSUM_OFF
			if (fnum & 1) == 0 {
				ctrl0 |= DESC_VLAN_INS
			}
			if fnum == 23 || fnum == 71 {
				ctrl0 |= DESC_CORRUPT_FCS
			}

			m.tx_ring[t0] = DmaDesc{
				buf_addr = u32(sram_base),
				buf_len  = u32(s0_len),
				ctrl     = ctrl0,
				vlan_tag = u32(0x0064 + (fnum & 0x0F)),
			}
			m.tx_ring[t1] = DmaDesc{
				buf_addr = u32(sram_base + 64),
				buf_len  = u32(s1_len),
				ctrl     = DESC_OWN | DESC_LS | DESC_IC,
				vlan_tag = 0,
			}

			if mac_step_tx_dma(m) {
				mac_process_rx_wire(m)
			}

			// Inject an 802.3x PAUSE frame on batch 2, k == 5 (quanta = 4 ticks)
			if batch == 2 && k == 5 {
				for i in 0 ..< 60 {
					m.wire_buf[i] = 0
				}
				for i in 0 ..< 6 {
					m.wire_buf[i] = pause_mac[i]
					m.wire_buf[6 + i] = peer_mac[i]
				}
				m.wire_buf[12] = 0x88; m.wire_buf[13] = 0x08
				m.wire_buf[14] = 0x00; m.wire_buf[15] = 0x01
				m.wire_buf[16] = 0x00; m.wire_buf[17] = 0x04 // quanta = 4
				pfcs := fcs32_compute(m.wire_buf[:60])
				m.wire_buf[60] = u8(pfcs & 0xFF)
				m.wire_buf[61] = u8((pfcs >> 8) & 0xFF)
				m.wire_buf[62] = u8((pfcs >> 16) & 0xFF)
				m.wire_buf[63] = u8((pfcs >> 24) & 0xFF)
				m.wire_len = 64
				mac_process_rx_wire(m)

				// Tick TX DMA while paused (first 4 attempts stall, 5th resumes)
				for _ in 0 ..< 5 {
					if mac_step_tx_dma(m) {
						mac_process_rx_wire(m)
					}
				}
			}
		}

		// Drain any queued TX frames (including frames held back during PAUSE)
		for _ in 0 ..< 16 {
			if !mac_step_tx_dma(m) {
				if m.pause_quanta == 0 do break
			} else {
				mac_process_rx_wire(m)
			}
		}

		// Consume completed RX descriptors, hash contents, and re-arm OWN bit
		for {
			rt := m.rx_tail & (RING_SIZE - 1)
			d := &m.rx_ring[rt]
			if (d.ctrl & DESC_OWN) != 0 || (d.ctrl & (DESC_FS | DESC_LS)) == 0 do break
			rlen := int(d.buf_len)
			raddr := int(d.buf_addr) & (SRAM_SIZE - 1)
			h = fnv1a64_u64(h, u64(d.ctrl))
			h = fnv1a64_u64(h, u64(d.vlan_tag))
			h = fnv1a64_u64(h, u64(fcs32_compute(m.rx_sram[raddr : raddr + rlen])))
			d.buf_len = 512
			d.ctrl = DESC_OWN
			d.vlan_tag = 0
			m.rx_tail = (m.rx_tail + 1) & (RING_SIZE - 1)
		}
	}

	h = fnv1a64_u64(h, m.stats.tx_frames)
	h = fnv1a64_u64(h, m.stats.tx_bytes)
	h = fnv1a64_u64(h, m.stats.rx_frames)
	h = fnv1a64_u64(h, m.stats.rx_bytes)
	h = fnv1a64_u64(h, m.stats.sg_segments)
	h = fnv1a64_u64(h, m.stats.fcs_errors)
	h = fnv1a64_u64(h, m.stats.csum_offloads)
	h = fnv1a64_u64(h, m.stats.csum_errors)
	h = fnv1a64_u64(h, m.stats.vlan_inserted)
	h = fnv1a64_u64(h, m.stats.vlan_stripped)
	h = fnv1a64_u64(h, m.stats.pause_frames_rx)
	h = fnv1a64_u64(h, m.stats.pause_stall_ticks)
	h = fnv1a64_u64(h, m.stats.rx_dropped_filter)
	return h
}
