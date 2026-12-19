module fe25519;

import core.simd;

@nogc nothrow:

/// 10-limb radix-2^25.5 representation of F_p with p = 2^255 - 19.
/// Limbs are padded to 12 ints (3 x int4) for simd128 operations.
align(16) struct Fe {
    int[12] v;
}

immutable Fe FE_ZERO = Fe([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
immutable Fe FE_ONE  = Fe([1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);

immutable Fe FE_D = Fe([
    56195235, 13857412, 51736253, 6949390, 114729,
    24766616, 60832955, 30306712, 48412415, 21499315, 0, 0
]);

immutable Fe FE_D2 = Fe([
    45281625, 27714825, 36363642, 13898781, 229458,
    15978800, 54557047, 27058993, 29715967, 9444199, 0, 0
]);

immutable Fe FE_SQRT_M1 = Fe([
    34513072, 25610706, 9377949, 3500415, 12389472,
    33281959, 41962654, 31548777, 326685, 11406482, 0, 0
]);

immutable Fe FE_INVSQRT_A_MINUS_D = Fe([
    6111466, 4156064, 39310137, 12243467, 41204824,
    120896, 20826367, 26493656, 6093567, 31568420, 0, 0
]);

immutable Fe FE_SQRT_AD_MINUS_ONE = Fe([
    24849947, 33400850, 43495378, 6347714, 46036536,
    32887293, 41837720, 18186727, 66238516, 14525638, 0, 0
]);

immutable Fe FE_ONE_MINUS_D_SQ = Fe([
    6275446, 16937061, 44170319, 29780721, 11667076,
    7397348, 39186143, 1766194, 42675006, 672202, 0, 0
]);

immutable Fe FE_D_MINUS_ONE_SQ = Fe([
    15551776, 22456977, 53683765, 23429360, 55212328,
    10178283, 40474537, 4729243, 61826754, 23438029, 0, 0
]);

pragma(inline, true)
void fe_copy(Fe* h, const(Fe)* f) {
    int4* d = cast(int4*)h.v.ptr;
    const(int4)* s = cast(const(int4)*)f.v.ptr;
    d[0] = s[0];
    d[1] = s[1];
    d[2] = s[2];
}

pragma(inline, true)
void fe_add(Fe* h, const(Fe)* f, const(Fe)* g) {
    int4* d = cast(int4*)h.v.ptr;
    const(int4)* a = cast(const(int4)*)f.v.ptr;
    const(int4)* b = cast(const(int4)*)g.v.ptr;
    d[0] = a[0] + b[0];
    d[1] = a[1] + b[1];
    d[2] = a[2] + b[2];
}

pragma(inline, true)
void fe_sub(Fe* h, const(Fe)* f, const(Fe)* g) {
    int4* d = cast(int4*)h.v.ptr;
    const(int4)* a = cast(const(int4)*)f.v.ptr;
    const(int4)* b = cast(const(int4)*)g.v.ptr;
    d[0] = a[0] - b[0];
    d[1] = a[1] - b[1];
    d[2] = a[2] - b[2];
}

pragma(inline, true)
void fe_neg(Fe* h, const(Fe)* f) {
    int4* d = cast(int4*)h.v.ptr;
    const(int4)* a = cast(const(int4)*)f.v.ptr;
    int4 z = [0, 0, 0, 0];
    d[0] = z - a[0];
    d[1] = z - a[1];
    d[2] = z - a[2];
}

void fe_cmov(Fe* f, const(Fe)* g, uint b) {
    int mask_i = -cast(int)(b & 1);
    int4 mask = mask_i;
    int4* d = cast(int4*)f.v.ptr;
    const(int4)* s = cast(const(int4)*)g.v.ptr;
    d[0] = d[0] ^ (mask & (d[0] ^ s[0]));
    d[1] = d[1] ^ (mask & (d[1] ^ s[1]));
    d[2] = d[2] ^ (mask & (d[2] ^ s[2]));
}

void fe_cneg(Fe* f, uint b) {
    Fe neg;
    fe_neg(&neg, f);
    fe_cmov(f, &neg, b);
}

void fe_carry(Fe* h) {
    long h0 = h.v[0], h1 = h.v[1], h2 = h.v[2], h3 = h.v[3], h4 = h.v[4];
    long h5 = h.v[5], h6 = h.v[6], h7 = h.v[7], h8 = h.v[8], h9 = h.v[9];
    long c;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h1 + (1L << 24)) >> 25; h2 += c; h1 -= c << 25;
    c = (h5 + (1L << 24)) >> 25; h6 += c; h5 -= c << 25;
    c = (h2 + (1L << 25)) >> 26; h3 += c; h2 -= c << 26;
    c = (h6 + (1L << 25)) >> 26; h7 += c; h6 -= c << 26;
    c = (h3 + (1L << 24)) >> 25; h4 += c; h3 -= c << 25;
    c = (h7 + (1L << 24)) >> 25; h8 += c; h7 -= c << 25;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h8 + (1L << 25)) >> 26; h9 += c; h8 -= c << 26;
    c = (h9 + (1L << 24)) >> 25; h0 += c * 19; h9 -= c << 25;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;

    h.v[0] = cast(int)h0; h.v[1] = cast(int)h1; h.v[2] = cast(int)h2; h.v[3] = cast(int)h3; h.v[4] = cast(int)h4;
    h.v[5] = cast(int)h5; h.v[6] = cast(int)h6; h.v[7] = cast(int)h7; h.v[8] = cast(int)h8; h.v[9] = cast(int)h9;
    h.v[10] = 0; h.v[11] = 0;
}

void fe_mul(Fe* h, const(Fe)* f, const(Fe)* g) {
    long f0 = f.v[0], f1 = f.v[1], f2 = f.v[2], f3 = f.v[3], f4 = f.v[4];
    long f5 = f.v[5], f6 = f.v[6], f7 = f.v[7], f8 = f.v[8], f9 = f.v[9];
    long g0 = g.v[0], g1 = g.v[1], g2 = g.v[2], g3 = g.v[3], g4 = g.v[4];
    long g5 = g.v[5], g6 = g.v[6], g7 = g.v[7], g8 = g.v[8], g9 = g.v[9];

    long g1_19 = 19 * g1, g2_19 = 19 * g2, g3_19 = 19 * g3, g4_19 = 19 * g4;
    long g5_19 = 19 * g5, g6_19 = 19 * g6, g7_19 = 19 * g7, g8_19 = 19 * g8, g9_19 = 19 * g9;

    long f1_2 = 2 * f1, f3_2 = 2 * f3, f5_2 = 2 * f5, f7_2 = 2 * f7, f9_2 = 2 * f9;

    long h0 = f0*g0 + f1_2*g9_19 + f2*g8_19 + f3_2*g7_19 + f4*g6_19 + f5_2*g5_19 + f6*g4_19 + f7_2*g3_19 + f8*g2_19 + f9_2*g1_19;
    long h1 = f0*g1 + f1*g0 + f2*g9_19 + f3*g8_19 + f4*g7_19 + f5*g6_19 + f6*g5_19 + f7*g4_19 + f8*g3_19 + f9*g2_19;
    long h2 = f0*g2 + f1_2*g1 + f2*g0 + f3_2*g9_19 + f4*g8_19 + f5_2*g7_19 + f6*g6_19 + f7_2*g5_19 + f8*g4_19 + f9_2*g3_19;
    long h3 = f0*g3 + f1*g2 + f2*g1 + f3*g0 + f4*g9_19 + f5*g8_19 + f6*g7_19 + f7*g6_19 + f8*g5_19 + f9*g4_19;
    long h4 = f0*g4 + f1_2*g3 + f2*g2 + f3_2*g1 + f4*g0 + f5_2*g9_19 + f6*g8_19 + f7_2*g7_19 + f8*g6_19 + f9_2*g5_19;
    long h5 = f0*g5 + f1*g4 + f2*g3 + f3*g2 + f4*g1 + f5*g0 + f6*g9_19 + f7*g8_19 + f8*g7_19 + f9*g6_19;
    long h6 = f0*g6 + f1_2*g5 + f2*g4 + f3_2*g3 + f4*g2 + f5_2*g1 + f6*g0 + f7_2*g9_19 + f8*g8_19 + f9_2*g7_19;
    long h7 = f0*g7 + f1*g6 + f2*g5 + f3*g4 + f4*g3 + f5*g2 + f6*g1 + f7*g0 + f8*g9_19 + f9*g8_19;
    long h8 = f0*g8 + f1_2*g7 + f2*g6 + f3_2*g5 + f4*g4 + f5_2*g3 + f6*g2 + f7_2*g1 + f8*g0 + f9_2*g9_19;
    long h9 = f0*g9 + f1*g8 + f2*g7 + f3*g6 + f4*g5 + f5*g4 + f6*g3 + f7*g2 + f8*g1 + f9*g0;

    long c;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h1 + (1L << 24)) >> 25; h2 += c; h1 -= c << 25;
    c = (h5 + (1L << 24)) >> 25; h6 += c; h5 -= c << 25;
    c = (h2 + (1L << 25)) >> 26; h3 += c; h2 -= c << 26;
    c = (h6 + (1L << 25)) >> 26; h7 += c; h6 -= c << 26;
    c = (h3 + (1L << 24)) >> 25; h4 += c; h3 -= c << 25;
    c = (h7 + (1L << 24)) >> 25; h8 += c; h7 -= c << 25;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h8 + (1L << 25)) >> 26; h9 += c; h8 -= c << 26;
    c = (h9 + (1L << 24)) >> 25; h0 += c * 19; h9 -= c << 25;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;

    h.v[0] = cast(int)h0; h.v[1] = cast(int)h1; h.v[2] = cast(int)h2; h.v[3] = cast(int)h3; h.v[4] = cast(int)h4;
    h.v[5] = cast(int)h5; h.v[6] = cast(int)h6; h.v[7] = cast(int)h7; h.v[8] = cast(int)h8; h.v[9] = cast(int)h9;
    h.v[10] = 0; h.v[11] = 0;
}

pragma(inline, true)
void fe_sq(Fe* h, const(Fe)* f) {
    fe_mul(h, f, f);
}

void fe_sq2(Fe* h, const(Fe)* f) {
    Fe t;
    fe_sq(&t, f);
    fe_add(h, &t, &t);
}

pragma(inline, true)
ulong load3(const(ubyte)* p) {
    return cast(ulong)p[0] | (cast(ulong)p[1] << 8) | (cast(ulong)p[2] << 16);
}

pragma(inline, true)
ulong load4(const(ubyte)* p) {
    return cast(ulong)p[0] | (cast(ulong)p[1] << 8) | (cast(ulong)p[2] << 16) | (cast(ulong)p[3] << 24);
}

void fe_frombytes(Fe* h, const(ubyte)* s) {
    long h0 = cast(long)load4(s);
    long h1 = cast(long)(load3(s + 4) << 6);
    long h2 = cast(long)(load3(s + 7) << 5);
    long h3 = cast(long)(load3(s + 10) << 3);
    long h4 = cast(long)(load3(s + 13) << 2);
    long h5 = cast(long)load4(s + 16);
    long h6 = cast(long)(load3(s + 20) << 7);
    long h7 = cast(long)(load3(s + 23) << 5);
    long h8 = cast(long)(load3(s + 26) << 4);
    long h9 = cast(long)((load3(s + 29) & 0x7fffff) << 2);

    long c;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h1 + (1L << 24)) >> 25; h2 += c; h1 -= c << 25;
    c = (h5 + (1L << 24)) >> 25; h6 += c; h5 -= c << 25;
    c = (h2 + (1L << 25)) >> 26; h3 += c; h2 -= c << 26;
    c = (h6 + (1L << 25)) >> 26; h7 += c; h6 -= c << 26;
    c = (h3 + (1L << 24)) >> 25; h4 += c; h3 -= c << 25;
    c = (h7 + (1L << 24)) >> 25; h8 += c; h7 -= c << 25;
    c = (h4 + (1L << 25)) >> 26; h5 += c; h4 -= c << 26;
    c = (h8 + (1L << 25)) >> 26; h9 += c; h8 -= c << 26;
    c = (h9 + (1L << 24)) >> 25; h0 += c * 19; h9 -= c << 25;
    c = (h0 + (1L << 25)) >> 26; h1 += c; h0 -= c << 26;

    h.v[0] = cast(int)h0; h.v[1] = cast(int)h1; h.v[2] = cast(int)h2; h.v[3] = cast(int)h3; h.v[4] = cast(int)h4;
    h.v[5] = cast(int)h5; h.v[6] = cast(int)h6; h.v[7] = cast(int)h7; h.v[8] = cast(int)h8; h.v[9] = cast(int)h9;
    h.v[10] = 0; h.v[11] = 0;
}

void fe_tobytes(ubyte* s, const(Fe)* h) {
    int h0 = h.v[0], h1 = h.v[1], h2 = h.v[2], h3 = h.v[3], h4 = h.v[4];
    int h5 = h.v[5], h6 = h.v[6], h7 = h.v[7], h8 = h.v[8], h9 = h.v[9];
    int q = (19 * h9 + (1 << 24)) >> 25;
    q = (h0 + q) >> 26;
    q = (h1 + q) >> 25;
    q = (h2 + q) >> 26;
    q = (h3 + q) >> 25;
    q = (h4 + q) >> 26;
    q = (h5 + q) >> 25;
    q = (h6 + q) >> 26;
    q = (h7 + q) >> 25;
    q = (h8 + q) >> 26;
    q = (h9 + q) >> 25;

    h0 += 19 * q;
    int carry;
    carry = h0 >> 26; h1 += carry; h0 -= carry << 26;
    carry = h1 >> 25; h2 += carry; h1 -= carry << 25;
    carry = h2 >> 26; h3 += carry; h2 -= carry << 26;
    carry = h3 >> 25; h4 += carry; h3 -= carry << 25;
    carry = h4 >> 26; h5 += carry; h4 -= carry << 26;
    carry = h5 >> 25; h6 += carry; h5 -= carry << 25;
    carry = h6 >> 26; h7 += carry; h6 -= carry << 26;
    carry = h7 >> 25; h8 += carry; h7 -= carry << 25;
    carry = h8 >> 26; h9 += carry; h8 -= carry << 26;
    h9 -= (h9 >> 25) << 25;

    s[0] = cast(ubyte)(h0 >> 0);
    s[1] = cast(ubyte)(h0 >> 8);
    s[2] = cast(ubyte)(h0 >> 16);
    s[3] = cast(ubyte)((h0 >> 24) | (h1 << 2));
    s[4] = cast(ubyte)(h1 >> 6);
    s[5] = cast(ubyte)(h1 >> 14);
    s[6] = cast(ubyte)((h1 >> 22) | (h2 << 3));
    s[7] = cast(ubyte)(h2 >> 5);
    s[8] = cast(ubyte)(h2 >> 13);
    s[9] = cast(ubyte)((h2 >> 21) | (h3 << 5));
    s[10] = cast(ubyte)(h3 >> 3);
    s[11] = cast(ubyte)(h3 >> 11);
    s[12] = cast(ubyte)((h3 >> 19) | (h4 << 6));
    s[13] = cast(ubyte)(h4 >> 2);
    s[14] = cast(ubyte)(h4 >> 10);
    s[15] = cast(ubyte)(h4 >> 18);
    s[16] = cast(ubyte)(h5 >> 0);
    s[17] = cast(ubyte)(h5 >> 8);
    s[18] = cast(ubyte)(h5 >> 16);
    s[19] = cast(ubyte)((h5 >> 24) | (h6 << 1));
    s[20] = cast(ubyte)(h6 >> 7);
    s[21] = cast(ubyte)(h6 >> 15);
    s[22] = cast(ubyte)((h6 >> 23) | (h7 << 3));
    s[23] = cast(ubyte)(h7 >> 5);
    s[24] = cast(ubyte)(h7 >> 13);
    s[25] = cast(ubyte)((h7 >> 21) | (h8 << 4));
    s[26] = cast(ubyte)(h8 >> 4);
    s[27] = cast(ubyte)(h8 >> 12);
    s[28] = cast(ubyte)((h8 >> 20) | (h9 << 6));
    s[29] = cast(ubyte)(h9 >> 2);
    s[30] = cast(ubyte)(h9 >> 10);
    s[31] = cast(ubyte)(h9 >> 18);
}

uint fe_isnegative(const(Fe)* f) {
    ubyte[32] s;
    fe_tobytes(s.ptr, f);
    return s[0] & 1;
}

uint fe_isnonzero(const(Fe)* f) {
    ubyte[32] s;
    fe_tobytes(s.ptr, f);
    uint d = 0;
    for (int i = 0; i < 32; i++) d |= s[i];
    return ((d | (~d + 1)) >> 31) & 1;
}

void fe_abs(Fe* h, const(Fe)* f) {
    fe_copy(h, f);
    fe_cneg(h, fe_isnegative(h));
}

uint fe_eq(const(Fe)* f, const(Fe)* g) {
    Fe diff;
    fe_sub(&diff, f, g);
    return fe_isnonzero(&diff) ^ 1;
}

void fe_pow22523(Fe* out_fe, const(Fe)* z) {
    Fe t0, t1, t2;
    fe_sq(&t0, z);
    for (int i = 1; i < 1; i++) fe_sq(&t0, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 2; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, z, &t1);
    fe_mul(&t0, &t0, &t1);
    fe_sq(&t0, &t0);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 5; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 10; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t0);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 20; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 50; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t0);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 100; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 50; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t0, &t0);
    for (int i = 1; i < 2; i++) fe_sq(&t0, &t0);
    fe_mul(out_fe, &t0, z);
}

void fe_invert(Fe* out_fe, const(Fe)* z) {
    Fe t0, t1, t2, t3;
    fe_sq(&t0, z);
    fe_sq(&t1, &t0);
    fe_sq(&t1, &t1);
    fe_mul(&t1, z, &t1);
    fe_mul(&t0, &t0, &t1);
    fe_sq(&t2, &t0);
    fe_mul(&t1, &t1, &t2);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1);
    fe_sq(&t3, &t2);
    for (int i = 1; i < 20; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2);
    fe_sq(&t2, &t2);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1);
    fe_sq(&t3, &t2);
    for (int i = 1; i < 100; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2);
    fe_sq(&t2, &t2);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t1, &t1);
    fe_mul(out_fe, &t1, &t0);
}

/// RFC 9496 SQRT_RATIO_M1(u, v) -> returns 1 if u/v is square, 0 otherwise.
uint sqrt_ratio_m1(Fe* r_out, const(Fe)* u, const(Fe)* v) {
    Fe v3, v7, r, check, neg_u, u_i, neg_u_i;
    fe_sq(&v3, v);
    fe_mul(&v3, &v3, v);          // v^3
    fe_sq(&v7, &v3);
    fe_mul(&v7, &v7, v);          // v^7

    Fe uv3, uv7;
    fe_mul(&uv3, u, &v3);
    fe_mul(&uv7, u, &v7);
    fe_pow22523(&r, &uv7);
    fe_mul(&r, &uv3, &r);         // r = (u*v^3) * (u*v^7)^((p-5)/8)

    fe_sq(&check, &r);
    fe_mul(&check, v, &check);    // check = v * r^2

    fe_neg(&neg_u, u);
    fe_mul(&u_i, u, &FE_SQRT_M1);
    fe_neg(&neg_u_i, &u_i);

    uint correct_sign = fe_eq(&check, u);
    uint flipped_sign = fe_eq(&check, &neg_u);
    uint flipped_i    = fe_eq(&check, &neg_u_i);

    Fe r_prime;
    fe_mul(&r_prime, &r, &FE_SQRT_M1);
    fe_cmov(&r, &r_prime, flipped_sign | flipped_i);
    fe_abs(r_out, &r);

    return correct_sign | flipped_sign;
}
