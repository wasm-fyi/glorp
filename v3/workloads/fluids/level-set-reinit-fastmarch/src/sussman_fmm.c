#include "ls_types.h"
#include <string.h>

static inline float max_f(float a, float b) { return a > b ? a : b; }
static inline float min_f(float a, float b) { return a < b ? a : b; }

static inline float godunov_grad_mag(float c, float xm, float xp, float ym, float yp, float zm, float zp) {
    float dxm = (c - xm) * LS_INV_DX;
    float dxp = (xp - c) * LS_INV_DX;
    float dym = (c - ym) * LS_INV_DX;
    float dyp = (yp - c) * LS_INV_DX;
    float dzm = (c - zm) * LS_INV_DX;
    float dzp = (zp - c) * LS_INV_DX;

    if (c > 0.0f) {
        float gx = max_f(max_f(dxm, 0.0f), -min_f(dxp, 0.0f));
        float gy = max_f(max_f(dym, 0.0f), -min_f(dyp, 0.0f));
        float gz = max_f(max_f(dzm, 0.0f), -min_f(dzp, 0.0f));
        return sqrtf(gx * gx + gy * gy + gz * gz);
    } else {
        float gx = max_f(-min_f(dxm, 0.0f), max_f(dxp, 0.0f));
        float gy = max_f(-min_f(dym, 0.0f), max_f(dyp, 0.0f));
        float gz = max_f(-min_f(dzm, 0.0f), max_f(dzp, 0.0f));
        return sqrtf(gx * gx + gy * gy + gz * gz);
    }
}

/* Sussman PDE reinitialization with Russo-Smereka subcell fix near zero level set */
void ls_sussman_reinit(LevelSetGrid *g, int32_t iters, float dtau) {
    memcpy(g->phi0, g->phi, (size_t)LS_TOTAL * sizeof(float));

    for (int32_t it = 0; it < iters; it++) {
        for (int32_t z = 0; z < LS_NZ; z++) {
            int32_t zm = clamp_i(z - 1, 0, LS_NZ - 1);
            int32_t zp = clamp_i(z + 1, 0, LS_NZ - 1);
            for (int32_t y = 0; y < LS_NY; y++) {
                int32_t ym = clamp_i(y - 1, 0, LS_NY - 1);
                int32_t yp = clamp_i(y + 1, 0, LS_NY - 1);
                for (int32_t x = 0; x < LS_NX; x++) {
                    int32_t xm = clamp_i(x - 1, 0, LS_NX - 1);
                    int32_t xp = clamp_i(x + 1, 0, LS_NX - 1);
                    int32_t idx = ls_idx(x, y, z);

                    float p0 = g->phi0[idx];
                    float c = g->phi[idx];
                    float fxm = g->phi[ls_idx(xm, y, z)];
                    float fxp = g->phi[ls_idx(xp, y, z)];
                    float fym = g->phi[ls_idx(x, ym, z)];
                    float fyp = g->phi[ls_idx(x, yp, z)];
                    float fzm = g->phi[ls_idx(x, y, zm)];
                    float fzp = g->phi[ls_idx(x, y, zp)];

                    /* Check if adjacent to zero level set for Russo-Smereka subcell anchor */
                    float p0xm = g->phi0[ls_idx(xm, y, z)];
                    float p0xp = g->phi0[ls_idx(xp, y, z)];
                    float p0ym = g->phi0[ls_idx(x, ym, z)];
                    float p0yp = g->phi0[ls_idx(x, yp, z)];
                    float p0zm = g->phi0[ls_idx(x, y, zm)];
                    float p0zp = g->phi0[ls_idx(x, y, zp)];

                    bool near_zero = (p0 * p0xm <= 0.0f) || (p0 * p0xp <= 0.0f) ||
                                     (p0 * p0ym <= 0.0f) || (p0 * p0yp <= 0.0f) ||
                                     (p0 * p0zm <= 0.0f) || (p0 * p0zp <= 0.0f);

                    if (near_zero) {
                        float gx0 = 0.5f * (p0xp - p0xm);
                        float gy0 = 0.5f * (p0yp - p0ym);
                        float gz0 = 0.5f * (p0zp - p0zm);
                        float d0 = sqrtf(gx0 * gx0 + gy0 * gy0 + gz0 * gz0 + 1e-8f);
                        float dsub = p0 * LS_DX / (d0 + 1e-6f);
                        float s = (p0 >= 0.0f) ? 1.0f : -1.0f;
                        g->phi1[idx] = c - (dtau * LS_INV_DX) * (s * fabsf(c) - fabsf(dsub));
                    } else {
                        float s = p0 / sqrtf(p0 * p0 + LS_DX * LS_DX);
                        float gmag = godunov_grad_mag(c, fxm, fxp, fym, fyp, fzm, fzp);
                        g->phi1[idx] = c - dtau * s * (gmag - 1.0f);
                    }
                }
            }
        }
        memcpy(g->phi, g->phi1, (size_t)LS_TOTAL * sizeof(float));
    }
}

/* Min-heap helpers using secondary memory ($fmm_mem) backpointers */
static void heap_swap(LevelSetGrid *g, int32_t a, int32_t b) {
    FmmHeapItem tmp = g->heap[a];
    g->heap[a] = g->heap[b];
    g->heap[b] = tmp;
    mm_fmm_set_heap_pos(g->heap[a].idx, a);
    mm_fmm_set_heap_pos(g->heap[b].idx, b);
}

static void heap_sift_up(LevelSetGrid *g, int32_t pos) {
    while (pos > 0) {
        int32_t parent = (pos - 1) >> 1;
        if (g->heap[pos].dist < g->heap[parent].dist) {
            heap_swap(g, pos, parent);
            pos = parent;
        } else {
            break;
        }
    }
}

static void heap_sift_down(LevelSetGrid *g, int32_t pos) {
    int32_t n = g->heap_size;
    while (true) {
        int32_t left = (pos << 1) + 1;
        int32_t right = left + 1;
        int32_t best = pos;
        if (left < n && g->heap[left].dist < g->heap[best].dist) best = left;
        if (right < n && g->heap[right].dist < g->heap[best].dist) best = right;
        if (best == pos) break;
        heap_swap(g, pos, best);
        pos = best;
    }
}

static void heap_push_or_update(LevelSetGrid *g, int32_t idx, float dist) {
    int32_t st = mm_fmm_get_state(idx);
    if (st == FMM_FROZEN) return;
    if (st == FMM_TRIAL) {
        int32_t pos = mm_fmm_get_heap_pos(idx);
        if (pos >= 0 && pos < g->heap_size && dist < g->heap[pos].dist) {
            g->heap[pos].dist = dist;
            heap_sift_up(g, pos);
        }
        return;
    }
    int32_t pos = g->heap_size++;
    g->heap[pos].idx = idx;
    g->heap[pos].dist = dist;
    mm_fmm_set_state(idx, FMM_TRIAL);
    mm_fmm_set_heap_pos(idx, pos);
    heap_sift_up(g, pos);
}

static FmmHeapItem heap_pop(LevelSetGrid *g) {
    FmmHeapItem top = g->heap[0];
    g->heap_size--;
    if (g->heap_size > 0) {
        g->heap[0] = g->heap[g->heap_size];
        mm_fmm_set_heap_pos(g->heap[0].idx, 0);
        heap_sift_down(g, 0);
    }
    mm_fmm_set_state(top.idx, FMM_FROZEN);
    mm_fmm_set_heap_pos(top.idx, -1);
    return top;
}

static float solve_fmm_cell(const LevelSetGrid *g, int32_t x, int32_t y, int32_t z) {
    float axes[3];
    int32_t ndims = 0;

    float ax = 1e9f;
    if (x > 0 && mm_fmm_get_state(ls_idx(x - 1, y, z)) == FMM_FROZEN) ax = min_f(ax, g->fmm_dist[ls_idx(x - 1, y, z)]);
    if (x < LS_NX - 1 && mm_fmm_get_state(ls_idx(x + 1, y, z)) == FMM_FROZEN) ax = min_f(ax, g->fmm_dist[ls_idx(x + 1, y, z)]);
    if (ax < 1e8f) axes[ndims++] = ax;

    float ay = 1e9f;
    if (y > 0 && mm_fmm_get_state(ls_idx(x, y - 1, z)) == FMM_FROZEN) ay = min_f(ay, g->fmm_dist[ls_idx(x, y - 1, z)]);
    if (y < LS_NY - 1 && mm_fmm_get_state(ls_idx(x, y + 1, z)) == FMM_FROZEN) ay = min_f(ay, g->fmm_dist[ls_idx(x, y + 1, z)]);
    if (ay < 1e8f) axes[ndims++] = ay;

    float az = 1e9f;
    if (z > 0 && mm_fmm_get_state(ls_idx(x, y, z - 1)) == FMM_FROZEN) az = min_f(az, g->fmm_dist[ls_idx(x, y, z - 1)]);
    if (z < LS_NZ - 1 && mm_fmm_get_state(ls_idx(x, y, z + 1)) == FMM_FROZEN) az = min_f(az, g->fmm_dist[ls_idx(x, y, z + 1)]);
    if (az < 1e8f) axes[ndims++] = az;

    if (ndims == 0) return 1e9f;
    /* Sort ascending a0 <= a1 <= a2 */
    for (int32_t i = 0; i < ndims; i++) {
        for (int32_t j = i + 1; j < ndims; j++) {
            if (axes[j] < axes[i]) {
                float t = axes[i];
                axes[i] = axes[j];
                axes[j] = t;
            }
        }
    }

    float a0 = axes[0];
    float a1 = (ndims >= 2) ? axes[1] : 0.0f;
    float a2 = (ndims >= 3) ? axes[2] : 0.0f;

    if (ndims == 1) return a0 + LS_DX;
    if (ndims == 2) {
        if (a1 >= a0 + LS_DX) return a0 + LS_DX;
        return ls_guard_eikonal_solve(a0, a1, 0.0f, 2, LS_DX);
    }
    if (a1 >= a0 + LS_DX) return a0 + LS_DX;
    float t2 = ls_guard_eikonal_solve(a0, a1, 0.0f, 2, LS_DX);
    if (a2 >= t2) return t2;
    return ls_guard_eikonal_solve(a0, a1, a2, 3, LS_DX);
}

/* 3D Fast Marching Method reinitialization of |phi| preserving original signs */
void ls_fmm_reinit(LevelSetGrid *g) {
    mm_fmm_reset(LS_TOTAL);
    g->heap_size = 0;

    for (int32_t i = 0; i < LS_TOTAL; i++) {
        g->fmm_dist[i] = 1e9f;
    }

    /* Seed interface band cells where phi changes sign across a neighbor */
    for (int32_t z = 0; z < LS_NZ; z++) {
        for (int32_t y = 0; y < LS_NY; y++) {
            for (int32_t x = 0; x < LS_NX; x++) {
                int32_t idx = ls_idx(x, y, z);
                float c = g->phi[idx];
                bool is_band = false;
                float min_d = 1e9f;
                const int32_t dirs[6][3] = {
                    {-1, 0, 0}, {1, 0, 0}, {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}
                };
                for (int d = 0; d < 6; d++) {
                    int32_t nx = x + dirs[d][0];
                    int32_t ny = y + dirs[d][1];
                    int32_t nz = z + dirs[d][2];
                    if (nx < 0 || nx >= LS_NX || ny < 0 || ny >= LS_NY || nz < 0 || nz >= LS_NZ) continue;
                    float nb = g->phi[ls_idx(nx, ny, nz)];
                    if ((c <= 0.0f && nb > 0.0f) || (c > 0.0f && nb <= 0.0f)) {
                        is_band = true;
                        float frac = fabsf(c) / (fabsf(c) + fabsf(nb) + 1e-8f);
                        float dist = frac * LS_DX;
                        if (dist < min_d) min_d = dist;
                    }
                }
                if (is_band) {
                    mm_fmm_set_state(idx, FMM_FROZEN);
                    g->fmm_dist[idx] = min_d;
                    float curv = 0.0f;
                    if (x > 0 && x < LS_NX - 1 && y > 0 && y < LS_NY - 1) {
                        curv = (g->phi[ls_idx(x - 1, y, z)] + g->phi[ls_idx(x + 1, y, z)] +
                                g->phi[ls_idx(x, y - 1, z)] + g->phi[ls_idx(x, y + 1, z)] - 4.0f * c) *
                               LS_INV_DX * LS_INV_DX;
                    }
                    mm_fmm_record_band(idx, min_d, curv);
                }
            }
        }
    }

    /* Push immediate neighbors of frozen interface band into trial min-heap */
    for (int32_t z = 0; z < LS_NZ; z++) {
        for (int32_t y = 0; y < LS_NY; y++) {
            for (int32_t x = 0; x < LS_NX; x++) {
                int32_t idx = ls_idx(x, y, z);
                if (mm_fmm_get_state(idx) != FMM_FROZEN) continue;
                const int32_t dirs[6][3] = {
                    {-1, 0, 0}, {1, 0, 0}, {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}
                };
                for (int d = 0; d < 6; d++) {
                    int32_t nx = x + dirs[d][0];
                    int32_t ny = y + dirs[d][1];
                    int32_t nz = z + dirs[d][2];
                    if (nx < 0 || nx >= LS_NX || ny < 0 || ny >= LS_NY || nz < 0 || nz >= LS_NZ) continue;
                    int32_t nidx = ls_idx(nx, ny, nz);
                    if (mm_fmm_get_state(nidx) != FMM_FROZEN) {
                        float td = solve_fmm_cell(g, nx, ny, nz);
                        if (td < g->fmm_dist[nidx]) g->fmm_dist[nidx] = td;
                        heap_push_or_update(g, nidx, g->fmm_dist[nidx]);
                    }
                }
            }
        }
    }

    /* Fast Marching sweep */
    while (g->heap_size > 0) {
        FmmHeapItem top = heap_pop(g);
        int32_t idx = top.idx;
        g->fmm_dist[idx] = top.dist;
        g->fmm_updates++;

        int32_t z = idx / (LS_NX * LS_NY);
        int32_t rem = idx - z * LS_NX * LS_NY;
        int32_t y = rem / LS_NX;
        int32_t x = rem - y * LS_NX;

        mm_fmm_record_band(idx, top.dist, g->phi[idx]);

        const int32_t dirs[6][3] = {
            {-1, 0, 0}, {1, 0, 0}, {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}
        };
        for (int d = 0; d < 6; d++) {
            int32_t nx = x + dirs[d][0];
            int32_t ny = y + dirs[d][1];
            int32_t nz = z + dirs[d][2];
            if (nx < 0 || nx >= LS_NX || ny < 0 || ny >= LS_NY || nz < 0 || nz >= LS_NZ) continue;
            int32_t nidx = ls_idx(nx, ny, nz);
            if (mm_fmm_get_state(nidx) != FMM_FROZEN) {
                float td = solve_fmm_cell(g, nx, ny, nz);
                if (td < g->fmm_dist[nidx]) g->fmm_dist[nidx] = td;
                heap_push_or_update(g, nidx, g->fmm_dist[nidx]);
            }
        }
    }

    /* Restore sign of phi from signed distance */
    for (int32_t i = 0; i < LS_TOTAL; i++) {
        float s = (g->phi[i] >= 0.0f) ? 1.0f : -1.0f;
        g->phi[i] = s * g->fmm_dist[i];
    }
}

float ls_compute_volume(const LevelSetGrid *g) {
    float vol = 0.0f;
    float eps = 1.5f * LS_DX;
    float dv = LS_DX * LS_DX * LS_DX;
    for (int32_t i = 0; i < LS_TOTAL; i++) {
        float p = g->phi[i];
        float h;
        if (p < -eps) h = 1.0f;
        else if (p > eps) h = 0.0f;
        else h = 0.5f * (1.0f - p / eps - sinf(3.14159265f * p / eps) / 3.14159265f);
        vol += h * dv;
    }
    return vol;
}

float ls_eikonal_residual(const LevelSetGrid *g) {
    float sum = 0.0f;
    int32_t cnt = 0;
    for (int32_t z = 1; z < LS_NZ - 1; z++) {
        for (int32_t y = 1; y < LS_NY - 1; y++) {
            for (int32_t x = 1; x < LS_NX - 1; x++) {
                int32_t idx = ls_idx(x, y, z);
                float c = g->phi[idx];
                if (fabsf(c) < 3.0f * LS_DX) {
                    float gx = 0.5f * (g->phi[ls_idx(x + 1, y, z)] - g->phi[ls_idx(x - 1, y, z)]) * LS_INV_DX;
                    float gy = 0.5f * (g->phi[ls_idx(x, y + 1, z)] - g->phi[ls_idx(x, y - 1, z)]) * LS_INV_DX;
                    float gz = 0.5f * (g->phi[ls_idx(x, y, z + 1)] - g->phi[ls_idx(x, y, z - 1)]) * LS_INV_DX;
                    float gm = sqrtf(gx * gx + gy * gy + gz * gz);
                    sum += fabsf(gm - 1.0f);
                    cnt++;
                }
            }
        }
    }
    return cnt > 0 ? (sum / (float)cnt) : 0.0f;
}
