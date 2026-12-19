module winograd;

import linalg_base;

extern(C) @nogc nothrow:

enum uint BASE_THRESHOLD = 32;
enum uint ARENA_DOUBLES = 524288; // 4 MiB scratch arena

__gshared double[ARENA_DOUBLES] g_arena = 0.0;
__gshared uint g_arena_top = 0;

void arena_reset() {
    g_arena_top = 0;
}

private double* arena_alloc(uint count) {
    uint prev = g_arena_top;
    uint next = prev + count;
    if (next > ARENA_DOUBLES) {
        assert(0);
    }
    g_arena_top = next;
    return g_arena.ptr + prev;
}

/// Recursive Strassen-Winograd GEMM (15 additions, 7 products) down to 32x32 base kernel.
void strassen_winograd_gemm(
    const(double)* a, uint lda,
    const(double)* b, uint ldb,
    double* c, uint ldc,
    uint n)
{
    if (n <= BASE_THRESHOLD || (n & 1) != 0) {
        gemm_base_strided(a, lda, b, ldb, c, ldc, n);
        return;
    }

    const uint h = n >> 1;
    const uint block_elems = h * h;
    const uint saved_top = g_arena_top;

    // Quadrant pointers
    const(double)* a11 = a;
    const(double)* a12 = a + h;
    const(double)* a21 = a + h * lda;
    const(double)* a22 = a21 + h;

    const(double)* b11 = b;
    const(double)* b12 = b + h;
    const(double)* b21 = b + h * ldb;
    const(double)* b22 = b21 + h;

    double* c11 = c;
    double* c12 = c + h;
    double* c21 = c + h * ldc;
    double* c22 = c21 + h;

    // Allocate compact Winograd scratch buffers (9 * h^2 doubles at this level)
    double* s1 = arena_alloc(block_elems);
    double* s2 = arena_alloc(block_elems);
    double* s3 = arena_alloc(block_elems);
    double* s4 = arena_alloc(block_elems);
    double* t1 = arena_alloc(block_elems);
    double* t2 = arena_alloc(block_elems);
    double* t3 = arena_alloc(block_elems);
    double* t4 = arena_alloc(block_elems);
    double* ptmp = arena_alloc(block_elems);
    double* u2 = arena_alloc(block_elems);

    // S1..S4 and T1..T4 (8 additions/subtractions)
    mat_add_strided(a21, lda, a22, lda, s1, h, h);
    mat_sub_strided(s1, h, a11, lda, s2, h, h);
    mat_sub_strided(a11, lda, a21, lda, s3, h, h);
    mat_sub_strided(a12, lda, s2, h, s4, h, h);

    mat_sub_strided(b12, ldb, b11, ldb, t1, h, h);
    mat_sub_strided(b22, ldb, t1, h, t2, h, h);
    mat_sub_strided(b22, ldb, b12, ldb, t3, h, h);
    mat_sub_strided(t2, h, b21, ldb, t4, h, h);

    // P1 = A11 * B11 -> store in c11 temporarily
    strassen_winograd_gemm(a11, lda, b11, ldb, c11, ldc, h);

    // P2 = A12 * B21 -> ptmp; C11 = P1 + P2
    strassen_winograd_gemm(a12, lda, b21, ldb, ptmp, h, h);
    // Save P1 into c22 temporarily while forming C11 = P1 + P2? Wait: U2 = P1 + P6 needs P1!
    // Copy P1 into u2 before overwriting c11 with P1 + P2.
    for (uint i = 0; i < h; i++) {
        double* c11r = c11 + i * ldc;
        double* u2r = u2 + i * h;
        const(double)* pr = ptmp + i * h;
        for (uint j = 0; j < h; j++) {
            double p1v = c11r[j];
            u2r[j] = p1v;
            c11r[j] = p1v + pr[j]; // C11 = U1 = P1 + P2 finalized
        }
    }

    // P6 = S2 * T2 -> ptmp; U2 = P1 + P6 (accumulated in u2)
    strassen_winograd_gemm(s2, h, t2, h, ptmp, h, h);
    for (uint i = 0; i < block_elems; i++) {
        u2[i] += ptmp[i];
    }

    // P5 = S1 * T1 -> s2 (s2 is no longer needed as an input); U4 = U2 + P5 -> store in c12
    strassen_winograd_gemm(s1, h, t1, h, s2, h, h);
    mat_add_strided(u2, h, s2, h, c12, ldc, h);

    // P3 = S4 * B22 -> ptmp; C12 = U5 = U4 + P3 finalized
    strassen_winograd_gemm(s4, h, b22, ldb, ptmp, h, h);
    mat_add_strided(c12, ldc, ptmp, h, c12, ldc, h);

    // P7 = S3 * T3 -> ptmp; U3 = U2 + P7 (into u2)
    strassen_winograd_gemm(s3, h, t3, h, ptmp, h, h);
    for (uint i = 0; i < block_elems; i++) {
        u2[i] += ptmp[i];
    }

    // C22 = U7 = U3 + P5 finalized (s2 still holds P5)
    mat_add_strided(u2, h, s2, h, c22, ldc, h);

    // P4 = A22 * T4 -> ptmp; C21 = U6 = U3 - P4 finalized
    strassen_winograd_gemm(a22, lda, t4, h, ptmp, h, h);
    mat_sub_strided(u2, h, ptmp, h, c21, ldc, h);

    g_arena_top = saved_top;
}
