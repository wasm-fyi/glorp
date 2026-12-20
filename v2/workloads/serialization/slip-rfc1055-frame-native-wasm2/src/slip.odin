package main

SLIP_END     :: u8(0xC0)
SLIP_ESC     :: u8(0xDB)
SLIP_ESC_END :: u8(0xDC)
SLIP_ESC_ESC :: u8(0xDD)

Slip_State :: enum u8 {
	Normal,
	Escape,
	Error,
}

Slip_Event :: enum u8 {
	Need_More,
	Packet_Ready,
	Malformed_Escape,
	Buffer_Overflow,
}

Slip_Decoder :: struct {
	state: Slip_State,
	len:   u32,
	cap:   u32,
}

slip_decoder_init :: proc "contextless" (d: ^Slip_Decoder, cap: u32) {
	d.state = .Normal
	d.len = 0
	d.cap = cap
}

slip_encode :: proc "contextless" (src: []u8, dst: []u8, leading_end: bool) -> (u32, bool) {
	pos: u32 = 0
	cap := u32(len(dst))

	if leading_end {
		if pos >= cap do return 0, false
		dst[pos] = SLIP_END
		pos += 1
	}

	for b in src {
		if b == SLIP_END {
			if pos + 2 > cap do return 0, false
			dst[pos] = SLIP_ESC
			dst[pos + 1] = SLIP_ESC_END
			pos += 2
		} else if b == SLIP_ESC {
			if pos + 2 > cap do return 0, false
			dst[pos] = SLIP_ESC
			dst[pos + 1] = SLIP_ESC_ESC
			pos += 2
		} else {
			if pos >= cap do return 0, false
			dst[pos] = b
			pos += 1
		}
	}

	if pos >= cap do return 0, false
	dst[pos] = SLIP_END
	pos += 1
	return pos, true
}

slip_decode_feed :: proc "contextless" (d: ^Slip_Decoder, chunk: []u8, out_buf: []u8) -> (Slip_Event, u32, int) {
	i := 0
	for i < len(chunk) {
		b := chunk[i]
		i += 1

		switch d.state {
		case .Error:
			if b == SLIP_END {
				d.state = .Normal
				d.len = 0
			}
		case .Normal:
			if b == SLIP_END {
				if d.len > 0 {
					pkt_len := d.len
					d.len = 0
					return .Packet_Ready, pkt_len, i
				}
			} else if b == SLIP_ESC {
				d.state = .Escape
			} else {
				if d.len >= d.cap {
					d.state = .Error
					d.len = 0
					return .Buffer_Overflow, 0, i
				}
				out_buf[d.len] = b
				d.len += 1
			}
		case .Escape:
			if b == SLIP_ESC_END {
				d.state = .Normal
				if d.len >= d.cap {
					d.state = .Error
					d.len = 0
					return .Buffer_Overflow, 0, i
				}
				out_buf[d.len] = SLIP_END
				d.len += 1
			} else if b == SLIP_ESC_ESC {
				d.state = .Normal
				if d.len >= d.cap {
					d.state = .Error
					d.len = 0
					return .Buffer_Overflow, 0, i
				}
				out_buf[d.len] = SLIP_ESC
				d.len += 1
			} else {
				d.state = .Error
				d.len = 0
				return .Malformed_Escape, 0, i
			}
		}
	}
	return .Need_More, 0, i
}
