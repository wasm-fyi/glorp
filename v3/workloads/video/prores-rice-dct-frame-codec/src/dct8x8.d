module dct8x8;

import types;

// Progressive zigzag scan order (SMPTE RDD 36)
immutable ubyte[64] PRORES_PROG_SCAN = [
     0,  1,  8,  9,  2,  3, 10, 11,
    16, 17, 24, 25, 18, 19, 26, 27,
     4,  5, 12, 13,  6,  7, 14, 15,
    20, 21, 28, 29, 22, 23, 30, 31,
    32, 33, 40, 41, 34, 35, 42, 43,
    48, 49, 56, 57, 50, 51, 58, 59,
    36, 37, 44, 45, 38, 39, 46, 47,
    52, 53, 60, 61, 54, 55, 62, 63
];

// Standard ProRes 422 8x8 luma & chroma quantization matrices
immutable int[64] PRORES_LUMA_QMAT = [
     4,  7,  9, 11, 13, 14, 15, 63,
     7,  7, 11, 12, 14, 15, 63, 63,
     9, 11, 13, 14, 15, 63, 63, 63,
    11, 11, 13, 14, 63, 63, 63, 63,
    11, 13, 14, 63, 63, 63, 63, 63,
    13, 14, 63, 63, 63, 63, 63, 63,
    13, 63, 63, 63, 63, 63, 63, 63,
    63, 63, 63, 63, 63, 63, 63, 63
];

immutable int[64] PRORES_CHROMA_QMAT = [
     4,  7,  9, 11, 13, 14, 63, 63,
     7,  7, 11, 12, 14, 63, 63, 63,
     9, 11, 13, 14, 63, 63, 63, 63,
    11, 11, 13, 14, 63, 63, 63, 63,
    11, 13, 14, 63, 63, 63, 63, 63,
    13, 14, 63, 63, 63, 63, 63, 63,
    13, 63, 63, 63, 63, 63, 63, 63,
    63, 63, 63, 63, 63, 63, 63, 63
];

struct DctTables {
    float[64] dct_basis;
    float[64] idct_basis;
}

void initDctTables(DctTables* t) {
    immutable double PI = 3.14159265358979323846;
    double invSqrt2 = 1.0 / sqrt(2.0);
    for (int u = 0; u < 8; u++) {
        double alpha = (u == 0) ? (0.5 * invSqrt2) : 0.5;
        for (int x = 0; x < 8; x++) {
            double c = alpha * cos((PI * (2.0 * x + 1.0) * u) / 16.0);
            t.dct_basis[u * 8 + x] = cast(float)c;
            t.idct_basis[x * 8 + u] = cast(float)c;
        }
    }
}

void quantizeBlock(const(int)* dct, const(int)* qmat, int qscale, int* qout) {
    for (int i = 0; i < 64; i++) {
        int q = (qmat[i] * qscale) >> 1;
        if (q < 1) q = 1;
        int c = dct[i];
        if (c >= 0) {
            qout[i] = (c + (q >> 1)) / q;
        } else {
            qout[i] = -((-c + (q >> 1)) / q);
        }
    }
}

void dequantizeBlock(const(int)* qin, const(int)* qmat, int qscale, int* dct_out) {
    for (int i = 0; i < 64; i++) {
        int q = (qmat[i] * qscale) >> 1;
        if (q < 1) q = 1;
        dct_out[i] = qin[i] * q;
    }
}
