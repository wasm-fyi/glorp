package main

MAX_BITSTREAM_BYTES :: 32768

BitWriter :: struct {
	buf:       [MAX_BITSTREAM_BYTES]u8,
	byte_len:  u32,
	cur_byte:  u32,
	bit_count: u32,
}

BitReader :: struct {
	byte_pos:  u32,
	byte_len:  u32,
	cur_byte:  u32,
	bits_left: u32,
}

bit_writer_init :: proc "contextless" (w: ^BitWriter) {
	w.byte_len = 0
	w.cur_byte = 0
	w.bit_count = 0
}

bit_writer_put :: #force_inline proc "contextless" (w: ^BitWriter, b: u32) {
	w.cur_byte = (w.cur_byte << 1) | (b & 1)
	w.bit_count += 1
	if w.bit_count == 8 {
		if w.byte_len < MAX_BITSTREAM_BYTES {
			w.buf[w.byte_len] = u8(w.cur_byte & 0xFF)
			w.byte_len += 1
		}
		w.cur_byte = 0
		w.bit_count = 0
	}
}

bit_writer_flush :: proc "contextless" (w: ^BitWriter) -> u32 {
	if w.bit_count > 0 {
		w.cur_byte <<= (8 - w.bit_count)
		if w.byte_len < MAX_BITSTREAM_BYTES {
			w.buf[w.byte_len] = u8(w.cur_byte & 0xFF)
			w.byte_len += 1
		}
		w.cur_byte = 0
		w.bit_count = 0
	}
	return w.byte_len
}

bit_reader_init :: proc "contextless" (r: ^BitReader, byte_len: u32) {
	r.byte_pos = 0
	r.byte_len = byte_len
	r.cur_byte = 0
	r.bits_left = 0
}

bit_reader_get :: #force_inline proc "contextless" (r: ^BitReader, buf: []u8) -> u32 {
	if r.bits_left == 0 {
		if r.byte_pos < r.byte_len {
			r.cur_byte = u32(buf[r.byte_pos])
			r.byte_pos += 1
		} else {
			r.cur_byte = 0
		}
		r.bits_left = 8
	}
	r.bits_left -= 1
	return (r.cur_byte >> r.bits_left) & 1
}
