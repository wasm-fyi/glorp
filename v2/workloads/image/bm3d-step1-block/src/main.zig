const std = @import("std");
const img = @import("image_gen.zig");
const bm = @import("block_match.zig");

var g_clean: [img.PIXELS]f32 = undefined;
var g_noisy: [img.PIXELS]f32 = undefined;
var g_denoised: [img.PIXELS]f32 = undefined;
var g_ws: bm.Workspace = undefined;

inline fn fnv1a64(h_in: u64, v_in: u64) u64 {
    var h = h_in;
    var v = v_in;
    inline for (0..8) |_| {
        h ^= (v & 0xFF);
        h *%= 1099511628211;
        v >>= 8;
    }
    return h;
}

export fn benchmark() u64 {
    var h: u64 = 14695981039346656037;

    const sigmas = [_]f32{ 20.0, 30.0 };
    const seeds = [_]u64{ 0x9e3779b97f4a7c15, 0x243f6a8885a308d3 };

    for (0..2) |run| {
        img.synthesizeTestImages(&g_clean, &g_noisy, sigmas[run], seeds[run]);
        const mse_noisy = img.computeMse(&g_clean, &g_noisy);

        const stats = bm.runBm3dStage1(&g_noisy, &g_denoised, sigmas[run], &g_ws);
        const mse_denoised = img.computeMse(&g_clean, &g_denoised);

        // BM3D Stage-1 must strictly reduce MSE significantly on structured test images
        if (!(mse_denoised < mse_noisy * 0.6)) {
            return 0xDEAD0001 | @as(u64, @intCast(run));
        }

        h = fnv1a64(h, stats.groups_processed);
        h = fnv1a64(h, stats.total_matched_patches);
        h = fnv1a64(h, stats.nonzero_coefs);

        // Quantize denoised pixels to 1/16 gray-level fixed point for exact bit-for-bit hashing
        for (0..img.PIXELS) |i| {
            const q: u32 = @intFromFloat(@round(g_denoised[i] * 16.0));
            h = fnv1a64(h, q);
        }

        const q_mse: u32 = @intFromFloat(@round(mse_denoised * 100.0));
        h = fnv1a64(h, q_mse);
    }

    return h;
}
