#include "bsr.h"

#include <math.h>
#include <string.h>

static float fabs_f(float x) { return x < 0.0f ? -x : x; }

static int invert_4x4(const float *src, float *dst) {
    float aug[4][8];
    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) {
            aug[r][c] = src[r * 4 + c];
            aug[r][c + 4] = (r == c) ? 1.0f : 0.0f;
        }
    }

    for (int col = 0; col < 4; ++col) {
        int piv = col;
        float maxv = fabs_f(aug[col][col]);
        for (int r = col + 1; r < 4; ++r) {
            float v = fabs_f(aug[r][col]);
            if (v > maxv) {
                maxv = v;
                piv = r;
            }
        }
        if (maxv < 1e-12f) return 0;

        if (piv != col) {
            for (int c = 0; c < 8; ++c) {
                float tmp = aug[col][c];
                aug[col][c] = aug[piv][c];
                aug[piv][c] = tmp;
            }
        }

        float inv_p = 1.0f / aug[col][col];
        for (int c = 0; c < 8; ++c) {
            aug[col][c] *= inv_p;
        }
        for (int r = 0; r < 4; ++r) {
            if (r == col) continue;
            float f = aug[r][col];
            if (f != 0.0f) {
                for (int c = 0; c < 8; ++c) {
                    aug[r][c] -= f * aug[col][c];
                }
            }
        }
    }

    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) {
            dst[r * 4 + c] = aug[r][c + 4];
        }
    }
    return 1;
}

void bsr4_assemble_elasticity(Bsr4Matrix *A, int32_t gx, int32_t gy, float young_e, float poisson_nu) {
    const int32_t nb = gx * gy;
    A->n_block_rows = nb;
    A->n_block_cols = nb;

    /* Count 9-point stencil blocks per row */
    A->row_ptr = (int32_t *)glorp_calloc((size_t)(nb + 1), sizeof(int32_t));
    int32_t total_blocks = 0;
    for (int32_t y = 0; y < gy; ++y) {
        for (int32_t x = 0; x < gx; ++x) {
            int32_t r = y * gx + x;
            A->row_ptr[r] = total_blocks;
            for (int32_t dy = -1; dy <= 1; ++dy) {
                int32_t ny = y + dy;
                if (ny < 0 || ny >= gy) continue;
                for (int32_t dx = -1; dx <= 1; ++dx) {
                    int32_t nx = x + dx;
                    if (nx < 0 || nx >= gx) continue;
                    ++total_blocks;
                }
            }
        }
    }
    A->row_ptr[nb] = total_blocks;
    A->nnz_blocks = total_blocks;

    A->col_idx = (int32_t *)glorp_malloc((size_t)total_blocks * sizeof(int32_t));
    A->vals = (float *)bsr_alloc_aligned16((size_t)total_blocks * BSR_BLOCK_SZ * sizeof(float));
    A->diag_inv = (float *)bsr_alloc_aligned16((size_t)nb * BSR_BLOCK_SZ * sizeof(float));

    /* Lame parameters for 4-DOF thermo-poroelasticity (ux, uy, pressure, temperature) */
    const float mu = young_e / (2.0f * (1.0f + poisson_nu));
    const float lam = (young_e * poisson_nu) / ((1.0f + poisson_nu) * (1.0f - 2.0f * poisson_nu));

    int32_t blk_pos = 0;
    for (int32_t y = 0; y < gy; ++y) {
        for (int32_t x = 0; x < gx; ++x) {
            float fx = (float)x / (float)(gx > 1 ? gx - 1 : 1);
            float fy = (float)y / (float)(gy > 1 ? gy - 1 : 1);
            float het = 1.0f + 0.35f * sinf(6.2831853f * fx) * cosf(3.1415927f * fy);
            float l_eff = lam * het;
            float m_eff = mu * het;

            for (int32_t dy = -1; dy <= 1; ++dy) {
                int32_t ny = y + dy;
                if (ny < 0 || ny >= gy) continue;
                for (int32_t dx = -1; dx <= 1; ++dx) {
                    int32_t nx = x + dx;
                    if (nx < 0 || nx >= gx) continue;

                    int32_t col = ny * gx + nx;
                    A->col_idx[blk_pos] = col;
                    float *B = A->vals + (size_t)blk_pos * BSR_BLOCK_SZ;

                    if (dx == 0 && dy == 0) {
                        /* Center 4x4 block: SPD elasticity + poro-thermal diagonal dominance */
                        float k00 = 4.0f * m_eff + 2.0f * l_eff + 1.25f;
                        float k11 = 4.0f * m_eff + 2.0f * l_eff + 1.25f;
                        float k01 = 0.25f * (l_eff + m_eff);
                        float kp  = 3.6f * het + 0.8f;
                        float kt  = 3.2f * het + 0.6f;

                        B[0]  = k00;   B[1]  = k01;   B[2]  = 0.18f; B[3]  = -0.12f;
                        B[4]  = k01;   B[5]  = k11;   B[6]  = 0.14f; B[7]  = 0.16f;
                        B[8]  = 0.18f; B[9]  = 0.14f; B[10] = kp;    B[11] = 0.22f;
                        B[12] = -0.12f;B[13] = 0.16f; B[14] = 0.22f; B[15] = kt;
                    } else {
                        /* Neighbor coupling 4x4 block */
                        float w = (dx != 0 && dy != 0) ? 0.35f : 0.70f;
                        float sdx = (float)dx;
                        float sdy = (float)dy;
                        float c_xx = -w * (m_eff + (dx != 0 ? 0.5f * l_eff : 0.0f));
                        float c_yy = -w * (m_eff + (dy != 0 ? 0.5f * l_eff : 0.0f));
                        float c_xy = -w * 0.18f * (l_eff + m_eff) * sdx * sdy;
                        float c_p  = -0.42f * w * het;
                        float c_t  = -0.38f * w * het;

                        B[0]  = c_xx;        B[1]  = c_xy;         B[2]  = 0.04f * sdx;  B[3]  = -0.03f * sdy;
                        B[4]  = c_xy;        B[5]  = c_yy;         B[6]  = 0.04f * sdy;  B[7]  = 0.03f * sdx;
                        B[8]  = -0.04f * sdx;B[9]  = -0.04f * sdy; B[10] = c_p;          B[11] = 0.03f * w;
                        B[12] = 0.03f * sdy; B[13] = -0.03f * sdx; B[14] = 0.02f * w;    B[15] = c_t;
                    }
                    ++blk_pos;
                }
            }
        }
    }
}

int bsr4_invert_diag_blocks(Bsr4Matrix *A) {
    for (int32_t i = 0; i < A->n_block_rows; ++i) {
        int found = 0;
        for (int32_t k = A->row_ptr[i]; k < A->row_ptr[i + 1]; ++k) {
            if (A->col_idx[k] == i) {
                if (!invert_4x4(A->vals + (size_t)k * BSR_BLOCK_SZ,
                                A->diag_inv + (size_t)i * BSR_BLOCK_SZ)) {
                    return 0;
                }
                found = 1;
                break;
            }
        }
        if (!found) return 0;
    }
    return 1;
}
