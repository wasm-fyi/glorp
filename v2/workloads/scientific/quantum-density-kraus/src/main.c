#include "quantum.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static uint64_t quantize_double(double v, double scale) {
    double s = v * scale;
    if (s > 9.0e15) s = 9.0e15;
    if (s < -9.0e15) s = -9.0e15;
    int64_t r = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (uint64_t)r;
}

static bool check_physical_state(const qmat_t *rho) {
    double tr = qmat_trace_re(rho);
    double herm = qmat_hermiticity_err(rho);
    double md = qmat_min_diag(rho);
    double pur = qmat_purity(rho);
    if (fabs(tr - 1.0) > 1e-10) return false;
    if (herm > 1e-10) return false;
    if (md < -1e-12) return false;
    if (pur > 1.0 + 1e-10 || pur < (1.0 / (double)rho->dim) - 1e-10) return false;
    return true;
}

static uint64_t run_circuit_simulation(uint32_t n_qubits, uint32_t steps, uint64_t seed) {
    uint32_t dim = 1u << n_qubits;
    qmat_t rho = qmat_alloc(n_qubits);
    qmat_t u = qmat_alloc(n_qubits);
    qmat_t accum = qmat_alloc(n_qubits);
    qmat_t tmp1 = qmat_alloc(n_qubits);
    qmat_t tmp2 = qmat_alloc(n_qubits);

    kraus_channel_t ch_amp, ch_phase, ch_dep;
    for (uint32_t k = 0; k < 4; k++) {
        ch_amp.ops[k] = qmat_alloc(n_qubits);
        ch_phase.ops[k] = qmat_alloc(n_qubits);
        ch_dep.ops[k] = qmat_alloc(n_qubits);
    }

    /* Prepare GHZ-like pure state |psi_target> = (|0...0> + |1...1>) / sqrt(2) */
    cpx_t *ghz_psi = (cpx_t *)glorp_calloc(dim, sizeof(cpx_t));
    ghz_psi[0].re = 1.0 / sqrt(2.0);
    ghz_psi[dim - 1].re = 1.0 / sqrt(2.0);

    /* Initialize |0...0><0...0| */
    cpx_t *psi0 = (cpx_t *)glorp_calloc(dim, sizeof(cpx_t));
    psi0[0].re = 1.0;
    qmat_init_pure_state(&rho, psi0);

    /* Apply Hadamard on qubit 0 + CNOT ladder to create exact GHZ state */
    const double inv_s2 = 1.0 / sqrt(2.0);
    cpx_t hadamard[4] = {
        {inv_s2, 0.0}, {inv_s2, 0.0},
        {inv_s2, 0.0}, {-inv_s2, 0.0}
    };
    qbuild_single_qubit_op(&u, 0, hadamard);
    qmat_apply_unitary(&rho, &u, &tmp1, &tmp2);

    for (uint32_t q = 0; q + 1 < n_qubits; q++) {
        qbuild_cnot(&u, q, q + 1);
        qmat_apply_unitary(&rho, &u, &tmp1, &tmp2);
    }

    double fid0 = qmat_state_fidelity(&rho, ghz_psi);
    if (fabs(fid0 - 1.0) > 1e-11) return 0xDEAD0001ULL;
    if (!check_physical_state(&rho)) return 0xDEAD0002ULL;

    /* Verify Kraus completeness relations sum_k E_k^dagger E_k = I */
    kraus_build_amplitude_damping(&ch_amp, n_qubits, 0, 0.06);
    kraus_build_phase_damping(&ch_phase, n_qubits, 1, 0.08);
    kraus_build_depolarizing(&ch_dep, n_qubits, 0, 0.04);
    if (kraus_completeness_err(&ch_amp, &accum, &tmp1, &tmp2) > 1e-11) return 0xDEAD0003ULL;
    if (kraus_completeness_err(&ch_phase, &accum, &tmp1, &tmp2) > 1e-11) return 0xDEAD0004ULL;
    if (kraus_completeness_err(&ch_dep, &accum, &tmp1, &tmp2) > 1e-11) return 0xDEAD0005ULL;

    /* Evolve under noisy Floquet-like alternating unitary + Kraus decoherence steps */
    double angles[8];
    uint64_t digest = seed;
    for (uint32_t step = 0; step < steps; step++) {
        for (uint32_t q = 0; q < n_qubits; q++) {
            angles[q] = 0.21 * (double)(q + 1) + 0.07 * (double)step;
        }
        qbuild_rz_layer(&u, angles);
        qmat_apply_unitary(&rho, &u, &tmp1, &tmp2);

        uint32_t q_ent = step % (n_qubits - 1);
        qbuild_cnot(&u, q_ent, q_ent + 1);
        qmat_apply_unitary(&rho, &u, &tmp1, &tmp2);

        uint32_t q_amp = step % n_qubits;
        uint32_t q_phs = (step + 1) % n_qubits;
        uint32_t q_dep = (step + 2) % n_qubits;

        kraus_build_amplitude_damping(&ch_amp, n_qubits, q_amp, 0.045);
        kraus_apply_channel(&rho, &ch_amp, &accum, &tmp1, &tmp2);

        kraus_build_phase_damping(&ch_phase, n_qubits, q_phs, 0.055);
        kraus_apply_channel(&rho, &ch_phase, &accum, &tmp1, &tmp2);

        kraus_build_depolarizing(&ch_dep, n_qubits, q_dep, 0.025);
        kraus_apply_channel(&rho, &ch_dep, &accum, &tmp1, &tmp2);

        if (!check_physical_state(&rho)) return 0xDEAD0006ULL;

        double pur = qmat_purity(&rho);
        double fid = qmat_state_fidelity(&rho, ghz_psi);
        double ez0 = qmat_expect_z(&rho, 0);
        double ezz = qmat_expect_zz(&rho, 0, n_qubits - 1);

        uint64_t row[4] = {
            quantize_double(pur, 1e10),
            quantize_double(fid, 1e10),
            quantize_double(ez0, 1e10),
            quantize_double(ezz, 1e10)
        };
        digest = XXH64(row, sizeof(row), digest);
    }

    /* Hash quantized final density matrix entries */
    for (uint32_t i = 0; i < dim; i++) {
        for (uint32_t j = 0; j < dim; j++) {
            cpx_t v = rho.data[(size_t)i * dim + j];
            uint64_t pair[2] = {
                quantize_double(v.re, 1e9),
                quantize_double(v.im, 1e9)
            };
            digest = XXH64(pair, sizeof(pair), digest);
        }
    }
    return digest;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h1 = run_circuit_simulation(4, 14, 0x517cc1b727220a95ULL);
    if ((h1 >> 16) == 0xDEADULL) return h1;

    glorp_heap_reset();
    uint64_t h2 = run_circuit_simulation(5, 6, h1);
    if ((h2 >> 16) == 0xDEADULL) return h2;

    return h2;
}
