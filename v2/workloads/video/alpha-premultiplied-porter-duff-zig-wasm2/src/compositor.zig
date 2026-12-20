pub const BlendMode = enum(u8) {
    src_over = 0,
    screen = 1,
    multiply = 2,
    src_in = 3,
    dst_over = 4,
};

/// Exact rounded division by 255 for 0 <= x <= 255 * 255.
pub inline fn div255(x: u32) u32 {
    const t = x + 128;
    return (t + (t >> 8)) >> 8;
}

pub inline fn packRgba(r: u32, g: u32, b: u32, a: u32) u32 {
    return (r & 0xFF) | ((g & 0xFF) << 8) | ((b & 0xFF) << 16) | ((a & 0xFF) << 24);
}

pub inline fn premultiply(r: u8, g: u8, b: u8, a: u8) u32 {
    const au: u32 = a;
    return packRgba(
        div255(@as(u32, r) * au),
        div255(@as(u32, g) * au),
        div255(@as(u32, b) * au),
        au,
    );
}

pub inline fn clampU8(v: u32) u32 {
    return if (v > 255) 255 else v;
}

pub fn blendPixel(dst: u32, src_in: u32, mode: BlendMode, opacity: u8) u32 {
    var sr = src_in & 0xFF;
    var sg = (src_in >> 8) & 0xFF;
    var sb = (src_in >> 16) & 0xFF;
    var sa = (src_in >> 24) & 0xFF;

    if (opacity != 255) {
        const op: u32 = opacity;
        sr = div255(sr * op);
        sg = div255(sg * op);
        sb = div255(sb * op);
        sa = div255(sa * op);
    }

    const dr = dst & 0xFF;
    const dg = (dst >> 8) & 0xFF;
    const db = (dst >> 16) & 0xFF;
    const da = (dst >> 24) & 0xFF;

    switch (mode) {
        .src_over => {
            if (sa == 0) return dst;
            if (sa == 255) return packRgba(sr, sg, sb, sa);
            const inv_sa = 255 - sa;
            return packRgba(
                clampU8(sr + div255(dr * inv_sa)),
                clampU8(sg + div255(dg * inv_sa)),
                clampU8(sb + div255(db * inv_sa)),
                clampU8(sa + div255(da * inv_sa)),
            );
        },
        .screen => {
            const or_ = sr + dr - div255(sr * dr);
            const og = sg + dg - div255(sg * dg);
            const ob = sb + db - div255(sb * db);
            const oa = sa + da - div255(sa * da);
            return packRgba(clampU8(or_), clampU8(og), clampU8(ob), clampU8(oa));
        },
        .multiply => {
            const inv_sa = 255 - sa;
            const inv_da = 255 - da;
            const or_ = div255(sr * dr + sr * inv_da + dr * inv_sa);
            const og = div255(sg * dg + sg * inv_da + dg * inv_sa);
            const ob = div255(sb * db + sb * inv_da + db * inv_sa);
            const oa = sa + da - div255(sa * da);
            return packRgba(clampU8(or_), clampU8(og), clampU8(ob), clampU8(oa));
        },
        .src_in => {
            return packRgba(
                div255(sr * da),
                div255(sg * da),
                div255(sb * da),
                div255(sa * da),
            );
        },
        .dst_over => {
            const inv_da = 255 - da;
            return packRgba(
                clampU8(dr + div255(sr * inv_da)),
                clampU8(dg + div255(sg * inv_da)),
                clampU8(db + div255(sb * inv_da)),
                clampU8(da + div255(sa * inv_da)),
            );
        },
    }
}

pub fn compositeScanline(
    dst_line: []u32,
    src_line: []const u32,
    mode: BlendMode,
    opacity: u8,
) void {
    for (0..dst_line.len) |x| {
        dst_line[x] = blendPixel(dst_line[x], src_line[x], mode, opacity);
    }
}
