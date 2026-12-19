const std = @import("std");

/// Multipole / Local expansion order P = 4 => (P+1)*(P+2)/2 = 15 complex terms (0 <= m <= n <= P)
pub const ORDER: usize = 4;
pub const NUM_TERMS: usize = ((ORDER + 1) * (ORDER + 2)) / 2;

/// Irregular solid harmonics needed for M2L go up to order 2*P = 8 => 45 complex terms
pub const MAX_S_ORDER: usize = ORDER * 2;
pub const NUM_S_TERMS: usize = ((MAX_S_ORDER + 1) * (MAX_S_ORDER + 2)) / 2;

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,
};

pub const Complex = struct {
    re: f64 = 0.0,
    im: f64 = 0.0,

    pub inline fn add(a: Complex, b: Complex) Complex {
        return .{ .re = a.re + b.re, .im = a.im + b.im };
    }

    pub inline fn sub(a: Complex, b: Complex) Complex {
        return .{ .re = a.re - b.re, .im = a.im - b.im };
    }

    pub inline fn mul(a: Complex, b: Complex) Complex {
        return .{
            .re = a.re * b.re - a.im * b.im,
            .im = a.re * b.im + a.im * b.re,
        };
    }

    pub inline fn conj(a: Complex) Complex {
        return .{ .re = a.re, .im = -a.im };
    }

    pub inline fn scale(a: Complex, s: f64) Complex {
        return .{ .re = a.re * s, .im = a.im * s };
    }

    pub inline fn neg(a: Complex) Complex {
        return .{ .re = -a.re, .im = -a.im };
    }
};

/// Triangular index for (n, m) with 0 <= m <= n
pub inline fn nmIdx(n: usize, m: usize) usize {
    return (n * (n + 1)) / 2 + m;
}

pub const Expansion = struct {
    c: [NUM_TERMS]Complex = @splat(Complex{}),

    pub fn zero(self: *Expansion) void {
        @memset(&self.c, Complex{ .re = 0.0, .im = 0.0 });
    }
};

pub const SExpansion = struct {
    c: [NUM_S_TERMS]Complex = @splat(Complex{}),
};

pub const Particle = struct {
    x: f64,
    y: f64,
    z: f64,
    vx: f64,
    vy: f64,
    vz: f64,
    mass: f64,
    pot: f64,
    ax: f64,
    ay: f64,
    az: f64,
    morton: u32,
    orig_id: u32,
};

pub const Cell = struct {
    cx: f64,
    cy: f64,
    cz: f64,
    radius: f64,
    start: u32,
    count: u32,
    first_child: u32,
    num_children: u8,
    level: u8,
    _pad: u16 = 0,
};

pub const InteractionPair = struct {
    target: u32,
    source: u32,
};
