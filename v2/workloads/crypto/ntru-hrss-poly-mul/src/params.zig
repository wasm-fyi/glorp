pub const N: usize = 701;
pub const LOGQ: usize = 13;
pub const Q: u16 = 1 << LOGQ; // 8192
pub const Q_MASK: u16 = Q - 1; // 8191
pub const PAD_N: usize = 768; // 4 * 192 for Toom-Cook 4-way

pub const Poly = struct {
    coeffs: [N]u16,

    pub fn zero() Poly {
        return .{ .coeffs = @splat(0) };
    }
};

pub inline fn modQ(x: u16) u16 {
    return x & Q_MASK;
}

pub inline fn mod3(x: u16) u16 {
    var r = (x >> 8) + (x & 0xff);
    r = (r >> 4) + (r & 0x0f);
    r = (r >> 2) + (r & 0x03);
    r = (r >> 2) + (r & 0x03);
    if (r >= 3) r -= 3;
    if (r >= 3) r -= 3;
    return r;
}

pub inline fn z3ToSigned(x: u16) i16 {
    const r = x % 3;
    return if (r == 2) -1 else @intCast(r);
}
