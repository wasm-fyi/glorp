package main

g_cluster: PopCluster

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

init_global_edge_pops :: proc "contextless" (c: ^PopCluster) {
	c.count = 0
	// 32 global Edge PoPs across NA (1), EU (2), APAC (4), LATAM (8) with heterogeneous weights
	weights := [8]u32{100, 150, 200, 250, 300, 120, 180, 400}
	regions := [8]u16{1, 1, 2, 2, 4, 4, 8, 1 | 2}
	for i: u32 = 0; i < 32; i += 1 {
		w := weights[i & 7] + (i % 5) * 15
		reg := regions[i & 7]
		cluster_add_pop(c, 100 + i, 0xA5A50000 + u64(i) * 0x10101, w, reg)
	}
}

verify_hrw_kat :: proc "contextless" () -> bool {
	init_global_edge_pops(&g_cluster)

	// 1. Minimal disruption invariant:
	// When PoP 107 fails, EVERY key not originally routed to 107 MUST remain on its exact same PoP!
	N_KEYS :: 512
	baseline: [N_KEYS]i32
	for i := 0; i < N_KEYS; i += 1 {
		kh := mix64(u64(i) + 0xCAFE0000)
		baseline[i] = select_primary(&g_cluster, kh, 0)
		if baseline[i] < 100 {
			return false
		}
	}

	cluster_set_health(&g_cluster, 107, false)
	for i := 0; i < N_KEYS; i += 1 {
		kh := mix64(u64(i) + 0xCAFE0000)
		after := select_primary(&g_cluster, kh, 0)
		if baseline[i] != 107 && after != baseline[i] {
			return false
		}
		if baseline[i] == 107 && after == 107 {
			return false
		}
	}

	// 2. Top-K failover consistency: top_k[0] must equal select_primary, and top_k[1] must equal
	// the new primary when top_k[0] is marked unhealthy!
	cluster_set_health(&g_cluster, 107, true)
	test_kh := mix64(0xDEADBEEF12345678)
	top3: [3]i32
	got := select_top_k(&g_cluster, test_kh, 0, top3[:])
	if got != 3 || top3[0] != select_primary(&g_cluster, test_kh, 0) {
		return false
	}
	cluster_set_health(&g_cluster, u32(top3[0]), false)
	if select_primary(&g_cluster, test_kh, 0) != top3[1] {
		return false
	}
	cluster_set_health(&g_cluster, u32(top3[0]), true)

	// 3. Weighted distribution sanity on a 2-node cluster (weight 100 vs 300 => ~25% vs ~75%)
	g_cluster.count = 0
	cluster_add_pop(&g_cluster, 1, 0x1111, 100, 1)
	cluster_add_pop(&g_cluster, 2, 0x2222, 300, 1)
	c1 := 0
	c2 := 0
	for i := 0; i < 1000; i += 1 {
		p := select_primary(&g_cluster, mix64(u64(i) * 0x9e37), 0)
		if p == 1 {
			c1 += 1
		} else if p == 2 {
			c2 += 1
		}
	}
	if c1 < 180 || c1 > 320 || c2 < 680 || c2 > 820 {
		return false
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_hrw_kat() {
		return 0xDEAD0001
	}

	init_global_edge_pops(&g_cluster)
	h: u64 = 14695981039346656037
	top3: [3]i32
	reg_masks := [5]u16{0, 1, 2, 4, 8}

	// Phase 1: 4,000 primary + top-3 lookups across healthy 32-PoP fleet
	for i: u64 = 0; i < 4000; i += 1 {
		kh := mix64(i * 0x517cc1b727220a95 + 0x12345)
		reg := reg_masks[i % 5]
		n := select_top_k(&g_cluster, kh, reg, top3[:])
		h = fnv1a64_u64(h, u64(n))
		for j := 0; j < n; j += 1 {
			h = fnv1a64_u64(h, u64(top3[j]))
		}
	}

	// Phase 2: Fail 4 PoPs (102, 109, 117, 128) and re-route 4,000 requests with zero ring rebuild
	cluster_set_health(&g_cluster, 102, false)
	cluster_set_health(&g_cluster, 109, false)
	cluster_set_health(&g_cluster, 117, false)
	cluster_set_health(&g_cluster, 128, false)

	for i: u64 = 0; i < 4000; i += 1 {
		kh := mix64(i * 0x517cc1b727220a95 + 0x12345)
		reg := reg_masks[i % 5]
		p := select_primary(&g_cluster, kh, reg)
		h = fnv1a64_u64(h, u64(i64(p)))
	}

	// Phase 3: Restore PoP 102 and 117, fail 131
	cluster_set_health(&g_cluster, 102, true)
	cluster_set_health(&g_cluster, 117, true)
	cluster_set_health(&g_cluster, 131, false)
	for i: u64 = 0; i < 2000; i += 1 {
		kh := mix64(i * 0x9e3779b97f4a7c15)
		n := select_top_k(&g_cluster, kh, 0, top3[:])
		h = fnv1a64_u64(h, u64(n))
		for j := 0; j < n; j += 1 {
			h = fnv1a64_u64(h, u64(top3[j]))
		}
	}

	return h
}
