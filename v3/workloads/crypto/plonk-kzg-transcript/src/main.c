#include "plonk.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

/*
 * Constructs a 16-row PLONK circuit combining:
 * - Public input binding (rows 0..1)
 * - Custom cubic MiMC-style gates: c = a^3 (rows 2..7)
 * - Arithmetic add/mul gates & Pythagorean invariant (rows 8..15)
 * - Copy-constraint permutations chaining outputs into subsequent inputs.
 */
static void build_mimc_pythag_circuit(
    plonk_circuit_t *circ,
    plonk_witness_t *wit,
    uint64_t x0_val,
    uint64_t y0_val
) {
    memset(circ, 0, sizeof(*circ));
    memset(wit, 0, sizeof(*wit));

    /* Identity permutation initially */
    for (int col = 0; col < 3; col++) {
        for (int row = 0; row < PLONK_N; row++) {
            circ->sigma_wire[col][row] = (uint8_t)(col * PLONK_N + row);
        }
    }

    u256_t zero, one, neg1;
    fr_zero(&zero);
    fr_one(&one);
    fr_neg(&neg1, &one);

    u256_t x, y;
    fr_from_u64(&x, x0_val);
    fr_from_u64(&y, y0_val);

    /* Row 0: Public input x0: a_0 + PI_0 = 0 (PI_0 = -x0, q_L = 1) */
    wit->a[0] = x;
    wit->b[0] = y;
    fr_add(&wit->c[0], &x, &y);
    circ->q_l[0] = one;
    fr_neg(&circ->pi[0], &x);

    /* Row 1: Public input y0: a_1 + PI_1 = 0 (PI_1 = -y0, q_L = 1) */
    wit->a[1] = y;
    wit->b[1] = x;
    fr_mul(&wit->c[1], &x, &y);
    circ->q_l[1] = one;
    fr_neg(&circ->pi[1], &y);

    /* Copy constraint: a[0] == b[1], b[0] == a[1] */
    circ->sigma_wire[0][0] = 1 * PLONK_N + 1;
    circ->sigma_wire[1][1] = 0 * PLONK_N + 0;
    circ->sigma_wire[1][0] = 0 * PLONK_N + 1;
    circ->sigma_wire[0][1] = 1 * PLONK_N + 0;

    /* Rows 2..7: 6 rounds of custom cubic gate (a_i^3 - c_i = 0) chained via copy constraints */
    u256_t cur = x;
    for (int r = 2; r <= 7; r++) {
        u256_t rc;
        fr_from_u64(&rc, (uint64_t)(r * 17 + 3));
        u256_t cur3;
        fr_sq(&cur3, &cur);
        fr_mul(&cur3, &cur3, &cur);

        wit->a[r] = cur;
        wit->b[r] = rc;
        wit->c[r] = cur3;
        circ->q_cube[r] = one;

        if (r > 2) {
            /* Chain c[r-1] <-> a[r] */
            circ->sigma_wire[2][r - 1] = 0 * PLONK_N + r;
            circ->sigma_wire[0][r] = 2 * PLONK_N + (r - 1);
        } else {
            /* Chain a[2] <-> b[1] (which equals a[0] == x0) -> cycle (a[0], b[1], a[2]) */
            circ->sigma_wire[0][0] = 1 * PLONK_N + 1;
            circ->sigma_wire[1][1] = 0 * PLONK_N + 2;
            circ->sigma_wire[0][2] = 0 * PLONK_N + 0;
        }
        cur = cur3;
    }

    /* Row 8: Mul gate x^2 = a_8 * b_8 - c_8 = 0 */
    wit->a[8] = x;
    wit->b[8] = x;
    fr_sq(&wit->c[8], &x);
    circ->q_m[8] = one;
    circ->q_o[8] = neg1;

    /* Row 9: Mul gate y^2 = a_9 * b_9 - c_9 = 0 */
    wit->a[9] = y;
    wit->b[9] = y;
    fr_sq(&wit->c[9], &y);
    circ->q_m[9] = one;
    circ->q_o[9] = neg1;

    /* Row 10: Add gate z = x^2 + y^2 (q_L=1, q_R=1, q_O=-1) wired from c[8], c[9] */
    wit->a[10] = wit->c[8];
    wit->b[10] = wit->c[9];
    fr_add(&wit->c[10], &wit->a[10], &wit->b[10]);
    circ->q_l[10] = one;
    circ->q_r[10] = one;
    circ->q_o[10] = neg1;
    circ->sigma_wire[2][8] = 0 * PLONK_N + 10;
    circ->sigma_wire[0][10] = 2 * PLONK_N + 8;
    circ->sigma_wire[2][9] = 1 * PLONK_N + 10;
    circ->sigma_wire[1][10] = 2 * PLONK_N + 9;

    /* Row 11: Add gate combining custom cubic output c[7] + z -> c[11] */
    wit->a[11] = wit->c[7];
    wit->b[11] = wit->c[10];
    fr_add(&wit->c[11], &wit->a[11], &wit->b[11]);
    circ->q_l[11] = one;
    circ->q_r[11] = one;
    circ->q_o[11] = neg1;
    circ->sigma_wire[2][7] = 0 * PLONK_N + 11;
    circ->sigma_wire[0][11] = 2 * PLONK_N + 7;
    circ->sigma_wire[2][10] = 1 * PLONK_N + 11;
    circ->sigma_wire[1][11] = 2 * PLONK_N + 10;

    /* Rows 12..15: Linear scaling & constant check gates */
    u256_t k_const;
    fr_from_u64(&k_const, 42);
    for (int r = 12; r < PLONK_N; r++) {
        wit->a[r] = wit->c[r - 1];
        wit->b[r] = k_const;
        u256_t tmp;
        fr_mul(&tmp, &wit->a[r], &wit->b[r]);
        fr_add(&wit->c[r], &tmp, &k_const);
        circ->q_m[r] = one;
        circ->q_o[r] = neg1;
        circ->q_c[r] = k_const;
        circ->sigma_wire[2][r - 1] = 0 * PLONK_N + r;
        circ->sigma_wire[0][r] = 2 * PLONK_N + (r - 1);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    plonk_mm_reset();

    uint8_t tau_hash[32];
    keccak256(tau_hash, (const uint8_t *)"glorp-bn254-plonk-srs-tau-v1", 28);
    u256_t tau_mont;
    fr_from_be_reduce(&tau_mont, tau_hash);

    plonk_circuit_t circ;
    plonk_witness_t wit;
    build_mimc_pythag_circuit(&circ, &wit, 7, 13);

    plonk_verifier_key_t vk;
    plonk_setup(&vk, &circ, &tau_mont);

    plonk_proof_t proof1;
    if (!plonk_prove(&proof1, &vk, &circ, &wit)) {
        return 0;
    }

    u256_t ch1[6];
    if (!plonk_verify(&vk, circ.pi, &proof1, ch1)) {
        return 0;
    }

    /* Negative verification 1: tamper wire evaluation a_bar */
    plonk_proof_t bad_eval = proof1;
    u256_t one_fr;
    fr_one(&one_fr);
    fr_add(&bad_eval.eval_a, &bad_eval.eval_a, &one_fr);
    u256_t ch_bad[6];
    if (plonk_verify(&vk, circ.pi, &bad_eval, ch_bad)) {
        return 0;
    }

    /* Negative verification 2: tamper public input */
    u256_t bad_pi[PLONK_N];
    memcpy(bad_pi, circ.pi, sizeof(bad_pi));
    fr_add(&bad_pi[0], &bad_pi[0], &one_fr);
    if (plonk_verify(&vk, bad_pi, &proof1, ch_bad)) {
        return 0;
    }

    /* Second valid witness reusing the preprocessed verifier key & SRS in $srs_mem */
    plonk_circuit_t circ2;
    plonk_witness_t wit2;
    build_mimc_pythag_circuit(&circ2, &wit2, 19, 29);

    plonk_proof_t proof2;
    if (!plonk_prove(&proof2, &vk, &circ2, &wit2)) {
        return 0;
    }

    u256_t ch2[6];
    if (!plonk_verify(&vk, circ2.pi, &proof2, ch2)) {
        return 0;
    }

    uint64_t h = XXH64(ch1, sizeof(ch1), 0x9e3779b97f4a7c15ULL);
    h = XXH64(ch2, sizeof(ch2), h);
    h = XXH64(&proof1.w_zeta, sizeof(g1_aff_t), h);
    h = XXH64(&proof2.w_zeta_omega, sizeof(g1_aff_t), h);
    return h;
}
