#include "factor_graph.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace slam2d {

uint64_t run_pose_graph_slam(void) {
    PoseGraph g;
    build_multikm_slam_graph(g, 0x202612184601ULL);

    GcEdgeDesc *gc_edges = (GcEdgeDesc *)glorp_malloc((size_t)g.n_factors * sizeof(GcEdgeDesc));
    for (int32_t k = 0; k < g.n_factors; k++) {
        gc_edges[k].i = g.factors[k].i;
        gc_edges[k].j = g.factors[k].j;
        gc_edges[k].kind = g.factors[k].kind;
        gc_edges[k].pad = 0;
        gc_edges[k].meas_x = g.factors[k].meas_x;
        gc_edges[k].meas_y = g.factors[k].meas_y;
        gc_edges[k].meas_th = g.factors[k].meas_th;
        gc_edges[k].info_x = g.factors[k].info[0];
        gc_edges[k].info_y = g.factors[k].info[1];
        gc_edges[k].info_th = g.factors[k].info[2];
    }
    gc_slam_load_graph((const double *)g.poses, g.n_poses, gc_edges, g.n_factors);
    uint64_t gc_init_hash = gc_slam_eval_residuals((const double *)g.poses, g.n_poses);

    int32_t *pose_perm = (int32_t *)glorp_malloc((size_t)g.n_poses * sizeof(int32_t));
    int32_t *pose_inv_perm = (int32_t *)glorp_malloc((size_t)g.n_poses * sizeof(int32_t));
    compute_amd_pose_ordering(g, pose_perm, pose_inv_perm);

    const int32_t n_dofs = g.n_poses * 3;
    double *rhs = (double *)glorp_malloc((size_t)n_dofs * sizeof(double));
    double *dx = (double *)glorp_malloc((size_t)n_dofs * sizeof(double));

    uint64_t tree_digest = 0;
    for (int iter = 0; iter < 10; iter++) {
        SparseCSC H{};
        LDLTFactor F{};
        assemble_normal_equations(g, H, rhs);
        solve_sparse_ldlt(H, pose_perm, pose_inv_perm, rhs, dx, F);

        if (iter == 0 || iter == 9) {
            tree_digest ^= gc_slam_elim_tree_energy(F.etree, F.d_val, n_dofs);
        }

        double step_norm2 = 0.0;
        for (int32_t p = 0; p < g.n_poses; p++) {
            double ux = dx[p * 3 + 0];
            double uy = dx[p * 3 + 1];
            double uth = dx[p * 3 + 2];
            g.poses[p].x += ux;
            g.poses[p].y += uy;
            g.poses[p].theta = wrap_pi(g.poses[p].theta + uth);
            step_norm2 += ux * ux + uy * uy + uth * uth;
        }

        free_sparse_csc(H);
        free_ldlt_factor(F);
        g.total_chi2 = evaluate_chi2(g);
        if (step_norm2 < 1e-10) break;
    }

    uint64_t gc_final_hash = gc_slam_eval_residuals((const double *)g.poses, g.n_poses);

    /* Compute RMS ATE against ground truth & relaxed-SIMD quantized summary */
    double ate2 = 0.0;
    float simd_probe[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float simd_w[4] = {1.0f, 1.0f, 0.5f, 0.25f};
    for (int32_t p = 0; p < g.n_poses; p++) {
        double ex = g.poses[p].x - g.gt_poses[p].x;
        double ey = g.poses[p].y - g.gt_poses[p].y;
        ate2 += ex * ex + ey * ey;
        simd_probe[p & 3] += (float)(fabs(ex) + fabs(ey));
    }
    float simd_score = relaxed_dot4(simd_probe, simd_w);

    uint64_t quant[6];
    quant[0] = (uint64_t)(g.total_chi2 * 100.0);
    quant[1] = (uint64_t)(sqrt(ate2 / (double)g.n_poses) * 10000.0);
    quant[2] = gc_init_hash;
    quant[3] = gc_final_hash;
    quant[4] = tree_digest;
    quant[5] = (uint64_t)(simd_score * 1000.0f);

    uint64_t h = XXH64(g.poses, (size_t)g.n_poses * sizeof(Pose2), 0x4601ULL);
    h = XXH64(quant, sizeof(quant), h);
    return h;
}

} // namespace slam2d

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_slam_reset();
    return slam2d::run_pose_graph_slam();
}
