const std = @import("std");
const types = @import("types.zig");
const FrameRgb = types.FrameRgb;
const Plane = types.Plane;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;

const PixelRgb = struct {
    r: f32,
    g: f32,
    b: f32,
};

// Synthesizes a multi-layer parallax RGB video scene at continuous timestamp t in [0.0 .. 1.0]:
//   Layer 0 (Far background):  slow drift (+2.0, +0.5) px with richly textured sky & masonry terrain
//   Layer 1 (Midground panel): counter-drifting (-3.5, +1.0) px textured diagonal panel
//   Layer 2 (Foreground disc): fast moving (+7.5, -2.5) px richly textured circular emblem (occluder)
//   Layer 3 (Foreground kite): fast moving (-6.0, -1.5) px rotated diamond banner (occluder)
// Designed so every layer has strong spatial texture (observable by optical flow) AND genuine
// occlusion/disocclusion boundaries that naive linear blending destroys via double-vision ghosting.
fn evalParallaxScene(fx: f32, fy: f32, t: f32) PixelRgb {
    // --- Layer 0: Far textured background (+2.0, +0.5) ---
    const bx = fx - 2.0 * t;
    const by = fy - 0.5 * t;

    var r: f32 = 46.0 + 0.35 * bx + 26.0 * @sin(bx * 0.14 + by * 0.08) + 14.0 * @cos(bx * 0.31 - by * 0.23);
    var g: f32 = 72.0 + 0.42 * by + 24.0 * @cos(bx * 0.11 - by * 0.15) + 12.0 * @sin(bx * 0.27 + by * 0.29);
    var b: f32 = 112.0 + 0.22 * (160.0 - bx) + 20.0 * @sin((bx - by) * 0.18);

    // Textured rolling ground band in lower half
    const horizon = 64.0 + 6.0 * @sin(bx * 0.075);
    if (by > horizon) {
        const checker = 22.0 * @sin(bx * 0.36) * @cos(by * 0.36) + 14.0 * @sin(bx * 0.19 + by * 0.24);
        r = 88.0 + checker + 0.25 * (by - horizon);
        g = 114.0 + 0.9 * checker + 10.0 * @cos(bx * 0.28);
        b = 64.0 + 0.5 * checker;
    }

    // --- Layer 1: Midground textured rectangular panel (-3.5, +1.0) ---
    const mx0 = 24.0 - 3.5 * t;
    const my0 = 22.0 + 1.0 * t;
    const mw: f32 = 46.0;
    const mh: f32 = 52.0;
    if (fx >= mx0 and fx <= mx0 + mw and fy >= my0 and fy <= my0 + mh) {
        const lx = fx - mx0;
        const ly = fy - my0;
        const dx_e = @min(lx, mw - lx);
        const dy_e = @min(ly, mh - ly);
        const alpha = std.math.clamp(@min(dx_e, dy_e) * 0.85, 0.0, 1.0);
        const stripe = 34.0 * @sin((lx + ly) * 0.48) + 18.0 * @cos((lx - ly) * 0.35);
        const mr = 166.0 + stripe;
        const mg = 118.0 + 0.65 * stripe;
        const mb = 78.0 - 0.5 * stripe;
        r = r * (1.0 - alpha) + mr * alpha;
        g = g * (1.0 - alpha) + mg * alpha;
        b = b * (1.0 - alpha) + mb * alpha;
    }

    // --- Layer 2: Foreground textured circular disc (+7.5, -2.5) ---
    const cx = 64.0 + 7.5 * t;
    const cy = 66.0 - 2.5 * t;
    const dcx = fx - cx;
    const dcy = fy - cy;
    const dist2 = dcx * dcx + dcy * dcy;
    const rad: f32 = 22.0;
    if (dist2 < rad * rad) {
        const dist = @sqrt(dist2);
        const alpha = std.math.clamp((rad - dist) * 0.9, 0.0, 1.0);
        const radial = 38.0 * @sin(dist * 0.72) + 24.0 * @cos(dcx * 0.38 - dcy * 0.28);
        const fr = 202.0 + radial;
        const fg = 82.0 + 0.8 * radial + 26.0 * @sin(dcy * 0.32);
        const fb = 94.0 - 0.6 * radial + 20.0 * @cos(dcx * 0.25);
        r = r * (1.0 - alpha) + fr * alpha;
        g = g * (1.0 - alpha) + fg * alpha;
        b = b * (1.0 - alpha) + fb * alpha;
    }

    // --- Layer 3: Foreground textured diamond banner (-6.0, -1.5) ---
    const kx = 122.0 - 6.0 * t;
    const ky = 52.0 - 1.5 * t;
    const lkx = fx - kx;
    const lky = fy - ky;
    const manh = @abs(lkx) * 0.92 + @abs(lky) * 1.08;
    const krad: f32 = 22.0;
    if (manh < krad) {
        const alpha = std.math.clamp((krad - manh) * 0.85, 0.0, 1.0);
        const tex = 36.0 * @cos(lkx * 0.55) * @cos(lky * 0.55) + 20.0 * @sin((lkx - lky) * 0.42);
        const kr = 76.0 + 0.7 * tex;
        const kg = 188.0 + tex;
        const kb = 196.0 - 0.5 * tex;
        r = r * (1.0 - alpha) + kr * alpha;
        g = g * (1.0 - alpha) + kg * alpha;
        b = b * (1.0 - alpha) + kb * alpha;
    }

    return .{
        .r = types.clampByte(r),
        .g = types.clampByte(g),
        .b = types.clampByte(b),
    };
}

pub fn generateFrame(dst: FrameRgb, t: f32) void {
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const p = evalParallaxScene(fx, fy, t);
            dst.r.set(x, y, p.r);
            dst.g.set(x, y, p.g);
            dst.b.set(x, y, p.b);
        }
    }
}

pub fn rgbToLuma(src: FrameRgb, dst: Plane) void {
    const V4 = @Vector(4, f32);
    const wr: V4 = @splat(0.299 / 255.0);
    const wg: V4 = @splat(0.587 / 255.0);
    const wb: V4 = @splat(0.114 / 255.0);

    const n = src.r.data.len;
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vr: V4 = src.r.data[i..][0..4].*;
        const vg: V4 = src.g.data[i..][0..4].*;
        const vb: V4 = src.b.data[i..][0..4].*;
        var yv = @mulAdd(V4, wr, vr, wb * vb);
        yv = @mulAdd(V4, wg, vg, yv);
        dst.data[i..][0..4].* = yv;
    }
    while (i < n) : (i += 1) {
        dst.data[i] = (0.299 * src.r.data[i] + 0.587 * src.g.data[i] + 0.114 * src.b.data[i]) * (1.0 / 255.0);
    }
}
