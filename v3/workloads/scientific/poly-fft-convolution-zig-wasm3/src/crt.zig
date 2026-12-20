const std = @import("std");
const ntt = @import("ntt.zig");

const P1 = ntt.P1;
const P2 = ntt.P2;
const P3 = ntt.P3;

// Precomputed Garner inverses:
// INV_P1_MOD_P2 = P1^-1 mod P2
// INV_P1P2_MOD_P3 = (P1 * P2)^-1 mod P3
const INV_P1_MOD_P2: u64 = 669690699;
const INV_P1P2_MOD_P3: u64 = 354521948;

pub const M_TOTAL: u128 = @as(u128, P1.mod) * @as(u128, P2.mod) * @as(u128, P3.mod);
pub const M_HALF: u128 = M_TOTAL >> 1;
const P1_U128: u128 = P1.mod;
const P1P2_U128: u128 = @as(u128, P1.mod) * @as(u128, P2.mod);

pub fn verifyGarnerConstants() bool {
    if (P2.mulMod(P1.mod % P2.mod, INV_P1_MOD_P2) != 1) return false;
    const p1p2_mod_p3 = P3.mulMod(P1.mod % P3.mod, P2.mod % P3.mod);
    if (P3.mulMod(p1p2_mod_p3, INV_P1P2_MOD_P3) != 1) return false;
    return true;
}

/// Reconstruct exact unsigned integer x in [0, P1*P2*P3) from residues (r1, r2, r3).
pub inline fn reconstructU128(r1: u64, r2: u64, r3: u64) u128 {
    // t1 = r1
    const t1 = r1;
    // t2 = ((r2 - t1 mod P2) * P1^-1) mod P2
    const t1_p2 = t1 % P2.mod;
    const diff2 = if (r2 >= t1_p2) r2 - t1_p2 else r2 + P2.mod - t1_p2;
    const t2 = P2.mulMod(diff2, INV_P1_MOD_P2);

    // cur_p3 = (t1 + t2 * P1) mod P3
    const t1_p3 = t1 % P3.mod;
    const t2_p3 = P3.mulMod(t2 % P3.mod, P1.mod % P3.mod);
    var cur_p3 = t1_p3 + t2_p3;
    if (cur_p3 >= P3.mod) cur_p3 -= P3.mod;

    const diff3 = if (r3 >= cur_p3) r3 - cur_p3 else r3 + P3.mod - cur_p3;
    const t3 = P3.mulMod(diff3, INV_P1P2_MOD_P3);

    return @as(u128, t1) + @as(u128, t2) * P1_U128 + @as(u128, t3) * P1P2_U128;
}

/// Reconstruct exact signed integer in (-M_TOTAL/2, M_TOTAL/2] from (r1, r2, r3).
pub inline fn reconstructI128(r1: u64, r2: u64, r3: u64) i128 {
    const u = reconstructU128(r1, r2, r3);
    if (u > M_HALF) {
        const neg: u128 = M_TOTAL - u;
        return -@as(i128, @intCast(neg));
    }
    return @as(i128, @intCast(u));
}

/// Reconstruct coefficient modulo an arbitrary modulus `app_mod` (< 2^31 or general u64)
/// directly via Garner's mixed-radix form without overflow.
pub inline fn reconstructModU64(r1: u64, r2: u64, r3: u64, app_mod: u64) u64 {
    const t1 = r1;
    const t1_p2 = t1 % P2.mod;
    const diff2 = if (r2 >= t1_p2) r2 - t1_p2 else r2 + P2.mod - t1_p2;
    const t2 = P2.mulMod(diff2, INV_P1_MOD_P2);

    const t1_p3 = t1 % P3.mod;
    const t2_p3 = P3.mulMod(t2 % P3.mod, P1.mod % P3.mod);
    var cur_p3 = t1_p3 + t2_p3;
    if (cur_p3 >= P3.mod) cur_p3 -= P3.mod;

    const diff3 = if (r3 >= cur_p3) r3 - cur_p3 else r3 + P3.mod - cur_p3;
    const t3 = P3.mulMod(diff3, INV_P1P2_MOD_P3);

    const p1_m = P1.mod % app_mod;
    const p1p2_m = (@as(u128, P1.mod) * @as(u128, P2.mod)) % @as(u128, app_mod);
    const val = (@as(u128, t1 % app_mod) +
        @as(u128, t2 % app_mod) * @as(u128, p1_m) +
        @as(u128, t3 % app_mod) * p1p2_m) % @as(u128, app_mod);
    return @intCast(val);
}

/// Reconstruct signed value modulo 2^64 (wrapping exact arithmetic in Z / 2^64 Z).
pub inline fn reconstructWrapU64(r1: u64, r2: u64, r3: u64) u64 {
    const s = reconstructI128(r1, r2, r3);
    const bits: u128 = @bitCast(s);
    return @truncate(bits);
}
