const std = @import("std");
const kalman = @import("kalman_aec.zig");

var arena_buf: [512 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const metrics = kalman.runKalmanAec(fba.allocator()) catch return 0;

    // Invariants: must achieve meaningful single-talk ERLE and preserve near-end double-talk
    if (!std.math.isFinite(metrics.erle_single_talk_db) or
        metrics.erle_single_talk_db < 6.0 or
        !std.math.isFinite(metrics.double_talk_preserved_rms) or
        metrics.double_talk_preserved_rms < 0.05)
    {
        return 0;
    }

    return metrics.residual_checksum;
}
