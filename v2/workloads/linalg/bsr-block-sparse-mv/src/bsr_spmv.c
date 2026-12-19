#include "bsr.h"

/* Helper: 4x4 register-tiled transpose + horizontal sum of 4 dot-product lanes:
 * Given r0 = [a00*x0, a01*x1, a02*x2, a03*x3],
 *       r1 = [a10*x0, a11*x1, a12*x2, a13*x3],
 *       r2 = [a20*x0, a21*x1, a22*x2, a23*x3],
 *       r3 = [a30*x0, a31*x1, a32*x2, a33*x3],
 * returns [sum(r0), sum(r1), sum(r2), sum(r3)] using in-register 4x4 transpose. */
static inline v128_t hsum_4x4_tile(v128_t r0, v128_t r1, v128_t r2, v128_t r3) {
    v128_t t0 = wasm_i32x4_shuffle(r0, r1, 0, 1, 4, 5);
    v128_t t1 = wasm_i32x4_shuffle(r0, r1, 2, 3, 6, 7);
    v128_t t2 = wasm_i32x4_shuffle(r2, r3, 0, 1, 4, 5);
    v128_t t3 = wasm_i32x4_shuffle(r2, r3, 2, 3, 6, 7);

    v128_t c0 = wasm_i32x4_shuffle(t0, t2, 0, 2, 4, 6);
    v128_t c1 = wasm_i32x4_shuffle(t0, t2, 1, 3, 5, 7);
    v128_t c2 = wasm_i32x4_shuffle(t1, t3, 0, 2, 4, 6);
    v128_t c3 = wasm_i32x4_shuffle(t1, t3, 1, 3, 5, 7);

    return wasm_f32x4_add(wasm_f32x4_add(c0, c1), wasm_f32x4_add(c2, c3));
}

void bsr4_spmv_simd(const Bsr4Matrix *A, float alpha, const float *x, float beta, float *y) {
    const int32_t nb = A->n_block_rows;
    const int32_t *rp = A->row_ptr;
    const int32_t *ci = A->col_idx;
    const float *vals = A->vals;
    const v128_t valpha = wasm_f32x4_splat(alpha);
    const v128_t vbeta = wasm_f32x4_splat(beta);

    for (int32_t i = 0; i < nb; ++i) {
        v128_t acc0 = wasm_f32x4_splat(0.0f);
        v128_t acc1 = wasm_f32x4_splat(0.0f);
        v128_t acc2 = wasm_f32x4_splat(0.0f);
        v128_t acc3 = wasm_f32x4_splat(0.0f);

        int32_t start = rp[i];
        int32_t end = rp[i + 1];
        for (int32_t k = start; k < end; ++k) {
            const float *blk = vals + (size_t)k * BSR_BLOCK_SZ;
            const v128_t vx = wasm_v128_load(x + (size_t)ci[k] * 4u);

            v128_t m0 = wasm_v128_load(blk + 0);
            v128_t m1 = wasm_v128_load(blk + 4);
            v128_t m2 = wasm_v128_load(blk + 8);
            v128_t m3 = wasm_v128_load(blk + 12);

            acc0 = wasm_f32x4_add(acc0, wasm_f32x4_mul(m0, vx));
            acc1 = wasm_f32x4_add(acc1, wasm_f32x4_mul(m1, vx));
            acc2 = wasm_f32x4_add(acc2, wasm_f32x4_mul(m2, vx));
            acc3 = wasm_f32x4_add(acc3, wasm_f32x4_mul(m3, vx));
        }

        v128_t sum = hsum_4x4_tile(acc0, acc1, acc2, acc3);
        v128_t vy = wasm_v128_load(y + (size_t)i * 4u);
        v128_t out = wasm_f32x4_add(wasm_f32x4_mul(valpha, sum), wasm_f32x4_mul(vbeta, vy));
        wasm_v128_store(y + (size_t)i * 4u, out);
    }
}

void bsr4_spmv_scalar(const Bsr4Matrix *A, float alpha, const float *x, float beta, float *y) {
    const int32_t nb = A->n_block_rows;
    const int32_t *rp = A->row_ptr;
    const int32_t *ci = A->col_idx;
    const float *vals = A->vals;

    for (int32_t i = 0; i < nb; ++i) {
        float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        for (int32_t k = rp[i]; k < rp[i + 1]; ++k) {
            const float *blk = vals + (size_t)k * BSR_BLOCK_SZ;
            const float *xj = x + (size_t)ci[k] * 4u;
            for (int r = 0; r < 4; ++r) {
                acc[r] += blk[r * 4 + 0] * xj[0]
                        + blk[r * 4 + 1] * xj[1]
                        + blk[r * 4 + 2] * xj[2]
                        + blk[r * 4 + 3] * xj[3];
            }
        }
        float *yi = y + (size_t)i * 4u;
        for (int r = 0; r < 4; ++r) {
            yi[r] = alpha * acc[r] + beta * yi[r];
        }
    }
}

void bsr4_apply_diag_inv_simd(const Bsr4Matrix *A, const float *x, float *y) {
    const int32_t nb = A->n_block_rows;
    const float *dinv = A->diag_inv;
    for (int32_t i = 0; i < nb; ++i) {
        const float *blk = dinv + (size_t)i * BSR_BLOCK_SZ;
        v128_t vx = wasm_v128_load(x + (size_t)i * 4u);
        v128_t r0 = wasm_f32x4_mul(wasm_v128_load(blk + 0), vx);
        v128_t r1 = wasm_f32x4_mul(wasm_v128_load(blk + 4), vx);
        v128_t r2 = wasm_f32x4_mul(wasm_v128_load(blk + 8), vx);
        v128_t r3 = wasm_f32x4_mul(wasm_v128_load(blk + 12), vx);
        wasm_v128_store(y + (size_t)i * 4u, hsum_4x4_tile(r0, r1, r2, r3));
    }
}

float bsr4_vec_dot_simd(const float *a, const float *b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float s = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)
            + wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
    for (; i < n; ++i) s += a[i] * b[i];
    return s;
}

void bsr4_vec_axpy_simd(float *y, float alpha, const float *x, int32_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f32x4_add(vy, wasm_f32x4_mul(va, vx)));
    }
    for (; i < n; ++i) y[i] += alpha * x[i];
}
