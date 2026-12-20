module gemm;

import morton;

const uint MAX_DIM = 256;
const uint MAX_ELEMS = MAX_DIM * MAX_DIM;

// Lookup table for bit-interleaved Morton offsets inside an 8x8 tile
const uint[64] MORTON_8 = {
     0,  1,  4,  5, 16, 17, 20, 21,
     2,  3,  6,  7, 18, 19, 22, 23,
     8,  9, 12, 13, 24, 25, 28, 29,
    10, 11, 14, 15, 26, 27, 30, 31,
    32, 33, 36, 37, 48, 49, 52, 53,
    34, 35, 38, 39, 50, 51, 54, 55,
    40, 41, 44, 45, 56, 57, 60, 61,
    42, 43, 46, 47, 58, 59, 62, 63
};

struct GemmWorkspace {
    double[MAX_ELEMS] za;
    double[MAX_ELEMS] zb;
    double[MAX_ELEMS] zc;
    double[MAX_ELEMS] zc_init;
    double[64 * 64] ref_a;
    double[64 * 64] ref_b;
    double[64 * 64] ref_c;
    double[64 * 64] tmp_c;
    double[MAX_DIM] v_probe;
    double[MAX_DIM] tmp1;
    double[MAX_DIM] tmp2;
    double[MAX_DIM] tmp3;
}

// Leaf 8x8 kernel operating directly on contiguous 64-element Morton quadrants:
// C += alpha * A * B
fn void z_gemm_leaf8(double* a, double* b, double* c, double alpha) {
    double[64] ta;
    double[64] tb;
    double[64] tc;
    for (uint i = 0; i < 8; i++) {
        uint row_off = i * 8;
        for (uint j = 0; j < 8; j++) {
            uint m_idx = MORTON_8[row_off + j];
            ta[row_off + j] = a[m_idx];
            tb[row_off + j] = b[m_idx];
            tc[row_off + j] = c[m_idx];
        }
    }

    for (uint i = 0; i < 8; i++) {
        uint ioff = i * 8;
        for (uint k = 0; k < 8; k++) {
            double aik = alpha * ta[ioff + k];
            uint koff = k * 8;
            for (uint j = 0; j < 8; j++) {
                tc[ioff + j] += aik * tb[koff + j];
            }
        }
    }

    for (uint i = 0; i < 8; i++) {
        uint row_off = i * 8;
        for (uint j = 0; j < 8; j++) {
            c[MORTON_8[row_off + j]] = tc[row_off + j];
        }
    }
}

// Cache-oblivious recursive Z-order GEMM: C += alpha * A * B
// Because A, B, C are in bit-interleaved Morton Z-order, the 4 quadrants of a
// dim x dim matrix are contiguous at offsets 0, q2, 2*q2, 3*q2 where q2 = (dim/2)^2.
fn void z_gemm_rec(double* a, double* b, double* c, uint dim, double alpha) {
    if (dim <= 8) {
        z_gemm_leaf8(a, b, c, alpha);
        return;
    }

    uint half = dim >> 1;
    uint q2 = half * half;

    double* a00 = a;
    double* a01 = a + q2;
    double* a10 = a + 2 * q2;
    double* a11 = a + 3 * q2;

    double* b00 = b;
    double* b01 = b + q2;
    double* b10 = b + 2 * q2;
    double* b11 = b + 3 * q2;

    double* c00 = c;
    double* c01 = c + q2;
    double* c10 = c + 2 * q2;
    double* c11 = c + 3 * q2;

    // 8 recursive quadrant products in Z-curve traversal order
    z_gemm_rec(a00, b00, c00, half, alpha);
    z_gemm_rec(a01, b10, c00, half, alpha);

    z_gemm_rec(a00, b01, c01, half, alpha);
    z_gemm_rec(a01, b11, c01, half, alpha);

    z_gemm_rec(a10, b00, c10, half, alpha);
    z_gemm_rec(a11, b10, c10, half, alpha);

    z_gemm_rec(a10, b01, c11, half, alpha);
    z_gemm_rec(a11, b11, c11, half, alpha);
}

fn void z_gemm(double* a, double* b, double* c, uint dim, double alpha, double beta) {
    uint total = dim * dim;
    if (beta == 0.0) {
        for (uint i = 0; i < total; i++) c[i] = 0.0;
    } else if (beta != 1.0) {
        for (uint i = 0; i < total; i++) c[i] *= beta;
    }
    z_gemm_rec(a, b, c, dim, alpha);
}

fn void ref_gemm_rowmajor(double* a, double* b, double* c, uint m, uint n, uint k, double alpha, double beta) {
    for (uint i = 0; i < m; i++) {
        for (uint j = 0; j < n; j++) {
            double sum = 0.0;
            for (uint p = 0; p < k; p++) {
                sum += a[i * k + p] * b[p * n + j];
            }
            c[i * n + j] = alpha * sum + beta * c[i * n + j];
        }
    }
}
