package main

fnv1a64_mix :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h ~ v
	return acc * 0x100000001b3
}

test_adversarial_packets :: proc "contextless" (pkt_out: ^Dns_Packet, bm: ^Visited_Bitmap) -> u64 {
	h: u64 = 0xcbf29ce484222325

	// 1. Self-loop compression pointer at offset 12 pointing back to 12 (0xc00c)
	self_loop := [18]u8{
		0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0xc0, 0x0c, 0x00, 0x01, 0x00, 0x01,
	}
	e1 := decode_packet(self_loop[:], pkt_out, bm)
	if e1 != .Pointer_Loop do return 0
	h = fnv1a64_u64(h, u64(e1))

	// 2. Mutual 2-node pointer cycle: offset 12 -> label "a" then ptr 16; offset 16 -> label "b" then ptr 12
	two_cycle := [24]u8{
		0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x01, 'a', 0xc0, 0x10,
		0x01, 'b', 0xc0, 0x0c,
		0x00, 0x01, 0x00, 0x01,
	}
	e2 := decode_packet(two_cycle[:], pkt_out, bm)
	if e2 != .Pointer_Loop do return 0
	h = fnv1a64_u64(h, u64(e2))

	// 3. Out-of-bounds compression pointer (0xc0ff)
	oob_ptr := [18]u8{
		0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0xc0, 0xff, 0x00, 0x01, 0x00, 0x01,
	}
	e3 := decode_packet(oob_ptr[:], pkt_out, bm)
	if e3 != .Pointer_Out_Of_Bounds do return 0
	h = fnv1a64_u64(h, u64(e3))

	// 4. Invalid label type 0b01xxxxxx (RFC 6891 / 2671 reserved extended label)
	bad_label := [18]u8{
		0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x41, 'x', 0x00, 0x01, 0x00, 0x01,
	}
	e4 := decode_packet(bad_label[:], pkt_out, bm)
	if e4 != .Bad_Label_Type do return 0
	h = fnv1a64_u64(h, u64(e4))

	// 5. Truncated header
	trunc_hdr := [8]u8{0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00}
	e5 := decode_packet(trunc_hdr[:], pkt_out, bm)
	if e5 != .Truncated_Header do return 0
	h = fnv1a64_u64(h, u64(e5))

	// 6. Long >255 wire-length name via pointer amplification (4 labels of 63 bytes + 1 label of 10 bytes = 267 > 255)
	amp: [160]u8
	amp[0] = 0x12; amp[1] = 0x34
	amp[5] = 1 // qdcount = 1
	// Offset 12: 63-byte label + 63-byte label + root = 128 bytes (ends at 141)
	amp[12] = 63
	for i in 0..<63 do amp[13 + i] = 'x'
	amp[76] = 63
	for i in 0..<63 do amp[77 + i] = 'y'
	amp[140] = 0
	// Question starts at 141? No, question starts at 141 and points back to 12? Wait:
	// Question starts at 12: wait if qdcount=1 starts at 12, then 12..140 IS the question name!
	// Instead place a 2-label name at 142 (128 bytes) and have question at 12 be 63+63+ptr(142)?
	// Wait: let's put 63+63+ptr(12) -> that's loop; put 63+63+0 at offset 80, and question at 12 = 63 + ptr(80)? 64+128 = 192 <= 255.
	// With 200-byte buf: put 63+63+0 at 80..208, wait 64+64+128 = 256 > 255! Let's test 256!
	amp2: [240]u8
	amp2[0] = 0xab; amp2[1] = 0xcd; amp2[5] = 1
	// Question at 12: 63-byte label (64) + 63-byte label (64) + ptr(144)
	amp2[12] = 63
	for i in 0..<63 do amp2[13 + i] = 'a'
	amp2[76] = 63
	for i in 0..<63 do amp2[77 + i] = 'b'
	amp2[140] = 0xc0; amp2[141] = 148 // ptr to offset 148
	// qtype + qclass at 142..146
	amp2[143] = 1; amp2[145] = 1
	// At 148: 63-byte label (64) + 63-byte label (64) + 0 (1) -> 64+64+64+64+1 = 257 > 255!
	// Wait 148 + 129 = 277, so use 300-byte buffer:
	amp3: [300]u8
	for i in 0..<148 do amp3[i] = amp2[i]
	amp3[148] = 63
	for i in 0..<63 do amp3[149 + i] = 'c'
	amp3[212] = 63
	for i in 0..<63 do amp3[213 + i] = 'd'
	amp3[276] = 0
	e6 := decode_packet(amp3[:], pkt_out, bm)
	if e6 != .Name_Too_Long do return 0
	h = fnv1a64_u64(h, u64(e6))

	return h
}

// Static scratch state (reset per benchmark call -> 100% idempotent, zero stack blowup)
g_enc: Dns_Encoder
g_pkt: Dns_Packet
g_bm:  Visited_Bitmap

@(export)
benchmark :: proc "c" () -> u64 {
	checksum := test_adversarial_packets(&g_pkt, &g_bm)
	if checksum == 0 do return 0

	for round in 0..<160 {
		kind := round & 3
		if !build_corpus_packet(&g_enc, kind, round) do return 0
		wire := g_enc.buf[:g_enc.pos]
		checksum = fnv1a64_mix(checksum, wire)

		err := decode_packet(wire, &g_pkt, &g_bm)
		if err != .Ok do return 0

		checksum = fnv1a64_u64(checksum, u64(g_pkt.header.id))
		checksum = fnv1a64_u64(checksum, u64(g_pkt.q_count))
		checksum = fnv1a64_u64(checksum, u64(g_pkt.rr_count))
		checksum = fnv1a64_u64(checksum, u64(g_pkt.max_jumps))

		for q_i in 0..<int(g_pkt.q_count) {
			q := &g_pkt.questions[q_i]
			checksum = fnv1a64_mix(checksum, q.name[:q.name_len])
			checksum = fnv1a64_u64(checksum, u64(q.qtype))
		}

		for r_i in 0..<int(g_pkt.rr_count) {
			rr := &g_pkt.rrs[r_i]
			checksum = fnv1a64_u64(checksum, u64(rr.section))
			checksum = fnv1a64_mix(checksum, rr.name[:rr.name_len])
			checksum = fnv1a64_u64(checksum, u64(rr.rtype))
			checksum = fnv1a64_u64(checksum, u64(rr.ttl))
			checksum = fnv1a64_u64(checksum, rr.raw_hash)

			switch RR_Type(rr.rtype) {
			case .A:
				checksum = fnv1a64_mix(checksum, rr.ipv4[:])
			case .AAAA:
				checksum = fnv1a64_mix(checksum, rr.ipv6[:])
			case .NS, .CNAME, .PTR, .MX:
				checksum = fnv1a64_mix(checksum, rr.target[:rr.target_len])
				checksum = fnv1a64_u64(checksum, u64(rr.preference))
			case .SOA:
				checksum = fnv1a64_mix(checksum, rr.soa.mname[:rr.soa.mname_len])
				checksum = fnv1a64_mix(checksum, rr.soa.rname[:rr.soa.rname_len])
				checksum = fnv1a64_u64(checksum, u64(rr.soa.serial))
			case .TXT:
				checksum = fnv1a64_mix(checksum, rr.txt_data[:rr.txt_len])
				checksum = fnv1a64_u64(checksum, u64(rr.txt_count))
			case .SRV:
				checksum = fnv1a64_u64(checksum, u64(rr.srv.port))
				checksum = fnv1a64_mix(checksum, rr.srv.target[:rr.srv.target_len])
			case .OPT:
				checksum = fnv1a64_u64(checksum, u64(rr.opt.udp_payload))
				checksum = fnv1a64_u64(checksum, rr.opt.option_hash)
			}
		}
	}

	return checksum
}
