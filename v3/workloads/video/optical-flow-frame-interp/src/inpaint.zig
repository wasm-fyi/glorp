const std = @import("std");
const types = @import("types.zig");
const FrameRgb = types.FrameRgb;
const FlowField = types.FlowField;
const Plane = types.Plane;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;

// Multi-iteration anisotropic boundary-guided diffusion inpainting for disocclusion holes.
// Propagates color and intermediate optical flow inward from valid surrounding splat boundaries,
// preferring lower-speed background boundary neighbors (disoccluded holes almost always belong
// to newly uncovered background rather than foreground occluders!).
pub fn inpaintDisocclusionHoles(
    frame: FrameRgb,
    mid_flow: FlowField,
    hole_mask: []u8,
    conf_map: Plane,
    tmp_frame: FrameRgb,
) void {
    const max_iters: usize = 16;

    // 8-neighbor offsets and base geometric weights (axial = 1.0, diagonal = 0.707)
    const offsets = [8][2]isize{
        .{ -1, 0 }, .{ 1, 0 },  .{ 0, -1 }, .{ 0, 1 },
        .{ -1, -1 }, .{ 1, -1 }, .{ -1, 1 }, .{ 1, 1 },
    };
    const geom_w = [8]f32{ 1.0, 1.0, 1.0, 1.0, 0.7071, 0.7071, 0.7071, 0.7071 };

    for (0..max_iters) |_| {
        var remaining: usize = 0;

        // Snapshot current frame values for Jacobi diffusion step
        @memcpy(tmp_frame.r.data, frame.r.data);
        @memcpy(tmp_frame.g.data, frame.g.data);
        @memcpy(tmp_frame.b.data, frame.b.data);

        for (0..HEIGHT) |y| {
            const iy: isize = @intCast(y);
            for (0..WIDTH) |x| {
                const idx = y * WIDTH + x;
                if (hole_mask[idx] == 0) continue;

                const ix: isize = @intCast(x);
                var acc_r: f32 = 0.0;
                var acc_g: f32 = 0.0;
                var acc_b: f32 = 0.0;
                var acc_u: f32 = 0.0;
                var acc_v: f32 = 0.0;
                var acc_w: f32 = 0.0;

                inline for (0..8) |k| {
                    const nx = ix + offsets[k][0];
                    const ny = iy + offsets[k][1];
                    if (nx >= 0 and nx < @as(isize, WIDTH) and ny >= 0 and ny < @as(isize, HEIGHT)) {
                        const nidx = @as(usize, @intCast(ny)) * WIDTH + @as(usize, @intCast(nx));
                        const nc = conf_map.data[nidx];
                        if (nc > 0.01) {
                            // Prefer slower (background) neighbors when filling disoccluded holes
                            const nu = mid_flow.u.data[nidx];
                            const nv = mid_flow.v.data[nidx];
                            const speed = @sqrt(nu * nu + nv * nv);
                            const bg_bias = 1.0 / (1.0 + 0.25 * speed);
                            const w = geom_w[k] * nc * bg_bias;

                            acc_r = @mulAdd(f32, w, tmp_frame.r.data[nidx], acc_r);
                            acc_g = @mulAdd(f32, w, tmp_frame.g.data[nidx], acc_g);
                            acc_b = @mulAdd(f32, w, tmp_frame.b.data[nidx], acc_b);
                            acc_u = @mulAdd(f32, w, nu, acc_u);
                            acc_v = @mulAdd(f32, w, nv, acc_v);
                            acc_w += w;
                        }
                    }
                }

                if (acc_w > 1.0e-5) {
                    const inv_w = 1.0 / acc_w;
                    frame.r.data[idx] = types.clampByte(acc_r * inv_w);
                    frame.g.data[idx] = types.clampByte(acc_g * inv_w);
                    frame.b.data[idx] = types.clampByte(acc_b * inv_w);
                    mid_flow.u.data[idx] = acc_u * inv_w;
                    mid_flow.v.data[idx] = acc_v * inv_w;
                    conf_map.data[idx] = 0.65;
                    hole_mask[idx] = 0;
                } else {
                    remaining += 1;
                }
            }
        }

        if (remaining == 0) break;
    }

    // 2 smooth harmonic relaxation passes over originally-inpainted low-confidence pixels
    for (0..2) |_| {
        @memcpy(tmp_frame.r.data, frame.r.data);
        @memcpy(tmp_frame.g.data, frame.g.data);
        @memcpy(tmp_frame.b.data, frame.b.data);

        for (1..HEIGHT - 1) |y| {
            for (1..WIDTH - 1) |x| {
                const idx = y * WIDTH + x;
                if (conf_map.data[idx] > 0.72) continue;

                const l = idx - 1;
                const r = idx + 1;
                const u = idx - WIDTH;
                const d = idx + WIDTH;

                frame.r.data[idx] = 0.2 * tmp_frame.r.data[idx] +
                    0.2 * (tmp_frame.r.data[l] + tmp_frame.r.data[r] + tmp_frame.r.data[u] + tmp_frame.r.data[d]);
                frame.g.data[idx] = 0.2 * tmp_frame.g.data[idx] +
                    0.2 * (tmp_frame.g.data[l] + tmp_frame.g.data[r] + tmp_frame.g.data[u] + tmp_frame.g.data[d]);
                frame.b.data[idx] = 0.2 * tmp_frame.b.data[idx] +
                    0.2 * (tmp_frame.b.data[l] + tmp_frame.b.data[r] + tmp_frame.b.data[u] + tmp_frame.b.data[d]);
            }
        }
    }
}

// Bilateral backward-warp refinement pass:
// Samples I0(x - t*u, y - t*v) and I1(x + (1-t)*u, y + (1-t)*v) along the splatted intermediate
// flow field; wherever the two backward samples agree photometrically, blends in the crisp
// sub-pixel backward-warped RGB to eliminate bilinear splat softness.
pub fn refineSymmetricBackwardWarp(
    frame0: FrameRgb,
    frame1: FrameRgb,
    mid_flow: FlowField,
    t: f32,
    out_frame: FrameRgb,
) void {
    const w0 = 1.0 - t;
    const w1 = t;
    const wf: f32 = @floatFromInt(WIDTH - 1);
    const hf: f32 = @floatFromInt(HEIGHT - 1);

    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const u = mid_flow.u.get(x, y);
            const v = mid_flow.v.get(x, y);

            const x0 = fx - t * u;
            const y0 = fy - t * v;
            const x1 = fx + (1.0 - t) * u;
            const y1 = fy + (1.0 - t) * v;

            if (x0 < 0.0 or x0 > wf or y0 < 0.0 or y0 > hf or
                x1 < 0.0 or x1 > wf or y1 < 0.0 or y1 > hf)
            {
                continue;
            }

            const r0 = frame0.r.sampleBilinear(x0, y0);
            const g0 = frame0.g.sampleBilinear(x0, y0);
            const b0 = frame0.b.sampleBilinear(x0, y0);

            const r1 = frame1.r.sampleBilinear(x1, y1);
            const g1 = frame1.g.sampleBilinear(x1, y1);
            const b1 = frame1.b.sampleBilinear(x1, y1);

            const diff = (@abs(r0 - r1) + @abs(g0 - g1) + @abs(b0 - b1)) * (1.0 / 3.0);
            // High consistency (small diff) => blend strongly toward crisp symmetric backward warp
            const agree = @exp(-(diff * diff) * (1.0 / (2.0 * 16.0 * 16.0)));
            const blend = 0.72 * agree;

            const br = w0 * r0 + w1 * r1;
            const bg = w0 * g0 + w1 * g1;
            const bb = w0 * b0 + w1 * b1;

            const idx = y * WIDTH + x;
            out_frame.r.data[idx] = types.clampByte(out_frame.r.data[idx] * (1.0 - blend) + br * blend);
            out_frame.g.data[idx] = types.clampByte(out_frame.g.data[idx] * (1.0 - blend) + bg * blend);
            out_frame.b.data[idx] = types.clampByte(out_frame.b.data[idx] * (1.0 - blend) + bb * blend);
        }
    }
}
