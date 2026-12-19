const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;

pub const QualityStats = struct {
    mse_eedi3_q8: u64,
    mse_linear_q8: u64,
    digest: u64,
};

pub fn computeMseQ8(ref: Plane, recon: Plane) u64 {
    var acc: f64 = 0.0;
    const n = ref.data.len;
    for (0..n) |i| {
        const d: f64 = @as(f64, recon.data[i]) - @as(f64, ref.data[i]);
        acc += d * d;
    }
    const mse = acc / @as(f64, @floatFromInt(n));
    return @intFromFloat(@round(mse * 256.0));
}

// Hashes reconstructed planes + Viterbi path hashes + MSE metrics using
// Zig stdlib Blake3 + Wyhash for cryptographic-strength determinism.
pub fn digestResults(
    planes: []const Plane,
    path_hashes: []const u64,
    mse_eedi3: u64,
    mse_linear: u64,
) QualityStats {
    var blake = std.crypto.hash.Blake3.init(.{});
    var wy = std.hash.Wyhash.init(0xEE01_3D90_1234_5678);

    // Feed quantized pixel planes (Q4 fixed-point u16) into Blake3 & Wyhash
    var chunk: [256]u8 = undefined;
    for (planes) |p| {
        var idx: usize = 0;
        while (idx < p.data.len) {
            const take = @min(128, p.data.len - idx);
            for (0..take) |k| {
                const q: u16 = @intFromFloat(@round(types.clampPixel(p.data[idx + k]) * 16.0));
                std.mem.writeInt(u16, chunk[k * 2 ..][0..2], q, .little);
            }
            blake.update(chunk[0 .. take * 2]);
            wy.update(chunk[0 .. take * 2]);
            idx += take;
        }
    }

    // Feed Viterbi disparity path hashes and quality progression telemetry
    var meta_buf: [8]u8 = undefined;
    for (path_hashes) |ph| {
        std.mem.writeInt(u64, &meta_buf, ph, .little);
        blake.update(&meta_buf);
        wy.update(&meta_buf);
    }

    const improved: u64 = if (mse_eedi3 < mse_linear) 1 else 0;
    std.mem.writeInt(u64, &meta_buf, mse_eedi3, .little);
    blake.update(&meta_buf);
    std.mem.writeInt(u64, &meta_buf, mse_linear, .little);
    blake.update(&meta_buf);
    std.mem.writeInt(u64, &meta_buf, improved, .little);
    blake.update(&meta_buf);

    var out_hash: [32]u8 = undefined;
    blake.final(&out_hash);

    const b0 = std.mem.readInt(u64, out_hash[0..8], .little);
    const b1 = std.mem.readInt(u64, out_hash[8..16], .little);
    const w0 = wy.final();

    return .{
        .mse_eedi3_q8 = mse_eedi3,
        .mse_linear_q8 = mse_linear,
        .digest = b0 ^ (b1 *% 0x9E3779B97F4A7C15) ^ w0,
    };
}
