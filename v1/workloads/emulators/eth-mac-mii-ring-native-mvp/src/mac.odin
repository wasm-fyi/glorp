package main

RING_SIZE :: 64
SRAM_SIZE :: 65536
MAX_FRAME_LEN :: 1536
CAM_ENTRIES :: 8

// Descriptor flags
DESC_OWN :: u32(1 << 31)
DESC_FS :: u32(1 << 30)          // First Segment
DESC_LS :: u32(1 << 29)          // Last Segment
DESC_IC :: u32(1 << 28)          // Interrupt on Completion
DESC_VLAN_INS :: u32(1 << 27)    // TX: Insert 802.1Q VLAN tag
DESC_CSUM_OFF :: u32(1 << 26)    // TX/RX: IPv4/UDP checksum offload
DESC_CORRUPT_FCS :: u32(1 << 25) // Test hook: corrupt FCS on wire

// RX status bits
RX_ERR_FCS :: u32(1 << 20)
RX_ERR_RUNT :: u32(1 << 19)
RX_ERR_CSUM :: u32(1 << 18)
RX_VLAN_STRIPPED :: u32(1 << 17)
RX_PAUSE_FRAME :: u32(1 << 16)

DmaDesc :: struct {
	buf_addr: u32,
	buf_len:  u32,
	ctrl:     u32,
	vlan_tag: u32,
}

MibStats :: struct {
	tx_frames:            u64,
	tx_bytes:             u64,
	rx_frames:            u64,
	rx_bytes:             u64,
	sg_segments:          u64,
	fcs_errors:           u64,
	csum_offloads:        u64,
	csum_errors:          u64,
	vlan_inserted:        u64,
	vlan_stripped:        u64,
	pause_frames_rx:      u64,
	pause_stall_ticks:    u64,
	rx_dropped_filter:    u64,
	rx_dropped_ring_full: u64,
}

EthMac :: struct {
	tx_ring:       [RING_SIZE]DmaDesc,
	rx_ring:       [RING_SIZE]DmaDesc,
	tx_head:       u32, // DMA consumer index
	tx_tail:       u32, // SW producer index
	rx_head:       u32, // DMA consumer index
	rx_tail:       u32, // SW consumer index

	tx_sram:       [SRAM_SIZE]u8,
	rx_sram:       [SRAM_SIZE]u8,
	wire_buf:      [MAX_FRAME_LEN]u8,
	wire_len:      int,

	cam_macs:      [CAM_ENTRIES][6]u8,
	cam_valid:     [CAM_ENTRIES]bool,
	mcast_hash:    u64,
	promiscuous:   bool,
	strip_vlan_rx: bool,

	pause_quanta:  u32,
	stats:         MibStats,
}

g_mac: EthMac

mac_reset :: proc "contextless" (m: ^EthMac) {
	init_crc32_tables()
	m.tx_head = 0
	m.tx_tail = 0
	m.rx_head = 0
	m.rx_tail = 0
	m.wire_len = 0
	m.mcast_hash = 0
	m.promiscuous = false
	m.strip_vlan_rx = true
	m.pause_quanta = 0
	m.stats = {}
	for i in 0 ..< RING_SIZE {
		m.tx_ring[i] = {}
		m.rx_ring[i] = {}
	}
	for i in 0 ..< CAM_ENTRIES {
		m.cam_valid[i] = false
	}
}

mac_set_cam :: proc "contextless" (m: ^EthMac, slot: int, addr: [6]u8) {
	if slot < 0 || slot >= CAM_ENTRIES do return
	m.cam_macs[slot] = addr
	m.cam_valid[slot] = true
}

mac_eq :: proc "contextless" (a: []u8, b: [6]u8) -> bool {
	return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] &&
	       a[3] == b[3] && a[4] == b[4] && a[5] == b[5]
}

mac_filter_accepts :: proc "contextless" (m: ^EthMac, dst: []u8) -> bool {
	if m.promiscuous do return true
	// Broadcast FF:FF:FF:FF:FF:FF
	if dst[0] == 0xFF && dst[1] == 0xFF && dst[2] == 0xFF &&
	   dst[3] == 0xFF && dst[4] == 0xFF && dst[5] == 0xFF {
		return true
	}
	// Exact CAM match
	for i in 0 ..< CAM_ENTRIES {
		if m.cam_valid[i] && mac_eq(dst, m.cam_macs[i]) {
			return true
		}
	}
	// Multicast 64-bit hash table (bit 0 of dst[0] == 1)
	if (dst[0] & 1) != 0 {
		crc := fcs32_compute(dst[:6])
		bit := (crc >> 26) & 63
		if ((m.mcast_hash >> bit) & 1) != 0 {
			return true
		}
	}
	return false
}

// Compute IPv4 header + UDP checksum offload directly inside assembled L2 frame
apply_tx_csum_offload :: proc "contextless" (frame: []u8, frame_len: int) -> bool {
	if frame_len < 14 + 20 do return false
	eth_off := 14
	ethertype := (u16(frame[12]) << 8) | u16(frame[13])
	if ethertype == 0x8100 {
		if frame_len < 18 + 20 do return false
		eth_off = 18
		ethertype = (u16(frame[16]) << 8) | u16(frame[17])
	}
	if ethertype != 0x0800 do return false

	ip := frame[eth_off:]
	ihl := int(ip[0] & 0x0F) * 4
	if ihl < 20 || eth_off + ihl > frame_len do return false

	// Zero IPv4 checksum field [10..11], compute RFC 1071 checksum
	ip[10] = 0
	ip[11] = 0
	ip_csum := inet_checksum_simd(ip[:ihl])
	ip[10] = u8(ip_csum >> 8)
	ip[11] = u8(ip_csum & 0xFF)

	proto := ip[9]
	ip_tot_len := int((u16(ip[2]) << 8) | u16(ip[3]))
	if proto == 17 && ihl + 8 <= ip_tot_len && eth_off + ip_tot_len <= frame_len {
		// UDP pseudo-header + payload checksum
		udp_len := ip_tot_len - ihl
		udp := ip[ihl : ip_tot_len]
		udp[6] = 0
		udp[7] = 0
		pseudo := u32(0)
		pseudo += (u32(ip[12]) << 8) | u32(ip[13])
		pseudo += (u32(ip[14]) << 8) | u32(ip[15])
		pseudo += (u32(ip[16]) << 8) | u32(ip[17])
		pseudo += (u32(ip[18]) << 8) | u32(ip[19])
		pseudo += u32(proto) + u32(udp_len)
		ucsum := inet_checksum_simd(udp, pseudo)
		if ucsum == 0 do ucsum = 0xFFFF
		udp[6] = u8(ucsum >> 8)
		udp[7] = u8(ucsum & 0xFF)
	}
	return true
}

verify_rx_csum_offload :: proc "contextless" (frame: []u8, l2_payload_len: int) -> bool {
	if l2_payload_len < 14 + 20 do return true
	eth_off := 14
	ethertype := (u16(frame[12]) << 8) | u16(frame[13])
	if ethertype == 0x8100 {
		if l2_payload_len < 18 + 20 do return true
		eth_off = 18
		ethertype = (u16(frame[16]) << 8) | u16(frame[17])
	}
	if ethertype != 0x0800 do return true

	ip := frame[eth_off:]
	ihl := int(ip[0] & 0x0F) * 4
	if ihl < 20 || eth_off + ihl > l2_payload_len do return false
	if inet_checksum_simd(ip[:ihl]) != 0 do return false

	proto := ip[9]
	ip_tot_len := int((u16(ip[2]) << 8) | u16(ip[3]))
	if proto == 17 && ihl + 8 <= ip_tot_len && eth_off + ip_tot_len <= l2_payload_len {
		udp_len := ip_tot_len - ihl
		udp := ip[ihl : ip_tot_len]
		pseudo := u32(0)
		pseudo += (u32(ip[12]) << 8) | u32(ip[13])
		pseudo += (u32(ip[14]) << 8) | u32(ip[15])
		pseudo += (u32(ip[16]) << 8) | u32(ip[17])
		pseudo += (u32(ip[18]) << 8) | u32(ip[19])
		pseudo += u32(proto) + u32(udp_len)
		if inet_checksum_simd(udp, pseudo) != 0 do return false
	}
	return true
}

// Step TX DMA by up to 1 complete scatter-gather Ethernet frame onto wire_buf
mac_step_tx_dma :: proc "contextless" (m: ^EthMac) -> bool {
	if m.pause_quanta > 0 {
		m.pause_quanta -= 1
		m.stats.pause_stall_ticks += 1
		return false
	}
	head := m.tx_head & (RING_SIZE - 1)
	if (m.tx_ring[head].ctrl & DESC_OWN) == 0 {
		return false
	}

	// Gather segments from FS..LS
	pos := 0
	first_ctrl := m.tx_ring[head].ctrl
	first_vlan := m.tx_ring[head].vlan_tag
	idx := head
	found_ls := false

	for segs := 0; segs < RING_SIZE; segs += 1 {
		d := &m.tx_ring[idx]
		if (d.ctrl & DESC_OWN) == 0 do break
		slen := int(d.buf_len)
		saddr := int(d.buf_addr) & (SRAM_SIZE - 1)
		if pos + slen + 8 <= MAX_FRAME_LEN && saddr + slen <= SRAM_SIZE {
			// Insert 802.1Q VLAN header right after src MAC (offset 12) if requested on FS
			if segs == 0 && (first_ctrl & DESC_VLAN_INS) != 0 && slen >= 14 {
				simd_memcpy(m.wire_buf[0:12], m.tx_sram[saddr : saddr + 12], 12)
				m.wire_buf[12] = 0x81
				m.wire_buf[13] = 0x00
				m.wire_buf[14] = u8((first_vlan >> 8) & 0xFF)
				m.wire_buf[15] = u8(first_vlan & 0xFF)
				simd_memcpy(m.wire_buf[16:], m.tx_sram[saddr + 12 : saddr + slen], slen - 12)
				pos = slen + 4
				m.stats.vlan_inserted += 1
			} else {
				simd_memcpy(m.wire_buf[pos:], m.tx_sram[saddr : saddr + slen], slen)
				pos += slen
			}
		}
		m.stats.sg_segments += 1
		is_last := (d.ctrl & DESC_LS) != 0
		d.ctrl &= ~DESC_OWN
		idx = (idx + 1) & (RING_SIZE - 1)
		if is_last {
			found_ls = true
			break
		}
	}
	m.tx_head = idx
	if !found_ls || pos < 14 do return false

	// Pad runt frames to 60 bytes (before 4B FCS = 64B Ethernet minimum)
	for pos < 60 {
		m.wire_buf[pos] = 0
		pos += 1
	}

	if (first_ctrl & DESC_CSUM_OFF) != 0 {
		if apply_tx_csum_offload(m.wire_buf[:pos], pos) {
			m.stats.csum_offloads += 1
		}
	}

	fcs := fcs32_compute(m.wire_buf[:pos])
	if (first_ctrl & DESC_CORRUPT_FCS) != 0 {
		fcs ~= 0x00010001
	}
	m.wire_buf[pos + 0] = u8(fcs & 0xFF)
	m.wire_buf[pos + 1] = u8((fcs >> 8) & 0xFF)
	m.wire_buf[pos + 2] = u8((fcs >> 16) & 0xFF)
	m.wire_buf[pos + 3] = u8((fcs >> 24) & 0xFF)
	m.wire_len = pos + 4

	m.stats.tx_frames += 1
	m.stats.tx_bytes += u64(m.wire_len)
	return true
}

// Receive frame from wire_buf through FCS-32, PAUSE detection, MAC filter, VLAN strip, and RX DMA
mac_process_rx_wire :: proc "contextless" (m: ^EthMac) {
	if m.wire_len == 0 do return
	wlen := m.wire_len
	m.wire_len = 0

	if wlen < 64 {
		m.stats.fcs_errors += 1
		return
	}

	payload_len := wlen - 4
	calc_fcs := fcs32_compute(m.wire_buf[:payload_len])
	wire_fcs := u32(m.wire_buf[payload_len + 0]) |
	            (u32(m.wire_buf[payload_len + 1]) << 8) |
	            (u32(m.wire_buf[payload_len + 2]) << 16) |
	            (u32(m.wire_buf[payload_len + 3]) << 24)
	if calc_fcs != wire_fcs {
		m.stats.fcs_errors += 1
		return
	}

	// Check IEEE 802.3x PAUSE frame: dst = 01:80:C2:00:00:01, ethertype = 0x8808, opcode = 0x0001
	if m.wire_buf[0] == 0x01 && m.wire_buf[1] == 0x80 && m.wire_buf[2] == 0xC2 &&
	   m.wire_buf[3] == 0x00 && m.wire_buf[4] == 0x00 && m.wire_buf[5] == 0x01 &&
	   m.wire_buf[12] == 0x88 && m.wire_buf[13] == 0x08 &&
	   m.wire_buf[14] == 0x00 && m.wire_buf[15] == 0x01 {
		quanta := (u32(m.wire_buf[16]) << 8) | u32(m.wire_buf[17])
		m.pause_quanta = quanta
		m.stats.pause_frames_rx += 1
		return
	}

	if !mac_filter_accepts(m, m.wire_buf[:6]) {
		m.stats.rx_dropped_filter += 1
		return
	}

	csum_ok := verify_rx_csum_offload(m.wire_buf[:payload_len], payload_len)
	if !csum_ok {
		m.stats.csum_errors += 1
	}

	// Optional 802.1Q VLAN tag stripping
	rx_status := u32(0)
	rx_vlan := u32(0)
	deliver_len := payload_len
	if m.strip_vlan_rx && payload_len >= 18 && m.wire_buf[12] == 0x81 && m.wire_buf[13] == 0x00 {
		rx_vlan = (u32(m.wire_buf[14]) << 8) | u32(m.wire_buf[15])
		rx_status |= RX_VLAN_STRIPPED
		m.stats.vlan_stripped += 1
		// Compact frame in-place after dst/src MAC (bytes 12..)
		for i := 12; i < payload_len - 4; i += 1 {
			m.wire_buf[i] = m.wire_buf[i + 4]
		}
		deliver_len -= 4
	}
	if !csum_ok {
		rx_status |= RX_ERR_CSUM
	}

	// Scatter delivered frame into available RX descriptors
	rem := deliver_len
	src_off := 0
	idx := m.rx_head & (RING_SIZE - 1)
	first := true
	for segs := 0; segs < RING_SIZE && rem > 0; segs += 1 {
		d := &m.rx_ring[idx]
		if (d.ctrl & DESC_OWN) == 0 {
			m.stats.rx_dropped_ring_full += 1
			return
		}
		cap := int(d.buf_len)
		take := rem if rem < cap else cap
		daddr := int(d.buf_addr) & (SRAM_SIZE - 1)
		if daddr + take <= SRAM_SIZE {
			simd_memcpy(m.rx_sram[daddr : daddr + take], m.wire_buf[src_off : src_off + take], take)
		}
		src_off += take
		rem -= take

		flags := rx_status
		if first {
			flags |= DESC_FS
			first = false
		}
		if rem == 0 {
			flags |= DESC_LS
		}
		d.buf_len = u32(take)
		d.vlan_tag = rx_vlan
		d.ctrl = (d.ctrl & ~(DESC_OWN | DESC_FS | DESC_LS)) | flags
		idx = (idx + 1) & (RING_SIZE - 1)
	}
	m.rx_head = idx
	m.stats.rx_frames += 1
	m.stats.rx_bytes += u64(deliver_len)
}
