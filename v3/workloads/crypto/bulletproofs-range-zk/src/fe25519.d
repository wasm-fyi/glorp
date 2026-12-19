module fe25519;

@nogc nothrow:

/// Field element in GF(2^255 - 19) using Bernstein's 10-limb radix-2^25.5 representation.
struct Fe {
    long[10] v;
}

Fe feZero() {
    Fe r;
    r.v[] = 0;
    return r;
}

Fe feOne() {
    Fe r;
    r.v[] = 0;
    r.v[0] = 1;
    return r;
}

Fe feAdd(const Fe a, const Fe b) {
    Fe r;
    foreach (i; 0 .. 10) {
        r.v[i] = a.v[i] + b.v[i];
    }
    return r;
}

Fe feSub(const Fe a, const Fe b) {
    Fe r;
    foreach (i; 0 .. 10) {
        r.v[i] = a.v[i] - b.v[i];
    }
    return r;
}

Fe feNeg(const Fe a) {
    Fe r;
    foreach (i; 0 .. 10) {
        r.v[i] = -a.v[i];
    }
    return r;
}

void feCarry(ref Fe h) {
    long c0, c1, c2, c3, c4, c5, c6, c7, c8, c9;
    long h0 = h.v[0], h1 = h.v[1], h2 = h.v[2], h3 = h.v[3], h4 = h.v[4];
    long h5 = h.v[5], h6 = h.v[6], h7 = h.v[7], h8 = h.v[8], h9 = h.v[9];

    c0 = (h0 + (1L << 25)) >> 26; h1 += c0; h0 -= c0 << 26;
    c4 = (h4 + (1L << 25)) >> 26; h5 += c4; h4 -= c4 << 26;
    c1 = (h1 + (1L << 24)) >> 25; h2 += c1; h1 -= c1 << 25;
    c5 = (h5 + (1L << 24)) >> 25; h6 += c5; h5 -= c5 << 25;
    c2 = (h2 + (1L << 25)) >> 26; h3 += c2; h2 -= c2 << 26;
    c6 = (h6 + (1L << 25)) >> 26; h7 += c6; h6 -= c6 << 26;
    c3 = (h3 + (1L << 24)) >> 25; h4 += c3; h3 -= c3 << 25;
    c7 = (h7 + (1L << 24)) >> 25; h8 += c7; h7 -= c7 << 25;
    c4 = (h4 + (1L << 25)) >> 26; h5 += c4; h4 -= c4 << 26;
    c8 = (h8 + (1L << 25)) >> 26; h9 += c8; h8 -= c8 << 26;
    c9 = (h9 + (1L << 24)) >> 25; h0 += c9 * 19L; h9 -= c9 << 25;
    c0 = (h0 + (1L << 25)) >> 26; h1 += c0; h0 -= c0 << 26;

    h.v[0] = h0; h.v[1] = h1; h.v[2] = h2; h.v[3] = h3; h.v[4] = h4;
    h.v[5] = h5; h.v[6] = h6; h.v[7] = h7; h.v[8] = h8; h.v[9] = h9;
}

Fe feMul(const Fe f, const Fe g) {
    long f0 = f.v[0], f1 = f.v[1], f2 = f.v[2], f3 = f.v[3], f4 = f.v[4];
    long f5 = f.v[5], f6 = f.v[6], f7 = f.v[7], f8 = f.v[8], f9 = f.v[9];
    long g0 = g.v[0], g1 = g.v[1], g2 = g.v[2], g3 = g.v[3], g4 = g.v[4];
    long g5 = g.v[5], g6 = g.v[6], g7 = g.v[7], g8 = g.v[8], g9 = g.v[9];

    long g1_19 = 19 * g1, g2_19 = 19 * g2, g3_19 = 19 * g3, g4_19 = 19 * g4;
    long g5_19 = 19 * g5, g6_19 = 19 * g6, g7_19 = 19 * g7, g8_19 = 19 * g8, g9_19 = 19 * g9;

    long f1_2 = 2 * f1, f3_2 = 2 * f3, f5_2 = 2 * f5, f7_2 = 2 * f7, f9_2 = 2 * f9;

    Fe h;
    h.v[0] = f0 * g0 + f1_2 * g9_19 + f2 * g8_19 + f3_2 * g7_19 + f4 * g6_19 + f5_2 * g5_19 + f6 * g4_19 + f7_2 * g3_19 + f8 * g2_19 + f9_2 * g1_19;
    h.v[1] = f0 * g1 + f1 * g0 + f2 * g9_19 + f3 * g8_19 + f4 * g7_19 + f5 * g6_19 + f6 * g5_19 + f7 * g4_19 + f8 * g3_19 + f9 * g2_19;
    h.v[2] = f0 * g2 + f1_2 * g1 + f2 * g0 + f3_2 * g9_19 + f4 * g8_19 + f5_2 * g7_19 + f6 * g6_19 + f7_2 * g5_19 + f8 * g4_19 + f9_2 * g3_19;
    h.v[3] = f0 * g3 + f1 * g2 + f2 * g1 + f3 * g0 + f4 * g9_19 + f5 * g8_19 + f6 * g7_19 + f7 * g6_19 + f8 * g5_19 + f9 * g4_19;
    h.v[4] = f0 * g4 + f1_2 * g3 + f2 * g2 + f3_2 * g1 + f4 * g0 + f5_2 * g9_19 + f6 * g8_19 + f7_2 * g7_19 + f8 * g6_19 + f9_2 * g5_19;
    h.v[5] = f0 * g5 + f1 * g4 + f2 * g3 + f3 * g2 + f4 * g1 + f5 * g0 + f6 * g9_19 + f7 * g8_19 + f8 * g7_19 + f9 * g6_19;
    h.v[6] = f0 * g6 + f1_2 * g5 + f2 * g4 + f3_2 * g3 + f4 * g2 + f5_2 * g1 + f6 * g0 + f7_2 * g9_19 + f8 * g8_19 + f9_2 * g7_19;
    h.v[7] = f0 * g7 + f1 * g6 + f2 * g5 + f3 * g4 + f4 * g3 + f5 * g2 + f6 * g1 + f7 * g0 + f8 * g9_19 + f9 * g8_19;
    h.v[8] = f0 * g8 + f1_2 * g7 + f2 * g6 + f3_2 * g5 + f4 * g4 + f5_2 * g3 + f6 * g2 + f7_2 * g1 + f8 * g0 + f9_2 * g9_19;
    h.v[9] = f0 * g9 + f1 * g8 + f2 * g7 + f3 * g6 + f4 * g5 + f5 * g4 + f6 * g3 + f7 * g2 + f8 * g1 + f9 * g0;

    feCarry(h);
    return h;
}

Fe feSq(const Fe f) {
    return feMul(f, f);
}

Fe feSqN(const Fe f, int n) {
    Fe r = f;
    foreach (_; 0 .. n) {
        r = feSq(r);
    }
    return r;
}

/// Computes f^((p - 5) / 8) = f^(2^252 - 3)
Fe fePow22523(const Fe z) {
    Fe t0 = feSq(z);
    Fe t1 = feSq(feSq(t0));
    t1 = feMul(z, t1);
    t0 = feMul(t0, t1);
    t0 = feSq(t0);
    t0 = feMul(t1, t0);
    t1 = feSqN(t0, 5);
    t0 = feMul(t1, t0);
    t1 = feSqN(t0, 10);
    t1 = feMul(t1, t0);
    Fe t2 = feSqN(t1, 20);
    t1 = feMul(t2, t1);
    t1 = feSqN(t1, 10);
    t0 = feMul(t1, t0);
    t1 = feSqN(t0, 50);
    t1 = feMul(t1, t0);
    t2 = feSqN(t1, 100);
    t1 = feMul(t2, t1);
    t1 = feSqN(t1, 50);
    t0 = feMul(t1, t0);
    t0 = feSqN(t0, 2);
    return feMul(t0, z);
}

Fe feInv(const Fe z) {
    // z^(p - 2) = z^(2^255 - 21) = (z^(2^252 - 3))^8 * z^((2^255 - 21) - 8*(2^252 - 3))
    // 8*(2^252 - 3) = 2^255 - 24; diff = 3 -> z^((p-5)/8)^8 * z^3? No: (p-2) = 8*((p-5)/8) + 3!
    // Check: p - 5 = 8k => p - 2 = 8k + 3! Wait: z^(p-2) = (z^k)^8 * z^3! No, wait:
    // Actually z^(2^252 - 3)^8 * z^3 = z^(2^255 - 24 + 3) = z^(2^255 - 21) = z^(p-2)!
    Fe k = fePow22523(z);
    Fe k8 = feSqN(k, 3);
    Fe z2 = feSq(z);
    Fe z3 = feMul(z2, z);
    return feMul(k8, z3);
}

Fe feFromBytes(const(ubyte)* s) {
    long h0 = cast(long)(s[0] | (cast(uint)s[1] << 8) | (cast(uint)s[2] << 16) | (cast(uint)(s[3] & 0x03) << 24));
    long h1 = cast(long)((s[3] >> 2) | (cast(uint)s[4] << 6) | (cast(uint)s[5] << 14) | (cast(uint)(s[6] & 0x07) << 22));
    long h2 = cast(long)((s[6] >> 3) | (cast(uint)s[7] << 5) | (cast(uint)s[8] << 13) | (cast(uint)(s[9] & 0x1F) << 21));
    long h3 = cast(long)((s[9] >> 5) | (cast(uint)s[10] << 3) | (cast(uint)s[11] << 11) | (cast(uint)(s[12] & 0x3F) << 19));
    long h4 = cast(long)((s[12] >> 6) | (cast(uint)s[13] << 2) | (cast(uint)s[14] << 10) | (cast(uint)s[15] << 18));
    long h5 = cast(long)(s[16] | (cast(uint)s[17] << 8) | (cast(uint)s[18] << 16) | (cast(uint)(s[19] & 0x01) << 24));
    long h6 = cast(long)((s[19] >> 1) | (cast(uint)s[20] << 7) | (cast(uint)s[21] << 15) | (cast(uint)(s[22] & 0x07) << 23));
    long h7 = cast(long)((s[22] >> 3) | (cast(uint)s[23] << 5) | (cast(uint)s[24] << 13) | (cast(uint)(s[25] & 0x0F) << 21));
    long h8 = cast(long)((s[25] >> 4) | (cast(uint)s[26] << 4) | (cast(uint)s[27] << 12) | (cast(uint)(s[28] & 0x3F) << 20));
    long h9 = cast(long)((s[28] >> 6) | (cast(uint)s[29] << 2) | (cast(uint)s[30] << 10) | (cast(uint)(s[31] & 0x7F) << 18));

    Fe h;
    h.v[0] = h0; h.v[1] = h1; h.v[2] = h2; h.v[3] = h3; h.v[4] = h4;
    h.v[5] = h5; h.v[6] = h6; h.v[7] = h7; h.v[8] = h8; h.v[9] = h9;
    feCarry(h);
    return h;
}

void feToBytes(const Fe h_in, ubyte* s) {
    Fe h = h_in;
    feCarry(h);
    feCarry(h);

    long h0 = h.v[0], h1 = h.v[1], h2 = h.v[2], h3 = h.v[3], h4 = h.v[4];
    long h5 = h.v[5], h6 = h.v[6], h7 = h.v[7], h8 = h.v[8], h9 = h.v[9];

    long q = (19L * h9 + (1L << 24)) >> 25;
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

    h0 += 19L * q;
    long c;
    c = h0 >> 26; h1 += c; h0 -= c << 26;
    c = h1 >> 25; h2 += c; h1 -= c << 25;
    c = h2 >> 26; h3 += c; h2 -= c << 26;
    c = h3 >> 25; h4 += c; h3 -= c << 25;
    c = h4 >> 26; h5 += c; h4 -= c << 26;
    c = h5 >> 25; h6 += c; h5 -= c << 25;
    c = h6 >> 26; h7 += c; h6 -= c << 26;
    c = h7 >> 25; h8 += c; h7 -= c << 25;
    c = h8 >> 26; h9 += c; h8 -= c << 26;
    c = h9 >> 25; h9 -= c << 25;

    // Ensure non-negative canonical [0, p)
    if (h0 < 0 || h1 < 0 || h2 < 0 || h3 < 0 || h4 < 0 ||
        h5 < 0 || h6 < 0 || h7 < 0 || h8 < 0 || h9 < 0) {
        // Carry one more pass from negative limbs
        h0 += (1L << 26) - 19L;
        h1 += (1L << 25) - 1; h2 += (1L << 26) - 1; h3 += (1L << 25) - 1;
        h4 += (1L << 26) - 1; h5 += (1L << 25) - 1; h6 += (1L << 26) - 1;
        h7 += (1L << 25) - 1; h8 += (1L << 26) - 1; h9 += (1L << 25) - 1;
        c = h0 >> 26; h1 += c; h0 -= c << 26;
        c = h1 >> 25; h2 += c; h1 -= c << 25;
        c = h2 >> 26; h3 += c; h2 -= c << 26;
        c = h3 >> 25; h4 += c; h3 -= c << 25;
        c = h4 >> 26; h5 += c; h4 -= c << 26;
        c = h5 >> 25; h6 += c; h5 -= c << 25;
        c = h6 >> 26; h7 += c; h6 -= c << 26;
        c = h7 >> 25; h8 += c; h7 -= c << 25;
        c = h8 >> 26; h9 += c; h8 -= c << 26;
        c = h9 >> 25; h9 -= c << 25;
    }

    s[0] = cast(ubyte)(h0);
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
    s[16] = cast(ubyte)(h5);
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

bool feIsNeg(const Fe f) {
    ubyte[32] b;
    feToBytes(f, b.ptr);
    return (b[0] & 1) != 0;
}

bool feIsZero(const Fe f) {
    ubyte[32] b;
    feToBytes(f, b.ptr);
    ubyte acc = 0;
    foreach (i; 0 .. 32) acc |= b[i];
    return acc == 0;
}

bool feEq(const Fe a, const Fe b) {
    return feIsZero(feSub(a, b));
}

Fe feAbs(const Fe f) {
    return feIsNeg(f) ? feNeg(f) : f;
}

Fe feFromSmall(long x) {
    Fe r = feZero();
    r.v[0] = x;
    feCarry(r);
    return r;
}
