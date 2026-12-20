const std = @import("std");
const field = @import("field.zig");
const lorenzo = @import("lorenzo.zig");

// Fixed static arena for ReleaseSafe zero-import execution, reset every call.
var arena_buf: [768 * 1024]u8 align(16) = undefined;

fn runSelfTestKat(
    src: []f32,
    recon: []f32,
    decoded: []f32,
    bins_scratch: []u16,
    stream: *lorenzo.CompressedStream,
) bool {
    // 1. Exact linear plane z = 0.25*x + 0.5*y - 10.0 (1st-order Lorenzo has ~0 error)
    for (0..field.HEIGHT) |y| {
        for (0..field.WIDTH) |x| {
            src[y * field.WIDTH + x] = 0.25 * @as(f32, @floatFromInt(x)) +
                0.5 * @as(f32, @floatFromInt(y)) - 10.0;
        }
    }
    var stats = lorenzo.compress2D(src, recon, stream, 1e-3);
    lorenzo.decompress2D(stream, bins_scratch, decoded);
    lorenzo.scanResidualsSimd(src, decoded, 1e-3, &stats);
    if (stats.error_violations != 0 or stats.outlier_count > 4) return false;
    for (0..field.TOTAL) |i| {
        if (recon[i] != decoded[i]) return false;
    }

    // 2. Quadratic surface z = 0.01*x^2 - 0.02*x*y + 0.015*y^2 + deliberate outlier
    for (0..field.HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..field.WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            src[y * field.WIDTH + x] = 0.01 * fx * fx - 0.02 * fx * fy + 0.015 * fy * fy;
        }
    }
    src[64 * field.WIDTH + 64] += 50000.0;

    stats = lorenzo.compress2D(src, recon, stream, 5e-4);
    lorenzo.decompress2D(stream, bins_scratch, decoded);
    lorenzo.scanResidualsSimd(src, decoded, 5e-4, &stats);
    if (stats.error_violations != 0 or stats.outlier_count == 0) return false;
    if (decoded[64 * field.WIDTH + 64] != src[64 * field.WIDTH + 64]) return false;

    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const src = alloc.alloc(f32, field.TOTAL) catch return 0xDEAD_0001;
    const recon = alloc.alloc(f32, field.TOTAL) catch return 0xDEAD_0002;
    const decoded = alloc.alloc(f32, field.TOTAL) catch return 0xDEAD_0003;
    const bins_scratch = alloc.alloc(u16, field.TOTAL) catch return 0xDEAD_0004;

    var stream = lorenzo.CompressedStream{
        .tile_modes = alloc.alloc(u8, lorenzo.NUM_TILES) catch return 0xDEAD_0005,
        .bins = alloc.alloc(u16, field.TOTAL) catch return 0xDEAD_0006,
        .outliers = alloc.alloc(f32, field.TOTAL) catch return 0xDEAD_0007,
        .outlier_count = 0,
        .packed_bytes = alloc.alloc(u8, field.TOTAL * 3 + 64) catch return 0xDEAD_0008,
        .packed_len = 0,
        .abs_eb = 0.0,
    };

    const src_arr: *[field.TOTAL]f32 = @ptrCast(src.ptr);

    if (!runSelfTestKat(src, recon, decoded, bins_scratch, &stream)) {
        return 0xDEAD_0010;
    }

    var hasher = std.hash.Fnv1a_64.init();
    const error_bounds = [_]f32{ 5e-3, 1e-3, 2.5e-4 };

    for (0..3) |case_idx| {
        switch (case_idx) {
            0 => field.fillVortexField(src_arr),
            1 => field.fillShockOutlierField(src_arr),
            else => field.fillWaveTurbulenceField(src_arr),
        }

        for (error_bounds) |eb| {
            var stats = lorenzo.compress2D(src, recon, &stream, eb);
            lorenzo.decompress2D(&stream, bins_scratch, decoded);
            lorenzo.scanResidualsSimd(src, decoded, eb, &stats);

            if (stats.error_violations != 0) {
                return 0xDEAD_0020 +% @as(u64, case_idx);
            }
            for (0..field.TOTAL) |i| {
                if (recon[i] != decoded[i]) {
                    return 0xDEAD_0030 +% @as(u64, case_idx);
                }
            }

            hasher.update(std.mem.asBytes(&stats.compressed_bytes));
            hasher.update(std.mem.asBytes(&stats.outlier_count));
            hasher.update(std.mem.asBytes(&stats.order1_tiles));
            hasher.update(std.mem.asBytes(&stats.order2_tiles));
            hasher.update(std.mem.asBytes(&stats.simd_residual_checksum));
            hasher.update(stream.packed_bytes[0..stream.packed_len]);

            // Sample reconstructed floats deterministically
            var idx: usize = 0;
            while (idx < field.TOTAL) : (idx += 29) {
                const q: i32 = @intFromFloat(@min(@max(decoded[idx] * 1024.0, -1_000_000.0), 1_000_000.0));
                hasher.update(std.mem.asBytes(&q));
            }
        }
    }

    return hasher.final();
}
