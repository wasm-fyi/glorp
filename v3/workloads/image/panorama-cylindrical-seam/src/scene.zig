const std = @import("std");
const math = std.math;
const types = @import("types.zig");

// Deterministic smooth value noise in 2D for natural mountain/cloud/water textures
inline fn hash2(ix: i32, iy: i32) f32 {
    var h: u32 = @bitCast(ix *% 374761393 +% iy *% 668265263);
    h = (h ^ (h >> 13)) *% 1274126177;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h & 0xFFFF)) * (1.0 / 65535.0);
}

fn valueNoise2(x: f32, y: f32) f32 {
    const ix: i32 = @intFromFloat(@floor(x));
    const iy: i32 = @intFromFloat(@floor(y));
    const fx = x - @as(f32, @floatFromInt(ix));
    const fy = y - @as(f32, @floatFromInt(iy));
    const ux = fx * fx * (3.0 - 2.0 * fx);
    const uy = fy * fy * (3.0 - 2.0 * fy);

    const a = hash2(ix, iy);
    const b = hash2(ix + 1, iy);
    const c = hash2(ix, iy + 1);
    const d = hash2(ix + 1, iy + 1);

    const ab = a + (b - a) * ux;
    const cd = c + (d - c) * ux;
    return ab + (cd - ab) * uy;
}

fn fbm2(x: f32, y: f32) f32 {
    var sum: f32 = 0.0;
    var amp: f32 = 0.5;
    var freq: f32 = 1.0;
    for (0..4) |_| {
        sum += amp * valueNoise2(x * freq, y * freq);
        freq *= 2.03;
        amp *= 0.5;
    }
    return sum;
}

// Evaluates panoramic world radiance at spherical ray direction (az = azimuth, el = elevation)
fn samplePanoramaWorld(az: f32, el: f32, frame_idx: usize) [3]f32 {
    // Horizon mountain ridgeline height as function of azimuth
    const ridge1 = 0.04 + 0.14 * @sin(az * 2.7 + 0.4) + 0.07 * @cos(az * 6.3 - 0.8) + 0.04 * fbm2(az * 3.5, 1.2);
    const ridge2 = -0.02 + 0.09 * @sin(az * 4.1 - 1.1) + 0.05 * fbm2(az * 7.2, 4.7);

    var r: f32 = 0.0;
    var g: f32 = 0.0;
    var b: f32 = 0.0;

    if (el > ridge1) {
        // Sky gradient + sunlit clouds + warm solar glow near az = 0.18, el = 0.24
        const sky_t = types.clampf((el - ridge1) * 2.2, 0.0, 1.0);
        const cloud = fbm2(az * 4.8 + 1.3, el * 7.5);
        const cloud_m = types.clampf((cloud - 0.52) * 3.2, 0.0, 1.0);
        r = (0.68 - 0.46 * sky_t) + 0.28 * cloud_m;
        g = (0.76 - 0.34 * sky_t) + 0.22 * cloud_m;
        b = (0.92 - 0.10 * sky_t) + 0.08 * cloud_m;

        const daz = az - 0.18;
        const del = el - 0.22;
        const sun_d2 = daz * daz + del * del;
        if (sun_d2 < 0.04) {
            const glow = @exp(-sun_d2 * 65.0);
            r += glow * 0.65;
            g += glow * 0.52;
            b += glow * 0.25;
        }
    } else if (el > ridge2) {
        // Distant alpine ridge with snow peaks & shadowed crevices
        const tex = fbm2(az * 14.0, el * 22.0);
        const snow = types.clampf((el - 0.11 + 0.04 * tex) * 9.0, 0.0, 1.0);
        const rock_r = 0.26 + 0.16 * tex;
        const rock_g = 0.29 + 0.14 * tex;
        const rock_b = 0.38 + 0.15 * tex;
        r = rock_r * (1.0 - snow) + 0.90 * snow;
        g = rock_g * (1.0 - snow) + 0.92 * snow;
        b = rock_b * (1.0 - snow) + 0.96 * snow;
    } else if (el > -0.10) {
        // Forested foothills & lakeside village structures
        const foli = fbm2(az * 24.0, el * 28.0);
        r = 0.14 + 0.18 * foli;
        g = 0.30 + 0.26 * foli;
        b = 0.12 + 0.10 * foli;

        // Crisp architectural cabin silhouettes along shoreline for strong alignment landmarks
        const cell = @floor((az + 1.5) * 9.0);
        const frac = (az + 1.5) * 9.0 - cell;
        if (frac > 0.35 and frac < 0.52 and el > -0.09 and el < -0.035) {
            r = 0.72;
            g = 0.56;
            b = 0.42;
        }
    } else {
        // Rippling lake reflecting sky & mountains
        const ripple = @sin(el * 120.0 + fbm2(az * 18.0, el * 40.0) * 5.0) * 0.04;
        const depth = types.clampf((-el - 0.10) * 3.5, 0.0, 1.0);
        r = 0.18 - 0.06 * depth + ripple;
        g = 0.34 - 0.08 * depth + ripple;
        b = 0.54 - 0.05 * depth + ripple * 1.2;
    }

    // Deliberate subtle moving foreground element in overlap zones (e.g. sailboat drifting across lake)
    // Forces GraphCut seam optimizer to cut cleanly around moving objects rather than bisecting them!
    const boat_az: f32 = -0.14 + @as(f32, @floatFromInt(frame_idx)) * 0.042;
    const boat_el: f32 = -0.135;
    if (@abs(az - boat_az) < 0.022 and el > boat_el and el < boat_el + 0.052) {
        const sail_w = (boat_el + 0.052 - el) * 0.42;
        if (@abs(az - boat_az) < sail_w) {
            r = 0.94;
            g = 0.24;
            b = 0.18;
        }
    }

    return .{
        types.clampf(r, 0.0, 1.0),
        types.clampf(g, 0.0, 1.0),
        types.clampf(b, 0.0, 1.0),
    };
}

pub const CameraSpec = struct {
    yaw_rad: f32,
    exposure_gain: f32,
};

pub const CAMERAS = [types.NUM_FRAMES]CameraSpec{
    .{ .yaw_rad = -0.45, .exposure_gain = 0.82 },
    .{ .yaw_rad = -0.15, .exposure_gain = 1.08 },
    .{ .yaw_rad = 0.15, .exposure_gain = 0.89 },
    .{ .yaw_rad = 0.45, .exposure_gain = 1.16 },
};

// Renders all 4 overlapping perspective pinhole camera frames with distinct exposure gains & vignetting
pub fn renderCameraFrames(alloc: std.mem.Allocator) ![types.NUM_FRAMES]types.ImageRGBF {
    var frames: [types.NUM_FRAMES]types.ImageRGBF = undefined;
    const cx: f32 = @as(f32, @floatFromInt(types.SRC_W)) * 0.5;
    const cy: f32 = @as(f32, @floatFromInt(types.SRC_H)) * 0.5;
    const inv_r2: f32 = 1.0 / (cx * cx + cy * cy);

    for (0..types.NUM_FRAMES) |fi| {
        frames[fi] = try types.ImageRGBF.init(alloc, types.SRC_W, types.SRC_H);
        const cam = CAMERAS[fi];
        const cos_y = @cos(cam.yaw_rad);
        const sin_y = @sin(cam.yaw_rad);

        for (0..types.SRC_H) |py| {
            const dy = @as(f32, @floatFromInt(py)) - cy;
            const row_off = py * types.SRC_W;
            for (0..types.SRC_W) |px| {
                const dx = @as(f32, @floatFromInt(px)) - cx;
                // Camera-space ray (dx, -dy, f) rotated by yaw around Y axis
                const wx = dx * cos_y + types.FOCAL_PX * sin_y;
                const wz = -dx * sin_y + types.FOCAL_PX * cos_y;
                const wy = -dy;

                const az = math.atan2(wx, wz);
                const el = math.atan2(wy, @sqrt(wx * wx + wz * wz));

                const rgb = samplePanoramaWorld(az, el, fi);
                // Mild cosine^4-like optical vignetting + camera exposure mismatch
                const r2 = (dx * dx + dy * dy) * inv_r2;
                const vig = 1.0 - 0.10 * r2;
                const scale = cam.exposure_gain * vig;

                const idx = row_off + px;
                frames[fi].r[idx] = types.clampf(rgb[0] * scale, 0.0, 1.0);
                frames[fi].g[idx] = types.clampf(rgb[1] * scale, 0.0, 1.0);
                frames[fi].b[idx] = types.clampf(rgb[2] * scale, 0.0, 1.0);
            }
        }
    }
    return frames;
}
