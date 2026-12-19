const std = @import("std");

pub const Operator = enum(u8) {
    clear = 0,
    src = 1,
    dst = 2,
    src_over = 3,
    dst_over = 4,
    src_in = 5,
    dst_in = 6,
    src_out = 7,
    dst_out = 8,
    src_atop = 9,
    dst_atop = 10,
    xor = 11,
    plus = 12,
};

pub const ALL_OPERATORS = [_]Operator{
    .clear,
    .src,
    .dst,
    .src_over,
    .dst_over,
    .src_in,
    .dst_in,
    .src_out,
    .dst_out,
    .src_atop,
    .dst_atop,
    .xor,
    .plus,
};

pub const Rgba8 = packed struct(u32) {
    r: u8,
    g: u8,
    b: u8,
    a: u8,
};

pub const Rgba16 = struct {
    r: u16,
    g: u16,
    b: u16,
    a: u16,
};

pub inline fn mul255(a: u8, b: u8) u8 {
    const t: u32 = @as(u32, a) * @as(u32, b) + 128;
    return @intCast((t + (t >> 8)) >> 8);
}

pub inline fn mul65535(a: u16, b: u16) u16 {
    const t: u64 = @as(u64, a) * @as(u64, b) + 0x8000;
    return @intCast((t + (t >> 16)) >> 16);
}

pub fn premultiplyRgba8(c: Rgba8) Rgba8 {
    if (c.a == 255) return c;
    if (c.a == 0) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    return .{
        .r = mul255(c.r, c.a),
        .g = mul255(c.g, c.a),
        .b = mul255(c.b, c.a),
        .a = c.a,
    };
}

pub fn premultiplyRgba16(c: Rgba16) Rgba16 {
    if (c.a == 65535) return c;
    if (c.a == 0) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    return .{
        .r = mul65535(c.r, c.a),
        .g = mul65535(c.g, c.a),
        .b = mul65535(c.b, c.a),
        .a = c.a,
    };
}

pub fn unpremultiplyRgba8(c: Rgba8) Rgba8 {
    if (c.a == 0) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    if (c.a == 255) return c;
    const a: u32 = c.a;
    const r = @min(255, (@as(u32, c.r) * 255 + (a >> 1)) / a);
    const g = @min(255, (@as(u32, c.g) * 255 + (a >> 1)) / a);
    const b = @min(255, (@as(u32, c.b) * 255 + (a >> 1)) / a);
    return .{
        .r = @intCast(r),
        .g = @intCast(g),
        .b = @intCast(b),
        .a = c.a,
    };
}

inline fn satAdd8(a: u8, b: u8) u8 {
    const sum: u16 = @as(u16, a) + @as(u16, b);
    return @intCast(@min(@as(u16, 255), sum));
}

inline fn satAdd16(a: u16, b: u16) u16 {
    const sum: u32 = @as(u32, a) + @as(u32, b);
    return @intCast(@min(@as(u32, 65535), sum));
}

pub fn blendPixel8(op: Operator, s: Rgba8, d: Rgba8) Rgba8 {
    const inv_sa: u8 = 255 - s.a;
    const inv_da: u8 = 255 - d.a;

    return switch (op) {
        .clear => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
        .src => s,
        .dst => d,
        .src_over => .{
            .r = satAdd8(s.r, mul255(d.r, inv_sa)),
            .g = satAdd8(s.g, mul255(d.g, inv_sa)),
            .b = satAdd8(s.b, mul255(d.b, inv_sa)),
            .a = satAdd8(s.a, mul255(d.a, inv_sa)),
        },
        .dst_over => .{
            .r = satAdd8(d.r, mul255(s.r, inv_da)),
            .g = satAdd8(d.g, mul255(s.g, inv_da)),
            .b = satAdd8(d.b, mul255(s.b, inv_da)),
            .a = satAdd8(d.a, mul255(s.a, inv_da)),
        },
        .src_in => .{
            .r = mul255(s.r, d.a),
            .g = mul255(s.g, d.a),
            .b = mul255(s.b, d.a),
            .a = mul255(s.a, d.a),
        },
        .dst_in => .{
            .r = mul255(d.r, s.a),
            .g = mul255(d.g, s.a),
            .b = mul255(d.b, s.a),
            .a = mul255(d.a, s.a),
        },
        .src_out => .{
            .r = mul255(s.r, inv_da),
            .g = mul255(s.g, inv_da),
            .b = mul255(s.b, inv_da),
            .a = mul255(s.a, inv_da),
        },
        .dst_out => .{
            .r = mul255(d.r, inv_sa),
            .g = mul255(d.g, inv_sa),
            .b = mul255(d.b, inv_sa),
            .a = mul255(d.a, inv_sa),
        },
        .src_atop => .{
            .r = satAdd8(mul255(s.r, d.a), mul255(d.r, inv_sa)),
            .g = satAdd8(mul255(s.g, d.a), mul255(d.g, inv_sa)),
            .b = satAdd8(mul255(s.b, d.a), mul255(d.b, inv_sa)),
            .a = satAdd8(mul255(s.a, d.a), mul255(d.a, inv_sa)),
        },
        .dst_atop => .{
            .r = satAdd8(mul255(d.r, s.a), mul255(s.r, inv_da)),
            .g = satAdd8(mul255(d.g, s.a), mul255(s.g, inv_da)),
            .b = satAdd8(mul255(d.b, s.a), mul255(s.b, inv_da)),
            .a = satAdd8(mul255(d.a, s.a), mul255(s.a, inv_da)),
        },
        .xor => .{
            .r = satAdd8(mul255(s.r, inv_da), mul255(d.r, inv_sa)),
            .g = satAdd8(mul255(s.g, inv_da), mul255(d.g, inv_sa)),
            .b = satAdd8(mul255(s.b, inv_da), mul255(d.b, inv_sa)),
            .a = satAdd8(mul255(s.a, inv_da), mul255(d.a, inv_sa)),
        },
        .plus => .{
            .r = satAdd8(s.r, d.r),
            .g = satAdd8(s.g, d.g),
            .b = satAdd8(s.b, d.b),
            .a = satAdd8(s.a, d.a),
        },
    };
}

pub fn blendPixel16(op: Operator, s: Rgba16, d: Rgba16) Rgba16 {
    const inv_sa: u16 = 65535 - s.a;
    const inv_da: u16 = 65535 - d.a;

    return switch (op) {
        .clear => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
        .src => s,
        .dst => d,
        .src_over => .{
            .r = satAdd16(s.r, mul65535(d.r, inv_sa)),
            .g = satAdd16(s.g, mul65535(d.g, inv_sa)),
            .b = satAdd16(s.b, mul65535(d.b, inv_sa)),
            .a = satAdd16(s.a, mul65535(d.a, inv_sa)),
        },
        .dst_over => .{
            .r = satAdd16(d.r, mul65535(s.r, inv_da)),
            .g = satAdd16(d.g, mul65535(s.g, inv_da)),
            .b = satAdd16(d.b, mul65535(s.b, inv_da)),
            .a = satAdd16(d.a, mul65535(s.a, inv_da)),
        },
        .src_in => .{
            .r = mul65535(s.r, d.a),
            .g = mul65535(s.g, d.a),
            .b = mul65535(s.b, d.a),
            .a = mul65535(s.a, d.a),
        },
        .dst_in => .{
            .r = mul65535(d.r, s.a),
            .g = mul65535(d.g, s.a),
            .b = mul65535(d.b, s.a),
            .a = mul65535(d.a, s.a),
        },
        .src_out => .{
            .r = mul65535(s.r, inv_da),
            .g = mul65535(s.g, inv_da),
            .b = mul65535(s.b, inv_da),
            .a = mul65535(s.a, inv_da),
        },
        .dst_out => .{
            .r = mul65535(d.r, inv_sa),
            .g = mul65535(d.g, inv_sa),
            .b = mul65535(d.b, inv_sa),
            .a = mul65535(d.a, inv_sa),
        },
        .src_atop => .{
            .r = satAdd16(mul65535(s.r, d.a), mul65535(d.r, inv_sa)),
            .g = satAdd16(mul65535(s.g, d.a), mul65535(d.g, inv_sa)),
            .b = satAdd16(mul65535(s.b, d.a), mul65535(d.b, inv_sa)),
            .a = satAdd16(mul65535(s.a, d.a), mul65535(d.a, inv_sa)),
        },
        .dst_atop => .{
            .r = satAdd16(mul65535(d.r, s.a), mul65535(s.r, inv_da)),
            .g = satAdd16(mul65535(d.g, s.a), mul65535(s.g, inv_da)),
            .b = satAdd16(mul65535(d.b, s.a), mul65535(s.b, inv_da)),
            .a = satAdd16(mul65535(d.a, s.a), mul65535(s.a, inv_da)),
        },
        .xor => .{
            .r = satAdd16(mul65535(s.r, inv_da), mul65535(d.r, inv_sa)),
            .g = satAdd16(mul65535(s.g, inv_da), mul65535(d.g, inv_sa)),
            .b = satAdd16(mul65535(s.b, inv_da), mul65535(d.b, inv_sa)),
            .a = satAdd16(mul65535(s.a, inv_da), mul65535(d.a, inv_sa)),
        },
        .plus => .{
            .r = satAdd16(s.r, d.r),
            .g = satAdd16(s.g, d.g),
            .b = satAdd16(s.b, d.b),
            .a = satAdd16(s.a, d.a),
        },
    };
}

pub fn blendSpan8(op: Operator, dst: []Rgba8, src: []const Rgba8) void {
    std.debug.assert(dst.len == src.len);
    for (dst, src) |*d, s| {
        d.* = blendPixel8(op, s, d.*);
    }
}

pub fn blendSpan16(op: Operator, dst: []Rgba16, src: []const Rgba16) void {
    std.debug.assert(dst.len == src.len);
    for (dst, src) |*d, s| {
        d.* = blendPixel16(op, s, d.*);
    }
}

pub fn blendSolidSpan8(op: Operator, dst: []Rgba8, src: Rgba8) void {
    if (op == .clear) {
        @memset(dst, .{ .r = 0, .g = 0, .b = 0, .a = 0 });
        return;
    }
    if (op == .src) {
        @memset(dst, src);
        return;
    }
    if (op == .dst) return;
    for (dst) |*d| {
        d.* = blendPixel8(op, src, d.*);
    }
}
