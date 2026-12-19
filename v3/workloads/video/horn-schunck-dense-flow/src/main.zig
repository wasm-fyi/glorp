const std = @import("std");
const types = @import("types.zig");
const deriv = @import("derivatives.zig");
const sor = @import("sor.zig");

extern fn flow_mem_reset() void;

// 2 MiB Memory64 linear-memory arena reset on every benchmark() invocation
var arena_mem: [2 * 1024 * 1024]u8 align(16) = undefined;

fn synthFramePair(img0: []f32, img1: []f32, seq: usize) void {
    const w = types.BASE_W;
    const h = types.BASE_H;
    const cx: f32 = @as(f32, @floatFromInt(w)) * 0.5;
    const cy: f32 = @as(f32, @floatFromInt(h)) * 0.5;
    const sf: f32 = @floatFromInt(seq);

    const pan_x: f32 = 1.4 - sf * 0.5;
    const pan_y: f32 = 0.9 + sf * 0.4;
    const swirl: f32 = 0.035 + sf * 0.015;

    for (0..h) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..w) |x| {
            const fx: f32 = @floatFromInt(x);
            const val0 = 128.0 +
                46.0 * @sin(fx * 0.19) * @cos(fy * 0.17) +
                26.0 * @cos((fx + fy) * 0.27) +
                16.0 * @sin((fx - cx) * 0.35);
            img0[y * w + x] = val0;

            // Vortex + translation inverse warp
            const dx = fx - cx;
            const dy = fy - cy;
            const r2 = dx * dx + dy * dy;
            const ang = swirl * @exp(-r2 / 1400.0);
            const wx = fx - pan_x - ang * dy;
            const wy = fy - pan_y + ang * dx;

            const val1 = 128.0 +
                46.0 * @sin(wx * 0.19) * @cos(wy * 0.17) +
                26.0 * @cos((wx + wy) * 0.27) +
                16.0 * @sin((wx - cx) * 0.35);
            img1[y * w + x] = val1;
        }
    }
}

fn mix64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn runPipeline() !u64 {
    flow_mem_reset();

    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();
    var ws = try types.HsWorkspace.alloc(alloc);

    const params = types.HsParams{};
    var digest: u64 = 14695981039346656037;

    for (0..2) |seq| {
        synthFramePair(ws.pyr0[0..types.BASE_PIX], ws.pyr1[0..types.BASE_PIX], seq);
        deriv.buildPyramid(ws.pyr0, ws.horiz);
        deriv.buildPyramid(ws.pyr1, ws.horiz);

        const energy = sor.runMultiScaleHornSchunck(&ws, params, @intCast(seq));

        var sum_u: i64 = 0;
        var sum_v: i64 = 0;
        for (0..types.BASE_PIX) |i| {
            const qu: i32 = @intFromFloat(ws.u_ping[i] * 256.0);
            const qv: i32 = @intFromFloat(ws.v_ping[i] * 256.0);
            sum_u += qu;
            sum_v += qv;
            ws.q_buf[i] = (qu << 16) ^ (qv & 0xFFFF);
        }

        var blake_out: [32]u8 = undefined;
        std.crypto.hash.Blake3.hash(std.mem.sliceAsBytes(ws.q_buf), &blake_out, .{});
        const h64 = std.mem.readInt(u64, blake_out[0..8], .little);
        const h64_hi = std.mem.readInt(u64, blake_out[8..16], .little);

        digest = mix64(digest, h64);
        digest = mix64(digest, h64_hi);
        digest = mix64(digest, @bitCast(sum_u));
        digest = mix64(digest, @bitCast(sum_v));
        digest = mix64(digest, @intCast(@as(i64, @intFromFloat(energy * 100.0))));
    }

    return digest;
}

export fn benchmark() u64 {
    return runPipeline() catch @trap();
}
