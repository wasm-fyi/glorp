package patricia

import "core:simd"

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	for s := u32(0); s < 64; s += 8 {
		res ~= (v >> s) & 0xFF
		res *= 1099511628211
	}
	return res
}

simd_key_hash :: proc "contextless" (key: []u8) -> u64 {
	var_acc := #simd[4]u32{0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f}
	var_mul := #simd[4]u32{0x45d9f3b, 0x45d9f3b, 0x45d9f3b, 0x45d9f3b}
	for i := 0; i < len(key); i += 4 {
		b0 := u32(key[i])
		b1 := u32(key[i + 1]) if i + 1 < len(key) else 0
		b2 := u32(key[i + 2]) if i + 2 < len(key) else 0
		b3 := u32(key[i + 3]) if i + 3 < len(key) else 0
		v := #simd[4]u32{b0, b1, b2, b3}
		var_acc = (var_acc ~ v) * var_mul
	}
	lo := u64(simd.extract(var_acc, 0)) | (u64(simd.extract(var_acc, 1)) << 32)
	hi := u64(simd.extract(var_acc, 2)) | (u64(simd.extract(var_acc, 3)) << 32)
	return lo ~ (hi * 0x9e3779b97f4a7c15)
}

build_db_key :: proc "contextless" (buf: []u8, kind: u32, idx: u32, rng: ^u64) -> int {
	r := splitmix64(rng)
	if kind == 0 {
		// Hierarchical tenant/table/shard/row composite key with embedded NULs
		tenant := u8((idx >> 6) & 0x0F)
		table := u8((idx >> 3) & 0x07)
		shard := u8(idx & 0x07)
		buf[0] = 'd'
		buf[1] = 'b'
		buf[2] = 0x00 // embedded NUL!
		buf[3] = tenant
		buf[4] = table
		buf[5] = 0x00
		buf[6] = shard
		buf[7] = u8((r >> 8) & 0xFF)
		buf[8] = u8((r >> 16) & 0xFF)
		buf[9] = u8((idx >> 8) & 0xFF)
		buf[10] = u8(idx & 0xFF)
		// Variable-length suffix to exercise strict prefix & len_split!
		extra := int(idx & 3)
		for k := 0; k < extra; k += 1 {
			buf[11 + k] = u8((r >> u32(24 + k * 8)) & 0xFF)
		}
		return 11 + extra
	} else if kind == 1 {
		// Long 36-byte shared-prefix binary key exercising multi-block SIMD128 comparisons
		for k := 0; k < 20; k += 1 {
			buf[k] = u8(0x41 + ((k + int(idx >> 7)) & 0x1F))
		}
		for k := 20; k < 34; k += 1 {
			buf[k] = u8((r >> u32((k & 7) * 8)) ~ u64(idx >> u32(k & 3)))
		}
		buf[34] = u8((idx >> 8) & 0xFF)
		buf[35] = u8(idx & 0xFF)
		return 36
	}
	// Short strict-prefix family: "pfx\x00<lo>" and longer extensions "pfx\x00<lo><hi>..."
	buf[0] = 'p'
	buf[1] = 'f'
	buf[2] = 'x'
	buf[3] = 0x00
	buf[4] = u8(idx & 0xFF)
	if idx < 256 {
		return 5
	}
	buf[5] = u8((idx >> 8) & 0xFF)
	extra := int(idx & 3)
	for k := 0; k < extra; k += 1 {
		buf[6 + k] = u8((r >> u32(k * 8)) & 0x03)
	}
	return 6 + extra
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	arena_reset(&g_arena)
	rng := u64(0x123456789abcdef0)
	key_tmp: [MAX_KEY_LEN]u8
	saved_keys: [256][MAX_KEY_LEN]u8
	saved_lens: [256]u16
	saved_vals: [256]u64

	NUM_KEYS :: 3072
	for i := u32(0); i < NUM_KEYS; i += 1 {
		kind := i % 3
		klen := build_db_key(key_tmp[:], kind, i, &rng)
		val := splitmix64(&rng)
		if !trie_insert(&g_arena, key_tmp[:klen], val) {
			return 0xDEAD0001
		}
		if i < 256 {
			for b := 0; b < klen; b += 1 {
				saved_keys[i][b] = key_tmp[b]
			}
			saved_lens[i] = u16(klen)
			saved_vals[i] = val
		}
	}

	// Verify point lookups and overwrite updates on first 256 keys
	for i := 0; i < 256; i += 1 {
		kslice := saved_keys[i][:saved_lens[i]]
		got, ok := trie_get(&g_arena, kslice)
		if !ok || got != saved_vals[i] {
			return 0xDEAD0002
		}
		if (i & 3) == 0 {
			new_v := saved_vals[i] ~ 0x5555555555555555
			if !trie_insert(&g_arena, kslice, new_v) {
				return 0xDEAD0003
			}
			saved_vals[i] = new_v
		}
	}

	// Delete every 8th saved key and verify removal while keeping others intact
	for i := 0; i < 256; i += 8 {
		kslice := saved_keys[i][:saved_lens[i]]
		if !trie_delete(&g_arena, kslice) {
			return 0xDEAD0004
		}
		_, still := trie_get(&g_arena, kslice)
		if still {
			return 0xDEAD0005
		}
	}
	for i := 0; i < 256; i += 1 {
		if (i & 7) == 0 {
			continue
		}
		kslice := saved_keys[i][:saved_lens[i]]
		got, ok := trie_get(&g_arena, kslice)
		if !ok || got != saved_vals[i] {
			return 0xDEAD0006
		}
	}

	// Full lexicographic range cursor scan verifying strict monotonic key order
	h := u64(0xcbf29ce484222325)
	cursor: RadixCursor
	min_key := [1]u8{0x00}
	ok_scan := cursor_seek_ge(&cursor, &g_arena, min_key[:0])
	prev_buf: [MAX_KEY_LEN]u8
	prev_len := 0
	has_prev := false
	scanned := u32(0)

	for ok_scan {
		k := leaf_key(&g_arena, cursor.leaf)
		lidx := u32(-cursor.leaf - 1)
		if g_arena.leaves[lidx].active == 0 {
			return 0xDEAD0007
		}
		if has_prev {
			if keys_compare(prev_buf[:prev_len], k) >= 0 {
				return 0xDEAD0008
			}
		}
		for b := 0; b < len(k); b += 1 {
			prev_buf[b] = k[b]
		}
		prev_len = len(k)
		has_prev = true
		scanned += 1
		h = fnv1a64(h, simd_key_hash(k) ~ g_arena.leaves[lidx].value)
		ok_scan = cursor_next(&cursor)
	}

	if scanned != g_arena.live_count {
		return 0xDEAD0009
	}

	// Prefix-skip range cursor queries for specific tenant/prefix bounds
	pfx_db := [4]u8{'d', 'b', 0x00, 0x03}
	pfx_count := u32(0)
	if cursor_seek_ge(&cursor, &g_arena, pfx_db[:]) {
		for cursor.valid {
			k := leaf_key(&g_arena, cursor.leaf)
			if !has_prefix(k, pfx_db[:]) {
				break
			}
			lidx := u32(-cursor.leaf - 1)
			pfx_count += 1
			h = fnv1a64(h, g_arena.leaves[lidx].value)
			if !cursor_next(&cursor) {
				break
			}
		}
	}

	pfx_str := [3]u8{'p', 'f', 'x'}
	pfx_str_count := u32(0)
	if cursor_seek_ge(&cursor, &g_arena, pfx_str[:]) {
		for cursor.valid {
			k := leaf_key(&g_arena, cursor.leaf)
			if !has_prefix(k, pfx_str[:]) {
				break
			}
			pfx_str_count += 1
			if !cursor_next(&cursor) {
				break
			}
		}
	}

	h = fnv1a64(h, u64(scanned))
	h = fnv1a64(h, u64(pfx_count))
	h = fnv1a64(h, u64(pfx_str_count))
	h = fnv1a64(h, u64(g_arena.num_nodes))
	return h
}
