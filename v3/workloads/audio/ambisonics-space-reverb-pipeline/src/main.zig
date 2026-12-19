const std = @import("std");
const sh = @import("spherical_harmonics.zig");
const fft = @import("fft.zig");
const room = @import("room_acoustics.zig");
const conv = @import("fdl_convolver.zig");

/// Deterministic 2 MiB arena in 64-bit linear memory, reset on every benchmark() call.
var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeTelemetry(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const scaled = std.math.clamp(v * 10000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(scaled));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const fft_engine = fft.Fft256.init();
    const decoder = sh.DualBandDecoder.init();

    // Concert chamber geometry: 14.5m x 10.2m x 7.4m with asymmetric stone/wood surfaces
    const cfg = room.RoomConfig{
        .lx = 14.5,
        .ly = 10.2,
        .lz = 7.4,
        .src_x = 4.2,
        .src_y = 3.6,
        .src_z = 2.1,
        .lis_x = 9.8,
        .lis_y = 6.1,
        .lis_z = 1.7,
        .wall_refl = .{ 0.84, 0.81, 0.79, 0.82, 0.74, 0.86 },
        .air_damp = 0.0085,
    };

    const rir_telemetry = room.buildDirectionalIRMatrix(alloc, cfg, &fft_engine) catch return 0;

    var hasher = std.crypto.hash.Blake3.init(.{});

    // Mix IR construction telemetry into digest
    var hdr_words: [2 + sh.NUM_CH]u32 = undefined;
    hdr_words[0] = rir_telemetry.image_sources_encoded;
    hdr_words[1] = rir_telemetry.direct_delay_samples;
    for (0..sh.NUM_CH) |c| {
        hdr_words[2 + c] = @bitCast(quantizeTelemetry(rir_telemetry.channel_energies[c]));
    }
    hasher.update(std.mem.sliceAsBytes(&hdr_words));

    // Execute the full 16-channel 3rd-order Ambisonics FDL convolution + rotation + binaural decode pipeline
    const stats = conv.runSpatialPipeline(alloc, &fft_engine, &decoder, &hasher) catch return 0;

    var tail_words: [9]u32 = .{
        stats.blocks_rendered,
        stats.limiter_triggers,
        @bitCast(quantizeTelemetry(stats.binaural_rms_l)),
        @bitCast(quantizeTelemetry(stats.binaural_rms_r)),
        @bitCast(quantizeTelemetry(stats.peak_level)),
        @bitCast(quantizeTelemetry(stats.order_energy[0])),
        @bitCast(quantizeTelemetry(stats.order_energy[1])),
        @bitCast(quantizeTelemetry(stats.order_energy[2])),
        @bitCast(quantizeTelemetry(stats.order_energy[3])),
    };
    hasher.update(std.mem.sliceAsBytes(&tail_words));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
