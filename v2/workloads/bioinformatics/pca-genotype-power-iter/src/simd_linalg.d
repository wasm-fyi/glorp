module simd_linalg;

import core.simd;
import ldc.intrinsics;
import genotype;

@nogc nothrow:

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float hsum4(float4 v) {
    return (v[0] + v[1]) + (v[2] + v[3]);
}

float dotSimd(const(float)* a, const(float)* b, size_t n) {
    const(float4)* va = cast(const(float4)*)a;
    const(float4)* vb = cast(const(float4)*)b;
    size_t vCount = n >> 2;
    float4 acc0 = [0.0f, 0.0f, 0.0f, 0.0f];
    float4 acc1 = [0.0f, 0.0f, 0.0f, 0.0f];

    size_t i = 0;
    for (; i + 1 < vCount; i += 2) {
        acc0 += va[i] * vb[i];
        acc1 += va[i + 1] * vb[i + 1];
    }
    if (i < vCount) {
        acc0 += va[i] * vb[i];
    }
    return hsum4(acc0 + acc1);
}

void axpySimd(float* y, const(float)* x, float alpha, size_t n) {
    float4* vy = cast(float4*)y;
    const(float4)* vx = cast(const(float4)*)x;
    float4 a4 = splat4(alpha);
    size_t vCount = n >> 2;
    for (size_t i = 0; i < vCount; ++i) {
        vy[i] += vx[i] * a4;
    }
}

void scaleSimd(float* x, float alpha, size_t n) {
    float4* vx = cast(float4*)x;
    float4 a4 = splat4(alpha);
    size_t vCount = n >> 2;
    for (size_t i = 0; i < vCount; ++i) {
        vx[i] *= a4;
    }
}

/// Computes W = X^T * U across P subspace columns simultaneously.
/// Each individual row of X (N_IND x M_SNPS) is unpacked & standardized on the fly.
void matTVecBlockStd(
    const(GenotypePanel)* gp,
    const(float)* U, // N_IND x P (column-major: col p at U + p * N_IND)
    float* W,        // M_SNPS x P (column-major: col p at W + p * M_SNPS)
    size_t P,
    float4* rowScratch4
) {
    for (size_t p = 0; p < P; ++p) {
        float* wp = W + p * M_SNPS;
        for (size_t j = 0; j < M_SNPS; ++j) {
            wp[j] = 0.0f;
        }
    }

    for (size_t i = 0; i < N_IND; ++i) {
        unpackAndStandardizeRow(gp, i, rowScratch4);
        const(float)* rowF = cast(const(float)*)rowScratch4;
        for (size_t p = 0; p < P; ++p) {
            float uip = U[p * N_IND + i];
            axpySimd(W + p * M_SNPS, rowF, uip, M_SNPS);
        }
    }
}

/// Computes U = X * W across P subspace columns using SIMD128 dot products on standardized rows.
void matVecBlockStd(
    const(GenotypePanel)* gp,
    const(float)* W, // M_SNPS x P (column-major)
    float* U,        // N_IND x P (column-major)
    size_t P,
    float4* rowScratch4
) {
    for (size_t i = 0; i < N_IND; ++i) {
        unpackAndStandardizeRow(gp, i, rowScratch4);
        const(float)* rowF = cast(const(float)*)rowScratch4;
        for (size_t p = 0; p < P; ++p) {
            U[p * N_IND + i] = dotSimd(rowF, W + p * M_SNPS, M_SNPS);
        }
    }
}

/// Single-vector matvec Y = X^T * (X * v) for Rayleigh residual verification
void applyGramStd(
    const(GenotypePanel)* gp,
    const(float)* v, // M_SNPS
    float* y,        // M_SNPS
    float4* rowScratch4
) {
    for (size_t j = 0; j < M_SNPS; ++j) {
        y[j] = 0.0f;
    }
    for (size_t i = 0; i < N_IND; ++i) {
        unpackAndStandardizeRow(gp, i, rowScratch4);
        const(float)* rowF = cast(const(float)*)rowScratch4;
        float dot = dotSimd(rowF, v, M_SNPS);
        axpySimd(y, rowF, dot, M_SNPS);
    }
}

/// Double Modified Gram-Schmidt orthonormalization of column-major matrix Q (rows x cols)
void orthonormalizeMGS2(float* Q, size_t rows, size_t cols) {
    for (size_t j = 0; j < cols; ++j) {
        float* qj = Q + j * rows;
        // Two passes of Modified Gram-Schmidt for numerical stability
        for (int pass = 0; pass < 2; ++pass) {
            for (size_t k = 0; k < j; ++k) {
                const(float)* qk = Q + k * rows;
                float r = dotSimd(qk, qj, rows);
                axpySimd(qj, qk, -r, rows);
            }
        }
        float nrm = llvm_sqrt(dotSimd(qj, qj, rows));
        if (nrm > 1e-12f) {
            scaleSimd(qj, 1.0f / nrm, rows);
        }
    }
}
