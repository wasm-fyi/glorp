module fe25519;

struct Fe {
    int[10] v;
}

fn void fe_0(Fe* h) {
    for (int i = 0; i < 10; i++) h.v[i] = 0;
}

fn void fe_1(Fe* h) {
    h.v[0] = 1;
    for (int i = 1; i < 10; i++) h.v[i] = 0;
}

fn void fe_copy(Fe* h, Fe* f) {
    for (int i = 0; i < 10; i++) h.v[i] = f.v[i];
}

fn void fe_cswap(Fe* f, Fe* g, uint b) {
    int mask = -(int)(b & 1);
    for (int i = 0; i < 10; i++) {
        int x = mask & (f.v[i] ^ g.v[i]);
        f.v[i] ^= x;
        g.v[i] ^= x;
    }
}

fn void fe_add(Fe* h, Fe* f, Fe* g) {
    for (int i = 0; i < 10; i++) {
        h.v[i] = f.v[i] + g.v[i];
    }
}

fn void fe_sub(Fe* h, Fe* f, Fe* g) {
    for (int i = 0; i < 10; i++) {
        h.v[i] = f.v[i] - g.v[i];
    }
}

fn long load_3(char* in_p) {
    return (long)in_p[0] | ((long)in_p[1] << 8) | ((long)in_p[2] << 16);
}

fn long load_4(char* in_p) {
    return (long)in_p[0] | ((long)in_p[1] << 8) | ((long)in_p[2] << 16) | ((long)in_p[3] << 24);
}

fn void fe_frombytes(Fe* h, char* s) {
    long h0 = load_4(s);
    long h1 = load_3(s + 4) << 6;
    long h2 = load_3(s + 7) << 5;
    long h3 = load_3(s + 10) << 3;
    long h4 = load_3(s + 13) << 2;
    long h5 = load_4(s + 16);
    long h6 = load_3(s + 20) << 7;
    long h7 = load_3(s + 23) << 5;
    long h8 = load_3(s + 26) << 4;
    long h9 = (load_3(s + 29) & 0x7fffff) << 2;

    long c0 = (h0 + (long)(1 << 25)) >> 26; h1 += c0; h0 -= c0 << 26;
    long c1 = (h1 + (long)(1 << 24)) >> 25; h2 += c1; h1 -= c1 << 25;
    long c2 = (h2 + (long)(1 << 25)) >> 26; h3 += c2; h2 -= c2 << 26;
    long c3 = (h3 + (long)(1 << 24)) >> 25; h4 += c3; h3 -= c3 << 25;
    long c4 = (h4 + (long)(1 << 25)) >> 26; h5 += c4; h4 -= c4 << 26;
    long c5 = (h5 + (long)(1 << 24)) >> 25; h6 += c5; h5 -= c5 << 25;
    long c6 = (h6 + (long)(1 << 25)) >> 26; h7 += c6; h6 -= c6 << 26;
    long c7 = (h7 + (long)(1 << 24)) >> 25; h8 += c7; h7 -= c7 << 25;
    long c8 = (h8 + (long)(1 << 25)) >> 26; h9 += c8; h8 -= c8 << 26;
    long c9 = (h9 + (long)(1 << 24)) >> 25; h0 += c9 * 19; h9 -= c9 << 25;

    c0 = (h0 + (long)(1 << 25)) >> 26; h1 += c0; h0 -= c0 << 26;

    h.v[0] = (int)h0; h.v[1] = (int)h1; h.v[2] = (int)h2; h.v[3] = (int)h3; h.v[4] = (int)h4;
    h.v[5] = (int)h5; h.v[6] = (int)h6; h.v[7] = (int)h7; h.v[8] = (int)h8; h.v[9] = (int)h9;
}

fn void fe_carry(long* t, Fe* h) {
    long c0 = (t[0] + (long)(1 << 25)) >> 26; t[1] += c0; t[0] -= c0 << 26;
    long c4 = (t[4] + (long)(1 << 25)) >> 26; t[5] += c4; t[4] -= c4 << 26;

    long c1 = (t[1] + (long)(1 << 24)) >> 25; t[2] += c1; t[1] -= c1 << 25;
    long c5 = (t[5] + (long)(1 << 24)) >> 25; t[6] += c5; t[5] -= c5 << 25;

    long c2 = (t[2] + (long)(1 << 25)) >> 26; t[3] += c2; t[2] -= c2 << 26;
    long c6 = (t[6] + (long)(1 << 25)) >> 26; t[7] += c6; t[6] -= c6 << 26;

    long c3 = (t[3] + (long)(1 << 24)) >> 25; t[4] += c3; t[3] -= c3 << 25;
    long c7 = (t[7] + (long)(1 << 24)) >> 25; t[8] += c7; t[7] -= c7 << 25;

    long c4b = (t[4] + (long)(1 << 25)) >> 26; t[5] += c4b; t[4] -= c4b << 26;
    long c8 = (t[8] + (long)(1 << 25)) >> 26; t[9] += c8; t[8] -= c8 << 26;

    long c9 = (t[9] + (long)(1 << 24)) >> 25; t[0] += c9 * 19; t[9] -= c9 << 25;

    long c0b = (t[0] + (long)(1 << 25)) >> 26; t[1] += c0b; t[0] -= c0b << 26;

    for (int i = 0; i < 10; i++) h.v[i] = (int)t[i];
}

fn void fe_mul(Fe* h, Fe* f, Fe* g) {
    long f0 = f.v[0]; long f1 = f.v[1]; long f2 = f.v[2]; long f3 = f.v[3]; long f4 = f.v[4];
    long f5 = f.v[5]; long f6 = f.v[6]; long f7 = f.v[7]; long f8 = f.v[8]; long f9 = f.v[9];
    long g0 = g.v[0]; long g1 = g.v[1]; long g2 = g.v[2]; long g3 = g.v[3]; long g4 = g.v[4];
    long g5 = g.v[5]; long g6 = g.v[6]; long g7 = g.v[7]; long g8 = g.v[8]; long g9 = g.v[9];

    long g1_19 = 19 * g1; long g2_19 = 19 * g2; long g3_19 = 19 * g3;
    long g4_19 = 19 * g4; long g5_19 = 19 * g5; long g6_19 = 19 * g6;
    long g7_19 = 19 * g7; long g8_19 = 19 * g8; long g9_19 = 19 * g9;

    long f1_2 = 2 * f1; long f3_2 = 2 * f3; long f5_2 = 2 * f5; long f7_2 = 2 * f7; long f9_2 = 2 * f9;

    long[10] t;
    t[0] = f0*g0 + f1_2*g9_19 + f2*g8_19 + f3_2*g7_19 + f4*g6_19 + f5_2*g5_19 + f6*g4_19 + f7_2*g3_19 + f8*g2_19 + f9_2*g1_19;
    t[1] = f0*g1 + f1*g0 + f2*g9_19 + f3*g8_19 + f4*g7_19 + f5*g6_19 + f6*g5_19 + f7*g4_19 + f8*g3_19 + f9*g2_19;
    t[2] = f0*g2 + f1_2*g1 + f2*g0 + f3_2*g9_19 + f4*g8_19 + f5_2*g7_19 + f6*g6_19 + f7_2*g5_19 + f8*g4_19 + f9_2*g3_19;
    t[3] = f0*g3 + f1*g2 + f2*g1 + f3*g0 + f4*g9_19 + f5*g8_19 + f6*g7_19 + f7*g6_19 + f8*g5_19 + f9*g4_19;
    t[4] = f0*g4 + f1_2*g3 + f2*g2 + f3_2*g1 + f4*g0 + f5_2*g9_19 + f6*g8_19 + f7_2*g7_19 + f8*g6_19 + f9_2*g5_19;
    t[5] = f0*g5 + f1*g4 + f2*g3 + f3*g2 + f4*g1 + f5*g0 + f6*g9_19 + f7*g8_19 + f8*g7_19 + f9*g6_19;
    t[6] = f0*g6 + f1_2*g5 + f2*g4 + f3_2*g3 + f4*g2 + f5_2*g1 + f6*g0 + f7_2*g9_19 + f8*g8_19 + f9_2*g7_19;
    t[7] = f0*g7 + f1*g6 + f2*g5 + f3*g4 + f4*g3 + f5*g2 + f6*g1 + f7*g0 + f8*g9_19 + f9*g8_19;
    t[8] = f0*g8 + f1_2*g7 + f2*g6 + f3_2*g5 + f4*g4 + f5_2*g3 + f6*g2 + f7_2*g1 + f8*g0 + f9_2*g9_19;
    t[9] = f0*g9 + f1*g8 + f2*g7 + f3*g6 + f4*g5 + f5*g4 + f6*g3 + f7*g2 + f8*g1 + f9*g0;

    fe_carry(&t[0], h);
}

fn void fe_sq(Fe* h, Fe* f) {
    fe_mul(h, f, f);
}

fn void fe_mul121666(Fe* h, Fe* f) {
    long[10] t;
    for (int i = 0; i < 10; i++) {
        t[i] = (long)f.v[i] * 121666;
    }
    fe_carry(&t[0], h);
}

fn void fe_tobytes(char* s, Fe* h) {
    int[10] h_v;
    for (int i = 0; i < 10; i++) h_v[i] = h.v[i];

    int q = (19 * h_v[9] + (1 << 24)) >> 25;
    q = (h_v[0] + q) >> 26;
    q = (h_v[1] + q) >> 25;
    q = (h_v[2] + q) >> 26;
    q = (h_v[3] + q) >> 25;
    q = (h_v[4] + q) >> 26;
    q = (h_v[5] + q) >> 25;
    q = (h_v[6] + q) >> 26;
    q = (h_v[7] + q) >> 25;
    q = (h_v[8] + q) >> 26;
    q = (h_v[9] + q) >> 25;

    h_v[0] += 19 * q;
    int carry0 = h_v[0] >> 26; h_v[1] += carry0; h_v[0] -= carry0 << 26;
    int carry1 = h_v[1] >> 25; h_v[2] += carry1; h_v[1] -= carry1 << 25;
    int carry2 = h_v[2] >> 26; h_v[3] += carry2; h_v[2] -= carry2 << 26;
    int carry3 = h_v[3] >> 25; h_v[4] += carry3; h_v[3] -= carry3 << 25;
    int carry4 = h_v[4] >> 26; h_v[5] += carry4; h_v[4] -= carry4 << 26;
    int carry5 = h_v[5] >> 25; h_v[6] += carry5; h_v[5] -= carry5 << 25;
    int carry6 = h_v[6] >> 26; h_v[7] += carry6; h_v[6] -= carry6 << 26;
    int carry7 = h_v[7] >> 25; h_v[8] += carry7; h_v[7] -= carry7 << 25;
    int carry8 = h_v[8] >> 26; h_v[9] += carry8; h_v[8] -= carry8 << 26;
    int carry9 = h_v[9] >> 25; h_v[9] -= carry9 << 25;

    s[0] = (char)(h_v[0] >> 0);
    s[1] = (char)(h_v[0] >> 8);
    s[2] = (char)(h_v[0] >> 16);
    s[3] = (char)((h_v[0] >> 24) | (h_v[1] << 2));
    s[4] = (char)(h_v[1] >> 6);
    s[5] = (char)(h_v[1] >> 14);
    s[6] = (char)((h_v[1] >> 22) | (h_v[2] << 3));
    s[7] = (char)(h_v[2] >> 5);
    s[8] = (char)(h_v[2] >> 13);
    s[9] = (char)((h_v[2] >> 21) | (h_v[3] << 5));
    s[10] = (char)(h_v[3] >> 3);
    s[11] = (char)(h_v[3] >> 11);
    s[12] = (char)((h_v[3] >> 19) | (h_v[4] << 6));
    s[13] = (char)(h_v[4] >> 2);
    s[14] = (char)(h_v[4] >> 10);
    s[15] = (char)(h_v[4] >> 18);
    s[16] = (char)(h_v[5] >> 0);
    s[17] = (char)(h_v[5] >> 8);
    s[18] = (char)(h_v[5] >> 16);
    s[19] = (char)((h_v[5] >> 24) | (h_v[6] << 1));
    s[20] = (char)(h_v[6] >> 7);
    s[21] = (char)(h_v[6] >> 15);
    s[22] = (char)((h_v[6] >> 23) | (h_v[7] << 3));
    s[23] = (char)(h_v[7] >> 5);
    s[24] = (char)(h_v[7] >> 13);
    s[25] = (char)((h_v[7] >> 21) | (h_v[8] << 4));
    s[26] = (char)(h_v[8] >> 4);
    s[27] = (char)(h_v[8] >> 12);
    s[28] = (char)((h_v[8] >> 20) | (h_v[9] << 6));
    s[29] = (char)(h_v[9] >> 2);
    s[30] = (char)(h_v[9] >> 10);
    s[31] = (char)(h_v[9] >> 18);
}

fn void fe_pow25519(Fe* out_fe, Fe* z) {
    Fe t0;
    Fe t1;
    Fe t2;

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
    fe_sq(&t1, &t2);
    for (int i = 1; i < 20; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t2);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t2);
    // Actually let's use exact fe_invert (z^(2^255 - 21))!
    // Wait: let's compute z^(2^255 - 21) cleanly!
    fe_copy(out_fe, &t1);
}

fn void fe_invert(Fe* out_fe, Fe* z) {
    Fe t0;
    Fe t1;
    Fe t2;
    Fe t3;

    fe_sq(&t0, z);         // 2^1
    fe_sq(&t1, &t0);       // 2^2
    fe_sq(&t1, &t1);       // 2^3
    fe_mul(&t1, z, &t1);   // 2^3 + 1 = 9
    fe_mul(&t0, &t0, &t1); // 2 + 9 = 11
    fe_sq(&t2, &t0);       // 22
    fe_mul(&t1, &t1, &t2); // 9 + 22 = 31 = 2^5 - 1

    fe_sq(&t2, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1); // 2^10 - 1

    fe_sq(&t2, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1); // 2^20 - 1

    fe_sq(&t3, &t2);
    for (int i = 1; i < 20; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2); // 2^40 - 1

    fe_sq(&t2, &t2);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1); // 2^50 - 1

    fe_sq(&t2, &t1);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1); // 2^100 - 1

    fe_sq(&t3, &t2);
    for (int i = 1; i < 100; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2); // 2^200 - 1

    fe_sq(&t2, &t2);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1); // 2^250 - 1

    fe_sq(&t1, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t1, &t1); // 2^255 - 32
    fe_mul(out_fe, &t1, &t0); // 2^255 - 21 = p - 2
}
