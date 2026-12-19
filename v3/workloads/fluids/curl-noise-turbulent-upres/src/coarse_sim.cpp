#include "upres_types.hpp"
#include <wasm_simd128.h>

namespace upres {

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static float* alloc_f32(int count) {
    float* p = static_cast<float*>(glorp_calloc(static_cast<size_t>(count), sizeof(float)));
    return p;
}

void CoarseGrid::allocate() {
    u = alloc_f32(CCELLS);
    v = alloc_f32(CCELLS);
    w = alloc_f32(CCELLS);
    u_tmp = alloc_f32(CCELLS);
    v_tmp = alloc_f32(CCELLS);
    w_tmp = alloc_f32(CCELLS);
    dens = alloc_f32(CCELLS);
    dens_tmp = alloc_f32(CCELLS);
    temp = alloc_f32(CCELLS);
    temp_tmp = alloc_f32(CCELLS);
    div = alloc_f32(CCELLS);
    p = alloc_f32(CCELLS);
    vort_x = alloc_f32(CCELLS);
    vort_y = alloc_f32(CCELLS);
    vort_z = alloc_f32(CCELLS);
    vort_mag = alloc_f32(CCELLS);
    lp_u = alloc_f32(CCELLS);
    lp_v = alloc_f32(CCELLS);
    lp_w = alloc_f32(CCELLS);
    hp_u = alloc_f32(CCELLS);
    hp_v = alloc_f32(CCELLS);
    hp_w = alloc_f32(CCELLS);
    band_energy = alloc_f32(CCELLS);
}

void CoarseGrid::init_plume() {
    // Seed a rising buoyant smoke jet with slight azimuthal swirl
    const float cx = (CNX - 1) * 0.5f;
    const float cz = (CNZ - 1) * 0.5f;
    for (int z = 0; z < CNZ; z++) {
        for (int y = 0; y < CNY; y++) {
            for (int x = 0; x < CNX; x++) {
                int id = cidx(x, y, z);
                float dx = x - cx;
                float dz = z - cz;
                float r2 = dx * dx + dz * dz;
                if (y >= 1 && y <= 5 && r2 < 14.0f) {
                    float falloff = expf(-r2 * 0.22f);
                    dens[id] = 1.2f * falloff;
                    temp[id] = 1.8f * falloff;
                    v[id] = 1.6f * falloff;
                    u[id] = -0.28f * dz * falloff;
                    w[id] = 0.28f * dx * falloff;
                }
            }
        }
    }
}

static inline float sample_trilinear_c(const float* f, float x, float y, float z) {
    x = clampf(x, 0.5f, static_cast<float>(CNX) - 1.501f);
    y = clampf(y, 0.5f, static_cast<float>(CNY) - 1.501f);
    z = clampf(z, 0.5f, static_cast<float>(CNZ) - 1.501f);

    int x0 = static_cast<int>(x);
    int y0 = static_cast<int>(y);
    int z0 = static_cast<int>(z);
    float sx = x - static_cast<float>(x0);
    float sy = y - static_cast<float>(y0);
    float sz = z - static_cast<float>(z0);

    int x1 = x0 + 1;
    int y1 = y0 + 1;
    int z1 = z0 + 1;

    float c000 = f[cidx(x0, y0, z0)];
    float c100 = f[cidx(x1, y0, z0)];
    float c010 = f[cidx(x0, y1, z0)];
    float c110 = f[cidx(x1, y1, z0)];
    float c001 = f[cidx(x0, y0, z1)];
    float c101 = f[cidx(x1, y0, z1)];
    float c011 = f[cidx(x0, y1, z1)];
    float c111 = f[cidx(x1, y1, z1)];

    float c00 = c000 + sx * (c100 - c000);
    float c10 = c010 + sx * (c110 - c010);
    float c01 = c001 + sx * (c101 - c001);
    float c11 = c011 + sx * (c111 - c011);

    float c0 = c00 + sy * (c10 - c00);
    float c1 = c01 + sy * (c11 - c01);
    return c0 + sz * (c1 - c0);
}

static void add_buoyancy_and_source(CoarseGrid& g, float dt, int step_idx) {
    const float cx = (CNX - 1) * 0.5f + 0.8f * sinf(step_idx * 0.55f);
    const float cz = (CNZ - 1) * 0.5f + 0.8f * cosf(step_idx * 0.43f);
    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                if (y <= 3) {
                    float dx = x - cx;
                    float dz = z - cz;
                    float r2 = dx * dx + dz * dz;
                    if (r2 < 10.0f) {
                        float inj = expf(-r2 * 0.30f);
                        g.dens[id] = clampf(g.dens[id] + 0.45f * inj, 0.0f, 3.0f);
                        g.temp[id] = clampf(g.temp[id] + 0.65f * inj, 0.0f, 3.5f);
                        g.v[id] += 0.35f * inj;
                    }
                }
                // Thermal buoyancy: F_y = (-alpha * dens + beta * temp)
                float buoy = (-0.18f * g.dens[id] + 0.85f * g.temp[id]) * dt;
                g.v[id] += buoy;
            }
        }
    }
}

static void apply_vorticity_confinement(CoarseGrid& g, float dt, float eps_vort) {
    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                float dw_dy = 0.5f * (g.w[cidx(x, y + 1, z)] - g.w[cidx(x, y - 1, z)]);
                float dv_dz = 0.5f * (g.v[cidx(x, y, z + 1)] - g.v[cidx(x, y, z - 1)]);
                float du_dz = 0.5f * (g.u[cidx(x, y, z + 1)] - g.u[cidx(x, y, z - 1)]);
                float dw_dx = 0.5f * (g.w[cidx(x + 1, y, z)] - g.w[cidx(x - 1, y, z)]);
                float dv_dx = 0.5f * (g.v[cidx(x + 1, y, z)] - g.v[cidx(x - 1, y, z)]);
                float du_dy = 0.5f * (g.u[cidx(x, y + 1, z)] - g.u[cidx(x, y - 1, z)]);

                float ox = dw_dy - dv_dz;
                float oy = du_dz - dw_dx;
                float oz = dv_dx - du_dy;
                g.vort_x[id] = ox;
                g.vort_y[id] = oy;
                g.vort_z[id] = oz;
                g.vort_mag[id] = sqrtf(ox * ox + oy * oy + oz * oz);
            }
        }
    }
    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                float gx = 0.5f * (g.vort_mag[cidx(x + 1, y, z)] - g.vort_mag[cidx(x - 1, y, z)]);
                float gy = 0.5f * (g.vort_mag[cidx(x, y + 1, z)] - g.vort_mag[cidx(x, y - 1, z)]);
                float gz = 0.5f * (g.vort_mag[cidx(x, y, z + 1)] - g.vort_mag[cidx(x, y, z - 1)]);
                float len = sqrtf(gx * gx + gy * gy + gz * gz) + 1e-5f;
                float nx = gx / len;
                float ny = gy / len;
                float nz = gz / len;
                float ox = g.vort_x[id];
                float oy = g.vort_y[id];
                float oz = g.vort_z[id];
                g.u[id] += eps_vort * dt * (ny * oz - nz * oy);
                g.v[id] += eps_vort * dt * (nz * ox - nx * oz);
                g.w[id] += eps_vort * dt * (nx * oy - ny * ox);
            }
        }
    }
}

static void project_divergence_free(CoarseGrid& g) {
    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                g.div[id] = -0.5f * (
                    (g.u[cidx(x + 1, y, z)] - g.u[cidx(x - 1, y, z)]) +
                    (g.v[cidx(x, y + 1, z)] - g.v[cidx(x, y - 1, z)]) +
                    (g.w[cidx(x, y, z + 1)] - g.w[cidx(x, y, z - 1)])
                );
                g.p[id] = 0.0f;
            }
        }
    }

    // 18 Red-Black SOR pressure iterations
    const float omega = 1.45f;
    const float inv6 = 1.0f / 6.0f;
    for (int iter = 0; iter < 18; iter++) {
        for (int color = 0; color < 2; color++) {
            for (int z = 1; z < CNZ - 1; z++) {
                for (int y = 1; y < CNY - 1; y++) {
                    int x_start = 1 + ((y + z + color) & 1);
                    for (int x = x_start; x < CNX - 1; x += 2) {
                        int id = cidx(x, y, z);
                        float nbr = g.p[cidx(x - 1, y, z)] + g.p[cidx(x + 1, y, z)] +
                                    g.p[cidx(x, y - 1, z)] + g.p[cidx(x, y + 1, z)] +
                                    g.p[cidx(x, y, z - 1)] + g.p[cidx(x, y, z + 1)];
                        float target = (g.div[id] + nbr) * inv6;
                        g.p[id] = g.p[id] + omega * (target - g.p[id]);
                    }
                }
            }
        }
    }

    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                g.u[id] -= 0.5f * (g.p[cidx(x + 1, y, z)] - g.p[cidx(x - 1, y, z)]);
                g.v[id] -= 0.5f * (g.p[cidx(x, y + 1, z)] - g.p[cidx(x, y - 1, z)]);
                g.w[id] -= 0.5f * (g.p[cidx(x, y, z + 1)] - g.p[cidx(x, y, z - 1)]);
            }
        }
    }
}

void CoarseGrid::step(float dt, int step_idx) {
    add_buoyancy_and_source(*this, dt, step_idx);
    apply_vorticity_confinement(*this, dt, 1.35f);
    project_divergence_free(*this);

    // Semi-Lagrangian velocity advection
    for (int z = 1; z < CNZ - 1; z++) {
        for (int y = 1; y < CNY - 1; y++) {
            for (int x = 1; x < CNX - 1; x++) {
                int id = cidx(x, y, z);
                float px = static_cast<float>(x) - dt * u[id];
                float py = static_cast<float>(y) - dt * v[id];
                float pz = static_cast<float>(z) - dt * w[id];
                u_tmp[id] = sample_trilinear_c(u, px, py, pz) * 0.992f;
                v_tmp[id] = sample_trilinear_c(v, px, py, pz) * 0.992f;
                w_tmp[id] = sample_trilinear_c(w, px, py, pz) * 0.992f;
                dens_tmp[id] = sample_trilinear_c(dens, px, py, pz) * 0.988f;
                temp_tmp[id] = sample_trilinear_c(temp, px, py, pz) * 0.975f;
            }
        }
    }

    memcpy(u, u_tmp, sizeof(float) * CCELLS);
    memcpy(v, v_tmp, sizeof(float) * CCELLS);
    memcpy(w, w_tmp, sizeof(float) * CCELLS);
    memcpy(dens, dens_tmp, sizeof(float) * CCELLS);
    memcpy(temp, temp_tmp, sizeof(float) * CCELLS);

    project_divergence_free(*this);
}

} // namespace upres
