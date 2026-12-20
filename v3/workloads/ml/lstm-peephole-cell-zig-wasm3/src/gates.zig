const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub inline fn dotF32x4(a: []const f32, b: []const f32) f32 {
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.len) : (i += 4) {
        const va: Vec4 = a[i..][0..4].*;
        const vb: Vec4 = b[i..][0..4].*;
        acc += va * vb;
    }
    var sum = @reduce(.Add, acc);
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// Fused 4-gate GEMV: out[r] = dot(wx[r], x) + dot(wh[r], h) + bias[r]
pub fn fusedGateGemv(
    wx: []const f32,
    x: []const f32,
    wh: []const f32,
    h: []const f32,
    bias: []const f32,
    out: []f32,
) void {
    const d_in = x.len;
    const d_h = h.len;
    const rows = out.len;
    for (0..rows) |r| {
        const wx_row = wx[r * d_in .. (r + 1) * d_in];
        const wh_row = wh[r * d_h .. (r + 1) * d_h];
        out[r] = dotF32x4(wx_row, x) + dotF32x4(wh_row, h) + bias[r];
    }
}

/// Numerically stable sigmoid over 4 lanes: 1 / (1 + exp(-x))
pub inline fn sigmoidVec4(x: Vec4) Vec4 {
    const lo: Vec4 = @splat(-14.0);
    const hi: Vec4 = @splat(14.0);
    const cx = @min(@max(x, lo), hi);
    const ones: Vec4 = @splat(1.0);
    const ex = @exp(-cx);
    return ones / (ones + ex);
}

/// Numerically stable tanh over 4 lanes: (1 - exp(-2x)) / (1 + exp(-2x)) for x >= 0, symmetric
pub inline fn tanhVec4(x: Vec4) Vec4 {
    const lo: Vec4 = @splat(-10.0);
    const hi: Vec4 = @splat(10.0);
    const cx = @min(@max(x, lo), hi);
    const ones: Vec4 = @splat(1.0);
    const twos: Vec4 = @splat(2.0);
    const e2x = @exp(twos * cx);
    return (e2x - ones) / (e2x + ones);
}

/// Quantize a 4-lane vector to signed i32 using saturating float-to-int.
pub inline fn quantizeQuad(v: Vec4, scale: f32) [4]i32 {
    const scaled = v * @as(Vec4, @splat(scale));
    const lo: Vec4 = @splat(-1_000_000_000.0);
    const hi: Vec4 = @splat(1_000_000_000.0);
    const clamped = @min(@max(scaled, lo), hi);
    return .{
        std.math.lossyCast(i32, clamped[0]),
        std.math.lossyCast(i32, clamped[1]),
        std.math.lossyCast(i32, clamped[2]),
        std.math.lossyCast(i32, clamped[3]),
    };
}
