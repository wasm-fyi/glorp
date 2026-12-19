package main

import "core:simd"

g_graph: Graph
g_qt: Quadtree

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for i := 0; i < 8; i += 1 {
		x ~= w & 0xFF
		x *= 1099511628211
		w >>= 8
	}
	return x
}

hash_layout :: proc "contextless" (h_in: u64, g: ^Graph) -> u64 {
	h := h_in
	scale := F32x4{1024.0, 1024.0, 1024.0, 1024.0}
	i := 0
	for ; i + 4 <= g.n; i += 4 {
		vx := F32x4{g.px[i], g.px[i + 1], g.px[i + 2], g.px[i + 3]} * scale
		vy := F32x4{g.py[i], g.py[i + 1], g.py[i + 2], g.py[i + 3]} * scale
		ax := simd.to_array(vx)
		ay := simd.to_array(vy)
		for lane := 0; lane < 4; lane += 1 {
			qx := i32(ax[lane])
			qy := i32(ay[lane])
			packed := (u64(u32(qx)) << 32) | u64(u32(qy))
			h = fnv1a64_u64(h, packed)
		}
	}
	for ; i < g.n; i += 1 {
		qx := i32(g.px[i] * 1024.0)
		qy := i32(g.py[i] * 1024.0)
		h = fnv1a64_u64(h, (u64(u32(qx)) << 32) | u64(u32(qy)))
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// Topology 1: 320-node Watts-Strogatz small-world graph
	build_watts_strogatz(&g_graph, 320, 0xCAFEBABE)
	d0_a, d1_a, qt_a := run_layout(&g_graph, &g_qt, 40)
	if !(d1_a < d0_a) || qt_a <= 0 {
		return 0xDEAD0001
	}
	h = fnv1a64_u64(h, u64(qt_a))
	h = hash_layout(h, &g_graph)

	// Topology 2: 256-node Barabasi-Albert scale-free graph
	build_barabasi_albert(&g_graph, 256, 0x12345678)
	d0_b, d1_b, qt_b := run_layout(&g_graph, &g_qt, 40)
	if !(d1_b < d0_b) || qt_b <= 0 {
		return 0xDEAD0002
	}
	h = fnv1a64_u64(h, u64(qt_b))
	h = hash_layout(h, &g_graph)

	// Topology 3: 256-node 16x16 bridged planar mesh
	build_bridged_mesh(&g_graph, 16, 16, 0x9ABCDEF0)
	d0_c, d1_c, qt_c := run_layout(&g_graph, &g_qt, 36)
	if !(d1_c < d0_c) || qt_c <= 0 {
		return 0xDEAD0003
	}
	h = fnv1a64_u64(h, u64(qt_c))
	h = hash_layout(h, &g_graph)

	return h
}
