const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;
const GaussianPyramid = types.GaussianPyramid;
const MotionField = types.MotionField;
const MotionVector = types.MotionVector;
const BLK_SIZE = types.BLK_SIZE;

const V4 = @Vector(4, f32);

// 6-tap separable AV1/HEVC-style sub-pixel interpolation filter coefficients
// Indexed by quarter-pel phase q in {0, 1, 2, 3}
const SUBPEL_TAPS = [4][6]f32{
    .{ 0.0, 0.0, 1.0, 0.0, 0.0, 0.0 }, // 0.00
    .{ 1.0 / 64.0, -7.0 / 64.0, 54.0 / 64.0, 19.0 / 64.0, -4.0 / 64.0, 1.0 / 64.0 }, // 0.25
    .{ 1.0 / 32.0, -5.0 / 32.0, 20.0 / 32.0, 20.0 / 32.0, -5.0 / 32.0, 1.0 / 32.0 }, // 0.50
    .{ 1.0 / 64.0, -4.0 / 64.0, 19.0 / 64.0, 54.0 / 64.0, -7.0 / 64.0, 1.0 / 64.0 }, // 0.75
};

pub fn sampleSubpel6Tap(plane: Plane, fx: f32, fy: f32) f32 {
    const qx_tot: isize = @intFromFloat(@round(fx * 4.0));
    const qy_tot: isize = @intFromFloat(@round(fy * 4.0));
    const ix: isize = @divFloor(qx_tot, 4);
    const iy: isize = @divFloor(qy_tot, 4);
    const phase_x: usize = @intCast(@mod(qx_tot, 4));
    const phase_y: usize = @intCast(@mod(qy_tot, 4));

    if (phase_x == 0 and phase_y == 0) {
        return plane.getClamped(ix, iy);
    }

    const tx = SUBPEL_TAPS[phase_x];
    const ty = SUBPEL_TAPS[phase_y];

    var acc: f32 = 0.0;
    inline for (0..6) |ky| {
        const wy = ty[ky];
        if (wy != 0.0) {
            const sy = iy + @as(isize, @intCast(ky)) - 2;
            var row_sum: f32 = 0.0;
            inline for (0..6) |kx| {
                const wx = tx[kx];
                if (wx != 0.0) {
                    row_sum = @mulAdd(f32, wx, plane.getClamped(ix + @as(isize, @intCast(kx)) - 2, sy), row_sum);
                }
            }
            acc = @mulAdd(f32, wy, row_sum, acc);
        }
    }
    return types.clampByte(acc);
}

pub fn sampleBilinear(plane: Plane, fx: f32, fy: f32) f32 {
    const cx = std.math.clamp(fx, 0.0, @as(f32, @floatFromInt(plane.w - 1)));
    const cy = std.math.clamp(fy, 0.0, @as(f32, @floatFromInt(plane.h - 1)));
    const x0: usize = @intFromFloat(@floor(cx));
    const y0: usize = @intFromFloat(@floor(cy));
    const x1 = @min(x0 + 1, plane.w - 1);
    const y1 = @min(y0 + 1, plane.h - 1);
    const wx = cx - @as(f32, @floatFromInt(x0));
    const wy = cy - @as(f32, @floatFromInt(y0));

    const p00 = plane.get(x0, y0);
    const p10 = plane.get(x1, y0);
    const p01 = plane.get(x0, y1);
    const p11 = plane.get(x1, y1);

    const top = @mulAdd(f32, wx, p10 - p00, p00);
    const bot = @mulAdd(f32, wx, p11 - p01, p01);
    return @mulAdd(f32, wy, bot - top, top);
}

// Vectorized block SSD (Sum of Squared Differences) for an (bw x bh) support window
fn blockSsdInt(
    cur: Plane,
    ref: Plane,
    x0: isize,
    y0: isize,
    dx: isize,
    dy: isize,
    bw: usize,
    bh: usize,
) f32 {
    const cw: isize = @intCast(cur.w);
    const ch: isize = @intCast(cur.h);
    const bwi: isize = @intCast(bw);
    const bhi: isize = @intCast(bh);

    // Fast path when both blocks lie strictly inside the frame
    if (x0 >= 0 and y0 >= 0 and x0 + bwi <= cw and y0 + bhi <= ch and
        x0 + dx >= 0 and y0 + dy >= 0 and x0 + dx + bwi <= cw and y0 + dy + bhi <= ch)
    {
        var acc_v: V4 = @splat(0.0);
        const ux0: usize = @intCast(x0);
        const uy0: usize = @intCast(y0);
        const rx0: usize = @intCast(x0 + dx);
        const ry0: usize = @intCast(y0 + dy);

        for (0..bh) |row_i| {
            const crow = cur.rowConst(uy0 + row_i)[ux0..];
            const rrow = ref.rowConst(ry0 + row_i)[rx0..];
            var col_i: usize = 0;
            while (col_i + 4 <= bw) : (col_i += 4) {
                const vc: V4 = crow[col_i..][0..4].*;
                const vr: V4 = rrow[col_i..][0..4].*;
                const diff = vc - vr;
                acc_v = @mulAdd(V4, diff, diff, acc_v);
            }
        }
        return acc_v[0] + acc_v[1] + acc_v[2] + acc_v[3];
    }

    // Clamped boundary path
    var acc: f32 = 0.0;
    for (0..bh) |row_i| {
        const py = y0 + @as(isize, @intCast(row_i));
        for (0..bw) |col_i| {
            const px = x0 + @as(isize, @intCast(col_i));
            const diff = cur.getClamped(px, py) - ref.getClamped(px + dx, py + dy);
            acc = @mulAdd(f32, diff, diff, acc);
        }
    }
    return acc;
}

// Sub-pixel SSD evaluation on an 8x8 block using bilinear interpolation (fast fractional refinement)
fn blockSsdSubpel(
    cur: Plane,
    ref: Plane,
    x0: usize,
    y0: usize,
    vx: f32,
    vy: f32,
    bw: usize,
    bh: usize,
) f32 {
    var acc: f32 = 0.0;
    for (0..bh) |row_i| {
        const py = y0 + row_i;
        const fy = @as(f32, @floatFromInt(py)) + vy;
        for (0..bw) |col_i| {
            const px = x0 + col_i;
            const fx = @as(f32, @floatFromInt(px)) + vx;
            const diff = cur.get(px, py) - sampleBilinear(ref, fx, fy);
            acc = @mulAdd(f32, diff, diff, acc);
        }
    }
    return acc;
}

// Runs hierarchical 3-level coarse-to-fine motion estimation from cur_pyr -> ref_pyr
// with quarter-pel refinement, 3x3 vector median regularization, and ZNCC/MSE confidence scoring.
pub fn estimateHierarchicalMotion(
    cur_pyr: *const GaussianPyramid,
    ref_pyr: *const GaussianPyramid,
    coarse_l2: MotionField,
    coarse_l1: MotionField,
    out_l0: MotionField,
    scratch_l0: MotionField,
    noise_sigma: f32,
) void {
    // --- Level 2 (40x30): Exhaustive search in [-6..+6] on 8x8 blocks (step 8) ---
    const l2_cur = cur_pyr.levels[2];
    const l2_ref = ref_pyr.levels[2];
    for (0..coarse_l2.gh) |by| {
        const y0: isize = @intCast(by * 8);
        for (0..coarse_l2.gw) |bx| {
            const x0: isize = @intCast(bx * 8);
            var best_cost: f32 = std.math.inf(f32);
            var best_dx: isize = 0;
            var best_dy: isize = 0;

            var dy: isize = -6;
            while (dy <= 6) : (dy += 1) {
                var dx: isize = -6;
                while (dx <= 6) : (dx += 1) {
                    const ssd = blockSsdInt(l2_cur, l2_ref, x0, y0, dx, dy, 8, 8);
                    // Mild motion-vector magnitude prior to break ties cleanly on flat areas
                    const prior = @as(f32, @floatFromInt(dx * dx + dy * dy)) * 12.0;
                    const cost = ssd + prior;
                    if (cost < best_cost) {
                        best_cost = cost;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }
            coarse_l2.set(bx, by, .{
                .vx = @floatFromInt(best_dx),
                .vy = @floatFromInt(best_dy),
                .err_mse = best_cost / 64.0,
                .confidence = 1.0,
            });
        }
    }

    // --- Level 1 (80x60): Refined search around 2x upscaled L2 predictors ---
    const l1_cur = cur_pyr.levels[1];
    const l1_ref = ref_pyr.levels[1];
    for (0..coarse_l1.gh) |by| {
        const y0: isize = @intCast(by * 8);
        for (0..coarse_l1.gw) |bx| {
            const x0: isize = @intCast(bx * 8);
            const p = coarse_l2.getClamped(@intCast(bx / 2), @intCast(by / 2));
            const pred_x: isize = @intFromFloat(@round(p.vx * 2.0));
            const pred_y: isize = @intFromFloat(@round(p.vy * 2.0));

            var best_cost: f32 = std.math.inf(f32);
            var best_dx: isize = pred_x;
            var best_dy: isize = pred_y;

            var oy: isize = -3;
            while (oy <= 3) : (oy += 1) {
                var ox: isize = -3;
                while (ox <= 3) : (ox += 1) {
                    const dx = pred_x + ox;
                    const dy = pred_y + oy;
                    const ssd = blockSsdInt(l1_cur, l1_ref, x0 - 2, y0 - 2, dx, dy, 12, 12);
                    const prior = @as(f32, @floatFromInt(ox * ox + oy * oy)) * 18.0;
                    const cost = ssd + prior;
                    if (cost < best_cost) {
                        best_cost = cost;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }
            coarse_l1.set(bx, by, .{
                .vx = @floatFromInt(best_dx),
                .vy = @floatFromInt(best_dy),
                .err_mse = best_cost / 144.0,
                .confidence = 1.0,
            });
        }
    }

    // --- Level 0 (160x120): Full-res 8x8 blocks with 12x12 overlapping matching window + qpel ---
    const l0_cur = cur_pyr.levels[0];
    const l0_ref = ref_pyr.levels[0];
    const expected_noise_mse = 2.0 * noise_sigma * noise_sigma;

    for (0..out_l0.gh) |by| {
        const y0 = by * BLK_SIZE;
        const y0i: isize = @intCast(y0);
        for (0..out_l0.gw) |bx| {
            const x0 = bx * BLK_SIZE;
            const x0i: isize = @intCast(x0);

            // Multi-candidate initialization: upscaled L1 predictor, (0,0), and spatial left/top neighbors
            const l1_mv = coarse_l1.getClamped(@intCast(bx / 2), @intCast(by / 2));
            const pred_x: isize = @intFromFloat(@round(l1_mv.vx * 2.0));
            const pred_y: isize = @intFromFloat(@round(l1_mv.vy * 2.0));

            var best_dx: isize = pred_x;
            var best_dy: isize = pred_y;
            var best_ssd: f32 = blockSsdInt(l0_cur, l0_ref, x0i - 2, y0i - 2, pred_x, pred_y, 12, 12);

            // Also test zero-motion candidate for static areas
            const zero_ssd = blockSsdInt(l0_cur, l0_ref, x0i - 2, y0i - 2, 0, 0, 12, 12);
            if (zero_ssd < best_ssd) {
                best_ssd = zero_ssd;
                best_dx = 0;
                best_dy = 0;
            }

            // Local integer search [-2..+2] around best candidate
            const cx = best_dx;
            const cy = best_dy;
            var oy: isize = -2;
            while (oy <= 2) : (oy += 1) {
                var ox: isize = -2;
                while (ox <= 2) : (ox += 1) {
                    const dx = cx + ox;
                    const dy = cy + oy;
                    const ssd = blockSsdInt(l0_cur, l0_ref, x0i - 2, y0i - 2, dx, dy, 12, 12);
                    if (ssd < best_ssd) {
                        best_ssd = ssd;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }

            // Half-pel then quarter-pel hierarchical refinement on the 8x8 core block
            var fvx: f32 = @floatFromInt(best_dx);
            var fvy: f32 = @floatFromInt(best_dy);
            var sub_best = blockSsdSubpel(l0_cur, l0_ref, x0, y0, fvx, fvy, BLK_SIZE, BLK_SIZE);

            inline for ([_]f32{ 0.5, 0.25 }) |step| {
                const base_x = fvx;
                const base_y = fvy;
                const offsets = [_][2]f32{
                    .{ -step, 0.0 },
                    .{ step, 0.0 },
                    .{ 0.0, -step },
                    .{ 0.0, step },
                    .{ -step, -step },
                    .{ step, -step },
                    .{ -step, step },
                    .{ step, step },
                };
                for (offsets) |o| {
                    const cand = blockSsdSubpel(l0_cur, l0_ref, x0, y0, base_x + o[0], base_y + o[1], BLK_SIZE, BLK_SIZE);
                    if (cand < sub_best) {
                        sub_best = cand;
                        fvx = base_x + o[0];
                        fvy = base_y + o[1];
                    }
                }
            }

            const mse = sub_best / @as(f32, @floatFromInt(BLK_SIZE * BLK_SIZE));
            // Confidence drops smoothly when block MSE significantly exceeds expected 2*sigma^2 noise floor
            const excess = @max(0.0, mse - 1.15 * expected_noise_mse);
            const conf = @exp(-excess / @max(25.0, expected_noise_mse * 1.8));

            out_l0.set(bx, by, .{
                .vx = fvx,
                .vy = fvy,
                .err_mse = mse,
                .confidence = std.math.clamp(conf, 0.0, 1.0),
            });
        }
    }

    // --- 3x3 Vector Median Regularization (removes isolated noise-induced outlier MVs) ---
    regularizeMotionField(out_l0, scratch_l0, l0_cur, l0_ref, expected_noise_mse);
}

fn regularizeMotionField(
    mf: MotionField,
    scratch: MotionField,
    cur: Plane,
    ref: Plane,
    expected_noise_mse: f32,
) void {
    @memcpy(scratch.mvs, mf.mvs);

    for (0..mf.gh) |by| {
        const y0 = by * BLK_SIZE;
        for (0..mf.gw) |bx| {
            const x0 = bx * BLK_SIZE;
            const center = scratch.get(bx, by);

            // Collect 3x3 neighborhood MVs
            var n_vx: [9]f32 = undefined;
            var n_vy: [9]f32 = undefined;
            var k: usize = 0;
            var dy: isize = -1;
            while (dy <= 1) : (dy += 1) {
                var dx: isize = -1;
                while (dx <= 1) : (dx += 1) {
                    const nb = scratch.getClamped(@as(isize, @intCast(bx)) + dx, @as(isize, @intCast(by)) + dy);
                    n_vx[k] = nb.vx;
                    n_vy[k] = nb.vy;
                    k += 1;
                }
            }

            // Pick vector median (minimizes L1 sum to all 9 neighborhood vectors)
            var best_idx: usize = 4;
            var best_l1: f32 = std.math.inf(f32);
            for (0..9) |i| {
                var s: f32 = 0.0;
                for (0..9) |j| {
                    s += @abs(n_vx[i] - n_vx[j]) + @abs(n_vy[i] - n_vy[j]);
                }
                if (s < best_l1) {
                    best_l1 = s;
                    best_idx = i;
                }
            }

            const med_vx = n_vx[best_idx];
            const med_vy = n_vy[best_idx];

            // Accept vector median if its block error isn't substantially worse than raw MV
            const med_mse = blockSsdSubpel(cur, ref, x0, y0, med_vx, med_vy, BLK_SIZE, BLK_SIZE) /
                @as(f32, @floatFromInt(BLK_SIZE * BLK_SIZE));
            if (med_mse <= center.err_mse * 1.12 + 0.15 * expected_noise_mse) {
                const excess = @max(0.0, med_mse - 1.15 * expected_noise_mse);
                const conf = @exp(-excess / @max(25.0, expected_noise_mse * 1.8));
                mf.set(bx, by, .{
                    .vx = med_vx,
                    .vy = med_vy,
                    .err_mse = med_mse,
                    .confidence = std.math.clamp(conf, 0.0, 1.0),
                });
            }
        }
    }
}
