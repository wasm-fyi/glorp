#include <wasm_simd128.h>
#include <stdint.h>

uint32_t kll_simd_count_le_f32(const float* data, uint32_t n, float pivot) {
    v128_t vp = wasm_f32x4_splat(pivot);
    uint32_t cnt = 0;
    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(data + i);
        v128_t cmp = wasm_f32x4_le(v, vp);
        int mask = wasm_i32x4_bitmask(cmp);
        cnt += (uint32_t)__builtin_popcount((unsigned)mask);
    }
    for (; i < n; i++) {
        if (data[i] <= pivot) cnt++;
    }
    return cnt;
}

void kll_simd_minmax_f32(const float* data, uint32_t n, float* out_min, float* out_max) {
    if (n == 0) return;
    float mn = data[0], mx = data[0];
    uint32_t i = 0;
    if (n >= 4) {
        v128_t vmin = wasm_v128_load(data);
        v128_t vmax = vmin;
        for (i = 4; i + 4 <= n; i += 4) {
            v128_t v = wasm_v128_load(data + i);
            vmin = wasm_f32x4_pmin(vmin, v);
            vmax = wasm_f32x4_pmax(vmax, v);
        }
        mn = wasm_f32x4_extract_lane(vmin, 0);
        mx = wasm_f32x4_extract_lane(vmax, 0);
        for (int k = 1; k < 4; k++) {
            float lo = ((float*)&vmin)[k];
            float hi = ((float*)&vmax)[k];
            if (lo < mn) mn = lo;
            if (hi > mx) mx = hi;
        }
    }
    for (; i < n; i++) {
        if (data[i] < mn) mn = data[i];
        if (data[i] > mx) mx = data[i];
    }
    *out_min = mn;
    *out_max = mx;
}
