module bigint;

import arena;

struct BigInt {
    uint* limbs;
    uint len;
    int sign;
}

fn BigInt zero() {
    BigInt r;
    r.limbs = null;
    r.len = 0;
    r.sign = 0;
    return r;
}

fn BigInt normalize(uint* limbs, uint len, int sign) {
    while (len > 0 && limbs[len - 1] == 0) {
        len--;
    }
    BigInt r;
    r.limbs = limbs;
    r.len = len;
    r.sign = (len == 0) ? 0 : sign;
    return r;
}

fn BigInt from_u64(ulong v) {
    if (v == 0) return zero();
    uint* p = arena::alloc_limbs(2);
    p[0] = (uint)(v & 0xFFFFFFFF);
    uint hi = (uint)(v >> 32);
    p[1] = hi;
    return normalize(p, hi != 0 ? 2 : 1, 1);
}

fn BigInt clone(BigInt a) {
    if (a.len == 0) return zero();
    uint* p = arena::alloc_limbs(a.len);
    for (uint i = 0; i < a.len; i++) p[i] = a.limbs[i];
    BigInt r;
    r.limbs = p;
    r.len = a.len;
    r.sign = a.sign;
    return r;
}

fn BigInt neg(BigInt a) {
    BigInt r = a;
    r.sign = -a.sign;
    return r;
}

fn int cmp_abs(BigInt a, BigInt b) {
    if (a.len != b.len) {
        return a.len > b.len ? 1 : -1;
    }
    for (uint i = a.len; i > 0; i--) {
        uint idx = i - 1;
        if (a.limbs[idx] != b.limbs[idx]) {
            return a.limbs[idx] > b.limbs[idx] ? 1 : -1;
        }
    }
    return 0;
}

fn int cmp(BigInt a, BigInt b) {
    if (a.sign != b.sign) {
        return a.sign > b.sign ? 1 : -1;
    }
    if (a.sign == 0) return 0;
    return a.sign * cmp_abs(a, b);
}

fn BigInt add_abs(BigInt a, BigInt b, int sign) {
    uint max_len = (a.len > b.len ? a.len : b.len) + 1;
    uint* out = arena::alloc_limbs(max_len);
    ulong carry = 0;
    uint i = 0;
    while (i < a.len || i < b.len) {
        ulong va = (i < a.len) ? (ulong)a.limbs[i] : 0;
        ulong vb = (i < b.len) ? (ulong)b.limbs[i] : 0;
        ulong sum = va + vb + carry;
        out[i] = (uint)(sum & 0xFFFFFFFF);
        carry = sum >> 32;
        i++;
    }
    out[i] = (uint)carry;
    return normalize(out, max_len, sign);
}

// Assumes |a| >= |b|
fn BigInt sub_abs(BigInt a, BigInt b, int sign) {
    if (a.len == 0) return zero();
    uint* out = arena::alloc_limbs(a.len);
    long borrow = 0;
    for (uint i = 0; i < a.len; i++) {
        long va = (long)a.limbs[i];
        long vb = (i < b.len) ? (long)b.limbs[i] : 0;
        long diff = va - vb - borrow;
        if (diff < 0) {
            diff += (long)1 << 32;
            borrow = 1;
        } else {
            borrow = 0;
        }
        out[i] = (uint)diff;
    }
    return normalize(out, a.len, sign);
}

fn BigInt add(BigInt a, BigInt b) {
    if (a.sign == 0) return clone(b);
    if (b.sign == 0) return clone(a);
    if (a.sign == b.sign) return add_abs(a, b, a.sign);
    int c = cmp_abs(a, b);
    if (c == 0) return zero();
    if (c > 0) return sub_abs(a, b, a.sign);
    return sub_abs(b, a, b.sign);
}

fn BigInt sub(BigInt a, BigInt b) {
    BigInt nb = neg(b);
    return add(a, nb);
}

fn BigInt shl_limbs(BigInt a, uint k) {
    if (a.len == 0) return zero();
    if (k == 0) return clone(a);
    uint nlen = a.len + k;
    uint* out = arena::alloc_limbs(nlen);
    for (uint i = 0; i < k; i++) out[i] = 0;
    for (uint i = 0; i < a.len; i++) out[i + k] = a.limbs[i];
    return normalize(out, nlen, a.sign);
}

fn BigInt slice_limbs(BigInt a, uint lo, uint hi) {
    if (lo >= a.len || lo >= hi) return zero();
    uint end = (hi < a.len) ? hi : a.len;
    uint count = end - lo;
    return normalize(a.limbs + lo, count, a.sign);
}

fn BigInt mul_u32(BigInt a, uint m) {
    if (a.len == 0 || m == 0) return zero();
    uint* out = arena::alloc_limbs(a.len + 1);
    ulong carry = 0;
    for (uint i = 0; i < a.len; i++) {
        ulong p = (ulong)a.limbs[i] * (ulong)m + carry;
        out[i] = (uint)(p & 0xFFFFFFFF);
        carry = p >> 32;
    }
    out[a.len] = (uint)carry;
    return normalize(out, a.len + 1, a.sign);
}

fn BigInt shl_bits(BigInt a, uint bits) {
    if (a.len == 0 || bits == 0) return clone(a);
    uint word_shift = bits >> 5;
    uint bit_shift = bits & 31;
    uint nlen = a.len + word_shift + 1;
    uint* out = arena::alloc_limbs(nlen);
    if (bit_shift == 0) {
        for (uint i = 0; i < a.len; i++) out[i + word_shift] = a.limbs[i];
    } else {
        uint inv = 32 - bit_shift;
        ulong carry = 0;
        for (uint i = 0; i < a.len; i++) {
            uint v = a.limbs[i];
            out[i + word_shift] = (v << bit_shift) | (uint)carry;
            carry = (ulong)(v >> inv);
        }
        out[a.len + word_shift] = (uint)carry;
    }
    return normalize(out, nlen, a.sign);
}

fn BigInt shr_bits(BigInt a, uint bits) {
    if (a.len == 0) return zero();
    uint word_shift = bits >> 5;
    if (word_shift >= a.len) return zero();
    uint bit_shift = bits & 31;
    uint nlen = a.len - word_shift;
    uint* out = arena::alloc_limbs(nlen);
    if (bit_shift == 0) {
        for (uint i = 0; i < nlen; i++) out[i] = a.limbs[i + word_shift];
    } else {
        uint inv = 32 - bit_shift;
        for (uint i = 0; i < nlen; i++) {
            uint lo = a.limbs[i + word_shift] >> bit_shift;
            uint hi = (i + word_shift + 1 < a.len) ? (a.limbs[i + word_shift + 1] << inv) : 0;
            out[i] = lo | hi;
        }
    }
    return normalize(out, nlen, a.sign);
}

fn ulong hash_bigint(ulong h, BigInt a) {
    const ulong PRIME = 1099511628211;
    h ^= (ulong)(uint)a.sign;
    h *= PRIME;
    h ^= (ulong)a.len;
    h *= PRIME;
    for (uint i = 0; i < a.len; i++) {
        uint v = a.limbs[i];
        for (uint s = 0; s < 32; s += 8) {
            h ^= (ulong)((v >> s) & 0xFF);
            h *= PRIME;
        }
    }
    return h;
}
