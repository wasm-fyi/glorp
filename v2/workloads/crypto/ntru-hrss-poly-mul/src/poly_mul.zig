const p = @import("params.zig");

const I16x8 = @Vector(8, i16);
const U16x8 = @Vector(8, u16);

const INV3_MOD16: u16 = 43691; // 3^-1 mod 2^16
const INV15_MOD16: u16 = 61167; // 15^-1 mod 2^16

/// Schoolbook multiplication over Z_{2^16}[x] of two length-L polynomials into length 2*L,
/// using i16x8 SIMD multiply-accumulate lanes.
fn schoolbookU16Simd(comptime L: usize, a: *const [L]u16, b: *const [L]u16, out: *[2 * L]u16) void {
    var acc: [2 * L]i16 = @splat(0);
    for (0..L) |i| {
        const ai_vec: I16x8 = @splat(@bitCast(a[i]));
        var j: usize = 0;
        while (j + 8 <= L) : (j += 8) {
            const b_ptr: *const [8]i16 = @ptrCast(&b[j]);
            const o_ptr: *align(1) [8]i16 = @ptrCast(&acc[i + j]);
            const bv: I16x8 = b_ptr.*;
            const ov: I16x8 = o_ptr.*;
            o_ptr.* = ov +% (ai_vec *% bv);
        }
        while (j < L) : (j += 1) {
            acc[i + j] +%= @as(i16, @bitCast(a[i])) *% @as(i16, @bitCast(b[j]));
        }
    }
    for (0..2 * L) |k| {
        out[k] = @bitCast(acc[k]);
    }
}

/// Recursive Karatsuba over Z_{2^16}[x] down to base length 24 (192 -> 96 -> 48 -> 24).
fn karatsubaU16(comptime L: usize, a: *const [L]u16, b: *const [L]u16, out: *[2 * L]u16) void {
    if (L <= 24) {
        schoolbookU16Simd(L, a, b, out);
        return;
    }
    const H = L / 2;
    const a0 = a[0..H];
    const a1 = a[H..L];
    const b0 = b[0..H];
    const b1 = b[H..L];

    var z0: [L]u16 = undefined;
    var z2: [L]u16 = undefined;
    karatsubaU16(H, a0, b0, &z0);
    karatsubaU16(H, a1, b1, &z2);

    var sa: [H]u16 = undefined;
    var sb: [H]u16 = undefined;
    var i: usize = 0;
    while (i + 8 <= H) : (i += 8) {
        const va0: U16x8 = @as(*const [8]u16, @ptrCast(&a0[i])).*;
        const va1: U16x8 = @as(*const [8]u16, @ptrCast(&a1[i])).*;
        const vb0: U16x8 = @as(*const [8]u16, @ptrCast(&b0[i])).*;
        const vb1: U16x8 = @as(*const [8]u16, @ptrCast(&b1[i])).*;
        @as(*[8]u16, @ptrCast(&sa[i])).* = va0 +% va1;
        @as(*[8]u16, @ptrCast(&sb[i])).* = vb0 +% vb1;
    }
    while (i < H) : (i += 1) {
        sa[i] = a0[i] +% a1[i];
        sb[i] = b0[i] +% b1[i];
    }

    var z1: [L]u16 = undefined;
    karatsubaU16(H, &sa, &sb, &z1);

    @memcpy(out[0..L], &z0);
    @memcpy(out[L .. 2 * L], &z2);

    for (0..L) |k| {
        const mid = z1[k] -% z0[k] -% z2[k];
        out[H + k] +%= mid;
    }
}

/// Evaluates 4-way split A(y) = a0 + a1*y + a2*y^2 + a3*y^3 at:
/// 0, 1, -1, 2, -2, 1/2 (*8), infinity.
fn tc4Evaluate(
    comptime S: usize,
    a0: *const [S]u16,
    a1: *const [S]u16,
    a2: *const [S]u16,
    a3: *const [S]u16,
    e_p1: *[S]u16,
    e_m1: *[S]u16,
    e_p2: *[S]u16,
    e_m2: *[S]u16,
    e_half: *[S]u16,
) void {
    var i: usize = 0;
    while (i + 8 <= S) : (i += 8) {
        const v0: U16x8 = @as(*const [8]u16, @ptrCast(&a0[i])).*;
        const v1: U16x8 = @as(*const [8]u16, @ptrCast(&a1[i])).*;
        const v2: U16x8 = @as(*const [8]u16, @ptrCast(&a2[i])).*;
        const v3: U16x8 = @as(*const [8]u16, @ptrCast(&a3[i])).*;

        const ev = v0 +% v2;
        const od = v1 +% v3;
        @as(*[8]u16, @ptrCast(&e_p1[i])).* = ev +% od;
        @as(*[8]u16, @ptrCast(&e_m1[i])).* = ev -% od;

        const ev2 = v0 +% (v2 << @splat(2));
        const od2 = (v1 << @splat(1)) +% (v3 << @splat(3));
        @as(*[8]u16, @ptrCast(&e_p2[i])).* = ev2 +% od2;
        @as(*[8]u16, @ptrCast(&e_m2[i])).* = ev2 -% od2;

        @as(*[8]u16, @ptrCast(&e_half[i])).* = (v0 << @splat(3)) +% (v1 << @splat(2)) +% (v2 << @splat(1)) +% v3;
    }
    while (i < S) : (i += 1) {
        const v0 = a0[i];
        const v1 = a1[i];
        const v2 = a2[i];
        const v3 = a3[i];
        e_p1[i] = (v0 +% v2) +% (v1 +% v3);
        e_m1[i] = (v0 +% v2) -% (v1 +% v3);
        e_p2[i] = (v0 +% (v2 << 2)) +% ((v1 << 1) +% (v3 << 3));
        e_m2[i] = (v0 +% (v2 << 2)) -% ((v1 << 1) +% (v3 << 3));
        e_half[i] = (v0 << 3) +% (v1 << 2) +% (v2 << 1) +% v3;
    }
}

/// Toom-Cook 4-way + Karatsuba polynomial multiplication in R_q = Z_q[x]/(x^701 - 1).
/// Computes exact coefficients mod 2^13 via mod 2^16 intermediate arithmetic (at most 3 bits lost to /8).
pub fn polyMulRq(a: *const p.Poly, b: *const p.Poly, out: *p.Poly) void {
    const S: usize = p.PAD_N / 4; // 192
    var pa: [p.PAD_N]u16 = @splat(0);
    var pb: [p.PAD_N]u16 = @splat(0);
    for (0..p.N) |i| {
        pa[i] = a.coeffs[i] & p.Q_MASK;
        pb[i] = b.coeffs[i] & p.Q_MASK;
    }

    var ap1: [S]u16 = undefined;
    var am1: [S]u16 = undefined;
    var ap2: [S]u16 = undefined;
    var am2: [S]u16 = undefined;
    var ah: [S]u16 = undefined;
    tc4Evaluate(S, pa[0..S], pa[S .. 2 * S], pa[2 * S .. 3 * S], pa[3 * S .. 4 * S], &ap1, &am1, &ap2, &am2, &ah);

    var bp1: [S]u16 = undefined;
    var bm1: [S]u16 = undefined;
    var bp2: [S]u16 = undefined;
    var bm2: [S]u16 = undefined;
    var bh: [S]u16 = undefined;
    tc4Evaluate(S, pb[0..S], pb[S .. 2 * S], pb[2 * S .. 3 * S], pb[3 * S .. 4 * S], &bp1, &bm1, &bp2, &bm2, &bh);

    var w0: [2 * S]u16 = undefined;
    var w1: [2 * S]u16 = undefined;
    var w2: [2 * S]u16 = undefined;
    var w3: [2 * S]u16 = undefined;
    var w4: [2 * S]u16 = undefined;
    var w5: [2 * S]u16 = undefined;
    var w6: [2 * S]u16 = undefined;

    karatsubaU16(S, pa[0..S], pb[0..S], &w0);
    karatsubaU16(S, &ap1, &bp1, &w1);
    karatsubaU16(S, &am1, &bm1, &w2);
    karatsubaU16(S, &ap2, &bp2, &w3);
    karatsubaU16(S, &am2, &bm2, &w4);
    karatsubaU16(S, &ah, &bh, &w5);
    karatsubaU16(S, pa[3 * S .. 4 * S], pb[3 * S .. 4 * S], &w6);

    var prod: [2 * p.PAD_N]u16 = @splat(0);
    for (0..2 * S) |i| {
        const r0 = w0[i];
        const r6 = w6[i];
        const v1 = (w1[i] +% w2[i]) >> 1;
        const v2 = (w1[i] -% w2[i]) >> 1;
        const v3 = (w3[i] +% w4[i]) >> 1;
        const v4 = (w3[i] -% w4[i]) >> 2;

        const t1 = v1 -% r0 -% r6;
        const t2 = (v3 -% r0 -% (r6 *% 64)) >> 2;
        const r4 = (t2 -% t1) *% INV3_MOD16;
        const r2 = t1 -% r4;

        const u_term = (w5[i] -% (r0 *% 64) -% (r2 *% 16) -% (r4 *% 4) -% r6) >> 1;
        const d1 = (v4 -% v2) *% INV3_MOD16;
        const d2 = (u_term -% v4) *% INV15_MOD16;
        const r5 = (d2 +% d1 -% v2) *% INV3_MOD16;
        const r1 = d2 +% r5;
        const r3 = d1 -% (r5 *% 5);

        prod[i] +%= r0;
        prod[S + i] +%= r1;
        prod[2 * S + i] +%= r2;
        prod[3 * S + i] +%= r3;
        prod[4 * S + i] +%= r4;
        prod[5 * S + i] +%= r5;
        prod[6 * S + i] +%= r6;
    }

    // Reduce mod (x^701 - 1) and mod q = 8192.
    for (0..p.N) |i| {
        var acc = prod[i];
        if (i + p.N < 2 * p.N) {
            acc +%= prod[i + p.N];
        }
        out.coeffs[i] = acc & p.Q_MASK;
    }
}

/// Reference schoolbook multiplication over Z_q[x]/(x^701 - 1) for verification.
pub fn polyMulSchoolbookRq(a: *const p.Poly, b: *const p.Poly, out: *p.Poly) void {
    for (0..p.N) |k| {
        var acc: u32 = 0;
        for (0..k + 1) |i| {
            acc +%= @as(u32, a.coeffs[i]) * @as(u32, b.coeffs[k - i]);
        }
        for (k + 1..p.N) |i| {
            acc +%= @as(u32, a.coeffs[i]) * @as(u32, b.coeffs[p.N + k - i]);
        }
        out.coeffs[k] = @intCast(acc & p.Q_MASK);
    }
}

/// Multiplication in R_3 = Z_3[x]/(x^701 - 1) using i16x8 SIMD.
pub fn polyMulR3(a: *const p.Poly, b: *const p.Poly, out: *p.Poly) void {
    var tmp: p.Poly = undefined;
    polyMulRq(a, b, &tmp);
    // Note: for ternary a, b in {0, 1, 2} (Wait: centered {-1,0,1} or {0,1,2}):
    // Product coefficients are bounded by 701 * 2 * 2 = 2804 < 8192 if inputs are in {0, 1, 2}!
    // Wait: folding mod (x^701 - 1) keeps sum <= 701 * 4 = 2804 < 8192!
    for (0..p.N) |i| {
        out.coeffs[i] = p.mod3(tmp.coeffs[i]);
    }
}

pub fn polyAddRq(a: *const p.Poly, b: *const p.Poly, out: *p.Poly) void {
    for (0..p.N) |i| {
        out.coeffs[i] = (a.coeffs[i] +% b.coeffs[i]) & p.Q_MASK;
    }
}

pub fn polySubRq(a: *const p.Poly, b: *const p.Poly, out: *p.Poly) void {
    for (0..p.N) |i| {
        out.coeffs[i] = (a.coeffs[i] -% b.coeffs[i]) & p.Q_MASK;
    }
}
