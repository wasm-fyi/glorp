package main

read_u16_be :: proc "contextless" (buf: []u8, off: int) -> u16 {
	return (u16(buf[off]) << 8) | u16(buf[off + 1])
}

read_u32_be :: proc "contextless" (buf: []u8, off: int) -> u32 {
	return (u32(buf[off]) << 24) |
		(u32(buf[off + 1]) << 16) |
		(u32(buf[off + 2]) << 8) |
		u32(buf[off + 3])
}

write_u16_be :: proc "contextless" (enc: ^Dns_Encoder, v: u16) -> bool {
	if int(enc.pos) + 2 > MAX_PACKET_BYTES do return false
	enc.buf[enc.pos]     = u8(v >> 8)
	enc.buf[enc.pos + 1] = u8(v & 0xff)
	enc.pos += 2
	return true
}

write_u32_be :: proc "contextless" (enc: ^Dns_Encoder, v: u32) -> bool {
	if int(enc.pos) + 4 > MAX_PACKET_BYTES do return false
	enc.buf[enc.pos]     = u8((v >> 24) & 0xff)
	enc.buf[enc.pos + 1] = u8((v >> 16) & 0xff)
	enc.buf[enc.pos + 2] = u8((v >> 8) & 0xff)
	enc.buf[enc.pos + 3] = u8(v & 0xff)
	enc.pos += 4
	return true
}

write_bytes :: proc "contextless" (enc: ^Dns_Encoder, src: []u8) -> bool {
	if int(enc.pos) + len(src) > MAX_PACKET_BYTES do return false
	for i in 0..<len(src) {
		enc.buf[int(enc.pos) + i] = src[i]
	}
	enc.pos += u16(len(src))
	return true
}

ascii_lower :: proc "contextless" (c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' do return c + 32
	return c
}

bitmap_reset :: proc "contextless" (bm: ^Visited_Bitmap, limit_bytes: int) {
	n_words := (limit_bytes + 63) / 64
	if n_words > BITMAP_WORDS do n_words = BITMAP_WORDS
	for i in 0..<n_words {
		bm.words[i] = 0
	}
}

bitmap_test_and_set :: proc "contextless" (bm: ^Visited_Bitmap, off: int) -> bool {
	if off < 0 || off >= MAX_PACKET_BYTES do return false
	w := off >> 6
	bit := u64(1) << u32(off & 63)
	if (bm.words[w] & bit) != 0 {
		return false
	}
	bm.words[w] |= bit
	return true
}

// Cycle-safe RFC 1035 domain name decoder using a visited-offset bitmap.
// Returns (next_wire_offset, name_len, err).
decode_name :: proc "contextless" (
	pkt: []u8,
	start_off: int,
	out_name: ^[MAX_NAME_LEN]u8,
	bm: ^Visited_Bitmap,
	jumps_used: ^u16,
) -> (int, u16, Decode_Error) {
	pkt_len := len(pkt)
	if start_off < 0 || start_off >= pkt_len {
		return 0, 0, .Truncated_RR
	}
	if pkt_len > MAX_PACKET_BYTES {
		pkt_len = MAX_PACKET_BYTES
	}

	bitmap_reset(bm, pkt_len)

	cur := start_off
	next_after_name := -1
	jumped := false
	jumps: u16 = 0
	out_pos: int = 0
	wire_bytes: int = 0

	for {
		if cur >= pkt_len {
			return 0, 0, .Truncated_RR
		}
		if !bitmap_test_and_set(bm, cur) {
			return 0, 0, .Pointer_Loop
		}

		tag := pkt[cur]
		kind := tag & 0xc0

		if kind == 0x00 {
			label_len := int(tag & 0x3f)
			if label_len == 0 {
				wire_bytes += 1
				if wire_bytes > 255 {
					return 0, 0, .Name_Too_Long
				}
				if !jumped {
					next_after_name = cur + 1
				}
				break
			}
			if label_len > MAX_LABEL_LEN {
				return 0, 0, .Label_Too_Long
			}
			wire_bytes += 1 + label_len
			if wire_bytes > 255 {
				return 0, 0, .Name_Too_Long
			}
			if cur + 1 + label_len >= pkt_len + 1 {
				return 0, 0, .Truncated_RR
			}
			if out_pos > 0 {
				if out_pos >= MAX_NAME_LEN do return 0, 0, .Name_Too_Long
				out_name[out_pos] = '.'
				out_pos += 1
			}
			if out_pos + label_len >= MAX_NAME_LEN {
				return 0, 0, .Name_Too_Long
			}
			for i in 0..<label_len {
				out_name[out_pos + i] = ascii_lower(pkt[cur + 1 + i])
			}
			out_pos += label_len
			cur += 1 + label_len
		} else if kind == 0xc0 {
			if cur + 1 >= pkt_len {
				return 0, 0, .Pointer_Out_Of_Bounds
			}
			ptr := (int(tag & 0x3f) << 8) | int(pkt[cur + 1])
			if ptr >= pkt_len {
				return 0, 0, .Pointer_Out_Of_Bounds
			}
			if !jumped {
				next_after_name = cur + 2
				jumped = true
			}
			jumps += 1
			if jumps > 128 {
				return 0, 0, .Pointer_Hop_Limit
			}
			cur = ptr
		} else {
			// RFC 1035 / 6891: 01 and 10 label types are invalid in standard wire format
			return 0, 0, .Bad_Label_Type
		}
	}

	if out_pos == 0 {
		out_name[0] = '.'
		out_pos = 1
	}
	jumps_used^ = jumps
	return next_after_name, u16(out_pos), .Ok
}

decode_rdata :: proc "contextless" (
	pkt: []u8,
	rd_off: int,
	rd_len: int,
	rr: ^Dns_RR,
	bm: ^Visited_Bitmap,
	max_jumps: ^u16,
) -> Decode_Error {
	rd_end := rd_off + rd_len
	if rd_end > len(pkt) do return .Truncated_RR

	// Mix raw RDATA into rr.raw_hash
	h: u64 = 0xcbf29ce484222325
	for i in rd_off..<rd_end {
		h ~= u64(pkt[i])
		h *= 0x100000001b3
	}
	rr.raw_hash = h

	rtype := RR_Type(rr.rtype)
	switch rtype {
	case .A:
		if rd_len != 4 do return .Bad_RData_Length
		for i in 0..<4 do rr.ipv4[i] = pkt[rd_off + i]
	case .AAAA:
		if rd_len != 16 do return .Bad_RData_Length
		for i in 0..<16 do rr.ipv6[i] = pkt[rd_off + i]
	case .NS, .CNAME, .PTR:
		jumps: u16 = 0
		next_off, nlen, err := decode_name(pkt[:rd_end], rd_off, &rr.target, bm, &jumps)
		if err != .Ok do return err
		if jumps > max_jumps^ do max_jumps^ = jumps
		if next_off != rd_end do return .Bad_RData_Length
		rr.target_len = nlen
	case .MX:
		if rd_len < 3 do return .Bad_RData_Length
		rr.preference = read_u16_be(pkt, rd_off)
		jumps: u16 = 0
		next_off, nlen, err := decode_name(pkt[:rd_end], rd_off + 2, &rr.target, bm, &jumps)
		if err != .Ok do return err
		if jumps > max_jumps^ do max_jumps^ = jumps
		if next_off != rd_end do return .Bad_RData_Length
		rr.target_len = nlen
	case .SOA:
		jumps1: u16 = 0
		off1, mlen, err1 := decode_name(pkt[:rd_end], rd_off, &rr.soa.mname, bm, &jumps1)
		if err1 != .Ok do return err1
		if jumps1 > max_jumps^ do max_jumps^ = jumps1

		jumps2: u16 = 0
		off2, rlen, err2 := decode_name(pkt[:rd_end], off1, &rr.soa.rname, bm, &jumps2)
		if err2 != .Ok do return err2
		if jumps2 > max_jumps^ do max_jumps^ = jumps2

		if off2 + 20 != rd_end do return .Bad_RData_Length
		rr.soa.mname_len = mlen
		rr.soa.rname_len = rlen
		rr.soa.serial  = read_u32_be(pkt, off2)
		rr.soa.refresh = read_u32_be(pkt, off2 + 4)
		rr.soa.retry   = read_u32_be(pkt, off2 + 8)
		rr.soa.expire  = read_u32_be(pkt, off2 + 12)
		rr.soa.minimum = read_u32_be(pkt, off2 + 16)
	case .TXT:
		pos := rd_off
		out_pos := 0
		cnt: u16 = 0
		for pos < rd_end {
			slen := int(pkt[pos])
			pos += 1
			if pos + slen > rd_end do return .Bad_RData_Length
			cnt += 1
			for i in 0..<slen {
				if out_pos < MAX_TXT_BYTES {
					rr.txt_data[out_pos] = pkt[pos + i]
					out_pos += 1
				}
			}
			pos += slen
		}
		rr.txt_len = u16(out_pos)
		rr.txt_count = cnt
	case .SRV:
		if rd_len < 7 do return .Bad_RData_Length
		rr.srv.priority = read_u16_be(pkt, rd_off)
		rr.srv.weight   = read_u16_be(pkt, rd_off + 2)
		rr.srv.port     = read_u16_be(pkt, rd_off + 4)
		jumps: u16 = 0
		next_off, tlen, err := decode_name(pkt[:rd_end], rd_off + 6, &rr.srv.target, bm, &jumps)
		if err != .Ok do return err
		if jumps > max_jumps^ do max_jumps^ = jumps
		if next_off != rd_end do return .Bad_RData_Length
		rr.srv.target_len = tlen
	case .OPT:
		rr.opt.udp_payload = rr.rclass
		rr.opt.ext_rcode   = u8((rr.ttl >> 24) & 0xff)
		rr.opt.version     = u8((rr.ttl >> 16) & 0xff)
		rr.opt.do_bit      = ((rr.ttl >> 15) & 1) != 0
		pos := rd_off
		ocnt: u16 = 0
		oh: u64 = 0xcbf29ce484222325
		for pos < rd_end {
			if pos + 4 > rd_end do return .Bad_RData_Length
			ocode := read_u16_be(pkt, pos)
			olen  := int(read_u16_be(pkt, pos + 2))
			pos += 4
			if pos + olen > rd_end do return .Bad_RData_Length
			oh ~= u64(ocode)
			oh *= 0x100000001b3
			for i in 0..<olen {
				oh ~= u64(pkt[pos + i])
				oh *= 0x100000001b3
			}
			pos += olen
			ocnt += 1
		}
		rr.opt.option_cnt = ocnt
		rr.opt.option_hash = oh
	}

	return .Ok
}

decode_packet :: proc "contextless" (pkt: []u8, out: ^Dns_Packet, bm: ^Visited_Bitmap) -> Decode_Error {
	if len(pkt) < 12 do return .Truncated_Header

	out.header.id      = read_u16_be(pkt, 0)
	out.header.flags   = read_u16_be(pkt, 2)
	out.header.qdcount = read_u16_be(pkt, 4)
	out.header.ancount = read_u16_be(pkt, 6)
	out.header.nscount = read_u16_be(pkt, 8)
	out.header.arcount = read_u16_be(pkt, 10)
	out.q_count = 0
	out.rr_count = 0
	out.max_jumps = 0

	if int(out.header.qdcount) > MAX_QUESTIONS do return .Too_Many_Records
	total_rr := int(out.header.ancount) + int(out.header.nscount) + int(out.header.arcount)
	if total_rr > MAX_RRS do return .Too_Many_Records

	pos := 12

	for _ in 0..<int(out.header.qdcount) {
		q := &out.questions[out.q_count]
		q^ = {}
		jumps: u16 = 0
		next_off, nlen, err := decode_name(pkt, pos, &q.name, bm, &jumps)
		if err != .Ok do return err
		if jumps > out.max_jumps do out.max_jumps = jumps
		if next_off + 4 > len(pkt) do return .Truncated_Question
		q.name_len = nlen
		q.qtype  = read_u16_be(pkt, next_off)
		q.qclass = read_u16_be(pkt, next_off + 2)
		pos = next_off + 4
		out.q_count += 1
	}

	sec_counts := [3]int{
		int(out.header.ancount),
		int(out.header.nscount),
		int(out.header.arcount),
	}

	for s_idx in 0..<3 {
		sec := RR_Section(s_idx)
		for _ in 0..<sec_counts[s_idx] {
			rr := &out.rrs[out.rr_count]
			rr^ = {}
			rr.section = sec

			jumps: u16 = 0
			next_off, nlen, err := decode_name(pkt, pos, &rr.name, bm, &jumps)
			if err != .Ok do return err
			if jumps > out.max_jumps do out.max_jumps = jumps
			if next_off + 10 > len(pkt) do return .Truncated_RR

			rr.name_len = nlen
			rr.rtype    = read_u16_be(pkt, next_off)
			rr.rclass   = read_u16_be(pkt, next_off + 2)
			rr.ttl      = read_u32_be(pkt, next_off + 4)
			rr.rdlength = read_u16_be(pkt, next_off + 8)
			rd_off := next_off + 10
			if rd_off + int(rr.rdlength) > len(pkt) do return .Truncated_RR

			rerr := decode_rdata(pkt, rd_off, int(rr.rdlength), rr, bm, &out.max_jumps)
			if rerr != .Ok do return rerr

			pos = rd_off + int(rr.rdlength)
			out.rr_count += 1
		}
	}

	return .Ok
}

// --- Compression-enabled DNS Wire Encoder ---

encoder_reset :: proc "contextless" (enc: ^Dns_Encoder) {
	enc.pos = 0
	enc.comp_count = 0
}

find_comp_offset :: proc "contextless" (enc: ^Dns_Encoder, suffix: []u8) -> (u16, bool) {
	slen := len(suffix)
	for i in 0..<int(enc.comp_count) {
		e := &enc.comp[i]
		if int(e.name_len) != slen do continue
		match := true
		for j in 0..<slen {
			if ascii_lower(e.name[j]) != ascii_lower(suffix[j]) {
				match = false
				break
			}
		}
		if match do return e.offset, true
	}
	return 0, false
}

record_comp_offset :: proc "contextless" (enc: ^Dns_Encoder, off: u16, suffix: []u8) {
	if int(enc.comp_count) >= MAX_COMP_ENTRIES do return
	if off >= 0x3fff do return
	if len(suffix) >= MAX_NAME_LEN do return
	e := &enc.comp[enc.comp_count]
	e.offset = off
	e.name_len = u16(len(suffix))
	for i in 0..<len(suffix) {
		e.name[i] = suffix[i]
	}
	enc.comp_count += 1
}

encode_name :: proc "contextless" (enc: ^Dns_Encoder, fqdn: []u8) -> bool {
	if len(fqdn) == 0 || (len(fqdn) == 1 && fqdn[0] == '.') {
		if int(enc.pos) >= MAX_PACKET_BYTES do return false
		enc.buf[enc.pos] = 0
		enc.pos += 1
		return true
	}

	idx := 0
	for idx < len(fqdn) {
		if ptr_off, found := find_comp_offset(enc, fqdn[idx:]); found {
			return write_u16_be(enc, 0xc000 | ptr_off)
		}

		// Find next '.'
		dot := idx
		for dot < len(fqdn) && fqdn[dot] != '.' {
			dot += 1
		}
		label_len := dot - idx
		if label_len <= 0 || label_len > MAX_LABEL_LEN do return false

		record_comp_offset(enc, enc.pos, fqdn[idx:])

		if int(enc.pos) + 1 + label_len > MAX_PACKET_BYTES do return false
		enc.buf[enc.pos] = u8(label_len)
		enc.pos += 1
		for j in 0..<label_len {
			enc.buf[enc.pos] = fqdn[idx + j]
			enc.pos += 1
		}

		idx = dot + 1
	}

	if int(enc.pos) >= MAX_PACKET_BYTES do return false
	enc.buf[enc.pos] = 0
	enc.pos += 1
	return true
}
