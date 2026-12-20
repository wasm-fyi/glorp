#include "poly.h"
#include "xxhash.h"
#include <wasm_simd128.h>

void poly_zero(TuttePoly *p) {
    p->max_x = 0;
    p->max_y = 0;
    v128_t z = wasm_i64x2_splat(0);
    int64_t *flat = &p->c[0][0];
    for (uint32_t i = 0; i < POLY_DIM * POLY_DIM; i += 2) {
        wasm_v128_store(&flat[i], z);
    }
}

void poly_one(TuttePoly *p) {
    poly_zero(p);
    p->c[0][0] = 1;
}

void poly_copy(TuttePoly *dst, const TuttePoly *src) {
    dst->max_x = src->max_x;
    dst->max_y = src->max_y;
    v128_t z = wasm_i64x2_splat(0);
    for (uint32_t ix = 0; ix <= src->max_x; ix++) {
        uint32_t cols = (uint32_t)src->max_y + 1u;
        uint32_t jy = 0;
        for (; jy + 1 < cols; jy += 2) {
            v128_t v = wasm_v128_load(&src->c[ix][jy]);
            wasm_v128_store(&dst->c[ix][jy], v);
        }
        if (jy < cols) {
            dst->c[ix][jy] = src->c[ix][jy];
            jy++;
        }
        for (; jy + 1 < POLY_DIM; jy += 2) {
            wasm_v128_store(&dst->c[ix][jy], z);
        }
        if (jy < POLY_DIM) dst->c[ix][jy] = 0;
    }
    for (uint32_t ix = (uint32_t)src->max_x + 1u; ix < POLY_DIM; ix++) {
        for (uint32_t jy = 0; jy < POLY_DIM; jy += 2) {
            wasm_v128_store(&dst->c[ix][jy], z);
        }
    }
}

void poly_add(TuttePoly *dst, const TuttePoly *a, const TuttePoly *b) {
    poly_copy(dst, a);
    poly_add_inplace(dst, b);
}

void poly_add_inplace(TuttePoly *dst, const TuttePoly *src) {
    uint32_t mx = src->max_x;
    uint32_t my = src->max_y;
    if (mx > dst->max_x) dst->max_x = (uint8_t)mx;
    if (my > dst->max_y) dst->max_y = (uint8_t)my;

    uint32_t cols_even = ((my + 2u) & ~1u);
    if (cols_even > POLY_DIM) cols_even = POLY_DIM;

    for (uint32_t ix = 0; ix <= mx; ix++) {
        for (uint32_t jy = 0; jy < cols_even; jy += 2) {
            v128_t va = wasm_v128_load(&dst->c[ix][jy]);
            v128_t vb = wasm_v128_load(&src->c[ix][jy]);
            wasm_v128_store(&dst->c[ix][jy], wasm_i64x2_add(va, vb));
        }
    }
}

void poly_shift_xy(TuttePoly *dst, const TuttePoly *src, uint32_t sx, uint32_t sy) {
    poly_zero(dst);
    uint32_t mx = src->max_x;
    uint32_t my = src->max_y;
    for (uint32_t ix = 0; ix <= mx; ix++) {
        uint32_t nx = ix + sx;
        if (nx >= POLY_DIM) continue;
        for (uint32_t jy = 0; jy <= my; jy++) {
            uint32_t ny = jy + sy;
            if (ny >= POLY_DIM) continue;
            int64_t val = src->c[ix][jy];
            if (val != 0) {
                dst->c[nx][ny] = val;
                if (nx > dst->max_x) dst->max_x = (uint8_t)nx;
                if (ny > dst->max_y) dst->max_y = (uint8_t)ny;
            }
        }
    }
}

void poly_mul(TuttePoly *dst, const TuttePoly *a, const TuttePoly *b) {
    poly_zero(dst);
    for (uint32_t ax = 0; ax <= a->max_x; ax++) {
        for (uint32_t ay = 0; ay <= a->max_y; ay++) {
            int64_t av = a->c[ax][ay];
            if (av == 0) continue;
            v128_t v_av = wasm_i64x2_splat(av);
            for (uint32_t bx = 0; bx <= b->max_x; bx++) {
                uint32_t nx = ax + bx;
                if (nx >= POLY_DIM) continue;
                uint32_t by = 0;
                uint32_t b_lim = b->max_y + 1u;
                for (; by + 1 < b_lim; by += 2) {
                    uint32_t ny = ay + by;
                    if (ny + 1 < POLY_DIM) {
                        v128_t vb = wasm_v128_load(&b->c[bx][by]);
                        v128_t prod = wasm_i64x2_mul(v_av, vb);
                        v128_t cur = wasm_v128_load(&dst->c[nx][ny]);
                        wasm_v128_store(&dst->c[nx][ny], wasm_i64x2_add(cur, prod));
                    } else {
                        if (ny < POLY_DIM) dst->c[nx][ny] += av * b->c[bx][by];
                        if (ny + 1 < POLY_DIM) dst->c[nx][ny + 1] += av * b->c[bx][by + 1];
                    }
                }
                if (by < b_lim) {
                    uint32_t ny = ay + by;
                    if (ny < POLY_DIM) dst->c[nx][ny] += av * b->c[bx][by];
                }
                if (nx > dst->max_x) dst->max_x = (uint8_t)nx;
                uint32_t max_ny = ay + b->max_y;
                if (max_ny >= POLY_DIM) max_ny = POLY_DIM - 1u;
                if (max_ny > dst->max_y) dst->max_y = (uint8_t)max_ny;
            }
        }
    }
}

/* dst += (y + y^2 + ... + y^(k-1)) * src */
void poly_add_y_sum_mul(TuttePoly *dst, const TuttePoly *src, uint32_t k_parallel) {
    for (uint32_t p = 1; p < k_parallel; p++) {
        for (uint32_t ix = 0; ix <= src->max_x; ix++) {
            for (uint32_t jy = 0; jy <= src->max_y; jy++) {
                uint32_t ny = jy + p;
                if (ny >= POLY_DIM) continue;
                int64_t val = src->c[ix][jy];
                if (val != 0) {
                    dst->c[ix][ny] += val;
                    if (ix > dst->max_x) dst->max_x = (uint8_t)ix;
                    if (ny > dst->max_y) dst->max_y = (uint8_t)ny;
                }
            }
        }
    }
}

int64_t poly_eval(const TuttePoly *p, int64_t x, int64_t y) {
    int64_t res = 0;
    for (int32_t ix = (int32_t)p->max_x; ix >= 0; ix--) {
        int64_t row = 0;
        for (int32_t jy = (int32_t)p->max_y; jy >= 0; jy--) {
            row = row * y + p->c[ix][jy];
        }
        res = res * x + row;
    }
    return res;
}

uint64_t poly_hash(const TuttePoly *p, uint64_t seed) {
    uint64_t h = seed;
    for (uint32_t ix = 0; ix <= p->max_x; ix++) {
        h = XXH64(&p->c[ix][0], ((uint32_t)p->max_y + 1u) * sizeof(int64_t), h ^ (ix + 1u));
    }
    return h;
}
