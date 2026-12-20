#include <stdint.h>
#include <wasm_simd128.h>

/* 2x2 max-pooling of uint8 likelihood grid using SIMD128 wasm_u8x16_max */
void csm_maxpool_2x2_simd(const uint8_t *src, uint8_t *dst, int32_t src_dim) {
    int32_t dst_dim = src_dim >> 1;
    const v128_t shuffle_even = wasm_i8x16_const(0, 2, 4, 6, 8, 10, 12, 14, -1, -1, -1, -1, -1, -1, -1, -1);
    const v128_t shuffle_odd  = wasm_i8x16_const(1, 3, 5, 7, 9, 11, 13, 15, -1, -1, -1, -1, -1, -1, -1, -1);

    for (int32_t dy = 0; dy < dst_dim; ++dy) {
        const uint8_t *r0 = src + (dy * 2) * src_dim;
        const uint8_t *r1 = src + (dy * 2 + 1) * src_dim;
        uint8_t *out = dst + dy * dst_dim;

        int32_t dx = 0;
        for (; dx + 8 <= dst_dim; dx += 8) {
            int32_t sx = dx * 2;
            v128_t v0 = wasm_v128_load(r0 + sx);
            v128_t v1 = wasm_v128_load(r1 + sx);
            v128_t vmax_row = wasm_u8x16_max(v0, v1);
            v128_t evens = wasm_i8x16_swizzle(vmax_row, shuffle_even);
            v128_t odds  = wasm_i8x16_swizzle(vmax_row, shuffle_odd);
            v128_t pooled = wasm_u8x16_max(evens, odds);
            wasm_v128_store64_lane(out + dx, pooled, 0);
        }
        for (; dx < dst_dim; ++dx) {
            int32_t sx = dx * 2;
            uint8_t a = r0[sx] > r0[sx + 1] ? r0[sx] : r0[sx + 1];
            uint8_t b = r1[sx] > r1[sx + 1] ? r1[sx] : r1[sx + 1];
            out[dx] = a > b ? a : b;
        }
    }
}

/* Rotate 2D scan points and convert to integer grid cell offsets using SIMD128 + saturating fptoint */
void csm_rotate_scan_simd(
    const float *lx,
    const float *ly,
    int32_t n,
    float cos_t,
    float sin_t,
    float inv_res,
    int32_t *out_dx,
    int32_t *out_dy
) {
    v128_t vc = wasm_f32x4_splat(cos_t * inv_res);
    v128_t vs = wasm_f32x4_splat(sin_t * inv_res);
    v128_t vhalf = wasm_f32x4_splat(0.5f);

    int32_t i = 0;
    for (; i + 3 < n; i += 4) {
        v128_t vx = wasm_v128_load(lx + i);
        v128_t vy = wasm_v128_load(ly + i);

        v128_t rx = wasm_f32x4_sub(wasm_f32x4_mul(vx, vc), wasm_f32x4_mul(vy, vs));
        v128_t ry = wasm_f32x4_add(wasm_f32x4_mul(vx, vs), wasm_f32x4_mul(vy, vc));

        v128_t rx_round = wasm_f32x4_floor(wasm_f32x4_add(rx, vhalf));
        v128_t ry_round = wasm_f32x4_floor(wasm_f32x4_add(ry, vhalf));

        v128_t ix = wasm_i32x4_trunc_sat_f32x4(rx_round);
        v128_t iy = wasm_i32x4_trunc_sat_f32x4(ry_round);

        wasm_v128_store(out_dx + i, ix);
        wasm_v128_store(out_dy + i, iy);
    }
    for (; i < n; ++i) {
        float rx = (lx[i] * cos_t - ly[i] * sin_t) * inv_res;
        float ry = (lx[i] * sin_t + ly[i] * cos_t) * inv_res;
        out_dx[i] = (int32_t)(rx >= 0.0f ? rx + 0.5f : rx - 0.5f);
        out_dy[i] = (int32_t)(ry >= 0.0f ? ry + 0.5f : ry - 0.5f);
    }
}

/* Score candidate translation (tx, ty) at pyramid level `shift` (grid_dim = 256 >> shift). */
int32_t csm_score_candidate_simd(
    const uint8_t *grid,
    int32_t grid_dim,
    int32_t shift,
    int32_t tx,
    int32_t ty,
    const int32_t *dx_cells,
    const int32_t *dy_cells,
    int32_t n
) {
    v128_t vtx = wasm_i32x4_splat(tx);
    v128_t vty = wasm_i32x4_splat(ty);
    v128_t vdim = wasm_i32x4_splat(grid_dim);
    v128_t vzero = wasm_i32x4_splat(0);
    v128_t vacc = wasm_i32x4_splat(0);

    int32_t i = 0;
    for (; i + 3 < n; i += 4) {
        v128_t vx = wasm_i32x4_add(vtx, wasm_v128_load(dx_cells + i));
        v128_t vy = wasm_i32x4_add(vty, wasm_v128_load(dy_cells + i));

        v128_t gx = wasm_i32x4_shr(vx, shift);
        v128_t gy = wasm_i32x4_shr(vy, shift);

        v128_t in_x = wasm_v128_and(wasm_i32x4_ge(gx, vzero), wasm_i32x4_lt(gx, vdim));
        v128_t in_y = wasm_v128_and(wasm_i32x4_ge(gy, vzero), wasm_i32x4_lt(gy, vdim));
        v128_t in_bounds = wasm_v128_and(in_x, in_y);

        int32_t mask = wasm_i32x4_bitmask(in_bounds);
        if (mask == 0xF) {
            int32_t gx0 = wasm_i32x4_extract_lane(gx, 0);
            int32_t gx1 = wasm_i32x4_extract_lane(gx, 1);
            int32_t gx2 = wasm_i32x4_extract_lane(gx, 2);
            int32_t gx3 = wasm_i32x4_extract_lane(gx, 3);
            int32_t gy0 = wasm_i32x4_extract_lane(gy, 0);
            int32_t gy1 = wasm_i32x4_extract_lane(gy, 1);
            int32_t gy2 = wasm_i32x4_extract_lane(gy, 2);
            int32_t gy3 = wasm_i32x4_extract_lane(gy, 3);
            v128_t scores = wasm_i32x4_make(
                (int32_t)grid[gy0 * grid_dim + gx0],
                (int32_t)grid[gy1 * grid_dim + gx1],
                (int32_t)grid[gy2 * grid_dim + gx2],
                (int32_t)grid[gy3 * grid_dim + gx3]
            );
            vacc = wasm_i32x4_add(vacc, scores);
        } else if (mask != 0) {
            int32_t s0 = (mask & 1) ? (int32_t)grid[wasm_i32x4_extract_lane(gy, 0) * grid_dim + wasm_i32x4_extract_lane(gx, 0)] : 0;
            int32_t s1 = (mask & 2) ? (int32_t)grid[wasm_i32x4_extract_lane(gy, 1) * grid_dim + wasm_i32x4_extract_lane(gx, 1)] : 0;
            int32_t s2 = (mask & 4) ? (int32_t)grid[wasm_i32x4_extract_lane(gy, 2) * grid_dim + wasm_i32x4_extract_lane(gx, 2)] : 0;
            int32_t s3 = (mask & 8) ? (int32_t)grid[wasm_i32x4_extract_lane(gy, 3) * grid_dim + wasm_i32x4_extract_lane(gx, 3)] : 0;
            vacc = wasm_i32x4_add(vacc, wasm_i32x4_make(s0, s1, s2, s3));
        }
    }

    int32_t total =
        wasm_i32x4_extract_lane(vacc, 0) +
        wasm_i32x4_extract_lane(vacc, 1) +
        wasm_i32x4_extract_lane(vacc, 2) +
        wasm_i32x4_extract_lane(vacc, 3);

    for (; i < n; ++i) {
        int32_t gx = (tx + dx_cells[i]) >> shift;
        int32_t gy = (ty + dy_cells[i]) >> shift;
        if ((uint32_t)gx < (uint32_t)grid_dim && (uint32_t)gy < (uint32_t)grid_dim) {
            total += (int32_t)grid[gy * grid_dim + gx];
        }
    }
    return total;
}
