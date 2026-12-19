const std = @import("std");
const scene_mod = @import("scene.zig");
const solver = @import("solver.zig");

const IMG_W: usize = 128;
const IMG_H: usize = 96;

// 8 MiB deterministic static scratch arena (reset cleanly on every benchmark() call)
var g_arena: [8 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

/// Quantize dense flow field to 1/64-pixel fixed-point i16 pairs and hash with Wyhash
/// so the checksum captures the entire spatial flow field deterministically.
fn hashFlowField(seed: u64, flow_x: []const f32, flow_y: []const f32) u64 {
    var hasher = std.hash.Wyhash.init(seed);
    var chunk: [256]u8 = undefined;
    var pos: usize = 0;

    for (flow_x, flow_y) |fx, fy| {
        const qx: i16 = @intFromFloat(std.math.clamp(std.math.round(fx * 64.0), -32000.0, 32000.0));
        const qy: i16 = @intFromFloat(std.math.clamp(std.math.round(fy * 64.0), -32000.0, 32000.0));
        const ux: u16 = @bitCast(qx);
        const uy: u16 = @bitCast(qy);
        chunk[pos] = @truncate(ux);
        chunk[pos + 1] = @truncate(ux >> 8);
        chunk[pos + 2] = @truncate(uy);
        chunk[pos + 3] = @truncate(uy >> 8);
        pos += 4;
        if (pos == chunk.len) {
            hasher.update(&chunk);
            pos = 0;
        }
    }
    if (pos > 0) {
        hasher.update(chunk[0..pos]);
    }
    return hasher.final();
}

export fn benchmark() u64 {
    var checksum: u64 = 0xcbf29ce484222325;

    const params = solver.Params{
        .tau = 0.25,
        .lambda = 0.15,
        .theta = 0.30,
        .epsilon = 0.005,
        .num_scales = 4,
        .nwarps = 4,
        .max_iters_coarse = 35,
        .max_iters_fine = 20,
    };

    // Solve two distinct multi-motion scenes (discontinuous blocks + rotating disk + shear/vortex)
    for (0..2) |scene_idx| {
        var fba = std.heap.FixedBufferAllocator.init(&g_arena);
        const alloc = fba.allocator();

        const sc = scene_mod.generateScene(alloc, IMG_W, IMG_H, @intCast(scene_idx)) catch unreachable;
        const res = solver.solveOpticalFlow(alloc, sc.img0, sc.img1, sc.width, sc.height, params) catch unreachable;
        const metrics = scene_mod.evaluateFlow(res.flow_x, res.flow_y, sc.gt_u, sc.gt_v, sc.width, sc.height);

        const field_hash = hashFlowField(0x5456_4C31_0000_0001 +% @as(u64, scene_idx), res.flow_x, res.flow_y);
        checksum = fnvMix(checksum, field_hash);
        checksum = fnvMix(checksum, res.total_pd_iters);
        checksum = fnvMix(checksum, metrics.discontinuity_edges);

        // Quantized accuracy & physical flow diagnostics (millipixels / milliradians)
        const epe_q: u64 = @intFromFloat(std.math.clamp(std.math.round(metrics.epe_mean * 1000.0), 0.0, 1e9));
        const aae_q: u64 = @intFromFloat(std.math.clamp(std.math.round(metrics.aae_mean * 1000.0), 0.0, 1e9));
        const vort_q: u64 = @intFromFloat(std.math.clamp(std.math.round(metrics.mean_vorticity * 1000.0), 0.0, 1e9));
        const div_q: u64 = @intFromFloat(std.math.clamp(std.math.round(metrics.mean_divergence * 1000.0), 0.0, 1e9));

        checksum = fnvMix(checksum, epe_q);
        checksum = fnvMix(checksum, aae_q);
        checksum = fnvMix(checksum, vort_q);
        checksum = fnvMix(checksum, div_q);
    }

    return checksum;
}
