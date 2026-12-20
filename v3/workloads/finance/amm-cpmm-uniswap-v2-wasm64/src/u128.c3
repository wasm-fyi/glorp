module u128;

struct Uint128 {
    ulong lo;
    ulong hi;
}

fn void set_u64(Uint128* out, ulong v) {
    out.lo = v;
    out.hi = 0;
}

fn bool is_zero(Uint128* a) {
    return (a.lo | a.hi) == 0;
}

fn int cmp(Uint128* a, Uint128* b) {
    if (a.hi < b.hi) return -1;
    if (a.hi > b.hi) return 1;
    if (a.lo < b.lo) return -1;
    if (a.lo > b.lo) return 1;
    return 0;
}

fn void add(Uint128* out, Uint128* a, Uint128* b) {
    ulong lo = a.lo + b.lo;
    ulong carry = lo < a.lo ? 1 : 0;
    ulong hi = a.hi + b.hi + carry;
    out.lo = lo;
    out.hi = hi;
}

fn void sub(Uint128* out, Uint128* a, Uint128* b) {
    ulong borrow = a.lo < b.lo ? 1 : 0;
    ulong lo = a.lo - b.lo;
    ulong hi = a.hi - b.hi - borrow;
    out.lo = lo;
    out.hi = hi;
}

fn void shl1(Uint128* out, Uint128* a) {
    ulong nhi = (a.hi << 1) | (a.lo >> 63);
    ulong nlo = a.lo << 1;
    out.lo = nlo;
    out.hi = nhi;
}

fn void shr1(Uint128* out, Uint128* a) {
    ulong nlo = (a.lo >> 1) | (a.hi << 63);
    ulong nhi = a.hi >> 1;
    out.lo = nlo;
    out.hi = nhi;
}

fn void mul64(Uint128* out, ulong a, ulong b) {
    ulong a0 = a & 0xFFFFFFFF;
    ulong a1 = a >> 32;
    ulong b0 = b & 0xFFFFFFFF;
    ulong b1 = b >> 32;

    ulong p00 = a0 * b0;
    ulong p01 = a0 * b1;
    ulong p10 = a1 * b0;
    ulong p11 = a1 * b1;

    ulong mid = (p00 >> 32) + (p01 & 0xFFFFFFFF) + (p10 & 0xFFFFFFFF);
    out.lo = (p00 & 0xFFFFFFFF) | (mid << 32);
    out.hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

fn void mul_u64(Uint128* out, Uint128* a, ulong b) {
    Uint128 p_lo, p_hi;
    mul64(&p_lo, a.lo, b);
    mul64(&p_hi, a.hi, b);
    out.lo = p_lo.lo;
    out.hi = p_lo.hi + p_hi.lo;
}

fn void div(Uint128* out, Uint128* num, Uint128* den) {
    set_u64(out, 0);
    if (is_zero(den) || cmp(num, den) < 0) return;

    Uint128 rem;
    set_u64(&rem, 0);

    for (int bit = 127; bit >= 0; bit--) {
        shl1(&rem, &rem);
        ulong b = bit >= 64 ? ((num.hi >> (bit - 64)) & 1) : ((num.lo >> bit) & 1);
        rem.lo |= b;
        if (cmp(&rem, den) >= 0) {
            sub(&rem, &rem, den);
            if (bit >= 64) {
                out.hi |= ((ulong)1 << (bit - 64));
            } else {
                out.lo |= ((ulong)1 << bit);
            }
        }
    }
}

/* Compute floor(a * b / den) using 256-bit intermediate (4 x 64-bit limbs) */
fn void mul_div(Uint128* out, Uint128* a, Uint128* b, Uint128* den) {
    set_u64(out, 0);
    if (is_zero(den)) return;

    Uint128 p00, p01, p10, p11;
    mul64(&p00, a.lo, b.lo);
    mul64(&p01, a.lo, b.hi);
    mul64(&p10, a.hi, b.lo);
    mul64(&p11, a.hi, b.hi);

    ulong[4] w = { p00.lo, 0, 0, 0 };
    ulong c = p00.hi;

    Uint128 t1 = { p01.lo, 0 };
    Uint128 t2 = { p10.lo, 0 };
    Uint128 tc = { c, 0 };
    Uint128 s1;
    add(&s1, &t1, &t2);
    add(&s1, &s1, &tc);
    w[1] = s1.lo;
    c = s1.hi;

    Uint128 u1 = { p01.hi, 0 };
    Uint128 u2 = { p10.hi, 0 };
    Uint128 u3 = { p11.lo, 0 };
    Uint128 uc = { c, 0 };
    Uint128 s2;
    add(&s2, &u1, &u2);
    add(&s2, &s2, &u3);
    add(&s2, &s2, &uc);
    w[2] = s2.lo;
    w[3] = p11.hi + s2.hi;

    Uint128 rem;
    set_u64(&rem, 0);

    for (int bit = 255; bit >= 0; bit--) {
        bool rem_top = (rem.hi >> 63) != 0;
        shl1(&rem, &rem);
        ulong limb = w[bit / 64];
        rem.lo |= (limb >> (bit % 64)) & 1;
        if (rem_top || cmp(&rem, den) >= 0) {
            sub(&rem, &rem, den);
            if (bit < 128) {
                if (bit >= 64) {
                    out.hi |= ((ulong)1 << (bit - 64));
                } else {
                    out.lo |= ((ulong)1 << bit);
                }
            }
        }
    }
}

/* Integer square root of Uint128 */
fn void sqrt_u128(Uint128* out, Uint128* x) {
    if (is_zero(x)) {
        set_u64(out, 0);
        return;
    }
    Uint128 three = { 3, 0 };
    if (cmp(x, &three) <= 0) {
        set_u64(out, 1);
        return;
    }

    Uint128 z = *x;
    Uint128 one = { 1, 0 };
    Uint128 y, q;
    shr1(&y, x);
    add(&y, &y, &one);
    while (cmp(&y, &z) < 0) {
        z = y;
        div(&q, x, &y);
        add(&y, &q, &y);
        shr1(&y, &y);
    }
    *out = z;
}
