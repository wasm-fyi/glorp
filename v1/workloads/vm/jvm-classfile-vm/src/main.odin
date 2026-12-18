package main

g_vm: JVM

mix64 :: proc "contextless" (h: u64, x: u64) -> u64 {
	a := h ~ x
	a *= 0x100000001b3
	a ~= a >> 33
	a *= 0xff51afd7ed558ccd
	a ~= a >> 33
	return a
}

@(export)
benchmark :: proc "c" () -> u64 {
	jvm_reset(&g_vm)
	acc: u64 = 0xcbf29ce484222325

	if !load_all_program_classes(&g_vm, &acc) {
		return 0xDEAD0001
	}

	driver_cid := find_class_by_name(&g_vm, "app/Driver")
	if driver_cid < 0 do return 0xDEAD0002

	// Locate runAll(I)J
	run_midx: i32 = -1
	dc := &g_vm.classes[driver_cid]
	for m in 0..<int(dc.method_count) {
		ne := dc.cp[dc.methods[m].name_idx]
		if utf8_eq_bytes(g_vm.utf8_pool[:], ne.idx1, ne.idx2, "runAll") {
			run_midx = i32(m)
			break
		}
	}
	if run_midx < 0 do return 0xDEAD0003

	args := [1]Slot{slot_int(14)}
	res, ok := jvm_invoke_static(&g_vm, driver_cid, run_midx, args[:])
	if !ok do return 0xDEAD0004

	// Verify real polymorphic dispatch, exception catching, and mark-sweep GC cycles all occurred!
	if g_vm.vtable_calls < 1000 do return 0xDEAD0005
	if g_vm.exc_catches < 10 do return 0xDEAD0006
	if g_vm.heap.gc_cycles < 2 do return 0xDEAD0007

	// Final GC pass after execution ends: all temporary objects must be swept cleanly
	heap_gc(&g_vm)
	if g_vm.heap.live_count != 0 do return 0xDEAD0008

	acc = mix64(acc, u64(res))
	acc = mix64(acc, g_vm.instr_count)
	acc = mix64(acc, g_vm.vtable_calls)
	acc = mix64(acc, g_vm.exc_throws)
	acc = mix64(acc, g_vm.exc_catches)
	acc = mix64(acc, u64(g_vm.heap.gc_cycles))
	acc = mix64(acc, u64(g_vm.heap.total_allocs))
	acc = mix64(acc, u64(g_vm.heap.total_freed))
	return acc
}
