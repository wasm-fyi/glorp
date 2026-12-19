const std = @import("std");
const workload = @import("workload.zig");

// Static 12 MiB arena in 64-bit linear memory, reset every benchmark() call for 100% idempotency
var g_arena_buf: [12 * 1024 * 1024]u8 align(16) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const s = workload.runColumnarSyncScenario(alloc) catch @trap();

    // Sanity checks on CRDT merge results
    if (s.ops_total < 400 or s.mat.mvr_conflicts < 3 or s.mat.live_seq_elems < 60 or s.mat.counter_sum < 2000) {
        @trap();
    }

    var hasher = std.crypto.hash.Blake3.init(.{});
    const words = [_]u64{
        s.encoded_bytes_total,
        s.final_wire_bytes,
        s.ops_total,
        s.actor_runs_total,
        s.telemetry_q,
        s.bloom_popcount,
        s.mat.live_map_entries,
        s.mat.mvr_conflicts,
        s.mat.live_seq_elems,
        s.mat.tombstones,
        @bitCast(s.mat.counter_sum),
        s.mat.state_hash,
    };
    hasher.update(std.mem.sliceAsBytes(&words));
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
