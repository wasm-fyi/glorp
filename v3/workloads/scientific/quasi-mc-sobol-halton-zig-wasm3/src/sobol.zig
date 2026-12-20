const std = @import("std");

pub const DIMS: usize = 32;
pub const VEC_GROUPS: usize = DIMS / 4; // 8 SIMD128 U32x4 vectors per 32-D point
pub const BITS: usize = 32;

pub const U32x4 = @Vector(4, u32);
pub const F64x2 = @Vector(2, f64);

const DimParams = struct {
    s: u5,
    a: u32,
    m: [7]u32,
};

// Joe-Kuo D6 primitive polynomials & initial direction numbers for dimensions 2..32
// (Dimension 1 is standard Van der Corput base-2 sequence).
const JOE_KUO_DIMS = [DIMS - 1]DimParams{
    .{ .s = 1, .a = 0, .m = .{ 1, 0, 0, 0, 0, 0, 0 } }, // dim 2
    .{ .s = 2, .a = 1, .m = .{ 1, 3, 0, 0, 0, 0, 0 } }, // dim 3
    .{ .s = 3, .a = 1, .m = .{ 1, 3, 1, 0, 0, 0, 0 } }, // dim 4
    .{ .s = 3, .a = 2, .m = .{ 1, 1, 1, 0, 0, 0, 0 } }, // dim 5
    .{ .s = 4, .a = 1, .m = .{ 1, 1, 3, 3, 0, 0, 0 } }, // dim 6
    .{ .s = 4, .a = 4, .m = .{ 1, 3, 5, 13, 0, 0, 0 } }, // dim 7
    .{ .s = 5, .a = 2, .m = .{ 1, 1, 5, 5, 17, 0, 0 } }, // dim 8
    .{ .s = 5, .a = 4, .m = .{ 1, 1, 5, 5, 5, 0, 0 } }, // dim 9
    .{ .s = 5, .a = 7, .m = .{ 1, 1, 7, 11, 19, 0, 0 } }, // dim 10
    .{ .s = 5, .a = 11, .m = .{ 1, 1, 5, 1, 1, 0, 0 } }, // dim 11
    .{ .s = 5, .a = 13, .m = .{ 1, 1, 1, 3, 11, 0, 0 } }, // dim 12
    .{ .s = 5, .a = 14, .m = .{ 1, 3, 5, 5, 31, 0, 0 } }, // dim 13
    .{ .s = 6, .a = 1, .m = .{ 1, 3, 3, 9, 7, 49, 0 } }, // dim 14
    .{ .s = 6, .a = 13, .m = .{ 1, 1, 1, 15, 21, 21, 0 } }, // dim 15
    .{ .s = 6, .a = 16, .m = .{ 1, 3, 1, 13, 27, 49, 0 } }, // dim 16
    .{ .s = 6, .a = 19, .m = .{ 1, 1, 1, 15, 7, 5, 0 } }, // dim 17
    .{ .s = 6, .a = 22, .m = .{ 1, 3, 1, 7, 15, 45, 0 } }, // dim 18
    .{ .s = 6, .a = 25, .m = .{ 1, 1, 5, 11, 9, 3, 0 } }, // dim 19
    .{ .s = 7, .a = 1, .m = .{ 1, 3, 5, 7, 9, 11, 13 } }, // dim 20
    .{ .s = 7, .a = 4, .m = .{ 1, 1, 3, 7, 31, 47, 109 } }, // dim 21
    .{ .s = 7, .a = 7, .m = .{ 1, 3, 1, 5, 27, 37, 89 } }, // dim 22
    .{ .s = 7, .a = 8, .m = .{ 1, 1, 5, 9, 19, 25, 97 } }, // dim 23
    .{ .s = 7, .a = 14, .m = .{ 1, 3, 7, 11, 29, 3, 75 } }, // dim 24
    .{ .s = 7, .a = 19, .m = .{ 1, 1, 3, 13, 21, 17, 67 } }, // dim 25
    .{ .s = 7, .a = 21, .m = .{ 1, 3, 5, 3, 17, 51, 115 } }, // dim 26
    .{ .s = 7, .a = 28, .m = .{ 1, 1, 7, 15, 11, 29, 83 } }, // dim 27
    .{ .s = 7, .a = 31, .m = .{ 1, 3, 1, 9, 25, 13, 41 } }, // dim 28
    .{ .s = 7, .a = 32, .m = .{ 1, 1, 5, 1, 7, 39, 53 } }, // dim 29
    .{ .s = 7, .a = 37, .m = .{ 1, 3, 3, 5, 15, 43, 111 } }, // dim 30
    .{ .s = 7, .a = 41, .m = .{ 1, 1, 1, 11, 23, 7, 35 } }, // dim 31
    .{ .s = 7, .a = 42, .m = .{ 1, 3, 7, 13, 5, 59, 99 } }, // dim 32
};

/// Direction numbers stored transposed by bit position: dir[bit][vec_group] holds 4 dims at once!
pub const Sobol32 = struct {
    dir: [BITS][VEC_GROUPS]U32x4,
    state: [VEC_GROUPS]U32x4,
    index: u32,

    pub fn init() Sobol32 {
        var self: Sobol32 = undefined;
        var tmp_v: [DIMS][BITS]u32 = undefined;

        // Dimension 0: standard Van der Corput base-2
        for (0..BITS) |k| {
            tmp_v[0][k] = @as(u32, 1) << @intCast(31 - k);
        }

        // Dimensions 1..31: Joe-Kuo recurrence
        for (0..DIMS - 1) |idx| {
            const d = idx + 1;
            const p = JOE_KUO_DIMS[idx];
            const s: usize = p.s;

            for (0..s) |k| {
                tmp_v[d][k] = p.m[k] << @intCast(31 - k);
            }
            for (s..BITS) |k| {
                var v = tmp_v[d][k - s] ^ (tmp_v[d][k - s] >> @intCast(s));
                for (1..s) |j| {
                    const bit_val = (p.a >> @intCast(s - 1 - j)) & 1;
                    if (bit_val != 0) {
                        v ^= tmp_v[d][k - j];
                    }
                }
                tmp_v[d][k] = v;
            }
        }

        // Pack into SIMD128 U32x4 vectors transposed by bit index
        for (0..BITS) |b| {
            for (0..VEC_GROUPS) |g| {
                const base = g * 4;
                self.dir[b][g] = .{
                    tmp_v[base + 0][b],
                    tmp_v[base + 1][b],
                    tmp_v[base + 2][b],
                    tmp_v[base + 3][b],
                };
            }
        }

        self.reset();
        return self;
    }

    pub fn reset(self: *Sobol32) void {
        for (0..VEC_GROUPS) |g| {
            self.state[g] = @splat(0);
        }
        self.index = 0;
    }

    /// Advance one step using Gray-code XOR (ctz(index + 1)) across 8 SIMD128 U32x4 groups.
    pub inline fn nextRaw(self: *Sobol32) void {
        const c: u5 = @intCast(@ctz(self.index + 1));
        self.index += 1;
        inline for (0..VEC_GROUPS) |g| {
            self.state[g] ^= self.dir[c][g];
        }
    }
};

/// Laine-Karras (2011) hash-based Owen scrambling on 4 SIMD128 lanes simultaneously.
/// Preserves (t, m, s)-net stratification in base 2 while randomizing each binary digit subtree.
pub inline fn owenScrambleVec4(x_in: U32x4, seed: U32x4) U32x4 {
    var x = @bitReverse(x_in);
    x +%= seed;
    x ^= x *% @as(U32x4, @splat(0x6c50b47c));
    x ^= x *% @as(U32x4, @splat(0xb82f1e52));
    x ^= x ^ (x >> @as(U32x4, @splat(16)));
    x ^= x *% @as(U32x4, @splat(0x6c50b47c));
    return @bitReverse(x);
}

pub const INV_2POW32: f64 = 1.0 / 4294967296.0;

pub inline fn u32ToUnitF64(u: u32) f64 {
    return (@as(f64, @floatFromInt(u)) + 0.5) * INV_2POW32;
}
