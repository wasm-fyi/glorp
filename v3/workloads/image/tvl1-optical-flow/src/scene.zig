const std = @import("std");

pub const Scene = struct {
    width: usize,
    height: usize,
    img0: []f32,
    img1: []f32,
    gt_u: []f32,
    gt_v: []f32,
};

pub const FlowMetrics = struct {
    epe_mean: f32,
    aae_mean: f32,
    discontinuity_edges: u32,
    mean_vorticity: f32,
    mean_divergence: f32,
};

/// Smooth deterministic procedural texture in [0, 255] with rich multi-frequency
/// spatial gradients so optical flow constraints are well-conditioned everywhere.
inline fn evalTexture(x: f32, y: f32, layer_id: u32) f32 {
    const fx = x * 0.18;
    const fy = y * 0.18;
    const phase = @as(f32, @floatFromInt(layer_id)) * 1.17;
    const s1 = @sin(fx * 1.3 + fy * 0.7 + phase);
    const s2 = @cos(fx * 0.5 - fy * 1.6 + phase * 0.5);
    const s3 = @sin((fx + fy) * 2.4 - phase);
    const s4 = @cos((fx - fy) * 3.1 + phase * 1.7);
    const radial = @sin(@sqrt((x - 64.0) * (x - 64.0) + (y - 48.0) * (y - 48.0)) * 0.35 + phase);
    const val = 128.0 + 44.0 * s1 + 36.0 * s2 + 22.0 * s3 + 14.0 * s4 + 12.0 * radial;
    return std.math.clamp(val, 0.0, 255.0);
}

const MotionSample = struct {
    u: f32,
    v: f32,
    layer: u32,
};

/// Evaluate piecewise-smooth ground-truth displacement (u, v) for Scene 0:
/// - Background: slow pan (+0.75, -0.40)
/// - Foreground rectangle [22..60, 18..58]: sharp discontinuous shift (-3.25, +2.10)
/// - Foreground rotating + translating disk around (92, 54) radius 22: rigid rotation + drift
/// - Bottom-left expanding patch [14..52, 66..88]: affine zoom + translation
fn evalScene0Motion(x: f32, y: f32) MotionSample {
    // Rotating disk
    const dx = x - 92.0;
    const dy = y - 54.0;
    if (dx * dx + dy * dy <= 22.0 * 22.0) {
        const omega: f32 = 0.11;
        return .{
            .u = -omega * dy + 1.4,
            .v = omega * dx - 1.1,
            .layer = 2,
        };
    }
    // Translating block with crisp boundary
    if (x >= 22.0 and x <= 60.0 and y >= 18.0 and y <= 58.0) {
        return .{ .u = -3.25, .v = 2.10, .layer = 1 };
    }
    // Expanding affine patch
    if (x >= 14.0 and x <= 52.0 and y >= 66.0 and y <= 88.0) {
        const rx = x - 33.0;
        const ry = y - 77.0;
        return .{
            .u = 1.8 + 0.06 * rx,
            .v = -1.6 + 0.06 * ry,
            .layer = 3,
        };
    }
    // Background pan
    return .{ .u = 0.75, .v = -0.40, .layer = 0 };
}

/// Evaluate piecewise-smooth ground-truth displacement for Scene 1:
/// - Diagonal shear flow with a sharp counter-moving central diamond and twin vortex blobs.
fn evalScene1Motion(x: f32, y: f32) MotionSample {
    // Central counter-moving diamond (L1 ball)
    const adx = @abs(x - 64.0);
    const ady = @abs(y - 48.0);
    if (adx + ady <= 24.0) {
        return .{ .u = 3.10, .v = -2.45, .layer = 4 };
    }
    // Upper-left vortex blob
    const vx1 = x - 30.0;
    const vy1 = y - 26.0;
    const r2_1 = vx1 * vx1 + vy1 * vy1;
    if (r2_1 <= 18.0 * 18.0) {
        const decay = 1.0 - r2_1 / (18.0 * 18.0);
        return .{
            .u = -2.0 - 0.14 * vy1 * decay,
            .v = 1.5 + 0.14 * vx1 * decay,
            .layer = 5,
        };
    }
    // Background shear field
    const ny = (y - 48.0) / 48.0;
    const nx = (x - 64.0) / 64.0;
    return .{
        .u = -1.25 + 1.6 * ny,
        .v = 0.85 - 0.9 * nx,
        .layer = 6,
    };
}

/// Synthesize a pair of grayscale frames (I0, I1) and ground-truth optical flow (gt_u, gt_v).
/// By construction, I1(x + u(x,y), y + v(x,y)) ~= I0(x, y) on all non-occluded pixels,
/// with crisp motion discontinuities between foreground layers and background.
pub fn generateScene(
    allocator: std.mem.Allocator,
    width: usize,
    height: usize,
    scene_id: u32,
) !Scene {
    const n = width * height;
    const img0 = try allocator.alloc(f32, n);
    const img1 = try allocator.alloc(f32, n);
    const gt_u = try allocator.alloc(f32, n);
    const gt_v = try allocator.alloc(f32, n);

    for (0..height) |y| {
        const yf: f32 = @floatFromInt(y);
        for (0..width) |x| {
            const xf: f32 = @floatFromInt(x);
            const idx = y * width + x;

            const m0 = if (scene_id == 0) evalScene0Motion(xf, yf) else evalScene1Motion(xf, yf);
            gt_u[idx] = m0.u;
            gt_v[idx] = m0.v;

            // Frame 0 texture in its own layer coordinate space
            img0[idx] = evalTexture(xf, yf, m0.layer);

            // Frame 1: backward advection with fixed-point iteration to invert (x,y) -> (x+u, y+v)
            // so that I1(x + u, y + v) matches I0(x, y) accurately even across curved/rotating regions.
            var sx = xf;
            var sy = yf;
            inline for (0..4) |_| {
                const ms = if (scene_id == 0) evalScene0Motion(sx, sy) else evalScene1Motion(sx, sy);
                sx = xf - ms.u;
                sy = yf - ms.v;
            }
            const m1 = if (scene_id == 0) evalScene0Motion(sx, sy) else evalScene1Motion(sx, sy);
            // Add slight realistic illumination drift (+1.5% gain / tiny offset) to stress L1 robustness
            const raw1 = evalTexture(sx, sy, m1.layer);
            img1[idx] = std.math.clamp(raw1 * 1.008 - 0.6, 0.0, 255.0);
        }
    }

    return .{
        .width = width,
        .height = height,
        .img0 = img0,
        .img1 = img1,
        .gt_u = gt_u,
        .gt_v = gt_v,
    };
}

/// Compute optical flow quality & physical field diagnostics against ground truth.
pub fn evaluateFlow(
    u: []const f32,
    v: []const f32,
    gt_u: []const f32,
    gt_v: []const f32,
    width: usize,
    height: usize,
) FlowMetrics {
    var epe_sum: f64 = 0.0;
    var aae_sum: f64 = 0.0;
    var vort_sum: f64 = 0.0;
    var div_sum: f64 = 0.0;
    var disc_edges: u32 = 0;

    // Exclude 4-pixel border to avoid out-of-frame boundary occlusions in EPE
    var count: usize = 0;
    for (4..height - 4) |y| {
        for (4..width - 4) |x| {
            const idx = y * width + x;
            const du = u[idx] - gt_u[idx];
            const dv = v[idx] - gt_v[idx];
            epe_sum += @sqrt(@as(f64, du * du + dv * dv));

            // Fleet & Jepson 3D angular error: arccos((u*ug + v*vg + 1) / (|u,v,1| * |ug,vg,1|))
            const num = @as(f64, u[idx]) * @as(f64, gt_u[idx]) + @as(f64, v[idx]) * @as(f64, gt_v[idx]) + 1.0;
            const d1 = @sqrt(@as(f64, u[idx] * u[idx] + v[idx] * v[idx]) + 1.0);
            const d2 = @sqrt(@as(f64, gt_u[idx] * gt_u[idx] + gt_v[idx] * gt_v[idx]) + 1.0);
            const cos_a = std.math.clamp(num / (d1 * d2), -1.0, 1.0);
            aae_sum += std.math.acos(cos_a);

            // Spatial derivatives of estimated flow for vorticity, divergence, and motion edges
            const ux = 0.5 * (u[idx + 1] - u[idx - 1]);
            const uy = 0.5 * (u[idx + width] - u[idx - width]);
            const vx = 0.5 * (v[idx + 1] - v[idx - 1]);
            const vy = 0.5 * (v[idx + width] - v[idx - width]);

            vort_sum += @abs(@as(f64, vx - uy));
            div_sum += @abs(@as(f64, ux + vy));

            const grad_mag2 = ux * ux + uy * uy + vx * vx + vy * vy;
            if (grad_mag2 > 0.35) {
                disc_edges += 1;
            }
            count += 1;
        }
    }

    const inv = if (count > 0) 1.0 / @as(f64, @floatFromInt(count)) else 0.0;
    return .{
        .epe_mean = @floatCast(epe_sum * inv),
        .aae_mean = @floatCast(aae_sum * inv),
        .discontinuity_edges = disc_edges,
        .mean_vorticity = @floatCast(vort_sum * inv),
        .mean_divergence = @floatCast(div_sum * inv),
    };
}
