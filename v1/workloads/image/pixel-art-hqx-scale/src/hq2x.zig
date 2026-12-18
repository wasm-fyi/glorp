const yuv = @import("yuv.zig");

/// HQ2x pattern action for top-left subpixel given rotated 3x3 neighborhood:
///   w1 w2 w3
///   w4 w5 w6
///   w7 w8 w9
/// Bit layout of 8-bit diff mask relative to center w5:
///   bit 0: w1, bit 1: w2, bit 2: w3, bit 3: w4,
///   bit 4: w6, bit 5: w7, bit 6: w8, bit 7: w9
const Action = enum(u8) {
    center_only,        // w5
    diag_interp1,       // interp1(w5, w1)
    edge_h_or_v_2,      // interp2(w5, w4, w2)
    check_w2_w4_interp1, // if !diff(w2, w4): interp2(w5, w4, w2) else w5
    check_w2_w4_strong,  // if !diff(w2, w4): interp6(w5, w4, w2) else interp3(w5, w1)
    check_w2_w4_soft,    // if !diff(w2, w4): interp2(w5, w4, w2) else interp3(w5, w1)
    diag_slope_top,     // if !diff(w2, w6): interp6(w5, w2, w4) else interp1(w5, w2)
    diag_slope_left,    // if !diff(w4, w8): interp6(w5, w4, w2) else interp1(w5, w4)
    anti_alias_corner,  // interp7(w5, w4, w2)
    anti_alias_sharp,   // interp9(w5, w4, w2)
    thin_line_h,        // interp1(w5, w2)
    thin_line_v,        // interp1(w5, w4)
    smooth_diag_eq,     // interp5(w2, w4) if !diff(w2, w4) else interp10(w5, w4, w2)
};

/// 256-entry HQ2x pattern classification table built at comptime from the 8-neighbor YUV diff mask.
const PATTERN_LUT: [256]Action = blk: {
    @setEvalBranchQuota(4000);
    var lut: [256]Action = undefined;
    for (0..256) |m| {
        const d1 = (m & (1 << 0)) != 0; // w1 (top-left)
        const d2 = (m & (1 << 1)) != 0; // w2 (top)
        const d3 = (m & (1 << 2)) != 0; // w3 (top-right)
        const d4 = (m & (1 << 3)) != 0; // w4 (left)
        const d6 = (m & (1 << 4)) != 0; // w6 (right)
        const d7 = (m & (1 << 5)) != 0; // w7 (bottom-left)
        const d8 = (m & (1 << 6)) != 0; // w8 (bottom)
        const d9 = (m & (1 << 7)) != 0; // w9 (bottom-right)

        if (d2 and d4) {
            // Both orthogonal top and left differ from center: potential diagonal edge or isolated pixel
            if (!d1 and (d3 or d7)) {
                lut[m] = .diag_interp1;
            } else if (!d3 and !d7) {
                lut[m] = .check_w2_w4_strong;
            } else if (!d6 and !d8) {
                lut[m] = .check_w2_w4_interp1;
            } else if (d1 and d3 and d7) {
                lut[m] = .check_w2_w4_soft;
            } else {
                lut[m] = .edge_h_or_v_2;
            }
        } else if (!d2 and d4) {
            // Top matches center, left differs: vertical/diagonal contour
            if (d1 and !d3) {
                lut[m] = .diag_slope_top;
            } else if (d1 and d6 and !d8) {
                lut[m] = .anti_alias_corner;
            } else if (!d7 and d8) {
                lut[m] = .thin_line_h;
            } else if (d1 and d3 and d7 and d9) {
                lut[m] = .anti_alias_sharp;
            } else {
                lut[m] = .center_only;
            }
        } else if (d2 and !d4) {
            // Left matches center, top differs: horizontal/diagonal contour
            if (d1 and !d7) {
                lut[m] = .diag_slope_left;
            } else if (d1 and d8 and !d6) {
                lut[m] = .anti_alias_corner;
            } else if (!d3 and d6) {
                lut[m] = .thin_line_v;
            } else if (d1 and d3 and d7 and d9) {
                lut[m] = .anti_alias_sharp;
            } else {
                lut[m] = .center_only;
            }
        } else {
            // Both top and left match center (!d2 and !d4)
            if (d1 and (d6 or d8)) {
                lut[m] = .smooth_diag_eq;
            } else if (d1 and d9) {
                lut[m] = .anti_alias_corner;
            } else {
                lut[m] = .center_only;
            }
        }
    }
    break :blk lut;
};

inline fn evalSubpixel(
    w1: u32,
    w2: u32,
    w3: u32,
    w4: u32,
    w5: u32,
    w6: u32,
    w7: u32,
    w8: u32,
    w9: u32,
    y1: yuv.Yuv,
    y2: yuv.Yuv,
    y3: yuv.Yuv,
    y4: yuv.Yuv,
    y5: yuv.Yuv,
    y6: yuv.Yuv,
    y7: yuv.Yuv,
    y8: yuv.Yuv,
    y9: yuv.Yuv,
) u32 {
    var mask: u8 = 0;
    if (yuv.yuvDiff(y5, y1)) mask |= 1 << 0;
    if (yuv.yuvDiff(y5, y2)) mask |= 1 << 1;
    if (yuv.yuvDiff(y5, y3)) mask |= 1 << 2;
    if (yuv.yuvDiff(y5, y4)) mask |= 1 << 3;
    if (yuv.yuvDiff(y5, y6)) mask |= 1 << 4;
    if (yuv.yuvDiff(y5, y7)) mask |= 1 << 5;
    if (yuv.yuvDiff(y5, y8)) mask |= 1 << 6;
    if (yuv.yuvDiff(y5, y9)) mask |= 1 << 7;
    _ = .{ w3, w6, w7, w8, w9 };

    return switch (PATTERN_LUT[mask]) {
        .center_only => w5,
        .diag_interp1 => yuv.interp1(w5, w1),
        .edge_h_or_v_2 => yuv.interp2(w5, w4, w2),
        .check_w2_w4_interp1 => if (!yuv.yuvDiff(y2, y4)) yuv.interp2(w5, w4, w2) else w5,
        .check_w2_w4_strong => if (!yuv.yuvDiff(y2, y4)) yuv.interp6(w5, w4, w2) else yuv.interp3(w5, w1),
        .check_w2_w4_soft => if (!yuv.yuvDiff(y2, y4)) yuv.interp2(w5, w4, w2) else yuv.interp3(w5, w1),
        .diag_slope_top => if (!yuv.yuvDiff(y2, y6)) yuv.interp6(w5, w2, w4) else yuv.interp1(w5, w2),
        .diag_slope_left => if (!yuv.yuvDiff(y4, y8)) yuv.interp6(w5, w4, w2) else yuv.interp1(w5, w4),
        .anti_alias_corner => yuv.interp7(w5, w4, w2),
        .anti_alias_sharp => yuv.interp9(w5, w4, w2),
        .thin_line_h => yuv.interp1(w5, w2),
        .thin_line_v => yuv.interp1(w5, w4),
        .smooth_diag_eq => if (!yuv.yuvDiff(y2, y4)) yuv.interp5(w2, w4) else yuv.interp10(w5, w4, w2),
    };
}

/// HQ2x 2x pixel-art scaler with 3x3 YUV diff-mask 256-entry pattern dispatch.
pub fn hq2x(src: []const u32, yuv_cache: []yuv.Yuv, dst: []u32, w: usize, h: usize) void {
    for (0..w * h) |i| {
        yuv_cache[i] = yuv.rgbToYuv(src[i]);
    }

    const out_w = w * 2;
    for (0..h) |y| {
        const ym1 = if (y == 0) 0 else y - 1;
        const yp1 = if (y + 1 >= h) h - 1 else y + 1;
        for (0..w) |x| {
            const xm1 = if (x == 0) 0 else x - 1;
            const xp1 = if (x + 1 >= w) w - 1 else x + 1;

            const idx1 = ym1 * w + xm1;
            const idx2 = ym1 * w + x;
            const idx3 = ym1 * w + xp1;
            const idx4 = y * w + xm1;
            const idx5 = y * w + x;
            const idx6 = y * w + xp1;
            const idx7 = yp1 * w + xm1;
            const idx8 = yp1 * w + x;
            const idx9 = yp1 * w + xp1;

            const w1 = src[idx1];
            const w2 = src[idx2];
            const w3 = src[idx3];
            const w4 = src[idx4];
            const w5 = src[idx5];
            const w6 = src[idx6];
            const w7 = src[idx7];
            const w8 = src[idx8];
            const w9 = src[idx9];

            const y1 = yuv_cache[idx1];
            const y2 = yuv_cache[idx2];
            const y3 = yuv_cache[idx3];
            const y4 = yuv_cache[idx4];
            const y5 = yuv_cache[idx5];
            const y6 = yuv_cache[idx6];
            const y7 = yuv_cache[idx7];
            const y8 = yuv_cache[idx8];
            const y9 = yuv_cache[idx9];

            // Top-left (natural orientation)
            const q0 = evalSubpixel(w1, w2, w3, w4, w5, w6, w7, w8, w9, y1, y2, y3, y4, y5, y6, y7, y8, y9);
            // Top-right (horizontal flip)
            const q1 = evalSubpixel(w3, w2, w1, w6, w5, w4, w9, w8, w7, y3, y2, y1, y6, y5, y4, y9, y8, y7);
            // Bottom-left (vertical flip)
            const q2 = evalSubpixel(w7, w8, w9, w4, w5, w6, w1, w2, w3, y7, y8, y9, y4, y5, y6, y1, y2, y3);
            // Bottom-right (180-degree rotation)
            const q3 = evalSubpixel(w9, w8, w7, w6, w5, w4, w3, w2, w1, y9, y8, y7, y6, y5, y4, y3, y2, y1);

            const ox = x * 2;
            const oy = y * 2;
            dst[oy * out_w + ox] = q0;
            dst[oy * out_w + ox + 1] = q1;
            dst[(oy + 1) * out_w + ox] = q2;
            dst[(oy + 1) * out_w + ox + 1] = q3;
        }
    }
}
