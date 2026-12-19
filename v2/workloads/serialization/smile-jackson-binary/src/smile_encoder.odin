package main

import "base:intrinsics"

SmileEncoder :: struct {
	buf:          []u8,
	pos:          int,
	share_names:  bool,
	share_values: bool,
	raw_binary:   bool,
	key_table:    StringRingTable,
	val_table:    StringRingTable,
	overflow:     bool,
}

enc_init :: proc "contextless" (e: ^SmileEncoder, buf: []u8, share_names, share_values, raw_binary: bool) {
	e.buf = buf
	e.pos = 0
	e.share_names = share_names
	e.share_values = share_values
	e.raw_binary = raw_binary
	e.overflow = false
	table_clear_all(&e.key_table)
	table_clear_all(&e.val_table)
}

enc_put_byte :: #force_inline proc "contextless" (e: ^SmileEncoder, b: u8) {
	if e.pos >= len(e.buf) {
		e.overflow = true
		return
	}
	e.buf[e.pos] = b
	e.pos += 1
}

enc_put_bytes :: proc "contextless" (e: ^SmileEncoder, src: []u8) {
	n := len(src)
	if n == 0 {
		return
	}
	if e.pos + n > len(e.buf) {
		e.overflow = true
		return
	}
	intrinsics.mem_copy_non_overlapping(&e.buf[e.pos], &src[0], n)
	e.pos += n
}

// Smile VInt: 7 bits per byte, big-endian; LAST byte has bit 0x80 set, preceding bytes have 0x80 clear.
// Note: last byte holds 6 bits (0..63) + 0x80 marker? In Smile spec:
// Standard Smile VInt encodes 7 bits in each non-final byte and 6 bits in the final byte (0x80 | low6).
enc_write_vint32 :: proc "contextless" (e: ^SmileEncoder, v: u32) {
	if v < 0x40 {
		enc_put_byte(e, u8(v) | 0x80)
		return
	}
	if v < 0x2000 {
		enc_put_byte(e, u8((v >> 6) & 0x7F))
		enc_put_byte(e, u8(v & 0x3F) | 0x80)
		return
	}
	if v < 0x100000 {
		enc_put_byte(e, u8((v >> 13) & 0x7F))
		enc_put_byte(e, u8((v >> 6) & 0x7F))
		enc_put_byte(e, u8(v & 0x3F) | 0x80)
		return
	}
	if v < 0x08000000 {
		enc_put_byte(e, u8((v >> 20) & 0x7F))
		enc_put_byte(e, u8((v >> 13) & 0x7F))
		enc_put_byte(e, u8((v >> 6) & 0x7F))
		enc_put_byte(e, u8(v & 0x3F) | 0x80)
		return
	}
	enc_put_byte(e, u8((v >> 27) & 0x7F))
	enc_put_byte(e, u8((v >> 20) & 0x7F))
	enc_put_byte(e, u8((v >> 13) & 0x7F))
	enc_put_byte(e, u8((v >> 6) & 0x7F))
	enc_put_byte(e, u8(v & 0x3F) | 0x80)
}

enc_write_vint64 :: proc "contextless" (e: ^SmileEncoder, v: u64) {
	if v <= 0xFFFFFFFF {
		enc_write_vint32(e, u32(v))
		return
	}
	// Up to 10 bytes: high chunks of 7 bits, final chunk 6 bits | 0x80
	low6 := u8(v & 0x3F) | 0x80
	rem := v >> 6
	tmp: [10]u8
	n := 0
	for rem > 0 {
		tmp[n] = u8(rem & 0x7F)
		n += 1
		rem >>= 7
	}
	for i := n - 1; i >= 0; i -= 1 {
		enc_put_byte(e, tmp[i])
	}
	enc_put_byte(e, low6)
}

enc_write_header :: proc "contextless" (e: ^SmileEncoder) {
	flags := SMILE_VERSION_0
	if e.share_names  { flags |= SMILE_FLAG_SHARED_NAMES }
	if e.share_values { flags |= SMILE_FLAG_SHARED_VALUES }
	if e.raw_binary   { flags |= SMILE_FLAG_RAW_BINARY }
	enc_put_byte(e, SMILE_HEADER_0)
	enc_put_byte(e, SMILE_HEADER_1)
	enc_put_byte(e, SMILE_HEADER_2)
	enc_put_byte(e, flags)
}

enc_start_object :: #force_inline proc "contextless" (e: ^SmileEncoder) { enc_put_byte(e, TOKEN_START_OBJECT) }
enc_end_object   :: #force_inline proc "contextless" (e: ^SmileEncoder) { enc_put_byte(e, TOKEN_END_OBJECT) }
enc_start_array  :: #force_inline proc "contextless" (e: ^SmileEncoder) { enc_put_byte(e, TOKEN_START_ARRAY) }
enc_end_array    :: #force_inline proc "contextless" (e: ^SmileEncoder) { enc_put_byte(e, TOKEN_END_ARRAY) }
enc_write_null   :: #force_inline proc "contextless" (e: ^SmileEncoder) { enc_put_byte(e, TOKEN_LITERAL_NULL) }
enc_write_bool   :: #force_inline proc "contextless" (e: ^SmileEncoder, b: bool) {
	enc_put_byte(e, b ? TOKEN_LITERAL_TRUE : TOKEN_LITERAL_FALSE)
}

enc_write_i64 :: proc "contextless" (e: ^SmileEncoder, v: i64) {
	if v >= -16 && v <= 15 {
		zz := zigzag_encode32(i32(v))
		enc_put_byte(e, TOKEN_PREFIX_SMALL_INT | u8(zz & 0x1F))
		return
	}
	if v >= -2147483648 && v <= 2147483647 {
		enc_put_byte(e, TOKEN_INT_32)
		enc_write_vint32(e, zigzag_encode32(i32(v)))
		return
	}
	enc_put_byte(e, TOKEN_INT_64)
	enc_write_vint64(e, zigzag_encode64(v))
}

enc_write_f64 :: proc "contextless" (e: ^SmileEncoder, f: f64) {
	enc_put_byte(e, TOKEN_FLOAT_64)
	bits := transmute(u64)f
	// 7-bit safe encoding: 10 bytes from MSB to LSB (byte 0 holds top 1 bit, bytes 1..9 hold 7 bits each)
	enc_put_byte(e, u8((bits >> 63) & 0x01))
	for shift := 56; shift >= 0; shift -= 7 {
		enc_put_byte(e, u8((bits >> u32(shift)) & 0x7F))
	}
}

enc_write_field_name :: proc "contextless" (e: ^SmileEncoder, name: []u8) {
	n := len(name)
	if n == 0 {
		enc_put_byte(e, KEY_EMPTY_STRING)
		return
	}
	if e.share_names {
		if slot, ok := table_find(&e.key_table, name); ok {
			if slot < SMILE_SHORT_SHARED_KEYS {
				enc_put_byte(e, KEY_PREFIX_SHORT_REF | u8(slot))
			} else {
				enc_put_byte(e, KEY_PREFIX_LONG_REF | u8((slot >> 8) & 0x03))
				enc_put_byte(e, u8(slot & 0xFF))
			}
			return
		}
	}
	ascii := is_pure_ascii(name)
	if ascii && n <= 64 {
		enc_put_byte(e, KEY_PREFIX_ASCII | u8(n - 1))
		enc_put_bytes(e, name)
	} else if !ascii && n >= 2 && n <= 57 {
		enc_put_byte(e, KEY_PREFIX_UNICODE | u8(n - 2))
		enc_put_bytes(e, name)
	} else {
		enc_put_byte(e, KEY_LONG_UNICODE)
		enc_put_bytes(e, name)
		enc_put_byte(e, TOKEN_STRING_END)
	}
	if e.share_names && n <= SMILE_MAX_STR_LEN {
		_ = table_add(&e.key_table, name)
	}
}

enc_write_string :: proc "contextless" (e: ^SmileEncoder, s: []u8) {
	n := len(s)
	if n == 0 {
		enc_put_byte(e, TOKEN_MISC_EMPTY_STRING)
		return
	}
	if e.share_values && n <= SMILE_MAX_STR_LEN {
		if slot, ok := table_find(&e.val_table, s); ok {
			if slot < SMILE_SHORT_SHARED_VALS {
				enc_put_byte(e, u8(slot + 1)) // 0x01..0x1F
			} else {
				enc_put_byte(e, TOKEN_PREFIX_SHARED_VAL_L | u8((slot >> 8) & 0x03))
				enc_put_byte(e, u8(slot & 0xFF))
			}
			return
		}
	}
	ascii := is_pure_ascii(s)
	if ascii {
		if n <= 32 {
			enc_put_byte(e, TOKEN_PREFIX_TINY_ASCII | u8(n - 1))
			enc_put_bytes(e, s)
		} else if n <= 64 {
			enc_put_byte(e, TOKEN_PREFIX_SMALL_ASCII | u8(n - 33))
			enc_put_bytes(e, s)
		} else {
			enc_put_byte(e, TOKEN_LONG_ASCII)
			enc_put_bytes(e, s)
			enc_put_byte(e, TOKEN_STRING_END)
		}
	} else {
		if n >= 2 && n <= 33 {
			enc_put_byte(e, TOKEN_PREFIX_TINY_UNICODE | u8(n - 2))
			enc_put_bytes(e, s)
		} else if n >= 34 && n <= 65 {
			enc_put_byte(e, TOKEN_PREFIX_SMALL_UNICODE | u8(n - 34))
			enc_put_bytes(e, s)
		} else {
			enc_put_byte(e, TOKEN_LONG_UNICODE)
			enc_put_bytes(e, s)
			enc_put_byte(e, TOKEN_STRING_END)
		}
	}
	if e.share_values && n <= SMILE_MAX_STR_LEN {
		_ = table_add(&e.val_table, s)
	}
}

enc_write_binary :: proc "contextless" (e: ^SmileEncoder, data: []u8) {
	if e.raw_binary {
		enc_put_byte(e, TOKEN_RAW_BINARY)
		enc_write_vint32(e, u32(len(data)))
		enc_put_bytes(e, data)
		return
	}
	// 7-bit packed binary fallback
	enc_put_byte(e, TOKEN_BINARY_7BIT)
	enc_write_vint32(e, u32(len(data)))
	i := 0
	for i + 7 <= len(data) {
		b0, b1, b2, b3, b4, b5, b6 := data[i], data[i+1], data[i+2], data[i+3], data[i+4], data[i+5], data[i+6]
		enc_put_byte(e, (b0 >> 1) & 0x7F)
		enc_put_byte(e, ((b0 & 1) << 6) | (b1 >> 2))
		enc_put_byte(e, ((b1 & 3) << 5) | (b2 >> 3))
		enc_put_byte(e, ((b2 & 7) << 4) | (b3 >> 4))
		enc_put_byte(e, ((b3 & 15) << 3) | (b4 >> 5))
		enc_put_byte(e, ((b4 & 31) << 2) | (b5 >> 6))
		enc_put_byte(e, ((b5 & 63) << 1) | (b6 >> 7))
		enc_put_byte(e, b6 & 0x7F)
		i += 7
	}
	for i < len(data) {
		b := data[i]
		enc_put_byte(e, (b >> 1) & 0x7F)
		enc_put_byte(e, b & 0x01)
		i += 1
	}
}
