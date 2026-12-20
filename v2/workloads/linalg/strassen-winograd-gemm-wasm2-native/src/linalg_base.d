module linalg_base;

import core.volatile : volatileStore;

extern(C) @nogc nothrow:

void* memset(void* dst, int val, size_t count) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < count; i++) {
        volatileStore(p + i, b);
    }
    return dst;
}

/// Blocked 32x32 base GEMM kernel: C = A * B with arbitrary row strides.
/// Uses cache-friendly i-k-j order with 4-way unrolled inner accumulation.
void gemm_base_strided(
    const(double)* a, uint lda,
    const(double)* b, uint ldb,
    double* c, uint ldc,
    uint n)
{
    for (uint i = 0; i < n; i++) {
        double* crow = c + i * ldc;
        for (uint j = 0; j < n; j++) {
            crow[j] = 0.0;
        }
        const(double)* arow = a + i * lda;
        uint k = 0;
        for (; k + 3 < n; k += 4) {
            double a0 = arow[k];
            double a1 = arow[k + 1];
            double a2 = arow[k + 2];
            double a3 = arow[k + 3];
            const(double)* b0 = b + (k + 0) * ldb;
            const(double)* b1 = b + (k + 1) * ldb;
            const(double)* b2 = b + (k + 2) * ldb;
            const(double)* b3 = b + (k + 3) * ldb;
            for (uint j = 0; j < n; j++) {
                crow[j] += a0 * b0[j] + a1 * b1[j] + a2 * b2[j] + a3 * b3[j];
            }
        }
        for (; k < n; k++) {
            double ak = arow[k];
            const(double)* bk = b + k * ldb;
            for (uint j = 0; j < n; j++) {
                crow[j] += ak * bk[j];
            }
        }
    }
}

/// Reference dense GEMM for golden verification.
void gemm_naive(const(double)* a, const(double)* b, double* c, uint n) {
    for (uint i = 0; i < n; i++) {
        for (uint j = 0; j < n; j++) {
            double sum = 0.0;
            for (uint k = 0; k < n; k++) {
                sum += a[i * n + k] * b[k * n + j];
            }
            c[i * n + j] = sum;
        }
    }
}

void mat_add_strided(
    const(double)* a, uint lda,
    const(double)* b, uint ldb,
    double* dst, uint ldd,
    uint n)
{
    for (uint i = 0; i < n; i++) {
        const(double)* ar = a + i * lda;
        const(double)* br = b + i * ldb;
        double* dr = dst + i * ldd;
        for (uint j = 0; j < n; j++) {
            dr[j] = ar[j] + br[j];
        }
    }
}

void mat_sub_strided(
    const(double)* a, uint lda,
    const(double)* b, uint ldb,
    double* dst, uint ldd,
    uint n)
{
    for (uint i = 0; i < n; i++) {
        const(double)* ar = a + i * lda;
        const(double)* br = b + i * ldb;
        double* dr = dst + i * ldd;
        for (uint j = 0; j < n; j++) {
            dr[j] = ar[j] - br[j];
        }
    }
}
