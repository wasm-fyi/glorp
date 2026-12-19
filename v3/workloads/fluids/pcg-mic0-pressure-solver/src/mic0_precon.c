#include "mic0_grid.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

void mic0_build_domain(Mic0Domain *d) {
    d->cell_type = (uint8_t *)glorp_malloc((size_t)MIC_TOTAL);
    d->Adiag = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->Ax = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->Ay = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->Az = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->precon = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));

    d->u = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->v = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->w = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->rhs = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->press = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));

    d->cg_r = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->cg_z = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->cg_p = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->cg_s = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->cg_q = (float *)glorp_malloc((size_t)MIC_TOTAL * sizeof(float));
    d->total_pcg_iters = 0;

    for (int32_t z = 0; z < MIC_NZ; z++) {
        float fz = (z + 0.5f) * MIC_DX;
        for (int32_t y = 0; y < MIC_NY; y++) {
            float fy = (y + 0.5f) * MIC_DX;
            for (int32_t x = 0; x < MIC_NX; x++) {
                float fx = (x + 0.5f) * MIC_DX;
                int32_t id = m_idx(x, y, z);

                d->press[id] = 0.0f;

                /* Outer box walls */
                if (x == 0 || x == MIC_NX - 1 || y == 0 || z == 0 || z == MIC_NZ - 1) {
                    d->cell_type[id] = CELL_SOLID;
                    continue;
                }
                /* Open free-surface top layer (Dirichlet p = 0) */
                if (y >= MIC_NY - 2) {
                    d->cell_type[id] = CELL_AIR;
                    continue;
                }

                /* Irregular terrain bed via stb_perlin + immersed bluff obstacle + slotted baffle */
                float bed_h = 0.14f + 0.09f * stb_perlin_noise3(fx * 5.0f, 0.3f, fz * 5.0f, 0, 0, 0);
                float dx_cyl = fx - 0.42f;
                float dz_cyl = fz - 0.50f;
                int in_sphere = (dx_cyl * dx_cyl + (fy - 0.44f) * (fy - 0.44f) + dz_cyl * dz_cyl) < (0.14f * 0.14f);
                int in_baffle = (x == 15) && (y >= 4 && y <= 17) && ((z % 4) != 1);

                if (fy < bed_h || in_sphere || in_baffle) {
                    d->cell_type[id] = CELL_SOLID;
                } else {
                    d->cell_type[id] = CELL_FLUID;
                }
            }
        }
    }
}

void mic0_assemble_matrix(Mic0Domain *d, float dt_over_rho) {
    float scale = dt_over_rho / (MIC_DX * MIC_DX);
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y = 0; y < MIC_NY; y++) {
            for (int32_t x = 0; x < MIC_NX; x++) {
                int32_t id = m_idx(x, y, z);
                d->Adiag[id] = 0.0f;
                d->Ax[id] = 0.0f;
                d->Ay[id] = 0.0f;
                d->Az[id] = 0.0f;
                if (d->cell_type[id] != CELL_FLUID) continue;

                float diag = 0.0f;
                if (x > 0 && d->cell_type[m_idx(x - 1, y, z)] != CELL_SOLID) diag += scale;
                if (x < MIC_NX - 1) {
                    uint8_t nt = d->cell_type[m_idx(x + 1, y, z)];
                    if (nt != CELL_SOLID) {
                        diag += scale;
                        if (nt == CELL_FLUID) d->Ax[id] = -scale;
                    }
                }
                if (y > 0 && d->cell_type[m_idx(x, y - 1, z)] != CELL_SOLID) diag += scale;
                if (y < MIC_NY - 1) {
                    uint8_t nt = d->cell_type[m_idx(x, y + 1, z)];
                    if (nt != CELL_SOLID) {
                        diag += scale;
                        if (nt == CELL_FLUID) d->Ay[id] = -scale;
                    }
                }
                if (z > 0 && d->cell_type[m_idx(x, y, z - 1)] != CELL_SOLID) diag += scale;
                if (z < MIC_NZ - 1) {
                    uint8_t nt = d->cell_type[m_idx(x, y, z + 1)];
                    if (nt != CELL_SOLID) {
                        diag += scale;
                        if (nt == CELL_FLUID) d->Az[id] = -scale;
                    }
                }
                /* Tiny diagonal shift handles completely enclosed fluid pockets cleanly */
                d->Adiag[id] = diag > 0.0f ? (diag + 1e-6f * scale) : 1.0f;
            }
        }
    }
}

/* Bridson / Gustafsson Modified Incomplete Cholesky MIC(0) factorization */
void mic0_factorize(Mic0Domain *d, float tau) {
    const float sigma = 0.25f;
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y = 0; y < MIC_NY; y++) {
            for (int32_t x = 0; x < MIC_NX; x++) {
                int32_t id = m_idx(x, y, z);
                if (d->cell_type[id] != CELL_FLUID) {
                    d->precon[id] = 0.0f;
                    continue;
                }

                float e = d->Adiag[id];
                if (x > 0) {
                    int32_t xm = m_idx(x - 1, y, z);
                    if (d->cell_type[xm] == CELL_FLUID) {
                        float axm = d->Ax[xm];
                        float pxm = d->precon[xm];
                        float t = axm * pxm;
                        float dropped = axm * (d->Ay[xm] + d->Az[xm]) * pxm * pxm;
                        e -= t * t + tau * dropped;
                    }
                }
                if (y > 0) {
                    int32_t ym = m_idx(x, y - 1, z);
                    if (d->cell_type[ym] == CELL_FLUID) {
                        float aym = d->Ay[ym];
                        float pym = d->precon[ym];
                        float t = aym * pym;
                        float dropped = aym * (d->Ax[ym] + d->Az[ym]) * pym * pym;
                        e -= t * t + tau * dropped;
                    }
                }
                if (z > 0) {
                    int32_t zm = m_idx(x, y, z - 1);
                    if (d->cell_type[zm] == CELL_FLUID) {
                        float azm = d->Az[zm];
                        float pzm = d->precon[zm];
                        float t = azm * pzm;
                        float dropped = azm * (d->Ax[zm] + d->Ay[zm]) * pzm * pzm;
                        e -= t * t + tau * dropped;
                    }
                }
                if (e < sigma * d->Adiag[id]) {
                    e = d->Adiag[id];
                }
                d->precon[id] = 1.0f / sqrtf(e);
            }
        }
    }
}

void mic0_apply(const Mic0Domain *d, const float *r, float *z_out) {
    float *q = d->cg_q;

    /* Forward solve L * q = r */
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y = 0; y < MIC_NY; y++) {
            for (int32_t x = 0; x < MIC_NX; x++) {
                int32_t id = m_idx(x, y, z);
                if (d->cell_type[id] != CELL_FLUID) {
                    q[id] = 0.0f;
                    continue;
                }
                float t = r[id];
                if (x > 0) {
                    int32_t xm = m_idx(x - 1, y, z);
                    t -= d->Ax[xm] * d->precon[xm] * q[xm];
                }
                if (y > 0) {
                    int32_t ym = m_idx(x, y - 1, z);
                    t -= d->Ay[ym] * d->precon[ym] * q[ym];
                }
                if (z > 0) {
                    int32_t zm = m_idx(x, y, z - 1);
                    t -= d->Az[zm] * d->precon[zm] * q[zm];
                }
                q[id] = t * d->precon[id];
            }
        }
    }

    /* Backward solve L^T * z = q */
    for (int32_t z = MIC_NZ - 1; z >= 0; z--) {
        for (int32_t y = MIC_NY - 1; y >= 0; y--) {
            for (int32_t x = MIC_NX - 1; x >= 0; x--) {
                int32_t id = m_idx(x, y, z);
                if (d->cell_type[id] != CELL_FLUID) {
                    z_out[id] = 0.0f;
                    continue;
                }
                float p = d->precon[id];
                float t = q[id];
                if (x < MIC_NX - 1) {
                    t -= d->Ax[id] * p * z_out[m_idx(x + 1, y, z)];
                }
                if (y < MIC_NY - 1) {
                    t -= d->Ay[id] * p * z_out[m_idx(x, y + 1, z)];
                }
                if (z < MIC_NZ - 1) {
                    t -= d->Az[id] * p * z_out[m_idx(x, y, z + 1)];
                }
                z_out[id] = t * p;
            }
        }
    }
}
