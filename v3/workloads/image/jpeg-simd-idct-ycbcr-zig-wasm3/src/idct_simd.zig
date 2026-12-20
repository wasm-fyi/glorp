pub const Vec8i16 = @Vector(8, i16);
pub const Vec8i32 = @Vector(8, i32);
pub const Vec4i32 = @Vector(4, i32);
pub const Vec16u8 = @Vector(16, u8);

/// 8x8 i16x8 SIMD matrix transpose using 3-stage @shuffle butterflies.
pub inline fn transpose8x8(r: *[8]Vec8i16) void {
    // Stage 1: 2x2 interleave adjacent rows
    const a0 = @shuffle(i16, r[0], r[1], [8]i32{ 0, -1, 2, -3, 4, -5, 6, -7 });
    const a1 = @shuffle(i16, r[0], r[1], [8]i32{ 1, -2, 3, -4, 5, -6, 7, -8 });
    const a2 = @shuffle(i16, r[2], r[3], [8]i32{ 0, -1, 2, -3, 4, -5, 6, -7 });
    const a3 = @shuffle(i16, r[2], r[3], [8]i32{ 1, -2, 3, -4, 5, -6, 7, -8 });
    const a4 = @shuffle(i16, r[4], r[5], [8]i32{ 0, -1, 2, -3, 4, -5, 6, -7 });
    const a5 = @shuffle(i16, r[4], r[5], [8]i32{ 1, -2, 3, -4, 5, -6, 7, -8 });
    const a6 = @shuffle(i16, r[6], r[7], [8]i32{ 0, -1, 2, -3, 4, -5, 6, -7 });
    const a7 = @shuffle(i16, r[6], r[7], [8]i32{ 1, -2, 3, -4, 5, -6, 7, -8 });

    // Stage 2: 4x4 interleave pairs
    const b0 = @shuffle(i16, a0, a2, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    const b1 = @shuffle(i16, a1, a3, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    const b2 = @shuffle(i16, a0, a2, [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 });
    const b3 = @shuffle(i16, a1, a3, [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 });
    const b4 = @shuffle(i16, a4, a6, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    const b5 = @shuffle(i16, a5, a7, [8]i32{ 0, 1, -1, -2, 4, 5, -5, -6 });
    const b6 = @shuffle(i16, a4, a6, [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 });
    const b7 = @shuffle(i16, a5, a7, [8]i32{ 2, 3, -3, -4, 6, 7, -7, -8 });

    // Stage 3: 8x8 interleave halves
    r[0] = @shuffle(i16, b0, b4, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    r[1] = @shuffle(i16, b1, b5, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    r[2] = @shuffle(i16, b2, b6, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    r[3] = @shuffle(i16, b3, b7, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    r[4] = @shuffle(i16, b0, b4, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
    r[5] = @shuffle(i16, b1, b5, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
    r[6] = @shuffle(i16, b2, b6, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
    r[7] = @shuffle(i16, b3, b7, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
}

inline fn mulShift12(v: Vec8i32, c: i32) Vec8i32 {
    const cv: Vec8i32 = @splat(c);
    const round: Vec8i32 = @splat(2048);
    const sh: @Vector(8, u5) = @splat(12);
    return (v * cv + round) >> sh;
}

/// 8-wide 1D AAN IDCT across 8 rows simultaneously (each vector holds one frequency index across 8 lanes).
inline fn idct1dSimd8(w: *[8]Vec8i32) void {
    const t10 = w[0] + w[4];
    const t11 = w[0] - w[4];
    const t13 = w[2] + w[6];
    const t12 = mulShift12(w[2] - w[6], 5793) - t13; // sqrt(2) * 4096

    const t0 = t10 + t13;
    const t3 = t10 - t13;
    const t1 = t11 + t12;
    const t2 = t11 - t12;

    const z13 = w[5] + w[3];
    const z10 = w[5] - w[3];
    const z11 = w[1] + w[7];
    const z12 = w[1] - w[7];

    const t7 = z11 + z13;
    const t11o = mulShift12(z11 - z13, 5793);
    const z5 = mulShift12(z10 + z12, 7568);
    const t10o = mulShift12(z12, 4433) - z5;
    const t12o = mulShift12(z10, -10703) + z5;
    const t6 = t12o - t7;
    const t5 = t11o - t6;
    const t4 = t10o + t5;

    w[0] = t0 + t7;
    w[1] = t1 + t6;
    w[2] = t2 + t5;
    w[3] = t3 - t4;
    w[4] = t3 + t4;
    w[5] = t2 - t5;
    w[6] = t1 - t6;
    w[7] = t0 - t7;
}

/// AAN IDCT pre-scale table in Q12 for dequantized coefficients.
const aan_prescale: [8]i32 = .{ 11585, 16069, 15137, 13623, 11585, 9102, 6270, 3196 };

/// Vectorized 8x8 integer IDCT: dequantized i16 block -> clamped [0..255] u8 pixel block.
pub fn idct8x8Simd(dequant: *const [64]i16, out_px: *[64]u8) void {
    var rows16: [8]Vec8i16 = undefined;
    for (0..8) |r| {
        const base = r * 8;
        rows16[r] = dequant[base..][0..8].*;
    }

    // Transpose so each vector holds 8 elements of column u, then pre-scale & run 1D IDCT
    transpose8x8(&rows16);

    var w: [8]Vec8i32 = undefined;
    const sh12: @Vector(8, u5) = @splat(12);
    for (0..8) |r| {
        const v32: Vec8i32 = rows16[r];
        const sv: Vec8i32 = .{
            aan_prescale[0], aan_prescale[1], aan_prescale[2], aan_prescale[3],
            aan_prescale[4], aan_prescale[5], aan_prescale[6], aan_prescale[7],
        };
        const r_scale: Vec8i32 = @splat(aan_prescale[r]);
        // Scale by prescale[r] * prescale[c] >> 20 (same Q4 net factor as reference)
        w[r] = (v32 * r_scale * sv) >> @as(@Vector(8, u5), @splat(20));
    }

    idct1dSimd8(&w);

    // Pack back to i16 with >> 2 intermediate scaling, transpose, and run second 1D IDCT
    const sh2: @Vector(8, u5) = @splat(2);
    const r2: Vec8i32 = @splat(2);
    for (0..8) |r| {
        const scaled = (w[r] + r2) >> sh2;
        rows16[r] = @intCast(@min(@max(scaled, @as(Vec8i32, @splat(-32768))), @as(Vec8i32, @splat(32767))));
    }
    transpose8x8(&rows16);

    for (0..8) |r| {
        w[r] = rows16[r];
    }
    idct1dSimd8(&w);
    _ = sh12;

    // Final shift >> 8, add +128 bias, clamp [0, 255]
    const round8: Vec8i32 = @splat(128);
    const sh8: @Vector(8, u5) = @splat(8);
    const bias: Vec8i32 = @splat(128);
    const lo: Vec8i32 = @splat(0);
    const hi: Vec8i32 = @splat(255);

    for (0..8) |r| {
        const shifted = ((w[r] + round8) >> sh8) + bias;
        const clamped = @min(@max(shifted, lo), hi);
        const packed_u8: @Vector(8, u8) = @intCast(clamped);
        out_px[r * 8 ..][0..8].* = packed_u8;
    }
}

/// Convert 4:2:0 YCbCr 16x16 MCU (4 Y blocks, 1 Cb, 1 Cr) to RGBA8 using SIMD128 + clamping shuffle.
pub fn ycbcr420ToRgbaSimd(
    y_blocks: *const [4][64]u8,
    cb_block: *const [64]u8,
    cr_block: *const [64]u8,
    rgba_out: []u8,
    stride_bytes: usize,
) void {
    const c_128: Vec8i32 = @splat(128);
    const c_359: Vec8i32 = @splat(359);
    const c_88: Vec8i32 = @splat(88);
    const c_183: Vec8i32 = @splat(183);
    const c_454: Vec8i32 = @splat(454);
    const lo: Vec8i32 = @splat(0);
    const hi: Vec8i32 = @splat(255);
    const sh8: @Vector(8, u5) = @splat(8);

    for (0..16) |py| {
        const yb_row = (py >> 3) * 2;
        const y_in_row = (py & 7) * 8;
        const c_row = (py >> 1) * 8;
        const out_row = rgba_out[py * stride_bytes ..];

        // Process left 8 pixels (Y block col 0) and right 8 pixels (Y block col 1)
        inline for (0..2) |bx| {
            const y_vec_u8: @Vector(8, u8) = y_blocks[yb_row + bx][y_in_row..][0..8].*;
            const y_v: Vec8i32 = y_vec_u8;

            // Upsample 4 chroma samples to 8 pixels via 2x nearest-neighbor shuffle
            const c_off = c_row + bx * 4;
            const cb4: @Vector(4, u8) = cb_block[c_off..][0..4].*;
            const cr4: @Vector(4, u8) = cr_block[c_off..][0..4].*;
            const cb_up = @shuffle(u8, cb4, cb4, [8]i32{ 0, 0, 1, 1, 2, 2, 3, 3 });
            const cr_up = @shuffle(u8, cr4, cr4, [8]i32{ 0, 0, 1, 1, 2, 2, 3, 3 });

            const cb_v: Vec8i32 = @as(Vec8i32, cb_up) - c_128;
            const cr_v: Vec8i32 = @as(Vec8i32, cr_up) - c_128;

            const r32 = @min(@max(y_v + ((c_359 * cr_v + c_128) >> sh8), lo), hi);
            const g32 = @min(@max(y_v - ((c_88 * cb_v + c_183 * cr_v + c_128) >> sh8), lo), hi);
            const b32 = @min(@max(y_v + ((c_454 * cb_v + c_128) >> sh8), lo), hi);

            const r8: @Vector(8, u8) = @intCast(r32);
            const g8: @Vector(8, u8) = @intCast(g32);
            const b8: @Vector(8, u8) = @intCast(b32);
            const a8: @Vector(8, u8) = @splat(255);

            // Interleave R,G,B,A into 2x 16-byte RGBA vectors via @shuffle
            const rg = @shuffle(u8, r8, g8, [16]i32{ 0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, -6, 6, -7, 7, -8 });
            const ba = @shuffle(u8, b8, a8, [16]i32{ 0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, -6, 6, -7, 7, -8 });
            const rgba_lo: Vec16u8 = @shuffle(u8, rg, ba, [16]i32{ 0, 1, -1, -2, 2, 3, -3, -4, 4, 5, -5, -6, 6, 7, -7, -8 });
            const rgba_hi: Vec16u8 = @shuffle(u8, rg, ba, [16]i32{ 8, 9, -9, -10, 10, 11, -11, -12, 12, 13, -13, -14, 14, 15, -15, -16 });

            const dst_off = bx * 32;
            out_row[dst_off..][0..16].* = rgba_lo;
            out_row[dst_off + 16 ..][0..16].* = rgba_hi;
        }
    }
}
