const U32x4 = @Vector(4, u32);
const F32x4 = @Vector(4, f32);
const I32x4 = @Vector(4, i32);

pub const LIFE_ROWS: usize = 128;
pub const RD_ROWS: usize = 64;
pub const RD_VEC_COLS: usize = 16; // 16 * 4 = 64 columns

var life_a: [LIFE_ROWS]U32x4 = undefined;
var life_b: [LIFE_ROWS]U32x4 = undefined;

var rd_u0: [RD_ROWS][RD_VEC_COLS]F32x4 = undefined;
var rd_v0: [RD_ROWS][RD_VEC_COLS]F32x4 = undefined;
var rd_u1: [RD_ROWS][RD_VEC_COLS]F32x4 = undefined;
var rd_v1: [RD_ROWS][RD_VEC_COLS]F32x4 = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn setLifeCell(grid: *[LIFE_ROWS]U32x4, x: usize, y: usize) void {
    const row = y & (LIFE_ROWS - 1);
    const col = x & 127;
    const lane = col >> 5;
    const bit: u5 = @intCast(col & 31);
    var arr: [4]u32 = grid[row];
    arr[lane] |= (@as(u32, 1) << bit);
    grid[row] = arr;
}

fn initLifePatterns() void {
    for (0..LIFE_ROWS) |y| {
        life_a[y] = @splat(0);
    }

    // Gosper glider gun at (8, 8)
    const gun = [_][2]usize{
        .{ 24, 0 }, .{ 22, 1 }, .{ 24, 1 }, .{ 12, 2 }, .{ 13, 2 }, .{ 20, 2 }, .{ 21, 2 }, .{ 34, 2 }, .{ 35, 2 },
        .{ 11, 3 }, .{ 15, 3 }, .{ 20, 3 }, .{ 21, 3 }, .{ 34, 3 }, .{ 35, 3 }, .{ 0, 4 },  .{ 1, 4 },  .{ 10, 4 },
        .{ 16, 4 }, .{ 20, 4 }, .{ 21, 4 }, .{ 0, 5 },  .{ 1, 5 },  .{ 10, 5 }, .{ 14, 5 }, .{ 16, 5 }, .{ 17, 5 },
        .{ 22, 5 }, .{ 24, 5 }, .{ 10, 6 }, .{ 16, 6 }, .{ 24, 6 }, .{ 11, 7 }, .{ 15, 7 }, .{ 12, 8 }, .{ 13, 8 },
    };
    for (gun) |pt| {
        setLifeCell(&life_a, 8 + pt[0], 8 + pt[1]);
    }

    // R-pentomino at (80, 64)
    const rpent = [_][2]usize{ .{ 1, 0 }, .{ 2, 0 }, .{ 0, 1 }, .{ 1, 1 }, .{ 1, 2 } };
    for (rpent) |pt| {
        setLifeCell(&life_a, 80 + pt[0], 64 + pt[1]);
    }

    // Deterministic chaotic seed soup in lower-left quadrant
    var rng: u64 = 0x4C49464553494D44;
    for (72..120) |y| {
        var arr: [4]u32 = life_a[y];
        for (0..4) |lane| {
            rng +%= 0x9e3779b97f4a7c15;
            var z = rng;
            z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
            z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
            z ^= z >> 31;
            arr[lane] ^= @as(u32, @truncate(z)) & 0x55AA33CC;
        }
        life_a[y] = arr;
    }
}

// Toroidal 1-bit shift left/right across 128-bit vector [lane0, lane1, lane2, lane3]
inline fn shiftRowRight128(v: U32x4) U32x4 {
    // Bit k of lane L moves to bit k+1 (towards MSB/higher x). MSB of lane L -> LSB of lane (L+1)&3.
    const ones: U32x4 = @splat(1);
    const rot31: U32x4 = @splat(31);
    const hi_bits = v >> rot31;
    const carries = @shuffle(u32, hi_bits, hi_bits, [4]i32{ 3, 0, 1, 2 });
    return (v << ones) | carries;
}

inline fn shiftRowLeft128(v: U32x4) U32x4 {
    // Bit k of lane L moves to bit k-1 (towards LSB/lower x). LSB of lane L -> MSB of lane (L-1)&3.
    const ones: U32x4 = @splat(1);
    const rot31: U32x4 = @splat(31);
    const lo_bits = v << rot31;
    const carries = @shuffle(u32, lo_bits, lo_bits, [4]i32{ 1, 2, 3, 0 });
    return (v >> ones) | carries;
}

inline fn fullAdder(a: U32x4, b: U32x4, c: U32x4, sum: *U32x4, carry: *U32x4) void {
    const axb = a ^ b;
    sum.* = axb ^ c;
    carry.* = (a & b) | (axb & c);
}

inline fn halfAdder(a: U32x4, b: U32x4, sum: *U32x4, carry: *U32x4) void {
    sum.* = a ^ b;
    carry.* = a & b;
}

fn stepLifeSimd(src: *const [LIFE_ROWS]U32x4, dst: *[LIFE_ROWS]U32x4) void {
    for (0..LIFE_ROWS) |y| {
        const yu = (y + LIFE_ROWS - 1) & (LIFE_ROWS - 1);
        const yd = (y + 1) & (LIFE_ROWS - 1);

        const u = src[yu];
        const m = src[y];
        const d = src[yd];

        const ul = shiftRowLeft128(u);
        const ur = shiftRowRight128(u);
        const ml = shiftRowLeft128(m);
        const mr = shiftRowRight128(m);
        const dl = shiftRowLeft128(d);
        const dr = shiftRowRight128(d);

        // Sum 8 neighbors bit-parallel using CSA full/half adders
        var u_s0: U32x4 = undefined;
        var u_c0: U32x4 = undefined;
        fullAdder(ul, u, ur, &u_s0, &u_c0);

        var d_s0: U32x4 = undefined;
        var d_c0: U32x4 = undefined;
        fullAdder(dl, d, dr, &d_s0, &d_c0);

        var m_s0: U32x4 = undefined;
        var m_c0: U32x4 = undefined;
        halfAdder(ml, mr, &m_s0, &m_c0);

        // Combine bit-0 sums -> final bit 0 + carry to bit 1
        var b0: U32x4 = undefined;
        var c1a: U32x4 = undefined;
        fullAdder(u_s0, d_s0, m_s0, &b0, &c1a);

        // Combine bit-1 carries (u_c0, d_c0, m_c0, c1a) -> bit 1 + carries to bit 2
        var t1: U32x4 = undefined;
        var c2a: U32x4 = undefined;
        fullAdder(u_c0, d_c0, m_c0, &t1, &c2a);

        var b1: U32x4 = undefined;
        var c2b: U32x4 = undefined;
        halfAdder(t1, c1a, &b1, &c2b);

        // Bit 2 = c2a ^ c2b, Bit 3 (count == 8) = c2a & c2b
        const b2 = c2a ^ c2b;
        const b3 = c2a & c2b;

        // Alive iff count == 3 || (center && count == 2)
        // count in {2,3} with bit3==0, bit2==0, bit1==1, and (bit0 | center) == 1
        dst[y] = (~b3) & (~b2) & b1 & (b0 | m);
    }
}

fn initGrayScott() void {
    const one: F32x4 = @splat(1.0);
    const zero: F32x4 = @splat(0.0);
    for (0..RD_ROWS) |y| {
        for (0..RD_VEC_COLS) |vx| {
            rd_u0[y][vx] = one;
            rd_v0[y][vx] = zero;
        }
    }
    // Seed symmetric & off-center activator perturbations
    for (24..40) |y| {
        for (6..10) |vx| {
            rd_u0[y][vx] = @splat(0.50);
            rd_v0[y][vx] = @splat(0.25);
        }
    }
    for (10..18) |y| {
        for (2..4) |vx| {
            rd_u0[y][vx] = @Vector(4, f32){ 0.45, 0.55, 0.48, 0.52 };
            rd_v0[y][vx] = @Vector(4, f32){ 0.28, 0.22, 0.26, 0.24 };
        }
    }
}

inline fn shiftF32Left(cur: F32x4, prev: F32x4) F32x4 {
    // [prev[3], cur[0], cur[1], cur[2]]
    return @shuffle(f32, prev, cur, [4]i32{ -4, 0, 1, 2 });
}

inline fn shiftF32Right(cur: F32x4, next: F32x4) F32x4 {
    // [cur[1], cur[2], cur[3], next[0]]
    return @shuffle(f32, cur, next, [4]i32{ 1, 2, 3, -1 });
}

fn stepGrayScottSimd(
    u_src: *const [RD_ROWS][RD_VEC_COLS]F32x4,
    v_src: *const [RD_ROWS][RD_VEC_COLS]F32x4,
    u_dst: *[RD_ROWS][RD_VEC_COLS]F32x4,
    v_dst: *[RD_ROWS][RD_VEC_COLS]F32x4,
) void {
    const w_orth: F32x4 = @splat(0.20);
    const w_diag: F32x4 = @splat(0.05);
    const du: F32x4 = @splat(0.16);
    const dv: F32x4 = @splat(0.08);
    const feed: F32x4 = @splat(0.037);
    const fk: F32x4 = @splat(0.037 + 0.060);
    const ones: F32x4 = @splat(1.0);
    const zeros: F32x4 = @splat(0.0);
    const dt: F32x4 = @splat(1.0);

    for (0..RD_ROWS) |y| {
        const yu = (y + RD_ROWS - 1) & (RD_ROWS - 1);
        const yd = (y + 1) & (RD_ROWS - 1);
        for (0..RD_VEC_COLS) |vx| {
            const vp = (vx + RD_VEC_COLS - 1) & (RD_VEC_COLS - 1);
            const vn = (vx + 1) & (RD_VEC_COLS - 1);

            const uc = u_src[y][vx];
            const uu = u_src[yu][vx];
            const ud = u_src[yd][vx];
            const ul = shiftF32Left(uc, u_src[y][vp]);
            const ur = shiftF32Right(uc, u_src[y][vn]);
            const uul = shiftF32Left(uu, u_src[yu][vp]);
            const uur = shiftF32Right(uu, u_src[yu][vn]);
            const udl = shiftF32Left(ud, u_src[yd][vp]);
            const udr = shiftF32Right(ud, u_src[yd][vn]);
            const lap_u = (uu + ud + ul + ur) * w_orth + (uul + uur + udl + udr) * w_diag - uc;

            const vc = v_src[y][vx];
            const vu = v_src[yu][vx];
            const vd = v_src[yd][vx];
            const vl = shiftF32Left(vc, v_src[y][vp]);
            const vr = shiftF32Right(vc, v_src[y][vn]);
            const vul = shiftF32Left(vu, v_src[yu][vp]);
            const vur = shiftF32Right(vu, v_src[yu][vn]);
            const vdl = shiftF32Left(vd, v_src[yd][vp]);
            const vdr = shiftF32Right(vd, v_src[yd][vn]);
            const lap_v = (vu + vd + vl + vr) * w_orth + (vul + vur + vdl + vdr) * w_diag - vc;

            const uvv = uc * vc * vc;
            const nu = uc + (du * lap_u - uvv + feed * (ones - uc)) * dt;
            const nv = vc + (dv * lap_v + uvv - fk * vc) * dt;

            u_dst[y][vx] = @min(ones, @max(zeros, nu));
            v_dst[y][vx] = @min(ones, @max(zeros, nv));
        }
    }
}

export fn benchmark() u64 {
    initLifePatterns();
    var h: u64 = 14695981039346656037;

    // 240 bit-parallel Conway's Game of Life generations
    for (0..120) |step| {
        stepLifeSimd(&life_a, &life_b);
        stepLifeSimd(&life_b, &life_a);
        if ((step & 15) == 15) {
            var pop: u64 = 0;
            for (0..LIFE_ROWS) |y| {
                const v = life_a[y];
                pop += @popCount(v[0]) + @popCount(v[1]) + @popCount(v[2]) + @popCount(v[3]);
            }
            h = fnv1a64(h, pop);
        }
    }
    for (0..LIFE_ROWS) |y| {
        const v = life_a[y];
        h = fnv1a64(h, v[0]);
        h = fnv1a64(h, v[1]);
        h = fnv1a64(h, v[2]);
        h = fnv1a64(h, v[3]);
    }

    // 96 SIMD128 Gray-Scott reaction-diffusion steps
    initGrayScott();
    for (0..48) |_| {
        stepGrayScottSimd(&rd_u0, &rd_v0, &rd_u1, &rd_v1);
        stepGrayScottSimd(&rd_u1, &rd_v1, &rd_u0, &rd_v0);
    }

    const scale: F32x4 = @splat(65535.0);
    for (0..RD_ROWS) |y| {
        for (0..RD_VEC_COLS) |vx| {
            const qv: I32x4 = @intFromFloat(rd_v0[y][vx] * scale);
            const qu: I32x4 = @intFromFloat(rd_u0[y][vx] * scale);
            const packed_v = (@as(u64, @as(u32, @bitCast(qv[0]))) << 32) | @as(u64, @as(u32, @bitCast(qv[1])));
            const packed_u = (@as(u64, @as(u32, @bitCast(qu[2]))) << 32) | @as(u64, @as(u32, @bitCast(qu[3])));
            h = fnv1a64(h, packed_v ^ packed_u);
        }
    }

    return h;
}
