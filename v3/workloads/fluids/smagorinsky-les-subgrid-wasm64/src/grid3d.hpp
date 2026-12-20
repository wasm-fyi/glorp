#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace les {

constexpr int NX = 24;
constexpr int NY = 24;
constexpr int NZ = 24;
constexpr int NCELLS = NX * NY * NZ;
constexpr float DOMAIN_L = 6.28318530718f; // 2*pi
constexpr float DX = DOMAIN_L / float(NX);

enum class BcMode : uint8_t {
    Periodic3D = 0,
    ChannelXZPeriodicWallY = 1,
};

struct LesGrid3D {
    float *u, *v, *w;
    float *u_tmp, *v_tmp, *w_tmp;
    float *u_filt, *v_filt, *w_filt;
    float *p, *div;

    // Symmetric strain-rate tensor components & Frobenius norm |S|
    float *s11, *s22, *s33, *s12, *s13, *s23;
    float *strain_norm;

    // SGS eddy viscosity, dynamic Cs^2, Van Driest wall damping
    float *nu_t;
    float *cs2;
    float *wall_damp;

    // Scratch buffers for Germano-Lilly test filtering
    float *buf_a, *buf_b, *buf_c, *buf_d;
    int8_t *regime_tag;

    BcMode bc;
};

inline int wrap_idx(int i, int n) {
    int r = i % n;
    return r < 0 ? r + n : r;
}

inline int clamp_idx(int i, int n) {
    return i < 0 ? 0 : (i >= n ? n - 1 : i);
}

inline int idx3(int x, int y, int z) {
    return (z * NY + y) * NX + x;
}

inline int idx_bc(int x, int y, int z, BcMode bc) {
    int wx = wrap_idx(x, NX);
    int wz = wrap_idx(z, NZ);
    int wy = (bc == BcMode::Periodic3D) ? wrap_idx(y, NY) : clamp_idx(y, NY);
    return (wy * NX + wx) + wz * (NX * NY);
}

LesGrid3D *alloc_grid(BcMode bc);
void clear_field_simd(float *dst, float val = 0.0f);
void copy_field_simd(float *dst, const float *src);
void box_test_filter_3d(const float *src, float *dst, float *scratch, BcMode bc);
void init_taylor_green(LesGrid3D *g, float u0);
void init_channel_shear(LesGrid3D *g, float u_center);

} // namespace les
