const std = @import("std");
const types = @import("types.zig");
const integral = @import("integral.zig");
const NlmWorkspace = types.NlmWorkspace;
const NlmParams = types.NlmParams;
const FrameYcc = types.FrameYcc;
const Plane = types.Plane;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;
const NUM_FRAMES = types.NUM_FRAMES;
const CENTER_FRAME = types.CENTER_FRAME;
const SEARCH_RAD = types.SEARCH_RAD;
const PAD = types.PAD;
const PATCH_AREA = types.PATCH_AREA;

const V4 = @Vector(4, f32);

// Executes the full 3D Spatio-Temporal Integral-Image Non-Local Means sweep across
// 3 frames x 11x11 spatial search window (363 displacements, 7x7 patch similarity in O(1) via SAT).
pub fn runIntegralNlm3D(
    ws: *NlmWorkspace,
    sigma_y: f32,
    sigma_c: f32,
    params: NlmParams,
) void {
    // Zero accumulators
    @memset(ws.acc_y.data, 0.0);
    @memset(ws.acc_cb.data, 0.0);
    @memset(ws.acc_cr.data, 0.0);
    @memset(ws.acc_w.data, 0.0);
    @memset(ws.max_w.data, 0.0);

    // Combined expected patch MSE normalization factors:
    // SAT stores sum_{7x7} (64 * dY^2 + 16 * dCb^2 + 16 * dCr^2)
    // Divide by (64 * 49) => mean(dY^2 + 0.25 * dCb^2 + 0.25 * dCr^2)
    const inv_sat_norm: f32 = 1.0 / (64.0 * @as(f32, @floatFromInt(PATCH_AREA)));
    const combined_var = sigma_y * sigma_y + 0.5 * sigma_c * sigma_c;
    const noise_bias = 2.0 * combined_var * params.bias_factor;
    const base_h2 = (params.h_factor * params.h_factor) * combined_var;
    const inv_base_h2 = 1.0 / @max(1.0, base_h2);

    const center_q = ws.padded_q4[CENTER_FRAME];
    const r_i: isize = @intCast(SEARCH_RAD);

    // Iterate over 3 temporal frames (dt = -1, 0, +1) and 11x11 spatial search window
    for (0..NUM_FRAMES) |t_idx| {
        const is_center_frame = (t_idx == CENTER_FRAME);
        const t_prior: f32 = if (is_center_frame) 1.0 else params.temporal_prior;
        const ref_q = ws.padded_q4[t_idx];
        const ref_f = ws.padded_frames[t_idx];

        var dy: isize = -r_i;
        while (dy <= r_i) : (dy += 1) {
            var dx: isize = -r_i;
            while (dx <= r_i) : (dx += 1) {
                // Skip exact self-match (handled at the end via Buades max-weight rule)
                if (is_center_frame and dx == 0 and dy == 0) continue;

                // 1. Build 2D Summed Area Table for displacement (t_idx, dx, dy)
                integral.buildOffsetIntegralImage(center_q, ref_q, dx, dy, ws.sat);

                // 2. O(1) per-pixel 7x7 patch distance lookup + LUT weight accumulation
                for (0..HEIGHT) |y| {
                    const ry: usize = @intCast(@as(isize, @intCast(y + PAD)) + dy);
                    const ref_y_row = ref_f.y.rowConst(ry);
                    const ref_cb_row = ref_f.cb.rowConst(ry);
                    const ref_cr_row = ref_f.cr.rowConst(ry);

                    const acc_y_row = ws.acc_y.row(y);
                    const acc_cb_row = ws.acc_cb.row(y);
                    const acc_cr_row = ws.acc_cr.row(y);
                    const acc_w_row = ws.acc_w.row(y);
                    const max_w_row = ws.max_w.row(y);
                    const hsc_row = ws.h_scale_map.rowConst(y);

                    const rx_base: usize = @intCast(@as(isize, PAD) + dx);

                    var x: usize = 0;
                    while (x + 4 <= WIDTH) : (x += 4) {
                        // Query 4 adjacent 7x7 patch SSDs in O(1) each
                        var w_arr: [4]f32 = undefined;
                        inline for (0..4) |lane| {
                            const ssd = integral.queryPatchSsd(ws.sat, x + lane, y);
                            const patch_mse = @as(f32, @floatFromInt(ssd)) * inv_sat_norm;
                            const excess = @max(0.0, patch_mse - noise_bias);
                            const hs = hsc_row[x + lane];
                            const norm_dist = (excess * inv_base_h2) / (hs * hs);
                            w_arr[lane] = t_prior * ws.lut.lookup(norm_dist);
                        }

                        const vw: V4 = w_arr;
                        const rx = rx_base + x;
                        const vy: V4 = ref_y_row[rx..][0..4].*;
                        const vcb: V4 = ref_cb_row[rx..][0..4].*;
                        const vcr: V4 = ref_cr_row[rx..][0..4].*;

                        const ay: V4 = acc_y_row[x..][0..4].*;
                        const acb: V4 = acc_cb_row[x..][0..4].*;
                        const acr: V4 = acc_cr_row[x..][0..4].*;
                        const aw: V4 = acc_w_row[x..][0..4].*;
                        const mw: V4 = max_w_row[x..][0..4].*;

                        acc_y_row[x..][0..4].* = @mulAdd(V4, vw, vy, ay);
                        acc_cb_row[x..][0..4].* = @mulAdd(V4, vw, vcb, acb);
                        acc_cr_row[x..][0..4].* = @mulAdd(V4, vw, vcr, acr);
                        acc_w_row[x..][0..4].* = aw + vw;
                        max_w_row[x..][0..4].* = @max(mw, vw);
                    }

                    while (x < WIDTH) : (x += 1) {
                        const ssd = integral.queryPatchSsd(ws.sat, x, y);
                        const patch_mse = @as(f32, @floatFromInt(ssd)) * inv_sat_norm;
                        const excess = @max(0.0, patch_mse - noise_bias);
                        const hs = hsc_row[x];
                        const norm_dist = (excess * inv_base_h2) / (hs * hs);
                        const w = t_prior * ws.lut.lookup(norm_dist);

                        const rx = rx_base + x;
                        acc_y_row[x] = @mulAdd(f32, w, ref_y_row[rx], acc_y_row[x]);
                        acc_cb_row[x] = @mulAdd(f32, w, ref_cb_row[rx], acc_cb_row[x]);
                        acc_cr_row[x] = @mulAdd(f32, w, ref_cr_row[rx], acc_cr_row[x]);
                        acc_w_row[x] += w;
                        if (w > max_w_row[x]) max_w_row[x] = w;
                    }
                }
            }
        }
    }

    // 3. Finalize Stage-1 output with Buades self-weight w(x, x) = max(0.05, max_w(x))
    const center = ws.noisy_frames[CENTER_FRAME];
    for (0..HEIGHT) |y| {
        for (0..WIDTH) |x| {
            const w_self = @max(0.05, ws.max_w.get(x, y));
            const w_tot = ws.acc_w.get(x, y) + w_self;
            const inv_w = 1.0 / w_tot;

            const y_est = (ws.acc_y.get(x, y) + w_self * center.y.get(x, y)) * inv_w;
            const cb_est = (ws.acc_cb.get(x, y) + w_self * center.cb.get(x, y)) * inv_w;
            const cr_est = (ws.acc_cr.get(x, y) + w_self * center.cr.get(x, y)) * inv_w;

            ws.stage1_out.y.set(x, y, types.clampByte(y_est));
            ws.stage1_out.cb.set(x, y, types.clampByte(cb_est));
            ws.stage1_out.cr.set(x, y, types.clampByte(cr_est));
        }
    }
}

// Stage-2 Method-Noise / Guided Detail-Preserving Wiener Refinement:
// Inspects the local residual R = I_noisy - I_nlm1 and local variance of I_nlm1 over 5x5 patches
// to recover subtle high-frequency Gabor / edge contrast while keeping flat regions smooth.
pub fn refineMethodNoiseWiener(
    noisy: FrameYcc,
    stage1: FrameYcc,
    h_scale_map: Plane,
    out_final: FrameYcc,
    sigma_y: f32,
) void {
    const noise_var = sigma_y * sigma_y;

    for (0..HEIGHT) |y| {
        const iy: isize = @intCast(y);
        for (0..WIDTH) |x| {
            const ix: isize = @intCast(x);

            // Compute 5x5 local mean & variance of stage1 luma + covariance with noisy input
            var sum_s: f32 = 0.0;
            var sum_n: f32 = 0.0;
            var sum_ss: f32 = 0.0;
            var sum_sn: f32 = 0.0;

            var dy: isize = -2;
            while (dy <= 2) : (dy += 1) {
                var dx: isize = -2;
                while (dx <= 2) : (dx += 1) {
                    const sv = stage1.y.getClamped(ix + dx, iy + dy);
                    const nv = noisy.y.getClamped(ix + dx, iy + dy);
                    sum_s += sv;
                    sum_n += nv;
                    sum_ss = @mulAdd(f32, sv, sv, sum_ss);
                    sum_sn = @mulAdd(f32, sv, nv, sum_sn);
                }
            }

            const inv_n: f32 = 1.0 / 25.0;
            const mean_s = sum_s * inv_n;
            const mean_n = sum_n * inv_n;
            const var_s = @max(0.0, sum_ss * inv_n - mean_s * mean_s);
            const cov_sn = sum_sn * inv_n - mean_s * mean_n;

            // Guided-filter linear gain a = cov / (var + eps), modulated by texture strength
            const a = std.math.clamp(cov_sn / (var_s + 0.35 * noise_var + 1.0), 0.0, 1.0);
            const b = mean_n - a * mean_s;
            const guided = a * stage1.y.get(x, y) + b;

            // Blend gently toward guided estimate only in high-texture zones (low h_scale)
            const tex_factor = std.math.clamp((1.12 - h_scale_map.get(x, y)) * 1.4, 0.0, 0.35);
            const refined_y = stage1.y.get(x, y) * (1.0 - tex_factor) + guided * tex_factor;

            out_final.y.set(x, y, types.clampByte(refined_y));
            // Chroma channels benefit cleanly from Stage-1 collaborative 3D NLM + gentle 3x3 cross-bilateral
            var acc_cb: f32 = 0.0;
            var acc_cr: f32 = 0.0;
            var acc_w: f32 = 0.0;
            const y_c = refined_y;
            const inv_2g2: f32 = 1.0 / (2.0 * 14.0 * 14.0);
            inline for ([_]isize{ -1, 0, 1 }) |oy| {
                inline for ([_]isize{ -1, 0, 1 }) |ox| {
                    const y_nb = stage1.y.getClamped(ix + ox, iy + oy);
                    const dy_g = y_nb - y_c;
                    const w = @exp(-(dy_g * dy_g) * inv_2g2);
                    acc_cb = @mulAdd(f32, w, stage1.cb.getClamped(ix + ox, iy + oy), acc_cb);
                    acc_cr = @mulAdd(f32, w, stage1.cr.getClamped(ix + ox, iy + oy), acc_cr);
                    acc_w += w;
                }
            }
            out_final.cb.set(x, y, types.clampByte(acc_cb / acc_w));
            out_final.cr.set(x, y, types.clampByte(acc_cr / acc_w));
        }
    }
}
