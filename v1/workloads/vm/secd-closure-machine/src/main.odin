package main

fnv1a :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 0x100000001b3
	return x
}

@(export)
benchmark :: proc "c" () -> u64 {
	chk: u64 = 0xcbf29ce484222325
	h := &g_heap

	// 1. Recursive fact(10) + fib(16) = 3628800 + 987 = 3629787
	heap_init(h)
	p1 := build_prog_fact_fib(h)
	r1, s1, ok1 := secd_run(h, p1, 500000)
	if !ok1 || h.cells[r1].tag != .INT || h.cells[r1].ival != 3629787 {
		return 0xDEAD000600000001
	}
	chk = fnv1a(chk, u64(h.cells[r1].ival))
	chk = fnv1a(chk, s1)
	chk = fnv1a(chk, h.gc_runs)

	// 2. Mutual recursion even?(120) == odd?(119) -> true
	heap_init(h)
	p2 := build_prog_mutual(h)
	r2, s2, ok2 := secd_run(h, p2, 100000)
	if !ok2 || h.cells[r2].tag != .BOOL || h.cells[r2].ival != 1 {
		return 0xDEAD000600000002
	}
	chk = fnv1a(chk, u64(h.cells[r2].ival))
	chk = fnv1a(chk, s2)

	// 3. Higher-order pipeline: sum_{k=1..12} (2k)^2 = 4 * (12*13*25/6) = 4 * 650 = 2600
	heap_init(h)
	p3 := build_prog_hof_list(h)
	r3, s3, ok3 := secd_run(h, p3, 200000)
	if !ok3 || h.cells[r3].tag != .INT || h.cells[r3].ival != 2600 {
		return 0xDEAD000600000003
	}
	chk = fnv1a(chk, u64(h.cells[r3].ival))
	chk = fnv1a(chk, s3)

	// 4. Ackermann A(3, 4) = 125 (stresses Dump stack + mark-and-sweep GC)
	heap_init(h)
	p4 := build_prog_ackermann(h)
	r4, s4, ok4 := secd_run(h, p4, 2000000)
	if !ok4 || h.cells[r4].tag != .INT || h.cells[r4].ival != 125 {
		return 0xDEAD000600000004
	}
	chk = fnv1a(chk, u64(h.cells[r4].ival))
	chk = fnv1a(chk, s4)
	chk = fnv1a(chk, h.gc_runs)
	chk = fnv1a(chk, h.total_alloc)
	chk = fnv1a(chk, h.total_freed)

	return chk
}
