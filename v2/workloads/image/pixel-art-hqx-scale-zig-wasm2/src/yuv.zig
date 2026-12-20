pub const Yuv = struct {
    y: i32,
    u: i32,
    v: i32,
};

pub inline fn rgbToYuv(rgba: u32) Yuv {
    const r: i32 = @intCast(rgba & 0xFF);
    const g: i32 = @intCast((rgba >> 8) & 0xFF);
    const b: i32 = @intCast((rgba >> 16) & 0xFF);
    const y = @divTrunc(r * 299 + g * 587 + b * 114, 1000);
    const u = @divTrunc(-169 * r - 331 * g + 500 * b, 1000) + 128;
    const v = @divTrunc(500 * r - 419 * g - 81 * b, 1000) + 128;
    return .{ .y = y, .u = u, .v = v };
}

pub inline fn yuvDiff(a: Yuv, b: Yuv) bool {
    const dy = if (a.y >= b.y) a.y - b.y else b.y - a.y;
    const du = if (a.u >= b.u) a.u - b.u else b.u - a.u;
    const dv = if (a.v >= b.v) a.v - b.v else b.v - a.v;
    return dy > 48 or du > 7 or dv > 6;
}

inline fn blend4(c1: u32, w1: u32, c2: u32, w2: u32, c3: u32, w3: u32, shift: u5) u32 {
    const r = (((c1 & 0xFF) * w1) + ((c2 & 0xFF) * w2) + ((c3 & 0xFF) * w3)) >> shift;
    const g = ((((c1 >> 8) & 0xFF) * w1) + (((c2 >> 8) & 0xFF) * w2) + (((c3 >> 8) & 0xFF) * w3)) >> shift;
    const b = ((((c1 >> 16) & 0xFF) * w1) + (((c2 >> 16) & 0xFF) * w2) + (((c3 >> 16) & 0xFF) * w3)) >> shift;
    const a = ((((c1 >> 24) & 0xFF) * w1) + (((c2 >> 24) & 0xFF) * w2) + (((c3 >> 24) & 0xFF) * w3)) >> shift;
    return (r & 0xFF) | ((g & 0xFF) << 8) | ((b & 0xFF) << 16) | ((a & 0xFF) << 24);
}

/// (3*c1 + c2) / 4
pub inline fn interp1(c1: u32, c2: u32) u32 {
    return blend4(c1, 3, c2, 1, 0, 0, 2);
}

/// (2*c1 + c2 + c3) / 4
pub inline fn interp2(c1: u32, c2: u32, c3: u32) u32 {
    return blend4(c1, 2, c2, 1, c3, 1, 2);
}

/// (7*c1 + c2) / 8
pub inline fn interp3(c1: u32, c2: u32) u32 {
    return blend4(c1, 7, c2, 1, 0, 0, 3);
}

/// (c1 + c2) / 2
pub inline fn interp5(c1: u32, c2: u32) u32 {
    return blend4(c1, 1, c2, 1, 0, 0, 1);
}

/// (5*c1 + 2*c2 + c3) / 8
pub inline fn interp6(c1: u32, c2: u32, c3: u32) u32 {
    return blend4(c1, 5, c2, 2, c3, 1, 3);
}

/// (6*c1 + c2 + c3) / 8
pub inline fn interp7(c1: u32, c2: u32, c3: u32) u32 {
    return blend4(c1, 6, c2, 1, c3, 1, 3);
}

/// (2*c1 + 3*c2 + 3*c3) / 8
pub inline fn interp9(c1: u32, c2: u32, c3: u32) u32 {
    return blend4(c1, 2, c2, 3, c3, 3, 3);
}

/// (14*c1 + c2 + c3) / 16
pub inline fn interp10(c1: u32, c2: u32, c3: u32) u32 {
    return blend4(c1, 14, c2, 1, c3, 1, 4);
}
