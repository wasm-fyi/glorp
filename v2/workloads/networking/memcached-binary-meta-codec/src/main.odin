package main

g_router: Router
g_bin_stream: [16384]u8
g_meta_stream: [16384]u8

append_str :: proc "contextless" (dst: []u8, pos: ^int, s: string) {
	b := transmute([]u8)s
	copy(dst[pos^ : pos^ + len(b)], b)
	pos^ += len(b)
}

append_u32_str :: proc "contextless" (dst: []u8, pos: ^int, v: u32) {
	n := format_u64_ascii(u64(v), dst[pos^:])
	pos^ += n
}

build_binary_pipeline :: proc "contextless" (buf: []u8, round: u32) -> int {
	pos := 0
	key_buf: [32]u8
	val_buf: [64]u8

	for i: u32 = 0; i < 64; i += 1 {
		// Key: "sess:<round>:<slot>"
		kpos := 0
		append_str(key_buf[:], &kpos, "sess:")
		append_u32_str(key_buf[:], &kpos, round)
		append_str(key_buf[:], &kpos, ":")
		append_u32_str(key_buf[:], &kpos, i & 15)

		vpos := 0
		append_str(val_buf[:], &vpos, "payload-block-")
		append_u32_str(val_buf[:], &vpos, i * 17 + round)

		is_setq := (i < 16)
		is_getq := (i >= 16 && i < 36)
		is_incr := (i >= 36 && i < 44)
		is_del  := (i >= 44 && i < 50)

		if is_setq || (i >= 50 && i < 58) {
			op := u8(BinOpcode.SetQ) if is_setq else u8(BinOpcode.Set)
			body_len := u32(8 + kpos + vpos)
			encode_bin_header(buf[pos:pos+24], BinHeader{
				magic      = BIN_REQ_MAGIC,
				opcode     = op,
				key_len    = u16(kpos),
				extras_len = 8,
				body_len   = body_len,
				opaque     = 0x1000 + i,
			})
			wr_be32(buf, pos + 24, 0xCAFE0000 + i)
			wr_be32(buf, pos + 28, 120)
			copy(buf[pos + 32 : pos + 32 + kpos], key_buf[:kpos])
			copy(buf[pos + 32 + kpos : pos + 32 + kpos + vpos], val_buf[:vpos])
			pos += 24 + int(body_len)
		} else if is_getq || i >= 58 {
			op := u8(BinOpcode.GetQ) if is_getq else u8(BinOpcode.Gat)
			ext_len := u8(0) if is_getq else u8(4)
			body_len := u32(int(ext_len) + kpos)
			encode_bin_header(buf[pos:pos+24], BinHeader{
				magic      = BIN_REQ_MAGIC,
				opcode     = op,
				key_len    = u16(kpos),
				extras_len = ext_len,
				body_len   = body_len,
				opaque     = 0x2000 + i,
			})
			if ext_len == 4 {
				wr_be32(buf, pos + 24, 240)
			}
			copy(buf[pos + 24 + int(ext_len) : pos + 24 + int(ext_len) + kpos], key_buf[:kpos])
			pos += 24 + int(body_len)
		} else if is_incr {
			kpos = 0
			append_str(key_buf[:], &kpos, "ctr:")
			append_u32_str(key_buf[:], &kpos, i & 3)
			body_len := u32(20 + kpos)
			encode_bin_header(buf[pos:pos+24], BinHeader{
				magic      = BIN_REQ_MAGIC,
				opcode     = u8(BinOpcode.Increment),
				key_len    = u16(kpos),
				extras_len = 20,
				body_len   = body_len,
				opaque     = 0x3000 + i,
			})
			wr_be64(buf, pos + 24, 5)
			wr_be64(buf, pos + 32, 100)
			wr_be32(buf, pos + 40, 300)
			copy(buf[pos + 44 : pos + 44 + kpos], key_buf[:kpos])
			pos += 24 + int(body_len)
		} else if is_del {
			encode_bin_header(buf[pos:pos+24], BinHeader{
				magic      = BIN_REQ_MAGIC,
				opcode     = u8(BinOpcode.Delete),
				key_len    = u16(kpos),
				extras_len = 0,
				body_len   = u32(kpos),
				opaque     = 0x4000 + i,
			})
			copy(buf[pos + 24 : pos + 24 + kpos], key_buf[:kpos])
			pos += 24 + kpos
		}
	}

	// Pipeline terminator NOOP
	encode_bin_header(buf[pos:pos+24], BinHeader{
		magic  = BIN_REQ_MAGIC,
		opcode = u8(BinOpcode.Noop),
		opaque = 0x9999,
	})
	pos += 24
	return pos
}

build_meta_pipeline :: proc "contextless" (buf: []u8, round: u32) -> int {
	pos := 0
	for i: u32 = 0; i < 48; i += 1 {
		slot := i & 15
		if i < 16 {
			append_str(buf, &pos, "ms meta:")
			append_u32_str(buf, &pos, round)
			append_str(buf, &pos, ":")
			append_u32_str(buf, &pos, slot)
			append_str(buf, &pos, " 18 F42 T90 c Oop")
			append_u32_str(buf, &pos, i)
			append_str(buf, &pos, "\r\nval_chunk_")
			append_u32_str(buf, &pos, 10000000 + i * 37 + round)
			append_str(buf, &pos, "\r\n")
		} else if i < 32 {
			append_str(buf, &pos, "mg meta:")
			append_u32_str(buf, &pos, round)
			append_str(buf, &pos, ":")
			append_u32_str(buf, &pos, slot)
			append_str(buf, &pos, " v c f h T150 Omg")
			append_u32_str(buf, &pos, i)
			append_str(buf, &pos, "\r\n")
		} else if i < 40 {
			append_str(buf, &pos, "ma mctr:")
			append_u32_str(buf, &pos, slot & 3)
			append_str(buf, &pos, " D7 J500 T200 c\r\n")
		} else if i < 44 {
			append_str(buf, &pos, "mg miss:")
			append_u32_str(buf, &pos, slot)
			append_str(buf, &pos, " v N60 Omiss")
			append_u32_str(buf, &pos, i)
			append_str(buf, &pos, "\r\n")
		} else {
			append_str(buf, &pos, "md meta:")
			append_u32_str(buf, &pos, round)
			append_str(buf, &pos, ":")
			append_u32_str(buf, &pos, slot)
			append_str(buf, &pos, "\r\n")
		}
	}
	append_str(buf, &pos, "mn\r\n")
	return pos
}

fnv1a64 :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	router_init(&g_router)
	checksum: u64 = 14695981039346656037

	for round: u32 = 0; round < 10; round += 1 {
		blen := build_binary_pipeline(g_bin_stream[:], round)
		g_router.out_pos = 0
		process_binary_stream(&g_router, g_bin_stream[:blen])
		checksum = fnv1a64(checksum, g_router.out_buf[:g_router.out_pos])

		mlen := build_meta_pipeline(g_meta_stream[:], round)
		g_router.out_pos = 0
		process_meta_stream(&g_router, g_meta_stream[:mlen])
		checksum = fnv1a64(checksum, g_router.out_buf[:g_router.out_pos])

		checksum ~= u64(g_router.ring.count) << 32 | u64(g_router.store.next_cas)
		checksum *= 1099511628211
	}

	checksum ~= (u64(g_router.bin_ok) << 48) | (u64(g_router.bin_err) << 32) | (u64(g_router.meta_ok) << 16) | u64(g_router.meta_err)
	checksum *= 1099511628211
	return checksum
}
