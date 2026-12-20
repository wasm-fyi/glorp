module tx16_simd;

import core.simd;
import av1_tx_const;

@nogc nothrow:

pragma(inline, true)
int4 splat4(int v) {
    int4 r;
    r[0] = v; r[1] = v; r[2] = v; r[3] = v;
    return r;
}

pragma(inline, true)
int4 roundShift12(int4 v) {
    enum int half = 1 << (COS_BIT - 1);
    return (v + splat4(half)) >> COS_BIT;
}

pragma(inline, true)
int4 halfBtf(int w0, int4 x0, int w1, int4 x1) {
    return roundShift12(splat4(w0) * x0 + splat4(w1) * x1);
}

pragma(inline, true)
void rotBtf(int c, int s, int4 x0, int4 x1, out int4 y0, out int4 y1) {
    y0 = halfBtf(c, x0, s, x1);
    y1 = halfBtf(-s, x0, c, x1);
}

/// 4-way parallel AV1 16-point forward DCT-II (processes 4 columns/rows in SIMD128 int4)
void fdct16x4(const(int4)* inp, int4* outp) {
    int4[16] s = void;
    int4[16] t = void;

    // Stage 1: even/odd butterfly
    for (int i = 0; i < 8; ++i) {
        s[i] = inp[i] + inp[15 - i];
        s[15 - i] = inp[i] - inp[15 - i];
    }

    // Even 8-point DCT-II on s[0..7] -> t[0..7]
    for (int i = 0; i < 4; ++i) {
        t[i] = s[i] + s[7 - i];
        t[7 - i] = s[i] - s[7 - i];
    }

    // 4-point DCT on t[0..3]
    int4 a0 = t[0] + t[3];
    int4 a1 = t[1] + t[2];
    int4 a2 = t[1] - t[2];
    int4 a3 = t[0] - t[3];

    outp[0] = halfBtf(cospi_16_64, a0, cospi_16_64, a1);
    outp[8] = halfBtf(cospi_16_64, a0, -cospi_16_64, a1);
    outp[4] = halfBtf(cospi_8_64, a3, cospi_24_64, a2);
    outp[12] = halfBtf(-cospi_24_64, a3, cospi_8_64, a2);

    // 4-point DST/odd-even on t[4..7] -> outp[2, 6, 10, 14]
    int4 b4 = halfBtf(cospi_16_64, t[5], -cospi_16_64, t[6]);
    int4 b5 = halfBtf(cospi_16_64, t[5], cospi_16_64, t[6]);
    int4 c4 = t[4] + b4;
    int4 c5 = t[4] - b4;
    int4 c6 = t[7] - b5;
    int4 c7 = t[7] + b5;
    outp[2]  = halfBtf(cospi_4_64,  c7, cospi_28_64, c4);
    outp[14] = halfBtf(-cospi_28_64, c7, cospi_4_64, c4);
    outp[6]  = halfBtf(cospi_20_64, c6, cospi_12_64, c5);
    outp[10] = halfBtf(-cospi_12_64, c6, cospi_20_64, c5);

    // Odd 8-point stage on s[8..15] -> outp[1,3,5,7,9,11,13,15]
    int4 d8  = s[8];
    int4 d9  = halfBtf(-cospi_16_64, s[9],  cospi_16_64, s[14]);
    int4 d14 = halfBtf(cospi_16_64,  s[9],  cospi_16_64, s[14]);
    int4 d10 = halfBtf(-cospi_24_64, s[10], -cospi_8_64, s[13]);
    int4 d13 = halfBtf(-cospi_8_64,  s[10], cospi_24_64, s[13]);
    int4 d11 = halfBtf(cospi_16_64,  s[11], -cospi_16_64, s[12]);
    int4 d12 = halfBtf(cospi_16_64,  s[11], cospi_16_64, s[12]);
    int4 d15 = s[15];

    int4 e8  = d8 + d11;
    int4 e9  = d9 + d10;
    int4 e10 = d9 - d10;
    int4 e11 = d8 - d11;
    int4 e12 = d15 - d12;
    int4 e13 = d14 - d13;
    int4 e14 = d14 + d13;
    int4 e15 = d15 + d12;

    int4 f9  = halfBtf(-cospi_8_64, e9,  cospi_24_64, e14);
    int4 f14 = halfBtf(cospi_24_64, e9,  cospi_8_64,  e14);
    int4 f10 = halfBtf(cospi_24_64, e10, cospi_8_64,  e13);
    int4 f13 = halfBtf(-cospi_8_64, e10, cospi_24_64, e13);

    int4 g8  = e8 + f9;
    int4 g9  = e8 - f9;
    int4 g10 = e11 + f10;
    int4 g11 = e11 - f10;
    int4 g12 = e12 + f13;
    int4 g13 = e12 - f13;
    int4 g14 = e15 - f14;
    int4 g15 = e15 + f14;

    outp[1]  = halfBtf(cospi_2_64,  g15, cospi_30_64, g8);
    outp[15] = halfBtf(-cospi_30_64, g15, cospi_2_64, g8);
    outp[9]  = halfBtf(cospi_18_64, g14, cospi_14_64, g9);
    outp[7]  = halfBtf(-cospi_14_64, g14, cospi_18_64, g9);
    outp[5]  = halfBtf(cospi_10_64, g13, cospi_22_64, g10);
    outp[11] = halfBtf(-cospi_22_64, g13, cospi_10_64, g10);
    outp[13] = halfBtf(cospi_26_64, g12, cospi_6_64,  g11);
    outp[3]  = halfBtf(-cospi_6_64, g12, cospi_26_64, g11);
}

/// 4-way parallel AV1 16-point inverse DCT-II
void idct16x4(const(int4)* inp, int4* outp) {
    int4[16] s = void;
    int4[16] t = void;

    // Even part inverse
    int4 a0 = halfBtf(cospi_16_64, inp[0], cospi_16_64, inp[8]);
    int4 a1 = halfBtf(cospi_16_64, inp[0], -cospi_16_64, inp[8]);
    int4 a3 = halfBtf(cospi_8_64,  inp[4], -cospi_24_64, inp[12]);
    int4 a2 = halfBtf(cospi_24_64, inp[4], cospi_8_64,  inp[12]);

    t[0] = a0 + a3;
    t[3] = a0 - a3;
    t[1] = a1 + a2;
    t[2] = a1 - a2;

    int4 c7 = halfBtf(cospi_4_64,  inp[2], -cospi_28_64, inp[14]);
    int4 c4 = halfBtf(cospi_28_64, inp[2], cospi_4_64,   inp[14]);
    int4 c6 = halfBtf(cospi_20_64, inp[6], -cospi_12_64, inp[10]);
    int4 c5 = halfBtf(cospi_12_64, inp[6], cospi_20_64,  inp[10]);

    t[4] = (c4 + c5) >> 1;
    int4 b4 = (c4 - c5) >> 1;
    t[7] = (c7 + c6) >> 1;
    int4 b5 = (c7 - c6) >> 1;
    t[5] = halfBtf(cospi_16_64, b5, cospi_16_64, b4);
    t[6] = halfBtf(cospi_16_64, b5, -cospi_16_64, b4);

    // 8-point even reconstruction -> s[0..7]
    for (int i = 0; i < 4; ++i) {
        s[i]     = (t[i] + t[7 - i]) >> 1;
        s[7 - i] = (t[i] - t[7 - i]) >> 1;
    }

    // Odd part inverse
    int4 g15 = halfBtf(cospi_2_64,  inp[1], -cospi_30_64, inp[15]);
    int4 g8  = halfBtf(cospi_30_64, inp[1], cospi_2_64,   inp[15]);
    int4 g14 = halfBtf(cospi_18_64, inp[9], -cospi_14_64, inp[7]);
    int4 g9  = halfBtf(cospi_14_64, inp[9], cospi_18_64,  inp[7]);
    int4 g13 = halfBtf(cospi_10_64, inp[5], -cospi_22_64, inp[11]);
    int4 g10 = halfBtf(cospi_22_64, inp[5], cospi_10_64,  inp[11]);
    int4 g12 = halfBtf(cospi_26_64, inp[13], -cospi_6_64, inp[3]);
    int4 g11 = halfBtf(cospi_6_64,  inp[13], cospi_26_64, inp[3]);

    int4 e8  = (g8 + g9) >> 1;
    int4 f9  = (g8 - g9) >> 1;
    int4 e11 = (g10 + g11) >> 1;
    int4 f10 = (g10 - g11) >> 1;
    int4 e12 = (g12 + g13) >> 1;
    int4 f13 = (g12 - g13) >> 1;
    int4 e15 = (g15 + g14) >> 1;
    int4 f14 = (g15 - g14) >> 1;

    int4 e9  = halfBtf(-cospi_8_64, f9,  cospi_24_64, f14);
    int4 e14 = halfBtf(cospi_24_64, f9,  cospi_8_64,  f14);
    int4 e10 = halfBtf(cospi_24_64, f10, -cospi_8_64, f13);
    int4 e13 = halfBtf(cospi_8_64,  f10, cospi_24_64, f13);

    int4 d8  = (e8 + e11) >> 1;
    int4 d11 = (e8 - e11) >> 1;
    int4 d9  = (e9 + e10) >> 1;
    int4 d10 = (e9 - e10) >> 1;
    int4 d15 = (e15 + e12) >> 1;
    int4 d12 = (e15 - e12) >> 1;
    int4 d14 = (e14 + e13) >> 1;
    int4 d13 = (e14 - e13) >> 1;

    s[8]  = d8;
    s[15] = d15;
    s[9]  = halfBtf(-cospi_16_64, d9,  cospi_16_64, d14);
    s[14] = halfBtf(cospi_16_64,  d9,  cospi_16_64, d14);
    s[10] = halfBtf(-cospi_24_64, d10, -cospi_8_64, d13);
    s[13] = halfBtf(-cospi_8_64,  d10, cospi_24_64, d13);
    s[11] = halfBtf(cospi_16_64,  d11, cospi_16_64, d12);
    s[12] = halfBtf(-cospi_16_64, d11, cospi_16_64, d12);

    for (int i = 0; i < 8; ++i) {
        outp[i]      = (s[i] + s[15 - i]) >> 1;
        outp[15 - i] = (s[i] - s[15 - i]) >> 1;
    }
}

/// 4-way parallel AV1 16-point forward ADST-VII (4-stage asymmetric sine butterfly)
void fadst16x4(const(int4)* inp, int4* outp) {
    // Stage 1: input 8x2 Givens rotations using odd cospi_k_64 / sinpi_k_64
    int4[16] s = void;
    s[0]  = halfBtf(cospi_1_64,  inp[0],  sinpi_1_64,  inp[15]);
    s[1]  = halfBtf(sinpi_1_64,  inp[0],  -cospi_1_64, inp[15]);
    s[2]  = halfBtf(cospi_5_64,  inp[2],  sinpi_5_64,  inp[13]);
    s[3]  = halfBtf(sinpi_5_64,  inp[2],  -cospi_5_64, inp[13]);
    s[4]  = halfBtf(cospi_9_64,  inp[4],  sinpi_9_64,  inp[11]);
    s[5]  = halfBtf(sinpi_9_64,  inp[4],  -cospi_9_64, inp[11]);
    s[6]  = halfBtf(cospi_13_64, inp[6],  sinpi_13_64, inp[9]);
    s[7]  = halfBtf(sinpi_13_64, inp[6],  -cospi_13_64, inp[9]);
    s[8]  = halfBtf(cospi_17_64, inp[8],  sinpi_17_64, inp[7]);
    s[9]  = halfBtf(sinpi_17_64, inp[8],  -cospi_17_64, inp[7]);
    s[10] = halfBtf(cospi_21_64, inp[10], sinpi_21_64, inp[5]);
    s[11] = halfBtf(sinpi_21_64, inp[10], -cospi_21_64, inp[5]);
    s[12] = halfBtf(cospi_25_64, inp[12], sinpi_25_64, inp[3]);
    s[13] = halfBtf(sinpi_25_64, inp[12], -cospi_25_64, inp[3]);
    s[14] = halfBtf(cospi_29_64, inp[14], sinpi_29_64, inp[1]);
    s[15] = halfBtf(sinpi_29_64, inp[14], -cospi_29_64, inp[1]);

    // Stage 2: butterfly pairs across 8-element halves
    int4[16] t = void;
    for (int i = 0; i < 4; ++i) {
        int a = i * 2;
        int b = a + 8;
        t[a]     = s[a] + s[b];
        t[b]     = s[a] - s[b];
        t[a + 1] = s[a + 1] + s[b + 1];
        t[b + 1] = s[a + 1] - s[b + 1];
    }

    // Stage 3: cross-rotations on second half (t[8..15])
    int4[16] u = void;
    for (int i = 0; i < 8; ++i) u[i] = t[i];
    u[8]  = halfBtf(cospi_4_64,  t[8],  sinpi_4_64,  t[9]);
    u[9]  = halfBtf(sinpi_4_64,  t[8],  -cospi_4_64, t[9]);
    u[10] = halfBtf(cospi_20_64, t[10], sinpi_20_64, t[11]);
    u[11] = halfBtf(sinpi_20_64, t[10], -cospi_20_64, t[11]);
    u[12] = halfBtf(-cospi_28_64, t[12], sinpi_28_64, t[13]);
    u[13] = halfBtf(-sinpi_28_64, t[12], -cospi_28_64, t[13]);
    u[14] = halfBtf(-cospi_12_64, t[14], sinpi_12_64, t[15]);
    u[15] = halfBtf(-sinpi_12_64, t[14], -cospi_12_64, t[15]);

    // Stage 4: 4-point butterflies and final output permutation
    int4[16] v = void;
    for (int i = 0; i < 2; ++i) {
        int a = i * 2;
        v[a]      = u[a] + u[a + 4];
        v[a + 4]  = u[a] - u[a + 4];
        v[a + 1]  = u[a + 1] + u[a + 5];
        v[a + 5]  = u[a + 1] - u[a + 5];
        v[a + 8]  = u[a + 8] + u[a + 12];
        v[a + 12] = u[a + 8] - u[a + 12];
        v[a + 9]  = u[a + 9] + u[a + 13];
        v[a + 13] = u[a + 9] - u[a + 13];
    }

    // Final stage rotations on v[4..7] and v[12..15]
    outp[0]  = v[0] + v[2];
    outp[8]  = v[0] - v[2];
    outp[15] = -(v[1] + v[3]);
    outp[7]  = v[1] - v[3];

    outp[4]  = halfBtf(cospi_8_64,  v[4],  sinpi_8_64,  v[6]);
    outp[12] = halfBtf(sinpi_8_64,  v[4],  -cospi_8_64, v[6]);
    outp[11] = halfBtf(cospi_24_64, v[5],  sinpi_24_64, v[7]);
    outp[3]  = halfBtf(sinpi_24_64, v[5],  -cospi_24_64, v[7]);

    outp[2]  = v[8] + v[10];
    outp[10] = v[8] - v[10];
    outp[13] = -(v[9] + v[11]);
    outp[5]  = v[9] - v[11];

    outp[6]  = halfBtf(cospi_16_64, v[12], sinpi_16_64, v[14]);
    outp[14] = halfBtf(sinpi_16_64, v[12], -cospi_16_64, v[14]);
    outp[9]  = halfBtf(cospi_16_64, v[13], -sinpi_16_64, v[15]);
    outp[1]  = halfBtf(sinpi_16_64, v[13], cospi_16_64,  v[15]);
}

/// Exact inverse of fadst16x4 (transpose of all 4 orthogonal stages)
void iadst16x4(const(int4)* inp, int4* outp) {
    int4[16] v = void;
    v[0]  = (inp[0] + inp[8]) >> 1;
    v[2]  = (inp[0] - inp[8]) >> 1;
    v[1]  = (inp[7] - inp[15]) >> 1;
    v[3]  = -(inp[7] + inp[15]) >> 1;

    v[4]  = halfBtf(cospi_8_64,  inp[4],  sinpi_8_64,  inp[12]);
    v[6]  = halfBtf(sinpi_8_64,  inp[4],  -cospi_8_64, inp[12]);
    v[5]  = halfBtf(cospi_24_64, inp[11], sinpi_24_64, inp[3]);
    v[7]  = halfBtf(sinpi_24_64, inp[11], -cospi_24_64, inp[3]);

    v[8]  = (inp[2] + inp[10]) >> 1;
    v[10] = (inp[2] - inp[10]) >> 1;
    v[9]  = (inp[5] - inp[13]) >> 1;
    v[11] = -(inp[5] + inp[13]) >> 1;

    v[12] = halfBtf(cospi_16_64, inp[6],  sinpi_16_64, inp[14]);
    v[14] = halfBtf(sinpi_16_64, inp[6],  -cospi_16_64, inp[14]);
    v[13] = halfBtf(cospi_16_64, inp[9],  sinpi_16_64, inp[1]);
    v[15] = halfBtf(-sinpi_16_64, inp[9], cospi_16_64, inp[1]);

    int4[16] u = void;
    for (int i = 0; i < 2; ++i) {
        int a = i * 2;
        u[a]      = (v[a] + v[a + 4]) >> 1;
        u[a + 4]  = (v[a] - v[a + 4]) >> 1;
        u[a + 1]  = (v[a + 1] + v[a + 5]) >> 1;
        u[a + 5]  = (v[a + 1] - v[a + 5]) >> 1;
        u[a + 8]  = (v[a + 8] + v[a + 12]) >> 1;
        u[a + 12] = (v[a + 8] - v[a + 12]) >> 1;
        u[a + 9]  = (v[a + 9] + v[a + 13]) >> 1;
        u[a + 13] = (v[a + 9] - v[a + 13]) >> 1;
    }

    int4[16] t = void;
    for (int i = 0; i < 8; ++i) t[i] = u[i];
    t[8]  = halfBtf(cospi_4_64,  u[8],  sinpi_4_64,  u[9]);
    t[9]  = halfBtf(sinpi_4_64,  u[8],  -cospi_4_64, u[9]);
    t[10] = halfBtf(cospi_20_64, u[10], sinpi_20_64, u[11]);
    t[11] = halfBtf(sinpi_20_64, u[10], -cospi_20_64, u[11]);
    t[12] = halfBtf(-cospi_28_64, u[12], -sinpi_28_64, u[13]);
    t[13] = halfBtf(sinpi_28_64,  u[12], -cospi_28_64, u[13]);
    t[14] = halfBtf(-cospi_12_64, u[14], -sinpi_12_64, u[15]);
    t[15] = halfBtf(sinpi_12_64,  u[14], -cospi_12_64, u[15]);

    int4[16] s = void;
    for (int i = 0; i < 4; ++i) {
        int a = i * 2;
        int b = a + 8;
        s[a]     = (t[a] + t[b]) >> 1;
        s[b]     = (t[a] - t[b]) >> 1;
        s[a + 1] = (t[a + 1] + t[b + 1]) >> 1;
        s[b + 1] = (t[a + 1] - t[b + 1]) >> 1;
    }

    outp[0]  = halfBtf(cospi_1_64,  s[0],  sinpi_1_64,  s[1]);
    outp[15] = halfBtf(sinpi_1_64,  s[0],  -cospi_1_64, s[1]);
    outp[2]  = halfBtf(cospi_5_64,  s[2],  sinpi_5_64,  s[3]);
    outp[13] = halfBtf(sinpi_5_64,  s[2],  -cospi_5_64, s[3]);
    outp[4]  = halfBtf(cospi_9_64,  s[4],  sinpi_9_64,  s[5]);
    outp[11] = halfBtf(sinpi_9_64,  s[4],  -cospi_9_64, s[5]);
    outp[6]  = halfBtf(cospi_13_64, s[6],  sinpi_13_64, s[7]);
    outp[9]  = halfBtf(sinpi_13_64, s[6],  -cospi_13_64, s[7]);
    outp[8]  = halfBtf(cospi_17_64, s[8],  sinpi_17_64, s[9]);
    outp[7]  = halfBtf(sinpi_17_64, s[8],  -cospi_17_64, s[9]);
    outp[10] = halfBtf(cospi_21_64, s[10], sinpi_21_64, s[11]);
    outp[5]  = halfBtf(sinpi_21_64, s[10], -cospi_21_64, s[11]);
    outp[12] = halfBtf(cospi_25_64, s[12], sinpi_25_64, s[13]);
    outp[3]  = halfBtf(sinpi_25_64, s[12], -cospi_25_64, s[13]);
    outp[14] = halfBtf(cospi_29_64, s[14], sinpi_29_64, s[15]);
    outp[1]  = halfBtf(sinpi_29_64, s[14], -cospi_29_64, s[15]);
}

void fflipadst16x4(const(int4)* inp, int4* outp) {
    int4[16] rev = void;
    for (int i = 0; i < 16; ++i) rev[i] = inp[15 - i];
    fadst16x4(&rev[0], outp);
}

void iflipadst16x4(const(int4)* inp, int4* outp) {
    int4[16] tmp = void;
    iadst16x4(inp, &tmp[0]);
    for (int i = 0; i < 16; ++i) outp[i] = tmp[15 - i];
}

void fidtx16x4(const(int4)* inp, int4* outp) {
    for (int i = 0; i < 16; ++i) outp[i] = inp[i] << 2;
}

void iidtx16x4(const(int4)* inp, int4* outp) {
    for (int i = 0; i < 16; ++i) outp[i] = (inp[i] + splat4(2)) >> 2;
}

/// Transpose 16x16 matrix stored as 4 strips of int4[16]
void transpose16x16(const(int4)[16]* srcStrips, int4[16]* dstStrips) {
    for (int sr = 0; sr < 4; ++sr) {
        for (int sc = 0; sc < 4; ++sc) {
            // Transpose 4x4 tile (rows sc*4..sc*4+3, cols sr*4..sr*4+3)
            for (int r = 0; r < 4; ++r) {
                int4 v;
                v[0] = srcStrips[sr][sc * 4 + 0][r];
                v[1] = srcStrips[sr][sc * 4 + 1][r];
                v[2] = srcStrips[sr][sc * 4 + 2][r];
                v[3] = srcStrips[sr][sc * 4 + 3][r];
                dstStrips[sc][sr * 4 + r] = v;
            }
        }
    }
}

void apply1DFwd(Tx1DType kind, const(int4)* inp, int4* outp) {
    final switch (kind) {
        case Tx1DType.DCT:      fdct16x4(inp, outp); break;
        case Tx1DType.ADST:     fadst16x4(inp, outp); break;
        case Tx1DType.FLIPADST: fflipadst16x4(inp, outp); break;
        case Tx1DType.IDTX:     fidtx16x4(inp, outp); break;
    }
}

void apply1DInv(Tx1DType kind, const(int4)* inp, int4* outp) {
    final switch (kind) {
        case Tx1DType.DCT:      idct16x4(inp, outp); break;
        case Tx1DType.ADST:     iadst16x4(inp, outp); break;
        case Tx1DType.FLIPADST: iflipadst16x4(inp, outp); break;
        case Tx1DType.IDTX:     iidtx16x4(inp, outp); break;
    }
}

void getTx1DKinds(TxType tx, out Tx1DType rowTx, out Tx1DType colTx) {
    final switch (tx) {
        case TxType.DCT_DCT:           rowTx = Tx1DType.DCT;      colTx = Tx1DType.DCT; break;
        case TxType.ADST_DCT:          rowTx = Tx1DType.DCT;      colTx = Tx1DType.ADST; break;
        case TxType.DCT_ADST:          rowTx = Tx1DType.ADST;     colTx = Tx1DType.DCT; break;
        case TxType.ADST_ADST:         rowTx = Tx1DType.ADST;     colTx = Tx1DType.ADST; break;
        case TxType.FLIPADST_DCT:      rowTx = Tx1DType.DCT;      colTx = Tx1DType.FLIPADST; break;
        case TxType.DCT_FLIPADST:      rowTx = Tx1DType.FLIPADST; colTx = Tx1DType.DCT; break;
        case TxType.FLIPADST_ADST:     rowTx = Tx1DType.ADST;     colTx = Tx1DType.FLIPADST; break;
        case TxType.ADST_FLIPADST:     rowTx = Tx1DType.FLIPADST; colTx = Tx1DType.ADST; break;
        case TxType.FLIPADST_FLIPADST: rowTx = Tx1DType.FLIPADST; colTx = Tx1DType.FLIPADST; break;
        case TxType.IDTX:              rowTx = Tx1DType.IDTX;     colTx = Tx1DType.IDTX; break;
        case TxType.V_DCT:             rowTx = Tx1DType.IDTX;     colTx = Tx1DType.DCT; break;
        case TxType.H_DCT:             rowTx = Tx1DType.DCT;      colTx = Tx1DType.IDTX; break;
        case TxType.V_ADST:            rowTx = Tx1DType.IDTX;     colTx = Tx1DType.ADST; break;
        case TxType.H_ADST:            rowTx = Tx1DType.ADST;     colTx = Tx1DType.IDTX; break;
    }
}

void fwdTx2D16x16(TxType tx, const(int)[256]* residual, int[256]* coeff) {
    Tx1DType rowTx, colTx;
    getTx1DKinds(tx, rowTx, colTx);

    int4[16][4] stripsA = void;
    int4[16][4] stripsB = void;

    // Load 16x16 residual scaled << 2 for fixed-point precision
    for (int strip = 0; strip < 4; ++strip) {
        for (int r = 0; r < 16; ++r) {
            int4 v;
            foreach (k; 0 .. 4) {
                v[k] = (*residual)[r * 16 + strip * 4 + k] << 2;
            }
            stripsA[strip][r] = v;
        }
    }

    // Column transform (4 columns at a time across 4 strips)
    for (int strip = 0; strip < 4; ++strip) {
        apply1DFwd(colTx, &stripsA[strip][0], &stripsB[strip][0]);
    }

    // Transpose
    transpose16x16(&stripsB[0], &stripsA[0]);

    // Row transform
    for (int strip = 0; strip < 4; ++strip) {
        apply1DFwd(rowTx, &stripsA[strip][0], &stripsB[strip][0]);
    }

    // Transpose back and store coefficients
    transpose16x16(&stripsB[0], &stripsA[0]);
    for (int strip = 0; strip < 4; ++strip) {
        for (int r = 0; r < 16; ++r) {
            int4 v = stripsA[strip][r];
            foreach (k; 0 .. 4) {
                (*coeff)[r * 16 + strip * 4 + k] = (v[k] + (v[k] >= 0 ? 1 : -1)) / 2;
            }
        }
    }
}

void invTx2D16x16(TxType tx, const(int)[256]* coeff, int[256]* recon) {
    Tx1DType rowTx, colTx;
    getTx1DKinds(tx, rowTx, colTx);

    int4[16][4] stripsA = void;
    int4[16][4] stripsB = void;

    for (int strip = 0; strip < 4; ++strip) {
        for (int r = 0; r < 16; ++r) {
            int4 v;
            foreach (k; 0 .. 4) {
                v[k] = (*coeff)[r * 16 + strip * 4 + k] << 1;
            }
            stripsA[strip][r] = v;
        }
    }

    // Transpose -> inverse row transform
    transpose16x16(&stripsA[0], &stripsB[0]);
    for (int strip = 0; strip < 4; ++strip) {
        apply1DInv(rowTx, &stripsB[strip][0], &stripsA[strip][0]);
    }

    // Transpose -> inverse col transform
    transpose16x16(&stripsA[0], &stripsB[0]);
    for (int strip = 0; strip < 4; ++strip) {
        apply1DInv(colTx, &stripsB[strip][0], &stripsA[strip][0]);
    }

    for (int strip = 0; strip < 4; ++strip) {
        for (int r = 0; r < 16; ++r) {
            int4 v = stripsA[strip][r];
            foreach (k; 0 .. 4) {
                int val = v[k];
                (*recon)[r * 16 + strip * 4 + k] = (val + (val >= 0 ? 2 : -2)) / 4;
            }
        }
    }
}
