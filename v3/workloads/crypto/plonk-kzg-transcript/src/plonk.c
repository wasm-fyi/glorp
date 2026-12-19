#include "plonk.h"
#include <string.h>

/* Selector / permutation commitment slots in $srs_mem region 1 */
enum {
    SLOT_QM = 0,
    SLOT_QL = 1,
    SLOT_QR = 2,
    SLOT_QO = 3,
    SLOT_QC = 4,
    SLOT_QCUBE = 5,
    SLOT_S1 = 6,
    SLOT_S2 = 7,
    SLOT_S3 = 8
};

static void poly_zero(poly_t *p) {
    memset(p, 0, sizeof(*p));
    p->deg = 0;
}

static void poly_trim(poly_t *p) {
    while (p->deg > 0 && u256_is_zero(&p->c[p->deg])) {
        p->deg--;
    }
}

static void poly_add(poly_t *out, const poly_t *a, const poly_t *b) {
    poly_t r;
    poly_zero(&r);
    int m = (a->deg > b->deg) ? a->deg : b->deg;
    r.deg = m;
    for (int i = 0; i <= m; i++) {
        u256_t av, bv;
        if (i <= a->deg) av = a->c[i]; else fr_zero(&av);
        if (i <= b->deg) bv = b->c[i]; else fr_zero(&bv);
        fr_add(&r.c[i], &av, &bv);
    }
    poly_trim(&r);
    *out = r;
}

static void poly_sub(poly_t *out, const poly_t *a, const poly_t *b) {
    poly_t r;
    poly_zero(&r);
    int m = (a->deg > b->deg) ? a->deg : b->deg;
    r.deg = m;
    for (int i = 0; i <= m; i++) {
        u256_t av, bv;
        if (i <= a->deg) av = a->c[i]; else fr_zero(&av);
        if (i <= b->deg) bv = b->c[i]; else fr_zero(&bv);
        fr_sub(&r.c[i], &av, &bv);
    }
    poly_trim(&r);
    *out = r;
}

static void poly_scale(poly_t *out, const poly_t *a, const u256_t *s) {
    poly_t r;
    poly_zero(&r);
    r.deg = a->deg;
    for (int i = 0; i <= a->deg; i++) {
        fr_mul(&r.c[i], &a->c[i], s);
    }
    poly_trim(&r);
    *out = r;
}

static void poly_mul(poly_t *out, const poly_t *a, const poly_t *b) {
    poly_t r;
    poly_zero(&r);
    r.deg = a->deg + b->deg;
    if (r.deg >= PLONK_MAX_DEG) r.deg = PLONK_MAX_DEG - 1;
    for (int i = 0; i <= a->deg; i++) {
        for (int j = 0; j <= b->deg && (i + j) < PLONK_MAX_DEG; j++) {
            u256_t prod;
            fr_mul(&prod, &a->c[i], &b->c[j]);
            fr_add(&r.c[i + j], &r.c[i + j], &prod);
        }
    }
    poly_trim(&r);
    *out = r;
}

static void poly_eval(u256_t *out, const poly_t *p, const u256_t *x) {
    u256_t acc = p->c[p->deg];
    for (int i = p->deg - 1; i >= 0; i--) {
        fr_mul(&acc, &acc, x);
        fr_add(&acc, &acc, &p->c[i]);
    }
    *out = acc;
}

/* Inverse NTT on domain size PLONK_N = 16:
   c_k = (1/N) * sum_{j=0..N-1} evals[j] * omega^(-j*k) */
static void poly_interpolate_domain(poly_t *out, const u256_t evals[PLONK_N]) {
    u256_t n_fr, n_inv;
    fr_from_u64(&n_fr, PLONK_N);
    fr_inv(&n_inv, &n_fr);

    u256_t roots[PLONK_N];
    for (int i = 0; i < PLONK_N; i++) {
        plonk_mm_load_fr(i, &roots[i]);
    }

    poly_zero(out);
    out->deg = PLONK_N - 1;
    for (int k = 0; k < PLONK_N; k++) {
        u256_t sum;
        fr_zero(&sum);
        for (int j = 0; j < PLONK_N; j++) {
            int inv_idx = (PLONK_N - ((j * k) % PLONK_N)) % PLONK_N;
            u256_t term;
            fr_mul(&term, &evals[j], &roots[inv_idx]);
            fr_add(&sum, &sum, &term);
        }
        fr_mul(&out->c[k], &sum, &n_inv);
    }
    poly_trim(out);
}

/* Computes p(omega * X) */
static void poly_shift_omega(poly_t *out, const poly_t *p, const u256_t *omega) {
    poly_t r = *p;
    u256_t w_pow;
    fr_one(&w_pow);
    for (int i = 0; i <= r.deg; i++) {
        fr_mul(&r.c[i], &r.c[i], &w_pow);
        fr_mul(&w_pow, &w_pow, omega);
    }
    *out = r;
}

/* Divides p(X) by (X^N - 1), assuming exact divisibility. Returns false if remainder != 0. */
static bool poly_div_vanishing(poly_t *q, const poly_t *p) {
    poly_t rem = *p;
    poly_zero(q);
    if (rem.deg < PLONK_N) {
        poly_trim(&rem);
        return rem.deg == 0 && u256_is_zero(&rem.c[0]);
    }
    q->deg = rem.deg - PLONK_N;
    for (int i = rem.deg; i >= PLONK_N; i--) {
        u256_t coeff = rem.c[i];
        q->c[i - PLONK_N] = coeff;
        fr_add(&rem.c[i - PLONK_N], &rem.c[i - PLONK_N], &coeff);
        fr_zero(&rem.c[i]);
    }
    for (int i = 0; i < PLONK_N; i++) {
        if (!u256_is_zero(&rem.c[i])) return false;
    }
    poly_trim(q);
    return true;
}

/* Synthetic division by (X - z), returning quotient q(X) */
static void poly_div_linear(poly_t *q, const poly_t *p, const u256_t *z) {
    poly_zero(q);
    if (p->deg == 0) return;
    q->deg = p->deg - 1;
    u256_t acc = p->c[p->deg];
    q->c[p->deg - 1] = acc;
    for (int i = p->deg - 1; i >= 1; i--) {
        fr_mul(&acc, &acc, z);
        fr_add(&acc, &acc, &p->c[i]);
        q->c[i - 1] = acc;
    }
    poly_trim(q);
}

static void kzg_commit(g1_aff_t *out, const poly_t *p) {
    g1_aff_t pts[PLONK_MAX_DEG];
    int count = p->deg + 1;
    if (count > 32) count = 32;
    for (int i = 0; i < count; i++) {
        plonk_mm_load_g1(0, i, &pts[i]);
    }
    g1_msm(out, pts, p->c, count);
}

static void wire_tag(u256_t *out, uint8_t wire_idx, const u256_t *k1, const u256_t *k2, const u256_t roots[PLONK_N]) {
    int col = wire_idx / PLONK_N;
    int row = wire_idx % PLONK_N;
    if (col == 0) {
        *out = roots[row];
    } else if (col == 1) {
        fr_mul(out, k1, &roots[row]);
    } else {
        fr_mul(out, k2, &roots[row]);
    }
}

void plonk_setup(plonk_verifier_key_t *vk, const plonk_circuit_t *circ, const u256_t *tau_mont) {
    memset(vk, 0, sizeof(*vk));
    g2_gen(&vk->g2_gen);
    g2_scalar_mul(&vk->g2_tau, &vk->g2_gen, tau_mont);
    fr_from_u64(&vk->k1, 2);
    fr_from_u64(&vk->k2, 3);
    fr_to_mont(&vk->omega, &BN254_OMEGA16);

    /* Populate domain roots omega^0..omega^15 in $srs_mem */
    u256_t roots[PLONK_N];
    fr_one(&roots[0]);
    for (int i = 1; i < PLONK_N; i++) {
        fr_mul(&roots[i], &roots[i - 1], &vk->omega);
    }
    for (int i = 0; i < PLONK_N; i++) {
        plonk_mm_store_fr(i, &roots[i]);
    }

    /* Populate SRS G1 powers [tau^0]_1 .. [tau^31]_1 in $srs_mem region 0 */
    g1_aff_t g1;
    g1_gen(&g1);
    u256_t tau_pow;
    fr_one(&tau_pow);
    for (int i = 0; i < 32; i++) {
        g1_aff_t pt;
        g1_scalar_mul(&pt, &g1, &tau_pow);
        plonk_mm_store_g1(0, i, &pt);
        fr_mul(&tau_pow, &tau_pow, tau_mont);
    }
    plonk_mm_set_ready(1);

    /* Interpolate selector polynomials */
    poly_interpolate_domain(&vk->poly_qm, circ->q_m);
    poly_interpolate_domain(&vk->poly_ql, circ->q_l);
    poly_interpolate_domain(&vk->poly_qr, circ->q_r);
    poly_interpolate_domain(&vk->poly_qo, circ->q_o);
    poly_interpolate_domain(&vk->poly_qc, circ->q_c);
    poly_interpolate_domain(&vk->poly_qcube, circ->q_cube);

    u256_t s1_evals[PLONK_N], s2_evals[PLONK_N], s3_evals[PLONK_N];
    for (int i = 0; i < PLONK_N; i++) {
        wire_tag(&s1_evals[i], circ->sigma_wire[0][i], &vk->k1, &vk->k2, roots);
        wire_tag(&s2_evals[i], circ->sigma_wire[1][i], &vk->k1, &vk->k2, roots);
        wire_tag(&s3_evals[i], circ->sigma_wire[2][i], &vk->k1, &vk->k2, roots);
    }
    poly_interpolate_domain(&vk->poly_s1, s1_evals);
    poly_interpolate_domain(&vk->poly_s2, s2_evals);
    poly_interpolate_domain(&vk->poly_s3, s3_evals);

    g1_aff_t comm;
    kzg_commit(&comm, &vk->poly_qm);    plonk_mm_store_g1(1, SLOT_QM, &comm);
    kzg_commit(&comm, &vk->poly_ql);    plonk_mm_store_g1(1, SLOT_QL, &comm);
    kzg_commit(&comm, &vk->poly_qr);    plonk_mm_store_g1(1, SLOT_QR, &comm);
    kzg_commit(&comm, &vk->poly_qo);    plonk_mm_store_g1(1, SLOT_QO, &comm);
    kzg_commit(&comm, &vk->poly_qc);    plonk_mm_store_g1(1, SLOT_QC, &comm);
    kzg_commit(&comm, &vk->poly_qcube); plonk_mm_store_g1(1, SLOT_QCUBE, &comm);
    kzg_commit(&comm, &vk->poly_s1);    plonk_mm_store_g1(1, SLOT_S1, &comm);
    kzg_commit(&comm, &vk->poly_s2);    plonk_mm_store_g1(1, SLOT_S2, &comm);
    kzg_commit(&comm, &vk->poly_s3);    plonk_mm_store_g1(1, SLOT_S3, &comm);
}

static void absorb_vk_and_pi(merlin_transcript_t *tr, const u256_t pi[PLONK_N]) {
    g1_aff_t pt;
    for (int s = 0; s <= SLOT_S3; s++) {
        plonk_mm_load_g1(1, s, &pt);
        merlin_append_g1(tr, "vk", &pt);
    }
    for (int i = 0; i < PLONK_N; i++) {
        merlin_append_fr(tr, "pi", &pi[i]);
    }
}

bool plonk_prove(plonk_proof_t *proof, const plonk_verifier_key_t *vk, const plonk_circuit_t *circ, const plonk_witness_t *wit) {
    memset(proof, 0, sizeof(*proof));
    merlin_transcript_t tr;
    merlin_init(&tr, "glorp-PLONK-BN254-KZG-v1");
    absorb_vk_and_pi(&tr, circ->pi);

    /* Round 1: Wire polynomials A(X), B(X), C(X) */
    poly_t poly_a, poly_b, poly_c, poly_pi;
    poly_interpolate_domain(&poly_a, wit->a);
    poly_interpolate_domain(&poly_b, wit->b);
    poly_interpolate_domain(&poly_c, wit->c);
    poly_interpolate_domain(&poly_pi, circ->pi);

    kzg_commit(&proof->comm_a, &poly_a);
    kzg_commit(&proof->comm_b, &poly_b);
    kzg_commit(&proof->comm_c, &poly_c);
    merlin_append_g1(&tr, "A", &proof->comm_a);
    merlin_append_g1(&tr, "B", &proof->comm_b);
    merlin_append_g1(&tr, "C", &proof->comm_c);

    /* Round 2: Permutation challenges beta, gamma and grand product Z(X) */
    u256_t beta, gamma;
    merlin_challenge_fr(&tr, "beta", &beta);
    merlin_challenge_fr(&tr, "gamma", &gamma);

    u256_t roots[PLONK_N];
    for (int i = 0; i < PLONK_N; i++) plonk_mm_load_fr(i, &roots[i]);

    u256_t z_evals[PLONK_N];
    fr_one(&z_evals[0]);
    u256_t acc = z_evals[0];
    for (int i = 0; i < PLONK_N; i++) {
        u256_t id1 = roots[i], id2, id3, s1, s2, s3;
        fr_mul(&id2, &vk->k1, &roots[i]);
        fr_mul(&id3, &vk->k2, &roots[i]);
        wire_tag(&s1, circ->sigma_wire[0][i], &vk->k1, &vk->k2, roots);
        wire_tag(&s2, circ->sigma_wire[1][i], &vk->k1, &vk->k2, roots);
        wire_tag(&s3, circ->sigma_wire[2][i], &vk->k1, &vk->k2, roots);

        u256_t t, n1, n2, n3, d1, d2, d3, num, den, den_inv;
        fr_mul(&t, &beta, &id1); fr_add(&n1, &wit->a[i], &t); fr_add(&n1, &n1, &gamma);
        fr_mul(&t, &beta, &id2); fr_add(&n2, &wit->b[i], &t); fr_add(&n2, &n2, &gamma);
        fr_mul(&t, &beta, &id3); fr_add(&n3, &wit->c[i], &t); fr_add(&n3, &n3, &gamma);

        fr_mul(&t, &beta, &s1); fr_add(&d1, &wit->a[i], &t); fr_add(&d1, &d1, &gamma);
        fr_mul(&t, &beta, &s2); fr_add(&d2, &wit->b[i], &t); fr_add(&d2, &d2, &gamma);
        fr_mul(&t, &beta, &s3); fr_add(&d3, &wit->c[i], &t); fr_add(&d3, &d3, &gamma);

        fr_mul(&num, &n1, &n2); fr_mul(&num, &num, &n3);
        fr_mul(&den, &d1, &d2); fr_mul(&den, &den, &d3);
        fr_inv(&den_inv, &den);
        fr_mul(&acc, &acc, &num);
        fr_mul(&acc, &acc, &den_inv);
        if (i + 1 < PLONK_N) {
            z_evals[i + 1] = acc;
        } else {
            if (!u256_eq(&acc, &z_evals[0])) return false;
        }
    }

    poly_t poly_z, poly_zw;
    poly_interpolate_domain(&poly_z, z_evals);
    poly_shift_omega(&poly_zw, &poly_z, &vk->omega);
    kzg_commit(&proof->comm_z, &poly_z);
    merlin_append_g1(&tr, "Z", &proof->comm_z);

    /* Round 3: Alpha challenge and Quotient polynomial T(X) */
    u256_t alpha;
    merlin_challenge_fr(&tr, "alpha", &alpha);
    u256_t alpha2;
    fr_sq(&alpha2, &alpha);

    /* Gate term: qM*a*b + qL*a + qR*b + qO*c + qC + qCube*(a^3 - c) + PI */
    poly_t t_gate, tmp, tmp2, poly_a2, poly_a3;
    poly_mul(&tmp, &poly_a, &poly_b);
    poly_mul(&t_gate, &vk->poly_qm, &tmp);

    poly_mul(&tmp, &vk->poly_ql, &poly_a); poly_add(&t_gate, &t_gate, &tmp);
    poly_mul(&tmp, &vk->poly_qr, &poly_b); poly_add(&t_gate, &t_gate, &tmp);
    poly_mul(&tmp, &vk->poly_qo, &poly_c); poly_add(&t_gate, &t_gate, &tmp);
    poly_add(&t_gate, &t_gate, &vk->poly_qc);
    poly_add(&t_gate, &t_gate, &poly_pi);

    poly_mul(&poly_a2, &poly_a, &poly_a);
    poly_mul(&poly_a3, &poly_a2, &poly_a);
    poly_sub(&tmp, &poly_a3, &poly_c);
    poly_mul(&tmp2, &vk->poly_qcube, &tmp);
    poly_add(&t_gate, &t_gate, &tmp2);

    /* Permutation term 1: alpha * [ Z * (a+bX+g)(b+bk1X+g)(c+bk2X+g) - Z(wX)*(a+bS1+g)(b+bS2+g)(c+bS3+g) ] */
    poly_t p_id1, p_id2, p_id3, p_s1, p_s2, p_s3, p_gam;
    poly_zero(&p_gam); p_gam.deg = 0; p_gam.c[0] = gamma;

    poly_t bx;
    poly_zero(&bx); bx.deg = 1; bx.c[1] = beta;

    poly_add(&p_id1, &poly_a, &bx); poly_add(&p_id1, &p_id1, &p_gam);
    fr_mul(&bx.c[1], &beta, &vk->k1);
    poly_add(&p_id2, &poly_b, &bx); poly_add(&p_id2, &p_id2, &p_gam);
    fr_mul(&bx.c[1], &beta, &vk->k2);
    poly_add(&p_id3, &poly_c, &bx); poly_add(&p_id3, &p_id3, &p_gam);

    poly_scale(&tmp, &vk->poly_s1, &beta); poly_add(&p_s1, &poly_a, &tmp); poly_add(&p_s1, &p_s1, &p_gam);
    poly_scale(&tmp, &vk->poly_s2, &beta); poly_add(&p_s2, &poly_b, &tmp); poly_add(&p_s2, &p_s2, &p_gam);
    poly_scale(&tmp, &vk->poly_s3, &beta); poly_add(&p_s3, &poly_c, &tmp); poly_add(&p_s3, &p_s3, &p_gam);

    poly_t lhs, rhs, t_perm1;
    poly_mul(&lhs, &poly_z, &p_id1);
    poly_mul(&lhs, &lhs, &p_id2);
    poly_mul(&lhs, &lhs, &p_id3);

    poly_mul(&rhs, &poly_zw, &p_s1);
    poly_mul(&rhs, &rhs, &p_s2);
    poly_mul(&rhs, &rhs, &p_s3);

    poly_sub(&t_perm1, &lhs, &rhs);
    poly_scale(&t_perm1, &t_perm1, &alpha);

    /* Permutation term 2: alpha^2 * L0(X) * (Z(X) - 1) */
    u256_t l0_evals[PLONK_N];
    for (int i = 0; i < PLONK_N; i++) fr_zero(&l0_evals[i]);
    fr_one(&l0_evals[0]);
    poly_t poly_l0, poly_one, z_m1, t_perm2;
    poly_interpolate_domain(&poly_l0, l0_evals);
    poly_zero(&poly_one); poly_one.deg = 0; fr_one(&poly_one.c[0]);
    poly_sub(&z_m1, &poly_z, &poly_one);
    poly_mul(&t_perm2, &poly_l0, &z_m1);
    poly_scale(&t_perm2, &t_perm2, &alpha2);

    poly_t num_poly, poly_t_full;
    poly_add(&num_poly, &t_gate, &t_perm1);
    poly_add(&num_poly, &num_poly, &t_perm2);

    if (!poly_div_vanishing(&poly_t_full, &num_poly)) return false;

    poly_t poly_t_lo, poly_t_mid, poly_t_hi;
    poly_zero(&poly_t_lo);
    poly_zero(&poly_t_mid);
    poly_zero(&poly_t_hi);

    poly_t_lo.deg = (poly_t_full.deg < PLONK_N) ? poly_t_full.deg : (PLONK_N - 1);
    for (int i = 0; i <= poly_t_lo.deg; i++) poly_t_lo.c[i] = poly_t_full.c[i];
    poly_trim(&poly_t_lo);

    if (poly_t_full.deg >= PLONK_N) {
        int end = (poly_t_full.deg < 2 * PLONK_N) ? poly_t_full.deg : (2 * PLONK_N - 1);
        poly_t_mid.deg = end - PLONK_N;
        for (int i = PLONK_N; i <= end; i++) poly_t_mid.c[i - PLONK_N] = poly_t_full.c[i];
        poly_trim(&poly_t_mid);
    }
    if (poly_t_full.deg >= 2 * PLONK_N) {
        poly_t_hi.deg = poly_t_full.deg - 2 * PLONK_N;
        for (int i = 2 * PLONK_N; i <= poly_t_full.deg; i++) poly_t_hi.c[i - 2 * PLONK_N] = poly_t_full.c[i];
        poly_trim(&poly_t_hi);
    }

    kzg_commit(&proof->comm_t_lo, &poly_t_lo);
    kzg_commit(&proof->comm_t_mid, &poly_t_mid);
    kzg_commit(&proof->comm_t_hi, &poly_t_hi);
    merlin_append_g1(&tr, "T_lo", &proof->comm_t_lo);
    merlin_append_g1(&tr, "T_mid", &proof->comm_t_mid);
    merlin_append_g1(&tr, "T_hi", &proof->comm_t_hi);

    /* Round 4: Evaluation challenge zeta */
    u256_t zeta;
    merlin_challenge_fr(&tr, "zeta", &zeta);
    if (!plonk_mm_check_zeta_disjoint(&zeta, PLONK_N)) return false;

    u256_t zeta_omega;
    fr_mul(&zeta_omega, &zeta, &vk->omega);

    poly_eval(&proof->eval_a, &poly_a, &zeta);
    poly_eval(&proof->eval_b, &poly_b, &zeta);
    poly_eval(&proof->eval_c, &poly_c, &zeta);
    poly_eval(&proof->eval_s_sig1, &vk->poly_s1, &zeta);
    poly_eval(&proof->eval_s_sig2, &vk->poly_s2, &zeta);
    poly_eval(&proof->eval_z_omega, &poly_z, &zeta_omega);

    merlin_append_fr(&tr, "a_bar", &proof->eval_a);
    merlin_append_fr(&tr, "b_bar", &proof->eval_b);
    merlin_append_fr(&tr, "c_bar", &proof->eval_c);
    merlin_append_fr(&tr, "s1_bar", &proof->eval_s_sig1);
    merlin_append_fr(&tr, "s2_bar", &proof->eval_s_sig2);
    merlin_append_fr(&tr, "zw_bar", &proof->eval_z_omega);

    /* Round 5: Batching challenge v and linearization polynomial r(X) */
    u256_t v_chal;
    merlin_challenge_fr(&tr, "v", &v_chal);

    u256_t zn, zh, l0_z, n_fr, one_fr, z_m1_fr, den_inv;
    fr_pow_u64(&zn, &zeta, PLONK_N);
    fr_one(&one_fr);
    fr_sub(&zh, &zn, &one_fr);
    fr_from_u64(&n_fr, PLONK_N);
    fr_sub(&z_m1_fr, &zeta, &one_fr);
    fr_mul(&den_inv, &n_fr, &z_m1_fr);
    fr_inv(&den_inv, &den_inv);
    fr_mul(&l0_z, &zh, &den_inv);

    poly_t poly_r;
    poly_zero(&poly_r);

    u256_t ab;
    fr_mul(&ab, &proof->eval_a, &proof->eval_b);
    poly_scale(&tmp, &vk->poly_qm, &ab); poly_add(&poly_r, &poly_r, &tmp);
    poly_scale(&tmp, &vk->poly_ql, &proof->eval_a); poly_add(&poly_r, &poly_r, &tmp);
    poly_scale(&tmp, &vk->poly_qr, &proof->eval_b); poly_add(&poly_r, &poly_r, &tmp);
    poly_scale(&tmp, &vk->poly_qo, &proof->eval_c); poly_add(&poly_r, &poly_r, &tmp);
    poly_add(&poly_r, &poly_r, &vk->poly_qc);

    u256_t a3_mc;
    fr_sq(&a3_mc, &proof->eval_a);
    fr_mul(&a3_mc, &a3_mc, &proof->eval_a);
    fr_sub(&a3_mc, &a3_mc, &proof->eval_c);
    poly_scale(&tmp, &vk->poly_qcube, &a3_mc);
    poly_add(&poly_r, &poly_r, &tmp);

    u256_t c1, c2, c3, prod_id, prod_sig, bz;
    fr_mul(&bz, &beta, &zeta);
    fr_add(&c1, &proof->eval_a, &bz); fr_add(&c1, &c1, &gamma);
    fr_mul(&c2, &bz, &vk->k1); fr_add(&c2, &c2, &proof->eval_b); fr_add(&c2, &c2, &gamma);
    fr_mul(&c3, &bz, &vk->k2); fr_add(&c3, &c3, &proof->eval_c); fr_add(&c3, &c3, &gamma);
    fr_mul(&prod_id, &c1, &c2);
    fr_mul(&prod_id, &prod_id, &c3);
    fr_mul(&prod_id, &prod_id, &alpha);

    u256_t l0_a2;
    fr_mul(&l0_a2, &l0_z, &alpha2);
    u256_t z_coeff;
    fr_add(&z_coeff, &prod_id, &l0_a2);
    poly_scale(&tmp, &poly_z, &z_coeff);
    poly_add(&poly_r, &poly_r, &tmp);

    u256_t s_a, s_b;
    fr_mul(&s_a, &beta, &proof->eval_s_sig1); fr_add(&s_a, &s_a, &proof->eval_a); fr_add(&s_a, &s_a, &gamma);
    fr_mul(&s_b, &beta, &proof->eval_s_sig2); fr_add(&s_b, &s_b, &proof->eval_b); fr_add(&s_b, &s_b, &gamma);
    fr_mul(&prod_sig, &s_a, &s_b);
    fr_mul(&prod_sig, &prod_sig, &beta);
    fr_mul(&prod_sig, &prod_sig, &proof->eval_z_omega);
    fr_mul(&prod_sig, &prod_sig, &alpha);
    poly_scale(&tmp, &vk->poly_s3, &prod_sig);
    poly_sub(&poly_r, &poly_r, &tmp);

    u256_t zn2;
    fr_sq(&zn2, &zn);
    poly_t t_comb;
    poly_t_mid_scaled: {
        poly_t t_m, t_h;
        poly_scale(&t_m, &poly_t_mid, &zn);
        poly_scale(&t_h, &poly_t_hi, &zn2);
        poly_add(&t_comb, &poly_t_lo, &t_m);
        poly_add(&t_comb, &t_comb, &t_h);
    }
    poly_scale(&t_comb, &t_comb, &zh);
    poly_sub(&poly_r, &poly_r, &t_comb);
    (void)&&poly_t_mid_scaled;

    /* Aggregate polynomial W_zeta(X) = [ (r(X) - r(zeta)) + sum v^k (f_k(X) - f_k(zeta)) ] / (X - zeta) */
    poly_t agg = poly_r;
    u256_t v_pow = v_chal;
    const poly_t *open_polys[5] = { &poly_a, &poly_b, &poly_c, &vk->poly_s1, &vk->poly_s2 };
    for (int i = 0; i < 5; i++) {
        poly_scale(&tmp, open_polys[i], &v_pow);
        poly_add(&agg, &agg, &tmp);
        fr_mul(&v_pow, &v_pow, &v_chal);
    }

    poly_t w_zeta_poly, w_zw_poly;
    poly_div_linear(&w_zeta_poly, &agg, &zeta);
    poly_div_linear(&w_zw_poly, &poly_z, &zeta_omega);

    kzg_commit(&proof->w_zeta, &w_zeta_poly);
    kzg_commit(&proof->w_zeta_omega, &w_zw_poly);
    return true;
}

bool plonk_verify(const plonk_verifier_key_t *vk, const u256_t pi_vals[PLONK_N], const plonk_proof_t *proof, u256_t challenges_out[6]) {
    merlin_transcript_t tr;
    merlin_init(&tr, "glorp-PLONK-BN254-KZG-v1");
    absorb_vk_and_pi(&tr, pi_vals);

    merlin_append_g1(&tr, "A", &proof->comm_a);
    merlin_append_g1(&tr, "B", &proof->comm_b);
    merlin_append_g1(&tr, "C", &proof->comm_c);

    u256_t beta, gamma;
    merlin_challenge_fr(&tr, "beta", &beta);
    merlin_challenge_fr(&tr, "gamma", &gamma);

    merlin_append_g1(&tr, "Z", &proof->comm_z);

    u256_t alpha;
    merlin_challenge_fr(&tr, "alpha", &alpha);
    u256_t alpha2;
    fr_sq(&alpha2, &alpha);

    merlin_append_g1(&tr, "T_lo", &proof->comm_t_lo);
    merlin_append_g1(&tr, "T_mid", &proof->comm_t_mid);
    merlin_append_g1(&tr, "T_hi", &proof->comm_t_hi);

    u256_t zeta;
    merlin_challenge_fr(&tr, "zeta", &zeta);
    if (!plonk_mm_check_zeta_disjoint(&zeta, PLONK_N)) return false;

    merlin_append_fr(&tr, "a_bar", &proof->eval_a);
    merlin_append_fr(&tr, "b_bar", &proof->eval_b);
    merlin_append_fr(&tr, "c_bar", &proof->eval_c);
    merlin_append_fr(&tr, "s1_bar", &proof->eval_s_sig1);
    merlin_append_fr(&tr, "s2_bar", &proof->eval_s_sig2);
    merlin_append_fr(&tr, "zw_bar", &proof->eval_z_omega);

    u256_t v_chal;
    merlin_challenge_fr(&tr, "v", &v_chal);

    merlin_append_g1(&tr, "W_zeta", &proof->w_zeta);
    merlin_append_g1(&tr, "W_zeta_omega", &proof->w_zeta_omega);

    u256_t u_chal;
    merlin_challenge_fr(&tr, "u", &u_chal);

    challenges_out[0] = beta;
    challenges_out[1] = gamma;
    challenges_out[2] = alpha;
    challenges_out[3] = zeta;
    challenges_out[4] = v_chal;
    challenges_out[5] = u_chal;

    /* Compute Z_H(zeta), L_0(zeta), and public input evaluation PI(zeta) using domain roots in $srs_mem */
    u256_t zn, zn2, one_fr, zh, n_fr;
    fr_pow_u64(&zn, &zeta, PLONK_N);
    fr_sq(&zn2, &zn);
    fr_one(&one_fr);
    fr_sub(&zh, &zn, &one_fr);
    fr_from_u64(&n_fr, PLONK_N);

    u256_t l_vals[PLONK_N], pi_zeta;
    fr_zero(&pi_zeta);
    for (int i = 0; i < PLONK_N; i++) {
        u256_t w_i, num, den, den_inv;
        plonk_mm_load_fr(i, &w_i);
        fr_mul(&num, &w_i, &zh);
        fr_sub(&den, &zeta, &w_i);
        fr_mul(&den, &den, &n_fr);
        fr_inv(&den_inv, &den);
        fr_mul(&l_vals[i], &num, &den_inv);

        u256_t term;
        fr_mul(&term, &pi_vals[i], &l_vals[i]);
        fr_add(&pi_zeta, &pi_zeta, &term);
    }

    /* Constant r0 */
    u256_t s_a, s_b, s_c, r0_perm, r0_l0, r0;
    fr_mul(&s_a, &beta, &proof->eval_s_sig1); fr_add(&s_a, &s_a, &proof->eval_a); fr_add(&s_a, &s_a, &gamma);
    fr_mul(&s_b, &beta, &proof->eval_s_sig2); fr_add(&s_b, &s_b, &proof->eval_b); fr_add(&s_b, &s_b, &gamma);
    fr_add(&s_c, &proof->eval_c, &gamma);

    fr_mul(&r0_perm, &s_a, &s_b);
    fr_mul(&r0_perm, &r0_perm, &s_c);
    fr_mul(&r0_perm, &r0_perm, &proof->eval_z_omega);
    fr_mul(&r0_perm, &r0_perm, &alpha);

    fr_mul(&r0_l0, &l_vals[0], &alpha2);
    fr_sub(&r0, &pi_zeta, &r0_perm);
    fr_sub(&r0, &r0, &r0_l0);

    /* Linearization commitment [r]_1 + batched [F]_1 */
    g1_aff_t pts[18];
    u256_t scalars[18];
    int idx = 0;

    for (int s = 0; s <= SLOT_S3; s++) {
        plonk_mm_load_g1(1, s, &pts[s]);
    }
    fr_mul(&scalars[SLOT_QM], &proof->eval_a, &proof->eval_b);
    scalars[SLOT_QL] = proof->eval_a;
    scalars[SLOT_QR] = proof->eval_b;
    scalars[SLOT_QO] = proof->eval_c;
    scalars[SLOT_QC] = one_fr;

    u256_t a3_mc;
    fr_sq(&a3_mc, &proof->eval_a);
    fr_mul(&a3_mc, &a3_mc, &proof->eval_a);
    fr_sub(&scalars[SLOT_QCUBE], &a3_mc, &proof->eval_c);

    /* S1 and S2 get v^4 and v^5 for batched opening! */
    u256_t v2, v3, v4, v5;
    fr_sq(&v2, &v_chal);
    fr_mul(&v3, &v2, &v_chal);
    fr_mul(&v4, &v3, &v_chal);
    fr_mul(&v5, &v4, &v_chal);
    scalars[SLOT_S1] = v4;
    scalars[SLOT_S2] = v5;

    u256_t s3_coeff;
    fr_mul(&s3_coeff, &s_a, &s_b);
    fr_mul(&s3_coeff, &s3_coeff, &beta);
    fr_mul(&s3_coeff, &s3_coeff, &proof->eval_z_omega);
    fr_mul(&s3_coeff, &s3_coeff, &alpha);
    fr_neg(&scalars[SLOT_S3], &s3_coeff);
    idx = 9;

    /* [Z]_1 scalar: alpha * prod_id + alpha^2 * L0(zeta) + u */
    u256_t bz, i1, i2, i3, z_sc;
    fr_mul(&bz, &beta, &zeta);
    fr_add(&i1, &proof->eval_a, &bz); fr_add(&i1, &i1, &gamma);
    fr_mul(&i2, &bz, &vk->k1); fr_add(&i2, &i2, &proof->eval_b); fr_add(&i2, &i2, &gamma);
    fr_mul(&i3, &bz, &vk->k2); fr_add(&i3, &i3, &proof->eval_c); fr_add(&i3, &i3, &gamma);
    fr_mul(&z_sc, &i1, &i2);
    fr_mul(&z_sc, &z_sc, &i3);
    fr_mul(&z_sc, &z_sc, &alpha);
    fr_add(&z_sc, &z_sc, &r0_l0);
    fr_add(&z_sc, &z_sc, &u_chal);
    pts[idx] = proof->comm_z;
    scalars[idx++] = z_sc;

    /* -Z_H(zeta) * (T_lo + zeta^N T_mid + zeta^(2N) T_hi) */
    u256_t neg_zh, neg_zh_zn, neg_zh_zn2;
    fr_neg(&neg_zh, &zh);
    fr_mul(&neg_zh_zn, &neg_zh, &zn);
    fr_mul(&neg_zh_zn2, &neg_zh, &zn2);
    pts[idx] = proof->comm_t_lo;  scalars[idx++] = neg_zh;
    pts[idx] = proof->comm_t_mid; scalars[idx++] = neg_zh_zn;
    pts[idx] = proof->comm_t_hi;  scalars[idx++] = neg_zh_zn2;

    /* v [A]_1 + v^2 [B]_1 + v^3 [C]_1 */
    pts[idx] = proof->comm_a; scalars[idx++] = v_chal;
    pts[idx] = proof->comm_b; scalars[idx++] = v2;
    pts[idx] = proof->comm_c; scalars[idx++] = v3;

    g1_aff_t comm_F;
    g1_msm(&comm_F, pts, scalars, idx);

    /* Scalar evaluation E = -r0 + v*a_bar + v^2*b_bar + v^3*c_bar + v^4*s1_bar + v^5*s2_bar + u*zw_bar */
    u256_t e_sc, t;
    fr_neg(&e_sc, &r0);
    fr_mul(&t, &v_chal, &proof->eval_a);      fr_add(&e_sc, &e_sc, &t);
    fr_mul(&t, &v2,     &proof->eval_b);      fr_add(&e_sc, &e_sc, &t);
    fr_mul(&t, &v3,     &proof->eval_c);      fr_add(&e_sc, &e_sc, &t);
    fr_mul(&t, &v4,     &proof->eval_s_sig1); fr_add(&e_sc, &e_sc, &t);
    fr_mul(&t, &v5,     &proof->eval_s_sig2); fr_add(&e_sc, &e_sc, &t);
    fr_mul(&t, &u_chal, &proof->eval_z_omega);fr_add(&e_sc, &e_sc, &t);

    g1_aff_t g1_base, comm_E, neg_comm_E;
    g1_gen(&g1_base);
    g1_scalar_mul(&comm_E, &g1_base, &e_sc);
    g1_neg(&neg_comm_E, &comm_E);

    /* Left pairing G1: P1 = W_zeta + u * W_zeta_omega */
    g1_aff_t u_wzw, p1;
    g1_scalar_mul(&u_wzw, &proof->w_zeta_omega, &u_chal);
    g1_add_aff(&p1, &proof->w_zeta, &u_wzw);

    /* Right pairing G1: P2 = -(zeta * W_zeta + u*zeta*omega * W_zeta_omega + F - E) */
    u256_t u_zw;
    fr_mul(&u_zw, &u_chal, &zeta);
    fr_mul(&u_zw, &u_zw, &vk->omega);

    g1_aff_t p2_a, p2_b, p2_sum, p2;
    g1_scalar_mul(&p2_a, &proof->w_zeta, &zeta);
    g1_scalar_mul(&p2_b, &proof->w_zeta_omega, &u_zw);
    g1_add_aff(&p2_sum, &p2_a, &p2_b);
    g1_add_aff(&p2_sum, &p2_sum, &comm_F);
    g1_add_aff(&p2_sum, &p2_sum, &neg_comm_E);
    g1_neg(&p2, &p2_sum);

    return bn254_pairing_check(&p1, &vk->g2_tau, &p2, &vk->g2_gen);
}
