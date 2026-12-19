const std = @import("std");
const types = @import("types.zig");
const FrameYuv = types.FrameYuv;
const Plane = types.Plane;
const MotionField = types.MotionField;
const NUM_NEIGHBORS = types.NUM_NEIGHBORS;

pub const MctfReport = struct {
    mse_noisy_y_q8: u64,
    mse_temporal_y_q8: u64,
    mse_final_y_q8: u64,
    mse_noisy_c_q8: u64,
    mse_final_c_q8: u64,
    digest: u64,
};

pub fn computePlaneMseQ8(ref: Plane, est: Plane) u64 {
    var acc: f64 = 0.0;
    for (0..ref.data.len) |i| {
        const d: f64 = @as(f64, est.data[i]) - @as(f64, ref.data[i]);
        acc += d * d;
    }
    const mse = acc / @as(f64, @floatFromInt(ref.data.len));
    return @intFromFloat(@round(mse * 256.0));
}

fn feedPlane(blake: *std.crypto.hash.Blake3, wy: *std.hash.Wyhash, p: Plane) void {
    var chunk: [256]u8 = undefined;
    var idx: usize = 0;
    while (idx < p.data.len) {
        const take = @min(128, p.data.len - idx);
        for (0..take) |k| {
            // Quantize to Q4 fixed-point u16 for deterministic cross-engine hashing
            const q: u16 = @intFromFloat(@round(types.clampByte(p.data[idx + k]) * 16.0));
            std.mem.writeInt(u16, chunk[k * 2 ..][0..2], q, .little);
        }
        blake.update(chunk[0 .. take * 2]);
        wy.update(chunk[0 .. take * 2]);
        idx += take;
    }
}

pub fn digestResults(
    clean_center: FrameYuv,
    noisy_center: FrameYuv,
    temporal_out: FrameYuv,
    final_out: FrameYuv,
    motion_fields: *const [NUM_NEIGHBORS]MotionField,
    sigma_y: f32,
    sigma_c: f32,
) MctfReport {
    const mse_noisy_y = computePlaneMseQ8(clean_center.y, noisy_center.y);
    const mse_temporal_y = computePlaneMseQ8(clean_center.y, temporal_out.y);
    const mse_final_y = computePlaneMseQ8(clean_center.y, final_out.y);

    const mse_noisy_c = (computePlaneMseQ8(clean_center.u, noisy_center.u) +
        computePlaneMseQ8(clean_center.v, noisy_center.v)) / 2;
    const mse_final_c = (computePlaneMseQ8(clean_center.u, final_out.u) +
        computePlaneMseQ8(clean_center.v, final_out.v)) / 2;

    var blake = std.crypto.hash.Blake3.init(.{});
    var wy = std.hash.Wyhash.init(0x5C7F_1029_3847_56AB);

    feedPlane(&blake, &wy, final_out.y);
    feedPlane(&blake, &wy, final_out.u);
    feedPlane(&blake, &wy, final_out.v);

    // Digest estimated motion fields (quarter-pel integer quantized)
    var mv_buf: [8]u8 = undefined;
    for (motion_fields) |mf| {
        for (mf.mvs) |mv| {
            const qvx: i16 = @intFromFloat(@round(mv.vx * 4.0));
            const qvy: i16 = @intFromFloat(@round(mv.vy * 4.0));
            const qconf: u16 = @intFromFloat(@round(std.math.clamp(mv.confidence, 0.0, 1.0) * 1024.0));
            std.mem.writeInt(i16, mv_buf[0..2], qvx, .little);
            std.mem.writeInt(i16, mv_buf[2..4], qvy, .little);
            std.mem.writeInt(u16, mv_buf[4..6], qconf, .little);
            std.mem.writeInt(u16, mv_buf[6..8], 0, .little);
            blake.update(&mv_buf);
            wy.update(&mv_buf);
        }
    }

    const metrics_u64 = [_]u64{
        mse_noisy_y,
        mse_temporal_y,
        mse_final_y,
        mse_noisy_c,
        mse_final_c,
        @intFromFloat(@round(sigma_y * 256.0)),
        @intFromFloat(@round(sigma_c * 256.0)),
    };
    var meta_buf: [8]u8 = undefined;
    for (metrics_u64) |v| {
        std.mem.writeInt(u64, &meta_buf, v, .little);
        blake.update(&meta_buf);
        wy.update(&meta_buf);
    }

    var out_hash: [32]u8 = undefined;
    blake.final(&out_hash);
    const b0 = std.mem.readInt(u64, out_hash[0..8], .little);
    const b1 = std.mem.readInt(u64, out_hash[8..16], .little);
    const w0 = wy.final();

    return .{
        .mse_noisy_y_q8 = mse_noisy_y,
        .mse_temporal_y_q8 = mse_temporal_y,
        .mse_final_y_q8 = mse_final_y,
        .mse_noisy_c_q8 = mse_noisy_c,
        .mse_final_c_q8 = mse_final_c,
        .digest = b0 ^ (b1 *% 0x9E3779B97F4A7C15) ^ w0,
    };
}
