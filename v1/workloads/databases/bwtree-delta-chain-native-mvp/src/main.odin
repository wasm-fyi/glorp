package main

g_tree: BwTree

verify_kat :: proc "contextless" () -> u64 {
	bw_init(&g_tree)

	// 1. Insert 240 keys in pseudo-random order forcing multiple delta consolidations + multi-level splits
	for i := 0; i < 240; i += 1 {
		k := i64(((i * 73 + 19) % 240) * 10)
		bw_insert(&g_tree, k, u64(k) * 13 + 7)
	}

	if g_tree.stats.consolidations == 0 || g_tree.stats.splits == 0 {
		return 0xDEAD3001
	}

	// 2. Verify all 240 keys
	for i := 0; i < 240; i += 1 {
		k := i64(i * 10)
		v, ok := bw_lookup(&g_tree, k)
		if !ok || v != u64(k)*13+7 {
			return 0xDEAD3002
		}
	}

	// 3. Overwrite & delete subset via delta chains without immediate consolidation
	for i := 0; i < 40; i += 1 {
		k := i64(i * 30)
		bw_insert(&g_tree, k, u64(k) + 99999)
	}
	for i := 0; i < 30; i += 1 {
		k := i64(i * 60 + 10)
		bw_delete(&g_tree, k)
	}

	for i := 0; i < 30; i += 1 {
		k := i64(i * 60 + 10)
		_, ok := bw_lookup(&g_tree, k)
		if ok {
			return 0xDEAD3003
		}
	}

	// 4. Range scan sorted order verification
	cnt, _, ok := bw_range_scan(&g_tree, 0, 2400)
	if !ok || cnt != 210 {
		return 0xDEAD3004
	}
	return 0
}

run_bw_workload :: proc "contextless" () -> u64 {
	bw_init(&g_tree)
	h: u64 = 14695981039346656037
	rng: u64 = 0x55aa33cc991177ee

	// Phase 1: Bulk load 1800 keys with interleaved hotspots & splits
	for i := 0; i < 1800; i += 1 {
		perm := (i * 421 + 37) % 1800
		k := i64(perm * 17)
		v := splitmix64(&rng)
		bw_insert(&g_tree, k, v)
	}

	// Phase 2: Skewed hotspot updates + interleaved deletes triggering unconsolidated chains & consolidations
	for i := 0; i < 900; i += 1 {
		r := splitmix64(&rng)
		k := i64((int(r % 1800)) * 17)
		if (i & 3) == 0 {
			bw_delete(&g_tree, k)
		} else {
			bw_insert(&g_tree, k, r ~ u64(i))
		}
	}

	// Phase 3: Mixed point lookups across delta chains & consolidated base leaves
	hits: u32 = 0
	misses: u32 = 0
	for q := 0; q < 1600; q += 1 {
		k := i64(((q * 29 + 5) % 2100) * 17)
		v, ok := bw_lookup(&g_tree, k)
		if ok {
			hits += 1
			h = fnv1a64(h, v)
		} else {
			misses += 1
		}
	}

	// Phase 4: Range scans verifying sorted order across split boundaries
	for b := 0; b < 6; b += 1 {
		lo := i64(b * 4500)
		hi := lo + 5200
		cnt, sum, ok := bw_range_scan(&g_tree, lo, hi)
		if !ok {
			return 0xDEAD3005
		}
		h = fnv1a64(h, sum)
		h = fnv1a64(h, u64(cnt))
	}

	h = fnv1a64(h, simd_hash_keys_4(i32(hits), i32(misses), i32(g_tree.stats.consolidations), i32(g_tree.stats.splits)))
	h = fnv1a64(h, u64(g_tree.stats.cas_ops) | (u64(g_tree.stats.delta_inserts) << 32))
	h = fnv1a64(h, u64(g_tree.stats.delta_deletes) | (u64(g_tree.stats.simd_probes) << 32))
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := verify_kat()
	if err != 0 {
		return err
	}
	return run_bw_workload()
}
