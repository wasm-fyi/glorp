const std = @import("std");
const types = @import("types.zig");

pub const MAX_EDGES = types.NUM_FRAMES * (types.NUM_FRAMES - 1) / 2;

pub const OverlapGraph = struct {
    edges: [MAX_EDGES]types.OverlapEdge,
    count: usize,
};

// Discovers all pairwise overlapping frame rectangles & computes mean overlap intensities
pub fn buildOverlapGraph(frames: *const [types.NUM_FRAMES]types.WarpedFrame) OverlapGraph {
    var graph: OverlapGraph = .{ .edges = undefined, .count = 0 };

    for (0..types.NUM_FRAMES) |i| {
        for (i + 1..types.NUM_FRAMES) |j| {
            const a = &frames[i];
            const b = &frames[j];

            const x0 = @max(a.roi.x0, b.roi.x0);
            const y0 = @max(a.roi.y0, b.roi.y0);
            const x1 = @min(a.roi.x0 + @as(i32, @intCast(a.roi.w)), b.roi.x0 + @as(i32, @intCast(b.roi.w)));
            const y1 = @min(a.roi.y0 + @as(i32, @intCast(a.roi.h)), b.roi.y0 + @as(i32, @intCast(b.roi.h)));

            if (x1 <= x0 or y1 <= y0) continue;
            const ow: usize = @intCast(x1 - x0);
            const oh: usize = @intCast(y1 - y0);

            var count: usize = 0;
            var sum_a: f64 = 0.0;
            var sum_b: f64 = 0.0;

            for (0..oh) |dy| {
                const gy = y0 + @as(i32, @intCast(dy));
                const ay: usize = @intCast(gy - a.roi.y0);
                const by: usize = @intCast(gy - b.roi.y0);
                const a_row = ay * a.roi.w;
                const b_row = by * b.roi.w;

                for (0..ow) |dx| {
                    const gx = x0 + @as(i32, @intCast(dx));
                    const ax: usize = @intCast(gx - a.roi.x0);
                    const bx: usize = @intCast(gx - b.roi.x0);
                    const ia = a_row + ax;
                    const ib = b_row + bx;
                    if (a.valid[ia] != 0 and b.valid[ib] != 0) {
                        const la = 0.299 * a.img.r[ia] + 0.587 * a.img.g[ia] + 0.114 * a.img.b[ia];
                        const lb = 0.299 * b.img.r[ib] + 0.587 * b.img.g[ib] + 0.114 * b.img.b[ib];
                        sum_a += la;
                        sum_b += lb;
                        count += 1;
                    }
                }
            }

            if (count > 32) {
                graph.edges[graph.count] = .{
                    .a = i,
                    .b = j,
                    .overlap_pixels = count,
                    .mean_a = @floatCast(sum_a / @as(f64, @floatFromInt(count))),
                    .mean_b = @floatCast(sum_b / @as(f64, @floatFromInt(count))),
                    .x0 = x0,
                    .y0 = y0,
                    .w = ow,
                    .h = oh,
                };
                graph.count += 1;
            }
        }
    }
    return graph;
}

// Brown & Lowe (2007) global gain compensation via SPD Cholesky linear solve
pub fn computeAndApplyGains(
    frames: *[types.NUM_FRAMES]types.WarpedFrame,
    graph: *const OverlapGraph,
) [types.NUM_FRAMES]f32 {
    const N = types.NUM_FRAMES;
    const inv_sigma_n2: f64 = 1.0 / (0.04 * 0.04); // intensity consistency weight
    const inv_sigma_g2: f64 = 1.0 / (0.14 * 0.14); // prior pulling mean gain toward 1.0

    var A: [N][N]f64 = @splat(@splat(0.0));
    var rhs: [N]f64 = @splat(0.0);

    // Prior term: N_total_i * (1 - g_i)^2 / sigma_g^2
    for (0..N) |i| {
        var valid_px: f64 = 0.0;
        for (frames[i].valid) |v| {
            if (v != 0) valid_px += 1.0;
        }
        A[i][i] += valid_px * 0.25 * inv_sigma_g2;
        rhs[i] += valid_px * 0.25 * inv_sigma_g2;
    }

    // Pairwise overlap consistency terms: N_ij * (g_a * I_a - g_b * I_b)^2 / sigma_n^2
    for (0..graph.count) |ei| {
        const e = graph.edges[ei];
        const w_ij: f64 = @as(f64, @floatFromInt(e.overlap_pixels)) * inv_sigma_n2;
        const ia: f64 = e.mean_a;
        const ib: f64 = e.mean_b;

        A[e.a][e.a] += w_ij * ia * ia;
        A[e.b][e.b] += w_ij * ib * ib;
        A[e.a][e.b] -= w_ij * ia * ib;
        A[e.b][e.a] -= w_ij * ia * ib;
    }

    // Cholesky factorization L * L^T = A
    var L: [N][N]f64 = @splat(@splat(0.0));
    for (0..N) |i| {
        for (0..i + 1) |j| {
            var sum = A[i][j];
            for (0..j) |k| {
                sum -= L[i][k] * L[j][k];
            }
            if (i == j) {
                L[i][j] = @sqrt(@max(sum, 1e-12));
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }

    // Forward solve L * y = rhs
    var y: [N]f64 = @splat(0.0);
    for (0..N) |i| {
        var sum = rhs[i];
        for (0..i) |k| sum -= L[i][k] * y[k];
        y[i] = sum / L[i][i];
    }

    // Backward solve L^T * g = y
    var g_sol: [N]f64 = @splat(1.0);
    var ii: usize = N;
    while (ii > 0) {
        ii -= 1;
        var sum = y[ii];
        for (ii + 1..N) |k| sum -= L[k][ii] * g_sol[k];
        g_sol[ii] = sum / L[ii][ii];
    }

    var gains: [N]f32 = undefined;
    for (0..N) |i| {
        gains[i] = types.clampf(@floatCast(g_sol[i]), 0.55, 1.85);
    }

    // Apply SIMD gain compensation with smooth highlight soft-clip to every warped frame
    for (0..N) |i| {
        const gf = gains[i];
        const vg: types.Vec4f = @splat(gf);
        const n = frames[i].img.w * frames[i].img.h;

        var p: usize = 0;
        while (p + 4 <= n) : (p += 4) {
            const vr: types.Vec4f = frames[i].img.r[p..][0..4].*;
            const vgg: types.Vec4f = frames[i].img.g[p..][0..4].*;
            const vb: types.Vec4f = frames[i].img.b[p..][0..4].*;

            frames[i].img.r[p..][0..4].* = types.simdClamp01(vr * vg);
            frames[i].img.g[p..][0..4].* = types.simdClamp01(vgg * vg);
            frames[i].img.b[p..][0..4].* = types.simdClamp01(vb * vg);
        }
        while (p < n) : (p += 1) {
            frames[i].img.r[p] = types.clampf(frames[i].img.r[p] * gf, 0.0, 1.0);
            frames[i].img.g[p] = types.clampf(frames[i].img.g[p] * gf, 0.0, 1.0);
            frames[i].img.b[p] = types.clampf(frames[i].img.b[p] * gf, 0.0, 1.0);
        }

        // Scale gradient magnitudes proportionally so seam costs stay calibrated
        for (0..n) |k| {
            frames[i].grad[k] *= gf;
        }
    }

    return gains;
}
