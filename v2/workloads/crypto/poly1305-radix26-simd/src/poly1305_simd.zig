const std = @import("std");

const U64x2 = @Vector(2, u64);
const I64x2 = @Vector(2, i64);
const MASK26: u64 = 0x3ffffff;

inline fn readU32Le(bytes: []const u8) u32 {
    return @as(u32, bytes[0]) |
        (@as(u32, bytes[1]) << 8) |
        (@as(u32, bytes[2]) << 16) |
        (@as(u32, bytes[3]) << 24);
}

inline fn writeU32Le(out: []u8, v: u32) void {
    out[0] = @truncate(v);
    out[1] = @truncate(v >> 8);
    out[2] = @truncate(v >> 16);
    out[3] = @truncate(v >> 24);
}

inline fn unpackBlock(blk: *const [16]u8, hibit: u64) [5]u64 {
    const t0: u64 = readU32Le(blk[0..4]);
    const t1: u64 = readU32Le(blk[4..8]);
    const t2: u64 = readU32Le(blk[8..12]);
    const t3: u64 = readU32Le(blk[12..16]);
    return .{
        t0 & MASK26,
        ((t0 >> 26) | (t1 << 6)) & MASK26,
        ((t1 >> 20) | (t2 << 12)) & MASK26,
        ((t2 >> 14) | (t3 << 18)) & MASK26,
        (t3 >> 8) | hibit,
    };
}

/// 2-block parallel radix-2^26 Poly1305 state using precomputed (r^2, r) in 2-lane SIMD vectors.
pub const Poly1305Simd = struct {
    h: [5]u64,
    r: [5]u64,
    s5: [5]u64,
    // Lane 0 holds r^2, Lane 1 holds r.
    r_vec: [5]U64x2,
    s_vec: [5]U64x2,
    pad: [4]u32,

    pub fn init(key: *const [32]u8) Poly1305Simd {
        const t0 = readU32Le(key[0..4]) & 0x0fff_ffff;
        const t1 = readU32Le(key[4..8]) & 0x0fff_fffc;
        const t2 = readU32Le(key[8..12]) & 0x0fff_fffc;
        const t3 = readU32Le(key[12..16]) & 0x0fff_fffc;

        const r = [5]u64{
            t0 & MASK26,
            ((@as(u64, t0) >> 26) | (@as(u64, t1) << 6)) & MASK26,
            ((@as(u64, t1) >> 20) | (@as(u64, t2) << 12)) & MASK26,
            ((@as(u64, t2) >> 14) | (@as(u64, t3) << 18)) & MASK26,
            (@as(u64, t3) >> 8),
        };
        const s5 = [5]u64{ r[0] * 5, r[1] * 5, r[2] * 5, r[3] * 5, r[4] * 5 };

        // Compute r^2 mod (2^130 - 5) in radix 2^26.
        var d0 = r[0] * r[0] + r[1] * s5[4] + r[2] * s5[3] + r[3] * s5[2] + r[4] * s5[1];
        var d1 = r[0] * r[1] + r[1] * r[0] + r[2] * s5[4] + r[3] * s5[3] + r[4] * s5[2];
        var d2 = r[0] * r[2] + r[1] * r[1] + r[2] * r[0] + r[3] * s5[4] + r[4] * s5[3];
        var d3 = r[0] * r[3] + r[1] * r[2] + r[2] * r[1] + r[3] * r[0] + r[4] * s5[4];
        var d4 = r[0] * r[4] + r[1] * r[3] + r[2] * r[2] + r[3] * r[1] + r[4] * r[0];

        var c: u64 = d0 >> 26;
        d0 &= MASK26;
        d1 += c;
        c = d1 >> 26;
        d1 &= MASK26;
        d2 += c;
        c = d2 >> 26;
        d2 &= MASK26;
        d3 += c;
        c = d3 >> 26;
        d3 &= MASK26;
        d4 += c;
        c = d4 >> 26;
        d4 &= MASK26;
        d0 += c * 5;
        c = d0 >> 26;
        d0 &= MASK26;
        d1 += c;

        const r2 = [5]u64{ d0, d1, d2, d3, d4 };
        const r2_5 = [5]u64{ r2[0] * 5, r2[1] * 5, r2[2] * 5, r2[3] * 5, r2[4] * 5 };

        var r_vec: [5]U64x2 = undefined;
        var s_vec: [5]U64x2 = undefined;
        inline for (0..5) |i| {
            r_vec[i] = U64x2{ r2[i], r[i] };
            s_vec[i] = U64x2{ r2_5[i], s5[i] };
        }

        return .{
            .h = .{ 0, 0, 0, 0, 0 },
            .r = r,
            .s5 = s5,
            .r_vec = r_vec,
            .s_vec = s_vec,
            .pad = .{
                readU32Le(key[16..20]),
                readU32Le(key[20..24]),
                readU32Le(key[24..28]),
                readU32Le(key[28..32]),
            },
        };
    }

    inline fn stepTwoBlocks(self: *Poly1305Simd, blk0: *const [16]u8, blk1: *const [16]u8) void {
        const b0 = unpackBlock(blk0, 1 << 24);
        const b1 = unpackBlock(blk1, 1 << 24);

        const m0 = U64x2{ self.h[0] + b0[0], b1[0] };
        const m1 = U64x2{ self.h[1] + b0[1], b1[1] };
        const m2 = U64x2{ self.h[2] + b0[2], b1[2] };
        const m3 = U64x2{ self.h[3] + b0[3], b1[3] };
        const m4 = U64x2{ self.h[4] + b0[4], b1[4] };

        // Lane 0 computes (h + b0) * r^2; lane 1 computes b1 * r.
        // Max limb sum before carry: <= 2 * 5 * 2^28 * 2^26 < 2^58, safe in u64/i64!
        const p0 = m0 * self.r_vec[0] + m1 * self.s_vec[4] + m2 * self.s_vec[3] + m3 * self.s_vec[2] + m4 * self.s_vec[1];
        const p1 = m0 * self.r_vec[1] + m1 * self.r_vec[0] + m2 * self.s_vec[4] + m3 * self.s_vec[3] + m4 * self.s_vec[2];
        const p2 = m0 * self.r_vec[2] + m1 * self.r_vec[1] + m2 * self.r_vec[0] + m3 * self.s_vec[4] + m4 * self.s_vec[3];
        const p3 = m0 * self.r_vec[3] + m1 * self.r_vec[2] + m2 * self.r_vec[1] + m3 * self.r_vec[0] + m4 * self.s_vec[4];
        const p4 = m0 * self.r_vec[4] + m1 * self.r_vec[3] + m2 * self.r_vec[2] + m3 * self.r_vec[1] + m4 * self.r_vec[0];

        var d0 = p0[0] + p0[1];
        var d1 = p1[0] + p1[1];
        var d2 = p2[0] + p2[1];
        var d3 = p3[0] + p3[1];
        var d4 = p4[0] + p4[1];

        var c: u64 = d0 >> 26;
        d0 &= MASK26;
        d1 += c;
        c = d1 >> 26;
        d1 &= MASK26;
        d2 += c;
        c = d2 >> 26;
        d2 &= MASK26;
        d3 += c;
        c = d3 >> 26;
        d3 &= MASK26;
        d4 += c;
        c = d4 >> 26;
        d4 &= MASK26;
        d0 += c * 5;
        c = d0 >> 26;
        d0 &= MASK26;
        d1 += c;

        self.h = .{ d0, d1, d2, d3, d4 };
    }

    inline fn stepOneBlock(self: *Poly1305Simd, blk: *const [16]u8, hibit: u64) void {
        const b = unpackBlock(blk, hibit);
        const h0 = self.h[0] + b[0];
        const h1 = self.h[1] + b[1];
        const h2 = self.h[2] + b[2];
        const h3 = self.h[3] + b[3];
        const h4 = self.h[4] + b[4];

        var d0 = h0 * self.r[0] + h1 * self.s5[4] + h2 * self.s5[3] + h3 * self.s5[2] + h4 * self.s5[1];
        var d1 = h0 * self.r[1] + h1 * self.r[0] + h2 * self.s5[4] + h3 * self.s5[3] + h4 * self.s5[2];
        var d2 = h0 * self.r[2] + h1 * self.r[1] + h2 * self.r[0] + h3 * self.s5[4] + h4 * self.s5[3];
        var d3 = h0 * self.r[3] + h1 * self.r[2] + h2 * self.r[1] + h3 * self.r[0] + h4 * self.s5[4];
        var d4 = h0 * self.r[4] + h1 * self.r[3] + h2 * self.r[2] + h3 * self.r[1] + h4 * self.r[0];

        var c: u64 = d0 >> 26;
        d0 &= MASK26;
        d1 += c;
        c = d1 >> 26;
        d1 &= MASK26;
        d2 += c;
        c = d2 >> 26;
        d2 &= MASK26;
        d3 += c;
        c = d3 >> 26;
        d3 &= MASK26;
        d4 += c;
        c = d4 >> 26;
        d4 &= MASK26;
        d0 += c * 5;
        c = d0 >> 26;
        d0 &= MASK26;
        d1 += c;

        self.h = .{ d0, d1, d2, d3, d4 };
    }

    pub fn update(self: *Poly1305Simd, msg: []const u8) void {
        var idx: usize = 0;
        while (idx + 32 <= msg.len) : (idx += 32) {
            self.stepTwoBlocks(msg[idx..][0..16], msg[idx + 16 ..][0..16]);
        }
        while (idx + 16 <= msg.len) : (idx += 16) {
            self.stepOneBlock(msg[idx..][0..16], 1 << 24);
        }
        if (idx < msg.len) {
            var tail: [16]u8 = @splat(0);
            const rem = msg.len - idx;
            @memcpy(tail[0..rem], msg[idx..]);
            tail[rem] = 1;
            self.stepOneBlock(&tail, 0);
        }
    }

    pub fn final(self: *Poly1305Simd, mac: *[16]u8) void {
        var h0 = self.h[0];
        var h1 = self.h[1];
        var h2 = self.h[2];
        var h3 = self.h[3];
        var h4 = self.h[4];

        var c: u64 = h1 >> 26;
        h1 &= MASK26;
        h2 += c;
        c = h2 >> 26;
        h2 &= MASK26;
        h3 += c;
        c = h3 >> 26;
        h3 &= MASK26;
        h4 += c;
        c = h4 >> 26;
        h4 &= MASK26;
        h0 += c * 5;
        c = h0 >> 26;
        h0 &= MASK26;
        h1 += c;

        // Compute h + 5 - 2^130 using signed 64-bit arithmetic + arithmetic sign extension.
        var g0 = h0 + 5;
        c = g0 >> 26;
        g0 &= MASK26;
        var g1 = h1 + c;
        c = g1 >> 26;
        g1 &= MASK26;
        var g2 = h2 + c;
        c = g2 >> 26;
        g2 &= MASK26;
        var g3 = h3 + c;
        c = g3 >> 26;
        g3 &= MASK26;
        const g4 = h4 + c -% (@as(u64, 1) << 26);

        // Sign-extended mask using i64 arithmetic shift (emits i64.extend_i32_s / i64.shr_s).
        const neg_bit: i32 = @intCast((g4 >> 63) & 1);
        const mask_i64: i64 = -@as(i64, neg_bit);
        const mask_u64: u64 = @bitCast(mask_i64);
        const inv_mask: u64 = ~mask_u64;

        const g_vec = I64x2{ @bitCast(g0), @bitCast(g1) };
        const h_vec = I64x2{ @bitCast(h0), @bitCast(h1) };
        const sel = (h_vec & @as(I64x2, @splat(mask_i64))) | (g_vec & @as(I64x2, @splat(~mask_i64)));

        h0 = @bitCast(sel[0]);
        h1 = @bitCast(sel[1]);
        h2 = (h2 & mask_u64) | (g2 & inv_mask);
        h3 = (h3 & mask_u64) | (g3 & inv_mask);
        h4 = (h4 & mask_u64) | (g4 & inv_mask);

        const f0 = @as(u32, @truncate(h0 | (h1 << 26)));
        const f1 = @as(u32, @truncate((h1 >> 6) | (h2 << 20)));
        const f2 = @as(u32, @truncate((h2 >> 12) | (h3 << 14)));
        const f3 = @as(u32, @truncate((h3 >> 18) | (h4 << 8)));

        var acc: u64 = @as(u64, f0) + @as(u64, self.pad[0]);
        writeU32Le(mac[0..4], @truncate(acc));
        acc = @as(u64, f1) + @as(u64, self.pad[1]) + (acc >> 32);
        writeU32Le(mac[4..8], @truncate(acc));
        acc = @as(u64, f2) + @as(u64, self.pad[2]) + (acc >> 32);
        writeU32Le(mac[8..12], @truncate(acc));
        acc = @as(u64, f3) + @as(u64, self.pad[3]) + (acc >> 32);
        writeU32Le(mac[12..16], @truncate(acc));
    }

    pub fn mac1(key: *const [32]u8, msg: []const u8) [16]u8 {
        var st = init(key);
        st.update(msg);
        var tag: [16]u8 = undefined;
        st.final(&tag);
        return tag;
    }
};
