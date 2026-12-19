#include "sim.h"
#include <string.h>

static inline float hmin_f32x4(v128_t v) {
    float a = wasm_f32x4_extract_lane(v, 0);
    float b = wasm_f32x4_extract_lane(v, 1);
    float c = wasm_f32x4_extract_lane(v, 2);
    float d = wasm_f32x4_extract_lane(v, 3);
    float ab = a < b ? a : b;
    float cd = c < d ? c : d;
    return ab < cd ? ab : cd;
}

static inline float hmax_f32x4(v128_t v) {
    float a = wasm_f32x4_extract_lane(v, 0);
    float b = wasm_f32x4_extract_lane(v, 1);
    float c = wasm_f32x4_extract_lane(v, 2);
    float d = wasm_f32x4_extract_lane(v, 3);
    float ab = a > b ? a : b;
    float cd = c > d ? c : d;
    return ab > cd ? ab : cd;
}

void sim_compute_bounds_simd(const ParticleSystem *ps, float out_min[3], float out_max[3]) {
    v128_t min_x = wasm_v128_load(ps->px);
    v128_t max_x = min_x;
    v128_t min_y = wasm_v128_load(ps->py);
    v128_t max_y = min_y;
    v128_t min_z = wasm_v128_load(ps->pz);
    v128_t max_z = min_z;

    for (int32_t i = 4; i < ps->n; i += 4) {
        v128_t vx = wasm_v128_load(ps->px + i);
        v128_t vy = wasm_v128_load(ps->py + i);
        v128_t vz = wasm_v128_load(ps->pz + i);
        min_x = wasm_f32x4_min(min_x, vx);
        max_x = wasm_f32x4_max(max_x, vx);
        min_y = wasm_f32x4_min(min_y, vy);
        max_y = wasm_f32x4_max(max_y, vy);
        min_z = wasm_f32x4_min(min_z, vz);
        max_z = wasm_f32x4_max(max_z, vz);
    }

    out_min[0] = hmin_f32x4(min_x);
    out_min[1] = hmin_f32x4(min_y);
    out_min[2] = hmin_f32x4(min_z);
    out_max[0] = hmax_f32x4(max_x);
    out_max[1] = hmax_f32x4(max_y);
    out_max[2] = hmax_f32x4(max_z);
}

/* Vectorized 10-bit -> 30-bit dilation for 4 lanes simultaneously using Wasm SIMD128. */
static inline v128_t expand_bits10_simd(v128_t v) {
    v = wasm_v128_and(wasm_v128_or(v, wasm_i32x4_shl(v, 16)), wasm_i32x4_splat(0x030000FF));
    v = wasm_v128_and(wasm_v128_or(v, wasm_i32x4_shl(v, 8)),  wasm_i32x4_splat(0x0300F00F));
    v = wasm_v128_and(wasm_v128_or(v, wasm_i32x4_shl(v, 4)),  wasm_i32x4_splat(0x030C30C3));
    v = wasm_v128_and(wasm_v128_or(v, wasm_i32x4_shl(v, 2)),  wasm_i32x4_splat(0x09249249));
    return v;
}

static void permute_float_array(float *arr, float *scratch, const uint32_t *order, int32_t n) {
    for (int32_t i = 0; i < n; i++) {
        scratch[i] = arr[order[i]];
    }
    memcpy(arr, scratch, (size_t)n * sizeof(float));
}

/* Compute 30-bit 3D Morton Z-order keys via SIMD128 and reorder particles via 3-pass LSD radix sort. */
void sim_morton_sort_particles(ParticleSystem *ps, const float bmin[3], const float bmax[3]) {
    int32_t n = ps->n;
    float dx = bmax[0] - bmin[0];
    float dy = bmax[1] - bmin[1];
    float dz = bmax[2] - bmin[2];
    float span = dx;
    if (dy > span) span = dy;
    if (dz > span) span = dz;
    if (span < 1e-4f) span = 1e-4f;
    float inv_span = 1023.0f / span;

    v128_t v_minx = wasm_f32x4_splat(bmin[0]);
    v128_t v_miny = wasm_f32x4_splat(bmin[1]);
    v128_t v_minz = wasm_f32x4_splat(bmin[2]);
    v128_t v_scale = wasm_f32x4_splat(inv_span);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_maxc = wasm_f32x4_splat(1023.0f);

    for (int32_t i = 0; i < n; i += 4) {
        v128_t fx = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(ps->px + i), v_minx), v_scale);
        v128_t fy = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(ps->py + i), v_miny), v_scale);
        v128_t fz = wasm_f32x4_mul(wasm_f32x4_sub(wasm_v128_load(ps->pz + i), v_minz), v_scale);

        fx = wasm_f32x4_min(wasm_f32x4_max(fx, v_zero), v_maxc);
        fy = wasm_f32x4_min(wasm_f32x4_max(fy, v_zero), v_maxc);
        fz = wasm_f32x4_min(wasm_f32x4_max(fz, v_zero), v_maxc);

        /* Saturating float-to-int conversion (Wasm 2.0) */
        v128_t ix = wasm_u32x4_trunc_sat_f32x4(fx);
        v128_t iy = wasm_u32x4_trunc_sat_f32x4(fy);
        v128_t iz = wasm_u32x4_trunc_sat_f32x4(fz);

        v128_t ex = expand_bits10_simd(ix);
        v128_t ey = expand_bits10_simd(iy);
        v128_t ez = expand_bits10_simd(iz);

        v128_t code = wasm_v128_or(wasm_v128_or(wasm_i32x4_shl(ex, 2), wasm_i32x4_shl(ey, 1)), ez);
        wasm_v128_store(ps->morton + i, code);
    }

    for (int32_t i = 0; i < n; i++) {
        ps->order[i] = (uint32_t)i;
    }

    /* 3-pass 10-bit LSD radix sort over 30-bit Morton codes */
    uint32_t hist[1024];
    uint32_t *src = ps->order;
    uint32_t *dst = ps->order_tmp;

    for (int pass = 0; pass < 3; pass++) {
        uint32_t shift = (uint32_t)(pass * 10);
        memset(hist, 0, sizeof(hist));
        for (int32_t i = 0; i < n; i++) {
            uint32_t bucket = (ps->morton[src[i]] >> shift) & 1023u;
            hist[bucket]++;
        }
        uint32_t sum = 0;
        for (int b = 0; b < 1024; b++) {
            uint32_t c = hist[b];
            hist[b] = sum;
            sum += c;
        }
        for (int32_t i = 0; i < n; i++) {
            uint32_t id = src[i];
            uint32_t bucket = (ps->morton[id] >> shift) & 1023u;
            dst[hist[bucket]++] = id;
        }
        uint32_t *tmp = src;
        src = dst;
        dst = tmp;
    }

    /* Final sorted permutation is in `src`; apply to all particle SoA channels */
    permute_float_array(ps->px,   ps->scratch, src, n);
    permute_float_array(ps->py,   ps->scratch, src, n);
    permute_float_array(ps->pz,   ps->scratch, src, n);
    permute_float_array(ps->vx,   ps->scratch, src, n);
    permute_float_array(ps->vy,   ps->scratch, src, n);
    permute_float_array(ps->vz,   ps->scratch, src, n);
    permute_float_array(ps->mass, ps->scratch, src, n);
}
