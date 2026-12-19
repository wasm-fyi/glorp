#ifndef PLONK_H
#define PLONK_H

#include "bn254_curve.h"
#include "keccak_merlin.h"

#define PLONK_N 16
#define PLONK_MAX_DEG 64

typedef struct {
    int deg;
    u256_t c[PLONK_MAX_DEG]; /* coefficients in Fr Montgomery form */
} poly_t;

typedef struct {
    u256_t q_m[PLONK_N];
    u256_t q_l[PLONK_N];
    u256_t q_r[PLONK_N];
    u256_t q_o[PLONK_N];
    u256_t q_c[PLONK_N];
    u256_t q_cube[PLONK_N];
    u256_t pi[PLONK_N];
    uint8_t sigma_wire[3][PLONK_N]; /* 0..47 flattened wire permutation */
} plonk_circuit_t;

typedef struct {
    u256_t a[PLONK_N];
    u256_t b[PLONK_N];
    u256_t c[PLONK_N];
} plonk_witness_t;

typedef struct {
    g1_aff_t comm_a;
    g1_aff_t comm_b;
    g1_aff_t comm_c;
    g1_aff_t comm_z;
    g1_aff_t comm_t_lo;
    g1_aff_t comm_t_mid;
    g1_aff_t comm_t_hi;
    u256_t eval_a;
    u256_t eval_b;
    u256_t eval_c;
    u256_t eval_s_sig1;
    u256_t eval_s_sig2;
    u256_t eval_z_omega;
    g1_aff_t w_zeta;
    g1_aff_t w_zeta_omega;
} plonk_proof_t;

typedef struct {
    g2_aff_t g2_gen;
    g2_aff_t g2_tau;
    u256_t k1;
    u256_t k2;
    u256_t omega;
    poly_t poly_qm, poly_ql, poly_qr, poly_qo, poly_qc, poly_qcube;
    poly_t poly_s1, poly_s2, poly_s3;
} plonk_verifier_key_t;

/* Multi-memory exports from plonk_mm.wat */
void plonk_mm_reset(void);
void plonk_mm_set_ready(int32_t v);
void plonk_mm_store_g1(int32_t region, int32_t idx, const g1_aff_t *src);
int32_t plonk_mm_load_g1(int32_t region, int32_t idx, g1_aff_t *dst);
void plonk_mm_store_fr(int32_t slot, const u256_t *src);
void plonk_mm_load_fr(int32_t slot, u256_t *dst);
int32_t plonk_mm_check_zeta_disjoint(const u256_t *zeta, int32_t n_roots);

void plonk_setup(plonk_verifier_key_t *vk, const plonk_circuit_t *circ, const u256_t *tau_mont);
bool plonk_prove(plonk_proof_t *proof, const plonk_verifier_key_t *vk, const plonk_circuit_t *circ, const plonk_witness_t *wit);
bool plonk_verify(const plonk_verifier_key_t *vk, const u256_t pi_vals[PLONK_N], const plonk_proof_t *proof, u256_t challenges_out[6]);

#endif
