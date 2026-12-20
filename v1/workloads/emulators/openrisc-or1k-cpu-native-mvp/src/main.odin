package main

g_or1k: Or1kCpu

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	cpu_reset(&g_or1k, 0x001000)
	load_or1k_vectors_and_program(&g_or1k)

	if !cpu_run(&g_or1k, 100_000) {
		return 0xDEAD0001
	}

	tt_irqs, _    := mem_r32(&g_or1k.mem, 0x010000)
	align_cnt, _  := mem_r32(&g_or1k.mem, 0x010004)
	sys_cnt, _    := mem_r32(&g_or1k.mem, 0x010008)
	last_eear, _  := mem_r32(&g_or1k.mem, 0x01000C)
	bsearch_sum, _ := mem_r32(&g_or1k.mem, 0x010018)

	if sys_cnt != 1 { return 0xDEAD0002 }
	if align_cnt != 1 || last_eear != 0x011002 { return 0xDEAD0003 }
	if tt_irqs < 10 { return 0xDEAD0004 }
	if bsearch_sum == 0 { return 0xDEAD0005 }

	h: u64 = 14695981039346656037
	for i: u32 = 0; i < 128; i += 1 {
		w, _ := mem_r32(&g_or1k.mem, 0x014000 + i * 4)
		h = fnv1a64(h, u64(w))
	}

	h = fnv1a64(h, u64(tt_irqs))
	h = fnv1a64(h, u64(align_cnt))
	h = fnv1a64(h, u64(sys_cnt))
	h = fnv1a64(h, u64(last_eear))
	h = fnv1a64(h, u64(bsearch_sum))
	h = fnv1a64(h, g_or1k.cycles)
	h = fnv1a64(h, g_or1k.instructions)
	h = fnv1a64(h, g_or1k.mac_ops)
	h = fnv1a64(h, g_or1k.delay_slots)
	h = fnv1a64(h, g_or1k.exceptions)
	h = fnv1a64(h, g_or1k.timer_irqs)

	for r in g_or1k.gpr {
		h = fnv1a64(h, u64(r))
	}
	return h
}
