const std = @import("std");
const types = @import("types.zig");
const FrameRgb = types.FrameRgb;
const FlowField = types.FlowField;
const Plane = types.Plane;

pub const InterpReport = struct {
    mse_interp_q8: u64,
    mse_linear_q8: u64,
    total_holes: u64,
    digest: u64,
};

pub fn computeRgbMseQ8(ref: FrameRgb, est: FrameRgb) u64 {
    var acc: f64 = 0.0;
    const n = ref.r.data.len;
    for (0..n) |i| {
        const dr: f64 = @as(f64, est.r.data[i]) - @as(f64, ref.r.data[i]);
        const dg: f64 = @as(f64, est.g.data[i]) - @as(f64, ref.g.data[i]);
        const db: f64 = @as(f64, est.b.data[i]) - @as(f64, ref.b.data[i]);
        acc += dr * dr + dg * dg + db * db;
    }
    const mse = acc / @as(f64, @floatFromInt(n * 3));
    return @intFromFloat(@round(mse * 256.0));
}

pub fn computeLinearBlendMseQ8(ref: FrameRgb, f0: FrameRgb, f1: FrameRgb) u64 {
    var acc: f64 = 0.0;
    const n = ref.r.data.len;
    for (0..n) |i| {
        const dr: f64 = 0.5 * (@as(f64, f0.r.data[i]) + @as(f64, f1.r.data[i])) - @as(f64, ref.r.data[i]);
        const dg: f64 = 0.5 * (@as(f64, f0.g.data[i]) + @as(f64, f1.g.data[i])) - @as(f64, ref.g.data[i]);
        const db: f64 = 0.5 * (@as(f64, f0.b.data[i]) + @as(f64, f1.b.data[i])) - @as(f64, ref.b.data[i]);
        acc += dr * dr + dg * dg + db * db;
    }
    const mse = acc / @as(f64, @floatFromInt(n * 3));
    return @intFromFloat(@round(mse * 256.0));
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

fn feedFlow(blake: *std.crypto.hash.Blake3, wy: *std.hash.Wyhash, fl: FlowField) void {
    var chunk: [256]u8 = undefined;
    var idx: usize = 0;
    const n = fl.u.data.len;
    while (idx < n) {
        const take = @min(64, n - idx);
        for (0..take) |k| {
            const qu: i16 = @intFromFloat(@round(std.math.clamp(fl.u.data[idx + k], -32.0, 32.0) * 16.0));
            const qv: i16 = @intFromFloat(@round(std.math.clamp(fl.v.data[idx + k], -32.0, 32.0) * 16.0));
            std.mem.writeInt(i16, chunk[k * 4 ..][0..2], qu, .little);
            std.mem.writeInt(i16, chunk[k * 4 + 2 ..][0..2], qv, .little);
        }
        blake.update(chunk[0 .. take * 4]);
        wy.update(chunk[0 .. take * 4]);
        idx += take;
    }
}

pub fn digestResults(
    frame0: FrameRgb,
    frame1: FrameRgb,
    frame_gt_mid: FrameRgb,
    out_t25: FrameRgb,
    out_t50: FrameRgb,
    out_t75: FrameRgb,
    flow_01: FlowField,
    flow_10: FlowField,
    vis0: Plane,
    vis1: Plane,
    total_holes: usize,
) InterpReport {
    const mse_interp = computeRgbMseQ8(frame_gt_mid, out_t50);
    const mse_linear = computeLinearBlendMseQ8(frame_gt_mid, frame0, frame1);

    var blake = std.crypto.hash.Blake3.init(.{});
    var wy = std.hash.Wyhash.init(0xF10B_2048_6012_0F95);

    // Digest all 3 synthesized intermediate frames (t=0.25, 0.50, 0.75)
    for ([_]FrameRgb{ out_t25, out_t50, out_t75 }) |fr| {
        feedPlane(&blake, &wy, fr.r);
        feedPlane(&blake, &wy, fr.g);
        feedPlane(&blake, &wy, fr.b);
    }

    // Digest bidirectional dense flow fields and occlusion visibility masks
    feedFlow(&blake, &wy, flow_01);
    feedFlow(&blake, &wy, flow_10);

    var vis_buf: [2]u8 = undefined;
    var i: usize = 0;
    while (i < vis0.data.len) : (i += 8) {
        const q0: u8 = @intFromFloat(@round(std.math.clamp(vis0.data[i], 0.0, 1.0) * 255.0));
        const q1: u8 = @intFromFloat(@round(std.math.clamp(vis1.data[i], 0.0, 1.0) * 255.0));
        vis_buf[0] = q0;
        vis_buf[1] = q1;
        blake.update(&vis_buf);
        wy.update(&vis_buf);
    }

    const stats = [_]u64{ mse_interp, mse_linear, @intCast(total_holes) };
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
        .mse_interp_q8 = mse_interp,
        .mse_linear_q8 = mse_linear,
        .total_holes = @intCast(total_holes),
        .digest = b0 ^ (b1 *% 0x9E3779B97F4A7C15) ^ w0,
    };
}
