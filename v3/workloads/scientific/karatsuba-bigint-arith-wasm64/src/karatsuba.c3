module karatsuba;

import arena;
import bigint;

const uint KARATSUBA_CUTOFF = 16;

fn BigInt mul_schoolbook(BigInt a, BigInt b) {
    if (a.len == 0 || b.len == 0) return bigint::zero();
    uint out_len = a.len + b.len;
    uint* out = arena::alloc_limbs(out_len);
    for (uint i = 0; i < a.len; i++) {
        ulong ai = (ulong)a.limbs[i];
        ulong carry = 0;
        for (uint j = 0; j < b.len; j++) {
            ulong cur = (ulong)out[i + j] + ai * (ulong)b.limbs[j] + carry;
            out[i + j] = (uint)(cur & 0xFFFFFFFF);
            carry = cur >> 32;
        }
        out[i + b.len] += (uint)carry;
    }
    return bigint::normalize(out, out_len, a.sign * b.sign);
}

fn BigInt mul_karatsuba_abs(BigInt a, BigInt b) {
    if (a.len == 0 || b.len == 0) return bigint::zero();
    if (a.len < KARATSUBA_CUTOFF || b.len < KARATSUBA_CUTOFF) {
        return mul_schoolbook(a, b);
    }

    uint max_len = (a.len > b.len) ? a.len : b.len;
    uint m = max_len >> 1;

    usz mark = arena::save();

    BigInt a0 = bigint::slice_limbs(a, 0, m);
    BigInt a1 = bigint::slice_limbs(a, m, a.len);
    BigInt b0 = bigint::slice_limbs(b, 0, m);
    BigInt b1 = bigint::slice_limbs(b, m, b.len);

    a0.sign = (a0.len > 0) ? 1 : 0;
    a1.sign = (a1.len > 0) ? 1 : 0;
    b0.sign = (b0.len > 0) ? 1 : 0;
    b1.sign = (b1.len > 0) ? 1 : 0;

    BigInt z0 = mul_karatsuba_abs(a0, b0);
    BigInt z2 = mul_karatsuba_abs(a1, b1);

    BigInt sa = bigint::add_abs(a0, a1, 1);
    BigInt sb = bigint::add_abs(b0, b1, 1);
    BigInt z1_raw = mul_karatsuba_abs(sa, sb);

    BigInt z02 = bigint::add_abs(z0, z2, 1);
    BigInt z1 = bigint::sub_abs(z1_raw, z02, 1);

    // Combine: z2 * B^(2m) + z1 * B^m + z0 directly into pre-allocated buffer
    uint res_cap = a.len + b.len + 2;
    uint* acc = arena::alloc_limbs(res_cap);
    for (uint i = 0; i < z0.len; i++) acc[i] = z0.limbs[i];

    ulong carry = 0;
    for (uint i = 0; i < z1.len; i++) {
        uint idx = i + m;
        ulong sum = (ulong)acc[idx] + (ulong)z1.limbs[i] + carry;
        acc[idx] = (uint)(sum & 0xFFFFFFFF);
        carry = sum >> 32;
    }
    uint pos = m + z1.len;
    while (carry != 0) {
        ulong sum = (ulong)acc[pos] + carry;
        acc[pos] = (uint)(sum & 0xFFFFFFFF);
        carry = sum >> 32;
        pos++;
    }

    carry = 0;
    uint m2 = 2 * m;
    for (uint i = 0; i < z2.len; i++) {
        uint idx = i + m2;
        ulong sum = (ulong)acc[idx] + (ulong)z2.limbs[i] + carry;
        acc[idx] = (uint)(sum & 0xFFFFFFFF);
        carry = sum >> 32;
    }
    pos = m2 + z2.len;
    while (carry != 0) {
        ulong sum = (ulong)acc[pos] + carry;
        acc[pos] = (uint)(sum & 0xFFFFFFFF);
        carry = sum >> 32;
        pos++;
    }

    // Re-pack final result outside the scratch mark so intermediate memory is reclaimed!
    uint actual_len = res_cap;
    while (actual_len > 0 && acc[actual_len - 1] == 0) actual_len--;
    // Copy to temporary stack-free or save before restore? Wait: we must copy AFTER restore!
    // Wait: if we restore first, acc might be overwritten by next alloc, so copy to a fresh alloc after saving?
    // Even simpler: copy limbs to a small stack buffer if small, OR keep acc at `mark` by copying in place!
    // Actually: `acc` starts above `mark`. If we restore to `mark`, `g_arena[mark..]` still holds `acc` until overwritten!
    // Let's copy `acc` down to `mark` via arena::restore(mark) then arena::alloc_limbs(actual_len) and copy forwards (since dst <= src)!
    uint* tmp_src = acc;
    arena::restore(mark);
    if (actual_len == 0) return bigint::zero();
    uint* final_limbs = arena::alloc_raw_limbs(actual_len);
    for (uint i = 0; i < actual_len; i++) {
        final_limbs[i] = tmp_src[i];
    }
    return bigint::normalize(final_limbs, actual_len, 1);
}

fn BigInt mul(BigInt a, BigInt b) {
    if (a.len == 0 || b.len == 0) return bigint::zero();
    BigInt r = mul_karatsuba_abs(a, b);
    r.sign = a.sign * b.sign;
    return r;
}

fn BigInt sqr(BigInt a) {
    return mul(a, a);
}
