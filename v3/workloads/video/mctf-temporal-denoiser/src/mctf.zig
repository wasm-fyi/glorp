const std = @import("std");
const types = @import("types.zig");
const motion = @import("motion.zig");
const FrameYuv = types.FrameYuv;
const Plane = types.Plane;
const MotionField = types.MotionField;
const MctfParams = types.MctfParams;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;
const CHROMA_W = types.CHROMA_W;
const CHROMA_H = types.CHROMA_H;
const BLK_SIZE = types.BLK_SIZE;
const NUM_NEIGHBORS = types.NUM_NEIGHBORS;

const V4 = @Vector(4, f32);

// Overlapped Block Motion Compensation (OBMC) warp of a neighbor frame onto center frame coordinates.
// Blends up to 4 neighboring block hypotheses using smooth raised-cosine weights to avoid blocking
// artifacts while respecting motion discontinuities via confidence weighting.
pub fn warpFrameObmc(
    ref_frame: FrameYuv,
    mf: MotionField,
    out_warped: FrameYuv,
    out_conf: Plane,
) void {
    const inv_blk: f32 = 1.0 / @as(f32, @floatFromInt(BLK_SIZE));

    // Luma Y plane with 6-tap subpel interpolation & OBMC blending
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        // Position in block-center coordinates
        const by_f = (fy + 0.5) * inv_blk - 0.5;
        const by0: isize = @intFromFloat(@floor(by_f));
        const ty = std.math.clamp(by_f - @as(f32, @floatFromInt(by0)), 0.0, 1.0);
        // Raised-cosine smoothstep OBMC vertical weight
        const wy1 = 0.5 - 0.5 * @cos(ty * std.math.pi);
        const wy0 = 1.0 - wy1;

        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const bx_f = (fx + 0.5) * inv_blk - 0.5;
            const bx0: isize = @intFromFloat(@floor(bx_f));
            const tx = std.math.clamp(bx_f - @as(f32, @floatFromInt(bx0)), 0.0, 1.0);
            const wx1 = 0.5 - 0.5 * @cos(tx * std.math.pi);
            const wx0 = 1.0 - wx1;

            const mv00 = mf.getClamped(bx0, by0);
            const mv10 = mf.getClamped(bx0 + 1, by0);
            const mv01 = mf.getClamped(bx0, by0 + 1);
            const mv11 = mf.getClamped(bx0 + 1, by0 + 1);

            const w00 = wx0 * wy0 * (0.15 + 0.85 * mv00.confidence);
            const w10 = wx1 * wy0 * (0.15 + 0.85 * mv10.confidence);
            const w01 = wx0 * wy1 * (0.15 + 0.85 * mv01.confidence);
            const w11 = wx1 * wy1 * (0.15 + 0.85 * mv11.confidence);
            const wsum = w00 + w10 + w01 + w11;

            const s00 = motion.sampleSubpel6Tap(ref_frame.y, fx + mv00.vx, fy + mv00.vy);
            const s10 = motion.sampleSubpel6Tap(ref_frame.y, fx + mv10.vx, fy + mv10.vy);
            const s01 = motion.sampleSubpel6Tap(ref_frame.y, fx + mv01.vx, fy + mv01.vy);
            const s11 = motion.sampleSubpel6Tap(ref_frame.y, fx + mv11.vx, fy + mv11.vy);

            const blended = (w00 * s00 + w10 * s10 + w01 * s01 + w11 * s11) / wsum;
            const conf = (wx0 * wy0 * mv00.confidence +
                wx1 * wy0 * mv10.confidence +
                wx0 * wy1 * mv01.confidence +
                wx1 * wy1 * mv11.confidence);

            // Penalize out-of-frame border warps
            const avg_vx = (w00 * mv00.vx + w10 * mv10.vx + w01 * mv01.vx + w11 * mv11.vx) / wsum;
            const avg_vy = (w00 * mv00.vy + w10 * mv10.vy + w01 * mv01.vy + w11 * mv11.vy) / wsum;
            const sx = fx + avg_vx;
            const sy = fy + avg_vy;
            const in_bounds: f32 = if (sx >= 0.0 and sx <= @as(f32, @floatFromInt(WIDTH - 1)) and
                sy >= 0.0 and sy <= @as(f32, @floatFromInt(HEIGHT - 1))) 1.0 else 0.15;

            out_warped.y.set(x, y, blended);
            out_conf.set(x, y, conf * in_bounds);
        }
    }

    // Chroma U/V 4:2:0 planes with half-scale bilinearly interpolated MVs
    for (0..CHROMA_H) |cy| {
        const fy = @as(f32, @floatFromInt(cy * 2)) + 0.5;
        const by_f = fy * inv_blk - 0.5;
        const by0: isize = @intFromFloat(@floor(by_f));
        const ty = std.math.clamp(by_f - @as(f32, @floatFromInt(by0)), 0.0, 1.0);

        for (0..CHROMA_W) |cx| {
            const fx = @as(f32, @floatFromInt(cx * 2)) + 0.5;
            const bx_f = fx * inv_blk - 0.5;
            const bx0: isize = @intFromFloat(@floor(bx_f));
            const tx = std.math.clamp(bx_f - @as(f32, @floatFromInt(bx0)), 0.0, 1.0);

            const mv00 = mf.getClamped(bx0, by0);
            const mv10 = mf.getClamped(bx0 + 1, by0);
            const mv01 = mf.getClamped(bx0, by0 + 1);
            const mv11 = mf.getClamped(bx0 + 1, by0 + 1);

            const vx = (1.0 - tx) * (1.0 - ty) * mv00.vx +
                tx * (1.0 - ty) * mv10.vx +
                (1.0 - tx) * ty * mv01.vx +
                tx * ty * mv11.vx;
            const vy = (1.0 - tx) * (1.0 - ty) * mv00.vy +
                tx * (1.0 - ty) * mv10.vy +
                (1.0 - tx) * ty * mv01.vy +
                tx * ty * mv11.vy;

            const sx = @as(f32, @floatFromInt(cx)) + vx * 0.5;
            const sy = @as(f32, @floatFromInt(cy)) + vy * 0.5;

            out_warped.u.set(cx, cy, motion.sampleBilinear(ref_frame.u, sx, sy));
            out_warped.v.set(cx, cy, motion.sampleBilinear(ref_frame.v, sx, sy));
        }
    }
}

// 5-frame motion-compensated temporal bilateral blend with 3x3 patch consistency
// and robust Tukey biweight outlier rejection (anti-ghosting).
pub fn temporalBilateralBlend(
    center: FrameYuv,
    warped: *const [NUM_NEIGHBORS]FrameYuv,
    warped_conf: *const [NUM_NEIGHBORS]Plane,
    out_frame: FrameYuv,
    out_eff_samples: Plane,
    sigma_y: f32,
    sigma_c: f32,
    params: MctfParams,
) void {
    const dt_weights = [NUM_NEIGHBORS]f32{
        params.dt2_weight, // t-2
        params.dt1_weight, // t-1
        params.dt1_weight, // t+1
        params.dt2_weight, // t+2
    };

    const h_y = params.temporal_h_luma * sigma_y;
    const inv_2h2_y = 1.0 / (2.0 * h_y * h_y + 1.0e-5);
    const noise_floor_y = 1.6 * sigma_y * sigma_y;
    const ghost_thresh_y = params.ghost_sigma_k * sigma_y;
    const inv_ghost2_y = 1.0 / (ghost_thresh_y * ghost_thresh_y + 1.0e-5);

    // --- Luma Y temporal blend ---
    for (0..HEIGHT) |y| {
        const iy: isize = @intCast(y);
        for (0..WIDTH) |x| {
            const ix: isize = @intCast(x);
            const c_val = center.y.get(x, y);

            var acc_val: f32 = c_val;
            var acc_w: f32 = 1.0;

            inline for (0..NUM_NEIGHBORS) |n| {
                const wp = warped[n].y;
                const w_val = wp.get(x, y);
                const conf = warped_conf[n].get(x, y);

                // Compute 3x3 local patch mean-squared difference between center and warped neighbor
                var patch_ssd: f32 = 0.0;
                inline for ([_]isize{ -1, 0, 1 }) |oy| {
                    inline for ([_]isize{ -1, 0, 1 }) |ox| {
                        const d = center.y.getClamped(ix + ox, iy + oy) - wp.getClamped(ix + ox, iy + oy);
                        patch_ssd = @mulAdd(f32, d, d, patch_ssd);
                    }
                }
                const patch_mse = patch_ssd * (1.0 / 9.0);
                // Subtract expected noise variance 2*sigma^2 so aligned noisy patches stay high-weight
                const excess_mse = @max(0.0, patch_mse - noise_floor_y);
                const w_patch = @exp(-excess_mse * inv_2h2_y);

                // Per-pixel Tukey-like anti-ghosting gate for sharp moving edges / disocclusions
                const pix_diff = w_val - c_val;
                const ratio = (pix_diff * pix_diff) * inv_ghost2_y;
                const w_robust: f32 = if (ratio >= 2.25) 0.0 else blk: {
                    const u = 1.0 - ratio * (1.0 / 2.25);
                    break :blk u * u;
                };

                const w = dt_weights[n] * conf * w_patch * w_robust;
                acc_val = @mulAdd(f32, w, w_val, acc_val);
                acc_w += w;
            }

            out_frame.y.set(x, y, types.clampByte(acc_val / acc_w));
            out_eff_samples.set(x, y, acc_w);
        }
    }

    // --- Chroma U/V temporal blend guided by luma confidence + chroma patch distance ---
    const h_c = params.temporal_h_chroma * sigma_c;
    const inv_2h2_c = 1.0 / (2.0 * h_c * h_c + 1.0e-5);
    const noise_floor_c = 1.5 * sigma_c * sigma_c;

    for (0..CHROMA_H) |cy| {
        const icy: isize = @intCast(cy);
        const ly = cy * 2;
        for (0..CHROMA_W) |cx| {
            const icx: isize = @intCast(cx);
            const lx = cx * 2;

            const cu0 = center.u.get(cx, cy);
            const cv0 = center.v.get(cx, cy);
            var acc_u: f32 = cu0;
            var acc_v: f32 = cv0;
            var acc_w: f32 = 1.0;

            inline for (0..NUM_NEIGHBORS) |n| {
                // Average 2x2 luma confidence at this chroma site
                const conf = 0.25 * (warped_conf[n].get(lx, ly) +
                    warped_conf[n].get(lx + 1, ly) +
                    warped_conf[n].get(lx, ly + 1) +
                    warped_conf[n].get(lx + 1, ly + 1));

                const wu = warped[n].u;
                const wv = warped[n].v;

                var ssd_c: f32 = 0.0;
                inline for ([_]isize{ -1, 0, 1 }) |oy| {
                    inline for ([_]isize{ -1, 0, 1 }) |ox| {
                        const du = center.u.getClamped(icx + ox, icy + oy) - wu.getClamped(icx + ox, icy + oy);
                        const dv = center.v.getClamped(icx + ox, icy + oy) - wv.getClamped(icx + ox, icy + oy);
                        ssd_c = @mulAdd(f32, du, du, ssd_c);
                        ssd_c = @mulAdd(f32, dv, dv, ssd_c);
                    }
                }
                const mse_c = ssd_c * (1.0 / 18.0);
                const excess_c = @max(0.0, mse_c - noise_floor_c);
                const w_c = @exp(-excess_c * inv_2h2_c);

                const w = dt_weights[n] * conf * w_c;
                acc_u = @mulAdd(f32, w, wu.get(cx, cy), acc_u);
                acc_v = @mulAdd(f32, w, wv.get(cx, cy), acc_v);
                acc_w += w;
            }

            out_frame.u.set(cx, cy, types.clampByte(acc_u / acc_w));
            out_frame.v.set(cx, cy, types.clampByte(acc_v / acc_w));
        }
    }
}

// Residual edge-preserving 5x5 spatial bilateral filter whose strength adapts to the
// effective temporal sample count N_eff(x, y): strongly denoises occluded regions (low N_eff)
// while lightly polishing well-aligned multi-frame regions (high N_eff).
pub fn adaptiveSpatialPostFilter(
    src: FrameYuv,
    eff_samples: Plane,
    dst: FrameYuv,
    sigma_y: f32,
    sigma_c: f32,
    params: MctfParams,
) void {
    // Precompute 5x5 spatial Gaussian kernel (sigma_s = 1.6)
    const spatial_5x5 = comptime blk: {
        var k: [5][5]f32 = undefined;
        const inv_2s2: f32 = 1.0 / (2.0 * 1.6 * 1.6);
        for (0..5) |j| {
            const dy: f32 = @as(f32, @floatFromInt(j)) - 2.0;
            for (0..5) |i| {
                const dx: f32 = @as(f32, @floatFromInt(i)) - 2.0;
                k[j][i] = @exp(-(dx * dx + dy * dy) * inv_2s2);
            }
        }
        break :blk k;
    };

    // Luma Y post-filter
    for (0..HEIGHT) |y| {
        const iy: isize = @intCast(y);
        for (0..WIDTH) |x| {
            const ix: isize = @intCast(x);
            const center = src.y.get(x, y);
            const n_eff = @max(1.0, eff_samples.get(x, y));

            // Residual noise standard deviation after temporal averaging scales as sigma / sqrt(n_eff)
            const resid_sigma = (sigma_y / @sqrt(n_eff)) * params.spatial_h_mul;
            const inv_2r2 = 1.0 / (2.0 * resid_sigma * resid_sigma + 1.0e-5);

            var acc_val: f32 = 0.0;
            var acc_w: f32 = 0.0;

            inline for (0..5) |ky| {
                const sy = iy + @as(isize, @intCast(ky)) - 2;
                const s_row = spatial_5x5[ky];
                // Vectorize first 4 taps of the 5-tap row
                const v_px = V4{
                    src.y.getClamped(ix - 2, sy),
                    src.y.getClamped(ix - 1, sy),
                    src.y.getClamped(ix, sy),
                    src.y.getClamped(ix + 1, sy),
                };
                const v_sp = V4{ s_row[0], s_row[1], s_row[2], s_row[3] };
                const v_diff = v_px - @as(V4, @splat(center));
                const v_d2 = v_diff * v_diff;

                inline for (0..4) |lane| {
                    const w = v_sp[lane] * @exp(-v_d2[lane] * inv_2r2);
                    acc_val = @mulAdd(f32, w, v_px[lane], acc_val);
                    acc_w += w;
                }

                // 5th tap (kx = 4 -> ix + 2)
                const px4 = src.y.getClamped(ix + 2, sy);
                const d4 = px4 - center;
                const w4 = s_row[4] * @exp(-(d4 * d4) * inv_2r2);
                acc_val = @mulAdd(f32, w4, px4, acc_val);
                acc_w += w4;
            }

            dst.y.set(x, y, types.clampByte(acc_val / acc_w));
        }
    }

    // Chroma U/V 3x3 bilateral polish
    const c_inv_2r2 = 1.0 / (2.0 * (sigma_c * 0.95) * (sigma_c * 0.95) + 1.0e-5);
    for ([_]struct { Plane, Plane }{ .{ src.u, dst.u }, .{ src.v, dst.v } }) |pair| {
        const sp = pair[0];
        const dp = pair[1];
        for (0..CHROMA_H) |cy| {
            const icy: isize = @intCast(cy);
            for (0..CHROMA_W) |cx| {
                const icx: isize = @intCast(cx);
                const center = sp.get(cx, cy);
                var acc_val: f32 = 0.0;
                var acc_w: f32 = 0.0;

                inline for ([_]isize{ -1, 0, 1 }) |oy| {
                    inline for ([_]isize{ -1, 0, 1 }) |ox| {
                        const val = sp.getClamped(icx + ox, icy + oy);
                        const d = val - center;
                        const sp_w: f32 = if (ox == 0 and oy == 0) 1.0 else if (ox == 0 or oy == 0) 0.72 else 0.52;
                        const w = sp_w * @exp(-(d * d) * c_inv_2r2);
                        acc_val = @mulAdd(f32, w, val, acc_val);
                        acc_w += w;
                    }
                }
                dp.set(cx, cy, types.clampByte(acc_val / acc_w));
            }
        }
    }
}
