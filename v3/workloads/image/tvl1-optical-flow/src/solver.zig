const std = @import("std");
const pyr = @import("pyramid.zig");

const Vec4f = pyr.Vec4f;

pub const Params = struct {
    tau: f32 = 0.25, // Dual step size (<= 0.25 for stability)
    lambda: f32 = 0.15, // Data fidelity weight (L1 term)
    theta: f32 = 0.30, // Coupling weight between primal u and auxiliary v
    epsilon: f32 = 0.005, // Convergence tolerance on RMS flow change
    num_scales: usize = 4, // Coarse-to-fine pyramid scales
    nwarps: usize = 4, // Outer warping linearizations per scale
    max_iters_coarse: usize = 35,
    max_iters_fine: usize = 20,
};

pub const SolveResult = struct {
    flow_x: []f32,
    flow_y: []f32,
    total_pd_iters: u32,
    final_residual: f32,
};

/// 9-element sorting network for fast branchless 3x3 median filtering of optical flow.
inline fn median9(vals: [9]f32) f32 {
    var a = vals;
    const swap = struct {
        inline fn s(arr: *[9]f32, i: usize, j: usize) void {
            const x = arr[i];
            const y = arr[j];
            arr[i] = @min(x, y);
            arr[j] = @max(x, y);
        }
    }.s;

    swap(&a, 1, 2);
    swap(&a, 4, 5);
    swap(&a, 7, 8);
    swap(&a, 0, 1);
    swap(&a, 3, 4);
    swap(&a, 6, 7);
    swap(&a, 1, 2);
    swap(&a, 4, 5);
    swap(&a, 7, 8);
    swap(&a, 0, 3);
    swap(&a, 5, 8);
    swap(&a, 4, 7);
    swap(&a, 3, 6);
    swap(&a, 1, 4);
    swap(&a, 2, 5);
    swap(&a, 4, 7);
    swap(&a, 4, 2);
    swap(&a, 6, 4);
    swap(&a, 4, 2);
    return a[4];
}

fn medianFilter3x3(src: []const f32, dst: []f32, w: usize, h: usize) void {
    for (0..h) |y| {
        const ym = if (y > 0) y - 1 else 0;
        const yp = @min(y + 1, h - 1);
        for (0..w) |x| {
            const xm = if (x > 0) x - 1 else 0;
            const xp = @min(x + 1, w - 1);
            const win = [9]f32{
                src[ym * w + xm], src[ym * w + x], src[ym * w + xp],
                src[y * w + xm],  src[y * w + x],  src[y * w + xp],
                src[yp * w + xm], src[yp * w + x], src[yp * w + xp],
            };
            dst[y * w + x] = median9(win);
        }
    }
}

/// Zach-Pock-Bischof TV-L1 primal-dual optical flow solver on a single pyramid level.
/// Minimizes: E(u, v) = int ( |grad ux| + |grad uy| + (1/2theta)|u - v|^2 + lambda |rho(v)| ) dx
fn solveLevel(
    img0: []const f32,
    img1: []const f32,
    ux: []f32,
    uy: []f32,
    vx: []f32,
    vy: []f32,
    p11: []f32,
    p12: []f32,
    p21: []f32,
    p22: []f32,
    i1x: []f32,
    i1y: []f32,
    i1wx: []f32,
    i1wy: []f32,
    rho_c: []f32,
    grad2: []f32,
    tmp_med: []f32,
    w: usize,
    h: usize,
    params: Params,
    max_iters: usize,
) struct { iters: u32, residual: f32 } {
    const n = w * h;
    const l_t = params.lambda * params.theta;
    const taut = params.tau / params.theta;
    const theta = params.theta;
    const eps_sq = params.epsilon * params.epsilon;

    const v_lt: Vec4f = @splat(l_t);
    const v_neg_lt: Vec4f = @splat(-l_t);
    const v_theta: Vec4f = @splat(theta);
    const v_taut: Vec4f = @splat(taut);
    const v_one: Vec4f = @splat(1.0);
    const v_zero: Vec4f = @splat(0.0);
    const v_grad_eps: Vec4f = @splat(1e-7);

    // Precompute spatial derivatives of I1 once for this scale
    pyr.computeCenteredGradients(img1, i1x, i1y, w, h);

    // Reset dual fields p1 = (p11, p12), p2 = (p21, p22) to zero at start of scale
    @memset(p11[0..n], 0.0);
    @memset(p12[0..n], 0.0);
    @memset(p21[0..n], 0.0);
    @memset(p22[0..n], 0.0);

    var total_iters: u32 = 0;
    var last_rms: f32 = 0.0;

    for (0..params.nwarps) |warp_idx| {
        // Outer linearization: warp I1 and its gradients at current estimate (ux, uy)
        pyr.warpAndLinearize(
            img0,
            img1,
            i1x,
            i1y,
            ux,
            uy,
            i1wx,
            i1wy,
            rho_c,
            grad2,
            w,
            h,
        );

        var iter: usize = 0;
        while (iter < max_iters) : (iter += 1) {
            total_iters += 1;

            // -----------------------------------------------------------------
            // Step 1: Exact L1 thresholding proximal step for auxiliary (vx, vy)
            // -----------------------------------------------------------------
            var i: usize = 0;
            while (i + 4 <= n) : (i += 4) {
                const vux: Vec4f = ux[i..][0..4].*;
                const vuy: Vec4f = uy[i..][0..4].*;
                const vgx: Vec4f = i1wx[i..][0..4].*;
                const vgy: Vec4f = i1wy[i..][0..4].*;
                const vrc: Vec4f = rho_c[i..][0..4].*;
                const vg2: Vec4f = grad2[i..][0..4].*;

                const rho = vrc + vgx * vux + vgy * vuy;
                const thresh_hi = v_lt * vg2;
                const thresh_lo = v_neg_lt * vg2;

                const is_lo = rho < thresh_lo;
                const is_hi = rho > thresh_hi;
                const safe_g2 = @max(vg2, v_grad_eps);
                const mid_scale = @select(f32, vg2 > v_grad_eps, -rho / safe_g2, v_zero);

                const d1_mid = mid_scale * vgx;
                const d2_mid = mid_scale * vgy;

                const d1 = @select(f32, is_lo, v_lt * vgx, @select(f32, is_hi, v_neg_lt * vgx, d1_mid));
                const d2 = @select(f32, is_lo, v_lt * vgy, @select(f32, is_hi, v_neg_lt * vgy, d2_mid));

                vx[i..][0..4].* = vux + d1;
                vy[i..][0..4].* = vuy + d2;
            }
            while (i < n) : (i += 1) {
                const gx = i1wx[i];
                const gy = i1wy[i];
                const g2 = grad2[i];
                const rho = rho_c[i] + gx * ux[i] + gy * uy[i];
                var d1: f32 = 0.0;
                var d2: f32 = 0.0;
                if (rho < -l_t * g2) {
                    d1 = l_t * gx;
                    d2 = l_t * gy;
                } else if (rho > l_t * g2) {
                    d1 = -l_t * gx;
                    d2 = -l_t * gy;
                } else if (g2 > 1e-7) {
                    const sc = -rho / g2;
                    d1 = sc * gx;
                    d2 = sc * gy;
                }
                vx[i] = ux[i] + d1;
                vy[i] = uy[i] + d2;
            }

            // -----------------------------------------------------------------
            // Step 2: Primal update u_new = v + theta * div(p)
            //         using backward finite differences with zero Dirichlet dual BC
            // -----------------------------------------------------------------
            var err_acc: f32 = 0.0;
            const check_conv = (iter % 5 == 4) or (iter + 1 == max_iters);

            for (0..h) |y| {
                const row = y * w;
                const has_up = y > 0;
                const prev_row = if (has_up) (y - 1) * w else 0;

                // x = 0 boundary (p(x-1, y) = 0)
                {
                    const idx = row;
                    const div1 = p11[idx] + (if (has_up) p12[idx] - p12[prev_row] else p12[idx]);
                    const div2 = p21[idx] + (if (has_up) p22[idx] - p22[prev_row] else p22[idx]);
                    const nux = vx[idx] + theta * div1;
                    const nuy = vy[idx] + theta * div2;
                    if (check_conv) {
                        const du = nux - ux[idx];
                        const dv = nuy - uy[idx];
                        err_acc += du * du + dv * dv;
                    }
                    ux[idx] = nux;
                    uy[idx] = nuy;
                }

                // SIMD vectorized interior x in [1 .. w-1)
                var x: usize = 1;
                var v_err: Vec4f = v_zero;
                while (x + 4 <= w - 1) : (x += 4) {
                    const idx = row + x;
                    const p11_c: Vec4f = p11[idx..][0..4].*;
                    const p11_l: Vec4f = p11[idx - 1 ..][0..4].*;
                    const p12_c: Vec4f = p12[idx..][0..4].*;
                    const p12_u: Vec4f = if (has_up) p12[prev_row + x ..][0..4].* else v_zero;

                    const p21_c: Vec4f = p21[idx..][0..4].*;
                    const p21_l: Vec4f = p21[idx - 1 ..][0..4].*;
                    const p22_c: Vec4f = p22[idx..][0..4].*;
                    const p22_u: Vec4f = if (has_up) p22[prev_row + x ..][0..4].* else v_zero;

                    const div1 = (p11_c - p11_l) + (p12_c - p12_u);
                    const div2 = (p21_c - p21_l) + (p22_c - p22_u);

                    const vvx: Vec4f = vx[idx..][0..4].*;
                    const vvy: Vec4f = vy[idx..][0..4].*;
                    const nux = vvx + v_theta * div1;
                    const nuy = vvy + v_theta * div2;

                    if (check_conv) {
                        const oux: Vec4f = ux[idx..][0..4].*;
                        const ouy: Vec4f = uy[idx..][0..4].*;
                        const du = nux - oux;
                        const dv = nuy - ouy;
                        v_err += du * du + dv * dv;
                    }
                    ux[idx..][0..4].* = nux;
                    uy[idx..][0..4].* = nuy;
                }
                if (check_conv) {
                    err_acc += @reduce(.Add, v_err);
                }
                while (x < w) : (x += 1) {
                    const idx = row + x;
                    const dx1 = if (x + 1 < w) p11[idx] - p11[idx - 1] else -p11[idx - 1];
                    const dy1 = if (y + 1 < h)
                        (if (has_up) p12[idx] - p12[prev_row + x] else p12[idx])
                    else
                        (if (has_up) -p12[prev_row + x] else 0.0);

                    const dx2 = if (x + 1 < w) p21[idx] - p21[idx - 1] else -p21[idx - 1];
                    const dy2 = if (y + 1 < h)
                        (if (has_up) p22[idx] - p22[prev_row + x] else p22[idx])
                    else
                        (if (has_up) -p22[prev_row + x] else 0.0);

                    const nux = vx[idx] + theta * (dx1 + dy1);
                    const nuy = vy[idx] + theta * (dx2 + dy2);
                    if (check_conv) {
                        const du = nux - ux[idx];
                        const dv = nuy - uy[idx];
                        err_acc += du * du + dv * dv;
                    }
                    ux[idx] = nux;
                    uy[idx] = nuy;
                }
            }

            // -----------------------------------------------------------------
            // Step 3: Dual update p_new = (p + taut * grad(u)) / (1 + taut * |grad(u)|)
            //         using forward finite differences (exact adjoint of -div)
            // -----------------------------------------------------------------
            for (0..h) |y| {
                const row = y * w;
                const has_down = y + 1 < h;
                const next_row = if (has_down) (y + 1) * w else row;

                var x: usize = 0;
                while (x + 4 <= w - 1) : (x += 4) {
                    const idx = row + x;
                    const ux_c: Vec4f = ux[idx..][0..4].*;
                    const ux_r: Vec4f = ux[idx + 1 ..][0..4].*;
                    const ux_d: Vec4f = if (has_down) ux[next_row + x ..][0..4].* else ux_c;

                    const uy_c: Vec4f = uy[idx..][0..4].*;
                    const uy_r: Vec4f = uy[idx + 1 ..][0..4].*;
                    const uy_d: Vec4f = if (has_down) uy[next_row + x ..][0..4].* else uy_c;

                    const uxx = ux_r - ux_c;
                    const uxy = ux_d - ux_c;
                    const uyx = uy_r - uy_c;
                    const uyy = uy_d - uy_c;

                    const g1 = v_one + v_taut * @sqrt(uxx * uxx + uxy * uxy);
                    const g2 = v_one + v_taut * @sqrt(uyx * uyx + uyy * uyy);

                    const p11_v: Vec4f = p11[idx..][0..4].*;
                    const p12_v: Vec4f = p12[idx..][0..4].*;
                    const p21_v: Vec4f = p21[idx..][0..4].*;
                    const p22_v: Vec4f = p22[idx..][0..4].*;

                    p11[idx..][0..4].* = (p11_v + v_taut * uxx) / g1;
                    p12[idx..][0..4].* = (p12_v + v_taut * uxy) / g1;
                    p21[idx..][0..4].* = (p21_v + v_taut * uyx) / g2;
                    p22[idx..][0..4].* = (p22_v + v_taut * uyy) / g2;
                }
                while (x < w) : (x += 1) {
                    const idx = row + x;
                    const uxx = if (x + 1 < w) ux[idx + 1] - ux[idx] else 0.0;
                    const uxy = if (has_down) ux[next_row + x] - ux[idx] else 0.0;
                    const uyx = if (x + 1 < w) uy[idx + 1] - uy[idx] else 0.0;
                    const uyy = if (has_down) uy[next_row + x] - uy[idx] else 0.0;

                    const g1 = 1.0 + taut * @sqrt(uxx * uxx + uxy * uxy);
                    const g2 = 1.0 + taut * @sqrt(uyx * uyx + uyy * uyy);

                    p11[idx] = (p11[idx] + taut * uxx) / g1;
                    p12[idx] = (p12[idx] + taut * uxy) / g1;
                    p21[idx] = (p21[idx] + taut * uyx) / g2;
                    p22[idx] = (p22[idx] + taut * uyy) / g2;
                }
            }

            if (check_conv) {
                const mean_sq = err_acc / @as(f32, @floatFromInt(n));
                last_rms = @sqrt(mean_sq);
                if (mean_sq < eps_sq) {
                    break;
                }
            }
        }

        // Apply 3x3 median flow filter between warps (Sun et al. / IPOL refinement)
        // to reject occlusion outliers while preserving crisp motion discontinuities.
        if (warp_idx + 1 < params.nwarps) {
            medianFilter3x3(ux[0..n], tmp_med[0..n], w, h);
            @memcpy(ux[0..n], tmp_med[0..n]);
            medianFilter3x3(uy[0..n], tmp_med[0..n], w, h);
            @memcpy(uy[0..n], tmp_med[0..n]);
        }
    }

    return .{ .iters = total_iters, .residual = last_rms };
}

/// Coarse-to-fine TV-L1 pyramidal optical flow solver.
pub fn solveOpticalFlow(
    allocator: std.mem.Allocator,
    img0: []const f32,
    img1: []const f32,
    width: usize,
    height: usize,
    params: Params,
) !SolveResult {
    const pyramid = try pyr.Pyramid.build(allocator, img0, img1, width, height, params.num_scales);
    const max_n = width * height;

    // Allocate reusable primal/dual/linearization workspaces sized for the finest scale
    const ux_a = try allocator.alloc(f32, max_n);
    const uy_a = try allocator.alloc(f32, max_n);
    const ux_b = try allocator.alloc(f32, max_n);
    const uy_b = try allocator.alloc(f32, max_n);
    const vx = try allocator.alloc(f32, max_n);
    const vy = try allocator.alloc(f32, max_n);
    const p11 = try allocator.alloc(f32, max_n);
    const p12 = try allocator.alloc(f32, max_n);
    const p21 = try allocator.alloc(f32, max_n);
    const p22 = try allocator.alloc(f32, max_n);
    const i1x = try allocator.alloc(f32, max_n);
    const i1y = try allocator.alloc(f32, max_n);
    const i1wx = try allocator.alloc(f32, max_n);
    const i1wy = try allocator.alloc(f32, max_n);
    const rho_c = try allocator.alloc(f32, max_n);
    const grad2 = try allocator.alloc(f32, max_n);
    const tmp_med = try allocator.alloc(f32, max_n);

    var cur_ux = ux_a;
    var cur_uy = uy_a;
    var nxt_ux = ux_b;
    var nxt_uy = uy_b;

    const coarsest = pyramid.levels[params.num_scales - 1];
    @memset(cur_ux[0 .. coarsest.width * coarsest.height], 0.0);
    @memset(cur_uy[0 .. coarsest.width * coarsest.height], 0.0);

    var total_iters: u32 = 0;
    var final_residual: f32 = 0.0;

    var s: usize = params.num_scales;
    while (s > 0) {
        s -= 1;
        const lvl = pyramid.levels[s];
        const max_iters = if (s >= 2) params.max_iters_coarse else params.max_iters_fine;

        const stats = solveLevel(
            lvl.img0,
            lvl.img1,
            cur_ux[0 .. lvl.width * lvl.height],
            cur_uy[0 .. lvl.width * lvl.height],
            vx,
            vy,
            p11,
            p12,
            p21,
            p22,
            i1x,
            i1y,
            i1wx,
            i1wy,
            rho_c,
            grad2,
            tmp_med,
            lvl.width,
            lvl.height,
            params,
            max_iters,
        );
        total_iters += stats.iters;
        final_residual = stats.residual;

        if (s > 0) {
            const finer = pyramid.levels[s - 1];
            pyr.upsampleFlow(
                cur_ux[0 .. lvl.width * lvl.height],
                cur_uy[0 .. lvl.width * lvl.height],
                lvl.width,
                lvl.height,
                nxt_ux[0 .. finer.width * finer.height],
                nxt_uy[0 .. finer.width * finer.height],
                finer.width,
                finer.height,
            );
            // Swap active flow buffers
            const tmp1 = cur_ux;
            const tmp2 = cur_uy;
            cur_ux = nxt_ux;
            cur_uy = nxt_uy;
            nxt_ux = tmp1;
            nxt_uy = tmp2;
        }
    }

    return .{
        .flow_x = cur_ux[0..max_n],
        .flow_y = cur_uy[0..max_n],
        .total_pd_iters = total_iters,
        .final_residual = final_residual,
    };
}
