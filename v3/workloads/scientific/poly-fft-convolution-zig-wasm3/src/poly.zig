const std = @import("std");
const ntt = @import("ntt.zig");
const crt = @import("crt.zig");

pub const Workspace = struct {
    a1: []u64,
    a2: []u64,
    a3: []u64,
    b1: []u64,
    b2: []u64,
    b3: []u64,
    roots: []u64,

    pub fn init(alloc: std.mem.Allocator, max_ntt_len: usize) !Workspace {
        return .{
            .a1 = try alloc.alloc(u64, max_ntt_len),
            .a2 = try alloc.alloc(u64, max_ntt_len),
            .a3 = try alloc.alloc(u64, max_ntt_len),
            .b1 = try alloc.alloc(u64, max_ntt_len),
            .b2 = try alloc.alloc(u64, max_ntt_len),
            .b3 = try alloc.alloc(u64, max_ntt_len),
            .roots = try alloc.alloc(u64, max_ntt_len >> 1),
        };
    }
};

pub fn nextPow2(x: usize) usize {
    var n: usize = 4;
    while (n < x) n <<= 1;
    return n;
}

inline fn toResidueSigned(val: i64, mod: u64) u64 {
    const m: i64 = @intCast(mod);
    var r = @rem(val, m);
    if (r < 0) r += m;
    return @intCast(r);
}

/// Prepare residues and execute 3-prime NTT convolution for signed i64 polynomials.
fn convolveCoreSigned(ws: *Workspace, a: []const i64, b: []const i64) usize {
    const out_len = a.len + b.len - 1;
    const n = nextPow2(out_len);

    const a1 = ws.a1[0..n];
    const a2 = ws.a2[0..n];
    const a3 = ws.a3[0..n];
    const b1 = ws.b1[0..n];
    const b2 = ws.b2[0..n];
    const b3 = ws.b3[0..n];

    @memset(a1, 0);
    @memset(a2, 0);
    @memset(a3, 0);
    @memset(b1, 0);
    @memset(b2, 0);
    @memset(b3, 0);

    for (a, 0..) |v, i| {
        a1[i] = toResidueSigned(v, ntt.P1.mod);
        a2[i] = toResidueSigned(v, ntt.P2.mod);
        a3[i] = toResidueSigned(v, ntt.P3.mod);
    }
    for (b, 0..) |v, i| {
        b1[i] = toResidueSigned(v, ntt.P1.mod);
        b2[i] = toResidueSigned(v, ntt.P2.mod);
        b3[i] = toResidueSigned(v, ntt.P3.mod);
    }

    const r_slice = ws.roots[0 .. n >> 1];
    ntt.ntt(ntt.P1, a1, false, r_slice);
    ntt.ntt(ntt.P1, b1, false, r_slice);
    ntt.pointwiseMul(ntt.P1, a1, a1, b1);
    ntt.ntt(ntt.P1, a1, true, r_slice);

    ntt.ntt(ntt.P2, a2, false, r_slice);
    ntt.ntt(ntt.P2, b2, false, r_slice);
    ntt.pointwiseMul(ntt.P2, a2, a2, b2);
    ntt.ntt(ntt.P2, a2, true, r_slice);

    ntt.ntt(ntt.P3, a3, false, r_slice);
    ntt.ntt(ntt.P3, b3, false, r_slice);
    ntt.pointwiseMul(ntt.P3, a3, a3, b3);
    ntt.ntt(ntt.P3, a3, true, r_slice);

    return out_len;
}

/// Exact i128 polynomial multiplication (zero rounding drift).
pub fn mulExactI128(ws: *Workspace, a: []const i64, b: []const i64, out: []i128) void {
    const out_len = convolveCoreSigned(ws, a, b);
    for (0..out_len) |i| {
        out[i] = crt.reconstructI128(ws.a1[i], ws.a2[i], ws.a3[i]);
    }
}

/// Exact polynomial multiplication modulo `app_mod` (arbitrary modulus, e.g. 10^9+7).
pub fn mulModU64(ws: *Workspace, a: []const u64, b: []const u64, out: []u64, app_mod: u64) void {
    const out_len = a.len + b.len - 1;
    const n = nextPow2(out_len);

    const a1 = ws.a1[0..n];
    const a2 = ws.a2[0..n];
    const a3 = ws.a3[0..n];
    const b1 = ws.b1[0..n];
    const b2 = ws.b2[0..n];
    const b3 = ws.b3[0..n];

    @memset(a1, 0);
    @memset(a2, 0);
    @memset(a3, 0);
    @memset(b1, 0);
    @memset(b2, 0);
    @memset(b3, 0);

    for (a, 0..) |v, i| {
        a1[i] = v % ntt.P1.mod;
        a2[i] = v % ntt.P2.mod;
        a3[i] = v % ntt.P3.mod;
    }
    for (b, 0..) |v, i| {
        b1[i] = v % ntt.P1.mod;
        b2[i] = v % ntt.P2.mod;
        b3[i] = v % ntt.P3.mod;
    }

    const r_slice = ws.roots[0 .. n >> 1];
    ntt.ntt(ntt.P1, a1, false, r_slice);
    ntt.ntt(ntt.P1, b1, false, r_slice);
    ntt.pointwiseMul(ntt.P1, a1, a1, b1);
    ntt.ntt(ntt.P1, a1, true, r_slice);

    ntt.ntt(ntt.P2, a2, false, r_slice);
    ntt.ntt(ntt.P2, b2, false, r_slice);
    ntt.pointwiseMul(ntt.P2, a2, a2, b2);
    ntt.ntt(ntt.P2, a2, true, r_slice);

    ntt.ntt(ntt.P3, a3, false, r_slice);
    ntt.ntt(ntt.P3, b3, false, r_slice);
    ntt.pointwiseMul(ntt.P3, a3, a3, b3);
    ntt.ntt(ntt.P3, a3, true, r_slice);

    const write_len = @min(out_len, out.len);
    for (0..write_len) |i| {
        out[i] = crt.reconstructModU64(ws.a1[i], ws.a2[i], ws.a3[i], app_mod);
    }
}

/// Exact polynomial squaring modulo `app_mod`.
pub fn sqrModU64(ws: *Workspace, a: []const u64, out: []u64, app_mod: u64) void {
    const out_len = a.len * 2 - 1;
    const n = nextPow2(out_len);

    const a1 = ws.a1[0..n];
    const a2 = ws.a2[0..n];
    const a3 = ws.a3[0..n];

    @memset(a1, 0);
    @memset(a2, 0);
    @memset(a3, 0);
    for (a, 0..) |v, i| {
        a1[i] = v % ntt.P1.mod;
        a2[i] = v % ntt.P2.mod;
        a3[i] = v % ntt.P3.mod;
    }

    const r_slice = ws.roots[0 .. n >> 1];
    ntt.ntt(ntt.P1, a1, false, r_slice);
    ntt.pointwiseSqr(ntt.P1, a1, a1);
    ntt.ntt(ntt.P1, a1, true, r_slice);

    ntt.ntt(ntt.P2, a2, false, r_slice);
    ntt.pointwiseSqr(ntt.P2, a2, a2);
    ntt.ntt(ntt.P2, a2, true, r_slice);

    ntt.ntt(ntt.P3, a3, false, r_slice);
    ntt.pointwiseSqr(ntt.P3, a3, a3);
    ntt.ntt(ntt.P3, a3, true, r_slice);

    const write_len = @min(out_len, out.len);
    for (0..write_len) |i| {
        out[i] = crt.reconstructModU64(ws.a1[i], ws.a2[i], ws.a3[i], app_mod);
    }
}

/// Formal power series inverse: compute g(x) = f(x)^-1 mod (x^n, app_mod) via Newton iteration.
/// Requires f[0] coprime to prime `app_mod` (Fermat inverse f[0]^(app_mod-2) mod app_mod).
pub fn newtonInvMod(
    alloc: std.mem.Allocator,
    ws: *Workspace,
    f: []const u64,
    n: usize,
    app_mod: u64,
    out: []u64,
) !void {
    std.debug.assert((n & (n - 1)) == 0);
    const tmp = try alloc.alloc(u64, n * 2);
    const sqr = try alloc.alloc(u64, n * 2);

    // inv(f[0]) mod app_mod
    var res: u64 = 1;
    var base = f[0] % app_mod;
    var e = app_mod - 2;
    while (e > 0) {
        if ((e & 1) != 0) res = @intCast((@as(u128, res) * @as(u128, base)) % @as(u128, app_mod));
        base = @intCast((@as(u128, base) * @as(u128, base)) % @as(u128, app_mod));
        e >>= 1;
    }

    @memset(out[0..n], 0);
    out[0] = res;

    var cur: usize = 1;
    while (cur < n) {
        const next_cur = cur << 1;
        // g_next = g * (2 - f * g) mod x^next_cur
        // Step 1: sqr = g^2 mod x^next_cur
        @memset(sqr[0 .. next_cur * 2], 0);
        sqrModU64(ws, out[0..cur], sqr[0..next_cur], app_mod);
        // Step 2: tmp = (f[0..next_cur] * g^2) mod x^next_cur
        @memset(tmp[0 .. next_cur * 2], 0);
        mulModU64(ws, f[0..next_cur], sqr[0..next_cur], tmp[0..next_cur], app_mod);
        // Step 3: g_next[i] = (2 * g[i] - tmp[i]) mod app_mod
        for (0..cur) |i| {
            const two_g = (out[i] * 2) % app_mod;
            out[i] = if (two_g >= tmp[i]) two_g - tmp[i] else two_g + app_mod - tmp[i];
        }
        for (cur..next_cur) |i| {
            out[i] = if (tmp[i] == 0) 0 else app_mod - tmp[i];
        }
        cur = next_cur;
    }
}

/// Polynomial binary exponentiation: base^exp mod (x^mod_deg, app_mod).
pub fn polyPowMod(
    alloc: std.mem.Allocator,
    ws: *Workspace,
    base_in: []const u64,
    exp_in: u32,
    mod_deg: usize,
    app_mod: u64,
    out: []u64,
) !void {
    const base = try alloc.alloc(u64, mod_deg);
    const prod = try alloc.alloc(u64, mod_deg * 2);
    @memset(base, 0);
    @memcpy(base[0..@min(base_in.len, mod_deg)], base_in[0..@min(base_in.len, mod_deg)]);

    @memset(out[0..mod_deg], 0);
    out[0] = 1;

    var e = exp_in;
    while (e > 0) {
        if ((e & 1) != 0) {
            @memset(prod, 0);
            mulModU64(ws, out[0..mod_deg], base, prod, app_mod);
            @memcpy(out[0..mod_deg], prod[0..mod_deg]);
        }
        e >>= 1;
        if (e > 0) {
            @memset(prod, 0);
            sqrModU64(ws, base, prod, app_mod);
            @memcpy(base, prod[0..mod_deg]);
        }
    }
}

/// Big-integer base-2^24 multiplication via 3-prime NTT + Garner CRT + carry propagation.
/// Verifies exact algebraic identity (B^N - 1)^2 == B^(2N) - 2*B^N + 1 with zero rounding drift.
pub fn verifyBigIntIdentity(alloc: std.mem.Allocator, ws: *Workspace, limbs: usize) !u64 {
    const base_bits: u6 = 24;
    const base: u64 = @as(u64, 1) << base_bits;
    const mask: u64 = base - 1;

    const a = try alloc.alloc(i64, limbs);
    for (0..limbs) |i| a[i] = @intCast(base - 1);

    const conv_len = limbs * 2 - 1;
    const exact = try alloc.alloc(i128, conv_len);
    mulExactI128(ws, a, a, exact);

    const out_limbs = try alloc.alloc(u64, limbs * 2);
    var carry: u128 = 0;
    for (0..conv_len) |i| {
        const cur: u128 = @as(u128, @intCast(exact[i])) + carry;
        out_limbs[i] = @intCast(cur & mask);
        carry = cur >> base_bits;
    }
    out_limbs[conv_len] = @intCast(carry);

    // Expected limbs for (B^N - 1)^2 = B^(2N) - 2*B^N + 1:
    // limb 0 = 1
    // limbs 1..N-1 = 0
    // limb N = B - 2
    // limbs N+1..2N-1 = B - 1
    if (out_limbs[0] != 1) return error.BigIntMismatch;
    for (1..limbs) |i| {
        if (out_limbs[i] != 0) return error.BigIntMismatch;
    }
    if (out_limbs[limbs] != base - 2) return error.BigIntMismatch;
    for (limbs + 1..limbs * 2) |i| {
        if (out_limbs[i] != base - 1) return error.BigIntMismatch;
    }

    var h: u64 = 14695981039346656037;
    for (out_limbs) |w| {
        h = (h ^ w) *% 1099511628211;
    }
    return h;
}
