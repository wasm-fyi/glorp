package main

gClusterA: MaglevCluster
gClusterB: MaglevCluster
gFlows: [16384]PacketFlow
gFirstHits: [16384]i16

generate_flows :: proc "contextless" (seed_init: u64) {
	rng := seed_init
	for i := 0; i < len(gFlows); i += 1 {
		r1 := splitmix64(&rng)
		r2 := splitmix64(&rng)
		gFlows[i] = PacketFlow{
			src_ip   = u32(r1),
			dst_ip   = u32(r1 >> 32) | 0xC6336400,
			src_port = u16(1024 + (r2 % 64000)),
			dst_port = (i % 3 == 0) ? 443 : ((i % 3 == 1) ? 80 : 8443),
			proto    = (i % 7 == 0) ? 17 : 6,
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	// 1. Build 64-backend healthy cluster A
	gClusterA.backendCount = 64
	for i := 0; i < 64; i += 1 {
		init_backend(&gClusterA.backends[i], u16(i), u8(i % 4), 1, true)
	}
	if !build_maglev_table(&gClusterA) {
		return 0xDEAD0001
	}

	// Verify load-balance invariant: max - min slot occupancy <= 3 for 64 backends in 65537 slots
	min_slots := u32(MAGLEV_M)
	max_slots := u32(0)
	for i := 0; i < 64; i += 1 {
		cnt := gClusterA.slotCounts[i]
		if cnt < min_slots { min_slots = cnt }
		if cnt > max_slots { max_slots = cnt }
	}
	if max_slots - min_slots > 3 {
		return 0xDEAD0002
	}

	// 2. Generate 16,384 deterministic 5-tuple packet flows and route on Cluster A
	generate_flows(0x9e3779b97f4a7c15)
	acc := u64(14695981039346656037)
	flow_hist_a: [MAX_BACKENDS]u32
	for i := 0; i < len(gFlows); i += 1 {
		be := lookup_flow(&gClusterA, gFlows[i])
		gFirstHits[i] = be
		flow_hist_a[be] += 1
		acc = fnv1a64_u64(acc, u64(u16(be)))
	}

	// 3. Simulate backend churn in Cluster B: drain 4 backends (ids 7, 19, 38, 55)
	gClusterB.backendCount = 64
	for i := 0; i < 64; i += 1 {
		drained := (i == 7 || i == 19 || i == 38 || i == 55)
		init_backend(&gClusterB.backends[i], u16(i), u8(i % 4), 1, !drained)
	}
	if !build_maglev_table(&gClusterB) {
		return 0xDEAD0003
	}

	// Measure minimal disruption across the 16,384 flows
	preserved := 0
	remapped_from_live := 0
	for i := 0; i < len(gFlows); i += 1 {
		prev := gFirstHits[i]
		cur := lookup_flow(&gClusterB, gFlows[i])
		was_drained := (prev == 7 || prev == 19 || prev == 38 || prev == 55)
		if !was_drained {
			if cur == prev {
				preserved += 1
			} else {
				remapped_from_live += 1
			}
		}
		acc = fnv1a64_u64(acc, u64(u16(cur)))
	}
	// Maglev guarantees very low disruption for surviving backends (~90%+ affinity)
	if preserved < 13500 {
		return 0xDEAD0004
	}

	// 4. Scale cluster up to 76 backends (re-enable drained + add 12 new backends)
	gClusterB.backendCount = 76
	for i := 0; i < 76; i += 1 {
		init_backend(&gClusterB.backends[i], u16(i), u8(i % 4), 1, true)
	}
	if !build_maglev_table(&gClusterB) {
		return 0xDEAD0005
	}

	scale_preserved := 0
	for i := 0; i < len(gFlows); i += 1 {
		cur := lookup_flow(&gClusterB, gFlows[i])
		if cur == gFirstHits[i] {
			scale_preserved += 1
		}
		acc = fnv1a64_u64(acc, u64(u16(cur)))
	}

	// Fold slot histograms and consistency metrics
	for i := 0; i < 64; i += 1 {
		acc = fnv1a64_u64(acc, u64(gClusterA.slotCounts[i]))
		acc = fnv1a64_u64(acc, u64(flow_hist_a[i]))
	}
	for i := 0; i < 76; i += 1 {
		acc = fnv1a64_u64(acc, u64(gClusterB.slotCounts[i]))
	}
	acc = fnv1a64_u64(acc, u64(preserved))
	acc = fnv1a64_u64(acc, u64(remapped_from_live))
	acc = fnv1a64_u64(acc, u64(scale_preserved))
	return acc
}
