const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;
const FrameRgb = types.FrameRgb;
const FlowField = types.FlowField;
const GaussianPyramid = types.GaussianPyramid;
const FlowParams = types.FlowParams;
const InterpWorkspace = types.InterpWorkspace;
const PYR_LEVELS = types.PYR_LEVELS;

const V4 = @Vector(4, f32);

// Builds a 4-level Gaussian pyramid with SIMD 5-tap binomial downsampling
pub fn buildGaussianPyramid(src: Plane, pyr: *GaussianPyramid, scratch: Plane) void {
    @memcpy(pyr.levels[0].data, src.data);
    for (1..PYR_LEVELS) |l| {
        downsample2x(pyr.levels[l - 1], pyr.levels[l], scratch);
    }
}

fn downsample2x(src: Plane, dst: Plane, scratch: Plane) void {
    const sw = src.w;
    const sh = src.h;
    const dw = dst.w;
    const dh = dst.h;

    const w1: V4 = @splat(1.0 / 16.0);
    const w4: V4 = @splat(4.0 / 16.0);
    const w6: V4 = @splat(6.0 / 16.0);

    for (0..sh) |y| {
        const srow = src.rowConst(y);
        const trow = scratch.data[y * sw .. (y + 1) * sw];
        for (0..@min(2, sw)) |x| {
            const ix: isize = @intCast(x);
            trow[x] = (src.getClamped(ix - 2, @intCast(y)) +
                4.0 * src.getClamped(ix - 1, @intCast(y)) +
                6.0 * srow[x] +
                4.0 * src.getClamped(ix + 1, @intCast(y)) +
                src.getClamped(ix + 2, @intCast(y))) * (1.0 / 16.0);
        }
        var x: usize = 2;
        while (x + 6 <= sw) : (x += 4) {
            const vm2: V4 = srow[x - 2 ..][0..4].*;
            const vm1: V4 = srow[x - 1 ..][0..4].*;
            const v0: V4 = srow[x..][0..4].*;
            const vp1: V4 = srow[x + 1 ..][0..4].*;
            const vp2: V4 = srow[x + 2 ..][0..4].*;
            var acc = @mulAdd(V4, w6, v0, w1 * (vm2 + vp2));
            acc = @mulAdd(V4, w4, vm1 + vp1, acc);
            trow[x..][0..4].* = acc;
        }
        while (x < sw) : (x += 1) {
            const ix: isize = @intCast(x);
            trow[x] = (src.getClamped(ix - 2, @intCast(y)) +
                4.0 * src.getClamped(ix - 1, @intCast(y)) +
                6.0 * srow[x] +
                4.0 * src.getClamped(ix + 1, @intCast(y)) +
                src.getClamped(ix + 2, @intCast(y))) * (1.0 / 16.0);
        }
    }

    for (0..dh) |dy| {
        const sy: isize = @intCast(dy * 2);
        const ym2: usize = @intCast(std.math.clamp(sy - 2, 0, @as(isize, @intCast(sh)) - 1));
        const ym1: usize = @intCast(std.math.clamp(sy - 1, 0, @as(isize, @intCast(sh)) - 1));
        const y0: usize = @intCast(std.math.clamp(sy, 0, @as(isize, @intCast(sh)) - 1));
        const yp1: usize = @intCast(std.math.clamp(sy + 1, 0, @as(isize, @intCast(sh)) - 1));
        const yp2: usize = @intCast(std.math.clamp(sy + 2, 0, @as(isize, @intCast(sh)) - 1));

        const rm2 = scratch.data[ym2 * sw .. (ym2 + 1) * sw];
        const rm1 = scratch.data[ym1 * sw .. (ym1 + 1) * sw];
        const r0 = scratch.data[y0 * sw .. (y0 + 1) * sw];
        const rp1 = scratch.data[yp1 * sw .. (yp1 + 1) * sw];
        const rp2 = scratch.data[yp2 * sw .. (yp2 + 1) * sw];
        const drow = dst.row(dy);

        for (0..dw) |dx| {
            const sx = dx * 2;
            drow[dx] = (rm2[sx] + 4.0 * rm1[sx] + 6.0 * r0[sx] + 4.0 * rp1[sx] + rp2[sx]) * (1.0 / 16.0);
        }
    }
}

fn upsampleFlow2x(src: FlowField, dst: FlowField) void {
    const scale_x = @as(f32, @floatFromInt(src.w)) / @as(f32, @floatFromInt(dst.w));
    const scale_y = @as(f32, @floatFromInt(src.h)) / @as(f32, @floatFromInt(dst.h));
    for (0..dst.h) |y| {
        const sy = (@as(f32, @floatFromInt(y)) + 0.5) * scale_y - 0.5;
        for (0..dst.w) |x| {
            const sx = (@as(f32, @floatFromInt(x)) + 0.5) * scale_x - 0.5;
            dst.u.set(x, y, src.u.sampleBilinear(sx, sy) * 2.0);
            dst.v.set(x, y, src.v.sampleBilinear(sx, sy) * 2.0);
        }
    }
}

inline fn median9(vals: *[9]f32) f32 {
    // Fast insertion sort on 9 elements (branch-friendly, exact median at index 4)
    for (1..9) |i| {
        const key = vals[i];
        var j = i;
        while (j > 0 and vals[j - 1] > key) : (j -= 1) {
            vals[j] = vals[j - 1];
        }
        vals[j] = key;
    }
    return vals[4];
}

fn medianFilter3x3(plane: Plane, scratch: Plane) void {
    const w = plane.w;
    const h = plane.h;
    const n = w * h;
    @memcpy(scratch.data[0..n], plane.data[0..n]);

    const src = Plane{ .w = w, .h = h, .data = scratch.data[0..n] };
    for (0..h) |y| {
        const iy: isize = @intCast(y);
        for (0..w) |x| {
            const ix: isize = @intCast(x);
            var win: [9]f32 = undefined;
            var k: usize = 0;
            inline for ([_]isize{ -1, 0, 1 }) |oy| {
                inline for ([_]isize{ -1, 0, 1 }) |ox| {
                    win[k] = src.getClamped(ix + ox, iy + oy);
                    k += 1;
                }
            }
            plane.set(x, y, median9(&win));
        }
    }
}

// Coarse-to-fine variational dense optical flow estimator (Charbonnier Horn-Schunck
// with iterative warping, coupled 2x2 Gauss-Seidel SOR relaxation, and 3x3 median filtering).
pub fn estimateDenseFlow(
    pyr_src: *const GaussianPyramid,
    pyr_dst: *const GaussianPyramid,
    out_flow: FlowField,
    ws: *InterpWorkspace,
    params: FlowParams,
) void {
    // Start at coarsest level (PYR_LEVELS - 1) and refine down to level 0
    var lvl: usize = PYR_LEVELS;
    while (lvl > 0) {
        lvl -= 1;
        const i_src = pyr_src.levels[lvl];
        const i_dst = pyr_dst.levels[lvl];
        const w = i_src.w;
        const h = i_src.h;
        const n = w * h;
        const fl = ws.pyr_flows[lvl];

        if (lvl == PYR_LEVELS - 1) {
            fl.zero();
        } else {
            upsampleFlow2x(ws.pyr_flows[lvl + 1], fl);
        }

        const du = Plane{ .w = w, .h = h, .data = ws.du_buf.data[0..n] };
        const dv = Plane{ .w = w, .h = h, .data = ws.dv_buf.data[0..n] };
        const warped = Plane{ .w = w, .h = h, .data = ws.warped_buf.data[0..n] };
        const ix_p = Plane{ .w = w, .h = h, .data = ws.ix_buf.data[0..n] };
        const iy_p = Plane{ .w = w, .h = h, .data = ws.iy_buf.data[0..n] };
        const it_p = Plane{ .w = w, .h = h, .data = ws.it_buf.data[0..n] };

        const outer_warps: usize = if (lvl >= 2) 5 else if (lvl == 1) 4 else 3;
        const inner_sor: usize = if (lvl >= 2) 18 else if (lvl == 1) 14 else 10;
        const alpha = params.smooth_alpha;
        const omega = params.sor_omega;
        const eps2 = params.charbonnier_eps2;

        for (0..outer_warps) |_| {
            // 1. Warp destination frame onto source grid using current flow (u, v)
            for (0..h) |y| {
                const fy: f32 = @floatFromInt(y);
                for (0..w) |x| {
                    const fx: f32 = @floatFromInt(x);
                    const wx = fx + fl.u.get(x, y);
                    const wy = fy + fl.v.get(x, y);
                    warped.set(x, y, i_dst.sampleBilinear(wx, wy));
                }
            }

            // 2. Compute 5-tap centered spatial gradients (averaged src & warped dst) and It
            for (0..h) |y| {
                const iy: isize = @intCast(y);
                for (0..w) |x| {
                    const ix: isize = @intCast(x);
                    const gx0 = (i_src.getClamped(ix - 2, iy) - 8.0 * i_src.getClamped(ix - 1, iy) +
                        8.0 * i_src.getClamped(ix + 1, iy) - i_src.getClamped(ix + 2, iy)) * (1.0 / 12.0);
                    const gx1 = (warped.getClamped(ix - 2, iy) - 8.0 * warped.getClamped(ix - 1, iy) +
                        8.0 * warped.getClamped(ix + 1, iy) - warped.getClamped(ix + 2, iy)) * (1.0 / 12.0);
                    const gy0 = (i_src.getClamped(ix, iy - 2) - 8.0 * i_src.getClamped(ix, iy - 1) +
                        8.0 * i_src.getClamped(ix, iy + 1) - i_src.getClamped(ix, iy + 2)) * (1.0 / 12.0);
                    const gy1 = (warped.getClamped(ix, iy - 2) - 8.0 * warped.getClamped(ix, iy - 1) +
                        8.0 * warped.getClamped(ix, iy + 1) - warped.getClamped(ix, iy + 2)) * (1.0 / 12.0);

                    ix_p.set(x, y, 0.5 * (gx0 + gx1));
                    iy_p.set(x, y, 0.5 * (gy0 + gy1));
                    it_p.set(x, y, warped.get(x, y) - i_src.get(x, y));
                }
            }

            @memset(du.data, 0.0);
            @memset(dv.data, 0.0);

            // 3. Coupled 2x2 Charbonnier Gauss-Seidel SOR relaxation for flow increment (du, dv)
            for (0..inner_sor) |_| {
                for (0..h) |y| {
                    const ym = if (y > 0) y - 1 else 0;
                    const yp = if (y + 1 < h) y + 1 else h - 1;
                    const row_off = y * w;
                    const ym_off = ym * w;
                    const yp_off = yp * w;

                    for (0..w) |x| {
                        const xm = if (x > 0) x - 1 else 0;
                        const xp = if (x + 1 < w) x + 1 else w - 1;
                        const idx = row_off + x;

                        // 4-neighbor average of total flow (u + du, v + dv)
                        const u_avg = 0.25 * (fl.u.data[row_off + xm] + du.data[row_off + xm] +
                            fl.u.data[row_off + xp] + du.data[row_off + xp] +
                            fl.u.data[ym_off + x] + du.data[ym_off + x] +
                            fl.u.data[yp_off + x] + du.data[yp_off + x]);
                        const v_avg = 0.25 * (fl.v.data[row_off + xm] + dv.data[row_off + xm] +
                            fl.v.data[row_off + xp] + dv.data[row_off + xp] +
                            fl.v.data[ym_off + x] + dv.data[ym_off + x] +
                            fl.v.data[yp_off + x] + dv.data[yp_off + x]);

                        const gx = ix_p.data[idx];
                        const gy = iy_p.data[idx];
                        const gt = it_p.data[idx];

                        // Charbonnier robust data weight psi'(r^2) = 1 / sqrt(r^2 + eps^2)
                        const res = gt + gx * du.data[idx] + gy * dv.data[idx];
                        const psi_d = 1.0 / @sqrt(res * res + eps2);

                        // Coupled 2x2 positive-definite linear system:
                        // [psi_d*gx^2 + alpha,  psi_d*gx*gy       ] [du] = [alpha*(u_avg - u) - psi_d*gx*gt]
                        // [psi_d*gx*gy,         psi_d*gy^2 + alpha] [dv]   [alpha*(v_avg - v) - psi_d*gy*gt]
                        const a11 = psi_d * gx * gx + alpha;
                        const a12 = psi_d * gx * gy;
                        const a22 = psi_d * gy * gy + alpha;
                        const b1 = alpha * (u_avg - fl.u.data[idx]) - psi_d * gx * gt;
                        const b2 = alpha * (v_avg - fl.v.data[idx]) - psi_d * gy * gt;
                        const inv_det = 1.0 / (a11 * a22 - a12 * a12 + 1.0e-8);

                        const du_new = std.math.clamp((a22 * b1 - a12 * b2) * inv_det, -2.5, 2.5);
                        const dv_new = std.math.clamp((a11 * b2 - a12 * b1) * inv_det, -2.5, 2.5);

                        du.data[idx] = (1.0 - omega) * du.data[idx] + omega * du_new;
                        dv.data[idx] = (1.0 - omega) * dv.data[idx] + omega * dv_new;
                    }
                }
            }

            // 4. Accumulate flow increment & apply 3x3 median filter (edge-preserving regularization)
            var i: usize = 0;
            while (i + 4 <= n) : (i += 4) {
                const vu: V4 = fl.u.data[i..][0..4].*;
                const vv: V4 = fl.v.data[i..][0..4].*;
                const vdu: V4 = du.data[i..][0..4].*;
                const vdv: V4 = dv.data[i..][0..4].*;
                const lim_hi: V4 = @splat(16.0);
                const lim_lo: V4 = @splat(-16.0);
                fl.u.data[i..][0..4].* = @min(lim_hi, @max(lim_lo, vu + vdu));
                fl.v.data[i..][0..4].* = @min(lim_hi, @max(lim_lo, vv + vdv));
            }
            while (i < n) : (i += 1) {
                fl.u.data[i] = std.math.clamp(fl.u.data[i] + du.data[i], -16.0, 16.0);
                fl.v.data[i] = std.math.clamp(fl.v.data[i] + dv.data[i], -16.0, 16.0);
            }

            medianFilter3x3(fl.u, ws.med_u_buf);
            medianFilter3x3(fl.v, ws.med_v_buf);
        }
    }

    // Copy finest level flow into output
    @memcpy(out_flow.u.data, ws.pyr_flows[0].u.data);
    @memcpy(out_flow.v.data, ws.pyr_flows[0].v.data);
}

// Computes bidirectional forward-backward cycle consistency visibility masks (vis0, vis1)
// and Softmax-Splatting Z-buffer importance metrics (z0, z1) combining photometric consistency
// and parallax speed foreground priority.
pub fn computeOcclusionAndZMetrics(
    frame0: FrameRgb,
    frame1: FrameRgb,
    flow_01: FlowField,
    flow_10: FlowField,
    vis0: Plane,
    vis1: Plane,
    z0: Plane,
    z1: Plane,
) void {
    const w = frame0.r.w;
    const h = frame0.r.h;
    const wf: f32 = @floatFromInt(w - 1);
    const hf: f32 = @floatFromInt(h - 1);

    // Direction 0 -> 1
    for (0..h) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..w) |x| {
            const fx: f32 = @floatFromInt(x);
            const fu01 = flow_01.u.get(x, y);
            const fv01 = flow_01.v.get(x, y);
            const tx = fx + fu01;
            const ty = fy + fv01;

            // Out-of-bounds pixels are occluded in target frame
            if (tx < 0.0 or tx > wf or ty < 0.0 or ty > hf) {
                vis0.set(x, y, 0.1);
                z0.set(x, y, -2.5);
                continue;
            }

            // Forward-backward cycle error: ||F01(x) + F10(x + F01(x))||^2
            const fu10_w = flow_10.u.sampleBilinear(tx, ty);
            const fv10_w = flow_10.v.sampleBilinear(tx, ty);
            const c_dx = fu01 + fu10_w;
            const c_dy = fv01 + fv10_w;
            const fb_err2 = c_dx * c_dx + c_dy * c_dy;
            const mag2 = (fu01 * fu01 + fv01 * fv01) + (fu10_w * fu10_w + fv10_w * fv10_w);
            // Meister et al. adaptive forward-backward occlusion score
            const fb_thresh = 0.04 * mag2 + 1.25;
            const fb_vis = @exp(-@max(0.0, fb_err2 - 0.35 * fb_thresh) / (fb_thresh + 0.5));

            // RGB photometric brightness-constancy residual
            const dr = frame0.r.get(x, y) - frame1.r.sampleBilinear(tx, ty);
            const dg = frame0.g.get(x, y) - frame1.g.sampleBilinear(tx, ty);
            const db = frame0.b.get(x, y) - frame1.b.sampleBilinear(tx, ty);
            const photo_l1 = (@abs(dr) + @abs(dg) + @abs(db)) * (1.0 / (3.0 * 255.0));

            // Z-buffer importance score: favors photometrically consistent & faster-parallax foreground pixels
            const speed = @sqrt(fu01 * fu01 + fv01 * fv01);
            const z_score = -4.2 * photo_l1 + 0.14 * speed + 0.65 * fb_vis;

            vis0.set(x, y, std.math.clamp(fb_vis, 0.02, 1.0));
            z0.set(x, y, std.math.clamp(z_score, -4.0, 4.0));
        }
    }

    // Direction 1 -> 0
    for (0..h) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..w) |x| {
            const fx: f32 = @floatFromInt(x);
            const fu10 = flow_10.u.get(x, y);
            const fv10 = flow_10.v.get(x, y);
            const tx = fx + fu10;
            const ty = fy + fv10;

            if (tx < 0.0 or tx > wf or ty < 0.0 or ty > hf) {
                vis1.set(x, y, 0.1);
                z1.set(x, y, -2.5);
                continue;
            }

            const fu01_w = flow_01.u.sampleBilinear(tx, ty);
            const fv01_w = flow_01.v.sampleBilinear(tx, ty);
            const c_dx = fu10 + fu01_w;
            const c_dy = fv10 + fv01_w;
            const fb_err2 = c_dx * c_dx + c_dy * c_dy;
            const mag2 = (fu10 * fu10 + fv10 * fv10) + (fu01_w * fu01_w + fv01_w * fv01_w);
            const fb_thresh = 0.04 * mag2 + 1.25;
            const fb_vis = @exp(-@max(0.0, fb_err2 - 0.35 * fb_thresh) / (fb_thresh + 0.5));

            const dr = frame1.r.get(x, y) - frame0.r.sampleBilinear(tx, ty);
            const dg = frame1.g.get(x, y) - frame0.g.sampleBilinear(tx, ty);
            const db = frame1.b.get(x, y) - frame0.b.sampleBilinear(tx, ty);
            const photo_l1 = (@abs(dr) + @abs(dg) + @abs(db)) * (1.0 / (3.0 * 255.0));

            const speed = @sqrt(fu10 * fu10 + fv10 * fv10);
            const z_score = -4.2 * photo_l1 + 0.14 * speed + 0.65 * fb_vis;

            vis1.set(x, y, std.math.clamp(fb_vis, 0.02, 1.0));
            z1.set(x, y, std.math.clamp(z_score, -4.0, 4.0));
        }
    }
}
