module main;

import kdtree;
import dbscan;
import corpus;
import math_rng;

dbscan::DbscanWorkspace g_ws;
float[kdtree::MAX_POINTS * kdtree::MAX_DIMS] g_pts;

fn ulong hash_dbscan_result(ulong h, dbscan::DbscanResult* res, int* labels, uint n) {
    h = math_rng::fnv1a64_u32(h, res.num_clusters);
    h = math_rng::fnv1a64_u32(h, res.core_count);
    h = math_rng::fnv1a64_u32(h, res.border_count);
    h = math_rng::fnv1a64_u32(h, res.noise_count);
    h = math_rng::fnv1a64_u32(h, res.kd_nodes);
    for (uint i = 0; i < n; i++) {
        h = math_rng::fnv1a64_u32(h, (uint)labels[i]);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    // Dataset 1: 2D concentric rings + interleaved moons + outliers
    uint n1 = corpus::gen_rings_and_moons(&g_pts, 0xDB5C_4A01_0001_0001);
    dbscan::DbscanResult r1 = dbscan::run_dbscan(&g_ws, &g_pts, n1, 2, 0.42f, 5);
    if (!dbscan::verify_kdtree_exact(&g_ws, &g_pts, n1, 2, 0.42f * 0.42f)) {
        return 0xDEAD0001;
    }
    if (r1.num_clusters != 4 || r1.noise_count < 30 || r1.core_count < 550) {
        return 0xDEAD0002;
    }
    h = hash_dbscan_result(h, &r1, &g_ws.labels, n1);

    // Dataset 2: 4D anisotropic Gaussian clusters + outliers
    uint n2 = corpus::gen_4d_clusters(&g_pts, 0xDB5C_4A02_0002_0002);
    dbscan::DbscanResult r2 = dbscan::run_dbscan(&g_ws, &g_pts, n2, 4, 0.95f, 6);
    if (!dbscan::verify_kdtree_exact(&g_ws, &g_pts, n2, 4, 0.95f * 0.95f)) {
        return 0xDEAD0003;
    }
    if (r2.num_clusters != 5 || r2.noise_count < 24 || r2.core_count < 420) {
        return 0xDEAD0004;
    }
    h = hash_dbscan_result(h, &r2, &g_ws.labels, n2);

    return h;
}
