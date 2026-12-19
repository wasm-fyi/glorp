//! Quasi-cyclic binary polynomial ring F_2[X] / (X^17669 - 1) over memory64.

const std = @import("std");

pub const N: usize = 17669;
pub const VEC_WORDS: usize = (N + 63) / 64; // 277 u64 words
pub const VEC_BYTES: usize = (N + 7) / 8; // 2209 bytes
pub const TOP_MASK: u64 = (@as(u64, 1) << (N - (VEC_WORDS - 1) * 64)) - 1; // 5 bits = 0x1F

pub const N1N2_BITS: usize = 46 * 384; // 17664 bits
pub const N1N2_BYTES: usize = N1N2_BITS / 8; // 2208 bytes

pub const Poly = struct {
    w: [VEC_WORDS]u64,

    pub fn zero() Poly {
        return .{ .w = @splat(0) };
    }

    pub fn setBit(self: *Poly, pos: usize) void {
        self.w[pos >> 6] |= @as(u64, 1) << @intCast(pos & 63);
    }

    pub fn xorInto(dst: *Poly, a: *const Poly, b: *const Poly) void {
        for (0..VEC_WORDS) |i| {
            dst.w[i] = a.w[i] ^ b.w[i];
        }
    }

    pub fn xorAssign(self: *Poly, rhs: *const Poly) void {
        for (0..VEC_WORDS) |i| {
            self.w[i] ^= rhs.w[i];
        }
    }

    pub fn eql(self: *const Poly, rhs: *const Poly) bool {
        for (0..VEC_WORDS) |i| {
            if (self.w[i] != rhs.w[i]) return false;
        }
        return true;
    }

    pub fn fromSparse(indices: []const u16) Poly {
        var p = Poly.zero();
        for (indices) |idx| p.setBit(idx);
        return p;
    }

    pub fn toBytes(self: *const Poly, out: *[VEC_BYTES]u8) void {
        for (0..VEC_BYTES) |i| {
            const word = self.w[i >> 3];
            const shift: u6 = @intCast((i & 7) * 8);
            out[i] = @truncate((word >> shift) & 0xFF);
        }
    }
};

/// Cyclic binary polynomial multiplication: out = (sparse * dense) mod (X^17669 - 1).
pub fn mulSparseDense(out: *Poly, sparse: []const u16, dense: *const Poly) void {
    var prod: [VEC_WORDS * 2 + 2]u64 = @splat(0);

    for (sparse) |s_u16| {
        const s: usize = s_u16;
        const ws = s >> 6;
        const bs: u6 = @intCast(s & 63);
        if (bs == 0) {
            for (0..VEC_WORDS) |i| {
                prod[i + ws] ^= dense.w[i];
            }
        } else {
            const rbs: u6 = @intCast(64 - @as(usize, bs));
            var carry: u64 = 0;
            for (0..VEC_WORDS) |i| {
                const w = dense.w[i];
                prod[i + ws] ^= (w << bs) | carry;
                carry = w >> rbs;
            }
            prod[VEC_WORDS + ws] ^= carry;
        }
    }

    // Reduce mod (X^17669 - 1): 17669 = 276 * 64 + 5
    for (0..VEC_WORDS - 1) |i| {
        out.w[i] = prod[i];
    }
    out.w[VEC_WORDS - 1] = prod[VEC_WORDS - 1] & TOP_MASK;

    for (0..VEC_WORDS) |i| {
        const lo = prod[276 + i] >> 5;
        const hi = if (276 + i + 1 < prod.len) (prod[276 + i + 1] << 59) else 0;
        out.w[i] ^= lo | hi;
    }
    out.w[VEC_WORDS - 1] &= TOP_MASK;
}
