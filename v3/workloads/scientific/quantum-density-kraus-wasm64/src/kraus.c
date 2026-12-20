#include "quantum.h"
#include <math.h>

void qbuild_single_qubit_op(qmat_t *out, uint32_t target_q, const cpx_t gate2x2[4]) {
    qmat_zero(out);
    uint32_t d = out->dim;
    uint32_t mask = 1u << target_q;

    for (uint32_t col = 0; col < d; col++) {
        uint32_t c_bit = (col & mask) ? 1u : 0u;
        uint32_t base = col & ~mask;
        uint32_t r0 = base;
        uint32_t r1 = base | mask;
        out->data[(size_t)r0 * d + col] = gate2x2[0u * 2u + c_bit];
        out->data[(size_t)r1 * d + col] = gate2x2[1u * 2u + c_bit];
    }
}

void qbuild_cnot(qmat_t *out, uint32_t control_q, uint32_t target_q) {
    qmat_zero(out);
    uint32_t d = out->dim;
    uint32_t c_mask = 1u << control_q;
    uint32_t t_mask = 1u << target_q;
    for (uint32_t col = 0; col < d; col++) {
        uint32_t row = (col & c_mask) ? (col ^ t_mask) : col;
        out->data[(size_t)row * d + col].re = 1.0;
    }
}

void qbuild_rz_layer(qmat_t *out, const double *angles) {
    qmat_zero(out);
    uint32_t d = out->dim;
    uint32_t n = out->n_qubits;
    for (uint32_t i = 0; i < d; i++) {
        double phase = 0.0;
        for (uint32_t q = 0; q < n; q++) {
            double sign = (i & (1u << q)) ? 0.5 : -0.5;
            phase += sign * angles[q];
        }
        out->data[(size_t)i * d + i].re = cos(phase);
        out->data[(size_t)i * d + i].im = sin(phase);
    }
}

void kraus_build_amplitude_damping(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double gamma) {
    ch->n_ops = 2;
    ch->dim = 1u << n_qubits;
    double s_om = sqrt(1.0 - gamma);
    double s_g = sqrt(gamma);

    cpx_t k0[4] = { {1.0, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {s_om, 0.0} };
    cpx_t k1[4] = { {0.0, 0.0}, {s_g, 0.0}, {0.0, 0.0}, {0.0, 0.0} };

    qbuild_single_qubit_op(&ch->ops[0], target_q, k0);
    qbuild_single_qubit_op(&ch->ops[1], target_q, k1);
}

void kraus_build_phase_damping(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double lambda) {
    ch->n_ops = 3;
    ch->dim = 1u << n_qubits;
    double a = sqrt(1.0 - lambda);
    double b = sqrt(lambda);

    cpx_t k0[4] = { {a, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {a, 0.0} };
    cpx_t k1[4] = { {b, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {0.0, 0.0} };
    cpx_t k2[4] = { {0.0, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {b, 0.0} };

    qbuild_single_qubit_op(&ch->ops[0], target_q, k0);
    qbuild_single_qubit_op(&ch->ops[1], target_q, k1);
    qbuild_single_qubit_op(&ch->ops[2], target_q, k2);
}

void kraus_build_depolarizing(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double p) {
    ch->n_ops = 4;
    ch->dim = 1u << n_qubits;
    double c0 = sqrt(1.0 - 0.75 * p);
    double c1 = sqrt(0.25 * p);

    cpx_t k0[4] = { {c0, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {c0, 0.0} };
    cpx_t kx[4] = { {0.0, 0.0}, {c1, 0.0}, {c1, 0.0}, {0.0, 0.0} };
    cpx_t ky[4] = { {0.0, 0.0}, {0.0, -c1}, {0.0, c1}, {0.0, 0.0} };
    cpx_t kz[4] = { {c1, 0.0}, {0.0, 0.0}, {0.0, 0.0}, {-c1, 0.0} };

    qbuild_single_qubit_op(&ch->ops[0], target_q, k0);
    qbuild_single_qubit_op(&ch->ops[1], target_q, kx);
    qbuild_single_qubit_op(&ch->ops[2], target_q, ky);
    qbuild_single_qubit_op(&ch->ops[3], target_q, kz);
}

void kraus_apply_channel(qmat_t *rho, const kraus_channel_t *ch, qmat_t *accum, qmat_t *tmp1, qmat_t *tmp2) {
    qmat_zero(accum);
    for (uint32_t k = 0; k < ch->n_ops; k++) {
        qmat_dagger(&ch->ops[k], tmp1);          /* tmp1 = E_k^dagger */
        qmat_mul(&ch->ops[k], rho, tmp2);        /* tmp2 = E_k * rho */
        qmat_mul_add(tmp2, tmp1, accum);         /* accum += E_k * rho * E_k^dagger */
    }
    size_t bytes = (size_t)rho->dim * (size_t)rho->dim * sizeof(cpx_t);
    for (size_t i = 0; i < bytes / sizeof(cpx_t); i++) {
        rho->data[i] = accum->data[i];
    }
}

double kraus_completeness_err(const kraus_channel_t *ch, qmat_t *accum, qmat_t *dag, qmat_t *prod) {
    qmat_zero(accum);
    for (uint32_t k = 0; k < ch->n_ops; k++) {
        qmat_dagger(&ch->ops[k], dag);
        qmat_mul_add(dag, &ch->ops[k], accum);
    }
    (void)prod;
    uint32_t d = accum->dim;
    double err2 = 0.0;
    for (uint32_t i = 0; i < d; i++) {
        for (uint32_t j = 0; j < d; j++) {
            cpx_t v = accum->data[(size_t)i * d + j];
            double dr = v.re - ((i == j) ? 1.0 : 0.0);
            double di = v.im;
            err2 += dr * dr + di * di;
        }
    }
    return sqrt(err2);
}
