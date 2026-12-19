#include "factor_graph.hpp"
#include "glorp_shim.h"

namespace slam2d {

static double pseudo_normal(uint64_t *rng) {
    /* Central-limit deterministic Gaussian sample in [-6, 6] */
    double acc = 0.0;
    for (int k = 0; k < 12; k++) {
        uint64_t u = glorp_splitmix64(rng);
        acc += (double)(u >> 11) * (1.0 / 9007199254740992.0);
    }
    return acc - 6.0;
}

void build_multikm_slam_graph(PoseGraph &g, uint64_t seed) {
    g.n_poses = 180;
    g.n_factors = 0;
    g.loop_closures = 0;
    g.poses = (Pose2 *)glorp_calloc((size_t)g.n_poses, sizeof(Pose2));
    g.gt_poses = (Pose2 *)glorp_calloc((size_t)g.n_poses, sizeof(Pose2));
    g.factors = (EdgeFactor *)glorp_calloc(MAX_FACTORS, sizeof(EdgeFactor));

    uint64_t rng = seed;

    /* Generate a multi-kilometer multi-loop Manhattan corridor ground truth (~2.7 km total path) */
    Pose2 cur{0.0, 0.0, 0.0};
    g.gt_poses[0] = cur;
    for (int32_t i = 1; i < g.n_poses; i++) {
        double step_len = 15.0; /* 15 m per keyframe => 2.7 km trajectory */
        double turn = 0.0;
        /* Rectangular nested loops of period 36 keyframes plus figure-8 crossover */
        int32_t mod = i % 36;
        if (mod == 9 || mod == 18 || mod == 27 || mod == 0) {
            turn = (i < 108) ? (kPi * 0.5) : (-kPi * 0.5);
        } else if (i % 19 == 0) {
            turn = 0.08 * sin((double)i * 0.17);
        }
        Pose2 delta{step_len, 0.0, turn};
        cur = se2_compose(cur, delta);
        g.gt_poses[i] = cur;
    }

    /* Synthesize noisy odometry (systematic yaw bias + stochastic drift) to build initial estimate */
    g.poses[0] = g.gt_poses[0];
    for (int32_t i = 0; i < g.n_poses - 1; i++) {
        Pose2 true_rel = se2_between(g.gt_poses[i], g.gt_poses[i + 1]);
        double nx = 0.06 * pseudo_normal(&rng);
        double ny = 0.04 * pseudo_normal(&rng);
        double nth = 0.004 * pseudo_normal(&rng) + 0.0032; /* systematic heading bias */

        EdgeFactor &e = g.factors[g.n_factors++];
        e.i = i;
        e.j = i + 1;
        e.kind = FACTOR_ODOM;
        e.meas_x = true_rel.x + nx;
        e.meas_y = true_rel.y + ny;
        e.meas_th = wrap_pi(true_rel.theta + nth);
        e.info[0] = 80.0;
        e.info[1] = 100.0;
        e.info[2] = 900.0;
        e.huber_delta = 0.0;

        Pose2 meas_pose{e.meas_x, e.meas_y, e.meas_th};
        g.poses[i + 1] = se2_compose(g.poses[i], meas_pose);
    }

    /* Add multi-scale spatial & periodic loop-closure factors */
    for (int32_t i = 0; i < g.n_poses; i += 3) {
        for (int32_t j = i + 12; j < g.n_poses; j += 4) {
            double dx = g.gt_poses[j].x - g.gt_poses[i].x;
            double dy = g.gt_poses[j].y - g.gt_poses[i].y;
            double dist2 = dx * dx + dy * dy;
            if (dist2 < 65.0 * 65.0 && g.n_factors < MAX_FACTORS) {
                Pose2 true_rel = se2_between(g.gt_poses[i], g.gt_poses[j]);
                EdgeFactor &e = g.factors[g.n_factors++];
                e.i = i;
                e.j = j;
                e.kind = FACTOR_LOOP;
                e.meas_x = true_rel.x + 0.05 * pseudo_normal(&rng);
                e.meas_y = true_rel.y + 0.05 * pseudo_normal(&rng);
                e.meas_th = wrap_pi(true_rel.theta + 0.003 * pseudo_normal(&rng));
                e.info[0] = 160.0;
                e.info[1] = 160.0;
                e.info[2] = 1800.0;
                e.huber_delta = 3.5;
                g.loop_closures++;
            }
        }
    }

    /* Add extra cross-loop anchors so graph has rich fill structure for AMD */
    for (int32_t k = 0; k < 24 && g.n_factors < MAX_FACTORS; k++) {
        int32_t i = (k * 7) % (g.n_poses - 40);
        int32_t j = i + 36 + (k % 5);
        if (j >= g.n_poses) continue;
        Pose2 true_rel = se2_between(g.gt_poses[i], g.gt_poses[j]);
        EdgeFactor &e = g.factors[g.n_factors++];
        e.i = i;
        e.j = j;
        e.kind = FACTOR_LOOP;
        /* Inject 2 mild outliers to exercise Huber IRLS reweighting */
        double outlier = (k == 5 || k == 17) ? 4.5 : 0.0;
        e.meas_x = true_rel.x + 0.04 * pseudo_normal(&rng) + outlier;
        e.meas_y = true_rel.y + 0.04 * pseudo_normal(&rng);
        e.meas_th = wrap_pi(true_rel.theta + 0.0025 * pseudo_normal(&rng));
        e.info[0] = 140.0;
        e.info[1] = 140.0;
        e.info[2] = 1600.0;
        e.huber_delta = 2.5;
        g.loop_closures++;
    }

    g.initial_chi2 = evaluate_chi2(g);
    g.total_chi2 = g.initial_chi2;
}

static inline void factor_residual_and_jacobian(
    const Pose2 &pi, const Pose2 &pj, const EdgeFactor &f,
    double e[3], double Ji[9], double Jj[9], double *weight_out)
{
    double c_m = cos(f.meas_th);
    double s_m = sin(f.meas_th);
    double th_im = pi.theta + f.meas_th;
    double c = cos(th_im);
    double s = sin(th_im);
    double dx = pj.x - pi.x;
    double dy = pj.y - pi.y;

    double mx_rot = c_m * f.meas_x + s_m * f.meas_y;
    double my_rot = -s_m * f.meas_x + c_m * f.meas_y;

    e[0] = c * dx + s * dy - mx_rot;
    e[1] = -s * dx + c * dy - my_rot;
    e[2] = wrap_pi(pj.theta - pi.theta - f.meas_th);

    /* Robust Huber weight based on whitened residual norm */
    double r2 = f.info[0] * e[0] * e[0] + f.info[1] * e[1] * e[1] + f.info[2] * e[2] * e[2];
    double w = 1.0;
    if (f.huber_delta > 0.0) {
        double r = sqrt(r2);
        if (r > f.huber_delta) {
            w = f.huber_delta / r;
        }
    }
    *weight_out = w;

    if (Ji && Jj) {
        /* Row 0 */
        Ji[0] = -c;  Ji[1] = -s;  Ji[2] = -s * dx + c * dy;
        Jj[0] =  c;  Jj[1] =  s;  Jj[2] = 0.0;
        /* Row 1 */
        Ji[3] =  s;  Ji[4] = -c;  Ji[5] = -c * dx - s * dy;
        Jj[3] = -s;  Jj[4] =  c;  Jj[5] = 0.0;
        /* Row 2 */
        Ji[6] = 0.0; Ji[7] = 0.0; Ji[8] = -1.0;
        Jj[6] = 0.0; Jj[7] = 0.0; Jj[8] =  1.0;
    }
}

double evaluate_chi2(const PoseGraph &g) {
    double chi2 = 0.0;
    for (int32_t k = 0; k < g.n_factors; k++) {
        const EdgeFactor &f = g.factors[k];
        double e[3], w = 1.0;
        factor_residual_and_jacobian(g.poses[f.i], g.poses[f.j], f, e, nullptr, nullptr, &w);
        double r2 = f.info[0] * e[0] * e[0] + f.info[1] * e[1] * e[1] + f.info[2] * e[2] * e[2];
        if (f.huber_delta > 0.0) {
            double r = sqrt(r2);
            if (r > f.huber_delta) {
                chi2 += f.huber_delta * (2.0 * r - f.huber_delta);
                continue;
            }
        }
        chi2 += r2;
    }
    /* Anchor prior on pose 0 */
    double ax = g.poses[0].x - g.gt_poses[0].x;
    double ay = g.poses[0].y - g.gt_poses[0].y;
    double ath = wrap_pi(g.poses[0].theta - g.gt_poses[0].theta);
    chi2 += 1e6 * (ax * ax + ay * ay + ath * ath);
    return chi2;
}

/* Assemble symmetric sparse normal equations H * dx = -b in scalar CSC format */
void assemble_normal_equations(const PoseGraph &g, SparseCSC &H, double *rhs) {
    const int32_t np = g.n_poses;
    const int32_t n = np * 3;
    H.n = n;

    for (int32_t i = 0; i < n; i++) rhs[i] = 0.0;

    /* Build pose-block adjacency counts (upper/full symmetric sparsity for scalar CSC) */
    int32_t *col_counts = (int32_t *)glorp_calloc((size_t)np, sizeof(int32_t));
    /* Use dense bitmask over np x np blocks (np=180 -> 32400 bytes, very fast and exact) */
    uint8_t *blk_present = (uint8_t *)glorp_calloc((size_t)(np * np), sizeof(uint8_t));
    for (int32_t p = 0; p < np; p++) blk_present[p * np + p] = 1;
    for (int32_t k = 0; k < g.n_factors; k++) {
        int32_t a = g.factors[k].i;
        int32_t b = g.factors[k].j;
        blk_present[a * np + b] = 1;
        blk_present[b * np + a] = 1;
    }

    int32_t nnz_blocks = 0;
    for (int32_t col_b = 0; col_b < np; col_b++) {
        int32_t cnt = 0;
        for (int32_t row_b = 0; row_b < np; row_b++) {
            if (blk_present[row_b * np + col_b]) cnt++;
        }
        col_counts[col_b] = cnt;
        nnz_blocks += cnt;
    }

    H.nnz = nnz_blocks * 9;
    H.col_ptr = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    H.row_idx = (int32_t *)glorp_malloc((size_t)H.nnz * sizeof(int32_t));
    H.values = (double *)glorp_calloc((size_t)H.nnz, sizeof(double));

    /* Map (row_b, col_b) -> block offset in col-major block storage */
    int32_t *blk_rows = (int32_t *)glorp_malloc((size_t)nnz_blocks * sizeof(int32_t));
    int32_t *blk_col_ptr = (int32_t *)glorp_malloc((size_t)(np + 1) * sizeof(int32_t));
    int32_t pos = 0;
    for (int32_t col_b = 0; col_b < np; col_b++) {
        blk_col_ptr[col_b] = pos;
        for (int32_t row_b = 0; row_b < np; row_b++) {
            if (blk_present[row_b * np + col_b]) {
                blk_rows[pos++] = row_b;
            }
        }
    }
    blk_col_ptr[np] = pos;

    /* Populate scalar CSC indices cleanly sorted by row_idx within each column */
    int32_t s_pos = 0;
    for (int32_t col_b = 0; col_b < np; col_b++) {
        int32_t b_start = blk_col_ptr[col_b];
        int32_t b_end = blk_col_ptr[col_b + 1];
        for (int32_t lc = 0; lc < 3; lc++) {
            H.col_ptr[col_b * 3 + lc] = s_pos;
            for (int32_t bi = b_start; bi < b_end; bi++) {
                int32_t row_b = blk_rows[bi];
                for (int32_t lr = 0; lr < 3; lr++) {
                    H.row_idx[s_pos++] = row_b * 3 + lr;
                }
            }
        }
    }
    H.col_ptr[n] = s_pos;

    auto find_block_slot = [&](int32_t row_b, int32_t col_b) -> int32_t {
        int32_t lo = blk_col_ptr[col_b];
        int32_t hi = blk_col_ptr[col_b + 1] - 1;
        while (lo <= hi) {
            int32_t mid = (lo + hi) >> 1;
            int32_t r = blk_rows[mid];
            if (r == row_b) return mid;
            if (r < row_b) lo = mid + 1;
            else hi = mid - 1;
        }
        return -1;
    };

    auto add_block_3x3 = [&](int32_t row_b, int32_t col_b, const double B[9]) {
        int32_t bi = find_block_slot(row_b, col_b);
        if (bi < 0) return;
        int32_t b_start = blk_col_ptr[col_b];
        int32_t b_count = blk_col_ptr[col_b + 1] - b_start;
        int32_t idx_in_col = bi - b_start;
        int32_t col_scalar_len = b_count * 3;
        int32_t col0 = H.col_ptr[col_b * 3];
        for (int32_t lc = 0; lc < 3; lc++) {
            int32_t base = col0 + lc * col_scalar_len + idx_in_col * 3;
            H.values[base + 0] += B[0 * 3 + lc];
            H.values[base + 1] += B[1 * 3 + lc];
            H.values[base + 2] += B[2 * 3 + lc];
        }
    };

    /* Accumulate J^T * W * J and -J^T * W * e */
    for (int32_t k = 0; k < g.n_factors; k++) {
        const EdgeFactor &f = g.factors[k];
        double e[3], Ji[9], Jj[9], w = 1.0;
        factor_residual_and_jacobian(g.poses[f.i], g.poses[f.j], f, e, Ji, Jj, &w);

        double wi[3] = { w * f.info[0], w * f.info[1], w * f.info[2] };
        double Hii[9] = {0}, Hij[9] = {0}, Hji[9] = {0}, Hjj[9] = {0};

        for (int r = 0; r < 3; r++) {
            for (int c = 0; c < 3; c++) {
                double sii = 0.0, sij = 0.0, sjj = 0.0;
                for (int m = 0; m < 3; m++) {
                    sii += Ji[m * 3 + r] * wi[m] * Ji[m * 3 + c];
                    sij += Ji[m * 3 + r] * wi[m] * Jj[m * 3 + c];
                    sjj += Jj[m * 3 + r] * wi[m] * Jj[m * 3 + c];
                }
                Hii[r * 3 + c] = sii;
                Hij[r * 3 + c] = sij;
                Hji[c * 3 + r] = sij;
                Hjj[r * 3 + c] = sjj;
            }
            double gi = 0.0, gj = 0.0;
            for (int m = 0; m < 3; m++) {
                gi += Ji[m * 3 + r] * wi[m] * e[m];
                gj += Jj[m * 3 + r] * wi[m] * e[m];
            }
            rhs[f.i * 3 + r] -= gi;
            rhs[f.j * 3 + r] -= gj;
        }

        add_block_3x3(f.i, f.i, Hii);
        add_block_3x3(f.i, f.j, Hij);
        add_block_3x3(f.j, f.i, Hji);
        add_block_3x3(f.j, f.j, Hjj);
    }

    /* Anchor pose 0 & apply tiny LM diagonal damping for numerical stability */
    double anchor_H[9] = {
        1e6, 0.0, 0.0,
        0.0, 1e6, 0.0,
        0.0, 0.0, 1e6
    };
    add_block_3x3(0, 0, anchor_H);
    rhs[0] -= 1e6 * (g.poses[0].x - g.gt_poses[0].x);
    rhs[1] -= 1e6 * (g.poses[0].y - g.gt_poses[0].y);
    rhs[2] -= 1e6 * wrap_pi(g.poses[0].theta - g.gt_poses[0].theta);

    double damp[9] = { 1e-4, 0, 0, 0, 1e-4, 0, 0, 0, 1e-4 };
    for (int32_t p = 0; p < np; p++) {
        add_block_3x3(p, p, damp);
    }

    glorp_free(col_counts);
    glorp_free(blk_present);
    glorp_free(blk_rows);
    glorp_free(blk_col_ptr);
}

void free_sparse_csc(SparseCSC &H) {
    if (H.col_ptr) glorp_free(H.col_ptr);
    if (H.row_idx) glorp_free(H.row_idx);
    if (H.values) glorp_free(H.values);
    H.col_ptr = nullptr;
    H.row_idx = nullptr;
    H.values = nullptr;
}

} // namespace slam2d
