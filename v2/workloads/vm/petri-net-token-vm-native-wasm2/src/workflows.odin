package main

g_net: PetriNet

// 1. Producer-Consumer with 3-slot bounded buffer & 2 token colors.
// P0: ProdReady (init 3), P1: ProdWait (0), P2: Buffer (cap 3, init 0),
// P3: BufferFree (init 3), P4: ConsReady (init 2), P5: ConsBusy (0)
// Invariants: P0+P1 = 3, P2+P3 = 3, P4+P5 = 2
build_producer_consumer :: proc "contextless" (net: ^PetriNet) {
	net_init(net, 6, 2)
	net.place_cap[2] = 3
	net.place_cap[3] = 3
	net.inv_weight[0] = 1
	net.inv_weight[1] = 1
	net.inv_weight[2] = 2
	net.inv_weight[3] = 2
	net.inv_weight[4] = 5
	net.inv_weight[5] = 5

	net.marking.tokens[0][0] = 2
	net.marking.tokens[0][1] = 1
	net.marking.tokens[3][0] = 3
	net.marking.tokens[4][0] = 2

	// T0: Produce item (P0 -> P1)
	t0 := net_add_transition(net, 10)
	net_add_pre(net, t0, 0, 0, 1, false, true)
	net_add_post(net, t0, 1, 0, 1, true)

	// T1: Enqueue into buffer (P1 + P3 -> P0 + P2)
	t1 := net_add_transition(net, 20)
	net_add_pre(net, t1, 1, 0, 1, false, true)
	net_add_pre(net, t1, 3, 0, 1, false, false)
	net_add_post(net, t1, 0, 1, 1, true) // flip color
	net_add_post(net, t1, 2, 0, 1, true)

	// T2: Dequeue from buffer (P4 + P2 -> P5 + P3)
	t2 := net_add_transition(net, 25)
	net_add_pre(net, t2, 4, 0, 1, false, false)
	net_add_pre(net, t2, 2, 0, 1, false, true)
	net_add_post(net, t2, 5, 0, 1, true)
	net_add_post(net, t2, 3, 0, 1, false)

	// T3: Consume finish (P5 -> P4)
	t3 := net_add_transition(net, 15)
	net_add_pre(net, t3, 5, 0, 1, false, true)
	net_add_post(net, t3, 4, 0, 1, false)
}

// 2. 3-Philosopher Dining Table: symmetric (deadlockable) vs asymmetric (deadlock-free)
// Places per philosopher i in 0..2: Think(3*i), WaitSecond(3*i+1), Eat(3*i+2)
// Fork j in 9..11
build_dining_philosophers :: proc "contextless" (net: ^PetriNet, asymmetric: bool) {
	net_init(net, 12, 1)
	for i in 0 ..< 3 {
		net.marking.tokens[i * 3][0] = 1 // Thinking
		net.marking.tokens[9 + i][0] = 1 // Fork available
		net.inv_weight[i * 3] = 1
		net.inv_weight[i * 3 + 1] = 1
		net.inv_weight[i * 3 + 2] = 1
	}

	for i in 0 ..< 3 {
		think := u8(i * 3)
		wait2 := u8(i * 3 + 1)
		eat := u8(i * 3 + 2)
		left_fork := u8(9 + i)
		right_fork := u8(9 + ((i + 1) % 3))

		first_fork := left_fork
		second_fork := right_fork
		if asymmetric && i == 2 {
			first_fork = right_fork
			second_fork = left_fork
		}

		t_pick1 := net_add_transition(net, u16(10 + i))
		net_add_pre(net, t_pick1, think, 0, 1, false, false)
		net_add_pre(net, t_pick1, first_fork, 0, 1, false, false)
		net_add_post(net, t_pick1, wait2, 0, 1, false)

		t_pick2 := net_add_transition(net, u16(20 + i))
		net_add_pre(net, t_pick2, wait2, 0, 1, false, false)
		net_add_pre(net, t_pick2, second_fork, 0, 1, false, false)
		net_add_post(net, t_pick2, eat, 0, 1, false)

		t_done := net_add_transition(net, u16(30 + i))
		net_add_pre(net, t_done, eat, 0, 1, false, false)
		net_add_post(net, t_done, think, 0, 1, false)
		net_add_post(net, t_done, first_fork, 0, 1, false)
		net_add_post(net, t_done, second_fork, 0, 1, false)
	}
}

// 3. Multi-Stage Colored CI/CD Pipeline Workflow with split/join & inhibitor retry gate
// P0: Queue(init 4 jobs across 3 colors), P1: Compile, P2: UnitTest, P3: Lint,
// P4: TestPassed, P5: LintPassed, P6: Deployed, P7: WorkerPool(init 3)
build_cicd_pipeline :: proc "contextless" (net: ^PetriNet) {
	net_init(net, 8, 3)
	net.place_cap[1] = 2 // reserve at least 1 runner for split stage
	net.marking.tokens[0][0] = 2
	net.marking.tokens[0][1] = 1
	net.marking.tokens[0][2] = 1
	net.marking.tokens[7][0] = 3 // 3 CI runners

	// Invariant: total runners in flight (P1+P2+P3+P7 = 3)
	net.inv_weight[1] = 1
	net.inv_weight[2] = 1
	net.inv_weight[3] = 1
	net.inv_weight[7] = 1

	// T0: Start compile (P0 + P7 -> P1)
	t0 := net_add_transition(net, 10)
	net_add_pre(net, t0, 0, 0, 1, false, true)
	net_add_pre(net, t0, 7, 0, 1, false, false)
	net_add_post(net, t0, 1, 0, 1, true)

	// T1: Split compile -> test & lint (P1 + P7 -> P2 + P3) [consumes 1 more runner]
	t1 := net_add_transition(net, 20)
	net_add_pre(net, t1, 1, 0, 1, false, true)
	net_add_pre(net, t1, 7, 0, 1, false, false)
	net_add_post(net, t1, 2, 0, 1, true)
	net_add_post(net, t1, 3, 0, 1, true)

	// T2: UnitTest pass (P2 -> P4 + P7)
	t2 := net_add_transition(net, 25)
	net_add_pre(net, t2, 2, 0, 1, false, true)
	net_add_post(net, t2, 4, 0, 1, true)
	net_add_post(net, t2, 7, 0, 1, false)

	// T3: Lint pass (P3 -> P5 + P7)
	t3 := net_add_transition(net, 24)
	net_add_pre(net, t3, 3, 0, 1, false, true)
	net_add_post(net, t3, 5, 0, 1, true)
	net_add_post(net, t3, 7, 0, 1, false)

	// T4: Deploy join (P4 + P5 -> P6) only when no compile is pending (inhibitor on P1 for color 2)
	t4 := net_add_transition(net, 30)
	net_add_pre(net, t4, 4, 0, 1, false, true)
	net_add_pre(net, t4, 5, 0, 1, false, true)
	net_add_pre(net, t4, 1, 2, 1, true, false)
	net_add_post(net, t4, 6, 0, 1, true)
}

// 4. 5-Node Token Ring with Credit Conservation
// Places 0..4: Node Buffers, Places 5..9: Node Credits
build_token_ring :: proc "contextless" (net: ^PetriNet) {
	net_init(net, 10, 4)
	for i in 0 ..< 5 {
		net.inv_weight[i] = 1
		net.inv_weight[5 + i] = 1
		net.marking.tokens[5 + i][0] = 2
	}
	net.marking.tokens[0][0] = 2
	net.marking.tokens[1][1] = 1
	net.marking.tokens[3][2] = 1

	for i in 0 ..< 5 {
		nxt := u8((i + 1) % 5)
		t := net_add_transition(net, u16(10 + ((i * 7) % 5)))
		net_add_pre(net, t, u8(i), 0, 1, false, true)
		net_add_pre(net, t, u8(5 + nxt), 0, 1, false, false)
		net_add_post(net, t, nxt, 1, 1, true)
		net_add_post(net, t, u8(5 + i), 0, 1, false)
	}
}
