#include "stereo.h"
#include <math.h>
#include <string.h>

void wta_subpixel_and_lr_check(SgmWorkspace *ws) {
    // 1. Left-image WTA + sub-pixel quadratic parabola refinement
    for (int y = 0; y < STEREO_H; y++) {
        for (int x = 0; x < STEREO_W; x++) {
            int p = y * STEREO_W + x;
            const uint16_t *agg = &ws->agg_cost[p * MAX_DISP];

            int best_d = 0;
            uint32_t best_c = 0xFFFFFFFFu;
            uint32_t sec_c = 0xFFFFFFFFu;

            for (int d = 0; d < MAX_DISP; d++) {
                uint32_t c = agg[d];
                if (c < best_c) {
                    sec_c = best_c;
                    best_c = c;
                    best_d = d;
                } else if (c < sec_c) {
                    sec_c = c;
                }
            }

            float disp = (float)best_d;
            if (best_d > 0 && best_d < MAX_DISP - 1) {
                double cm = (double)agg[best_d - 1];
                double c0 = (double)agg[best_d];
                double cp = (double)agg[best_d + 1];
                double denom = 2.0 * (cm - 2.0 * c0 + cp);
                if (denom > 1e-6) {
                    double offset = (cm - cp) / denom;
                    if (offset > 0.5) offset = 0.5;
                    if (offset < -0.5) offset = -0.5;
                    disp = (float)((double)best_d + offset);
                }
            }

            if (x < 2 || y < 2 || x >= STEREO_W - 2 || y >= STEREO_H - 2) {
                disp = -1.0f;
            }
            ws->disp_l[p] = disp;
        }
    }

    // 2. Right-image WTA from transposed disparity slice agg_cost[(y, rx + d), d]
    for (int y = 0; y < STEREO_H; y++) {
        for (int rx = 0; rx < STEREO_W; rx++) {
            int best_d = 0;
            uint32_t best_c = 0xFFFFFFFFu;
            for (int d = 0; d < MAX_DISP; d++) {
                int lx = rx + d;
                if (lx >= STEREO_W) break;
                uint32_t c = ws->agg_cost[(y * STEREO_W + lx) * MAX_DISP + d];
                if (c < best_c) {
                    best_c = c;
                    best_d = d;
                }
            }
            ws->disp_r[y * STEREO_W + rx] = (float)best_d;
        }
    }

    // 3. Left-Right consistency check
    for (int y = 2; y < STEREO_H - 2; y++) {
        for (int x = 2; x < STEREO_W - 2; x++) {
            int p = y * STEREO_W + x;
            float dl = ws->disp_l[p];
            if (dl < 0.0f) continue;
            int rx = x - (int)(dl + 0.5f);
            if (rx < 0 || rx >= STEREO_W) {
                ws->disp_l[p] = -1.0f;
                continue;
            }
            float dr = ws->disp_r[y * STEREO_W + rx];
            float diff = dl - dr;
            if (diff < 0.0f) diff = -diff;
            if (diff > 1.75f) {
                ws->disp_l[p] = -1.0f;
            }
        }
    }
}

void median_filter_3x3(const float *src, float *dst) {
    for (int i = 0; i < STEREO_PIX; i++) dst[i] = src[i];

    for (int y = 3; y < STEREO_H - 3; y++) {
        for (int x = 3; x < STEREO_W - 3; x++) {
            int p = y * STEREO_W + x;
            float vals[9];
            int cnt = 0;
            for (int dy = -1; dy <= 1; dy++) {
                for (int dx = -1; dx <= 1; dx++) {
                    float v = src[(y + dy) * STEREO_W + (x + dx)];
                    if (v >= 0.0f) vals[cnt++] = v;
                }
            }
            if (cnt >= 4) {
                for (int i = 1; i < cnt; i++) {
                    float key = vals[i];
                    int j = i - 1;
                    while (j >= 0 && vals[j] > key) {
                        vals[j + 1] = vals[j];
                        j--;
                    }
                    vals[j + 1] = key;
                }
                dst[p] = vals[cnt >> 1];
            }
        }
    }
}

/**
 * Direct Linear Transform (DLT) 3D triangulation via 4x4 normal equations A^T A
 * and cyclic Jacobi eigensolver to extract the nullspace vector (X, Y, Z, W)^T.
 */
bool triangulate_dlt_4x4(const StereoCamera *cam, double uL, double vL, double uR, double vR, Point3D *out_pt) {
    double A[4][4];
    for (int c = 0; c < 4; c++) {
        A[0][c] = uL * cam->P_L[8 + c] - cam->P_L[0 + c];
        A[1][c] = vL * cam->P_L[8 + c] - cam->P_L[4 + c];
        A[2][c] = uR * cam->P_R[8 + c] - cam->P_R[0 + c];
        A[3][c] = vR * cam->P_R[8 + c] - cam->P_R[4 + c];
    }

    double M[4][4];
    double V[4][4];
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            double s = 0.0;
            for (int k = 0; k < 4; k++) {
                s += A[k][i] * A[k][j];
            }
            M[i][j] = s;
            V[i][j] = (i == j) ? 1.0 : 0.0;
        }
    }

    // Cyclic Jacobi eigensolver on 4x4 symmetric M
    for (int sweep = 0; sweep < 10; sweep++) {
        for (int p = 0; p < 3; p++) {
            for (int q = p + 1; q < 4; q++) {
                double mpq = M[p][q];
                if (fabs(mpq) < 1e-14) continue;
                double tau = (M[q][q] - M[p][p]) / (2.0 * mpq);
                double t = (tau >= 0.0)
                    ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
                    : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                double mpp = M[p][p];
                double mqq = M[q][q];
                M[p][p] = mpp - t * mpq;
                M[q][q] = mqq + t * mpq;
                M[p][q] = 0.0;
                M[q][p] = 0.0;

                for (int r = 0; r < 4; r++) {
                    if (r != p && r != q) {
                        double mrp = M[r][p];
                        double mrq = M[r][q];
                        M[r][p] = c * mrp - s * mrq;
                        M[p][r] = M[r][p];
                        M[r][q] = s * mrp + c * mrq;
                        M[q][r] = M[r][q];
                    }
                    double vrp = V[r][p];
                    double vrq = V[r][q];
                    V[r][p] = c * vrp - s * vrq;
                    V[r][q] = s * vrp + c * vrq;
                }
            }
        }
    }

    int best_col = 0;
    double best_eval = M[0][0];
    for (int i = 1; i < 4; i++) {
        if (M[i][i] < best_eval) {
            best_eval = M[i][i];
            best_col = i;
        }
    }

    double w = V[3][best_col];
    if (fabs(w) < 1e-12) return false;
    out_pt->x = V[0][best_col] / w;
    out_pt->y = V[1][best_col] / w;
    out_pt->z = V[2][best_col] / w;
    return true;
}
