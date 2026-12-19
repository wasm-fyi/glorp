const std = @import("std");

pub const Vec2f = @Vector(2, f64);

/// SIMD128-aligned 64-bit Complex number backed by @Vector(2, f64)
pub const C64 = extern struct {
    re: f64,
    im: f64,

    pub const zero: C64 = .{ .re = 0.0, .im = 0.0 };
    pub const one: C64 = .{ .re = 1.0, .im = 0.0 };
    pub const imag_i: C64 = .{ .re = 0.0, .im = 1.0 };

    pub inline fn init(re: f64, im: f64) C64 {
        return .{ .re = re, .im = im };
    }

    pub inline fn fromReal(re: f64) C64 {
        return .{ .re = re, .im = 0.0 };
    }

    pub inline fn toVec(self: C64) Vec2f {
        return .{ self.re, self.im };
    }

    pub inline fn fromVec(v: Vec2f) C64 {
        return .{ .re = v[0], .im = v[1] };
    }

    pub inline fn add(a: C64, b: C64) C64 {
        return fromVec(a.toVec() + b.toVec());
    }

    pub inline fn sub(a: C64, b: C64) C64 {
        return fromVec(a.toVec() - b.toVec());
    }

    pub inline fn neg(a: C64) C64 {
        return fromVec(-a.toVec());
    }

    pub inline fn conj(a: C64) C64 {
        return .{ .re = a.re, .im = -a.im };
    }

    pub inline fn scale(a: C64, s: f64) C64 {
        const sv: Vec2f = @splat(s);
        return fromVec(a.toVec() * sv);
    }

    pub inline fn mul(a: C64, b: C64) C64 {
        const a_re: Vec2f = @splat(a.re);
        const a_im: Vec2f = @splat(a.im);
        const b_vec: Vec2f = .{ b.re, b.im };
        const b_swap: Vec2f = .{ -b.im, b.re };
        return fromVec(@mulAdd(Vec2f, a_re, b_vec, a_im * b_swap));
    }

    /// Computes conj(a) * b using SIMD128 f64x2 vector lanes
    pub inline fn mulConjLeft(a: C64, b: C64) C64 {
        const a_re: Vec2f = @splat(a.re);
        const a_im: Vec2f = @splat(a.im);
        const b_vec: Vec2f = .{ b.re, b.im };
        const b_swap: Vec2f = .{ b.im, -b.re };
        return fromVec(@mulAdd(Vec2f, a_re, b_vec, a_im * b_swap));
    }

    pub inline fn abs2(a: C64) f64 {
        const sq = a.toVec() * a.toVec();
        return sq[0] + sq[1];
    }

    pub inline fn abs(a: C64) f64 {
        return std.math.sqrt(a.abs2());
    }

    pub inline fn exp(z: C64) C64 {
        const er = std.math.exp(z.re);
        return .{
            .re = er * std.math.cos(z.im),
            .im = er * std.math.sin(z.im),
        };
    }
};

/// Hermitian inner product <a, b> = sum_k conj(a[k]) * b[k] using SIMD f64x2 accumulation
pub fn innerProduct(a: []const C64, b: []const C64) C64 {
    var acc: Vec2f = .{ 0.0, 0.0 };
    for (a, b) |av, bv| {
        const a_re: Vec2f = @splat(av.re);
        const a_im: Vec2f = @splat(av.im);
        const b_vec: Vec2f = .{ bv.re, bv.im };
        const b_swap: Vec2f = .{ bv.im, -bv.re };
        acc = @mulAdd(Vec2f, a_re, b_vec, acc);
        acc = @mulAdd(Vec2f, a_im, b_swap, acc);
    }
    return C64.fromVec(acc);
}

/// Real squared L2 norm ||v||^2 = sum_k |v[k]|^2
pub fn norm2(v: []const C64) f64 {
    var acc: Vec2f = .{ 0.0, 0.0 };
    for (v) |x| {
        const xv = x.toVec();
        acc = @mulAdd(Vec2f, xv, xv, acc);
    }
    return acc[0] + acc[1];
}

/// Vector AXPY: y[k] += alpha * x[k]
pub fn axpy(alpha: C64, x: []const C64, y: []C64) void {
    const a_re: Vec2f = @splat(alpha.re);
    const a_im: Vec2f = @splat(alpha.im);
    for (x, y) |xv, *yv| {
        const x_vec: Vec2f = .{ xv.re, xv.im };
        const x_swap: Vec2f = .{ -xv.im, xv.re };
        var acc = yv.toVec();
        acc = @mulAdd(Vec2f, a_re, x_vec, acc);
        acc = @mulAdd(Vec2f, a_im, x_swap, acc);
        yv.* = C64.fromVec(acc);
    }
}

/// Vector scale in place: y[k] *= s
pub fn scaleSlice(y: []C64, s: f64) void {
    const sv: Vec2f = @splat(s);
    for (y) |*yv| {
        yv.* = C64.fromVec(yv.toVec() * sv);
    }
}
