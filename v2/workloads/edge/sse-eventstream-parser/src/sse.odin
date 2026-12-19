package main

import "base:intrinsics"
import "core:simd"

U8x16 :: #simd[16]u8

LINE_CAP  :: 2048
DATA_CAP  :: 4096
TYPE_CAP  :: 128
ID_CAP    :: 256

Sse_Parser :: struct {
	line_buf:       [LINE_CAP]u8,
	line_len:       int,
	data_buf:       [DATA_CAP]u8,
	data_len:       int,
	event_buf:      [TYPE_CAP]u8,
	event_len:      int,
	last_id_buf:    [ID_CAP]u8,
	last_id_len:    int,
	retry_ms:       i64,
	bom_stage:      u8,   // 0=start, 1=saw EF, 2=saw EF BB, 3=done
	pending_cr:     bool,
	dispatched_cnt: u32,
	comment_cnt:    u32,
	hash:           u64,
}

sse_init :: proc "contextless" (p: ^Sse_Parser) {
	p.line_len = 0
	p.data_len = 0
	p.event_len = 0
	p.last_id_len = 0
	p.retry_ms = 3000
	p.bom_stage = 0
	p.pending_cr = false
	p.dispatched_cnt = 0
	p.comment_cnt = 0
	p.hash = 14695981039346656037
}

sse_hash_u64 :: proc "contextless" (h_in: u64, v_in: u64) -> u64 {
	h := h_in
	v := v_in
	for i := 0; i < 8; i += 1 {
		h ~= v & 0xFF
		h *= 1099511628211
		v >>= 8
	}
	return h
}

sse_hash_bytes :: proc "contextless" (h_in: u64, b: []u8) -> u64 {
	h := h_in
	for i := 0; i < len(b); i += 1 {
		h ~= u64(b[i])
		h *= 1099511628211
	}
	return h
}

// SIMD128 scan for first `\r` or `\n` in chunk[pos:]
simd_find_eol :: proc "contextless" (buf: []u8, pos: int) -> int {
	i := pos
	n := len(buf)
	v_lf := U8x16{'\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n','\n'}
	v_cr := U8x16{'\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r','\r'}
	for ; i + 16 <= n; i += 16 {
		blk := intrinsics.unaligned_load((^U8x16)(&buf[i]))
		m := simd.lanes_eq(blk, v_lf) | simd.lanes_eq(blk, v_cr)
		if simd.reduce_or(m) != 0 {
			arr := simd.to_array(m)
			for lane := 0; lane < 16; lane += 1 {
				if arr[lane] != 0 {
					return i + lane
				}
			}
		}
	}
	for ; i < n; i += 1 {
		if buf[i] == '\n' || buf[i] == '\r' {
			return i
		}
	}
	return -1
}

eq_bytes_str :: proc "contextless" (b: []u8, s: string) -> bool {
	if len(b) != len(s) {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		if b[i] != s[i] {
			return false
		}
	}
	return true
}

dispatch_event :: proc "contextless" (p: ^Sse_Parser) {
	if p.data_len == 0 {
		p.event_len = 0
		return
	}
	// Strip single trailing '\n' per WHATWG §9.2.6
	if p.data_buf[p.data_len - 1] == '\n' {
		p.data_len -= 1
	}
	p.dispatched_cnt += 1

	h := p.hash
	if p.event_len > 0 {
		h = sse_hash_bytes(h, p.event_buf[:p.event_len])
	} else {
		msg := "message"
		h = sse_hash_bytes(h, transmute([]u8)msg)
	}
	h = sse_hash_u64(h, u64(p.data_len))
	h = sse_hash_bytes(h, p.data_buf[:p.data_len])
	h = sse_hash_u64(h, u64(p.last_id_len))
	h = sse_hash_bytes(h, p.last_id_buf[:p.last_id_len])
	h = sse_hash_u64(h, u64(p.retry_ms))
	p.hash = h

	p.data_len = 0
	p.event_len = 0
}

process_line :: proc "contextless" (p: ^Sse_Parser) {
	line := p.line_buf[:p.line_len]
	if len(line) == 0 {
		dispatch_event(p)
		return
	}
	if line[0] == ':' {
		p.comment_cnt += 1
		p.line_len = 0
		return
	}

	colon := -1
	for i := 0; i < len(line); i += 1 {
		if line[i] == ':' {
			colon = i
			break
		}
	}

	field: []u8
	val: []u8
	if colon >= 0 {
		field = line[:colon]
		if colon + 1 < len(line) && line[colon + 1] == ' ' {
			val = line[colon + 2:]
		} else {
			val = line[colon + 1:]
		}
	} else {
		field = line
		val = line[len(line):]
	}

	if eq_bytes_str(field, "event") {
		n := len(val)
		if n > TYPE_CAP { n = TYPE_CAP }
		for i := 0; i < n; i += 1 {
			p.event_buf[i] = val[i]
		}
		p.event_len = n
	} else if eq_bytes_str(field, "data") {
		n := len(val)
		if p.data_len + n + 1 <= DATA_CAP {
			for i := 0; i < n; i += 1 {
				p.data_buf[p.data_len + i] = val[i]
			}
			p.data_len += n
			p.data_buf[p.data_len] = '\n'
			p.data_len += 1
		}
	} else if eq_bytes_str(field, "id") {
		// WHATWG spec: ignore `id:` if value contains U+0000 NULL
		has_nul := false
		for i := 0; i < len(val); i += 1 {
			if val[i] == 0 {
				has_nul = true
				break
			}
		}
		if !has_nul {
			n := len(val)
			if n > ID_CAP { n = ID_CAP }
			for i := 0; i < n; i += 1 {
				p.last_id_buf[i] = val[i]
			}
			p.last_id_len = n
		}
	} else if eq_bytes_str(field, "retry") {
		if len(val) > 0 {
			all_digits := true
			acc: i64 = 0
			for i := 0; i < len(val); i += 1 {
				c := val[i]
				if c < '0' || c > '9' {
					all_digits = false
					break
				}
				acc = acc * 10 + i64(c - '0')
				if acc > 3_600_000 {
					acc = 3_600_000
				}
			}
			if all_digits {
				p.retry_ms = acc
			}
		}
	}

	p.line_len = 0
}

append_line_bytes :: proc "contextless" (p: ^Sse_Parser, b: []u8) {
	n := len(b)
	avail := LINE_CAP - p.line_len
	if n > avail { n = avail }
	for i := 0; i < n; i += 1 {
		p.line_buf[p.line_len + i] = b[i]
	}
	p.line_len += n
}

sse_feed :: proc "contextless" (p: ^Sse_Parser, chunk: []u8) {
	pos := 0
	n := len(chunk)

	// Handle leading UTF-8 BOM (EF BB BF) across arbitrary chunk splits
	for pos < n && p.bom_stage < 3 {
		b := chunk[pos]
		if p.bom_stage == 0 && b == 0xEF {
			p.bom_stage = 1
			pos += 1
		} else if p.bom_stage == 1 && b == 0xBB {
			p.bom_stage = 2
			pos += 1
		} else if p.bom_stage == 2 && b == 0xBF {
			p.bom_stage = 3
			pos += 1
		} else {
			// Not a full BOM: flush any buffered partial BOM prefix bytes into line_buf
			if p.bom_stage >= 1 {
				b0 := [1]u8{0xEF}
				append_line_bytes(p, b0[:])
			}
			if p.bom_stage >= 2 {
				b1 := [1]u8{0xBB}
				append_line_bytes(p, b1[:])
			}
			p.bom_stage = 3
			break
		}
	}

	for pos < n {
		if p.pending_cr {
			p.pending_cr = false
			if chunk[pos] == '\n' {
				pos += 1
				continue
			}
		}

		eol := simd_find_eol(chunk, pos)
		if eol < 0 {
			append_line_bytes(p, chunk[pos:])
			break
		}

		if eol > pos {
			append_line_bytes(p, chunk[pos:eol])
		}
		process_line(p)

		if chunk[eol] == '\r' {
			if eol + 1 < n {
				if chunk[eol + 1] == '\n' {
					pos = eol + 2
				} else {
					pos = eol + 1
				}
			} else {
				p.pending_cr = true
				pos = eol + 1
			}
		} else {
			pos = eol + 1
		}
	}
}
