package main

MAX_BLOCK :: 4096
MAX_COMP  :: 8192

g_codec:   Sfe_Codec
g_raw:     [MAX_BLOCK]u8
g_comp:    [MAX_COMP]u8
g_decoded: [MAX_BLOCK]u8

mix64 :: proc "contextless" (h_in: u64, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

next_rng :: proc "contextless" (s: ^u32) -> u32 {
	x := s^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	s^ = x
	return x
}

fill_corpus :: proc "contextless" (kind: int, dst: []u8) -> int {
	rng := u32(0x5A17C0DE) ~ (u32(kind + 1) * 0x9E3779B9)
	n := len(dst)
	switch kind {
	case 0:
		// Skewed Huffman/SFE test distribution (geometric decay over 12 symbols)
		for i in 0 ..< n {
			r := next_rng(&rng)
			if (r & 1) == 0 {
				dst[i] = 'e'
			} else if (r & 3) == 1 {
				dst[i] = 't'
			} else if (r & 7) == 3 {
				dst[i] = 'a'
			} else if (r & 15) == 7 {
				dst[i] = 'o'
			} else {
				dst[i] = 'i' + u8((r >> 4) & 7)
			}
		}
	case 1:
		// Structured telemetry ASCII tags
		pos := 0
		for row := 0; pos + 20 <= n; row += 1 {
			r := next_rng(&rng)
			dst[pos + 0] = 'I'
			dst[pos + 1] = 'D'
			dst[pos + 2] = ':'
			dst[pos + 3] = '0' + u8((row >> 4) & 7)
			dst[pos + 4] = '0' + u8(row & 7)
			dst[pos + 5] = ','
			dst[pos + 6] = 'V'
			dst[pos + 7] = '='
			dst[pos + 8] = '0' + u8((r >> 3) % 10)
			dst[pos + 9] = '0' + u8((r >> 7) % 10)
			dst[pos + 10] = ';'
			dst[pos + 11] = '\n'
			pos += 12
		}
		return pos
	case 2:
		// Bimodal sensor packet bytes with rare outliers
		for i in 0 ..< n {
			r := next_rng(&rng)
			if (r % 23) == 0 {
				dst[i] = u8(128 + (r & 63))
			} else {
				dst[i] = u8(r & 3)
			}
		}
	case:
		// Full-alphabet Zipf-like byte distribution
		for i in 0 ..< n {
			r := next_rng(&rng)
			b := u8((r & 15) * (r & 15) >> 0)
			if (r & 31) == 0 {
				b = u8((r >> 16) & 255)
			}
			dst[i] = b
		}
	}
	return n
}

@(export)
benchmark :: proc "c" () -> u64 {
	digest: u64 = 0xcbf29ce484222325

	for kind in 0 ..< 4 {
		raw_len := fill_corpus(kind, g_raw[:])
		if !sfe_build(&g_codec, g_raw[:raw_len]) {
			return 0xDEAD000100000000 | u64(kind)
		}

		comp_bytes, total_bits := sfe_encode(&g_codec, g_raw[:raw_len], g_comp[:])
		if comp_bytes <= 0 || comp_bytes >= raw_len {
			return 0xDEAD000200000000 | (u64(kind) << 16) | u64(comp_bytes)
		}

		digest = mix64(digest, u64(raw_len))
		digest = mix64(digest, u64(comp_bytes))
		digest = mix64(digest, total_bits)
		digest = mix64(digest, u64(g_codec.num_active))
		digest = mix64(digest, u64(g_codec.trie_len))
		digest = mix64(digest, g_codec.kraft_num)

		for i in 0 ..< g_codec.num_active {
			e := g_codec.table[i]
			digest = mix64(digest, (u64(e.sym) << 40) | (u64(e.len) << 32) | u64(e.code))
		}
		for i in 0 ..< comp_bytes {
			digest = mix64(digest, u64(g_comp[i]))
		}

		if !sfe_decode(&g_codec, g_comp[:comp_bytes], g_decoded[:], raw_len) {
			return 0xDEAD000300000000 | u64(kind)
		}

		for i in 0 ..< raw_len {
			if g_decoded[i] != g_raw[i] {
				return 0xDEAD000400000000 | (u64(kind) << 24) | u64(i)
			}
			digest = mix64(digest, u64(g_decoded[i]))
		}
	}

	return digest
}
