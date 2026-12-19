package main

NTP_PACKET_SIZE :: 48
NTP_PHI :: 15.0e-6 // 15 ppm clock frequency tolerance (RFC 5905)
NTP_MIN_DISP :: 0.0005 // 500 us minimum dispersion
NTP_MAX_DISP :: 16.0

NtpPacket :: struct {
	li:         u8,
	vn:         u8,
	mode:       u8,
	stratum:    u8,
	poll:       i8,
	precision:  i8,
	root_delay: u32,
	root_disp:  u32,
	ref_id:     u32,
	ref_time:   u64,
	orig_time:  u64,
	recv_time:  u64,
	xmit_time:  u64,
}

NtpSample :: struct {
	offset:     f64,
	delay:      f64,
	dispersion: f64,
	epoch:      f64,
	valid:      bool,
}

m_abs :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

m_sqrt :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x
	for i := 0; i < 16; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

m_pow2_i8 :: proc "contextless" (exp: i8) -> f64 {
	if exp >= 0 {
		v := 1.0
		for i: i8 = 0; i < exp; i += 1 {
			v *= 2.0
		}
		return v
	}
	v := 1.0
	for i: i8 = 0; i > exp; i -= 1 {
		v *= 0.5
	}
	return v
}

read_u32_be :: proc "contextless" (p: []u8, off: int) -> u32 {
	return (u32(p[off]) << 24) | (u32(p[off + 1]) << 16) | (u32(p[off + 2]) << 8) | u32(p[off + 3])
}

read_u64_be :: proc "contextless" (p: []u8, off: int) -> u64 {
	hi := u64(read_u32_be(p, off))
	lo := u64(read_u32_be(p, off + 4))
	return (hi << 32) | lo
}

write_u32_be :: proc "contextless" (p: []u8, off: int, v: u32) {
	p[off] = u8((v >> 24) & 0xFF)
	p[off + 1] = u8((v >> 16) & 0xFF)
	p[off + 2] = u8((v >> 8) & 0xFF)
	p[off + 3] = u8(v & 0xFF)
}

write_u64_be :: proc "contextless" (p: []u8, off: int, v: u64) {
	write_u32_be(p, off, u32(v >> 32))
	write_u32_be(p, off + 4, u32(v & 0xFFFFFFFF))
}

encode_ntp_packet :: proc "contextless" (pkt: ^NtpPacket, buf: []u8) -> bool {
	if len(buf) < NTP_PACKET_SIZE do return false
	buf[0] = ((pkt.li & 0x03) << 6) | ((pkt.vn & 0x07) << 3) | (pkt.mode & 0x07)
	buf[1] = pkt.stratum
	buf[2] = u8(pkt.poll)
	buf[3] = u8(pkt.precision)
	write_u32_be(buf, 4, pkt.root_delay)
	write_u32_be(buf, 8, pkt.root_disp)
	write_u32_be(buf, 12, pkt.ref_id)
	write_u64_be(buf, 16, pkt.ref_time)
	write_u64_be(buf, 24, pkt.orig_time)
	write_u64_be(buf, 32, pkt.recv_time)
	write_u64_be(buf, 40, pkt.xmit_time)
	return true
}

parse_ntp_packet :: proc "contextless" (buf: []u8, pkt: ^NtpPacket) -> bool {
	if len(buf) < NTP_PACKET_SIZE do return false
	b0 := buf[0]
	pkt.li = (b0 >> 6) & 0x03
	pkt.vn = (b0 >> 3) & 0x07
	pkt.mode = b0 & 0x07
	if pkt.vn != 4 do return false
	pkt.stratum = buf[1]
	pkt.poll = i8(buf[2])
	pkt.precision = i8(buf[3])
	pkt.root_delay = read_u32_be(buf, 4)
	pkt.root_disp = read_u32_be(buf, 8)
	pkt.ref_id = read_u32_be(buf, 12)
	pkt.ref_time = read_u64_be(buf, 16)
	pkt.orig_time = read_u64_be(buf, 24)
	pkt.recv_time = read_u64_be(buf, 32)
	pkt.xmit_time = read_u64_be(buf, 40)
	return true
}

// Signed Q32.32 difference converted to seconds (f64)
q32_32_diff_sec :: proc "contextless" (a: u64, b: u64) -> f64 {
	diff := i64(a - b)
	return f64(diff) / 4294967296.0
}

q16_16_to_sec :: proc "contextless" (v: u32) -> f64 {
	return f64(v) / 65536.0
}

sec_to_q32_32 :: proc "contextless" (sec: f64) -> u64 {
	s := sec >= 0.0 ? sec : 0.0
	whole := u64(s)
	frac := u64((s - f64(whole)) * 4294967296.0 + 0.5)
	return (whole << 32) | (frac & 0xFFFFFFFF)
}

compute_ntp_sample :: proc "contextless" (pkt: ^NtpPacket, t4: u64, local_prec: i8) -> NtpSample {
	t1 := pkt.orig_time
	t2 := pkt.recv_time
	t3 := pkt.xmit_time

	d_14 := q32_32_diff_sec(t4, t1)
	d_23 := q32_32_diff_sec(t3, t2)
	delay := d_14 - d_23
	if delay < 1.0e-6 {
		delay = 1.0e-6
	}

	off_a := q32_32_diff_sec(t2, t1)
	off_b := q32_32_diff_sec(t3, t4)
	offset := 0.5 * (off_a + off_b)

	// Measurement dispersion: precision + frequency drift over RTT
	prec_disp := m_pow2_i8(local_prec) + m_pow2_i8(pkt.precision)
	rtt_span := d_14 > 0.0 ? d_14 : 0.0
	disp := prec_disp + NTP_PHI * rtt_span
	if disp < NTP_MIN_DISP {
		disp = NTP_MIN_DISP
	}

	return NtpSample{
		offset     = offset,
		delay      = delay,
		dispersion = disp,
		epoch      = f64(t4 >> 32),
		valid      = pkt.li != 3 && pkt.stratum > 0 && pkt.stratum < 16,
	}
}
