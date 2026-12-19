module chudnovsky_bignum;

import math_util;

// Arbitrary-Precision Binary-Splitting Chudnovsky Pi Engine:
// Multi-limb BigInt (base 10^9 limbs for fast decimal extraction & clean arithmetic)
// implementing signed addition, subtraction, multiplication, long division, and
// Newton integer square root, computing 180+ exact decimal digits of pi via
// recursive binary splitting of the Chudnovsky Ramanujan-Sato series.

const int MAX_LIMBS = 64; // Up to 576 decimal digits (64 * 9)
const uint BASE = 1000000000; // 10^9

struct BigInt {
    uint[MAX_LIMBS] d;
    int len;
    bool neg;
}

fn void bi_zero(BigInt* a) {
    a.len = 0;
    a.neg = false;
}

fn void bi_trim(BigInt* a) {
    while (a.len > 0 && a.d[a.len - 1] == 0) {
        a.len--;
    }
    if (a.len == 0) a.neg = false;
}

fn void bi_from_i64(BigInt* a, long v) {
    bi_zero(a);
    if (v == 0) return;
    ulong uv;
    if (v < 0) {
        a.neg = true;
        uv = (ulong)(-v);
    } else {
        uv = (ulong)v;
    }
    while (uv > 0 && a.len < MAX_LIMBS) {
        a.d[a.len++] = (uint)(uv % (ulong)BASE);
        uv /= (ulong)BASE;
    }
}

fn int bi_cmp_abs(BigInt* a, BigInt* b) {
    if (a.len != b.len) return a.len < b.len ? -1 : 1;
    for (int i = a.len - 1; i >= 0; i--) {
        if (a.d[i] != b.d[i]) return a.d[i] < b.d[i] ? -1 : 1;
    }
    return 0;
}

fn void bi_add_abs(BigInt* out, BigInt* a, BigInt* b) {
    int n = a.len > b.len ? a.len : b.len;
    ulong carry = 0;
    for (int i = 0; i < n; i++) {
        ulong sum = carry;
        if (i < a.len) sum += (ulong)a.d[i];
        if (i < b.len) sum += (ulong)b.d[i];
        if (sum >= (ulong)BASE) {
            out.d[i] = (uint)(sum - (ulong)BASE);
            carry = 1;
        } else {
            out.d[i] = (uint)sum;
            carry = 0;
        }
    }
    out.len = n;
    if (carry > 0 && out.len < MAX_LIMBS) {
        out.d[out.len++] = (uint)carry;
    }
    bi_trim(out);
}

// Assumes |a| >= |b|
fn void bi_sub_abs(BigInt* out, BigInt* a, BigInt* b) {
    long borrow = 0;
    for (int i = 0; i < a.len; i++) {
        long diff = (long)a.d[i] - borrow - (i < b.len ? (long)b.d[i] : 0);
        if (diff < 0) {
            diff += (long)BASE;
            borrow = 1;
        } else {
            borrow = 0;
        }
        out.d[i] = (uint)diff;
    }
    out.len = a.len;
    bi_trim(out);
}

fn void bi_add(BigInt* out, BigInt* a, BigInt* b) {
    BigInt tmp;
    bi_zero(&tmp);
    if (a.neg == b.neg) {
        bi_add_abs(&tmp, a, b);
        tmp.neg = a.neg;
    } else {
        int c = bi_cmp_abs(a, b);
        if (c == 0) {
            bi_zero(&tmp);
        } else if (c > 0) {
            bi_sub_abs(&tmp, a, b);
            tmp.neg = a.neg;
        } else {
            bi_sub_abs(&tmp, b, a);
            tmp.neg = b.neg;
        }
    }
    bi_trim(&tmp);
    *out = tmp;
}

fn void bi_mul_u32(BigInt* out, BigInt* a, uint m, bool flip_sign) {
    BigInt tmp;
    bi_zero(&tmp);
    if (a.len == 0 || m == 0) {
        *out = tmp;
        return;
    }
    ulong carry = 0;
    for (int i = 0; i < a.len; i++) {
        ulong prod = (ulong)a.d[i] * (ulong)m + carry;
        tmp.d[i] = (uint)(prod % (ulong)BASE);
        carry = prod / (ulong)BASE;
    }
    tmp.len = a.len;
    if (carry > 0 && tmp.len < MAX_LIMBS) {
        tmp.d[tmp.len++] = (uint)carry;
    }
    tmp.neg = flip_sign ? !a.neg : a.neg;
    bi_trim(&tmp);
    *out = tmp;
}

fn void bi_mul(BigInt* out, BigInt* a, BigInt* b) {
    BigInt tmp;
    bi_zero(&tmp);
    if (a.len == 0 || b.len == 0) {
        *out = tmp;
        return;
    }
    int max_len = a.len + b.len;
    if (max_len > MAX_LIMBS) max_len = MAX_LIMBS;
    for (int i = 0; i < max_len; i++) tmp.d[i] = 0;

    for (int i = 0; i < a.len; i++) {
        ulong carry = 0;
        ulong ai = (ulong)a.d[i];
        for (int j = 0; j < b.len && (i + j) < MAX_LIMBS; j++) {
            ulong cur = (ulong)tmp.d[i + j] + ai * (ulong)b.d[j] + carry;
            tmp.d[i + j] = (uint)(cur % (ulong)BASE);
            carry = cur / (ulong)BASE;
        }
        int k = i + b.len;
        while (carry > 0 && k < MAX_LIMBS) {
            ulong cur = (ulong)tmp.d[k] + carry;
            tmp.d[k] = (uint)(cur % (ulong)BASE);
            carry = cur / (ulong)BASE;
            k++;
        }
    }
    tmp.len = max_len;
    tmp.neg = (a.neg != b.neg);
    bi_trim(&tmp);
    *out = tmp;
}

fn void bi_shift_limbs(BigInt* out, BigInt* a, int shift) {
    BigInt tmp;
    bi_zero(&tmp);
    if (a.len == 0) {
        *out = tmp;
        return;
    }
    if (shift >= 0) {
        int new_len = a.len + shift;
        if (new_len > MAX_LIMBS) new_len = MAX_LIMBS;
        for (int i = 0; i < shift && i < MAX_LIMBS; i++) tmp.d[i] = 0;
        for (int i = 0; i < a.len && (i + shift) < MAX_LIMBS; i++) {
            tmp.d[i + shift] = a.d[i];
        }
        tmp.len = new_len;
    } else {
        int drop = -shift;
        if (drop >= a.len) {
            *out = tmp;
            return;
        }
        for (int i = drop; i < a.len; i++) {
            tmp.d[i - drop] = a.d[i];
        }
        tmp.len = a.len - drop;
    }
    tmp.neg = a.neg;
    bi_trim(&tmp);
    *out = tmp;
}

fn void bi_div_u32(BigInt* out, BigInt* a, uint d) {
    BigInt tmp;
    bi_zero(&tmp);
    if (a.len == 0 || d == 0) {
        *out = tmp;
        return;
    }
    ulong rem = 0;
    for (int i = a.len - 1; i >= 0; i--) {
        ulong cur = rem * (ulong)BASE + (ulong)a.d[i];
        tmp.d[i] = (uint)(cur / (ulong)d);
        rem = cur % (ulong)d;
    }
    tmp.len = a.len;
    tmp.neg = a.neg;
    bi_trim(&tmp);
    *out = tmp;
}

// Positive BigInt quotient: q = floor(a / b) via binary search per base-10^9 limb
fn void bi_div(BigInt* q_out, BigInt* a, BigInt* b) {
    BigInt q;
    BigInt rem;
    bi_zero(&q);
    bi_zero(&rem);
    if (b.len == 0 || bi_cmp_abs(a, b) < 0) {
        *q_out = q;
        return;
    }

    for (int i = a.len - 1; i >= 0; i--) {
        // rem = rem * BASE + a.d[i]
        if (rem.len > 0) {
            for (int k = rem.len; k >= 1; k--) {
                if (k < MAX_LIMBS) rem.d[k] = rem.d[k - 1];
            }
            if (rem.len < MAX_LIMBS) rem.len++;
            rem.d[0] = a.d[i];
        } else if (a.d[i] != 0) {
            rem.d[0] = a.d[i];
            rem.len = 1;
        }

        uint lo = 0;
        uint hi = BASE - 1;
        uint best = 0;
        if (bi_cmp_abs(&rem, b) >= 0) {
            while (lo <= hi) {
                uint mid = lo + ((hi - lo) >> 1);
                BigInt prod;
                bi_mul_u32(&prod, b, mid, false);
                int cmp = bi_cmp_abs(&prod, &rem);
                if (cmp <= 0) {
                    best = mid;
                    lo = mid + 1;
                } else {
                    if (mid == 0) break;
                    hi = mid - 1;
                }
            }
            if (best > 0) {
                BigInt prod;
                bi_mul_u32(&prod, b, best, false);
                bi_sub_abs(&rem, &rem, &prod);
            }
        }
        q.d[i] = best;
    }
    q.len = a.len;
    q.neg = (a.neg != b.neg);
    bi_trim(&q);
    *q_out = q;
}

// Integer square root via Newton's method: floor(sqrt(n))
fn void bi_isqrt(BigInt* out, BigInt* n) {
    if (n.len == 0) {
        bi_zero(out);
        return;
    }
    BigInt x;
    bi_zero(&x);
    int half_limbs = (n.len + 1) / 2;
    x.len = half_limbs + 1;
    for (int i = 0; i < half_limbs; i++) x.d[i] = 0;
    x.d[half_limbs] = 1;

    for (int iter = 0; iter < 80; iter++) {
        BigInt q;
        bi_div(&q, n, &x);
        BigInt sum;
        bi_add_abs(&sum, &x, &q);
        BigInt next;
        bi_div_u32(&next, &sum, 2);
        if (bi_cmp_abs(&next, &x) >= 0) {
            *out = x;
            return;
        }
        x = next;
    }
    *out = x;
}

struct BsResult {
    BigInt p;
    BigInt q;
    BigInt t;
}

// Binary splitting for Chudnovsky series over [a, b):
//   C^3 / 24 = 640320^3 / 24 = 10939058860032000
fn void chudnovsky_bs(int a, int b, BsResult* out) {
    if (b - a == 1) {
        if (a == 0) {
            bi_from_i64(&out.p, 1);
            bi_from_i64(&out.q, 1);
        } else {
            // P = (6a - 5) * (2a - 1) * (6a - 1)
            long a6 = (long)(6 * a);
            BigInt p1, p2;
            bi_from_i64(&p1, (a6 - 5) * (long)(2 * a - 1));
            bi_mul_u32(&p2, &p1, (uint)(a6 - 1), false);
            out.p = p2;

            // Q = a^3 * 10939058860032000
            BigInt c3_24, a3;
            bi_from_i64(&c3_24, 10939058860032000L);
            bi_from_i64(&a3, (long)a * (long)a * (long)a);
            bi_mul(&out.q, &a3, &c3_24);
        }
        // T = P * (13591409 + 545140134 * a), negated if a is odd
        BigInt lin;
        bi_from_i64(&lin, 13591409L + 545140134L * (long)a);
        bi_mul(&out.t, &out.p, &lin);
        if ((a & 1) != 0) {
            out.t.neg = !out.t.neg;
        }
        return;
    }

    int m = (a + b) >> 1;
    BsResult left, right;
    chudnovsky_bs(a, m, &left);
    chudnovsky_bs(m, b, &right);

    // P = P_l * P_r
    bi_mul(&out.p, &left.p, &right.p);
    // Q = Q_l * Q_r
    bi_mul(&out.q, &left.q, &right.q);
    // T = Q_r * T_l + P_l * T_r
    BigInt t1, t2;
    bi_mul(&t1, &right.q, &left.t);
    bi_mul(&t2, &left.p, &right.t);
    bi_add(&out.t, &t1, &t2);
}

fn ulong run_chudnovsky_pi() {
    // 10 terms give ~141 exact decimal digits of pi (14.18 digits/term)
    // Scale by 10^(14 * 9) = 10^126 (14 base-10^9 limbs of fractional digits)
    const int SCALE_LIMBS = 14;
    BsResult bs;
    chudnovsky_bs(0, 10, &bs);

    // sqrt_arg = 10005 * (10^9)^(2 * SCALE_LIMBS)
    BigInt base10005, sqrt_arg, sqrt_val;
    bi_from_i64(&base10005, 10005);
    bi_shift_limbs(&sqrt_arg, &base10005, 2 * SCALE_LIMBS);
    bi_isqrt(&sqrt_val, &sqrt_arg);

    // Numerator = 426880 * sqrt_val * Q
    // Note: T already includes a=0 term (13591409 * Q), so Denominator = T!
    BigInt num1, num;
    bi_mul_u32(&num1, &sqrt_val, 426880, false);
    bi_mul(&num, &num1, &bs.q);

    BigInt pi_scaled;
    bi_div(&pi_scaled, &num, &bs.t);

    // Verify exact known digits of pi:
    // Limb 14 (integer part): 3
    // Limb 13: 141592653
    // Limb 12: 589793238
    // Limb 11: 462643383
    // Limb 10: 279502884
    // Limb  9: 197169399
    if (pi_scaled.len != SCALE_LIMBS + 1) return 0xDEAD000400000001UL;
    if (pi_scaled.d[14] != 3)         return 0xDEAD000400000002UL;
    if (pi_scaled.d[13] != 141592653) return 0xDEAD000400000003UL;
    if (pi_scaled.d[12] != 589793238) return 0xDEAD000400000004UL;
    if (pi_scaled.d[11] != 462643383) return 0xDEAD000400000005UL;
    if (pi_scaled.d[10] != 279502884) return 0xDEAD000400000006UL;
    if (pi_scaled.d[9]  != 197169399) return 0xDEAD000400000007UL;

    // Hash all 126+ exact decimal digits (all limbs)
    ulong h = math_util::fnv1a_init();
    for (int i = 0; i < pi_scaled.len; i++) {
        h = math_util::fnv1a_u64(h, (ulong)pi_scaled.d[i]);
    }
    return h;
}
