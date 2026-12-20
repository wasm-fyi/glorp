#include "mg3d.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace mg3d {

static inline int idx3(int stride, int x, int y, int z) {
    return (z * stride + y) * stride + x;
}

bool MultigridPoisson3D::init() {
    int n = 32;
    for (int l = 0; l < NUM_LEVELS; ++l) {
        int stride = n + 2;
        size_t total = static_cast<size_t>(stride) * stride * stride;
        levels_[l].n = n;
        levels_[l].stride = stride;
        levels_[l].h = 1.0f / static_cast<float>(n + 1);
        levels_[l].phi = static_cast<float*>(glorp_malloc(sizeof(float) * total));
        levels_[l].rhs = static_cast<float*>(glorp_malloc(sizeof(float) * total));
        levels_[l].res = static_cast<float*>(glorp_malloc(sizeof(float) * total));
        if (!levels_[l].phi || !levels_[l].rhs || !levels_[l].res) {
            return false;
        }
        memset(levels_[l].phi, 0, sizeof(float) * total);
        memset(levels_[l].rhs, 0, sizeof(float) * total);
        memset(levels_[l].res, 0, sizeof(float) * total);
        n >>= 1;
    }
    return true;
}

void MultigridPoisson3D::setup_vortex_rhs(int case_id) {
    Level& L = levels_[0];
    int n = L.n;
    int s = L.stride;
    size_t total = static_cast<size_t>(s) * s * s;
    memset(L.phi, 0, sizeof(float) * total);
    memset(L.rhs, 0, sizeof(float) * total);

    const float pi = 3.14159265358979f;
    for (int z = 1; z <= n; ++z) {
        float fz = static_cast<float>(z) * L.h;
        for (int y = 1; y <= n; ++y) {
            float fy = static_cast<float>(y) * L.h;
            for (int x = 1; x <= n; ++x) {
                float fx = static_cast<float>(x) * L.h;
                float val = 0.0f;
                if (case_id == 0) {
                    // 3D Taylor-Green / multi-mode pressure divergence source
                    val = -12.0f * pi * pi * sinf(2.0f * pi * fx) * sinf(2.0f * pi * fy) * sinf(2.0f * pi * fz)
                          - 6.0f * pi * pi * sinf(pi * fx) * sinf(2.0f * pi * fy) * sinf(pi * fz);
                } else {
                    // Buoyant plume dipole pressure source
                    float dx1 = fx - 0.35f, dy1 = fy - 0.45f, dz1 = fz - 0.50f;
                    float dx2 = fx - 0.65f, dy2 = fy - 0.55f, dz2 = fz - 0.50f;
                    float r1 = dx1 * dx1 + dy1 * dy1 + dz1 * dz1;
                    float r2 = dx2 * dx2 + dy2 * dy2 + dz2 * dz2;
                    val = 40.0f * expf(-32.0f * r1) - 40.0f * expf(-32.0f * r2);
                }
                L.rhs[idx3(s, x, y, z)] = val;
            }
        }
    }
}

void MultigridPoisson3D::smooth_red_black(int level, int iterations) {
    Level& L = levels_[level];
    const int n = L.n;
    const int s = L.stride;
    const int s2 = s * s;
    const float h2 = L.h * L.h;
    const float inv6 = 1.0f / 6.0f;
    float* phi = L.phi;
    const float* rhs = L.rhs;

    const v128_t inv6_v = wasm_f32x4_splat(inv6);
    const v128_t h2_v = wasm_f32x4_splat(h2);

    for (int it = 0; it < iterations; ++it) {
        for (int color = 0; color < 2; ++color) {
            for (int z = 1; z <= n; ++z) {
                for (int y = 1; y <= n; ++y) {
                    int base = idx3(s, 0, y, z);
                    int start_x = 1 + ((y + z + color) & 1);
                    if (n >= 8) {
                        // Process 4 same-color cells (spacing 2) using SIMD128 deinterleave/interleave
                        // Note: x runs from 1..n; for x in 1..n-7 step 8, even/odd parity is uniform.
                        int x = 1;
                        for (; x + 7 <= n; x += 8) {
                            int p = base + x;
                            v128_t c0 = wasm_v128_load(&phi[p]);
                            v128_t c1 = wasm_v128_load(&phi[p + 4]);
                            v128_t l0 = wasm_v128_load(&phi[p - 1]);
                            v128_t l1 = wasm_v128_load(&phi[p + 3]);
                            v128_t r0 = wasm_v128_load(&phi[p + 1]);
                            v128_t r1 = wasm_v128_load(&phi[p + 5]);

                            v128_t ym0 = wasm_v128_load(&phi[p - s]);
                            v128_t ym1 = wasm_v128_load(&phi[p - s + 4]);
                            v128_t yp0 = wasm_v128_load(&phi[p + s]);
                            v128_t yp1 = wasm_v128_load(&phi[p + s + 4]);

                            v128_t zm0 = wasm_v128_load(&phi[p - s2]);
                            v128_t zm1 = wasm_v128_load(&phi[p - s2 + 4]);
                            v128_t zp0 = wasm_v128_load(&phi[p + s2]);
                            v128_t zp1 = wasm_v128_load(&phi[p + s2 + 4]);

                            v128_t rhs0 = wasm_v128_load(&rhs[p]);
                            v128_t rhs1 = wasm_v128_load(&rhs[p + 4]);

                            // Sum of 6 neighbors minus h^2 * rhs, divided by 6, for all 8 cells
                            v128_t sum0 = wasm_f32x4_add(
                                wasm_f32x4_add(wasm_f32x4_add(l0, r0), wasm_f32x4_add(ym0, yp0)),
                                wasm_f32x4_add(zm0, zp0)
                            );
                            v128_t sum1 = wasm_f32x4_add(
                                wasm_f32x4_add(wasm_f32x4_add(l1, r1), wasm_f32x4_add(ym1, yp1)),
                                wasm_f32x4_add(zm1, zp1)
                            );
                            v128_t upd0 = wasm_f32x4_mul(inv6_v, wasm_f32x4_sub(sum0, wasm_f32x4_mul(h2_v, rhs0)));
                            v128_t upd1 = wasm_f32x4_mul(inv6_v, wasm_f32x4_sub(sum1, wasm_f32x4_mul(h2_v, rhs1)));

                            // Select only the matching color lanes (start_x == 1 -> lanes 0,2,4,6; start_x == 2 -> lanes 1,3,5,7)
                            v128_t mask = (start_x == 1)
                                ? wasm_i32x4_make(-1, 0, -1, 0)
                                : wasm_i32x4_make(0, -1, 0, -1);
                            v128_t out0 = wasm_v128_bitselect(upd0, c0, mask);
                            v128_t out1 = wasm_v128_bitselect(upd1, c1, mask);
                            wasm_v128_store(&phi[p], out0);
                            wasm_v128_store(&phi[p + 4], out1);
                        }
                        for (int sx = x + ((x + y + z + color) & 1); sx <= n; sx += 2) {
                            int p = base + sx;
                            float sum = phi[p - 1] + phi[p + 1] + phi[p - s] + phi[p + s] + phi[p - s2] + phi[p + s2];
                            phi[p] = (sum - h2 * rhs[p]) * inv6;
                        }
                    } else {
                        for (int sx = start_x; sx <= n; sx += 2) {
                            int p = base + sx;
                            float sum = phi[p - 1] + phi[p + 1] + phi[p - s] + phi[p + s] + phi[p - s2] + phi[p + s2];
                            phi[p] = (sum - h2 * rhs[p]) * inv6;
                        }
                    }
                }
            }
        }
    }
}

void MultigridPoisson3D::compute_residual(int level) {
    Level& L = levels_[level];
    const int n = L.n;
    const int s = L.stride;
    const int s2 = s * s;
    const float inv_h2 = 1.0f / (L.h * L.h);
    const v128_t six_v = wasm_f32x4_splat(6.0f);
    const v128_t inv_h2_v = wasm_f32x4_splat(inv_h2);

    const float* phi = L.phi;
    const float* rhs = L.rhs;
    float* res = L.res;

    for (int z = 1; z <= n; ++z) {
        for (int y = 1; y <= n; ++y) {
            int base = idx3(s, 0, y, z);
            int x = 1;
            for (; x + 3 <= n; x += 4) {
                int p = base + x;
                v128_t c = wasm_v128_load(&phi[p]);
                v128_t nb = wasm_f32x4_add(
                    wasm_f32x4_add(
                        wasm_f32x4_add(wasm_v128_load(&phi[p - 1]), wasm_v128_load(&phi[p + 1])),
                        wasm_f32x4_add(wasm_v128_load(&phi[p - s]), wasm_v128_load(&phi[p + s]))
                    ),
                    wasm_f32x4_add(wasm_v128_load(&phi[p - s2]), wasm_v128_load(&phi[p + s2]))
                );
                v128_t lap = wasm_f32x4_mul(inv_h2_v, wasm_f32x4_sub(nb, wasm_f32x4_mul(six_v, c)));
                v128_t r = wasm_f32x4_sub(wasm_v128_load(&rhs[p]), lap);
                wasm_v128_store(&res[p], r);
            }
            for (; x <= n; ++x) {
                int p = base + x;
                float nb = phi[p - 1] + phi[p + 1] + phi[p - s] + phi[p + s] + phi[p - s2] + phi[p + s2];
                float lap = (nb - 6.0f * phi[p]) * inv_h2;
                res[p] = rhs[p] - lap;
            }
        }
    }
}

void MultigridPoisson3D::restrict_3d(int fine_lvl) {
    const Level& F = levels_[fine_lvl];
    Level& C = levels_[fine_lvl + 1];
    const int nc = C.n;
    const int sf = F.stride;
    const int sc = C.stride;

    size_t c_total = static_cast<size_t>(sc) * sc * sc;
    memset(C.phi, 0, sizeof(float) * c_total);
    memset(C.rhs, 0, sizeof(float) * c_total);

    // Cell-centered 8-child average restriction for cell-centered Poisson multigrid
    for (int zc = 1; zc <= nc; ++zc) {
        int zf = 2 * zc - 1;
        for (int yc = 1; yc <= nc; ++yc) {
            int yf = 2 * yc - 1;
            for (int xc = 1; xc <= nc; ++xc) {
                int xf = 2 * xc - 1;
                float sum =
                    F.res[idx3(sf, xf, yf, zf)] + F.res[idx3(sf, xf + 1, yf, zf)] +
                    F.res[idx3(sf, xf, yf + 1, zf)] + F.res[idx3(sf, xf + 1, yf + 1, zf)] +
                    F.res[idx3(sf, xf, yf, zf + 1)] + F.res[idx3(sf, xf + 1, yf, zf + 1)] +
                    F.res[idx3(sf, xf, yf + 1, zf + 1)] + F.res[idx3(sf, xf + 1, yf + 1, zf + 1)];
                C.rhs[idx3(sc, xc, yc, zc)] = 0.125f * sum;
            }
        }
    }
}

void MultigridPoisson3D::prolongate_add_3d(int coarse_lvl) {
    Level& F = levels_[coarse_lvl - 1];
    const Level& C = levels_[coarse_lvl];
    const int nf = F.n;
    const int sf = F.stride;
    const int sc = C.stride;

    // Trilinear cell-centered prolongation from coarse cells (weights 27/64, 9/64, 3/64, 1/64)
    for (int zf = 1; zf <= nf; ++zf) {
        int zc0 = zf >> 1;
        int zc1 = zc0 + 1;
        float wz1 = (zf & 1) ? 0.25f : 0.75f;
        float wz0 = 1.0f - wz1;
        for (int yf = 1; yf <= nf; ++yf) {
            int yc0 = yf >> 1;
            int yc1 = yc0 + 1;
            float wy1 = (yf & 1) ? 0.25f : 0.75f;
            float wy0 = 1.0f - wy1;
            for (int xf = 1; xf <= nf; ++xf) {
                int xc0 = xf >> 1;
                int xc1 = xc0 + 1;
                float wx1 = (xf & 1) ? 0.25f : 0.75f;
                float wx0 = 1.0f - wx1;

                float corr =
                    wz0 * (wy0 * (wx0 * C.phi[idx3(sc, xc0, yc0, zc0)] + wx1 * C.phi[idx3(sc, xc1, yc0, zc0)]) +
                           wy1 * (wx0 * C.phi[idx3(sc, xc0, yc1, zc0)] + wx1 * C.phi[idx3(sc, xc1, yc1, zc0)])) +
                    wz1 * (wy0 * (wx0 * C.phi[idx3(sc, xc0, yc0, zc1)] + wx1 * C.phi[idx3(sc, xc1, yc0, zc1)]) +
                           wy1 * (wx0 * C.phi[idx3(sc, xc0, yc1, zc1)] + wx1 * C.phi[idx3(sc, xc1, yc1, zc1)]));

                F.phi[idx3(sf, xf, yf, zf)] += corr;
            }
        }
    }
}

void MultigridPoisson3D::vcycle(int level, int nu1, int nu2) {
    if (level == NUM_LEVELS - 1) {
        smooth_red_black(level, 24);
        return;
    }
    smooth_red_black(level, nu1);
    compute_residual(level);
    restrict_3d(level);
    vcycle(level + 1, nu1, nu2);
    prolongate_add_3d(level + 1);
    smooth_red_black(level, nu2);
}

float MultigridPoisson3D::residual_l2(int level) const {
    const Level& L = levels_[level];
    const int n = L.n;
    const int s = L.stride;
    const int s2 = s * s;
    const float inv_h2 = 1.0f / (L.h * L.h);
    double sum_sq = 0.0;
    for (int z = 1; z <= n; ++z) {
        for (int y = 1; y <= n; ++y) {
            int base = idx3(s, 0, y, z);
            for (int x = 1; x <= n; ++x) {
                int p = base + x;
                float nb = L.phi[p - 1] + L.phi[p + 1] + L.phi[p - s] + L.phi[p + s] + L.phi[p - s2] + L.phi[p + s2];
                float lap = (nb - 6.0f * L.phi[p]) * inv_h2;
                float r = L.rhs[p] - lap;
                sum_sq += static_cast<double>(r) * static_cast<double>(r);
            }
        }
    }
    return sqrtf(static_cast<float>(sum_sq / static_cast<double>(n * n * n)));
}

uint64_t MultigridPoisson3D::hash_solution() const {
    const Level& L = levels_[0];
    const int n = L.n;
    const int s = L.stride;
    uint64_t h = glorp_fnv1a64_init();
    for (int z = 1; z <= n; ++z) {
        for (int y = 1; y <= n; ++y) {
            int base = idx3(s, 0, y, z);
            for (int x = 1; x <= n; ++x) {
                int32_t q = static_cast<int32_t>(L.phi[base + x] * 100000.0f);
                h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(q)));
            }
        }
    }
    return h;
}

} // namespace mg3d
