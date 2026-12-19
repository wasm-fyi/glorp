package raft

g_cluster: RaftCluster

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	for s := u32(0); s < 64; s += 8 {
		res ~= (v >> s) & 0xFF
		res *= 1099511628211
	}
	return res
}

run_scenario :: proc "contextless" (seed: u64, partition_node: u8, drop_mod: u32) -> u64 {
	cluster_init(&g_cluster, seed)
	g_cluster.drop_modulo = drop_mod

	// Phase 1: Initial election and steady client command replication (ticks 1..200)
	for t := 0; t < 200; t += 1 {
		if t >= 30 && (t % 3) == 0 {
			r := cluster_rng(&g_cluster)
			op := OpKind(1 + (r & 3)) // Set, Add, Cas, Del
			key := u32((r >> 8) & 63)
			val := i64(i32((r >> 16) & 0xFFFF)) - 1000
			cas_exp := i64(i32((r >> 32) & 0xFFFF)) - 1000
			_ = cluster_submit_command(&g_cluster, op, key, val, cas_exp)
		}
		cluster_step(&g_cluster)
		if g_cluster.safety_error != 0 {
			return u64(g_cluster.safety_error)
		}
	}

	// Phase 2: Isolate partition_node (if it was leader, forces election in higher term;
	// also forces divergent log accumulation if we inject a stale client write or lag behind snapshot!)
	g_cluster.isolated_mask = u8(1) << partition_node
	for t := 0; t < 320; t += 1 {
		if (t % 3) == 0 {
			r := cluster_rng(&g_cluster)
			op := OpKind(1 + (r & 2)) // Set, Add, Cas
			key := u32((r >> 8) & 63)
			val := i64(i32((r >> 16) & 0x7FFF)) - 500
			_ = cluster_submit_command(&g_cluster, op, key, val, 0)
		}
		// Inject a synthetic divergent uncommitted entry onto isolated node to exercise backtracking
		if t == 40 {
			pn := &g_cluster.nodes[partition_node]
			if pn.role == .Leader {
				idx := node_last_log_index(pn) + 1
				_ = node_append_entry(pn, LogEntry{
					term  = pn.current_term,
					index = idx,
					op    = .Set,
					key   = 99,
					val   = 777777,
				})
			}
		}
		cluster_step(&g_cluster)
		if g_cluster.safety_error != 0 {
			return u64(g_cluster.safety_error)
		}
	}

	// Phase 3: Heal partition and switch isolation to a different node briefly, then heal all
	g_cluster.isolated_mask = 0
	g_cluster.drop_modulo = 0
	for t := 0; t < 160; t += 1 {
		if t < 80 && (t % 4) == 0 {
			r := cluster_rng(&g_cluster)
			_ = cluster_submit_command(&g_cluster, .Add, u32(r & 63), i64((r >> 8) & 255), 0)
		}
		cluster_step(&g_cluster)
		if g_cluster.safety_error != 0 {
			return u64(g_cluster.safety_error)
		}
	}

	// Phase 4: Quiescence & convergence verification across all 3 nodes
	for t := 0; t < 120; t += 1 {
		cluster_step(&g_cluster)
		if g_cluster.safety_error != 0 {
			return u64(g_cluster.safety_error)
		}
	}

	// Verify all 3 nodes converged to identical committed state & FSM digest!
	d0 := fsm_digest(&g_cluster.nodes[0].fsm)
	d1 := fsm_digest(&g_cluster.nodes[1].fsm)
	d2 := fsm_digest(&g_cluster.nodes[2].fsm)
	if d0 != d1 || d0 != d2 {
		return 0xDEAD3003
	}
	if g_cluster.nodes[0].commit_index < 20 {
		return 0xDEAD3004
	}

	h := u64(0xcbf29ce484222325)
	h = fnv1a64(h, d0)
	h = fnv1a64(h, u64(g_cluster.nodes[0].commit_index))
	h = fnv1a64(h, u64(g_cluster.nodes[0].current_term))
	h = fnv1a64(h, u64(g_cluster.stats.elections_started))
	h = fnv1a64(h, u64(g_cluster.stats.append_rpcs))
	h = fnv1a64(h, u64(g_cluster.stats.conflict_backtracks))
	h = fnv1a64(h, u64(g_cluster.stats.snapshots_installed))
	h = fnv1a64(h, u64(g_cluster.stats.entries_truncated))
	return h
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	h0 := run_scenario(0x9e3779b97f4a7c15, 0, 11)
	if (h0 >> 16) == 0xDEAD {
		return h0
	}
	h1 := run_scenario(0x243f6a8885a308d3, 1, 7)
	if (h1 >> 16) == 0xDEAD {
		return h1
	}
	return fnv1a64(h0, h1)
}
