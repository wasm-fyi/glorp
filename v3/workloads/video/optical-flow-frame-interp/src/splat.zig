const std = @import("std");
const types = @import("types.zig");
const FrameRgb = types.FrameRgb;
const FlowField = types.FlowField;
const Plane = types.Plane;
const SplatBuffer = types.SplatBuffer;
const FlowParams = types.FlowParams;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;

// Two-pass Softmax Splatting forward warper with Occlusion Z-Buffer:
//   Pass 1: Scatters Z-importance scores onto 2x2 bilinear destination footprints to record z_max(x, y)
//   Pass 2: Scatters RGB color and motion vector (u, v) weighted by bilinear_w * exp(beta * (z - z_max))
// Resolves foreground-over-background collisions cleanly without ghosting or numerical overflow.
pub fn softmaxSplatFrame(
    src: FrameRgb,
    flow: FlowField,
    z_metric: Plane,
    t_scale: f32,
    beta: f32,
    dst: SplatBuffer,
) void {
    dst.clear();

    const wi: isize = @intCast(WIDTH);
    const hi: isize = @intCast(HEIGHT);

    // --- Pass 1: Occlusion Z-Buffer max pass ---
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const tx = fx + t_scale * flow.u.get(x, y);
            const ty = fy + t_scale * flow.v.get(x, y);
            const z = z_metric.get(x, y);

            const x0: isize = @intFromFloat(@floor(tx));
            const y0: isize = @intFromFloat(@floor(ty));

            inline for (0..2) |oy| {
                const py = y0 + @as(isize, @intCast(oy));
                if (py >= 0 and py < hi) {
                    const upy: usize = @intCast(py);
                    inline for (0..2) |ox| {
                        const px = x0 + @as(isize, @intCast(ox));
                        if (px >= 0 and px < wi) {
                            const upx: usize = @intCast(px);
                            const idx = upy * WIDTH + upx;
                            if (z > dst.z_max.data[idx]) {
                                dst.z_max.data[idx] = z;
                            }
                        }
                    }
                }
            }
        }
    }

    // --- Pass 2: Softmax-weighted bilinear splat accumulation ---
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const u = flow.u.get(x, y);
            const v = flow.v.get(x, y);
            const tx = fx + t_scale * u;
            const ty = fy + t_scale * v;

            const x0: isize = @intFromFloat(@floor(tx));
            const y0: isize = @intFromFloat(@floor(ty));
            const wx1 = tx - @as(f32, @floatFromInt(x0));
            const wy1 = ty - @as(f32, @floatFromInt(y0));
            const wx0 = 1.0 - wx1;
            const wy0 = 1.0 - wy1;

            const sr = src.r.get(x, y);
            const sg = src.g.get(x, y);
            const sb = src.b.get(x, y);
            const z = z_metric.get(x, y);

            const bweights = [2][2]f32{
                .{ wx0 * wy0, wx1 * wy0 },
                .{ wx0 * wy1, wx1 * wy1 },
            };

            inline for (0..2) |oy| {
                const py = y0 + @as(isize, @intCast(oy));
                if (py >= 0 and py < hi) {
                    const upy: usize = @intCast(py);
                    inline for (0..2) |ox| {
                        const px = x0 + @as(isize, @intCast(ox));
                        if (px >= 0 and px < wi) {
                            const bw = bweights[oy][ox];
                            if (bw > 1.0e-5) {
                                const upx: usize = @intCast(px);
                                const idx = upy * WIDTH + upx;
                                const z_rel = beta * (z - dst.z_max.data[idx]);
                                // z_rel <= 0 so exp(z_rel) is strictly in (0, 1]
                                const sw = bw * @exp(@max(-24.0, z_rel));

                                dst.r.data[idx] = @mulAdd(f32, sw, sr, dst.r.data[idx]);
                                dst.g.data[idx] = @mulAdd(f32, sw, sg, dst.g.data[idx]);
                                dst.b.data[idx] = @mulAdd(f32, sw, sb, dst.b.data[idx]);
                                dst.fu.data[idx] = @mulAdd(f32, sw, u, dst.fu.data[idx]);
                                dst.fv.data[idx] = @mulAdd(f32, sw, v, dst.fv.data[idx]);
                                dst.w_sum.data[idx] += sw;
                                dst.cov.data[idx] += bw;
                            }
                        }
                    }
                }
            }
        }
    }
}

// Fuses forward-splatted I0 and backward-splatted I1 using temporal weights (1-t, t),
// occlusion Z-buffer competition, and disocclusion hole detection.
// Returns the number of detected disocclusion holes.
pub fn fuseBidirectionalSplats(
    splat_fwd: SplatBuffer,
    splat_bwd: SplatBuffer,
    t: f32,
    params: FlowParams,
    out_frame: FrameRgb,
    out_mid_flow: FlowField,
    out_hole_mask: []u8,
    out_conf: Plane,
) usize {
    var hole_count: usize = 0;
    const w_t0 = 1.0 - t;
    const w_t1 = t;
    const beta = params.splat_beta;

    for (0..WIDTH * HEIGHT) |idx| {
        const w0 = splat_fwd.w_sum.data[idx];
        const w1 = splat_bwd.w_sum.data[idx];
        const c0 = splat_fwd.cov.data[idx];
        const c1 = splat_bwd.cov.data[idx];
        const has0 = (w0 > 1.0e-5) and (c0 >= params.hole_thresh);
        const has1 = (w1 > 1.0e-5) and (c1 >= params.hole_thresh);

        if (!has0 and !has1) {
            // True disocclusion hole: mark for anisotropic diffusion inpainting
            out_hole_mask[idx] = 1;
            out_conf.data[idx] = 0.0;
            out_frame.r.data[idx] = 0.0;
            out_frame.g.data[idx] = 0.0;
            out_frame.b.data[idx] = 0.0;
            out_mid_flow.u.data[idx] = 0.0;
            out_mid_flow.v.data[idx] = 0.0;
            hole_count += 1;
            continue;
        }

        out_hole_mask[idx] = 0;

        if (has0 and !has1) {
            const inv0 = 1.0 / w0;
            out_frame.r.data[idx] = types.clampByte(splat_fwd.r.data[idx] * inv0);
            out_frame.g.data[idx] = types.clampByte(splat_fwd.g.data[idx] * inv0);
            out_frame.b.data[idx] = types.clampByte(splat_fwd.b.data[idx] * inv0);
            out_mid_flow.u.data[idx] = splat_fwd.fu.data[idx] * inv0;
            out_mid_flow.v.data[idx] = splat_fwd.fv.data[idx] * inv0;
            out_conf.data[idx] = std.math.clamp(c0, 0.1, 1.0);
        } else if (has1 and !has0) {
            const inv1 = 1.0 / w1;
            out_frame.r.data[idx] = types.clampByte(splat_bwd.r.data[idx] * inv1);
            out_frame.g.data[idx] = types.clampByte(splat_bwd.g.data[idx] * inv1);
            out_frame.b.data[idx] = types.clampByte(splat_bwd.b.data[idx] * inv1);
            // Reverse backward flow sign to align with F_{0->1} orientation
            out_mid_flow.u.data[idx] = -splat_bwd.fu.data[idx] * inv1;
            out_mid_flow.v.data[idx] = -splat_bwd.fv.data[idx] * inv1;
            out_conf.data[idx] = std.math.clamp(c1, 0.1, 1.0);
        } else {
            // Both forward & backward splats landed here: resolve via Z-buffer softmax + temporal weight
            const inv0 = 1.0 / w0;
            const inv1 = 1.0 / w1;

            const r0 = splat_fwd.r.data[idx] * inv0;
            const g0 = splat_fwd.g.data[idx] * inv0;
            const b0 = splat_fwd.b.data[idx] * inv0;
            const fu0 = splat_fwd.fu.data[idx] * inv0;
            const fv0 = splat_fwd.fv.data[idx] * inv0;

            const r1 = splat_bwd.r.data[idx] * inv1;
            const g1 = splat_bwd.g.data[idx] * inv1;
            const b1 = splat_bwd.b.data[idx] * inv1;
            const fu1 = -splat_bwd.fu.data[idx] * inv1;
            const fv1 = -splat_bwd.fv.data[idx] * inv1;

            const z0 = splat_fwd.z_max.data[idx];
            const z1 = splat_bwd.z_max.data[idx];
            const z_top = @max(z0, z1);

            const m0 = w_t0 * @min(1.2, c0) * @exp(@max(-20.0, 0.75 * beta * (z0 - z_top)));
            const m1 = w_t1 * @min(1.2, c1) * @exp(@max(-20.0, 0.75 * beta * (z1 - z_top)));
            const inv_m = 1.0 / (m0 + m1 + 1.0e-8);

            out_frame.r.data[idx] = types.clampByte((m0 * r0 + m1 * r1) * inv_m);
            out_frame.g.data[idx] = types.clampByte((m0 * g0 + m1 * g1) * inv_m);
            out_frame.b.data[idx] = types.clampByte((m0 * b0 + m1 * b1) * inv_m);
            out_mid_flow.u.data[idx] = (m0 * fu0 + m1 * fu1) * inv_m;
            out_mid_flow.v.data[idx] = (m0 * fv0 + m1 * fv1) * inv_m;
            out_conf.data[idx] = std.math.clamp(0.5 * (c0 + c1), 0.1, 1.0);
        }
    }

    return hole_count;
}
