#include <stdlib.h>
#include <math.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "hdbscan.h"

static void hash_quant_f64(XXH64_state_t *st, double v, double scale) {
    if (v > 1e9) v = 1e9;
    if (v < -1e9) v = -1e9;
    int64_t q = (int64_t)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    XXH64_update(st, &q, sizeof(q));
}

static bool verify_mst_kat(void) {
    /* 4 points forming a square of side 1.0 + diagonal sqrt(2):
     * core_dist (min_samples=2) = 1.0 for all 4 -> mutual reachability edges of side 1.0 -> MST weight = 3.0 */
    double sq[8] = {0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0};
    double core[4];
    MstEdge edges[3];
    compute_core_distances(sq, 4, 2, 2, core);
    for (int i = 0; i < 4; i++) {
        if (fabs(core[i] - 1.0) > 1e-9) return false;
    }
    double w = prim_mutual_reachability_mst(sq, 4, 2, core, edges);
    if (fabs(w - 3.0) > 1e-9) return false;
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_mst_kat()) {
        return 0xDEAD0001ULL;
    }

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4DB5CA400001ULL);

    double *pts = (double *)malloc(320 * 3 * sizeof(double));

    /* Dataset 1: 3D multi-density clusters + uniform background noise */
    int32_t n1 = gen_multidensity_3d(pts, 0x4DB53D000001ULL);
    HdbscanResult r1 = run_hdbscan(pts, n1, 3, 6, 18);
    if (r1.num_clusters != 3 || r1.noise_count < 25) {
        return 0xDEAD0002ULL;
    }
    XXH64_update(st, &r1.num_clusters, sizeof(r1.num_clusters));
    XXH64_update(st, &r1.noise_count, sizeof(r1.noise_count));
    XXH64_update(st, &r1.num_condensed_clusters, sizeof(r1.num_condensed_clusters));
    hash_quant_f64(st, r1.mst_total_weight, 10000.0);
    XXH64_update(st, r1.labels, (size_t)n1 * sizeof(int32_t));
    for (int32_t i = 0; i < n1; i++) {
        hash_quant_f64(st, r1.probs[i], 10000.0);
        hash_quant_f64(st, r1.outlier_scores[i], 10000.0);
    }

    /* Dataset 2: 2D variable-density arc + island + diffuse blob + outliers */
    int32_t n2 = gen_variable_2d(pts, 0x4DB52D000002ULL);
    HdbscanResult r2 = run_hdbscan(pts, n2, 2, 5, 16);
    if (r2.num_clusters != 3 || r2.noise_count < 20) {
        return 0xDEAD0003ULL;
    }
    XXH64_update(st, &r2.num_clusters, sizeof(r2.num_clusters));
    XXH64_update(st, &r2.noise_count, sizeof(r2.noise_count));
    XXH64_update(st, &r2.num_condensed_clusters, sizeof(r2.num_condensed_clusters));
    hash_quant_f64(st, r2.mst_total_weight, 10000.0);
    XXH64_update(st, r2.labels, (size_t)n2 * sizeof(int32_t));
    for (int32_t i = 0; i < n2; i++) {
        hash_quant_f64(st, r2.probs[i], 10000.0);
        hash_quant_f64(st, r2.outlier_scores[i], 10000.0);
    }

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
