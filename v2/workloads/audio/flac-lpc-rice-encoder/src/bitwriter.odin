package main

BITBUF_CAP :: 131072

BitWriter :: struct {
	buf:       [BITBUF_CAP]u8,
	byte_pos:  int,
	bit_cache: u64,
	bit_count: u32,
}

bw_reset :: proc "contextless" (bw: ^BitWriter) {
	bw.byte_pos = 0
	bw.bit_cache = 0
	bw.bit_count = 0
}

bw_write_bits :: #force_inline proc "contextless" (bw: ^BitWriter, val: u64, bits: u32) {
	if bits == 0 {
		return
	}
	mask := u64(1) << bits - 1 if bits < 64 else ~u64(0)
	v := val & mask
	bw.bit_cache = (bw.bit_cache << bits) | v
	bw.bit_count += bits
	for bw.bit_count >= 8 {
		bw.bit_count -= 8
		if bw.byte_pos < BITBUF_CAP {
			bw.buf[bw.byte_pos] = u8((bw.bit_cache >> bw.bit_count) & 0xFF)
			bw.byte_pos += 1
		}
	}
}

bw_write_signed :: #force_inline proc "contextless" (bw: ^BitWriter, val: i32, bits: u32) {
	bw_write_bits(bw, u64(u32(val)), bits)
}

bw_write_rice :: #force_inline proc "contextless" (bw: ^BitWriter, residual: i32, k: u32) {
	// Zig-zag map signed residual to unsigned: 0, -1, 1, -2, 2...
	u := u32(residual << 1) if residual >= 0 else u32((-residual << 1) - 1)
	q := u >> k
	rem := u & ((u32(1) << k) - 1)

	// Write q zero bits followed by 1 stop bit
	rem_zeros := q
	for rem_zeros >= 32 {
		bw_write_bits(bw, 0, 32)
		rem_zeros -= 32
	}
	if rem_zeros > 0 {
		bw_write_bits(bw, 0, rem_zeros)
	}
	bw_write_bits(bw, 1, 1)
	if k > 0 {
		bw_write_bits(bw, u64(rem), k)
	}
}

bw_write_utf8_u32 :: proc "contextless" (bw: ^BitWriter, v: u32) {
	if v < 0x80 {
		bw_write_bits(bw, u64(v), 8)
	} else if v < 0x800 {
		bw_write_bits(bw, u64(0xC0 | (v >> 6)), 8)
		bw_write_bits(bw, u64(0x80 | (v & 0x3F)), 8)
	} else if v < 0x10000 {
		bw_write_bits(bw, u64(0xE0 | (v >> 12)), 8)
		bw_write_bits(bw, u64(0x80 | ((v >> 6) & 0x3F)), 8)
		bw_write_bits(bw, u64(0x80 | (v & 0x3F)), 8)
	} else {
		bw_write_bits(bw, u64(0xF0 | (v >> 18)), 8)
		bw_write_bits(bw, u64(0x80 | ((v >> 12) & 0x3F)), 8)
		bw_write_bits(bw, u64(0x80 | ((v >> 6) & 0x3F)), 8)
		bw_write_bits(bw, u64(0x80 | (v & 0x3F)), 8)
	}
}

bw_align_byte :: proc "contextless" (bw: ^BitWriter) {
	if bw.bit_count > 0 {
		pad := 8 - bw.bit_count
		bw_write_bits(bw, 0, pad)
	}
}

// FLAC CRC-8 (polynomial 0x07)
crc8_compute :: proc "contextless" (data: []u8) -> u8 {
	crc: u8 = 0
	for i := 0; i < len(data); i += 1 {
		crc ~= data[i]
		for b := 0; b < 8; b += 1 {
			if (crc & 0x80) != 0 {
				crc = (crc << 1) ~ 0x07
			} else {
				crc <<= 1
			}
		}
	}
	return crc
}

// FLAC CRC-16 (polynomial 0x8005)
crc16_compute :: proc "contextless" (data: []u8) -> u16 {
	crc: u16 = 0
	for i := 0; i < len(data); i += 1 {
		crc ~= u16(data[i]) << 8
		for b := 0; b < 8; b += 1 {
			if (crc & 0x8000) != 0 {
				crc = (crc << 1) ~ 0x8005
			} else {
				crc <<= 1
			}
		}
	}
	return crc
}

BitReader :: struct {
	data:      []u8,
	byte_pos:  int,
	bit_cache: u64,
	bit_count: u32,
}

br_init :: proc "contextless" (data: []u8, start_byte: int) -> BitReader {
	return BitReader{
		data = data,
		byte_pos = start_byte,
		bit_cache = 0,
		bit_count = 0,
	}
}

br_read_bits :: #force_inline proc "contextless" (br: ^BitReader, bits: u32) -> u64 {
	if bits == 0 {
		return 0
	}
	for br.bit_count < bits {
		b: u64 = 0
		if br.byte_pos < len(br.data) {
			b = u64(br.data[br.byte_pos])
			br.byte_pos += 1
		}
		br.bit_cache = (br.bit_cache << 8) | b
		br.bit_count += 8
	}
	br.bit_count -= bits
	mask := (u64(1) << bits) - 1 if bits < 64 else ~u64(0)
	return (br.bit_cache >> br.bit_count) & mask
}

br_read_signed :: #force_inline proc "contextless" (br: ^BitReader, bits: u32) -> i32 {
	raw := br_read_bits(br, bits)
	shift := 32 - bits
	return i32(u32(raw) << shift) >> shift
}

br_read_rice :: #force_inline proc "contextless" (br: ^BitReader, k: u32) -> i32 {
	q: u32 = 0
	for {
		bit := br_read_bits(br, 1)
		if bit != 0 {
			break
		}
		q += 1
	}
	rem := u32(br_read_bits(br, k))
	u := (q << k) | rem
	if (u & 1) != 0 {
		return -i32((u >> 1) + 1)
	}
	return i32(u >> 1)
}

br_read_utf8_u32 :: proc "contextless" (br: ^BitReader) -> u32 {
	b0 := u32(br_read_bits(br, 8))
	if (b0 & 0x80) == 0 {
		return b0
	}
	if (b0 & 0xE0) == 0xC0 {
		b1 := u32(br_read_bits(br, 8)) & 0x3F
		return ((b0 & 0x1F) << 6) | b1
	}
	if (b0 & 0xF0) == 0xE0 {
		b1 := u32(br_read_bits(br, 8)) & 0x3F
		b2 := u32(br_read_bits(br, 8)) & 0x3F
		return ((b0 & 0x0F) << 12) | (b1 << 6) | b2
	}
	b1 := u32(br_read_bits(br, 8)) & 0x3F
	b2 := u32(br_read_bits(br, 8)) & 0x3F
	b3 := u32(br_read_bits(br, 8)) & 0x3F
	return ((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3
}

br_align_byte :: proc "contextless" (br: ^BitReader) {
	drop := br.bit_count & 7
	if drop > 0 {
		br.bit_count -= drop
	}
}
