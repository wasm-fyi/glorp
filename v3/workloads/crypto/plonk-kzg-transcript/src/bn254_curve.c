#include "bn254_curve.h"
#include <string.h>

void g1_gen(g1_aff_t *out) {
    fp_from_u64(&out->x, 1);
    fp_from_u64(&out->y, 2);
    out->inf = false;
}

void g1_inf(g1_aff_t *out) {
    fp_zero(&out->x);
    fp_zero(&out->y);
    out->inf = true;
}

void g1_neg(g1_aff_t *out, const g1_aff_t *p) {
    if (p->inf) {
        g1_inf(out);
        return;
    }
    out->x = p->x;
    fp_neg(&out->y, &p->y);
    out->inf = false;
}

void g1_jac_from_aff(g1_jac_t *out, const g1_aff_t *p) {
    if (p->inf) {
        fp_zero(&out->x);
        fp_one(&out->y);
        fp_zero(&out->z);
        out->inf = true;
    } else {
        out->x = p->x;
        out->y = p->y;
        fp_one(&out->z);
        out->inf = false;
    }
}

void g1_jac_to_aff(g1_aff_t *out, const g1_jac_t *p) {
    if (p->inf || u256_is_zero(&p->z)) {
        g1_inf(out);
        return;
    }
    u256_t zinv, zinv2, zinv3;
    fp_inv(&zinv, &p->z);
    fp_sq(&zinv2, &zinv);
    fp_mul(&zinv3, &zinv2, &zinv);
    fp_mul(&out->x, &p->x, &zinv2);
    fp_mul(&out->y, &p->y, &zinv3);
    out->inf = false;
}

void g1_jac_dbl(g1_jac_t *out, const g1_jac_t *p) {
    if (p->inf || u256_is_zero(&p->y)) {
        out->inf = true;
        return;
    }
    u256_t a, b, c, d, e, f, x3, y3, z3, t;
    fp_sq(&a, &p->x);
    fp_sq(&b, &p->y);
    fp_sq(&c, &b);

    fp_add(&t, &p->x, &b);
    fp_sq(&t, &t);
    fp_sub(&t, &t, &a);
    fp_sub(&t, &t, &c);
    fp_add(&d, &t, &t);

    fp_add(&e, &a, &a);
    fp_add(&e, &e, &a);
    fp_sq(&f, &e);

    fp_sub(&x3, &f, &d);
    fp_sub(&x3, &x3, &d);

    fp_sub(&t, &d, &x3);
    fp_mul(&t, &e, &t);
    fp_add(&c, &c, &c); /* 2c */
    fp_add(&c, &c, &c); /* 4c */
    fp_add(&c, &c, &c); /* 8c */
    fp_sub(&y3, &t, &c);

    fp_mul(&z3, &p->y, &p->z);
    fp_add(&z3, &z3, &z3);

    out->x = x3;
    out->y = y3;
    out->z = z3;
    out->inf = false;
}

void g1_jac_add(g1_jac_t *out, const g1_jac_t *p, const g1_jac_t *q) {
    if (p->inf) { *out = *q; return; }
    if (q->inf) { *out = *p; return; }

    u256_t z1z1, z2z2, u1, u2, s1, s2, h, i, j, r, v, x3, y3, z3, t;
    fp_sq(&z1z1, &p->z);
    fp_sq(&z2z2, &q->z);
    fp_mul(&u1, &p->x, &z2z2);
    fp_mul(&u2, &q->x, &z1z1);
    fp_mul(&s1, &p->y, &q->z);
    fp_mul(&s1, &s1, &z2z2);
    fp_mul(&s2, &q->y, &p->z);
    fp_mul(&s2, &s2, &z1z1);

    if (u256_eq(&u1, &u2)) {
        if (u256_eq(&s1, &s2)) {
            g1_jac_dbl(out, p);
        } else {
            out->inf = true;
        }
        return;
    }

    fp_sub(&h, &u2, &u1);
    fp_add(&i, &h, &h);
    fp_sq(&i, &i);
    fp_mul(&j, &h, &i);
    fp_sub(&r, &s2, &s1);
    fp_add(&r, &r, &r);
    fp_mul(&v, &u1, &i);

    fp_sq(&x3, &r);
    fp_sub(&x3, &x3, &j);
    fp_sub(&x3, &x3, &v);
    fp_sub(&x3, &x3, &v);

    fp_sub(&t, &v, &x3);
    fp_mul(&t, &r, &t);
    fp_mul(&s1, &s1, &j);
    fp_add(&s1, &s1, &s1);
    fp_sub(&y3, &t, &s1);

    fp_add(&t, &p->z, &q->z);
    fp_sq(&t, &t);
    fp_sub(&t, &t, &z1z1);
    fp_sub(&t, &t, &z2z2);
    fp_mul(&z3, &t, &h);

    out->x = x3;
    out->y = y3;
    out->z = z3;
    out->inf = false;
}

void g1_add_aff(g1_aff_t *out, const g1_aff_t *p, const g1_aff_t *q) {
    g1_jac_t jp, jq, jr;
    g1_jac_from_aff(&jp, p);
    g1_jac_from_aff(&jq, q);
    g1_jac_add(&jr, &jp, &jq);
    g1_jac_to_aff(out, &jr);
}

void g1_scalar_mul(g1_aff_t *out, const g1_aff_t *p, const u256_t *s_mont) {
    if (p->inf) {
        g1_inf(out);
        return;
    }
    u256_t s;
    fr_from_mont(&s, s_mont);
    g1_jac_t acc, base;
    acc.inf = true;
    g1_jac_from_aff(&base, p);

    for (int i = 0; i < 256; i++) {
        if ((s.v[i >> 6] >> (i & 63)) & 1ULL) {
            g1_jac_add(&acc, &acc, &base);
        }
        g1_jac_dbl(&base, &base);
    }
    g1_jac_to_aff(out, &acc);
}

void g1_msm(g1_aff_t *out, const g1_aff_t *pts, const u256_t *scalars_mont, int count) {
    g1_jac_t acc;
    acc.inf = true;
    for (int i = 0; i < count; i++) {
        if (pts[i].inf || u256_is_zero(&scalars_mont[i])) continue;
        g1_aff_t term;
        g1_scalar_mul(&term, &pts[i], &scalars_mont[i]);
        g1_jac_t jt;
        g1_jac_from_aff(&jt, &term);
        g1_jac_add(&acc, &acc, &jt);
    }
    g1_jac_to_aff(out, &acc);
}

void g2_gen(g2_aff_t *out) {
    fp_to_mont(&out->x.c0, &BN254_G2_X.c0);
    fp_to_mont(&out->x.c1, &BN254_G2_X.c1);
    fp_to_mont(&out->y.c0, &BN254_G2_Y.c0);
    fp_to_mont(&out->y.c1, &BN254_G2_Y.c1);
    out->inf = false;
}

void g2_add_aff(g2_aff_t *out, const g2_aff_t *p, const g2_aff_t *q) {
    if (p->inf) { *out = *q; return; }
    if (q->inf) { *out = *p; return; }

    fp2_t lam, num, den, inv, x3, y3, t;
    if (fp2_eq(&p->x, &q->x)) {
        fp2_add(&t, &p->y, &q->y);
        if (fp2_is_zero(&t)) {
            out->inf = true;
            return;
        }
        fp2_sq(&t, &p->x);
        fp2_add(&num, &t, &t);
        fp2_add(&num, &num, &t);
        fp2_add(&den, &p->y, &p->y);
    } else {
        fp2_sub(&num, &q->y, &p->y);
        fp2_sub(&den, &q->x, &p->x);
    }
    fp2_inv(&inv, &den);
    fp2_mul(&lam, &num, &inv);
    fp2_sq(&x3, &lam);
    fp2_sub(&x3, &x3, &p->x);
    fp2_sub(&x3, &x3, &q->x);
    fp2_sub(&t, &p->x, &x3);
    fp2_mul(&y3, &lam, &t);
    fp2_sub(&y3, &y3, &p->y);

    out->x = x3;
    out->y = y3;
    out->inf = false;
}

void g2_scalar_mul(g2_aff_t *out, const g2_aff_t *p, const u256_t *s_mont) {
    u256_t s;
    fr_from_mont(&s, s_mont);
    g2_aff_t acc, base = *p;
    acc.inf = true;
    for (int i = 0; i < 256; i++) {
        if ((s.v[i >> 6] >> (i & 63)) & 1ULL) {
            g2_add_aff(&acc, &acc, &base);
        }
        g2_add_aff(&base, &base, &base);
    }
    *out = acc;
}

/* Line evaluation for Optimal Ate Pairing */
static void line_eval(fp12_t *line_out, g2_aff_t *R, const g2_aff_t *Q, bool is_dbl, const g1_aff_t *P) {
    fp2_t lam, num, den, inv, x3, y3, t, d0, d1;
    if (is_dbl) {
        fp2_sq(&t, &R->x);
        fp2_add(&num, &t, &t);
        fp2_add(&num, &num, &t);
        fp2_add(&den, &R->y, &R->y);
    } else {
        fp2_sub(&num, &Q->y, &R->y);
        fp2_sub(&den, &Q->x, &R->x);
    }
    fp2_inv(&inv, &den);
    fp2_mul(&lam, &num, &inv);
    fp2_sq(&x3, &lam);
    fp2_sub(&x3, &x3, &R->x);
    if (is_dbl) {
        fp2_sub(&x3, &x3, &R->x);
    } else {
        fp2_sub(&x3, &x3, &Q->x);
    }
    fp2_sub(&t, &R->x, &x3);
    fp2_mul(&y3, &lam, &t);
    fp2_sub(&y3, &y3, &R->y);

    /* l(P) = yP - lam*xP*w + (lam*xR - yR)*v*w */
    fp2_t px2 = { P->x, {{0,0,0,0}} };
    fp2_mul(&d0, &lam, &px2);
    fp2_neg(&d0, &d0);

    fp2_mul(&d1, &lam, &R->x);
    fp2_sub(&d1, &d1, &R->y);

    fp6_zero(&line_out->c0);
    fp6_zero(&line_out->c1);
    line_out->c0.c0.c0 = P->y;
    line_out->c1.c0 = d0;
    line_out->c1.c1 = d1;

    R->x = x3;
    R->y = y3;
}

static void bn254_miller_loop_pair(fp12_t *f_out, const g1_aff_t *p1, const g2_aff_t *q1, const g1_aff_t *p2, const g2_aff_t *q2) {
    /* 6 * 4965661367192848881 + 2 = 0x1_9d797039be763ba8 (MSB bit 64 is 1, loop iterates bits 63..0) */
    static const uint64_t ATE_LOOP_LO = 0x9d797039be763ba8ULL;
    g2_aff_t T1 = *q1, T2 = *q2;
    fp12_t f;
    fp12_one(&f);

    for (int bit = 63; bit >= 0; bit--) {
        fp12_sq(&f, &f);
        if (!p1->inf && !q1->inf) {
            fp12_t l1;
            line_eval(&l1, &T1, q1, true, p1);
            fp12_mul(&f, &f, &l1);
        }
        if (!p2->inf && !q2->inf) {
            fp12_t l2;
            line_eval(&l2, &T2, q2, true, p2);
            fp12_mul(&f, &f, &l2);
        }
        if ((ATE_LOOP_LO >> bit) & 1ULL) {
            if (!p1->inf && !q1->inf) {
                fp12_t l1;
                line_eval(&l1, &T1, q1, false, p1);
                fp12_mul(&f, &f, &l1);
            }
            if (!p2->inf && !q2->inf) {
                fp12_t l2;
                line_eval(&l2, &T2, q2, false, p2);
                fp12_mul(&f, &f, &l2);
            }
        }
    }

    if (!p1->inf && !q1->inf) {
        g2_aff_t f1, f2;
        f1.inf = false; f2.inf = false;
        g2_frob_p(&f1.x, &f1.y, &q1->x, &q1->y);
        g2_frob_p2_neg(&f2.x, &f2.y, &q1->x, &q1->y);
        fp12_t l;
        line_eval(&l, &T1, &f1, false, p1); fp12_mul(&f, &f, &l);
        line_eval(&l, &T1, &f2, false, p1); fp12_mul(&f, &f, &l);
    }
    if (!p2->inf && !q2->inf) {
        g2_aff_t f1, f2;
        f1.inf = false; f2.inf = false;
        g2_frob_p(&f1.x, &f1.y, &q2->x, &q2->y);
        g2_frob_p2_neg(&f2.x, &f2.y, &q2->x, &q2->y);
        fp12_t l;
        line_eval(&l, &T2, &f1, false, p2); fp12_mul(&f, &f, &l);
        line_eval(&l, &T2, &f2, false, p2); fp12_mul(&f, &f, &l);
    }
    *f_out = f;
}

static void bn254_final_exp(fp12_t *out, const fp12_t *f) {
    static const uint64_t BN_U = 4965661367192848881ULL;
    fp12_t f_conj, f_inv, f1, f1_p2, f2;
    fp12_conj(&f_conj, f);
    fp12_inv(&f_inv, f);
    fp12_mul(&f1, &f_conj, &f_inv);
    fp12_frob_p2(&f1_p2, &f1);
    fp12_mul(&f2, &f1_p2, &f1);

    fp12_t fu, fu2, fu3;
    fp12_pow_u64(&fu, &f2, BN_U);
    fp12_pow_u64(&fu2, &fu, BN_U);
    fp12_pow_u64(&fu3, &fu2, BN_U);

    fp12_t fu_sq, fu_4, fu2_sq, fu2_4, fu2_6, fu3_sq, fu3_4, fu3_12;
    fp12_sq(&fu_sq, &fu);
    fp12_sq(&fu_4, &fu_sq);

    fp12_sq(&fu2_sq, &fu2);
    fp12_sq(&fu2_4, &fu2_sq);
    fp12_mul(&fu2_6, &fu2_4, &fu2_sq);

    fp12_sq(&fu3_sq, &fu3);
    fp12_sq(&fu3_4, &fu3_sq);
    fp12_sq(&fu3_12, &fu3_4);
    fp12_mul(&fu3_12, &fu3_12, &fu3_4);

    fp12_t t_common, f2_conj, c0, c1, c2, c3;
    fp12_mul(&t_common, &fu_4, &fu2_6);
    fp12_mul(&t_common, &t_common, &fu3_12);

    fp12_conj(&f2_conj, &f2);
    fp12_mul(&c3, &f2_conj, &t_common);
    c1 = t_common;
    fp12_mul(&c2, &t_common, &fu_sq);
    fp12_mul(&c0, &c2, &f2);
    fp12_mul(&c0, &c0, &fu2_6);

    fp12_t p1, p2, p3, a, b;
    fp12_frob_p(&p1, &c1);
    fp12_frob_p2(&p2, &c2);
    fp12_frob_p3(&p3, &c3);
    fp12_mul(&a, &c0, &p1);
    fp12_mul(&b, &p2, &p3);
    fp12_mul(out, &a, &b);
}

bool bn254_pairing_check(
    const g1_aff_t *p1, const g2_aff_t *q1,
    const g1_aff_t *p2, const g2_aff_t *q2
) {
    fp12_t m, res, one;
    bn254_miller_loop_pair(&m, p1, q1, p2, q2);
    bn254_final_exp(&res, &m);
    fp12_one(&one);
    return fp12_eq(&res, &one);
}
