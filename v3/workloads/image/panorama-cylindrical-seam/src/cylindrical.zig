const std = @import("std");
const math = std.math;
const types = @import("types.zig");
const scene = @import("scene.zig");

pub const WarpResult = struct {
    frames: [types.NUM_FRAMES]types.WarpedFrame,
    pano_w: usize,
    pano_h: usize,
};

inline fn forwardCylindrical(px: f32, py: f32, cx: f32, cy: f32, f: f32, yaw: f32) [2]f32 {
    const dx = px - cx;
    const dy = py - cy;
    const u = f * (math.atan2(dx, f) + yaw);
    const v = f * dy / @sqrt(dx * dx + f * f);
    return .{ u, v };
}

fn computeSobelGradient(img: *const types.ImageRGBF, valid: []const u8, grad: []f32) void {
    const w = img.w;
    const h = img.h;
    @memset(grad, 0.0);
    if (w < 3 or h < 3) return;

    for (1..h - 1) |y| {
        const rm = (y - 1) * w;
        const r0 = y * w;
        const rp = (y + 1) * w;
        for (1..w - 1) |x| {
            const idx = r0 + x;
            if (valid[idx] == 0) continue;
            // Luma approximation 0.299R + 0.587G + 0.114B via inline helper
            const l_tl = 0.299 * img.r[rm + x - 1] + 0.587 * img.g[rm + x - 1] + 0.114 * img.b[rm + x - 1];
            const l_tc = 0.299 * img.r[rm + x] + 0.587 * img.g[rm + x] + 0.114 * img.b[rm + x];
            const l_tr = 0.299 * img.r[rm + x + 1] + 0.587 * img.g[rm + x + 1] + 0.114 * img.b[rm + x + 1];
            const l_ml = 0.299 * img.r[r0 + x - 1] + 0.587 * img.g[r0 + x - 1] + 0.114 * img.b[r0 + x - 1];
            const l_mr = 0.299 * img.r[r0 + x + 1] + 0.587 * img.g[r0 + x + 1] + 0.114 * img.b[r0 + x + 1];
            const l_bl = 0.299 * img.r[rp + x - 1] + 0.587 * img.g[rp + x - 1] + 0.114 * img.b[rp + x - 1];
            const l_bc = 0.299 * img.r[rp + x] + 0.587 * img.g[rp + x] + 0.114 * img.b[rp + x];
            const l_br = 0.299 * img.r[rp + x + 1] + 0.587 * img.g[rp + x + 1] + 0.114 * img.b[rp + x + 1];

            const gx = (-l_tl + l_tr) + 2.0 * (-l_ml + l_mr) + (-l_bl + l_br);
            const gy = (-l_tl - 2.0 * l_tc - l_tr) + (l_bl + 2.0 * l_bc + l_br);
            grad[idx] = @sqrt(gx * gx + gy * gy) * 0.25;
        }
    }
}

pub fn warpFramesCylindrical(
    alloc: std.mem.Allocator,
    src_frames: *const [types.NUM_FRAMES]types.ImageRGBF,
) !WarpResult {
    const cx: f32 = @as(f32, @floatFromInt(types.SRC_W)) * 0.5;
    const cy: f32 = @as(f32, @floatFromInt(types.SRC_H)) * 0.5;
    const f: f32 = types.FOCAL_PX;

    var min_u: [types.NUM_FRAMES]i32 = undefined;
    var max_u: [types.NUM_FRAMES]i32 = undefined;
    var min_v: [types.NUM_FRAMES]i32 = undefined;
    var max_v: [types.NUM_FRAMES]i32 = undefined;

    var global_min_u: i32 = 1_000_000;
    var global_max_u: i32 = -1_000_000;
    var global_min_v: i32 = 1_000_000;
    var global_max_v: i32 = -1_000_000;

    // 1. Project border pixels of every frame to obtain exact cylindrical bounding boxes
    for (0..types.NUM_FRAMES) |fi| {
        var u_min: f32 = 1e9;
        var u_max: f32 = -1e9;
        var v_min: f32 = 1e9;
        var v_max: f32 = -1e9;
        const yaw = scene.CAMERAS[fi].yaw_rad;

        for (0..types.SRC_H) |y| {
            for ([2]usize{ 0, types.SRC_W - 1 }) |x| {
                const p = forwardCylindrical(@floatFromInt(x), @floatFromInt(y), cx, cy, f, yaw);
                u_min = @min(u_min, p[0]);
                u_max = @max(u_max, p[0]);
                v_min = @min(v_min, p[1]);
                v_max = @max(v_max, p[1]);
            }
        }
        for (0..types.SRC_W) |x| {
            for ([2]usize{ 0, types.SRC_H - 1 }) |y| {
                const p = forwardCylindrical(@floatFromInt(x), @floatFromInt(y), cx, cy, f, yaw);
                u_min = @min(u_min, p[0]);
                u_max = @max(u_max, p[0]);
                v_min = @min(v_min, p[1]);
                v_max = @max(v_max, p[1]);
            }
        }

        min_u[fi] = @intFromFloat(@floor(u_min));
        max_u[fi] = @intFromFloat(@ceil(u_max));
        min_v[fi] = @intFromFloat(@floor(v_min));
        max_v[fi] = @intFromFloat(@ceil(v_max));

        global_min_u = @min(global_min_u, min_u[fi]);
        global_max_u = @max(global_max_u, max_u[fi]);
        global_min_v = @min(global_min_v, min_v[fi]);
        global_max_v = @max(global_max_v, max_v[fi]);
    }

    const pano_w: usize = @intCast(global_max_u - global_min_u + 1);
    const pano_h: usize = @intCast(global_max_v - global_min_v + 1);

    // 2. Inverse-map cylindrical coordinates back into perspective frames with SIMD bilinear sampling
    var warped: [types.NUM_FRAMES]types.WarpedFrame = undefined;
    for (0..types.NUM_FRAMES) |fi| {
        const w: usize = @intCast(max_u[fi] - min_u[fi] + 1);
        const h: usize = @intCast(max_v[fi] - min_v[fi] + 1);
        const img = try types.ImageRGBF.init(alloc, w, h);
        const valid = try alloc.alloc(u8, w * h);
        const seam = try alloc.alloc(u8, w * h);
        const grad = try alloc.alloc(f32, w * h);
        @memset(valid, 0);
        @memset(seam, 0);

        const yaw = scene.CAMERAS[fi].yaw_rad;
        const src = &src_frames[fi];

        // Precompute per-column inverse cylindrical angle factors (tan_theta, sec_theta)
        const tan_col = try alloc.alloc(f32, w);
        const sec_col = try alloc.alloc(f32, w);
        for (0..w) |lx| {
            const u = @as(f32, @floatFromInt(min_u[fi] + @as(i32, @intCast(lx))));
            const theta = u / f - yaw;
            const c = @cos(theta);
            const s = @sin(theta);
            tan_col[lx] = if (@abs(c) > 1e-4) (s / c) else 1e4;
            sec_col[lx] = if (@abs(c) > 1e-4) (1.0 / c) else 1e4;
        }

        for (0..h) |ly| {
            const v = @as(f32, @floatFromInt(min_v[fi] + @as(i32, @intCast(ly))));
            const row_off = ly * w;

            for (0..w) |lx| {
                const sx = f * tan_col[lx] + cx;
                const sy = v * sec_col[lx] + cy;

                if (sx >= 0.0 and sx < @as(f32, @floatFromInt(types.SRC_W - 1)) and
                    sy >= 0.0 and sy < @as(f32, @floatFromInt(types.SRC_H - 1)))
                {
                    const x0: usize = @intFromFloat(sx);
                    const y0: usize = @intFromFloat(sy);
                    const fx = sx - @as(f32, @floatFromInt(x0));
                    const fy = sy - @as(f32, @floatFromInt(y0));

                    const w00 = (1.0 - fx) * (1.0 - fy);
                    const w10 = fx * (1.0 - fy);
                    const w01 = (1.0 - fx) * fy;
                    const w11 = fx * fy;
                    const wv: types.Vec4f = .{ w00, w10, w01, w11 };

                    const p00 = y0 * types.SRC_W + x0;
                    const p10 = p00 + 1;
                    const p01 = p00 + types.SRC_W;
                    const p11 = p01 + 1;

                    const vr: types.Vec4f = .{ src.r[p00], src.r[p10], src.r[p01], src.r[p11] };
                    const vg: types.Vec4f = .{ src.g[p00], src.g[p10], src.g[p01], src.g[p11] };
                    const vb: types.Vec4f = .{ src.b[p00], src.b[p10], src.b[p01], src.b[p11] };

                    const out_idx = row_off + lx;
                    img.r[out_idx] = @reduce(.Add, vr * wv);
                    img.g[out_idx] = @reduce(.Add, vg * wv);
                    img.b[out_idx] = @reduce(.Add, vb * wv);
                    valid[out_idx] = 1;
                    seam[out_idx] = 1;
                }
            }
        }

        computeSobelGradient(&img, valid, grad);

        warped[fi] = .{
            .id = fi,
            .yaw_rad = yaw,
            .roi = .{
                .x0 = min_u[fi] - global_min_u,
                .y0 = min_v[fi] - global_min_v,
                .w = w,
                .h = h,
            },
            .img = img,
            .valid = valid,
            .seam = seam,
            .grad = grad,
        };
    }

    return .{
        .frames = warped,
        .pano_w = pano_w,
        .pano_h = pano_h,
    };
}
