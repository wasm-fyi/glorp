#include "grid3d.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace les {

static float *alloc_f32_zero(size_t count) {
    return static_cast<float *>(glorp_calloc(count, sizeof(float)));
}

LesGrid3D *alloc_grid(BcMode bc) {
    auto *g = static_cast<LesGrid3D *>(glorp_calloc(1, sizeof(LesGrid3D)));
    g->bc = bc;
    g->u = alloc_f32_zero(NCELLS);
    g->v = alloc_f32_zero(NCELLS);
    g->w = alloc_f32_zero(NCELLS);
    g->u_tmp = alloc_f32_zero(NCELLS);
    g->v_tmp = alloc_f32_zero(NCELLS);
    g->w_tmp = alloc_f32_zero(NCELLS);
    g->u_filt = alloc_f32_zero(NCELLS);
    g->v_filt = alloc_f32_zero(NCELLS);
    g->w_filt = alloc_f32_zero(NCELLS);
    g->p = alloc_f32_zero(NCELLS);
    g->div = alloc_f32_zero(NCELLS);

    g->s11 = alloc_f32_zero(NCELLS);
    g->s22 = alloc_f32_zero(NCELLS);
    g->s33 = alloc_f32_zero(NCELLS);
    g->s12 = alloc_f32_zero(NCELLS);
    g->s13 = alloc_f32_zero(NCELLS);
    g->s23 = alloc_f32_zero(NCELLS);
    g->strain_norm = alloc_f32_zero(NCELLS);

    g->nu_t = alloc_f32_zero(NCELLS);
    g->cs2 = alloc_f32_zero(NCELLS);
    g->wall_damp = alloc_f32_zero(NCELLS);

    g->buf_a = alloc_f32_zero(NCELLS);
    g->buf_b = alloc_f32_zero(NCELLS);
    g->buf_c = alloc_f32_zero(NCELLS);
    g->buf_d = alloc_f32_zero(NCELLS);
    g->regime_tag = static_cast<int8_t *>(glorp_calloc(NCELLS, sizeof(int8_t)));

    // Compute Van Driest wall damping factor f_d = 1 - exp(-y+ / A+)
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            float damp = 1.0f;
            if (bc == BcMode::ChannelXZPeriodicWallY) {
                float dy = (y < NY / 2) ? (float(y) + 0.5f) : (float(NY - 1 - y) + 0.5f);
                float y_plus = dy * 18.0f;
                damp = 1.0f - static_cast<float>(exp(-double(y_plus) / 25.0));
            }
            for (int x = 0; x < NX; x++) {
                g->wall_damp[idx3(x, y, z)] = damp;
            }
        }
    }
    return g;
}

void clear_field_simd(float *dst, float val) {
    v128_t v = wasm_f32x4_splat(val);
    for (int i = 0; i < NCELLS; i += 4) {
        wasm_v128_store(dst + i, v);
    }
}

void copy_field_simd(float *dst, const float *src) {
    memcpy(dst, src, NCELLS * sizeof(float));
}

// Separable 3D trapezoidal box filter [0.25, 0.5, 0.25] at test-filter width 2*Delta
void box_test_filter_3d(const float *src, float *dst, float *scratch, BcMode bc) {
    const v128_t w_mid = wasm_f32x4_splat(0.5f);
    const v128_t w_side = wasm_f32x4_splat(0.25f);

    // X-pass: src -> dst
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            int row = (z * NY + y) * NX;
            // Periodic wrap at x=0 and x=NX-1, SIMD128 in interior [4..NX-4)
            dst[row + 0] = 0.25f * src[row + NX - 1] + 0.5f * src[row + 0] + 0.25f * src[row + 1];
            for (int x = 1; x < 4; x++) {
                dst[row + x] = 0.25f * src[row + x - 1] + 0.5f * src[row + x] + 0.25f * src[row + x + 1];
            }
            for (int x = 4; x <= NX - 8; x += 4) {
                v128_t vl = wasm_v128_load(src + row + x - 1);
                v128_t vc = wasm_v128_load(src + row + x);
                v128_t vr = wasm_v128_load(src + row + x + 1);
                v128_t res = wasm_f32x4_add(wasm_f32x4_mul(w_mid, vc),
                                            wasm_f32x4_mul(w_side, wasm_f32x4_add(vl, vr)));
                wasm_v128_store(dst + row + x, res);
            }
            for (int x = NX - 4; x < NX - 1; x++) {
                dst[row + x] = 0.25f * src[row + x - 1] + 0.5f * src[row + x] + 0.25f * src[row + x + 1];
            }
            dst[row + NX - 1] = 0.25f * src[row + NX - 2] + 0.5f * src[row + NX - 1] + 0.25f * src[row + 0];
        }
    }

    // Y-pass: dst -> scratch
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            int ym = (bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            int row_m = (z * NY + ym) * NX;
            int row_c = (z * NY + y) * NX;
            int row_p = (z * NY + yp) * NX;
            for (int x = 0; x < NX; x += 4) {
                v128_t vl = wasm_v128_load(dst + row_m + x);
                v128_t vc = wasm_v128_load(dst + row_c + x);
                v128_t vr = wasm_v128_load(dst + row_p + x);
                v128_t res = wasm_f32x4_add(wasm_f32x4_mul(w_mid, vc),
                                            wasm_f32x4_mul(w_side, wasm_f32x4_add(vl, vr)));
                wasm_v128_store(scratch + row_c + x, res);
            }
        }
    }

    // Z-pass (always periodic): scratch -> dst
    const int stride_z = NX * NY;
    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ) * stride_z;
        int zc = z * stride_z;
        int zp = wrap_idx(z + 1, NZ) * stride_z;
        for (int i = 0; i < stride_z; i += 4) {
            v128_t vl = wasm_v128_load(scratch + zm + i);
            v128_t vc = wasm_v128_load(scratch + zc + i);
            v128_t vr = wasm_v128_load(scratch + zp + i);
            v128_t res = wasm_f32x4_add(wasm_f32x4_mul(w_mid, vc),
                                        wasm_f32x4_mul(w_side, wasm_f32x4_add(vl, vr)));
            wasm_v128_store(dst + zc + i, res);
        }
    }
}

void init_taylor_green(LesGrid3D *g, float u0) {
    clear_field_simd(g->p, 0.0f);
    for (int z = 0; z < NZ; z++) {
        double pz = (double(z) + 0.5) * double(DX);
        double cz = cos(pz);
        double s2z = sin(2.0 * pz);
        for (int y = 0; y < NY; y++) {
            double py = (double(y) + 0.5) * double(DX);
            double sy = sin(py);
            double cy = cos(py);
            for (int x = 0; x < NX; x++) {
                double px = (double(x) + 0.5) * double(DX);
                double sx = sin(px);
                double cx = cos(px);

                int id = idx3(x, y, z);
                // 3D Taylor-Green vortex + multi-mode helical perturbation for rich subgrid cascade
                g->u[id] = u0 * static_cast<float>(sx * cy * cz + 0.25 * sin(2.0 * px) * cos(2.0 * py) * cos(pz));
                g->v[id] = u0 * static_cast<float>(-cx * sy * cz + 0.25 * cos(2.0 * px) * sin(2.0 * py) * cos(pz));
                g->w[id] = u0 * static_cast<float>(0.35 * sin(px) * sin(py) * s2z);
            }
        }
    }
}

void init_channel_shear(LesGrid3D *g, float u_center) {
    clear_field_simd(g->p, 0.0f);
    for (int z = 0; z < NZ; z++) {
        double pz = (double(z) + 0.5) * double(DX);
        for (int y = 0; y < NY; y++) {
            double yn = (double(y) + 0.5) / double(NY) * 2.0 - 1.0; // [-1, 1]
            double parabolic = 1.0 - yn * yn;
            if (parabolic < 0.0) parabolic = 0.0;
            double wall_env = sin((double(y) + 0.5) / double(NY) * 3.14159265359);
            for (int x = 0; x < NX; x++) {
                double px = (double(x) + 0.5) * double(DX);
                int id = idx3(x, y, z);
                double streaks = 0.18 * wall_env * sin(2.0 * px + 3.0 * pz);
                g->u[id] = u_center * static_cast<float>(parabolic + streaks);
                g->v[id] = u_center * static_cast<float>(0.16 * wall_env * cos(2.0 * px) * sin(2.0 * pz));
                g->w[id] = u_center * static_cast<float>(0.14 * wall_env * sin(3.0 * px) * cos(2.0 * pz));
            }
        }
    }
}

} // namespace les
