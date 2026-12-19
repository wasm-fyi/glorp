const std = @import("std");
const dag = @import("dag.zig");
const sync = @import("sync.zig");

// Static 8 MiB arena in 64-bit linear memory, reset on every benchmark() call
var g_arena_buf: [8 * 1024 * 1024]u8 align(16) = undefined;

fn runMerkleCrdtWorkload(alloc: std.mem.Allocator) !u64 {
    const num_replicas = 5;
    var replicas: [num_replicas]sync.Replica = undefined;
    for (0..num_replicas) |r| {
        replicas[r] = try sync.Replica.init(alloc, @intCast(r + 1));
    }

    // Phase 1: Shared genesis block seeded across all 5 edge PoP replicas
    const g_node = blk: {
        const cid = dag.computeCid(&.{}, 0, .kv_put, 1, 100, 42, 0);
        break :blk dag.DagNode{
            .cid = cid,
            .parents = std.mem.zeroes([dag.MAX_PARENTS]dag.Cid),
            .parent_count = 0,
            .replica_id = 0,
            .op_kind = .kv_put,
            .lamport = 1,
            .key_id = 100,
            .value = 42,
            .seq = 0,
        };
    };
    for (&replicas) |*rep| {
        _ = try rep.store.put(g_node);
        try rep.state.applyNode(&g_node);
    }

    var stats = sync.SyncStats{ .blocks_exchanged = 0, .causal_merges = 0 };

    // Phase 2: 4 epochs of concurrent branching writes, partial gossip syncs, and partition heals
    var prng = std.Random.DefaultPrng.init(0x73696e676c653634);
    const rng = prng.random();

    for (0..4) |epoch| {
        for (&replicas, 0..) |*rep, ridx| {
            const ops_this_epoch: usize = 20 + ridx * 3;
            for (0..ops_this_epoch) |step| {
                const pick = rng.intRangeLessThan(u8, 0, 5);
                const key_id: u32 = @intCast((step * 7 + ridx * 3 + epoch * 5) % 48 + 1);
                switch (pick) {
                    0 => _ = try rep.appendLocalOp(.kv_put, key_id, @intCast(epoch * 1000 + step * 13 + ridx)),
                    1 => _ = try rep.appendLocalOp(.kv_del, (key_id % 16) + 1, 0),
                    2 => _ = try rep.appendLocalOp(.counter_add, (key_id % 8) + 1, @as(i64, @intCast((step % 9) + 1)) - 2),
                    3 => _ = try rep.appendLocalOp(.set_add, (key_id % 24) + 100, 1),
                    else => _ = try rep.appendLocalOp(.set_remove, (key_id % 12) + 100, 0),
                }
            }
        }

        // Partial ring gossip on odd epochs, full mesh star sync on even epochs
        if (epoch % 2 == 0) {
            for (0..num_replicas) |i| {
                const next = (i + 1) % num_replicas;
                try sync.syncReplicas(alloc, &replicas[next], &replicas[i], &stats);
            }
        } else {
            for (1..num_replicas) |i| {
                try sync.syncReplicas(alloc, &replicas[0], &replicas[i], &stats);
            }
            for (1..num_replicas) |i| {
                try sync.syncReplicas(alloc, &replicas[i], &replicas[0], &stats);
            }
        }
    }

    // Phase 3: Final full convergence sync across all replicas (without extra merge_nop divergence)
    // First exchange all blocks into replica 0, then broadcast replica 0's complete DAG to 1..4
    for (1..num_replicas) |i| {
        try sync.syncReplicas(alloc, &replicas[0], &replicas[i], &stats);
    }
    for (1..num_replicas) |i| {
        try sync.syncReplicas(alloc, &replicas[i], &replicas[0], &stats);
    }

    // Verify Strong Eventual Consistency: every replica must converge to the exact same CRDT digest!
    const digest0 = replicas[0].state.canonicalDigest();
    for (1..num_replicas) |i| {
        const di = replicas[i].state.canonicalDigest();
        if (di != digest0) return error.ConvergenceMismatch;
    }

    if (stats.blocks_exchanged < 300 or replicas[0].store.nodes.items.len < 400) {
        return error.InsufficientDagWork;
    }

    var hasher = std.crypto.hash.Blake3.init(.{});
    const summary = [_]u64{
        digest0,
        stats.blocks_exchanged,
        stats.causal_merges,
        replicas[0].store.nodes.items.len,
        replicas[0].store.heads.items.len,
        replicas[0].state.kv.items.len,
        replicas[0].state.set_elems.items.len,
        replicas[0].state.counters.items.len,
    };
    hasher.update(std.mem.sliceAsBytes(&summary));
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.mem.readInt(u64, out[0..8], .little);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runMerkleCrdtWorkload(fba.allocator()) catch @trap();
}
