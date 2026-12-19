#include "odom_solver.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

/* -------------------------------------------------------------------------
 * 6x6 Symmetric Positive-Definite LDL^T Linear Solver + Degeneracy Check
 * ------------------------------------------------------------------------- */
static bool solve_6x6_ldlt(const double H[36], const double b[6], double x[6], double *min_diag_out) {
    double L[36];
    double D[6];
    memset(L, 0, sizeof(L));
    for (int i = 0; i < 6; i++) L[i * 6 + i] = 1.0;

    double min_d = 1e30;
    for (int i = 0; i < 6; i++) {
        double sum = H[i * 6 + i];
        for (int k = 0; k < i; k++) {
            sum -= L[i * 6 + k] * L[i * 6 + k] * D[k];
        }
        if (sum <= 1e-10) {
            if (min_diag_out) *min_diag_out = sum;
            return false;
        }
        D[i] = sum;
        if (sum < min_d) min_d = sum;
        for (int j = i + 1; j < 6; j++) {
            double s2 = H[j * 6 + i];
            for (int k = 0; k < i; k++) {
                s2 -= L[j * 6 + k] * L[i * 6 + k] * D[k];
            }
            L[j * 6 + i] = s2 / D[i];
        }
    }
    if (min_diag_out) *min_diag_out = min_d;

    double y[6];
    for (int i = 0; i < 6; i++) {
        double s = b[i];
        for (int k = 0; k < i; k++) s -= L[i * 6 + k] * y[k];
        y[i] = s;
    }
    for (int i = 5; i >= 0; i--) {
        double s = y[i] / D[i];
        for (int k = i + 1; k < 6; k++) s -= L[k * 6 + i] * x[k];
        x[i] = s;
    }
    return true;
}

/* Accumulate H += w * J^T * J and g += -w * J^T * r using Relaxed SIMD FMA */
static inline void accumulate_normal_eq(double H[36], double g[6],
                                        const double J[6], double r, double w) {
    v128_t vw = wasm_f64x2_splat(w);
    v128_t vwr = wasm_f64x2_splat(-w * r);

    v128_t j01 = wasm_f64x2_make(J[0], J[1]);
    v128_t j23 = wasm_f64x2_make(J[2], J[3]);
    v128_t j45 = wasm_f64x2_make(J[4], J[5]);

    /* g += (-w*r) * J */
    wasm_v128_store(&g[0], wasm_f64x2_relaxed_madd(j01, vwr, wasm_v128_load(&g[0])));
    wasm_v128_store(&g[2], wasm_f64x2_relaxed_madd(j23, vwr, wasm_v128_load(&g[2])));
    wasm_v128_store(&g[4], wasm_f64x2_relaxed_madd(j45, vwr, wasm_v128_load(&g[4])));

    /* H[row, 0..5] += (w * J[row]) * J[0..5] */
    for (int row = 0; row < 6; row++) {
        v128_t wjr = wasm_f64x2_mul(vw, wasm_f64x2_splat(J[row]));
        double *hrow = &H[row * 6];
        wasm_v128_store(&hrow[0], wasm_f64x2_relaxed_madd(wjr, j01, wasm_v128_load(&hrow[0])));
        wasm_v128_store(&hrow[2], wasm_f64x2_relaxed_madd(wjr, j23, wasm_v128_load(&hrow[2])));
        wasm_v128_store(&hrow[4], wasm_f64x2_relaxed_madd(wjr, j45, wasm_v128_load(&hrow[4])));
    }
}

/* 3x3 Symmetric Jacobi Eigensolver (for 5-NN PCA edge direction extraction) */
static void sym3x3_eigen(const double A_in[9], double evals[3], double evecs[9]) {
    double A[9];
    memcpy(A, A_in, sizeof(A));
    memset(evecs, 0, sizeof(double) * 9);
    evecs[0] = 1.0; evecs[4] = 1.0; evecs[8] = 1.0;

    for (int iter = 0; iter < 15; iter++) {
        int p = 0, q = 1;
        double max_off = fabs(A[1]);
        if (fabs(A[2]) > max_off) { p = 0; q = 2; max_off = fabs(A[2]); }
        if (fabs(A[5]) > max_off) { p = 1; q = 2; max_off = fabs(A[5]); }
        if (max_off < 1e-11) break;

        double app = A[p * 3 + p];
        double aqq = A[q * 3 + q];
        double apq = A[p * 3 + q];
        double tau = (aqq - app) / (2.0 * apq);
        double t = (tau >= 0.0) ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
                                : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
        double c = 1.0 / sqrt(1.0 + t * t);
        double s = t * c;

        A[p * 3 + p] = app - t * apq;
        A[q * 3 + q] = aqq + t * apq;
        A[p * 3 + q] = A[q * 3 + p] = 0.0;

        for (int r = 0; r < 3; r++) {
            if (r == p || r == q) continue;
            double arp = A[r * 3 + p];
            double arq = A[r * 3 + q];
            A[r * 3 + p] = A[p * 3 + r] = c * arp - s * arq;
            A[r * 3 + q] = A[q * 3 + r] = s * arp + c * arq;
        }
        for (int r = 0; r < 3; r++) {
            double vp = evecs[r * 3 + p];
            double vq = evecs[r * 3 + q];
            evecs[r * 3 + p] = c * vp - s * vq;
            evecs[r * 3 + q] = s * vp + c * vq;
        }
    }

    evals[0] = A[0]; evals[1] = A[4]; evals[2] = A[8];
    /* Sort descending by eigenvalue */
    for (int i = 0; i < 2; i++) {
        for (int j = i + 1; j < 3; j++) {
            if (evals[j] > evals[i]) {
                double te = evals[i]; evals[i] = evals[j]; evals[j] = te;
                for (int r = 0; r < 3; r++) {
                    double tv = evecs[r * 3 + i];
                    evecs[r * 3 + i] = evecs[r * 3 + j];
                    evecs[r * 3 + j] = tv;
                }
            }
        }
    }
}

/* -------------------------------------------------------------------------
 * Memory64 XXH64 Hashed Voxel Submap
 * ------------------------------------------------------------------------- */
static uint64_t submap_key(int32_t vx, int32_t vy, int32_t vz) {
    int32_t c[3] = { vx, vy, vz };
    uint64_t h = XXH64(c, sizeof(c), 0x5355424D41503634ULL);
    return h ? h : 1ULL;
}

void submap_init(LoamSubmap *m, float corner_leaf, float surf_leaf) {
    m->corner_tbl = (SubmapVoxel *)glorp_calloc(SUBMAP_HASH_SLOTS, sizeof(SubmapVoxel));
    m->surf_tbl   = (SubmapVoxel *)glorp_calloc(SUBMAP_HASH_SLOTS, sizeof(SubmapVoxel));
    m->corner_pts = (LidarPoint *)glorp_malloc(SUBMAP_MAX_PTS * sizeof(LidarPoint));
    m->surf_pts   = (LidarPoint *)glorp_malloc(SUBMAP_MAX_PTS * sizeof(LidarPoint));
    m->num_corner_pts = 0;
    m->num_surf_pts = 0;
    m->corner_leaf = corner_leaf;
    m->surf_leaf = surf_leaf;
}

void submap_free(LoamSubmap *m) {
    glorp_free(m->corner_tbl);
    glorp_free(m->surf_tbl);
    glorp_free(m->corner_pts);
    glorp_free(m->surf_pts);
    memset(m, 0, sizeof(*m));
}

static void insert_cloud_into_table(SubmapVoxel *tbl, float inv_leaf,
                                    const SE3Pose *pose_world,
                                    const LidarPoint *pts, int32_t count) {
    for (int32_t i = 0; i < count; i++) {
        float wx, wy, wz;
        se3_transform_point_f(pose_world, pts[i].x, pts[i].y, pts[i].z, &wx, &wy, &wz);
        int32_t vx = (int32_t)floorf(wx * inv_leaf);
        int32_t vy = (int32_t)floorf(wy * inv_leaf);
        int32_t vz = (int32_t)floorf(wz * inv_leaf);
        uint64_t k = submap_key(vx, vy, vz);
        uint32_t slot = (uint32_t)(k & (SUBMAP_HASH_SLOTS - 1));
        for (uint32_t p = 0; p < 64; p++) {
            uint32_t s = (slot + p) & (SUBMAP_HASH_SLOTS - 1);
            if (!tbl[s].used) {
                tbl[s].used = 1;
                tbl[s].key = k;
                tbl[s].sx = wx; tbl[s].sy = wy; tbl[s].sz = wz;
                tbl[s].cnt = 1;
                tbl[s].ring = pts[i].ring;
                break;
            } else if (tbl[s].key == k) {
                if (tbl[s].cnt < 32) {
                    tbl[s].sx += wx; tbl[s].sy += wy; tbl[s].sz += wz;
                    tbl[s].cnt++;
                }
                break;
            }
        }
    }
}

void submap_insert_features(LoamSubmap *m, const SE3Pose *pose_world,
                            const LoamFeatures *feats) {
    insert_cloud_into_table(m->corner_tbl, 1.0f / m->corner_leaf, pose_world,
                            feats->corner_less, feats->num_corner_less);
    insert_cloud_into_table(m->surf_tbl, 1.0f / m->surf_leaf, pose_world,
                            feats->surf_less, feats->num_surf_less);
}

static int32_t materialize_table(const SubmapVoxel *tbl, LidarPoint *out, int32_t max_pts) {
    int32_t n = 0;
    for (uint32_t s = 0; s < SUBMAP_HASH_SLOTS && n < max_pts; s++) {
        if (!tbl[s].used) continue;
        float inv = 1.0f / (float)tbl[s].cnt;
        LidarPoint *p = &out[n++];
        p->x = tbl[s].sx * inv;
        p->y = tbl[s].sy * inv;
        p->z = tbl[s].sz * inv;
        p->range = sqrtf(p->x * p->x + p->y * p->y + p->z * p->z);
        p->rel_time = 0.0f;
        p->curvature = 0.0f;
        p->ring = tbl[s].ring;
        p->az_idx = 0;
        p->label = 0;
        p->valid = 1;
        p->pad = 0;
    }
    return n;
}

void submap_materialize(LoamSubmap *m) {
    m->num_corner_pts = materialize_table(m->corner_tbl, m->corner_pts, SUBMAP_MAX_PTS);
    m->num_surf_pts   = materialize_table(m->surf_tbl, m->surf_pts, SUBMAP_MAX_PTS);
}

/* -------------------------------------------------------------------------
 * Scan-to-Scan LOAM Odometry (Edge Line + Planar Patch LM Optimization)
 * ------------------------------------------------------------------------- */
void loam_scan_to_scan_odom(const LoamFeatures *curr,
                             const LoamFeatures *prev,
                             const KDTree64 *prev_corner_kd,
                             const KDTree64 *prev_surf_kd,
                             SE3Pose *rel_pose_io,
                             OdomFrameStats *stats) {
    SE3Pose pose = *rel_pose_io;
    double lambda = 1e-3;
    int32_t last_edges = 0, last_surfs = 0;
    double last_res_sum = 0.0;

    for (int iter = 0; iter < 10; iter++) {
        double H[36];
        double g[6];
        memset(H, 0, sizeof(H));
        memset(g, 0, sizeof(g));

        int32_t n_edge = 0, n_surf = 0;
        double res_sum = 0.0;

        /* Precompute twist for continuous intra-sweep deskewing */
        double xi_full[6];
        se3_to_twist(&pose, xi_full);

        /* 1. Sharp Edge Point-to-Line Correspondences */
        for (int32_t i = 0; i < curr->num_corner_sharp; i++) {
            const LidarPoint *pi = &curr->corner_sharp[i];

            /* Deskew point to start of current sweep & project into previous frame */
            double alpha = (double)pi->rel_time;
            double xi_pt[6];
            for (int k = 0; k < 6; k++) xi_pt[k] = xi_full[k] * (1.0 - 0.15 * alpha);
            SE3Pose T_pt;
            se3_from_twist(&T_pt, xi_pt);

            double px, py, pz;
            se3_transform_point_d(&T_pt, (double)pi->x, (double)pi->y, (double)pi->z, &px, &py, &pz);

            float d2_j = 0.0f;
            int32_t idx_j = kdtree64_nearest1(prev_corner_kd, (float)px, (float)py, (float)pz, &d2_j);
            if (idx_j < 0 || d2_j > 4.0f) continue;

            const LidarPoint *pj = &prev->corner_less[idx_j];
            int32_t ring_j = (int32_t)pj->ring;

            /* Search nearby scan rings in prev_corner_less for second edge point l */
            int32_t idx_l = -1;
            float best_d2_l = 4.0f;
            int32_t lo = idx_j - 40; if (lo < 0) lo = 0;
            int32_t hi = idx_j + 40; if (hi >= prev->num_corner_less) hi = prev->num_corner_less - 1;
            for (int32_t c = lo; c <= hi; c++) {
                int32_t rc = (int32_t)prev->corner_less[c].ring;
                if (rc == ring_j) continue;
                int32_t dr = rc - ring_j;
                if (dr < -2 || dr > 2) continue;
                float d2 = loam_sqdist_relaxed((float)px, (float)py, (float)pz,
                                               prev->corner_less[c].x, prev->corner_less[c].y, prev->corner_less[c].z);
                if (d2 < best_d2_l) {
                    best_d2_l = d2;
                    idx_l = c;
                }
            }
            if (idx_l < 0) continue;

            const LidarPoint *pl = &prev->corner_less[idx_l];
            /* Edge line direction u = (pj - pl) / ||pj - pl|| */
            double lx = (double)pj->x - (double)pl->x;
            double ly = (double)pj->y - (double)pl->y;
            double lz = (double)pj->z - (double)pl->z;
            double lnorm = sqrt(lx * lx + ly * ly + lz * lz);
            if (lnorm < 0.04) continue;
            lx /= lnorm; ly /= lnorm; lz /= lnorm;

            /* Vector from line point pj to transformed point p */
            double vx = px - (double)pj->x;
            double vy = py - (double)pj->y;
            double vz = pz - (double)pj->z;
            double proj = vx * lx + vy * ly + vz * lz;
            /* Perpendicular residual vector e = v - (v . u) u */
            double ex = vx - proj * lx;
            double ey = vy - proj * ly;
            double ez = vz - proj * lz;
            double dist = sqrt(ex * ex + ey * ey + ez * ez);
            if (dist < 1e-6 || dist > 1.2) continue;

            double nx = ex / dist, ny = ey / dist, nz = ez / dist;
            /* Robust LOAM weight */
            double s = 1.0 - 0.85 * dist;
            if (s <= 0.1) continue;
            double w = s * s;

            /* Exact SE(3) left-perturbation Jacobian: d(p)/dxi = [-[p]_x, I]
             * d(dist)/dxi = n^T * [-[p]_x, I] = [(p x n)^T, n^T] */
            double J[6];
            J[0] = py * nz - pz * ny;
            J[1] = pz * nx - px * nz;
            J[2] = px * ny - py * nx;
            J[3] = nx;
            J[4] = ny;
            J[5] = nz;

            accumulate_normal_eq(H, g, J, dist, w);
            n_edge++;
            res_sum += dist;
        }

        /* 2. Flat Surface Point-to-Plane Correspondences */
        for (int32_t i = 0; i < curr->num_surf_flat; i++) {
            const LidarPoint *pi = &curr->surf_flat[i];

            double alpha = (double)pi->rel_time;
            double xi_pt[6];
            for (int k = 0; k < 6; k++) xi_pt[k] = xi_full[k] * (1.0 - 0.15 * alpha);
            SE3Pose T_pt;
            se3_from_twist(&T_pt, xi_pt);

            double px, py, pz;
            se3_transform_point_d(&T_pt, (double)pi->x, (double)pi->y, (double)pi->z, &px, &py, &pz);

            KDResult knn;
            kdtree64_knn(prev_surf_kd, (float)px, (float)py, (float)pz, 5, 4.0f, &knn);
            if (knn.count < 3) continue;

            const LidarPoint *pj = &prev->surf_less[knn.idx[0]];
            const LidarPoint *pl = &prev->surf_less[knn.idx[1]];
            const LidarPoint *pm = &prev->surf_less[knn.idx[2]];

            /* Try to find a non-collinear third point if idx[2] is collinear */
            double ux = (double)pl->x - (double)pj->x;
            double uy = (double)pl->y - (double)pj->y;
            double uz = (double)pl->z - (double)pj->z;

            double nx = 0.0, ny = 0.0, nz = 0.0, nnorm = 0.0;
            for (int32_t c = 2; c < knn.count; c++) {
                const LidarPoint *cand = &prev->surf_less[knn.idx[c]];
                double vx = (double)cand->x - (double)pj->x;
                double vy = (double)cand->y - (double)pj->y;
                double vz = (double)cand->z - (double)pj->z;
                double cx = uy * vz - uz * vy;
                double cy = uz * vx - ux * vz;
                double cz = ux * vy - uy * vx;
                double cn = sqrt(cx * cx + cy * cy + cz * cz);
                if (cn > nnorm) {
                    nnorm = cn;
                    nx = cx; ny = cy; nz = cz;
                    pm = cand;
                }
            }
            (void)pm;
            if (nnorm < 1e-4) continue;
            nx /= nnorm; ny /= nnorm; nz /= nnorm;

            double r = (px - (double)pj->x) * nx + (py - (double)pj->y) * ny + (pz - (double)pj->z) * nz;
            double abs_r = fabs(r);
            if (abs_r > 1.2) continue;

            double s = 1.0 - 0.85 * abs_r / sqrt(px * px + py * py + pz * pz + 1.0);
            if (s <= 0.1) continue;
            double w = s * s;

            double J[6];
            J[0] = py * nz - pz * ny;
            J[1] = pz * nx - px * nz;
            J[2] = px * ny - py * nx;
            J[3] = nx;
            J[4] = ny;
            J[5] = nz;

            accumulate_normal_eq(H, g, J, r, w);
            n_surf++;
            res_sum += abs_r;
        }

        last_edges = n_edge;
        last_surfs = n_surf;
        last_res_sum = res_sum;
        if (n_edge + n_surf < 12) break;

        /* Levenberg-Marquardt damping */
        for (int d = 0; d < 6; d++) {
            H[d * 6 + d] += lambda * (H[d * 6 + d] + 1.0);
        }

        double delta[6];
        double min_diag = 0.0;
        if (!solve_6x6_ldlt(H, g, delta, &min_diag)) {
            lambda *= 10.0;
            stats->degenerate_flags++;
            continue;
        }
        if (min_diag < 1.5) stats->degenerate_flags++;

        /* Clamp step size for stability */
        double rot_step = sqrt(delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2]);
        double tr_step  = sqrt(delta[3] * delta[3] + delta[4] * delta[4] + delta[5] * delta[5]);
        if (rot_step > 0.25) {
            double sc = 0.25 / rot_step;
            delta[0] *= sc; delta[1] *= sc; delta[2] *= sc;
        }
        if (tr_step > 0.5) {
            double sc = 0.5 / tr_step;
            delta[3] *= sc; delta[4] *= sc; delta[5] *= sc;
        }

        SE3Pose dT, updated;
        se3_from_twist(&dT, delta);
        se3_compose(&updated, &dT, &pose);
        pose = updated;
        lambda *= 0.6;
        if (lambda < 1e-6) lambda = 1e-6;

        if (rot_step < 1e-4 && tr_step < 5e-4) break;
    }

    *rel_pose_io = pose;
    stats->edge_corrs = last_edges;
    stats->surf_corrs = last_surfs;
    stats->mean_residual = (last_edges + last_surfs > 0)
                         ? (last_res_sum / (double)(last_edges + last_surfs))
                         : 0.0;
}

/* -------------------------------------------------------------------------
 * Scan-to-Map Registration (5-NN PCA Line Fit + 5-NN Plane Fit + LM)
 * ------------------------------------------------------------------------- */
void loam_scan_to_map_refine(const LoamFeatures *curr,
                             const LoamSubmap *map,
                             const KDTree64 *map_corner_kd,
                             const KDTree64 *map_surf_kd,
                             SE3Pose *world_pose_io,
                             OdomFrameStats *stats) {
    SE3Pose pose = *world_pose_io;
    double lambda = 1e-3;
    int32_t map_edges = 0, map_surfs = 0;

    for (int iter = 0; iter < 6; iter++) {
        double H[36];
        double g[6];
        memset(H, 0, sizeof(H));
        memset(g, 0, sizeof(g));
        map_edges = 0;
        map_surfs = 0;

        /* 1. Map Edge Correspondences via 5-NN Covariance PCA */
        for (int32_t i = 0; i < curr->num_corner_sharp; i++) {
            const LidarPoint *pi = &curr->corner_sharp[i];
            double px, py, pz;
            se3_transform_point_d(&pose, (double)pi->x, (double)pi->y, (double)pi->z, &px, &py, &pz);

            KDResult knn;
            kdtree64_knn(map_corner_kd, (float)px, (float)py, (float)pz, 5, 2.25f, &knn);
            if (knn.count < 5) continue;

            double cx = 0.0, cy = 0.0, cz = 0.0;
            for (int k = 0; k < 5; k++) {
                const LidarPoint *mp = &map->corner_pts[knn.idx[k]];
                cx += mp->x; cy += mp->y; cz += mp->z;
            }
            cx *= 0.2; cy *= 0.2; cz *= 0.2;

            double cov[9];
            memset(cov, 0, sizeof(cov));
            for (int k = 0; k < 5; k++) {
                const LidarPoint *mp = &map->corner_pts[knn.idx[k]];
                double dx = mp->x - cx, dy = mp->y - cy, dz = mp->z - cz;
                cov[0] += dx * dx; cov[1] += dx * dy; cov[2] += dx * dz;
                cov[4] += dy * dy; cov[5] += dy * dz; cov[8] += dz * dz;
            }
            cov[3] = cov[1]; cov[6] = cov[2]; cov[7] = cov[5];

            double evals[3], evecs[9];
            sym3x3_eigen(cov, evals, evecs);
            /* Strong line structure: largest eigenvalue >> second largest */
            if (evals[0] <= 3.0 * evals[1] + 1e-6) continue;

            double ux = evecs[0], uy = evecs[3], uz = evecs[6];
            double vx = px - cx, vy = py - cy, vz = pz - cz;
            double proj = vx * ux + vy * uy + vz * uz;
            double ex = vx - proj * ux;
            double ey = vy - proj * uy;
            double ez = vz - proj * uz;
            double dist = sqrt(ex * ex + ey * ey + ez * ez);
            if (dist < 1e-6 || dist > 0.9) continue;

            double nx = ex / dist, ny = ey / dist, nz = ez / dist;
            double s = 1.0 - 0.9 * dist;
            if (s <= 0.1) continue;

            double J[6] = {
                py * nz - pz * ny,
                pz * nx - px * nz,
                px * ny - py * nx,
                nx, ny, nz
            };
            accumulate_normal_eq(H, g, J, dist, s * s);
            map_edges++;
        }

        /* 2. Map Surface Correspondences via 5-NN PCA Normal Estimation */
        for (int32_t i = 0; i < curr->num_surf_flat; i++) {
            const LidarPoint *pi = &curr->surf_flat[i];
            double px, py, pz;
            se3_transform_point_d(&pose, (double)pi->x, (double)pi->y, (double)pi->z, &px, &py, &pz);

            KDResult knn;
            kdtree64_knn(map_surf_kd, (float)px, (float)py, (float)pz, 5, 2.25f, &knn);
            if (knn.count < 5) continue;

            double cx = 0.0, cy = 0.0, cz = 0.0;
            for (int k = 0; k < 5; k++) {
                const LidarPoint *mp = &map->surf_pts[knn.idx[k]];
                cx += mp->x; cy += mp->y; cz += mp->z;
            }
            cx *= 0.2; cy *= 0.2; cz *= 0.2;

            double cov[9];
            memset(cov, 0, sizeof(cov));
            for (int k = 0; k < 5; k++) {
                const LidarPoint *mp = &map->surf_pts[knn.idx[k]];
                double dx = mp->x - cx, dy = mp->y - cy, dz = mp->z - cz;
                cov[0] += dx * dx; cov[1] += dx * dy; cov[2] += dx * dz;
                cov[4] += dy * dy; cov[5] += dy * dz; cov[8] += dz * dz;
            }
            cov[3] = cov[1]; cov[6] = cov[2]; cov[7] = cov[5];

            double evals[3], evecs[9];
            sym3x3_eigen(cov, evals, evecs);
            /* Strong planar patch: smallest eigenvalue << middle eigenvalue */
            if (evals[2] > 0.15 * evals[1] + 1e-5) continue;

            double nx = evecs[2], ny = evecs[5], nz = evecs[8];
            double r = (px - cx) * nx + (py - cy) * ny + (pz - cz) * nz;
            double abs_r = fabs(r);
            if (abs_r > 0.9) continue;

            double s = 1.0 - 0.9 * abs_r;
            if (s <= 0.1) continue;

            double J[6] = {
                py * nz - pz * ny,
                pz * nx - px * nz,
                px * ny - py * nx,
                nx, ny, nz
            };
            accumulate_normal_eq(H, g, J, r, s * s);
            map_surfs++;
        }

        if (map_edges + map_surfs < 15) break;

        for (int d = 0; d < 6; d++) {
            H[d * 6 + d] += lambda * (H[d * 6 + d] + 1.0);
        }

        double delta[6];
        if (!solve_6x6_ldlt(H, g, delta, NULL)) {
            lambda *= 10.0;
            continue;
        }

        double rot_step = sqrt(delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2]);
        double tr_step  = sqrt(delta[3] * delta[3] + delta[4] * delta[4] + delta[5] * delta[5]);
        if (rot_step > 0.15) {
            double sc = 0.15 / rot_step;
            delta[0] *= sc; delta[1] *= sc; delta[2] *= sc;
        }
        if (tr_step > 0.35) {
            double sc = 0.35 / tr_step;
            delta[3] *= sc; delta[4] *= sc; delta[5] *= sc;
        }

        SE3Pose dT, updated;
        se3_from_twist(&dT, delta);
        se3_compose(&updated, &dT, &pose);
        pose = updated;
        lambda *= 0.65;
        if (rot_step < 1e-4 && tr_step < 4e-4) break;
    }

    *world_pose_io = pose;
    stats->map_edge_corrs = map_edges;
    stats->map_surf_corrs = map_surfs;
}
