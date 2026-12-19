const types = @import("types.zig");

fn clampIdx(v: isize, hi: usize) usize {
    if (v <= 0) return 0;
    const u: usize = @intCast(v);
    return if (u >= hi) hi - 1 else u;
}

fn clampFloat(v: f32, lo: f32, hi: f32) f32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/// Builds 3-level Gaussian pyramid by separable 5-tap [1, 4, 6, 4, 1]/16 downsampling.
pub fn buildPyramid(pyr: []f32, horiz: []f32) void {
    for (0..types.NUM_LEVELS - 1) |lvl| {
        const sw = types.LEVELS[lvl].w;
        const sh = types.LEVELS[lvl].h;
        const src = pyr[types.LEVELS[lvl].offset .. types.LEVELS[lvl].offset + sw * sh];

        const dw = types.LEVELS[lvl + 1].w;
        const dh = types.LEVELS[lvl + 1].h;
        const dst = pyr[types.LEVELS[lvl + 1].offset .. types.LEVELS[lvl + 1].offset + dw * dh];

        for (0..sh) |y| {
            const srow = src[y * sw .. (y + 1) * sw];
            const hrow = horiz[y * dw .. (y + 1) * dw];
            for (0..dw) |dx| {
                const sx: isize = @intCast(dx * 2);
                const sum = srow[clampIdx(sx - 2, sw)] * 1.0 +
                    srow[clampIdx(sx - 1, sw)] * 4.0 +
                    srow[@intCast(sx)] * 6.0 +
                    srow[clampIdx(sx + 1, sw)] * 4.0 +
                    srow[clampIdx(sx + 2, sw)] * 1.0;
                hrow[dx] = sum * (1.0 / 16.0);
            }
        }

        for (0..dh) |dy| {
            const sy: isize = @intCast(dy * 2);
            const r_2 = horiz[clampIdx(sy - 2, sh) * dw ..][0..dw];
            const r_1 = horiz[clampIdx(sy - 1, sh) * dw ..][0..dw];
            const r0 = horiz[@as(usize, @intCast(sy)) * dw ..][0..dw];
            const r1 = horiz[clampIdx(sy + 1, sh) * dw ..][0..dw];
            const r2 = horiz[clampIdx(sy + 2, sh) * dw ..][0..dw];
            const drow = dst[dy * dw .. (dy + 1) * dw];
            for (0..dw) |dx| {
                drow[dx] = (r_2[dx] + 4.0 * r_1[dx] + 6.0 * r0[dx] + 4.0 * r1[dx] + r2[dx]) * (1.0 / 16.0);
            }
        }
    }
}

/// Bilinearly warps `src` at (x + u, y + v) into `dst` for incremental Horn-Schunck updates.
pub fn warpFrameBilinear(
    src: []const f32,
    u: []const f32,
    v: []const f32,
    dst: []f32,
    w: usize,
    h: usize,
) void {
    const max_x: f32 = @floatFromInt(w - 1);
    const max_y: f32 = @floatFromInt(h - 1);

    for (0..h) |y| {
        const yf: f32 = @floatFromInt(y);
        for (0..w) |x| {
            const idx = y * w + x;
            const xf: f32 = @floatFromInt(x);
            const sx = clampFloat(xf + u[idx], 0.0, max_x);
            const sy = clampFloat(yf + v[idx], 0.0, max_y);

            const x0: usize = @intFromFloat(sx);
            const y0: usize = @intFromFloat(sy);
            const x1: usize = if (x0 + 1 < w) x0 + 1 else x0;
            const y1: usize = if (y0 + 1 < h) y0 + 1 else y0;
            const fx = sx - @as(f32, @floatFromInt(x0));
            const fy = sy - @as(f32, @floatFromInt(y0));

            const p00 = src[y0 * w + x0];
            const p10 = src[y0 * w + x1];
            const p01 = src[y1 * w + x0];
            const p11 = src[y1 * w + x1];

            dst[idx] = (1.0 - fy) * ((1.0 - fx) * p00 + fx * p10) +
                fy * ((1.0 - fx) * p01 + fx * p11);
        }
    }
}

/// Classic Horn-Schunck 2x2x2 cube spatiotemporal derivatives (Ix, Iy, It).
pub fn computeHornSchunckDerivatives(
    img0: []const f32,
    img1: []const f32,
    ix: []f32,
    iy: []f32,
    it: []f32,
    w: usize,
    h: usize,
) void {
    for (0..h) |y| {
        const y1 = if (y + 1 < h) y + 1 else y;
        for (0..w) |x| {
            const x1 = if (x + 1 < w) x + 1 else x;
            const idx = y * w + x;

            const a00 = img0[y * w + x];
            const a10 = img0[y * w + x1];
            const a01 = img0[y1 * w + x];
            const a11 = img0[y1 * w + x1];

            const b00 = img1[y * w + x];
            const b10 = img1[y * w + x1];
            const b01 = img1[y1 * w + x];
            const b11 = img1[y1 * w + x1];

            ix[idx] = 0.25 * ((a10 - a00) + (a11 - a01) + (b10 - b00) + (b11 - b01));
            iy[idx] = 0.25 * ((a01 - a00) + (a11 - a10) + (b01 - b00) + (b11 - b10));
            it[idx] = 0.25 * ((b00 - a00) + (b10 - a10) + (b01 - a01) + (b11 - a11));
        }
    }
}
