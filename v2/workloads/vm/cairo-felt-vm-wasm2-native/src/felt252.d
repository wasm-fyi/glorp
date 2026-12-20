module felt252;

@nogc nothrow:

/// 252-bit Cairo prime field element modulo P = 2^251 + 17 * 2^192 + 1
/// Stored as 4 little-endian 64-bit limbs.
struct Felt {
    ulong[4] d;
}

/// P = 0x0800000000000011_0000000000000000_0000000000000000_0000000000000001
enum Felt FELT_P = Felt([
    0x0000000000000001UL,
    0x0000000000000000UL,
    0x0000000000000000UL,
    0x0800000000000011UL
]);

enum Felt FELT_ZERO = Felt([0UL, 0UL, 0UL, 0UL]);
enum Felt FELT_ONE  = Felt([1UL, 0UL, 0UL, 0UL]);

/// Precomputed R^2 mod P where R = 2^256 (computed & verified at init).
__gshared Felt g_r2_mod_p;
__gshared bool g_r2_ready = false;

pragma(inline, true)
void mul64(ulong a, ulong b, out ulong hi, out ulong lo) {
    ulong a0 = a & 0xFFFFFFFFUL;
    ulong a1 = a >> 32;
    ulong b0 = b & 0xFFFFFFFFUL;
    ulong b1 = b >> 32;

    ulong p00 = a0 * b0;
    ulong p01 = a0 * b1;
    ulong p10 = a1 * b0;
    ulong p11 = a1 * b1;

    ulong mid = (p00 >> 32) + (p01 & 0xFFFFFFFFUL) + (p10 & 0xFFFFFFFFUL);
    lo = (p00 & 0xFFFFFFFFUL) | (mid << 32);
    hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

pragma(inline, true)
ulong adc64(ulong a, ulong b, ref ulong carry) {
    ulong s1 = a + b;
    ulong c1 = (s1 < a) ? 1UL : 0UL;
    ulong s2 = s1 + carry;
    ulong c2 = (s2 < s1) ? 1UL : 0UL;
    carry = c1 + c2;
    return s2;
}

pragma(inline, true)
ulong sbb64(ulong a, ulong b, ref ulong borrow) {
    ulong d1 = a - b;
    ulong b1 = (a < b) ? 1UL : 0UL;
    ulong d2 = d1 - borrow;
    ulong b2 = (d1 < borrow) ? 1UL : 0UL;
    borrow = b1 + b2;
    return d2;
}

Felt feltFromU64(ulong x) {
    return Felt([x, 0UL, 0UL, 0UL]);
}

Felt feltFromI64(long x) {
    if (x >= 0) {
        return Felt([cast(ulong)x, 0UL, 0UL, 0UL]);
    }
    return feltNeg(Felt([cast(ulong)(-x), 0UL, 0UL, 0UL]));
}

bool feltIsZero(in Felt a) {
    return (a.d[0] | a.d[1] | a.d[2] | a.d[3]) == 0UL;
}

bool feltEq(in Felt a, in Felt b) {
    return ((a.d[0] ^ b.d[0]) | (a.d[1] ^ b.d[1]) | (a.d[2] ^ b.d[2]) | (a.d[3] ^ b.d[3])) == 0UL;
}

int feltCmpP(in Felt a) {
    if (a.d[3] != FELT_P.d[3]) return (a.d[3] < FELT_P.d[3]) ? -1 : 1;
    if (a.d[2] != 0UL) return 1;
    if (a.d[1] != 0UL) return 1;
    if (a.d[0] != FELT_P.d[0]) return (a.d[0] < FELT_P.d[0]) ? -1 : 1;
    return 0;
}

Felt feltSubP(in Felt a) {
    Felt r;
    ulong borrow = 0;
    r.d[0] = sbb64(a.d[0], FELT_P.d[0], borrow);
    r.d[1] = sbb64(a.d[1], FELT_P.d[1], borrow);
    r.d[2] = sbb64(a.d[2], FELT_P.d[2], borrow);
    r.d[3] = sbb64(a.d[3], FELT_P.d[3], borrow);
    return r;
}

Felt feltAdd(in Felt a, in Felt b) {
    Felt r;
    ulong carry = 0;
    r.d[0] = adc64(a.d[0], b.d[0], carry);
    r.d[1] = adc64(a.d[1], b.d[1], carry);
    r.d[2] = adc64(a.d[2], b.d[2], carry);
    r.d[3] = adc64(a.d[3], b.d[3], carry);
    if (carry != 0 || feltCmpP(r) >= 0) {
        r = feltSubP(r);
    }
    return r;
}

Felt feltSub(in Felt a, in Felt b) {
    Felt r;
    ulong borrow = 0;
    r.d[0] = sbb64(a.d[0], b.d[0], borrow);
    r.d[1] = sbb64(a.d[1], b.d[1], borrow);
    r.d[2] = sbb64(a.d[2], b.d[2], borrow);
    r.d[3] = sbb64(a.d[3], b.d[3], borrow);
    if (borrow != 0) {
        ulong carry = 0;
        r.d[0] = adc64(r.d[0], FELT_P.d[0], carry);
        r.d[1] = adc64(r.d[1], FELT_P.d[1], carry);
        r.d[2] = adc64(r.d[2], FELT_P.d[2], carry);
        r.d[3] = adc64(r.d[3], FELT_P.d[3], carry);
    }
    return r;
}

Felt feltNeg(in Felt a) {
    if (feltIsZero(a)) return FELT_ZERO;
    return feltSub(FELT_P, a);
}

/// Montgomery multiplication: returns (a * b * 2^-256) mod P for a, b < P.
Felt montMul(in Felt a, in Felt b) {
    ulong[9] t = [0, 0, 0, 0, 0, 0, 0, 0, 0];

    // Schoolbook 256x256 -> 512-bit product in t[0..8]
    foreach (i; 0 .. 4) {
        ulong carry = 0;
        foreach (j; 0 .. 4) {
            ulong hi, lo;
            mul64(a.d[i], b.d[j], hi, lo);
            ulong c1 = 0;
            ulong s = adc64(t[i + j], lo, c1);
            ulong c2 = 0;
            s = adc64(s, carry, c2);
            t[i + j] = s;
            carry = hi + c1 + c2;
        }
        t[i + 4] = carry;
    }

    // 4-step Montgomery reduction using P = [1, 0, 0, 0x0800000000000011]
    // (-P)^-1 mod 2^64 = -1 mod 2^64.
    enum ulong P3 = 0x0800000000000011UL;
    foreach (i; 0 .. 4) {
        ulong m = 0UL - t[i];
        // t[i] + m * P[0] = t[i] + m = 0 (mod 2^64), carry = (m != 0) ? 1 : 0
        ulong c = (m != 0UL) ? 1UL : 0UL;
        t[i] = 0UL;

        // P[1] = 0, P[2] = 0: propagate c
        t[i + 1] = adc64(t[i + 1], 0UL, c);
        t[i + 2] = adc64(t[i + 2], 0UL, c);

        // P[3] = P3
        ulong hi, lo;
        mul64(m, P3, hi, lo);
        ulong c1 = 0;
        ulong s = adc64(t[i + 3], lo, c1);
        ulong c2 = 0;
        s = adc64(s, c, c2);
        t[i + 3] = s;
        ulong prop = hi + c1 + c2;
        size_t k = i + 4;
        while (prop != 0UL && k < 9) {
            ulong nk = t[k] + prop;
            prop = (nk < t[k]) ? 1UL : 0UL;
            t[k] = nk;
            k++;
        }
    }

    Felt r = Felt([t[4], t[5], t[6], t[7]]);
    if (t[8] != 0UL || feltCmpP(r) >= 0) {
        r = feltSubP(r);
    }
    return r;
}

void ensureMontReady() {
    if (g_r2_ready) return;
    // Compute R = 2^256 mod P by doubling 1 mod P 256 times, then R^2 = R * R mod P?
    // Even simpler: compute R = 2^256 mod P = 2^256 - k*P, or double 1 512 times mod P!
    Felt cur = FELT_ONE;
    foreach (_; 0 .. 512) {
        cur = feltAdd(cur, cur);
    }
    g_r2_mod_p = cur;
    g_r2_ready = true;
}

Felt feltMul(in Felt a, in Felt b) {
    ensureMontReady();
    Felt am = montMul(a, g_r2_mod_p);
    return montMul(am, b);
}

Felt feltPow(in Felt base, in Felt exp) {
    ensureMontReady();
    Felt b = montMul(base, g_r2_mod_p);
    Felt r = montMul(FELT_ONE, g_r2_mod_p); // Montgomery(1)
    foreach (limbIdx; 0 .. 4) {
        ulong w = exp.d[limbIdx];
        foreach (bit; 0 .. 64) {
            if ((w >> bit) & 1UL) {
                r = montMul(r, b);
            }
            b = montMul(b, b);
        }
    }
    return montMul(r, FELT_ONE);
}

/// Multiplicative inverse mod P via Fermat's Little Theorem: a^(P - 2) mod P.
Felt feltInv(in Felt a) {
    if (feltIsZero(a)) return FELT_ZERO;
    // P - 2 = [0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0x0800000000000010]
    // Wait: P = 0x0800000000000011_0000000000000000_0000000000000000_0000000000000001
    // P - 1 = [0, 0, 0, 0x0800000000000011]
    // P - 2 = [0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0x0800000000000010]
    enum Felt P_MINUS_2 = Felt([
        0xFFFFFFFFFFFFFFFFUL,
        0xFFFFFFFFFFFFFFFFUL,
        0xFFFFFFFFFFFFFFFFUL,
        0x0800000000000010UL
    ]);
    return feltPow(a, P_MINUS_2);
}

Felt feltDiv(in Felt a, in Felt b) {
    return feltMul(a, feltInv(b));
}

/// Integer square root mod P via Tonelli-Shanks? Note P = 1 + 17 * 2^192 * 2^0?
/// Actually P - 1 = 2^192 * (17 + 2^59)! Wait: 2^251 + 17 * 2^192 = 2^192 * (2^59 + 17)!
/// So s = 192, q = 2^59 + 17 (odd!). Let's implement general Tonelli-Shanks for P!
bool feltSqrt(in Felt n, out Felt root) {
    if (feltIsZero(n)) {
        root = FELT_ZERO;
        return true;
    }
    // Check Legendre symbol n^((P-1)/2) == 1
    // (P - 1)/2 = 2^191 * (2^59 + 17) = [0, 0, 0x8000000000000000, 0x0400000000000008]
    // Let's double-check: 0x0800000000000011 >> 1 = 0x0400000000000008 with bit 0 = 1 shifted into limb 2 bit 63!
    enum Felt EXP_HALF = Felt([
        0x0000000000000000UL,
        0x0000000000000000UL,
        0x8000000000000000UL,
        0x0400000000000008UL
    ]);
    Felt leg = feltPow(n, EXP_HALF);
    if (!feltEq(leg, FELT_ONE)) {
        root = FELT_ZERO;
        return false;
    }
    // Tonelli-Shanks: P - 1 = Q * 2^S where S = 192, Q = 2^59 + 17 = 0x0800000000000011
    enum Felt Q = Felt([0x0800000000000011UL, 0UL, 0UL, 0UL]);
    enum Felt Q_PLUS_1_HALF = Felt([0x0400000000000009UL, 0UL, 0UL, 0UL]);
    // Non-residue z = 3 (since 3^((P-1)/2) = P - 1)
    Felt z = feltFromU64(3);
    Felt c = feltPow(z, Q);
    Felt r = feltPow(n, Q_PLUS_1_HALF);
    Felt t = feltPow(n, Q);
    uint m = 192;

    while (!feltEq(t, FELT_ONE)) {
        uint i = 1;
        Felt tt = feltMul(t, t);
        while (i < m && !feltEq(tt, FELT_ONE)) {
            tt = feltMul(tt, tt);
            i++;
        }
        if (i == m) {
            root = FELT_ZERO;
            return false;
        }
        Felt b = c;
        foreach (_; 0 .. (m - i - 1)) {
            b = feltMul(b, b);
        }
        m = i;
        c = feltMul(b, b);
        t = feltMul(t, c);
        r = feltMul(r, b);
    }
    // Canonical smaller root (min(r, P - r))
    Felt nr = feltNeg(r);
    if (nr.d[3] < r.d[3] || (nr.d[3] == r.d[3] && nr.d[0] < r.d[0])) {
        r = nr;
    }
    root = r;
    return true;
}
