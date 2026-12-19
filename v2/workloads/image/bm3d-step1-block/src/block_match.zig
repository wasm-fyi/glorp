const std = @import("std");
const img = @import("image_gen.zig");
const dh = @import("dct_haar.zig");

pub const GRID_W: usize = img.WIDTH - dh.PATCH_W + 1; // 57
pub const GRID_H: usize = img.HEIGHT - dh.PATCH_W + 1; // 57
pub const NUM_PATCHES: usize = GRID_W * GRID_H; // 3249

pub const SEARCH_RADIUS: usize = 9;
pub const STEP: usize = 3;
pub const LAMBDA_3D: f32 = 2.7;
pub const TAU_MATCH: f32 = 2500.0; // normalized per-pixel SSD threshold scaled by 64

pub const Candidate = struct {
    idx: u16,
    dist: f32,
};

pub const Stage1Stats = struct {
    groups_processed: u32,
    total_matched_patches: u32,
    nonzero_coefs: u32,
};

pub const Workspace = struct {
    patch_dct: [NUM_PATCHES][64]f32,
    group_stack: [dh.MAX_GROUP][64]f32,
    patch_tmp: [64]f32,
    num_buf: [img.PIXELS]f32,
    den_buf: [img.PIXELS]f32,
    candidates: [361]Candidate,
};

/// Precomputes orthonormal 2D-DCT of every 8x8 patch in the noisy image.
fn precomputePatchDcts(noisy: *const [img.PIXELS]f32, ws: *Workspace) void {
    var raw: [64]f32 = undefined;
    for (0..GRID_H) |py| {
        for (0..GRID_W) |px| {
            for (0..8) |dy| {
                const row_off = (py + dy) * img.WIDTH + px;
                @memcpy(raw[dy * 8 ..][0..8], noisy[row_off..][0..8]);
            }
            dh.dct2dForward(&raw, &ws.patch_dct[py * GRID_W + px]);
        }
    }
}

/// Computes Euclidean SSD between two 64-element 2D-DCT patches using SIMD128.
inline fn patchDistSsd(a: *const [64]f32, b: *const [64]f32) f32 {
    var acc0: dh.Vec8 = @splat(0.0);
    var acc1: dh.Vec8 = @splat(0.0);
    inline for (0..4) |i| {
        const off0 = i * 16;
        const off1 = off0 + 8;
        const va0: dh.Vec8 = a[off0..][0..8].*;
        const vb0: dh.Vec8 = b[off0..][0..8].*;
        const va1: dh.Vec8 = a[off1..][0..8].*;
        const vb1: dh.Vec8 = b[off1..][0..8].*;
        const da = va0 - vb0;
        const db = va1 - vb1;
        acc0 += da * da;
        acc1 += db * db;
    }
    return @reduce(.Add, acc0 + acc1) * (1.0 / 64.0);
}

fn floorPow2(n: usize) usize {
    if (n >= 16) return 16;
    if (n >= 8) return 8;
    if (n >= 4) return 4;
    if (n >= 2) return 2;
    return 1;
}

pub fn runBm3dStage1(
    noisy: *const [img.PIXELS]f32,
    denoised: *[img.PIXELS]f32,
    sigma: f32,
    ws: *Workspace,
) Stage1Stats {
    @memset(&ws.num_buf, 0.0);
    @memset(&ws.den_buf, 0.0);

    precomputePatchDcts(noisy, ws);

    const thresh: f32 = LAMBDA_3D * sigma;
    const v_thresh: dh.Vec4 = @splat(thresh);
    const v_neg_thresh: dh.Vec4 = @splat(-thresh);
    const v_zero: dh.Vec4 = @splat(0.0);

    var stats = Stage1Stats{
        .groups_processed = 0,
        .total_matched_patches = 0,
        .nonzero_coefs = 0,
    };

    var ry: usize = 0;
    while (ry < GRID_H) : (ry += STEP) {
        var rx: usize = 0;
        while (rx < GRID_W) : (rx += STEP) {
            const ref_idx = ry * GRID_W + rx;
            const ref_patch = &ws.patch_dct[ref_idx];

            const y_min = if (ry > SEARCH_RADIUS) ry - SEARCH_RADIUS else 0;
            const y_max = @min(GRID_H - 1, ry + SEARCH_RADIUS);
            const x_min = if (rx > SEARCH_RADIUS) rx - SEARCH_RADIUS else 0;
            const x_max = @min(GRID_W - 1, rx + SEARCH_RADIUS);

            var count: usize = 0;
            for (y_min..y_max + 1) |cy| {
                for (x_min..x_max + 1) |cx| {
                    const cidx = cy * GRID_W + cx;
                    const dist = if (cidx == ref_idx) 0.0 else patchDistSsd(ref_patch, &ws.patch_dct[cidx]);
                    if (cidx == ref_idx or dist <= TAU_MATCH) {
                        ws.candidates[count] = .{
                            .idx = @intCast(cidx),
                            .dist = dist,
                        };
                        count += 1;
                    }
                }
            }

            // Sort candidates ascending by SSD distance (using std.sort.pdq)
            std.sort.pdq(Candidate, ws.candidates[0..count], {}, struct {
                fn lessThan(_: void, a: Candidate, b: Candidate) bool {
                    return a.dist < b.dist;
                }
            }.lessThan);

            const group_n = floorPow2(@min(count, dh.MAX_GROUP));
            for (0..group_n) |g| {
                const pidx = ws.candidates[g].idx;
                ws.group_stack[g] = ws.patch_dct[pidx];
            }

            // Forward 1D Haar across the 3rd dimension of the 3D group
            if (group_n > 1) {
                dh.haar1dForwardGroup(&ws.group_stack, group_n);
            }

            // Collaborative hard-thresholding (preserving DC component (0,0,0))
            var nonzero: u32 = 0;
            for (0..group_n) |g| {
                var k: usize = 0;
                while (k < 64) : (k += 4) {
                    const vec: dh.Vec4 = ws.group_stack[g][k..][0..4].*;
                    const keep = (vec >= v_thresh) | (vec <= v_neg_thresh);
                    var masked = @select(f32, keep, vec, v_zero);
                    if (g == 0 and k == 0) {
                        masked[0] = vec[0]; // Always preserve group DC
                    }
                    ws.group_stack[g][k..][0..4].* = masked;
                    inline for (0..4) |lane| {
                        if (masked[lane] != 0.0) nonzero += 1;
                    }
                }
            }
            if (nonzero == 0) nonzero = 1;

            // Adaptive Wiener/hard-threshold aggregation weight
            const weight: f32 = 1.0 / (@as(f32, @floatFromInt(nonzero)));

            // Inverse 1D Haar across group
            if (group_n > 1) {
                dh.haar1dInverseGroup(&ws.group_stack, group_n);
            }

            // Inverse 2D DCT and Kaiser-weighted patch aggregation
            for (0..group_n) |g| {
                dh.dct2dInverse(&ws.group_stack[g], &ws.patch_tmp);
                const pidx: usize = ws.candidates[g].idx;
                const py = pidx / GRID_W;
                const px = pidx % GRID_W;

                for (0..8) |dy| {
                    const dst_off = (py + dy) * img.WIDTH + px;
                    const k_off = dy * 8;
                    inline for (0..2) |half| {
                        const off = half * 4;
                        const pvec: dh.Vec4 = ws.patch_tmp[k_off + off ..][0..4].*;
                        const kvec: dh.Vec4 = dh.KAISER8[k_off + off ..][0..4].*;
                        const wvec: dh.Vec4 = @splat(weight);
                        const kw = kvec * wvec;

                        const old_n: dh.Vec4 = ws.num_buf[dst_off + off ..][0..4].*;
                        const old_d: dh.Vec4 = ws.den_buf[dst_off + off ..][0..4].*;
                        ws.num_buf[dst_off + off ..][0..4].* = old_n + pvec * kw;
                        ws.den_buf[dst_off + off ..][0..4].* = old_d + kw;
                    }
                }
            }

            stats.groups_processed += 1;
            stats.total_matched_patches += @intCast(group_n);
            stats.nonzero_coefs += nonzero;
        }
    }

    // Normalize aggregated pixels (fallback to noisy if any boundary pixel missed)
    for (0..img.PIXELS) |i| {
        const d = ws.den_buf[i];
        denoised[i] = if (d > 1.0e-7) std.math.clamp(ws.num_buf[i] / d, 0.0, 255.0) else noisy[i];
    }

    return stats;
}
