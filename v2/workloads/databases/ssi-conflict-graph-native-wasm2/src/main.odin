package main

import "base:intrinsics"

g_engine: SsiEngine

fnv64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

@(export)
benchmark :: proc "c" () -> u64 {
	ssi_init(&g_engine)
	rng := u64(0x551C_0DF1_C764_A901)

	run_write_skew_pairs(&g_engine)
	h := u64(14695981039346656037)
	h = fnv64_u64(h, u64(g_engine.committed_count))
	h = fnv64_u64(h, u64(g_engine.ssi_aborts))
	h = fnv64_u64(h, u64(g_engine.edge_count))

	run_readonly_anomaly_batches(&g_engine)
	h = fnv64_u64(h, u64(g_engine.committed_count))
	h = fnv64_u64(h, u64(g_engine.ssi_aborts))
	h = fnv64_u64(h, u64(g_engine.siread_acquires))

	run_phantom_range_workload(&g_engine, &rng)
	h = fnv64_u64(h, u64(g_engine.committed_count))
	h = fnv64_u64(h, u64(g_engine.ww_aborts))
	h = fnv64_u64(h, u64(g_engine.ssi_aborts))

	run_oltp_interleaved_batches(&g_engine, &rng)
	h = fnv64_u64(h, u64(g_engine.committed_count))
	h = fnv64_u64(h, u64(g_engine.ww_aborts))
	h = fnv64_u64(h, u64(g_engine.ssi_aborts))
	h = fnv64_u64(h, u64(g_engine.siread_acquires))
	h = fnv64_u64(h, u64(g_engine.store.ver_count))

	if g_engine.ssi_aborts == 0 || g_engine.committed_count == 0 {
		intrinsics.trap()
	}

	// Mix final committed state across all keys
	for k in 0 ..< MAX_KEYS {
		v, found, _ := mvcc_find_visible(&g_engine.store, u16(k), TX_NONE, TS_INF - 1)
		if found {
			h = fnv64_u64(h, u64(k))
			h = fnv64_u64(h, transmute(u64)v)
		}
	}

	return h
}
