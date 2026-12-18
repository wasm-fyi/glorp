package main

MAX_TRIE_NODES :: 4096

Symbol_Code :: struct {
	sym:     u8,
	len:     u8,
	code:    u32,
	freq:    u32,
	cum_low: u32,
}

Trie_Node :: struct {
	left:  i16,
	right: i16,
	sym:   i16,
}

Sfe_Codec :: struct {
	freqs:       [256]u32,
	table:       [256]Symbol_Code,
	code_by_sym: [256]Symbol_Code,
	trie:        [MAX_TRIE_NODES]Trie_Node,
	num_active:  int,
	trie_len:    int,
	kraft_num:   u64,
}

sfe_reset :: proc "contextless" (c: ^Sfe_Codec) {
	for i in 0 ..< 256 {
		c.freqs[i] = 0
		c.table[i] = Symbol_Code{}
		c.code_by_sym[i] = Symbol_Code{}
	}
	c.num_active = 0
	c.trie[0] = Trie_Node{left = -1, right = -1, sym = -1}
	c.trie_len = 1
	c.kraft_num = 0
}

sfe_build :: proc "contextless" (c: ^Sfe_Codec, src: []u8) -> bool {
	sfe_reset(c)
	n := u32(len(src))
	if n == 0 {
		return false
	}

	for b in src {
		c.freqs[b] += 1
	}

	// Collect active symbols
	active := 0
	for s in 0 ..< 256 {
		if c.freqs[s] > 0 {
			c.table[active] = Symbol_Code {
				sym  = u8(s),
				freq = c.freqs[s],
			}
			active += 1
		}
	}
	c.num_active = active

	// Sort CDF table by descending frequency, then ascending symbol
	for i in 1 ..< active {
		key := c.table[i]
		j := i - 1
		for j >= 0 && (c.table[j].freq < key.freq || (c.table[j].freq == key.freq && c.table[j].sym > key.sym)) {
			c.table[j + 1] = c.table[j]
			j -= 1
		}
		c.table[j + 1] = key
	}

	// Compute cumulative frequencies, midpoint probabilities, lengths, and codewords
	cum: u32 = 0
	for i in 0 ..< active {
		f := c.table[i].freq
		c.table[i].cum_low = cum

		// l(x) = ceil(log2(1 / p(x))) + 1 => smallest L >= 1 with f * 2^(L-1) >= n
		L: u8 = 1
		for (u64(f) << u64(L - 1)) < u64(n) && L < 24 {
			L += 1
		}

		// Midpoint F_bar = (2*cum + f) / (2*n), take top L fractional bits
		mid_num := u64(2)*u64(cum) + u64(f)
		cw := u32((mid_num << u64(L)) / (u64(2) * u64(n)))
		if L < 32 {
			cw &= (u32(1) << L) - 1
		}

		c.table[i].len = L
		c.table[i].code = cw
		c.code_by_sym[c.table[i].sym] = c.table[i]
		c.kraft_num += u64(1) << u64(24 - L)

		cum += f
	}

	// Kraft inequality check: sum(2^-L) <= 1
	if c.kraft_num > (u64(1) << 24) {
		return false
	}

	// Build prefix decoding trie and verify strict prefix-free invariant
	for i in 0 ..< active {
		entry := c.table[i]
		node := 0
		for bit_idx := int(entry.len) - 1; bit_idx >= 0; bit_idx -= 1 {
			if c.trie[node].sym >= 0 {
				// Another codeword is a strict prefix of this codeword
				return false
			}
			bit := (entry.code >> u32(bit_idx)) & 1
			next_idx: i16
			if bit == 0 {
				next_idx = c.trie[node].left
				if next_idx < 0 {
					if c.trie_len >= MAX_TRIE_NODES {
						return false
					}
					next_idx = i16(c.trie_len)
					c.trie[c.trie_len] = Trie_Node{left = -1, right = -1, sym = -1}
					c.trie_len += 1
					c.trie[node].left = next_idx
				}
			} else {
				next_idx = c.trie[node].right
				if next_idx < 0 {
					if c.trie_len >= MAX_TRIE_NODES {
						return false
					}
					next_idx = i16(c.trie_len)
					c.trie[c.trie_len] = Trie_Node{left = -1, right = -1, sym = -1}
					c.trie_len += 1
					c.trie[node].right = next_idx
				}
			}
			node = int(next_idx)
		}
		if c.trie[node].sym >= 0 || c.trie[node].left >= 0 || c.trie[node].right >= 0 {
			// Collision or this codeword is a prefix of an existing codeword
			return false
		}
		c.trie[node].sym = i16(entry.sym)
	}

	return true
}

sfe_encode :: proc "contextless" (c: ^Sfe_Codec, src: []u8, dst: []u8) -> (int, u64) {
	byte_pos := 0
	bit_buf: u8 = 0
	bit_cnt: u8 = 0
	total_bits: u64 = 0

	for b in src {
		sc := c.code_by_sym[b]
		L := int(sc.len)
		cw := sc.code
		total_bits += u64(L)
		for k := L - 1; k >= 0; k -= 1 {
			bit := u8((cw >> u32(k)) & 1)
			bit_buf = (bit_buf << 1) | bit
			bit_cnt += 1
			if bit_cnt == 8 {
				if byte_pos >= len(dst) {
					return -1, total_bits
				}
				dst[byte_pos] = bit_buf
				byte_pos += 1
				bit_buf = 0
				bit_cnt = 0
			}
		}
	}

	if bit_cnt > 0 {
		if byte_pos >= len(dst) {
			return -1, total_bits
		}
		dst[byte_pos] = bit_buf << (8 - bit_cnt)
		byte_pos += 1
	}

	return byte_pos, total_bits
}

sfe_decode :: proc "contextless" (c: ^Sfe_Codec, src: []u8, dst: []u8, out_len: int) -> bool {
	byte_pos := 0
	bit_idx := 7
	cur_byte: u8 = 0
	if len(src) > 0 {
		cur_byte = src[0]
	}

	for i in 0 ..< out_len {
		node := 0
		for c.trie[node].sym < 0 {
			if byte_pos >= len(src) {
				return false
			}
			bit := (cur_byte >> u8(bit_idx)) & 1
			bit_idx -= 1
			if bit_idx < 0 {
				bit_idx = 7
				byte_pos += 1
				if byte_pos < len(src) {
					cur_byte = src[byte_pos]
				}
			}
			if bit == 0 {
				node = int(c.trie[node].left)
			} else {
				node = int(c.trie[node].right)
			}
			if node < 0 {
				return false
			}
		}
		dst[i] = u8(c.trie[node].sym)
	}
	return true
}
