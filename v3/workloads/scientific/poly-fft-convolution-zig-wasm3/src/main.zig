const std = @import("std");
const ntt = @import("ntt.zig");
const crt = @import("crt.zig");
const poly = @import("poly.zig");

// 4 MiB static arena reset every benchmark() call for strict purity & idempotency
var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn verifyBarrettAndSchoolbook(alloc: std.mem.Allocator, ws: *poly.Workspace) !u64 {
    if (!crt.verifyGarnerConstants()) return error.GarnerConstantsInvalid;

    // Cross-check Barrett mulMod against exact % across all 3 primes
    var rng: u64 = 0x5EEDBEEF12345678;
    for (ntt.PRIMES) |p| {
        for (0..512) |_| {
            const a = splitMix64(&rng) % p.mod;
            const b = splitMix64(&rng) % p.mod;
            const fast = p.mulMod(a, b);
            const exact = (a * b) % p.mod;
            if (fast != exact) return error.BarrettMismatch;
        }
    }

    // Exact signed i128 schoolbook vs 3-prime NTT+CRT cross-check on degree-384 polynomials
    const deg_n: usize = 384;
    const a = try alloc.alloc(i64, deg_n);
    const b = try alloc.alloc(i64, deg_n);
    const ntt_out = try alloc.alloc(i128, deg_n * 2 - 1);

    for (0..deg_n) |i| {
        const ra: i64 = @intCast(splitMix64(&rng) & 0x3FFF_FFFF);
        const rb: i64 = @intCast(splitMix64(&rng) & 0x3FFF_FFFF);
        a[i] = ra - 0x2000_0000;
        b[i] = rb - 0x2000_0000;
    }

    poly.mulExactI128(ws, a, b, ntt_out);

    var h: u64 = 14695981039346656037;
    for (0..deg_n * 2 - 1) |k| {
        var acc: i128 = 0;
        const i_start = if (k >= deg_n) k - deg_n + 1 else 0;
        const i_end = @min(k + 1, deg_n);
        for (i_start..i_end) |i| {
            acc += @as(i128, a[i]) * @as(i128, b[k - i]);
        }
        if (acc != ntt_out[k]) return error.ExactMulMismatch;
        const lo: u64 = @truncate(@as(u128, @bitCast(acc)));
        const hi: u64 = @truncate(@as(u128, @bitCast(acc)) >> 64);
        h = fnvMix(h, lo);
        h = fnvMix(h, hi);
    }
    return h;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    // Support up to 32768-point NTT (degree 16384 * degree 16384)
    var ws = poly.Workspace.init(alloc, 32768) catch return 0xDEAD0001;

    var h = verifyBarrettAndSchoolbook(alloc, &ws) catch return 0xDEAD0002;

    // 1. Exact BigInt identity check via 8192-point 3-prime NTT
    const h_big = poly.verifyBigIntIdentity(alloc, &ws, 4096) catch return 0xDEAD0003;
    h = fnvMix(h, h_big);

    // 2. Large-degree (16,384 x 16,384 -> 32,768-point NTT) exact signed polynomial multiply
    const large_n: usize = 16384;
    const pa = alloc.alloc(i64, large_n) catch return 0xDEAD0004;
    const pb = alloc.alloc(i64, large_n) catch return 0xDEAD0005;
    const pc = alloc.alloc(i128, large_n * 2 - 1) catch return 0xDEAD0006;

    var rng: u64 = 0xCAFEBABE98765432;
    for (0..large_n) |i| {
        const u = @as(i64, @intCast(splitMix64(&rng) & 0x0FFF_FFFF)) - 0x0800_0000;
        const v = @as(i64, @intCast(splitMix64(&rng) & 0x0FFF_FFFF)) - 0x0800_0000;
        pa[i] = u;
        pb[i] = v;
    }

    poly.mulExactI128(&ws, pa, pb, pc);

    // Verify exact evaluation check P_c(1) == P_a(1) * P_b(1) in i128!
    var sum_a: i128 = 0;
    var sum_b: i128 = 0;
    var sum_c: i128 = 0;
    for (pa) |v| sum_a += v;
    for (pb) |v| sum_b += v;
    for (pc, 0..) |v, idx| {
        sum_c += v;
        if ((idx & 7) == 0) {
            const bits: u128 = @bitCast(v);
            h = fnvMix(h, @truncate(bits));
            h = fnvMix(h, @truncate(bits >> 64));
        }
    }
    if (sum_c != sum_a * sum_b) return 0xDEAD0007;

    // 3. Formal power series Newton inversion mod (x^2048, 10^9+7) and verification f * f^-1 == 1
    const APP_MOD: u64 = 1_000_000_007;
    const inv_n: usize = 2048;
    const f_poly = alloc.alloc(u64, inv_n) catch return 0xDEAD0008;
    const g_poly = alloc.alloc(u64, inv_n) catch return 0xDEAD0009;
    const chk_poly = alloc.alloc(u64, inv_n * 2) catch return 0xDEAD000A;

    for (0..inv_n) |i| {
        f_poly[i] = splitMix64(&rng) % APP_MOD;
    }
    f_poly[0] = 73918231; // non-zero constant term

    poly.newtonInvMod(alloc, &ws, f_poly, inv_n, APP_MOD, g_poly) catch return 0xDEAD000B;
    poly.mulModU64(&ws, f_poly, g_poly, chk_poly[0..inv_n], APP_MOD);
    if (chk_poly[0] != 1) return 0xDEAD000C;
    for (1..inv_n) |i| {
        if (chk_poly[i] != 0) return 0xDEAD000D;
    }
    for (g_poly, 0..) |v, idx| {
        if ((idx & 3) == 0) h = fnvMix(h, v);
    }

    // 4. Polynomial binary exponentiation: base^19 mod (x^4096, 10^9+7)
    const pow_deg: usize = 4096;
    const base_p = alloc.alloc(u64, 64) catch return 0xDEAD000E;
    const pow_out = alloc.alloc(u64, pow_deg) catch return 0xDEAD000F;
    for (0..64) |i| {
        base_p[i] = splitMix64(&rng) % APP_MOD;
    }
    poly.polyPowMod(alloc, &ws, base_p, 19, pow_deg, APP_MOD, pow_out) catch return 0xDEAD0010;
    for (pow_out, 0..) |v, idx| {
        if ((idx & 3) == 0) h = fnvMix(h, v);
    }

    return h;
}
