package main

fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 0x100000001b3
	return x
}

hash_net_state :: proc "contextless" (h: u64, net: ^PetriNet) -> u64 {
	acc := fnv1a_u64(h, u64(net.fired_count))
	for p in 0 ..< int(net.num_places) {
		for c in 0 ..< int(net.num_colors) {
			acc = fnv1a_u64(acc, u64(net.marking.tokens[p][c]))
		}
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325
	net := &g_net

	// 1. Producer-Consumer reachability + 300-step trace
	build_producer_consumer(net)
	r1 := explore_reachability(net, 512, 2, 3)
	if !r1.invariant_ok || !r1.bounded_ok || r1.deadlocks != 0 || !r1.target_reached {
		return 0xDEAD000100000001
	}
	checksum = fnv1a_u64(checksum, u64(r1.states_explored))
	checksum = fnv1a_u64(checksum, u64(r1.edges_traversed))
	checksum = fnv1a_u64(checksum, u64(r1.target_min_depth))

	init_inv1 := marking_invariant(net, &net.marking)
	for _ in 0 ..< 300 {
		ok, tid := select_and_fire(net)
		if !ok do return 0xDEAD000100000002
		if marking_invariant(net, &net.marking) != init_inv1 do return 0xDEAD000100000003
		checksum = fnv1a_u64(checksum, u64(tid))
	}
	checksum = hash_net_state(checksum, net)

	// 2. Dining Philosophers: symmetric must detect deadlock, asymmetric must be deadlock-free
	build_dining_philosophers(net, false)
	r2_sym := explore_reachability(net, 512, 2, 1)
	if !r2_sym.invariant_ok || r2_sym.deadlocks == 0 {
		return 0xDEAD000100000004
	}
	checksum = fnv1a_u64(checksum, u64(r2_sym.deadlocks))
	checksum = fnv1a_u64(checksum, u64(r2_sym.states_explored))

	build_dining_philosophers(net, true)
	r2_asym := explore_reachability(net, 512, 2, 1)
	if !r2_asym.invariant_ok || r2_asym.deadlocks != 0 {
		return 0xDEAD000100000005
	}
	checksum = fnv1a_u64(checksum, u64(r2_asym.states_explored))
	checksum = fnv1a_u64(checksum, u64(r2_asym.edges_traversed))

	for _ in 0 ..< 200 {
		ok, tid := select_and_fire(net)
		if !ok do return 0xDEAD000100000006
		checksum = fnv1a_u64(checksum, u64(tid))
	}
	checksum = hash_net_state(checksum, net)

	// 3. Colored CI/CD Pipeline Workflow
	build_cicd_pipeline(net)
	r3 := explore_reachability(net, 2048, 6, 4)
	if !r3.invariant_ok || !r3.target_reached {
		return 0xDEAD000100000007
	}
	checksum = fnv1a_u64(checksum, u64(r3.states_explored))
	checksum = fnv1a_u64(checksum, u64(r3.target_min_depth))

	init_inv3 := marking_invariant(net, &net.marking)
	for _ in 0 ..< 40 {
		ok, tid := select_and_fire(net)
		if !ok do break
		if marking_invariant(net, &net.marking) != init_inv3 do return 0xDEAD000100000008
		checksum = fnv1a_u64(checksum, u64(tid))
	}
	checksum = hash_net_state(checksum, net)

	// 4. Token Ring Credit Conservation
	build_token_ring(net)
	r4 := explore_reachability(net, 512, 4, 1)
	if !r4.invariant_ok || r4.deadlocks != 0 {
		return 0xDEAD000100000009
	}
	checksum = fnv1a_u64(checksum, u64(r4.states_explored))

	init_inv4 := marking_invariant(net, &net.marking)
	for _ in 0 ..< 400 {
		ok, tid := select_and_fire(net)
		if !ok do return 0xDEAD00010000000A
		if marking_invariant(net, &net.marking) != init_inv4 do return 0xDEAD00010000000B
		checksum = fnv1a_u64(checksum, u64(tid))
	}
	checksum = hash_net_state(checksum, net)

	return checksum
}
