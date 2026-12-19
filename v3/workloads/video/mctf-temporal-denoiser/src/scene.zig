const std = @import("std");
const types = @import("types.zig");
const FrameYuv = types.FrameYuv;
const Plane = types.Plane;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;
const CHROMA_W = types.CHROMA_W;
const CHROMA_H = types.CHROMA_H;

const PixelYuv = struct {
    y: f32,
    u: f32,
    v: f32,
};

// Synthesizes a clean multi-layer video frame at fractional timestamp t_rel in [-2.0 .. +2.0]
// Features:
//  - Panning architectural & textured background with gradients, brick joints, and sinusoidal foliage
//  - Independently moving foreground circular medallion with radial rings
//  - Independently moving high-contrast sliding bar placard (creates real occlusions)
fn evalScenePixel(fx: f32, fy: f32, t_rel: f32) PixelYuv {
    // 1. Background camera pan: (+1.75 px/frame X, -0.75 px/frame Y)
    const bx = fx - 1.75 * t_rel;
    const by = fy + 0.75 * t_rel;

    // Smooth low-light studio backdrop gradient
    var y_val: f32 = 42.0 + 0.45 * bx + 0.35 * by;
    var u_val: f32 = 122.0 + 18.0 * @sin(bx * 0.032) - 10.0 * @cos(by * 0.041);
    var v_val: f32 = 132.0 - 14.0 * @sin(by * 0.035) + 12.0 * @cos((bx + by) * 0.024);

    // Textured brick/masonry band in lower half
    if (by > 52.0) {
        const brick_row: i32 = @intFromFloat(@floor(by / 14.0));
        const stagger: f32 = if ((brick_row & 1) != 0) 11.0 else 0.0;
        const gx = @mod(bx + stagger, 22.0);
        const gy = @mod(by, 14.0);
        const mortar = (gx < 1.6) or (gy < 1.4);
        const grain = 10.0 * @sin(bx * 0.42 + by * 0.17) + 6.0 * @cos(bx * 0.21 - by * 0.53);
        if (mortar) {
            y_val = 58.0 + 0.3 * grain;
            u_val = 126.0;
            v_val = 128.0;
        } else {
            y_val = 96.0 + grain + 0.18 * bx;
            u_val = 108.0 + 6.0 * @sin(bx * 0.08);
            v_val = 152.0 + 8.0 * @cos(by * 0.09);
        }
    } else {
        // Upper textured sky/foliage diagonal wave pattern
        const wave = 18.0 * @sin(bx * 0.14 + by * 0.09) * @cos(bx * 0.07 - by * 0.13);
        const fine = 8.0 * @sin(bx * 0.55 - by * 0.38);
        y_val = 74.0 + wave + fine + 0.25 * by;
    }

    // 2. Foreground object A: moving circular emblem with concentric stripes
    // Velocity: (-2.5 px/frame X, +1.25 px/frame Y)
    const cx = 56.0 - 2.5 * t_rel;
    const cy = 54.0 + 1.25 * t_rel;
    const dx = fx - cx;
    const dy = fy - cy;
    const r2 = dx * dx + dy * dy;
    const radius: f32 = 21.0;
    if (r2 < radius * radius) {
        const r = @sqrt(r2);
        // Smooth anti-aliased edge
        const edge_alpha = std.math.clamp((radius - r) * 1.15, 0.0, 1.0);
        const ring = 26.0 * @sin(r * 0.95) + 14.0 * @cos((dx - dy) * 0.35);
        const fg_y = 148.0 + ring;
        const fg_u = 94.0 + 16.0 * @sin(dx * 0.12);
        const fg_v = 164.0 - 12.0 * @cos(dy * 0.12);
        y_val = y_val * (1.0 - edge_alpha) + fg_y * edge_alpha;
        u_val = u_val * (1.0 - edge_alpha) + fg_u * edge_alpha;
        v_val = v_val * (1.0 - edge_alpha) + fg_v * edge_alpha;
    }

    // 3. Foreground object B: sliding textured placard with vertical bars
    // Velocity: (+3.25 px/frame X, +0.5 px/frame Y)
    const rx0 = 96.0 + 3.25 * t_rel;
    const ry0 = 28.0 + 0.5 * t_rel;
    const rw: f32 = 34.0;
    const rh: f32 = 44.0;
    if (fx >= rx0 and fx <= rx0 + rw and fy >= ry0 and fy <= ry0 + rh) {
        const lx = fx - rx0;
        const ly = fy - ry0;
        const border = (lx < 2.2) or (lx > rw - 2.2) or (ly < 2.2) or (ly > rh - 2.2);
        if (border) {
            y_val = 205.0;
            u_val = 128.0;
            v_val = 128.0;
        } else {
            const stripe = 22.0 * @sin(lx * 0.82) + 12.0 * @cos(ly * 0.48);
            y_val = 126.0 + stripe;
            u_val = 158.0 - 10.0 * @sin(ly * 0.15);
            v_val = 104.0 + 10.0 * @cos(lx * 0.15);
        }
    }

    return .{
        .y = types.clampByte(y_val),
        .u = types.clampByte(u_val),
        .v = types.clampByte(v_val),
    };
}

// Deterministic Gaussian sample via Box-Muller using Zig stdlib Xoshiro256 PRNG
fn nextGaussianPair(rng: *std.Random.Xoshiro256) struct { f32, f32 } {
    const r = rng.random();
    const r1 = @max(1.0e-6, r.float(f32));
    const r2 = r.float(f32);
    const mag = @sqrt(-2.0 * @log(r1));
    const angle = 2.0 * std.math.pi * r2;
    return .{ mag * @cos(angle), mag * @sin(angle) };
}

pub fn generateCleanFrame(dst: FrameYuv, t_rel: f32) void {
    // Full-resolution Y plane
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const p = evalScenePixel(fx, fy, t_rel);
            dst.y.set(x, y, p.y);
        }
    }

    // 4:2:0 subsampled U/V planes (2x2 box average)
    for (0..CHROMA_H) |cy| {
        for (0..CHROMA_W) |cx| {
            var su: f32 = 0.0;
            var sv: f32 = 0.0;
            for (0..2) |dy| {
                for (0..2) |dx| {
                    const p = evalScenePixel(
                        @floatFromInt(cx * 2 + dx),
                        @floatFromInt(cy * 2 + dy),
                        t_rel,
                    );
                    su += p.u;
                    sv += p.v;
                }
            }
            dst.u.set(cx, cy, su * 0.25);
            dst.v.set(cx, cy, sv * 0.25);
        }
    }
}

// Applies realistic low-light ISO sensor grain:
// Poisson-Gaussian shot + read noise plus mild 3-tap horizontal sensor color-correlated grain.
pub fn generateNoisyFrame(dst: FrameYuv, t_rel: f32, seed: u64) void {
    generateCleanFrame(dst, t_rel);
    var rng = std.Random.Xoshiro256.init(seed);

    const read_sigma_y: f32 = 12.5;
    const shot_gain_y: f32 = 0.85;
    const read_sigma_c: f32 = 8.5;

    // Luma ISO noise
    for (0..HEIGHT) |y| {
        const row = dst.y.row(y);
        var prev_n: f32 = 0.0;
        var x: usize = 0;
        while (x < WIDTH) : (x += 2) {
            const g0, const g1 = nextGaussianPair(&rng);
            const sig0 = @sqrt(read_sigma_y * read_sigma_y + shot_gain_y * row[x]);
            const n0 = (0.88 * g0 + 0.12 * prev_n) * sig0;
            row[x] = types.clampByte(row[x] + n0);

            if (x + 1 < WIDTH) {
                const sig1 = @sqrt(read_sigma_y * read_sigma_y + shot_gain_y * row[x + 1]);
                const n1 = (0.88 * g1 + 0.12 * g0) * sig1;
                row[x + 1] = types.clampByte(row[x + 1] + n1);
            }
            prev_n = g1;
        }
    }

    // Chroma ISO noise
    for ([_]Plane{ dst.u, dst.v }) |plane| {
        for (0..CHROMA_H) |cy| {
            const row = plane.row(cy);
            var cx: usize = 0;
            while (cx < CHROMA_W) : (cx += 2) {
                const g0, const g1 = nextGaussianPair(&rng);
                row[cx] = types.clampByte(row[cx] + g0 * read_sigma_c);
                if (cx + 1 < CHROMA_W) {
                    row[cx + 1] = types.clampByte(row[cx + 1] + g1 * read_sigma_c);
                }
            }
        }
    }
}
