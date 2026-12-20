#include "solver3d.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace les {

static inline float trilinear_sample(const float *f, float x, float y, float z, BcMode bc) {
    int x0 = static_cast<int>(floorf(x));
    int y0 = static_cast<int>(floorf(y));
    int z0 = static_cast<int>(floorf(z));
    float tx = x - float(x0);
    float ty = y - float(y0);
    float tz = z - float(z0);

    int wx0 = wrap_idx(x0, NX), wx1 = wrap_idx(x0 + 1, NX);
    int wz0 = wrap_idx(z0, NZ), wz1 = wrap_idx(z0 + 1, NZ);
    int wy0 = (bc == BcMode::Periodic3D) ? wrap_idx(y0, NY) : clamp_idx(y0, NY);
    int wy1 = (bc == BcMode::Periodic3D) ? wrap_idx(y0 + 1, NY) : clamp_idx(y0 + 1, NY);

    auto at = [&](int ix, int iy, int iz) -> float {
        return f[(iz * NY + iy) * NX + ix];
    };

    float c00 = at(wx0, wy0, wz0) * (1.0f - tx) + at(wx1, wy0, wz0) * tx;
    float c10 = at(wx0, wy1, wz0) * (1.0f - tx) + at(wx1, wy1, wz0) * tx;
    float c01 = at(wx0, wy0, wz1) * (1.0f - tx) + at(wx1, wy0, wz1) * tx;
    float c11 = at(wx0, wy1, wz1) * (1.0f - tx) + at(wx1, wy1, wz1) * tx;

    float c0 = c00 * (1.0f - ty) + c10 * ty;
    float c1 = c01 * (1.0f - ty) + c11 * ty;
    return c0 * (1.0f - tz) + c1 * tz;
}

static void advect_semi_lagrangian_3d(LesGrid3D *g, float dt) {
    const float dt_inv_dx = dt / DX;
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            for (int x = 0; x < NX; x++) {
                int id = idx3(x, y, z);
                float bx = float(x) - dt_inv_dx * g->u[id];
                float by = float(y) - dt_inv_dx * g->v[id];
                float bz = float(z) - dt_inv_dx * g->w[id];

                g->u_tmp[id] = trilinear_sample(g->u, bx, by, bz, g->bc);
                g->v_tmp[id] = trilinear_sample(g->v, bx, by, bz, g->bc);
                g->w_tmp[id] = trilinear_sample(g->w, bx, by, bz, g->bc);
            }
        }
    }
    copy_field_simd(g->u, g->u_tmp);
    copy_field_simd(g->v, g->v_tmp);
    copy_field_simd(g->w, g->w_tmp);
}

// Explicit subgrid eddy-viscosity stress divergence: d_j (2 * (nu_0 + nu_t) * S_ij)
static void apply_sgs_stress_diffusion(LesGrid3D *g, float nu_mol, float dt) {
    const float inv_2dx = 0.5f / DX;
    const float body_fx = (g->bc == BcMode::ChannelXZPeriodicWallY) ? 0.08f : 0.0f;

    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            if (g->bc == BcMode::ChannelXZPeriodicWallY && (y == 0 || y == NY - 1)) {
                int row = (z * NY + y) * NX;
                for (int x = 0; x < NX; x++) {
                    g->u_tmp[row + x] = 0.0f;
                    g->v_tmp[row + x] = 0.0f;
                    g->w_tmp[row + x] = 0.0f;
                }
                continue;
            }
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);

            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);

                int id = idx3(x, y, z);
                int i_xl = idx3(xl, y, z), i_xr = idx3(xr, y, z);
                int i_ym = idx3(x, ym, z), i_yp = idx3(x, yp, z);
                int i_zm = idx3(x, y, zm), i_zp = idx3(x, y, zp);

                auto eff = [&](int idx) -> float { return 2.0f * (nu_mol + g->nu_t[idx]); };

                float dtau11_dx = (eff(i_xr) * g->s11[i_xr] - eff(i_xl) * g->s11[i_xl]) * inv_2dx;
                float dtau12_dy = (eff(i_yp) * g->s12[i_yp] - eff(i_ym) * g->s12[i_ym]) * inv_2dx;
                float dtau13_dz = (eff(i_zp) * g->s13[i_zp] - eff(i_zm) * g->s13[i_zm]) * inv_2dx;

                float dtau21_dx = (eff(i_xr) * g->s12[i_xr] - eff(i_xl) * g->s12[i_xl]) * inv_2dx;
                float dtau22_dy = (eff(i_yp) * g->s22[i_yp] - eff(i_ym) * g->s22[i_ym]) * inv_2dx;
                float dtau23_dz = (eff(i_zp) * g->s23[i_zp] - eff(i_zm) * g->s23[i_zm]) * inv_2dx;

                float dtau31_dx = (eff(i_xr) * g->s13[i_xr] - eff(i_xl) * g->s13[i_xl]) * inv_2dx;
                float dtau32_dy = (eff(i_yp) * g->s23[i_yp] - eff(i_ym) * g->s23[i_ym]) * inv_2dx;
                float dtau33_dz = (eff(i_zp) * g->s33[i_zp] - eff(i_zm) * g->s33[i_zm]) * inv_2dx;

                g->u_tmp[id] = g->u[id] + dt * (dtau11_dx + dtau12_dy + dtau13_dz + body_fx);
                g->v_tmp[id] = g->v[id] + dt * (dtau21_dx + dtau22_dy + dtau23_dz);
                g->w_tmp[id] = g->w[id] + dt * (dtau31_dx + dtau32_dy + dtau33_dz);
            }
        }
    }
    copy_field_simd(g->u, g->u_tmp);
    copy_field_simd(g->v, g->v_tmp);
    copy_field_simd(g->w, g->w_tmp);
}

static float project_pressure_3d(LesGrid3D *g, float dt, int sor_iters) {
    const float inv_2dx = 0.5f / DX;
    const float dx2 = DX * DX;
    const float inv_dt = 1.0f / dt;

    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                int id = idx3(x, y, z);
                float div = (g->u[idx3(xr, y, z)] - g->u[idx3(xl, y, z)]
                           + g->v[idx3(x, yp, z)] - g->v[idx3(x, ym, z)]
                           + g->w[idx3(x, y, zp)] - g->w[idx3(x, y, zm)]) * inv_2dx;
                g->div[id] = div * inv_dt;
            }
        }
    }

    const float omega = 1.55f;
    for (int it = 0; it < sor_iters; it++) {
        for (int color = 0; color < 2; color++) {
            for (int z = 0; z < NZ; z++) {
                int zm = wrap_idx(z - 1, NZ);
                int zp = wrap_idx(z + 1, NZ);
                for (int y = 0; y < NY; y++) {
                    int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
                    int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
                    for (int x = (y + z + color) & 1; x < NX; x += 2) {
                        int xl = (x == 0) ? (NX - 1) : (x - 1);
                        int xr = (x == NX - 1) ? 0 : (x + 1);
                        int id = idx3(x, y, z);
                        float sum_nb = g->p[idx3(xl, y, z)] + g->p[idx3(xr, y, z)]
                                     + g->p[idx3(x, ym, z)] + g->p[idx3(x, yp, z)]
                                     + g->p[idx3(x, y, zm)] + g->p[idx3(x, y, zp)];
                        float target = (sum_nb - dx2 * g->div[id]) * (1.0f / 6.0f);
                        g->p[id] += omega * (target - g->p[id]);
                    }
                }
            }
        }
    }

    float max_div = 0.0f;
    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            if (g->bc == BcMode::ChannelXZPeriodicWallY && (y == 0 || y == NY - 1)) continue;
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                int id = idx3(x, y, z);

                g->u[id] -= dt * (g->p[idx3(xr, y, z)] - g->p[idx3(xl, y, z)]) * inv_2dx;
                g->v[id] -= dt * (g->p[idx3(x, yp, z)] - g->p[idx3(x, ym, z)]) * inv_2dx;
                g->w[id] -= dt * (g->p[idx3(x, y, zp)] - g->p[idx3(x, y, zm)]) * inv_2dx;
            }
        }
    }

    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                float d = fabsf((g->u[idx3(xr, y, z)] - g->u[idx3(xl, y, z)]
                               + g->v[idx3(x, yp, z)] - g->v[idx3(x, ym, z)]
                               + g->w[idx3(x, y, zp)] - g->w[idx3(x, y, zm)]) * inv_2dx);
                if (d > max_div) max_div = d;
            }
        }
    }
    return max_div;
}

FlowMetrics step_les_solver(LesGrid3D *g, float nu_mol, float dt, bool dynamic_cs, float cs_const) {
    advect_semi_lagrangian_3d(g, dt);

    SgsSummary sgs = dynamic_cs ? update_dynamic_germano_lilly(g) : update_static_smagorinsky(g, cs_const);
    apply_sgs_stress_diffusion(g, nu_mol, dt);
    float max_div = project_pressure_3d(g, dt, 10);

    // Compute resolved kinetic energy and enstrophy
    double ke = 0.0;
    double ens = 0.0;
    const float inv_2dx = 0.5f / DX;
    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                int id = idx3(x, y, z);

                float uu = g->u[id], vv = g->v[id], ww = g->w[id];
                ke += 0.5 * double(uu * uu + vv * vv + ww * ww);

                float wx = (g->w[idx3(x, yp, z)] - g->w[idx3(x, ym, z)] - g->v[idx3(x, y, zp)] + g->v[idx3(x, y, zm)]) * inv_2dx;
                float wy = (g->u[idx3(x, y, zp)] - g->u[idx3(x, y, zm)] - g->w[idx3(xr, y, z)] + g->w[idx3(xl, y, z)]) * inv_2dx;
                float wz = (g->v[idx3(xr, y, z)] - g->v[idx3(xl, y, z)] - g->u[idx3(x, yp, z)] + g->u[idx3(x, ym, z)]) * inv_2dx;
                ens += 0.5 * double(wx * wx + wy * wy + wz * wz);
            }
        }
    }

    return FlowMetrics{
        static_cast<float>(ke / double(NCELLS)),
        static_cast<float>(ens / double(NCELLS)),
        max_div,
        sgs,
    };
}

} // namespace les
