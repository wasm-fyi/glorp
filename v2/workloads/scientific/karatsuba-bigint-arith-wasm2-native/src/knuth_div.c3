module knuth_div;

import arena;
import bigint;
import karatsuba;

struct DivResult {
    BigInt q;
    BigInt r;
}

fn uint clz32(uint x) {
    if (x == 0) return 32;
    uint n = 0;
    if ((x & 0xFFFF0000) == 0) { n += 16; x <<= 16; }
    if ((x & 0xFF000000) == 0) { n += 8;  x <<= 8;  }
    if ((x & 0xF0000000) == 0) { n += 4;  x <<= 4;  }
    if ((x & 0xC0000000) == 0) { n += 2;  x <<= 2;  }
    if ((x & 0x80000000) == 0) { n += 1; }
    return n;
}

fn DivResult divmod_u32(BigInt a, uint d) {
    DivResult res;
    if (a.len == 0) {
        res.q = bigint::zero();
        res.r = bigint::zero();
        return res;
    }
    uint* q_limbs = arena::alloc_limbs(a.len);
    ulong rem = 0;
    for (uint i = a.len; i > 0; i--) {
        uint idx = i - 1;
        ulong cur = (rem << 32) | (ulong)a.limbs[idx];
        q_limbs[idx] = (uint)(cur / (ulong)d);
        rem = cur % (ulong)d;
    }
    res.q = bigint::normalize(q_limbs, a.len, a.sign);
    res.r = (rem == 0) ? bigint::zero() : bigint::from_u64(rem);
    if (res.r.sign != 0) res.r.sign = a.sign;
    return res;
}

// Knuth Algorithm D (TAOCP Vol. 2, 4.3.1) for base B = 2^32
fn DivResult divmod(BigInt a, BigInt b) {
    DivResult res;
    int cmp = bigint::cmp_abs(a, b);
    if (cmp < 0) {
        res.q = bigint::zero();
        res.r = bigint::clone(a);
        return res;
    }
    if (cmp == 0) {
        res.q = bigint::from_u64(1);
        res.q.sign = a.sign * b.sign;
        res.r = bigint::zero();
        return res;
    }
    if (b.len == 1) {
        DivResult r1 = divmod_u32(a, b.limbs[0]);
        r1.q.sign = (r1.q.len == 0) ? 0 : (a.sign * b.sign);
        return r1;
    }

    uint n = b.len;
    uint m = a.len - n;
    uint s = clz32(b.limbs[n - 1]);

    usz mark = arena::save();
    BigInt u_norm = bigint::shl_bits(a, s);
    BigInt v_norm = bigint::shl_bits(b, s);

    // Ensure u has m + n + 1 limbs
    uint u_len = m + n + 1;
    uint* u = arena::alloc_limbs(u_len);
    for (uint i = 0; i < u_norm.len && i < u_len; i++) {
        u[i] = u_norm.limbs[i];
    }
    uint* v = v_norm.limbs;
    uint* q_buf = arena::alloc_limbs(m + 1);

    const ulong BASE = 0x100000000UL;
    uint vn1 = v[n - 1];
    uint vn2 = v[n - 2];

    for (uint jj = m + 1; jj > 0; jj--) {
        uint j = jj - 1;
        ulong num = ((ulong)u[j + n] << 32) | (ulong)u[j + n - 1];
        ulong qhat = num / (ulong)vn1;
        ulong rhat = num % (ulong)vn1;

        while (qhat >= BASE || (qhat * (ulong)vn2 > ((rhat << 32) | (ulong)u[j + n - 2]))) {
            qhat--;
            rhat += (ulong)vn1;
            if (rhat >= BASE) break;
        }

        // D4: Multiply and subtract
        long k = 0;
        for (uint i = 0; i < n; i++) {
            ulong p = qhat * (ulong)v[i];
            long t = (long)u[j + i] - k - (long)(p & 0xFFFFFFFFUL);
            u[j + i] = (uint)(t & 0xFFFFFFFFL);
            k = (long)(p >> 32) - (t >> 32);
        }
        long t_top = (long)u[j + n] - k;
        u[j + n] = (uint)(t_top & 0xFFFFFFFFL);

        q_buf[j] = (uint)qhat;
        if (t_top < 0) {
            // D6: Add back
            q_buf[j]--;
            ulong carry = 0;
            for (uint i = 0; i < n; i++) {
                ulong sum = (ulong)u[j + i] + (ulong)v[i] + carry;
                u[j + i] = (uint)(sum & 0xFFFFFFFFUL);
                carry = sum >> 32;
            }
            u[j + n] = (uint)((ulong)u[j + n] + carry);
        }
    }

    // Extract remainder from u[0..n-1] and unnormalize by s bits
    BigInt rem_shifted = bigint::normalize(u, n, 1);
    BigInt rem_unnorm = bigint::shr_bits(rem_shifted, s);
    uint q_len = m + 1;
    while (q_len > 0 && q_buf[q_len - 1] == 0) q_len--;

    // Pack out of scratch arena
    uint r_len = rem_unnorm.len;
    uint* tmp_q = q_buf;
    uint* tmp_r = rem_unnorm.limbs;

    // Copy to stack-safe temp or copy after restore? Wait: rem_unnorm might sit before q_buf!
    // Copy both q and r into a fresh block at the top first, then restore & copy down!
    uint* packed = arena::alloc_raw_limbs(q_len + r_len + 1);
    for (uint i = 0; i < q_len; i++) packed[i] = tmp_q[i];
    for (uint i = 0; i < r_len; i++) packed[q_len + i] = tmp_r[i];

    arena::restore(mark);
    uint* q_final = (q_len > 0) ? arena::alloc_raw_limbs(q_len) : null;
    for (uint i = 0; i < q_len; i++) q_final[i] = packed[i];
    uint* r_final = (r_len > 0) ? arena::alloc_raw_limbs(r_len) : null;
    for (uint i = 0; i < r_len; i++) r_final[i] = packed[q_len + i];

    res.q = bigint::normalize(q_final, q_len, a.sign * b.sign);
    res.r = bigint::normalize(r_final, r_len, a.sign);
    return res;
}

fn BigInt mod(BigInt a, BigInt m) {
    DivResult dr = divmod(a, m);
    return dr.r;
}

fn BigInt powmod(BigInt base, BigInt exp, BigInt modulus) {
    BigInt acc = bigint::from_u64(1);
    BigInt cur = mod(base, modulus);
    for (uint i = 0; i < exp.len; i++) {
        uint w = exp.limbs[i];
        uint bits = (i + 1 < exp.len) ? 32 : (32 - clz32(w));
        for (uint b = 0; b < bits; b++) {
            if (((w >> b) & 1) != 0) {
                acc = mod(karatsuba::mul(acc, cur), modulus);
            }
            cur = mod(karatsuba::sqr(cur), modulus);
        }
    }
    return acc;
}
