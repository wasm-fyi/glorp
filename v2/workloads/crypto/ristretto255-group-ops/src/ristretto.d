module ristretto;

import fe25519;
import edwards;

@nogc nothrow:

/// RFC 9496 canonical Ristretto255 encoding of an extended Edwards point into 32 bytes.
void ristretto_encode(ubyte* s_out, const(GeP3)* p) {
    Fe u1, u2, zpy, zmy;
    fe_add(&zpy, &p.Z, &p.Y);
    fe_sub(&zmy, &p.Z, &p.Y);
    fe_mul(&u1, &zpy, &zmy);        // u1 = (Z + Y)*(Z - Y)
    fe_mul(&u2, &p.X, &p.Y);        // u2 = X * Y

    Fe u2_sq, u1_u2_sq, invsqrt;
    fe_sq(&u2_sq, &u2);
    fe_mul(&u1_u2_sq, &u1, &u2_sq);
    sqrt_ratio_m1(&invsqrt, &FE_ONE, &u1_u2_sq);

    Fe den1, den2, z_inv;
    fe_mul(&den1, &invsqrt, &u1);
    fe_mul(&den2, &invsqrt, &u2);
    fe_mul(&z_inv, &den1, &den2);
    fe_mul(&z_inv, &z_inv, &p.T);

    Fe ix, iy, magic;
    fe_mul(&ix, &p.X, &FE_SQRT_M1);
    fe_mul(&iy, &p.Y, &FE_SQRT_M1);
    fe_mul(&magic, &den1, &FE_INVSQRT_A_MINUS_D);

    Fe t_zinv;
    fe_mul(&t_zinv, &p.T, &z_inv);
    uint rotate = fe_isnegative(&t_zinv);

    Fe x, y, den_inv;
    fe_copy(&x, &p.X);
    fe_copy(&y, &p.Y);
    fe_copy(&den_inv, &den2);

    fe_cmov(&x, &iy, rotate);
    fe_cmov(&y, &ix, rotate);
    fe_cmov(&den_inv, &magic, rotate);

    Fe x_zinv;
    fe_mul(&x_zinv, &x, &z_inv);
    fe_cneg(&y, fe_isnegative(&x_zinv));

    Fe zmy_out, s;
    fe_sub(&zmy_out, &p.Z, &y);
    fe_mul(&s, &zmy_out, &den_inv);
    fe_abs(&s, &s);
    fe_tobytes(s_out, &s);
}

/// RFC 9496 canonical Ristretto255 decoding from 32 bytes. Returns true iff valid canonical point.
bool ristretto_decode(GeP3* p_out, const(ubyte)* bytes) {
    Fe s;
    fe_frombytes(&s, bytes);
    ubyte[32] canon;
    fe_tobytes(canon.ptr, &s);
    uint diff = 0;
    for (int i = 0; i < 32; i++) diff |= canon[i] ^ bytes[i];
    if (diff != 0) return false;
    if (fe_isnegative(&s) != 0) return false;

    Fe ss, u1, u2, u2_sq, v, invsqrt;
    fe_sq(&ss, &s);
    fe_sub(&u1, &FE_ONE, &ss);
    fe_add(&u2, &FE_ONE, &ss);
    fe_sq(&u2_sq, &u2);

    Fe d_u1_sq, u1_sq;
    fe_sq(&u1_sq, &u1);
    fe_mul(&d_u1_sq, &FE_D, &u1_sq);
    fe_neg(&d_u1_sq, &d_u1_sq);
    fe_sub(&v, &d_u1_sq, &u2_sq);

    Fe v_u2_sq;
    fe_mul(&v_u2_sq, &v, &u2_sq);
    uint was_sq = sqrt_ratio_m1(&invsqrt, &FE_ONE, &v_u2_sq);
    if (was_sq == 0) return false;

    Fe den_x, den_y, x, y, t;
    fe_mul(&den_x, &invsqrt, &u2);
    fe_mul(&den_y, &invsqrt, &den_x);
    fe_mul(&den_y, &den_y, &v);

    fe_add(&x, &s, &s);
    fe_mul(&x, &x, &den_x);
    fe_abs(&x, &x);

    fe_mul(&y, &u1, &den_y);
    fe_mul(&t, &x, &y);

    if (fe_isnegative(&t) != 0 || fe_isnonzero(&y) == 0) {
        return false;
    }

    fe_copy(&p_out.X, &x);
    fe_copy(&p_out.Y, &y);
    p_out.Z = FE_ONE;
    fe_copy(&p_out.T, &t);
    return true;
}

/// RFC 9496 Elligator 2 MAP(r0) mapping a field element r0 to an extended Edwards point.
void elligator_map(GeP3* p_out, const(Fe)* r0) {
    Fe r, n_s, r0_sq;
    fe_sq(&r0_sq, r0);
    fe_mul(&r, &FE_SQRT_M1, &r0_sq);       // r = i * r0^2

    Fe r_p1;
    fe_add(&r_p1, &r, &FE_ONE);
    fe_mul(&n_s, &r_p1, &FE_ONE_MINUS_D_SQ); // N_s = (r + 1) * (1 - d^2)

    Fe c;
    c = FE_ONE;
    fe_neg(&c, &c);                        // c = -1

    Fe d_r, neg_dr_m1, r_plus_d, d_var;
    fe_mul(&d_r, &FE_D, &r);
    fe_sub(&neg_dr_m1, &c, &d_r);          // c - d*r = -1 - d*r
    fe_add(&r_plus_d, &r, &FE_D);          // r + d
    fe_mul(&d_var, &neg_dr_m1, &r_plus_d); // D = (c - d*r) * (r + d)

    Fe s, s_prime;
    uint is_sq = sqrt_ratio_m1(&s, &n_s, &d_var);

    fe_mul(&s_prime, &s, r0);
    fe_abs(&s_prime, &s_prime);
    fe_neg(&s_prime, &s_prime);            // s' = -|s * r0|

    fe_cmov(&s, &s_prime, is_sq ^ 1);
    fe_cmov(&c, &r, is_sq ^ 1);

    // N_t = c * (r - 1) * (d - 1)^2 - D
    Fe r_m1, nt;
    fe_sub(&r_m1, &r, &FE_ONE);
    fe_mul(&nt, &c, &r_m1);
    fe_mul(&nt, &nt, &FE_D_MINUS_ONE_SQ);
    fe_sub(&nt, &nt, &d_var);

    Fe s_sq, w0, w1, w2, w3;
    fe_sq(&s_sq, &s);
    fe_add(&w0, &s, &s);
    fe_mul(&w0, &w0, &d_var);              // W0 = 2 * s * D
    fe_mul(&w1, &nt, &FE_SQRT_AD_MINUS_ONE); // W1 = N_t * SQRT_AD_MINUS_ONE
    fe_sub(&w2, &FE_ONE, &s_sq);           // W2 = 1 - s^2
    fe_add(&w3, &FE_ONE, &s_sq);           // W3 = 1 + s^2

    fe_mul(&p_out.X, &w0, &w3);
    fe_mul(&p_out.Y, &w2, &w1);
    fe_mul(&p_out.Z, &w1, &w3);
    fe_mul(&p_out.T, &w0, &w2);
}

/// RFC 9496 hash-to-Ristretto255 from 64 uniform bytes.
void ristretto_from_uniform_bytes(GeP3* p_out, const(ubyte)* b) {
    Fe r0, r1;
    fe_frombytes(&r0, b);
    fe_frombytes(&r1, b + 32);
    GeP3 p0, p1;
    elligator_map(&p0, &r0);
    elligator_map(&p1, &r1);
    ge_add(p_out, &p0, &p1);
}

/// RFC 9496 Ristretto255 equivalence: X1*Y2 == Y1*X2 OR X1*X2 == Y1*Y2.
bool ristretto_eq(const(GeP3)* p, const(GeP3)* q) {
    Fe lhs1, rhs1, lhs2, rhs2;
    fe_mul(&lhs1, &p.X, &q.Y);
    fe_mul(&rhs1, &p.Y, &q.X);
    fe_mul(&lhs2, &p.X, &q.X);
    fe_mul(&rhs2, &p.Y, &q.Y);
    return (fe_eq(&lhs1, &rhs1) | fe_eq(&lhs2, &rhs2)) != 0;
}
