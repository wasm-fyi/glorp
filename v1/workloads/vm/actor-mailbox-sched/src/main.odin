package main

g_sched: Scheduler

run_mapreduce_topology :: proc "contextless" (seed: u64, budget: u32) -> u64 {
	sched_init(&g_sched, budget)

	// Spawn supervisor (0), router (1), 4 map workers (2..5), 2 reduce workers (6..7), sink (8)
	sup := sched_spawn(&g_sched, .SUPERVISOR, 0, 0)
	router := sched_spawn(&g_sched, .ROUTER, sup, 0)
	sink: u16 = 8
	for w: u16 = 0; w < 4; w += 1 {
		_ = sched_spawn(&g_sched, .MAP_WORKER, sup, sink)
	}
	for r: u16 = 0; r < 2; r += 1 {
		_ = sched_spawn(&g_sched, .REDUCE_WORKER, sup, sink)
	}
	_ = sched_spawn(&g_sched, .SINK, sup, 0)

	// Enqueue 64 work items; every 13th injects a deterministic worker crash to exercise supervision
	for i: u32 = 0; i < 64; i += 1 {
		poison: u64 = (i % 13 == 5) ? 1 : 0
		sched_send(&g_sched, router, Message{
			tag = .WORK,
			sender = sup,
			reply_to = sink,
			seq = i,
			arg0 = mix64(seed, u64(i * 37 + 11)),
			arg1 = poison,
		})
	}
	sched_send(&g_sched, router, Message{
		tag = .FLUSH,
		sender = sup,
		reply_to = sink,
		seq = 999,
		arg0 = 0,
		arg1 = 0,
	})

	sched_run(&g_sched, 4096)

	if g_sched.sink_count != 64 do return 0xDEAD0001
	if g_sched.total_restarts == 0 do return 0xDEAD0002
	if g_sched.total_preempts == 0 do return 0xDEAD0003

	h := g_sched.sink_digest
	h = mix64(h, g_sched.total_reductions)
	h = mix64(h, g_sched.total_messages)
	h = mix64(h, g_sched.total_preempts)
	h = mix64(h, u64(g_sched.total_restarts))
	for i: u16 = 0; i < g_sched.actor_count; i += 1 {
		h = mix64(h, g_sched.actors[i].acc_hash)
		h = mix64(h, u64(g_sched.actors[i].mailbox.high_water))
	}
	return h
}

run_selective_ring_topology :: proc "contextless" (seed: u64, budget: u32) -> u64 {
	sched_init(&g_sched, budget)

	RING_N :: 12
	for i: u16 = 0; i < RING_N; i += 1 {
		next_pid := (i + 1) % RING_N
		_ = sched_spawn(&g_sched, .RING_NODE, 0, next_pid)
	}

	// Enqueue mixed PING and HEARTBEAT tokens so selective receive skips PINGs to deliver HEARTBEAT first
	for k: u32 = 0; k < 16; k += 1 {
		dst := u16(k % RING_N)
		sched_send(&g_sched, dst, Message{
			tag = .PING,
			sender = 0,
			reply_to = 0,
			seq = k,
			arg0 = mix64(seed, u64(k + 100)),
			arg1 = 18,
		})
		if (k & 1) == 0 {
			sched_send(&g_sched, dst, Message{
				tag = .HEARTBEAT,
				sender = 0,
				reply_to = 0,
				seq = k + 100,
				arg0 = mix64(seed, u64(k + 900)),
				arg1 = 12,
			})
		}
	}

	sched_run(&g_sched, 4096)

	if g_sched.selective_skips == 0 do return 0xDEAD0010
	h := mix64(0xcbf29ce484222325, u64(g_sched.ring_hops))
	h = mix64(h, u64(g_sched.selective_skips))
	h = mix64(h, g_sched.total_preempts)
	for i: u16 = 0; i < g_sched.actor_count; i += 1 {
		h = mix64(h, g_sched.actors[i].acc_hash)
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 0xcbf29ce484222325
	for round: u64 = 0; round < 8; round += 1 {
		seed := 0x9e3779b97f4a7c15 * (round + 1)
		h1 := run_mapreduce_topology(seed, u32(6 + (round & 3)))
		if (h1 >> 16) == 0xDEAD do return h1
		h = mix64(h, h1)

		h2 := run_selective_ring_topology(seed ~ 0x5555555555555555, 5)
		if (h2 >> 16) == 0xDEAD do return h2
		h = mix64(h, h2)
	}
	return h
}
