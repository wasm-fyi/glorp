#include <stdint.h>
#include <wasm_simd128.h>

// Wasm 3.0 relaxed-simd vectorized point-cloud quantization (4 floats -> 12-bit integer coordinates)
void simd_quantize_coords(
    const float *xs, const float *ys, const float *zs,
    uint32_t *qx, uint32_t *qy, uint32_t *qz,
    uint32_t count,
    float ox, float oy, float oz,
    float inv_scale
) {
    v128_t v_scale = wasm_f32x4_splat(inv_scale);
    v128_t v_bias_x = wasm_f32x4_splat(-ox * inv_scale + 0.5f);
    v128_t v_bias_y = wasm_f32x4_splat(-oy * inv_scale + 0.5f);
    v128_t v_bias_z = wasm_f32x4_splat(-oz * inv_scale + 0.5f);
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_max = wasm_i32x4_splat(4095);

    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vx = wasm_v128_load(xs + i);
        v128_t vy = wasm_v128_load(ys + i);
        v128_t vz = wasm_v128_load(zs + i);

        v128_t fx = wasm_f32x4_relaxed_madd(vx, v_scale, v_bias_x);
        v128_t fy = wasm_f32x4_relaxed_madd(vy, v_scale, v_bias_y);
        v128_t fz = wasm_f32x4_relaxed_madd(vz, v_scale, v_bias_z);

        v128_t ix = wasm_i32x4_relaxed_trunc_f32x4(fx);
        v128_t iy = wasm_i32x4_relaxed_trunc_f32x4(fy);
        v128_t iz = wasm_i32x4_relaxed_trunc_f32x4(fz);

        ix = wasm_i32x4_min(wasm_i32x4_max(ix, v_zero), v_max);
        iy = wasm_i32x4_min(wasm_i32x4_max(iy, v_zero), v_max);
        iz = wasm_i32x4_min(wasm_i32x4_max(iz, v_zero), v_max);

        wasm_v128_store(qx + i, ix);
        wasm_v128_store(qy + i, iy);
        wasm_v128_store(qz + i, iz);
    }

    for (; i < count; i++) {
        int32_t ix = (int32_t)((xs[i] - ox) * inv_scale + 0.5f);
        int32_t iy = (int32_t)((ys[i] - oy) * inv_scale + 0.5f);
        int32_t iz = (int32_t)((zs[i] - oz) * inv_scale + 0.5f);
        if (ix < 0) ix = 0; else if (ix > 4095) ix = 4095;
        if (iy < 0) iy = 0; else if (iy > 4095) iy = 4095;
        if (iz < 0) iz = 0; else if (iz > 4095) iz = 4095;
        qx[i] = (uint32_t)ix;
        qy[i] = (uint32_t)iy;
        qz[i] = (uint32_t)iz;
    }
}
