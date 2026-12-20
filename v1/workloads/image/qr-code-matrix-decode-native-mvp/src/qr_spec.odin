package main

import "base:intrinsics"

QrMatrix :: struct {
	dim:  int,
	mods: [MAX_QR_DIM * MAX_QR_DIM]u8, // 1 = dark, 0 = light
	func: [MAX_QR_DIM * MAX_QR_DIM]u8, // 1 = function/reserved module
}

// Computes 15-bit BCH(15,5) format word masked with 0x5412.
// ec_level_bits: M = 0, L = 1, H = 2, Q = 3
encode_format_word :: proc "contextless" (ec_bits: u32, mask_id: u32) -> u32 {
	info := ((ec_bits & 3) << 3) | (mask_id & 7)
	d := info << 10
	for i := 4; i >= 0; i -= 1 {
		if (d & (1 << u32(i + 10))) != 0 {
			d ~= (0x537 << u32(i))
		}
	}
	return ((info << 10) | d) ~ 0x5412
}

// Nearest-Hamming-distance decoder for 15-bit format word.
decode_format_word :: proc "contextless" (raw15: u32) -> (ec_bits: u32, mask_id: u32, dist: u32) {
	best_dist: u32 = 99
	best_ec: u32 = 0
	best_mask: u32 = 0

	for ec: u32 = 0; ec < 4; ec += 1 {
		for m: u32 = 0; m < 8; m += 1 {
			cand := encode_format_word(ec, m)
			d := intrinsics.count_ones(raw15 ~ cand)
			if d < best_dist {
				best_dist = d
				best_ec = ec
				best_mask = m
			}
		}
	}
	return best_ec, best_mask, best_dist
}

qr_mask_cond :: proc "contextless" (mask_id: int, r, c: int) -> bool {
	switch mask_id {
	case 0: return ((r + c) & 1) == 0
	case 1: return (r & 1) == 0
	case 2: return (c % 3) == 0
	case 3: return ((r + c) % 3) == 0
	case 4: return (((r >> 1) + (c / 3)) & 1) == 0
	case 5: return ((r * c) & 1) + ((r * c) % 3) == 0
	case 6: return ((((r * c) & 1) + ((r * c) % 3)) & 1) == 0
	case 7: return ((((r + c) & 1) + ((r * c) % 3)) & 1) == 0
	}
	return false
}

set_func_mod :: proc "contextless" (q: ^QrMatrix, r, c: int, val: u8) {
	if r < 0 || r >= q.dim || c < 0 || c >= q.dim { return }
	q.mods[r * q.dim + c] = val
	q.func[r * q.dim + c] = 1
}

place_finder :: proc "contextless" (q: ^QrMatrix, r0, c0: int) {
	for dr in -1..=7 {
		for dc in -1..=7 {
			r := r0 + dr
			c := c0 + dc
			if r < 0 || r >= q.dim || c < 0 || c >= q.dim { continue }
			val: u8 = 0
			if dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6 {
				if dr == 0 || dr == 6 || dc == 0 || dc == 6 || (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4) {
					val = 1
				}
			}
			set_func_mod(q, r, c, val)
		}
	}
}

place_alignment :: proc "contextless" (q: ^QrMatrix, cr, cc: int) {
	for dr in -2..=2 {
		for dc in -2..=2 {
			val: u8 = (dr == -2 || dr == 2 || dc == -2 || dc == 2 || (dr == 0 && dc == 0)) ? 1 : 0
			set_func_mod(q, cr + dr, cc + dc, val)
		}
	}
}

init_qr_function_patterns :: proc "contextless" (q: ^QrMatrix, spec: QrVersionSpec) {
	q.dim = spec.dim
	n := spec.dim
	for i in 0..<(n * n) {
		q.mods[i] = 0
		q.func[i] = 0
	}

	// 3 Finders + separators
	place_finder(q, 0, 0)
	place_finder(q, 0, n - 7)
	place_finder(q, n - 7, 0)

	// Timing patterns (row 6 and col 6)
	for i in 8..<(n - 8) {
		val := u8((i & 1) == 0 ? 1 : 0)
		set_func_mod(q, 6, i, val)
		set_func_mod(q, i, 6, val)
	}

	// Alignment pattern (v2, v3)
	if spec.align_pos > 0 {
		place_alignment(q, spec.align_pos, spec.align_pos)
	}

	// Reserve format info areas + dark module
	for i in 0..=8 {
		if i != 6 {
			set_func_mod(q, 8, i, 0)
			set_func_mod(q, i, 8, 0)
		}
	}
	for i in 0..<8 {
		set_func_mod(q, 8, n - 1 - i, 0)
		if i < 7 {
			set_func_mod(q, n - 1 - i, 8, 0)
		}
	}
	set_func_mod(q, n - 8, 8, 1) // dark module
}

write_format_modules :: proc "contextless" (q: ^QrMatrix, fmt_word: u32) {
	n := q.dim
	// Top-left copy (bit 14 at (8,0) .. bit 0 at (0,8))
	tl_coords := [15][2]int{
		{8,0}, {8,1}, {8,2}, {8,3}, {8,4}, {8,5}, {8,7}, {8,8},
		{7,8}, {5,8}, {4,8}, {3,8}, {2,8}, {1,8}, {0,8},
	}
	for b in 0..<15 {
		bit := u8((fmt_word >> u32(14 - b)) & 1)
		set_func_mod(q, tl_coords[b][0], tl_coords[b][1], bit)
	}

	// Split copy (bit 14 at (n-1,8) .. bit 8 at (n-7,8), bit 7 at (8,n-8) .. bit 0 at (8,n-1))
	for b in 0..<7 {
		bit := u8((fmt_word >> u32(14 - b)) & 1)
		set_func_mod(q, n - 1 - b, 8, bit)
	}
	for b in 7..<15 {
		bit := u8((fmt_word >> u32(14 - b)) & 1)
		set_func_mod(q, 8, n - 15 + b, bit)
	}
	set_func_mod(q, n - 8, 8, 1)
}

read_format_words :: proc "contextless" (q: ^QrMatrix) -> (u32, u32) {
	n := q.dim
	tl_coords := [15][2]int{
		{8,0}, {8,1}, {8,2}, {8,3}, {8,4}, {8,5}, {8,7}, {8,8},
		{7,8}, {5,8}, {4,8}, {3,8}, {2,8}, {1,8}, {0,8},
	}
	w1: u32 = 0
	for b in 0..<15 {
		bit := u32(q.mods[tl_coords[b][0] * n + tl_coords[b][1]] & 1)
		w1 = (w1 << 1) | bit
	}

	w2: u32 = 0
	for b in 0..<7 {
		bit := u32(q.mods[(n - 1 - b) * n + 8] & 1)
		w2 = (w2 << 1) | bit
	}
	for b in 7..<15 {
		bit := u32(q.mods[8 * n + (n - 15 + b)] & 1)
		w2 = (w2 << 1) | bit
	}
	return w1, w2
}

// Writes codewords along standard QR zig-zag column pairs and applies mask_id.
place_data_and_mask :: proc "contextless" (q: ^QrMatrix, cw: []u8, mask_id: int) {
	n := q.dim
	bit_idx := 0
	total_bits := len(cw) * 8
	upward := true

	c := n - 1
	for c > 0 {
		if c == 6 { c -= 1 } // skip vertical timing column
		for step in 0..<n {
			r := upward ? (n - 1 - step) : step
			for dx in 0..<2 {
				col := c - dx
				if q.func[r * n + col] == 0 {
					b: u8 = 0
					if bit_idx < total_bits {
						byte_i := bit_idx >> 3
						bit_in_byte := 7 - (bit_idx & 7)
						b = (cw[byte_i] >> u32(bit_in_byte)) & 1
						bit_idx += 1
					}
					if qr_mask_cond(mask_id, r, col) {
						b ~= 1
					}
					q.mods[r * n + col] = b
				}
			}
		}
		upward = !upward
		c -= 2
	}
}

// Extracts codewords from a sampled QrMatrix using mask_id.
extract_codewords_unmasked :: proc "contextless" (q: ^QrMatrix, mask_id: int, out_cw: []u8) {
	n := q.dim
	for i in 0..<len(out_cw) { out_cw[i] = 0 }

	bit_idx := 0
	total_bits := len(out_cw) * 8
	upward := true

	c := n - 1
	for c > 0 {
		if c == 6 { c -= 1 }
		for step in 0..<n {
			r := upward ? (n - 1 - step) : step
			for dx in 0..<2 {
				col := c - dx
				if q.func[r * n + col] == 0 {
					b := q.mods[r * n + col] & 1
					if qr_mask_cond(mask_id, r, col) {
						b ~= 1
					}
					if bit_idx < total_bits {
						byte_i := bit_idx >> 3
						bit_in_byte := 7 - (bit_idx & 7)
						out_cw[byte_i] |= (b << u32(bit_in_byte))
						bit_idx += 1
					}
				}
			}
		}
		upward = !upward
		c -= 2
	}
}

// Encodes ASCII byte payload into QR Byte-mode data codewords + RS parity + best mask.
encode_qr_matrix :: proc "contextless" (
	gf: ^GF256,
	spec: QrVersionSpec,
	payload: []u8,
	q: ^QrMatrix,
) {
	data_cw: [64]u8
	for i in 0..<spec.data_cw { data_cw[i] = 0 }

	// Byte-mode bitstream: 4-bit mode (0100), 8-bit count, payload bytes, terminator, pad bytes
	bit_pos := 0
	push_bits :: proc "contextless" (buf: []u8, pos: ^int, val: u32, nbits: int) {
		for k := nbits - 1; k >= 0; k -= 1 {
			bit := u8((val >> u32(k)) & 1)
			idx := pos^
			buf[idx >> 3] |= (bit << u32(7 - (idx & 7)))
			pos^ += 1
		}
	}

	push_bits(data_cw[:spec.data_cw], &bit_pos, 0b0100, 4)
	push_bits(data_cw[:spec.data_cw], &bit_pos, u32(len(payload)), 8)
	for b in payload {
		push_bits(data_cw[:spec.data_cw], &bit_pos, u32(b), 8)
	}
	// Up to 4-bit terminator
	rem := spec.data_cw * 8 - bit_pos
	term := rem < 4 ? rem : 4
	push_bits(data_cw[:spec.data_cw], &bit_pos, 0, term)
	for (bit_pos & 7) != 0 {
		push_bits(data_cw[:spec.data_cw], &bit_pos, 0, 1)
	}
	pad_idx := 0
	for (bit_pos >> 3) < spec.data_cw {
		data_cw[bit_pos >> 3] = (pad_idx & 1) == 0 ? 0xEC : 0x11
		bit_pos += 8
		pad_idx += 1
	}

	full_cw: [80]u8
	rs_encode_block(gf, data_cw[:spec.data_cw], spec.ec_cw, full_cw[:spec.total_cw])

	// Pick mask pattern with minimum dark/light imbalance penalty
	best_mask := 0
	best_pen := 999999
	init_qr_function_patterns(q, spec)
	for m in 0..<8 {
		write_format_modules(q, encode_format_word(0, u32(m)))
		place_data_and_mask(q, full_cw[:spec.total_cw], m)
		dark := 0
		n := q.dim
		for i in 0..<(n * n) {
			dark += int(q.mods[i])
		}
		pen := dark * 2 - n * n
		if pen < 0 { pen = -pen }
		if pen < best_pen {
			best_pen = pen
			best_mask = m
		}
	}

	write_format_modules(q, encode_format_word(0, u32(best_mask)))
	place_data_and_mask(q, full_cw[:spec.total_cw], best_mask)
}

// Parses Byte-mode payload from RS-corrected data codewords.
decode_byte_mode_payload :: proc "contextless" (data_cw: []u8, out_buf: []u8) -> (int, bool) {
	total_bits := len(data_cw) * 8
	if total_bits < 12 { return 0, false }

	read_bits :: proc "contextless" (buf: []u8, pos: ^int, nbits: int) -> u32 {
		val: u32 = 0
		for _ in 0..<nbits {
			idx := pos^
			bit := u32((buf[idx >> 3] >> u32(7 - (idx & 7))) & 1)
			val = (val << 1) | bit
			pos^ += 1
		}
		return val
	}

	pos := 0
	mode := read_bits(data_cw, &pos, 4)
	if mode != 0b0100 { return 0, false }
	count := int(read_bits(data_cw, &pos, 8))
	if count <= 0 || count > len(out_buf) || pos + count * 8 > total_bits {
		return 0, false
	}
	for i in 0..<count {
		out_buf[i] = u8(read_bits(data_cw, &pos, 8))
	}
	return count, true
}
