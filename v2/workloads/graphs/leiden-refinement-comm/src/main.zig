const std = @import("std");
const generator = @import("generator.zig");
const leiden = @import("leiden.zig");

// 4 MiB static arena reset per benchmark() call for zero leaks and 100% idempotency.
var arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

fn mix64(h: u64, val: u64) u64 {
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], h, .little);
    std.mem.writeInt(u64, buf[8..16], val, .little);
    return std.hash.Wyhash.hash(0xA0761D6478BD642F, &buf);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var checksum: u64 = 0x1469598103934665;

    // 1. LFR heterogeneous community benchmark (N = 1024, gamma = 1.0)
    {
        const g1 = generator.genLfrCommunityGraph(1024, 0x1E1DE001, alloc);
        const r1 = leiden.runLeiden(&g1, 1.0, 0x5EED0001, alloc);
        if (!r1.all_connected or r1.modularity_q < 0.40) return 0xDEAD0001;
        checksum = mix64(checksum, r1.partition_hash);
        checksum = mix64(checksum, r1.num_comms);
        checksum = mix64(checksum, r1.levels);
        checksum = mix64(checksum, @bitCast(@as(i64, @intFromFloat(@round(r1.modularity_q * 1_000_000.0)))));
    }

    // 2. Disconnected-bridge trap graph (32 blocks x 22 nodes = 704 nodes, gamma = 1.0)
    fba.reset();
    {
        const g2 = generator.genDisconnectedTrapGraph(32, 0x1E1DE002, alloc);
        const r2 = leiden.runLeiden(&g2, 1.0, 0x5EED0002, alloc);
        if (!r2.all_connected or r2.modularity_q < 0.70) return 0xDEAD0002;
        checksum = mix64(checksum, r2.partition_hash);
        checksum = mix64(checksum, r2.num_comms);
        checksum = mix64(checksum, r2.total_refines);
        checksum = mix64(checksum, @bitCast(@as(i64, @intFromFloat(@round(r2.modularity_q * 1_000_000.0)))));
    }

    // 3. Multi-scale hierarchical ring of cliques (6 macro x 4 cliques x 32 nodes = 768 nodes)
    // Run at two resolutions: gamma = 1.0 (fine cliques) and gamma = 0.15 (macro superclusters)
    fba.reset();
    {
        const g3 = generator.genHierarchicalRingOfCliques(6, 4, 32, 0x1E1DE003, alloc);
        const r3_fine = leiden.runLeiden(&g3, 1.0, 0x5EED0003, alloc);
        const r3_coarse = leiden.runLeiden(&g3, 0.15, 0x5EED0004, alloc);
        if (!r3_fine.all_connected or !r3_coarse.all_connected) return 0xDEAD0003;
        if (r3_fine.num_comms <= r3_coarse.num_comms) return 0xDEAD0004;

        checksum = mix64(checksum, r3_fine.partition_hash);
        checksum = mix64(checksum, r3_coarse.partition_hash);
        checksum = mix64(checksum, r3_fine.num_comms);
        checksum = mix64(checksum, r3_coarse.num_comms);
        checksum = mix64(checksum, r3_fine.total_moves + r3_coarse.total_moves);
    }

    return checksum;
}
