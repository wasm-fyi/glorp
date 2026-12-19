const std = @import("std");
const csr = @import("csr_graph.zig");
const pagerank = @import("pagerank.zig");
const bfs = @import("bfs_metrics.zig");

// 6 MiB static wasm64 arena buffer reset cleanly on every benchmark() invocation
var arena_buf: [6 * 1024 * 1024]u8 align(16) = undefined;

fn mix64(h: u64, x: u64) u64 {
    var z = h ^ (x +% 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn runWorkload() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    // Exercise wasm64 i64 memory size and 64-bit pointer arithmetic
    const mem_pages: u64 = @wasmMemorySize(0);
    const arena_base_addr: u64 = @intFromPtr(&arena_buf);

    // Build primary 6144-vertex weighted CSR graph using edge policy 1 (hub boost)
    const g1 = try csr.buildSyntheticCsr(alloc, 6144, 1, 0x64_64_CAFE_BABE_0001);
    const g1_t = try csr.buildTranspose(alloc, &g1);

    // Verify 64-bit pointer offset arithmetic on CSR edges
    var csr_ptr_probe: u64 = 0;
    var v: u32 = 0;
    while (v < 6144) : (v += 97) {
        csr_ptr_probe +%= g1.ptrOffsetBytes(v);
    }

    // Global PageRank (d = 0.85 -> 55706 / 65536) with standard damp policy (table64)
    const pr_global = try pagerank.runPageRank(alloc, &g1, &g1_t, 55706, 0, &.{}, 24);

    // Personalized PageRank seeded from top-4 global hubs with momentum relax policy (table64)
    const ppr_seeds = [4]u32{
        pr_global.top_k[0].vertex,
        pr_global.top_k[1].vertex,
        pr_global.top_k[2].vertex,
        pr_global.top_k[3].vertex,
    };
    const pr_ppr = try pagerank.runPageRank(alloc, &g1, &g1_t, 52429, 2, &ppr_seeds, 18);

    // BFS multi-sweep, Dijkstra weighted SSSP, Tarjan SCC, Union-Find WCC
    const topo1 = try bfs.analyzeTopology(alloc, &g1, &ppr_seeds);

    // Build a second 2048-vertex inverse-degree weighted CSR graph (edge policy 2)
    const g2 = try csr.buildSyntheticCsr(alloc, 2048, 2, 0x64_64_DEAD_BEEF_0002);
    const g2_t = try csr.buildTranspose(alloc, &g2);
    const pr_lazy = try pagerank.runPageRank(alloc, &g2, &g2_t, 49152, 1, &.{ 0, 511, 1023, 1535 }, 20);
    const topo2 = try bfs.analyzeTopology(alloc, &g2, &.{ 0, 511, 1023 });

    // Fold all results via Wyhash + 64-bit mixer
    var wy = std.hash.Wyhash.init(0x6464_9E37_79B9_7F4A);
    wy.update(std.mem.asBytes(&g1.num_edges));
    wy.update(std.mem.asBytes(&g2.num_edges));
    wy.update(std.mem.asBytes(&csr_ptr_probe));
    wy.update(std.mem.asBytes(&pr_global.top_k));
    wy.update(std.mem.asBytes(&pr_ppr.top_k));
    wy.update(std.mem.asBytes(&pr_lazy.top_k));

    var h = wy.final();
    h = mix64(h, mem_pages);
    h = mix64(h, @intFromPtr(&arena_buf[fba.end_index - 1]) - arena_base_addr);
    h = mix64(h, pr_global.checksum ^ pr_global.total_mass ^ pr_global.iters);
    h = mix64(h, pr_ppr.checksum ^ pr_ppr.final_l1_residual);
    h = mix64(h, pr_lazy.checksum ^ pr_lazy.total_mass);
    h = mix64(h, topo1.bfs_visited ^ topo1.bfs_weighted_depth ^ topo1.bfs_parity_xor);
    h = mix64(h, topo1.dijkstra_dist_sum ^ (@as(u64, topo1.scc_count) << 32) ^ topo1.largest_scc);
    h = mix64(h, (@as(u64, topo1.pseudo_diameter) << 32) ^ (@as(u64, topo1.wcc_count) << 16) ^ topo1.largest_wcc);
    h = mix64(h, topo2.bfs_parity_xor ^ topo2.dijkstra_dist_sum ^ topo2.scc_count);
    return h;
}

export fn benchmark() u64 {
    return runWorkload() catch 0xDEAD_BEEF_CAFE_0001;
}
