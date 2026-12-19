package main

g_mp: SmtMultiProof
g_proof: SmtProof

fnv1a64_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	for s := u32(0); s < 64; s += 8 {
		h ~= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

fnv1a64_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for b in data {
		h ~= u64(b)
		h *= 1099511628211
	}
	return h
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

verify_blake3_kat :: proc "contextless" () -> bool {
	// Official BLAKE3 test vectors: "" and "abc"
	exp_empty := [32]u8{
		0xaf, 0x13, 0x49, 0xb9, 0xf5, 0xf9, 0xa1, 0xa6,
		0xa0, 0x40, 0x4d, 0xea, 0x36, 0xdc, 0xc9, 0x49,
		0x9b, 0xcb, 0x25, 0xc9, 0xad, 0xc1, 0x12, 0xb7,
		0xcc, 0x9a, 0x93, 0xca, 0xe4, 0x1f, 0x32, 0x62,
	}
	exp_abc := [32]u8{
		0x64, 0x37, 0xb3, 0xac, 0x38, 0x46, 0x51, 0x33,
		0xff, 0xb6, 0x3b, 0x75, 0x27, 0x3a, 0x8d, 0xb5,
		0x48, 0xc5, 0x58, 0x46, 0x5d, 0x79, 0xdb, 0x03,
		0xfd, 0x35, 0x9c, 0x6c, 0xd5, 0xbd, 0x9d, 0x85,
	}

	empty_buf: [0]u8
	h_empty := blake3_hash(empty_buf[:])
	if !hash_eq(h_empty, exp_empty) {
		return false
	}

	abc_buf := [3]u8{'a', 'b', 'c'}
	h_abc := blake3_hash(abc_buf[:])
	if !hash_eq(h_abc, exp_abc) {
		return false
	}

	// Multi-chunk (>1024B) determinism sanity check
	var_big: [1500]u8
	for i := 0; i < 1500; i += 1 {
		var_big[i] = u8(i % 251)
	}
	h_big := blake3_hash(var_big[:])
	return !is_zero_hash(h_big)
}

@(export)
benchmark :: proc "c" () -> u64 {
	h := u64(14695981039346656037)
	rng := u64(0x534d5442330001)

	if !verify_blake3_kat() {
		return 0xDEAD0001
	}

	smt_init(&g_tree)
	empty_root := g_tree.root
	h = fnv1a64_bytes(h, empty_root[:])

	// Generate 24 deterministic 256-bit keys and values
	NUM_KEYS :: 24
	keys: [NUM_KEYS]Hash32
	vals: [NUM_KEYS]Hash32
	for i := 0; i < NUM_KEYS; i += 1 {
		var_seed: [16]u8
		for j := 0; j < 2; j += 1 {
			w := splitmix64(&rng)
			for b := 0; b < 8; b += 1 {
				var_seed[j * 8 + b] = u8(w >> u32(b * 8))
			}
		}
		keys[i] = blake3_hash(var_seed[:])
		var_seed[0] ~= 0xA5
		vals[i] = blake3_hash(var_seed[:])
	}

	// 1. Insert all keys into the 256-depth Sparse Merkle Tree
	for i := 0; i < NUM_KEYS; i += 1 {
		root := smt_update(&g_tree, keys[i], vals[i])
		h = fnv1a64_bytes(h, root[:])
	}

	// 2. Verify point lookups and individual compressed inclusion proofs
	for i := 0; i < NUM_KEYS; i += 1 {
		got_v, found := smt_get(&g_tree, keys[i])
		if !found || !hash_eq(got_v, vals[i]) {
			return 0xDEAD0002
		}
		pv, p_ok := smt_prove(&g_tree, keys[i], &g_proof)
		if !p_ok || !hash_eq(pv, vals[i]) {
			return 0xDEAD0003
		}
		if !smt_verify(&g_tree, g_tree.root, keys[i], vals[i], true, &g_proof) {
			return 0xDEAD0004
		}
	}

	// 3. Verify non-inclusion proof for an absent key
	absent_key := keys[0]
	absent_key[31] ~= 0xFF
	_, abs_found := smt_prove(&g_tree, absent_key, &g_proof)
	if abs_found || !smt_verify(&g_tree, g_tree.root, absent_key, Hash32{}, false, &g_proof) {
		return 0xDEAD0005
	}

	// 4. Build & verify compressed multi-proof across 12 keys (including 2 absent keys)
	query_keys: [12]Hash32
	for i := 0; i < 10; i += 1 {
		query_keys[i] = keys[i * 2]
	}
	query_keys[10] = absent_key
	absent_key2 := keys[5]
	absent_key2[0] ~= 0x01
	query_keys[11] = absent_key2

	sib_count := smt_build_multiproof(&g_tree, query_keys[:], &g_mp)
	mp_ok, used_sibs := smt_verify_multiproof(&g_tree, g_tree.root, &g_mp)
	if !mp_ok || int(used_sibs) != sib_count {
		return 0xDEAD0006
	}
	h = fnv1a64_u64(h, u64(used_sibs))

	// Tamper rejection check on multi-proof
	g_mp.vals[0][0] ~= 0x01
	tamper_ok, _ := smt_verify_multiproof(&g_tree, g_tree.root, &g_mp)
	if tamper_ok {
		return 0xDEAD0007
	}

	// 5. Update 4 keys and delete 4 keys, verifying root reverts when all deleted
	for i := 0; i < 4; i += 1 {
		vals[i][0] ~= 0x55
		smt_update(&g_tree, keys[i], vals[i])
	}
	for i := 0; i < NUM_KEYS; i += 1 {
		smt_update(&g_tree, keys[i], Hash32{})
	}
	if !hash_eq(g_tree.root, empty_root) {
		return 0xDEAD0008
	}

	return fnv1a64_bytes(h, g_tree.root[:])
}
