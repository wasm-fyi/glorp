package main

NUM_INSERT_P1 :: 11500
NUM_DELETE    :: 4000
NUM_INSERT_P2 :: 4200
NUM_NEG_PROBE :: 8000

g_keys_p1: [NUM_INSERT_P1]u64
g_keys_p2: [NUM_INSERT_P2]u64

fnv_mix :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

gen_keys :: proc "contextless" () {
	rng: u64 = 0x123456789ABCDEF1
	for i in 0 ..< NUM_INSERT_P1 {
		rng = mix64(rng + u64(i) * 0x9e3779b97f4a7c15)
		cls := i & 3
		if cls == 0 {
			// Sequential URL/doc IDs
			g_keys_p1[i] = 0x100000 + u64(i) * 13
		} else if cls == 1 {
			// Clustered tenant-prefixed keys
			g_keys_p1[i] = (u64(i & 31) << 48) | (rng & 0x0000FFFFFFFFFFFF)
		} else {
			g_keys_p1[i] = rng
		}
	}
	rng = 0xFEDCBA9876543217
	for i in 0 ..< NUM_INSERT_P2 {
		rng = mix64(rng ~ u64(i))
		g_keys_p2[i] = (rng | 0x8000000000000000) ~ (u64(i) << 12)
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	cuckoo_reset(0xCAFEBABE12345678)
	gen_keys()

	hash: u64 = 14695981039346656037
	inserted_p1: u64 = 0
	for i in 0 ..< NUM_INSERT_P1 {
		if cuckoo_insert(g_keys_p1[i]) {
			inserted_p1 += 1
		}
	}

	// Verify 100% recall on Phase 1 keys (zero false negatives)
	tp_p1: u64 = 0
	for i in 0 ..< NUM_INSERT_P1 {
		if cuckoo_contains(g_keys_p1[i]) {
			tp_p1 += 1
		}
	}
	if tp_p1 != inserted_p1 {
		return 0xDEAD0001
	}

	// Probe disjoint negative keys (distinct high bit / domain tag)
	fp_count: u64 = 0
	for i in 0 ..< NUM_NEG_PROBE {
		neg := mix64(0x7000000000000000 + u64(i) * 1000003) & 0x7FFFFFFFFFFFFFFF
		if cuckoo_contains(neg) {
			fp_count += 1
		}
	}

	// Dynamic deletion of first NUM_DELETE keys
	deleted: u64 = 0
	for i in 0 ..< NUM_DELETE {
		if cuckoo_delete(g_keys_p1[i]) {
			deleted += 1
		}
	}

	// Verify all surviving keys from [NUM_DELETE .. NUM_INSERT_P1) remain present
	surviving_tp: u64 = 0
	for i in NUM_DELETE ..< NUM_INSERT_P1 {
		if cuckoo_contains(g_keys_p1[i]) {
			surviving_tp += 1
		}
	}
	if surviving_tp != u64(NUM_INSERT_P1 - NUM_DELETE) {
		return 0xDEAD0002
	}

	// Phase 2 insertions (heavy Cuckoo kicks into partially vacated buckets)
	inserted_p2: u64 = 0
	for i in 0 ..< NUM_INSERT_P2 {
		if cuckoo_insert(g_keys_p2[i]) {
			inserted_p2 += 1
		}
	}

	// Verify all Phase 2 keys + surviving Phase 1 keys
	tp_p2: u64 = 0
	for i in 0 ..< NUM_INSERT_P2 {
		if cuckoo_contains(g_keys_p2[i]) {
			tp_p2 += 1
		}
	}
	if tp_p2 != inserted_p2 {
		return 0xDEAD0003
	}

	// Delete half of Phase 2 keys and re-verify remaining
	deleted_p2: u64 = 0
	for i := 0; i < NUM_INSERT_P2; i += 2 {
		if cuckoo_delete(g_keys_p2[i]) {
			deleted_p2 += 1
		}
	}
	odd_tp: u64 = 0
	for i := 1; i < NUM_INSERT_P2; i += 2 {
		if cuckoo_contains(g_keys_p2[i]) {
			odd_tp += 1
		}
	}
	if odd_tp != u64(NUM_INSERT_P2 / 2) {
		return 0xDEAD0004
	}

	hash = fnv_mix(hash, inserted_p1)
	hash = fnv_mix(hash, fp_count)
	hash = fnv_mix(hash, deleted)
	hash = fnv_mix(hash, inserted_p2)
	hash = fnv_mix(hash, deleted_p2)
	hash = fnv_mix(hash, u64(g_filter.count))
	hash = fnv_mix(hash, g_filter.total_kicks)
	hash = fnv_mix(hash, u64(g_filter.stash_count))
	hash = fnv_mix(hash, cuckoo_checksum_buckets_simd())
	return hash
}
