const std = @import("std");
const types = @import("types.zig");
const FrameYcc = types.FrameYcc;
const Plane = types.Plane;
const DistanceLut = types.DistanceLut;

pub const NlmReport = struct {
    mse_noisy_y_q8: u64,
    mse_stage1_y_q8: u64,
    mse_final_y_q8: u64,
    mse_noisy_c_q8: u64,
    mse_final_c_q8: u64,
    ssim_noisy_q12: u64,
    ssim_final_q12: u64,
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

// Computes authentic 8x8 windowed Structural Similarity Index (SSIM) in Q12 fixed-point [0..4096]
pub fn computeWindowedSsimQ12(ref: Plane, est: Plane) u64 {
    const c1: f64 = (0.01 * 255.0) * (0.01 * 255.0);
    const c2: f64 = (0.03 * 255.0) * (0.03 * 255.0);

    var ssim_sum: f64 = 0.0;
    var blocks: usize = 0;

    var by: usize = 0;
    while (by + 8 <= ref.h) : (by += 8) {
        var bx: usize = 0;
        while (bx + 8 <= ref.w) : (bx += 8) {
            var sx: f64 = 0.0;
            var sy: f64 = 0.0;
            var sxx: f64 = 0.0;
            var syy: f64 = 0.0;
            var sxy: f64 = 0.0;

            for (0..8) |dy| {
                const r_row = ref.rowConst(by + dy)[bx .. bx + 8];
                const e_row = est.rowConst(by + dy)[bx .. bx + 8];
                for (0..8) |dx| {
                    const vx: f64 = r_row[dx];
                    const vy: f64 = e_row[dx];
                    sx += vx;
                    sy += vy;
                    sxx += vx * vx;
                    syy += vy * vy;
                    sxy += vx * vy;
                }
            }

            const n: f64 = 64.0;
            const mx = sx / n;
            const my = sy / n;
            const vx = @max(0.0, sxx / n - mx * mx);
            const vy = @max(0.0, syy / n - my * my);
            const vxy = sxy / n - mx * my;

            const num = (2.0 * mx * my + c1) * (2.0 * vxy + c2);
            const den = (mx * mx + my * my + c1) * (vx + vy + c2);
            ssim_sum += num / den;
            blocks += 1;
        }
    }

    const mean_ssim = std.math.clamp(ssim_sum / @as(f64, @floatFromInt(blocks)), 0.0, 1.0);
    return @intFromFloat(@round(mean_ssim * 4096.0));
}

fn feedPlane(blake: *std.crypto.hash.Blake3, wy: *std.hash.Wyhash, p: Plane) void {
    var chunk: [256]u8 = undefined;
    var idx: usize = 0;
    while (idx < p.data.len) {
        const take = @min(128, p.data.len - idx);
        for (0..take) |k| {
            const q: u16 = @intFromFloat(@round(types.clampByte(p.data[idx + k]) * 16.0));
            std.mem.writeInt(u16, chunk[k * 2 ..][0..2], q, .little);
        }
        blake.update(chunk[0 .. take * 2]);
        wy.update(chunk[0 .. take * 2]);
        idx += take;
    }
}

pub fn digestResults(
    clean_center: FrameYcc,
    noisy_center: FrameYcc,
    stage1_out: FrameYcc,
    final_out: FrameYcc,
    acc_w: Plane,
    lut: DistanceLut,
    sigma_y: f32,
    sigma_c: f32,
) NlmReport {
    const mse_noisy_y = computePlaneMseQ8(clean_center.y, noisy_center.y);
    const mse_stage1_y = computePlaneMseQ8(clean_center.y, stage1_out.y);
    const mse_final_y = computePlaneMseQ8(clean_center.y, final_out.y);
    const mse_noisy_c = (computePlaneMseQ8(clean_center.cb, noisy_center.cb) +
        computePlaneMseQ8(clean_center.cr, noisy_center.cr)) / 2;
    const mse_final_c = (computePlaneMseQ8(clean_center.cb, final_out.cb) +
        computePlaneMseQ8(clean_center.cr, final_out.cr)) / 2;
    const ssim_noisy = computeWindowedSsimQ12(clean_center.y, noisy_center.y);
    const ssim_final = computeWindowedSsimQ12(clean_center.y, final_out.y);

    var blake = std.crypto.hash.Blake3.init(.{});
    var wy = std.hash.Wyhash.init(0x91A3_5E42_C0DE_7711);

    feedPlane(&blake, &wy, final_out.y);
    feedPlane(&blake, &wy, final_out.cb);
    feedPlane(&blake, &wy, final_out.cr);

    // Sample weight-density map & LUT telemetry
    var buf4: [4]u8 = undefined;
    var i: usize = 0;
    while (i < acc_w.data.len) : (i += 16) {
        const qw: u32 = @intFromFloat(@round(std.math.clamp(acc_w.data[i], 0.0, 512.0) * 64.0));
        std.mem.writeInt(u32, &buf4, qw, .little);
        blake.update(&buf4);
        wy.update(&buf4);
    }
    var j: usize = 0;
    while (j < lut.table.len) : (j += 32) {
        const ql: u32 = @intFromFloat(@round(std.math.clamp(lut.table[j], 0.0, 1.0) * 65535.0));
        std.mem.writeInt(u32, &buf4, ql, .little);
        blake.update(&buf4);
    }

    const stats = [_]u64{
        mse_noisy_y,
        mse_stage1_y,
        mse_final_y,
        mse_noisy_c,
        mse_final_c,
        ssim_noisy,
        ssim_final,
        @intFromFloat(@round(sigma_y * 256.0)),
        @intFromFloat(@round(sigma_c * 256.0)),
    };
    var buf8: [8]u8 = undefined;
    for (stats) |s| {
        std.mem.writeInt(u64, &buf8, s, .little);
        blake.update(&buf8);
        wy.update(&buf8);
    }

    var out_hash: [32]u8 = undefined;
    blake.final(&out_hash);
    const b0 = std.mem.readInt(u64, out_hash[0..8], .little);
    const b1 = std.mem.readInt(u64, out_hash[8..16], .little);
    const w0 = wy.final();

    return .{
        .mse_noisy_y_q8 = mse_noisy_y,
        .mse_stage1_y_q8 = mse_stage1_y,
        .mse_final_y_q8 = mse_final_y,
        .mse_noisy_c_q8 = mse_noisy_c,
        .mse_final_c_q8 = mse_final_c,
        .ssim_noisy_q12 = ssim_noisy,
        .ssim_final_q12 = ssim_final,
        .digest = b0 ^ (b1 *% 0x9E3779B97F4A7C15) ^ w0,
    };
}
