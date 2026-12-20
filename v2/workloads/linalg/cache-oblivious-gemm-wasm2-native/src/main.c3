module main;

import mem;
import morton;
import gemm;

gemm::GemmWorkspace g_ws;

fn void fill_morton_matrix(double* z_dst, uint rows, uint cols, uint dim, ulong seed) {
    ulong rng = seed;
    uint total = dim * dim;
    for (uint i = 0; i < total; i++) z_dst[i] = 0.0;
    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols; c++) {
            double val = ((double)(mem::splitmix64(&rng) % 2001) - 1000.0) * 0.0025;
            z_dst[morton::morton_encode(r, c)] = val;
        }
    }
}

// Verify C = alpha * A * B + beta * C_init using deterministic Freivalds vector test
fn double verify_freivalds(double* za, double* zb, double* zc, double* zc_init, uint dim, double alpha, double beta, ulong seed) {
    ulong rng = seed;
    double max_rel = 0.0;
    for (uint trial = 0; trial < 3; trial++) {
        for (uint i = 0; i < dim; i++) {
            g_ws.v_probe[i] = ((double)(mem::splitmix64(&rng) % 1001) - 500.0) * 0.01;
        }
        // lhs = C * v
        morton::morton_matvec(zc, dim, &g_ws.v_probe[0], &g_ws.tmp1[0]);
        // tmp2 = B * v, tmp3 = A * tmp2
        morton::morton_matvec(zb, dim, &g_ws.v_probe[0], &g_ws.tmp2[0]);
        morton::morton_matvec(za, dim, &g_ws.tmp2[0], &g_ws.tmp3[0]);
        // rhs = alpha * tmp3 + beta * (C_init * v)
        morton::morton_matvec(zc_init, dim, &g_ws.v_probe[0], &g_ws.tmp2[0]);

        double err2 = 0.0;
        double ref2 = 0.0;
        for (uint i = 0; i < dim; i++) {
            double rhs = alpha * g_ws.tmp3[i] + beta * g_ws.tmp2[i];
            double diff = g_ws.tmp1[i] - rhs;
            err2 += diff * diff;
            ref2 += rhs * rhs;
        }
        double rel = mem::sqrt_d(err2) / (mem::sqrt_d(ref2) + 1e-12);
        if (rel > max_rel) max_rel = rel;
    }
    return max_rel;
}

fn ulong hash_morton_sample(ulong h, double* zc, uint dim) {
    uint total = dim * dim;
    uint step = total > 512 ? (total / 256) : 1;
    for (uint i = 0; i < total; i += step) {
        h = mem::fnv_mix_d(h, zc[i]);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 0xcbf29ce484222325;

    // Case 1: Exactness check on 64x64 against reference row-major GEMM
    ulong rng = 0x13579bdf2468ace0;
    for (uint i = 0; i < 64 * 64; i++) {
        g_ws.ref_a[i] = ((double)(mem::splitmix64(&rng) % 2001) - 1000.0) * 0.002;
        g_ws.ref_b[i] = ((double)(mem::splitmix64(&rng) % 2001) - 1000.0) * 0.002;
        g_ws.ref_c[i] = ((double)(mem::splitmix64(&rng) % 2001) - 1000.0) * 0.001;
    }
    morton::pack_to_morton(&g_ws.ref_a[0], 64, 64, &g_ws.za[0], 64);
    morton::pack_to_morton(&g_ws.ref_b[0], 64, 64, &g_ws.zb[0], 64);
    morton::pack_to_morton(&g_ws.ref_c[0], 64, 64, &g_ws.zc[0], 64);

    gemm::z_gemm(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], 64, 1.25, 0.75);
    gemm::ref_gemm_rowmajor(&g_ws.ref_a[0], &g_ws.ref_b[0], &g_ws.ref_c[0], 64, 64, 64, 1.25, 0.75);
    morton::unpack_from_morton(&g_ws.zc[0], &g_ws.tmp_c[0], 64, 64);

    double max_diff = 0.0;
    for (uint i = 0; i < 64 * 64; i++) {
        double d = mem::fabs_d(g_ws.tmp_c[i] - g_ws.ref_c[i]);
        if (d > max_diff) max_diff = d;
    }
    if (max_diff > 1e-10) return 0xDEAD0001;
    digest = hash_morton_sample(digest, &g_ws.zc[0], 64);

    // Case 2: 128x128 full Morton cache-oblivious GEMM
    fill_morton_matrix(&g_ws.za[0], 128, 128, 128, 0xaabbccddeeff0011);
    fill_morton_matrix(&g_ws.zb[0], 128, 128, 128, 0x2233445566778899);
    fill_morton_matrix(&g_ws.zc_init[0], 128, 128, 128, 0xdeadbeef12345678);
    for (uint i = 0; i < 128 * 128; i++) g_ws.zc[i] = g_ws.zc_init[i];
    gemm::z_gemm(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], 128, -0.85, 0.5);
    if (verify_freivalds(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], &g_ws.zc_init[0], 128, -0.85, 0.5, 0x7777) > 1e-11) {
        return 0xDEAD0002;
    }
    digest = hash_morton_sample(digest, &g_ws.zc[0], 128);

    // Case 3: Rectangular 192x160 * 160x144 embedded in 256x256 Z-Morton layout
    fill_morton_matrix(&g_ws.za[0], 192, 160, 256, 0x0f1e2d3c4b5a6978);
    fill_morton_matrix(&g_ws.zb[0], 160, 144, 256, 0x8796a5b4c3d2e1f0);
    fill_morton_matrix(&g_ws.zc_init[0], 192, 144, 256, 0x1020304050607080);
    for (uint i = 0; i < 256 * 256; i++) g_ws.zc[i] = g_ws.zc_init[i];
    gemm::z_gemm(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], 256, 1.0, 1.0);
    if (verify_freivalds(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], &g_ws.zc_init[0], 256, 1.0, 1.0, 0x9999) > 1e-11) {
        return 0xDEAD0003;
    }
    digest = hash_morton_sample(digest, &g_ws.zc[0], 256);

    // Case 4: Full 256x256 Z-Morton cache-oblivious GEMM
    fill_morton_matrix(&g_ws.za[0], 256, 256, 256, 0xfeedface00001111);
    fill_morton_matrix(&g_ws.zb[0], 256, 256, 256, 0xcafebabe22223333);
    for (uint i = 0; i < 256 * 256; i++) g_ws.zc_init[i] = 0.0;
    gemm::z_gemm(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], 256, 1.0, 0.0);
    if (verify_freivalds(&g_ws.za[0], &g_ws.zb[0], &g_ws.zc[0], &g_ws.zc_init[0], 256, 1.0, 0.0, 0x5555) > 1e-11) {
        return 0xDEAD0004;
    }
    digest = hash_morton_sample(digest, &g_ws.zc[0], 256);

    return digest;
}
