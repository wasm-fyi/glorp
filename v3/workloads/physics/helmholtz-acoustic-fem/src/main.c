#include "helmholtz.h"
#include "xxhash.h"

static inline uint64_t quant_f64(double v, double scale) {
    if (!isfinite(v)) return 0ULL;
    double s = v * scale;
    if (s > 1e15) s = 1e15;
    if (s < -1e15) s = -1e15;
    return (uint64_t)(int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

static uint64_t solve_muffler_sweep(void) {
    AcousticMesh *mesh = build_muffler_mesh(10, 14, 10, 4, 10);
    ComplexCSR *csr = csr_build_sparsity(mesh);
    fem_assemble_base_matrices(mesh, csr);

    c64 *rhs = (c64 *)glorp_malloc(sizeof(c64) * (size_t)mesh->n_nodes);
    c64 *sol = (c64 *)glorp_malloc(sizeof(c64) * (size_t)mesh->n_nodes);

    const double c0 = 343.0; /* speed of sound in air (m/s) */
    const double freqs[7] = {240.0, 410.0, 580.0, 790.0, 1040.0, 1320.0, 1680.0};

    uint64_t buf[64];
    int idx = 0;
    buf[idx++] = (uint64_t)mesh->n_nodes;
    buf[idx++] = (uint64_t)mesh->n_tris;
    buf[idx++] = (uint64_t)csr->nnz;
    buf[idx++] = (uint64_t)(uint32_t)helmholtz_extconst_tag();

    for (int f_i = 0; f_i < 7; f_i++) {
        double k = 2.0 * M_PI * freqs[f_i] / c0;
        fem_assemble_frequency(mesh, csr, k, 0.02 * k, rhs);
        int sing = csr_compute_ilu0(csr);
        double rel_res = 0.0;
        int iters = gmres_solve_complex(csr, rhs, sol, 24, 12, 1e-8, &rel_res);

        /* Compute inlet & outlet RMS acoustic pressure and muffler Transmission Loss (dB) */
        double p_in_sq = 0.0, p_out_sq = 0.0;
        int n_in = 0, n_out = 0;
        for (int e = 0; e < mesh->n_bedges; e++) {
            BEdge be = mesh->bedges[e];
            double p0 = c_abs2(sol[be.n0]);
            double p1 = c_abs2(sol[be.n1]);
            if (be.bc_kind == BC_INLET) {
                p_in_sq += 0.5 * (p0 + p1);
                n_in++;
            } else if (be.bc_kind == BC_OUTLET) {
                p_out_sq += 0.5 * (p0 + p1);
                n_out++;
            }
        }
        double p_in_rms = sqrt(p_in_sq / (double)(n_in > 0 ? n_in : 1));
        double p_out_rms = sqrt(p_out_sq / (double)(n_out > 0 ? n_out : 1));
        double ratio = (p_in_rms > 1e-12 && p_out_rms > 1e-12) ? (p_in_rms / p_out_rms) : 1.0;
        double tl_db = 20.0 * (log(ratio) / log(10.0));

        /* Compute domain acoustic L2 norm */
        double p_l2 = 0.0;
        for (int i = 0; i < mesh->n_nodes; i++) p_l2 += c_abs2(sol[i]);
        p_l2 = sqrt(p_l2 / (double)mesh->n_nodes);

        buf[idx++] = (uint64_t)(iters + sing * 1000);
        buf[idx++] = quant_f64(tl_db, 1e5);
        buf[idx++] = quant_f64(p_l2, 1e6);
        buf[idx++] = quant_f64(rel_res, 1e9);
    }

    return XXH64(buf, (size_t)idx * sizeof(uint64_t), 0x43120172ULL);
}

static uint64_t solve_cavity_modes(void) {
    AcousticMesh *mesh = build_cavity_mesh(16, 12);
    ComplexCSR *csr = csr_build_sparsity(mesh);
    fem_assemble_base_matrices(mesh, csr);

    c64 *rhs = (c64 *)glorp_malloc(sizeof(c64) * (size_t)mesh->n_nodes);
    c64 *sol = (c64 *)glorp_malloc(sizeof(c64) * (size_t)mesh->n_nodes);

    /* Sweep across (1,0), (1,1), (2,1) acoustic standing-wave modes of 0.60m x 0.42m cavity */
    const double c0 = 343.0;
    const double freqs[4] = {286.0, 502.0, 704.0, 915.0};

    uint64_t buf[32];
    int idx = 0;
    for (int f_i = 0; f_i < 4; f_i++) {
        double k = 2.0 * M_PI * freqs[f_i] / c0;
        fem_assemble_frequency(mesh, csr, k, 0.05 * k, rhs);
        csr_compute_ilu0(csr);
        double rel_res = 0.0;
        int iters = gmres_solve_complex(csr, rhs, sol, 20, 10, 1e-8, &rel_res);

        double peak = 0.0;
        for (int i = 0; i < mesh->n_nodes; i++) {
            double a = c_abs(sol[i]);
            if (a > peak) peak = a;
        }
        buf[idx++] = (uint64_t)iters;
        buf[idx++] = quant_f64(peak, 1e6);
        buf[idx++] = quant_f64(sol[mesh->n_nodes / 2].re, 1e6);
        buf[idx++] = quant_f64(sol[mesh->n_nodes / 2].im, 1e6);
    }
    return XXH64(buf, (size_t)idx * sizeof(uint64_t), 0xCA717E55ULL);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h1 = solve_muffler_sweep();
    glorp_heap_reset();
    uint64_t h2 = solve_cavity_modes();
    uint64_t out[2] = {h1, h2};
    return XXH64(out, sizeof(out), 0xFE40057CULL);
}
