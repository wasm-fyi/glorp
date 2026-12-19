package main

import "base:intrinsics"

WsOpcode :: enum u8 {
	Continuation = 0x0,
	Text         = 0x1,
	Binary       = 0x2,
	Close        = 0x8,
	Ping         = 0x9,
	Pong         = 0xA,
}

WsHeader :: struct {
	fin:         bool,
	rsv:         u8,
	opcode:      WsOpcode,
	masked:      bool,
	payload_len: u64,
	mask_key:    [4]u8,
}

ws_is_control :: #force_inline proc "contextless" (op: WsOpcode) -> bool {
	return (u8(op) & 0x08) != 0
}

ws_encode_frame :: proc "contextless" (
	out: []u8,
	fin: bool,
	opcode: WsOpcode,
	masked: bool,
	mask_key: [4]u8,
	payload: []u8,
) -> (int, bool) {
	plen := u64(len(payload))
	hdr_len := 2
	if plen >= 126 && plen <= 65535 {
		hdr_len += 2
	} else if plen > 65535 {
		hdr_len += 8
	}
	if masked {
		hdr_len += 4
	}
	total := hdr_len + int(plen)
	if total > len(out) {
		return 0, false
	}

	b0 := u8(opcode) & 0x0F
	if fin {
		b0 |= 0x80
	}
	out[0] = b0

	b1 := masked ? u8(0x80) : u8(0x00)
	pos := 2
	if plen < 126 {
		out[1] = b1 | u8(plen)
	} else if plen <= 65535 {
		out[1] = b1 | 126
		out[2] = u8(plen >> 8)
		out[3] = u8(plen)
		pos = 4
	} else {
		out[1] = b1 | 127
		for k := 0; k < 8; k += 1 {
			out[2 + k] = u8(plen >> u32((7 - k) * 8))
		}
		pos = 10
	}

	if masked {
		out[pos + 0] = mask_key[0]
		out[pos + 1] = mask_key[1]
		out[pos + 2] = mask_key[2]
		out[pos + 3] = mask_key[3]
		pos += 4
		ws_xor_mask_simd(out[pos : pos + len(payload)], payload, mask_key)
	} else if len(payload) > 0 {
		intrinsics.mem_copy_non_overlapping(&out[pos], &payload[0], len(payload))
	}
	return total, true
}

// Multi-value header decoder returning (header, header_bytes, ok)
ws_decode_header :: proc "contextless" (wire: []u8) -> (WsHeader, int, bool) {
	hdr: WsHeader
	if len(wire) < 2 {
		return hdr, 0, false
	}
	b0 := wire[0]
	b1 := wire[1]
	hdr.fin = (b0 & 0x80) != 0
	hdr.rsv = (b0 >> 4) & 0x07
	if hdr.rsv != 0 {
		return hdr, 0, false
	}
	hdr.opcode = WsOpcode(b0 & 0x0F)
	hdr.masked = (b1 & 0x80) != 0
	len7 := b1 & 0x7F

	// RFC 6455 §5.5: Control frames MUST NOT be fragmented and MUST have payload <= 125
	if ws_is_control(hdr.opcode) && (!hdr.fin || len7 >= 126) {
		return hdr, 0, false
	}

	pos := 2
	if len7 < 126 {
		hdr.payload_len = u64(len7)
	} else if len7 == 126 {
		if len(wire) < 4 { return hdr, 0, false }
		hdr.payload_len = (u64(wire[2]) << 8) | u64(wire[3])
		if hdr.payload_len < 126 { return hdr, 0, false } // non-minimal encoding
		pos = 4
	} else {
		if len(wire) < 10 { return hdr, 0, false }
		if (wire[2] & 0x80) != 0 { return hdr, 0, false } // MSB must be 0
		l := u64(0)
		for k := 0; k < 8; k += 1 {
			l = (l << 8) | u64(wire[2 + k])
		}
		if l <= 65535 { return hdr, 0, false }
		hdr.payload_len = l
		pos = 10
	}

	if hdr.masked {
		if pos + 4 > len(wire) { return hdr, 0, false }
		hdr.mask_key[0] = wire[pos + 0]
		hdr.mask_key[1] = wire[pos + 1]
		hdr.mask_key[2] = wire[pos + 2]
		hdr.mask_key[3] = wire[pos + 3]
		pos += 4
	}

	return hdr, pos, true
}

WsAssembler :: struct {
	msg_buf:      []u8,
	msg_len:      int,
	in_fragment:  bool,
	msg_opcode:   WsOpcode,
	ping_count:   u32,
	pong_count:   u32,
	close_code:   u16,
	frames_parsed:u32,
}

ws_assembler_init :: proc "contextless" (a: ^WsAssembler, buf: []u8) {
	a.msg_buf = buf
	a.msg_len = 0
	a.in_fragment = false
	a.msg_opcode = .Continuation
	a.ping_count = 0
	a.pong_count = 0
	a.close_code = 0
	a.frames_parsed = 0
}

// Consumes one frame from `wire` and returns (bytes_consumed, message_complete, ok).
ws_feed_frame :: proc "contextless" (a: ^WsAssembler, wire: []u8) -> (int, bool, bool) {
	hdr, hlen, ok := ws_decode_header(wire)
	if !ok {
		return 0, false, false
	}
	plen := int(hdr.payload_len)
	if hlen + plen > len(wire) {
		return 0, false, false
	}
	payload_wire := wire[hlen : hlen + plen]
	a.frames_parsed += 1

	if ws_is_control(hdr.opcode) {
		ctrl_tmp: [125]u8
		if hdr.masked {
			ws_xor_mask_simd(ctrl_tmp[:plen], payload_wire, hdr.mask_key)
		} else if plen > 0 {
			intrinsics.mem_copy_non_overlapping(&ctrl_tmp[0], &payload_wire[0], plen)
		}
		if hdr.opcode == .Ping {
			a.ping_count += 1
		} else if hdr.opcode == .Pong {
			a.pong_count += 1
		} else if hdr.opcode == .Close {
			if plen >= 2 {
				a.close_code = (u16(ctrl_tmp[0]) << 8) | u16(ctrl_tmp[1])
			}
			if plen > 2 && !ws_validate_utf8_simd(ctrl_tmp[2:plen]) {
				return 0, false, false
			}
		}
		return hlen + plen, false, true
	}

	if hdr.opcode == .Continuation {
		if !a.in_fragment { return 0, false, false }
	} else {
		if a.in_fragment { return 0, false, false }
		a.msg_opcode = hdr.opcode
		a.msg_len = 0
		a.in_fragment = true
	}

	if a.msg_len + plen > len(a.msg_buf) {
		return 0, false, false
	}
	dst := a.msg_buf[a.msg_len : a.msg_len + plen]
	if hdr.masked {
		ws_xor_mask_simd(dst, payload_wire, hdr.mask_key)
	} else if plen > 0 {
		intrinsics.mem_copy_non_overlapping(&dst[0], &payload_wire[0], plen)
	}
	a.msg_len += plen

	if hdr.fin {
		a.in_fragment = false
		if a.msg_opcode == .Text && !ws_validate_utf8_simd(a.msg_buf[:a.msg_len]) {
			return 0, false, false
		}
		return hlen + plen, true, true
	}
	return hlen + plen, false, true
}
