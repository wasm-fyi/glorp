package csv_simd

import "base:intrinsics"
import "core:simd"

MAX_CSV_BYTES  :: 65536
MAX_FIELD_ENDS :: 16384
MAX_ROWS       :: 4096

FIELD_IS_ROW_END : u16 : 0x8000
FIELD_OFF_MASK   : u16 : 0x7FFF

// Packed boundary record: offset in lower 15 bits (up to 32767? No, let's keep full u16 offsets + row_end bitset/flags)
// Wait: to support up to 65535 bytes cleanly with 16-bit offsets, store u16 end_offset and separate row_start_field indices!
CsvIndex :: struct {
	field_starts: [MAX_FIELD_ENDS]u16,
	field_ends:   [MAX_FIELD_ENDS]u16,
	field_count:  u32,
	row_first_field: [MAX_ROWS]u32,
	row_field_count: [MAX_ROWS]u16,
	row_count:    u32,
	quote_blocks: u32,
}

g_index: CsvIndex

prefix_xor16 :: proc "contextless" (quote_mask: u32, prev_parity: u32) -> (u32, u32) {
	x := quote_mask & 0xFFFF
	x ~= (x << 1)
	x ~= (x << 2)
	x ~= (x << 4)
	x ~= (x << 8)
	x &= 0xFFFF
	if prev_parity != 0 {
		x ~= 0xFFFF
	}
	next_parity := (x >> 15) & 1
	return x, next_parity
}

// Stage 1: Compute quote-parity XOR mask via SIMD128 and emit 16-bit field boundary offsets.
// Returns 0 on success, -1 on unclosed quote, -2 on overflow.
stage1_index_csv :: proc "contextless" (data: []u8) -> i32 {
	idx := &g_index
	idx.field_count = 0
	idx.row_count = 0
	idx.quote_blocks = 0

	n := len(data)
	if n == 0 {
		return 0
	}
	if n > 65535 {
		return -2
	}

	v_quote := #simd[16]u8{'"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"'}
	v_comma := #simd[16]u8{',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ','}
	v_lf    := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
	v_cr    := #simd[16]u8{'\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r'}

	parity: u32 = 0
	field_start: u32 = 0
	row_first: u32 = 0
	row_fields: u32 = 0

	i := 0
	for i + 16 <= n {
		chunk := intrinsics.unaligned_load((^#simd[16]u8)(&data[i]))
		q_mask := u32(transmute(u16)simd.extract_msbs(simd.lanes_eq(chunk, v_quote)))
		c_mask := u32(transmute(u16)simd.extract_msbs(simd.lanes_eq(chunk, v_comma)))
		lf_mask := u32(transmute(u16)simd.extract_msbs(simd.lanes_eq(chunk, v_lf)))
		_ = u32(transmute(u16)simd.extract_msbs(simd.lanes_eq(chunk, v_cr)))

		in_quote: u32
		in_quote, parity = prefix_xor16(q_mask, parity)
		if q_mask != 0 {
			idx.quote_blocks += 1
		}

		unquoted := (~in_quote) & 0xFFFF
		seps := (c_mask | lf_mask) & unquoted

		for seps != 0 {
			bit := u32(intrinsics.count_trailing_zeros(seps))
			seps &= seps - 1
			pos := u32(i) + bit

			if idx.field_count >= MAX_FIELD_ENDS {
				return -2
			}
			f_end := pos
			if data[pos] == '\n' && f_end > field_start && data[f_end - 1] == '\r' {
				f_end -= 1
			}
			idx.field_starts[idx.field_count] = u16(field_start)
			idx.field_ends[idx.field_count] = u16(f_end)
			idx.field_count += 1
			row_fields += 1

			if data[pos] == '\n' {
				if idx.row_count >= MAX_ROWS {
					return -2
				}
				idx.row_first_field[idx.row_count] = row_first
				idx.row_field_count[idx.row_count] = u16(row_fields)
				idx.row_count += 1
				row_first = idx.field_count
				row_fields = 0
			}
			field_start = pos + 1
		}
		i += 16
	}

	// Scalar tail for final < 16 bytes
	for i < n {
		b := data[i]
		if b == '"' {
			parity ~= 1
		} else if parity == 0 && (b == ',' || b == '\n') {
			if idx.field_count >= MAX_FIELD_ENDS {
				return -2
			}
			f_end := u32(i)
			if b == '\n' && f_end > field_start && data[f_end - 1] == '\r' {
				f_end -= 1
			}
			idx.field_starts[idx.field_count] = u16(field_start)
			idx.field_ends[idx.field_count] = u16(f_end)
			idx.field_count += 1
			row_fields += 1

			if b == '\n' {
				if idx.row_count >= MAX_ROWS {
					return -2
				}
				idx.row_first_field[idx.row_count] = row_first
				idx.row_field_count[idx.row_count] = u16(row_fields)
				idx.row_count += 1
				row_first = idx.field_count
				row_fields = 0
			}
			field_start = u32(i) + 1
		}
		i += 1
	}

	if parity != 0 {
		return -1
	}

	// Handle trailing field/row without trailing newline
	if field_start < u32(n) || row_fields > 0 {
		if idx.field_count >= MAX_FIELD_ENDS || idx.row_count >= MAX_ROWS {
			return -2
		}
		f_end := u32(n)
		if f_end > field_start && data[f_end - 1] == '\r' {
			f_end -= 1
		}
		idx.field_starts[idx.field_count] = u16(field_start)
		idx.field_ends[idx.field_count] = u16(f_end)
		idx.field_count += 1
		row_fields += 1

		idx.row_first_field[idx.row_count] = row_first
		idx.row_field_count[idx.row_count] = u16(row_fields)
		idx.row_count += 1
	}

	return 0
}
