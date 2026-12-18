package main

import "base:intrinsics"

g_sl: SkipList
g_finger: SearchFinger
g_range_keys: [1024]i64
g_range_vals: [1024]u64
g_ref_keys: [2048]i64
g_ref_vals: [2048]u64
g_ref_alive: [2048]bool

fnv64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

ref_scan :: proc "contextless" (n: int, lo: i64, hi: i64, out_k: []i64, out_v: []u64) -> u32 {
	cnt: u32 = 0
	for i in 0 ..< n {
		if g_ref_alive[i] && g_ref_keys[i] >= lo && g_ref_keys[i] <= hi {
			if int(cnt) < len(out_k) {
				out_k[cnt] = g_ref_keys[i]
				out_v[cnt] = g_ref_vals[i]
				cnt += 1
			}
		}
	}
	// Insertion sort by key for reference comparison
	for i: u32 = 1; i < cnt; i += 1 {
		k := out_k[i]
		v := out_v[i]
		j := int(i) - 1
		for j >= 0 && out_k[j] > k {
			out_k[j + 1] = out_k[j]
			out_v[j + 1] = out_v[j]
			j -= 1
		}
		out_k[j + 1] = k
		out_v[j + 1] = v
	}
	return cnt
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	ref_scan_k: [1024]i64
	ref_scan_v: [1024]u64

	// Pass 1: Finger-accelerated sequential & clustered ingestion + cold comparison
	sl_init(&g_sl, 0x1122334455667788)
	finger_reset(&g_finger)

	seq_n :: 1200
	for i in 0 ..< seq_n {
		key := i64(i * 11 + (i % 5))
		val := u64(key) * 0x9e3779b97f4a7c15
		if !sl_insert_finger(&g_sl, &g_finger, key, val) {
			intrinsics.trap()
		}
		g_ref_keys[i] = key
		g_ref_vals[i] = val
		g_ref_alive[i] = true
	}
	if !sl_verify(&g_sl) || g_sl.count != seq_n {
		intrinsics.trap()
	}
	seq_finger_steps := g_sl.finger_steps

	// Measure sequential lookups via finger vs cold
	for i in 0 ..< seq_n {
		key := i64(i * 11 + (i % 5))
		v1, ok1 := sl_find_finger(&g_sl, &g_finger, key)
		v2, ok2 := sl_find_cold(&g_sl, key)
		if !ok1 || !ok2 || v1 != v2 {
			intrinsics.trap()
		}
	}
	// Finger sequential operations should take substantially fewer steps than cold head-down walks
	if g_sl.finger_steps >= g_sl.cold_steps {
		intrinsics.trap()
	}

	h = fnv64(h, seq_finger_steps)
	h = fnv64(h, g_sl.finger_steps)
	h = fnv64(h, g_sl.cold_steps)

	// Pass 2: Mixed out-of-order inserts, updates, deletions, and verified range scans
	sl_init(&g_sl, 0xCAFEBABEDEADBEEF)
	finger_reset(&g_finger)

	rng: u64 = 0x9e3779b97f4a7c15
	total_n :: 1400
	for i in 0 ..< total_n {
		z := sl_splitmix64(&rng)
		// Mix clustered runs and pseudo-random keys
		key: i64
		if (i & 3) != 0 {
			key = i64((i / 4) * 23 + int(z % 19))
		} else {
			key = i64(z % 15000)
		}
		// Ensure uniqueness in g_ref by checking or encoding i in low bits
		key = key * 2048 + i64(i)
		val := z ~ u64(i * 97)
		if !sl_insert_finger(&g_sl, &g_finger, key, val) {
			intrinsics.trap()
		}
		g_ref_keys[i] = key
		g_ref_vals[i] = val
		g_ref_alive[i] = true
	}

	if !sl_verify(&g_sl) || g_sl.count != total_n {
		intrinsics.trap()
	}

	// Delete ~30% of entries
	deleted: u32 = 0
	for i in 0 ..< total_n {
		if (i * 5 + 1) % 3 == 0 {
			if !sl_delete_finger(&g_sl, &g_finger, g_ref_keys[i]) {
				intrinsics.trap()
			}
			g_ref_alive[i] = false
			deleted += 1
		}
	}

	if !sl_verify(&g_sl) || g_sl.count != u32(total_n) - deleted {
		intrinsics.trap()
	}

	// Re-insert 256 new entries (exercising free list + finger)
	for j in 0 ..< 256 {
		idx := total_n + j
		z := sl_splitmix64(&rng)
		key := i64(z % 15000) * 2048 + i64(idx)
		val := z + u64(idx)
		if !sl_insert_finger(&g_sl, &g_finger, key, val) {
			intrinsics.trap()
		}
		g_ref_keys[idx] = key
		g_ref_vals[idx] = val
		g_ref_alive[idx] = true
	}

	if !sl_verify(&g_sl) {
		intrinsics.trap()
	}

	// Execute 80 range scans and cross-check exact keys & values against reference scan
	active_total :: total_n + 256
	for q in 0 ..< 80 {
		z1 := sl_splitmix64(&rng)
		z2 := sl_splitmix64(&rng)
		a := i64(z1 % 15000) * 2048
		b := a + i64((z2 % 2200) + 100) * 2048

		got := sl_range_scan(&g_sl, &g_finger, a, b, g_range_keys[:], g_range_vals[:])
		want := ref_scan(active_total, a, b, ref_scan_k[:], ref_scan_v[:])
		if got != want {
			intrinsics.trap()
		}
		for k in 0 ..< int(got) {
			if g_range_keys[k] != ref_scan_k[k] || g_range_vals[k] != ref_scan_v[k] {
				intrinsics.trap()
			}
			h = fnv64(h, u64(g_range_keys[k]))
			h = fnv64(h, g_range_vals[k])
		}
		h = fnv64(h, u64(got))
	}

	h = fnv64(h, u64(g_sl.count))
	h = fnv64(h, u64(g_sl.cur_level))
	h = fnv64(h, g_sl.finger_steps)
	return h
}
