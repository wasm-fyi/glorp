/// Goldilocks prime field F_p with p = 2^64 - 2^32 + 1.
pub const P: u64 = 0xFFFF_FFFF_0000_0001;
pub const EPSILON: u64 = 0xFFFF_FFFF; // 2^32 - 1
pub const ALPHA: u64 = 7;
pub const ALPHA_INV: u64 = 10540996611094048183; // 7^-1 mod (p - 1)

comptime {
    if ((@as(u128, ALPHA) * @as(u128, ALPHA_INV)) % (P - 1) != 1) {
        @compileError("ALPHA_INV mismatch");
    }
}

pub inline fn canon(a: u64) u64 {
    return if (a >= P) a - P else a;
}

pub inline fn add(a_in: u64, b_in: u64) u64 {
    const a = canon(a_in);
    const b = canon(b_in);
    const ov = @addWithOverflow(a, b);
    var sum = ov[0];
    if (ov[1] != 0) {
        sum +%= EPSILON;
    }
    return canon(sum);
}

pub inline fn sub(a_in: u64, b_in: u64) u64 {
    const a = canon(a_in);
    const b = canon(b_in);
    if (a >= b) return a - b;
    return P - (b - a);
}

pub inline fn mul(a_in: u64, b_in: u64) u64 {
    const x: u128 = @as(u128, a_in) * @as(u128, b_in);
    const x_lo: u64 = @truncate(x);
    const x_hi: u64 = @truncate(x >> 64);
    const x_mid: u64 = x_hi & EPSILON;
    const x_top: u64 = x_hi >> 32;

    const sub_ov = @subWithOverflow(x_lo, x_top);
    var t1 = sub_ov[0];
    if (sub_ov[1] != 0) {
        t1 -%= EPSILON;
    }
    t1 = canon(t1);
    const t2: u64 = x_mid * EPSILON;
    return add(t1, t2);
}

pub inline fn sq(a: u64) u64 {
    return mul(a, a);
}

pub fn pow(base_in: u64, exp_in: u64) u64 {
    var result: u64 = 1;
    var base = canon(base_in);
    var exp = exp_in;
    while (exp > 0) : (exp >>= 1) {
        if ((exp & 1) != 0) result = mul(result, base);
        base = sq(base);
    }
    return result;
}

/// Forward S-box x^7 in 4 multiplications.
pub inline fn sboxAlpha(x: u64) u64 {
    const x2 = sq(x);
    const x3 = mul(x2, x);
    const x4 = sq(x2);
    return mul(x4, x3);
}

/// Inverse S-box x^(1/7) mod p via binary exponentiation with 4-bit windowing.
pub fn sboxAlphaInv(x_in: u64) u64 {
    const x = canon(x_in);
    var table: [16]u64 = undefined;
    table[0] = 1;
    table[1] = x;
    var i: usize = 2;
    while (i < 16) : (i += 1) {
        table[i] = mul(table[i - 1], x);
    }

    var acc: u64 = 1;
    var shift: u6 = 60;
    while (true) {
        acc = sq(acc);
        acc = sq(acc);
        acc = sq(acc);
        acc = sq(acc);
        const nib: usize = @intCast((ALPHA_INV >> shift) & 0xF);
        if (nib != 0) acc = mul(acc, table[nib]);
        if (shift == 0) break;
        shift -= 4;
    }
    return acc;
}

pub fn inv(a_in: u64) u64 {
    return pow(a_in, P - 2);
}

/// Maps signed delta into Goldilocks field using explicit sign-extension.
pub inline fn fromSignedDelta(delta: i16) u64 {
    const ext: i64 = @as(i64, delta);
    if (ext >= 0) return @intCast(ext);
    const mag: u64 = @intCast(-ext);
    return P - mag;
}
