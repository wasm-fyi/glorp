package main

import "core:simd"

BIN_REQ_MAGIC  :: u8(0x80)
BIN_RESP_MAGIC :: u8(0x81)

BinOpcode :: enum u8 {
	Get       = 0x00,
	Set       = 0x01,
	Add       = 0x02,
	Replace   = 0x03,
	Delete    = 0x04,
	Increment = 0x05,
	Decrement = 0x06,
	Quit      = 0x07,
	GetQ      = 0x09,
	Noop      = 0x0A,
	SetQ      = 0x11,
	Gat       = 0x1D,
}

BinStatus :: enum u16 {
	Ok             = 0x0000,
	KeyNotFound    = 0x0001,
	KeyExists      = 0x0002,
	ValueTooLarge  = 0x0003,
	InvalidArgs    = 0x0004,
	ItemNotStored  = 0x0005,
	NonNumeric     = 0x0006,
	UnknownCommand = 0x0081,
}

BinHeader :: struct {
	magic:      u8,
	opcode:     u8,
	key_len:    u16,
	extras_len: u8,
	data_type:  u8,
	status_vb:  u16,
	body_len:   u32,
	opaque:     u32,
	cas:        u64,
}

MetaCmdKind :: enum u8 {
	None = 0,
	Mg   = 1,
	Ms   = 2,
	Md   = 3,
	Ma   = 4,
	Mn   = 5,
}

MetaReq :: struct {
	kind:          MetaCmdKind,
	key_off:       u32,
	key_len:       u16,
	data_off:      u32,
	data_len:      u32,
	has_cas:       bool,
	cas:           u64,
	has_ttl:       bool,
	ttl:           i32,
	has_flags:     bool,
	client_flags:  u32,
	has_opaque:    bool,
	opaque_off:    u32,
	opaque_len:    u16,
	want_value:    bool,
	want_cas:      bool,
	want_flags:    bool,
	want_ttl:      bool,
	want_hit:      bool,
	quiet:         bool,
	mode:          u8, // 'S'=set, 'A'=add, 'R'=replace, 'E'=append, 'I'=inc, 'D'=dec
	delta:         u64,
	initial:       u64,
	has_vivify:    bool,
	vivify_ttl:    u32,
}

rd_be16 :: proc "contextless" (b: []u8, o: int) -> u16 {
	return (u16(b[o]) << 8) | u16(b[o + 1])
}
rd_be32 :: proc "contextless" (b: []u8, o: int) -> u32 {
	return (u32(b[o]) << 24) | (u32(b[o + 1]) << 16) | (u32(b[o + 2]) << 8) | u32(b[o + 3])
}
rd_be64 :: proc "contextless" (b: []u8, o: int) -> u64 {
	return (u64(rd_be32(b, o)) << 32) | u64(rd_be32(b, o + 4))
}

wr_be16 :: proc "contextless" (b: []u8, o: int, v: u16) {
	b[o] = u8(v >> 8); b[o + 1] = u8(v)
}
wr_be32 :: proc "contextless" (b: []u8, o: int, v: u32) {
	b[o] = u8(v >> 24); b[o + 1] = u8(v >> 16); b[o + 2] = u8(v >> 8); b[o + 3] = u8(v)
}
wr_be64 :: proc "contextless" (b: []u8, o: int, v: u64) {
	wr_be32(b, o, u32(v >> 32)); wr_be32(b, o + 4, u32(v))
}

decode_bin_header :: proc "contextless" (buf: []u8) -> (BinHeader, bool) {
	if len(buf) < 24 {
		return {}, false
	}
	return BinHeader{
		magic      = buf[0],
		opcode     = buf[1],
		key_len    = rd_be16(buf, 2),
		extras_len = buf[4],
		data_type  = buf[5],
		status_vb  = rd_be16(buf, 6),
		body_len   = rd_be32(buf, 8),
		opaque     = rd_be32(buf, 12),
		cas        = rd_be64(buf, 16),
	}, true
}

encode_bin_header :: proc "contextless" (buf: []u8, h: BinHeader) {
	buf[0] = h.magic
	buf[1] = h.opcode
	wr_be16(buf, 2, h.key_len)
	buf[4] = h.extras_len
	buf[5] = h.data_type
	wr_be16(buf, 6, h.status_vb)
	wr_be32(buf, 8, h.body_len)
	wr_be32(buf, 12, h.opaque)
	wr_be64(buf, 16, h.cas)
}

U8x16 :: #simd[16]u8

// SIMD128 scan for '\n' inside meta-protocol line streams.
simd_find_lf :: proc "contextless" (buf: []u8, start: int) -> int {
	n := len(buf)
	i := start
	v_lf := U8x16{10,10,10,10,10,10,10,10,10,10,10,10,10,10,10,10}
	for i + 16 <= n {
		chunk := U8x16{
			buf[i+0], buf[i+1], buf[i+2], buf[i+3],
			buf[i+4], buf[i+5], buf[i+6], buf[i+7],
			buf[i+8], buf[i+9], buf[i+10], buf[i+11],
			buf[i+12], buf[i+13], buf[i+14], buf[i+15],
		}
		eq := simd.lanes_eq(chunk, v_lf)
		if simd.reduce_or(eq) != 0 {
			arr := simd.to_array(eq)
			for k := 0; k < 16; k += 1 {
				if arr[k] != 0 {
					return i + k
				}
			}
		}
		i += 16
	}
	for ; i < n; i += 1 {
		if buf[i] == '\n' {
			return i
		}
	}
	return -1
}

parse_u64_ascii :: proc "contextless" (b: []u8) -> (u64, bool) {
	if len(b) == 0 {
		return 0, false
	}
	v: u64 = 0
	for i := 0; i < len(b); i += 1 {
		c := b[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v * 10 + u64(c - '0')
	}
	return v, true
}

parse_i32_ascii :: proc "contextless" (b: []u8) -> (i32, bool) {
	if len(b) == 0 {
		return 0, false
	}
	neg := false
	idx := 0
	if b[0] == '-' {
		neg = true
		idx = 1
	}
	if idx >= len(b) {
		return 0, false
	}
	v: i32 = 0
	for ; idx < len(b); idx += 1 {
		c := b[idx]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v * 10 + i32(c - '0')
	}
	return -v if neg else v, true
}

next_token :: proc "contextless" (line: []u8, pos: ^int) -> ([]u8, bool) {
	n := len(line)
	for pos^ < n && (line[pos^] == ' ' || line[pos^] == '\t') {
		pos^ += 1
	}
	if pos^ >= n {
		return nil, false
	}
	start := pos^
	for pos^ < n && line[pos^] != ' ' && line[pos^] != '\t' {
		pos^ += 1
	}
	return line[start:pos^], true
}

parse_meta_command :: proc "contextless" (stream: []u8, cursor: ^int) -> (MetaReq, bool) {
	req: MetaReq
	if cursor^ >= len(stream) {
		return req, false
	}
	lf := simd_find_lf(stream, cursor^)
	if lf < 0 {
		return req, false
	}
	line_end := lf
	if line_end > cursor^ && stream[line_end - 1] == '\r' {
		line_end -= 1
	}
	line := stream[cursor^:line_end]
	line_base := cursor^
	cursor^ = lf + 1

	pos := 0
	cmd_tok, ok := next_token(line, &pos)
	if !ok || len(cmd_tok) != 2 || cmd_tok[0] != 'm' {
		return req, false
	}

	switch cmd_tok[1] {
	case 'n':
		req.kind = .Mn
		return req, true
	case 'g':
		req.kind = .Mg
	case 's':
		req.kind = .Ms
	case 'd':
		req.kind = .Md
	case 'a':
		req.kind = .Ma
	case:
		return req, false
	}

	key_tok, k_ok := next_token(line, &pos)
	if !k_ok {
		return req, false
	}
	key_start := int(uintptr(raw_data(key_tok)) - uintptr(raw_data(line))) + line_base
	req.key_off = u32(key_start)
	req.key_len = u16(len(key_tok))

	if req.kind == .Ms {
		len_tok, l_ok := next_token(line, &pos)
		if !l_ok {
			return req, false
		}
		dlen, d_ok := parse_u64_ascii(len_tok)
		if !d_ok {
			return req, false
		}
		req.data_len = u32(dlen)
	}

	for {
		flag_tok, f_ok := next_token(line, &pos)
		if !f_ok {
			break
		}
		f := flag_tok[0]
		arg := flag_tok[1:]
		switch f {
		case 'v': req.want_value = true
		case 'c': req.want_cas = true
		case 'f': req.want_flags = true
		case 't': req.want_ttl = true
		case 'h': req.want_hit = true
		case 'q': req.quiet = true
		case 'C':
			if v, vok := parse_u64_ascii(arg); vok {
				req.has_cas = true
				req.cas = v
			}
		case 'T':
			if v, vok := parse_i32_ascii(arg); vok {
				req.has_ttl = true
				req.ttl = v
			}
		case 'F':
			if v, vok := parse_u64_ascii(arg); vok {
				req.has_flags = true
				req.client_flags = u32(v)
			}
		case 'O':
			op_start := int(uintptr(raw_data(arg)) - uintptr(raw_data(line))) + line_base
			req.has_opaque = true
			req.opaque_off = u32(op_start)
			req.opaque_len = u16(len(arg))
		case 'M':
			if len(arg) > 0 {
				req.mode = arg[0]
			}
		case 'D':
			if v, vok := parse_u64_ascii(arg); vok {
				req.delta = v
			}
		case 'J':
			if v, vok := parse_u64_ascii(arg); vok {
				req.initial = v
			}
		case 'N':
			if v, vok := parse_u64_ascii(arg); vok {
				req.has_vivify = true
				req.vivify_ttl = u32(v)
			}
		}
	}

	if req.kind == .Ms {
		data_need := int(req.data_len)
		if cursor^ + data_need + 2 > len(stream) {
			return req, false
		}
		req.data_off = u32(cursor^)
		cursor^ += data_need
		if stream[cursor^] == '\r' {
			cursor^ += 1
		}
		if cursor^ < len(stream) && stream[cursor^] == '\n' {
			cursor^ += 1
		}
	}
	return req, true
}
