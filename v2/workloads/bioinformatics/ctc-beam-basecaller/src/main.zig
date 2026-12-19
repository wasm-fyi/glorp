const std = @import("std");
const signal_model = @import("signal_model.zig");
const softmax = @import("softmax.zig");
const beam_search = @import("beam_search.zig");

const NUM_READS: usize = 8;

// 2 MiB fixed scratch arena reset at start of every benchmark() call -> zero leaks, 100% idempotent
var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;
var g_logits: [signal_model.NUM_FRAMES][softmax.NUM_CLASSES]f32 = undefined;

inline fn fnv64(h: u64, val: u64) u64 {
    return (h ^ val) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    var hash: u64 = 14695981039346656037;

    for (0..NUM_READS) |r| {
        fba.reset();
        signal_model.synthesizeReadLogits(r, &g_logits);

        const decoded = beam_search.decodeCtcBeam(fba.allocator(), &g_logits) catch {
            return 0xDEAD0001;
        };

        hash = fnv64(hash, decoded.seq_len);
        const q_hdr = softmax.quantizeQuadI32(.{
            decoded.top_log_prob * 100.0,
            decoded.mean_q * 100.0,
            0.0,
            0.0,
        });
        hash = fnv64(hash, @as(u32, @bitCast(q_hdr[0])));
        hash = fnv64(hash, @as(u32, @bitCast(q_hdr[1])));

        for (0..decoded.seq_len) |i| {
            hash = fnv64(hash, decoded.calls[i]);
            hash = fnv64(hash, @as(u32, @bitCast(decoded.phred_q[i])));
        }
    }

    return hash;
}
