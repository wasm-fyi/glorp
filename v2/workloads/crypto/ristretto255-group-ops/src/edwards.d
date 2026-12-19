module edwards;

import fe25519;

@nogc nothrow:

/// Extended twisted Edwards point (X : Y : Z : T) with X*Y = Z*T and a = -1.
align(16) struct GeP3 {
    Fe X;
    Fe Y;
    Fe Z;
    Fe T;
}

immutable GeP3 GE_IDENTITY = GeP3(FE_ZERO, FE_ONE, FE_ONE, FE_ZERO);

immutable Fe FE_BX = Fe([
    52811034, 25909283, 16144682, 17082669, 27570973,
    30858332, 40966398, 8378388, 20764389, 8758491, 0, 0
]);
immutable Fe FE_BY = Fe([
    40265304, 26843545, 13421772, 20132659, 26843545,
    6710886, 53687091, 13421772, 40265318, 26843545, 0, 0
]);
immutable Fe FE_BT = Fe([
    28827043, 27438313, 39759291, 244362, 8635006,
    11264893, 19351346, 13413597, 16611511, 27139452, 0, 0
]);

immutable GeP3 GE_BASEPOINT = GeP3(FE_BX, FE_BY, FE_ONE, FE_BT);

void ge_zero(GeP3* p) {
    p.X = FE_ZERO;
    p.Y = FE_ONE;
    p.Z = FE_ONE;
    p.T = FE_ZERO;
}

void ge_copy(GeP3* dst, const(GeP3)* src) {
    fe_copy(&dst.X, &src.X);
    fe_copy(&dst.Y, &src.Y);
    fe_copy(&dst.Z, &src.Z);
    fe_copy(&dst.T, &src.T);
}

void ge_cmov(GeP3* dst, const(GeP3)* src, uint b) {
    fe_cmov(&dst.X, &src.X, b);
    fe_cmov(&dst.Y, &src.Y, b);
    fe_cmov(&dst.Z, &src.Z, b);
    fe_cmov(&dst.T, &src.T, b);
}

void ge_neg(GeP3* dst, const(GeP3)* src) {
    fe_neg(&dst.X, &src.X);
    fe_copy(&dst.Y, &src.Y);
    fe_copy(&dst.Z, &src.Z);
    fe_neg(&dst.T, &src.T);
}

/// Complete unified extended twisted Edwards addition: r = p + q.
void ge_add(GeP3* r, const(GeP3)* p, const(GeP3)* q) {
    Fe ypx1, ymx1, ypx2, ymx2;
    fe_sub(&ymx1, &p.Y, &p.X);
    fe_add(&ypx1, &p.Y, &p.X);
    fe_sub(&ymx2, &q.Y, &q.X);
    fe_add(&ypx2, &q.Y, &q.X);

    Fe A, B, C, D, E, F, G, H;
    fe_mul(&A, &ymx1, &ymx2);
    fe_mul(&B, &ypx1, &ypx2);
    fe_mul(&C, &p.T, &FE_D2);
    fe_mul(&C, &C, &q.T);
    fe_mul(&D, &p.Z, &q.Z);
    fe_add(&D, &D, &D);

    fe_sub(&E, &B, &A);
    fe_sub(&F, &D, &C);
    fe_add(&G, &D, &C);
    fe_add(&H, &B, &A);

    fe_mul(&r.X, &E, &F);
    fe_mul(&r.Y, &G, &H);
    fe_mul(&r.T, &E, &H);
    fe_mul(&r.Z, &F, &G);
}

/// Extended twisted Edwards doubling: r = 2 * p (RFC 8032 Sec 5.1.4, a = -1).
void ge_dbl(GeP3* r, const(GeP3)* p) {
    Fe A, B, C, D, E, F, G, H, xpy;
    fe_sq(&A, &p.X);
    fe_sq(&B, &p.Y);
    fe_sq2(&C, &p.Z);
    fe_neg(&D, &A);
    fe_add(&xpy, &p.X, &p.Y);
    fe_sq(&E, &xpy);
    fe_sub(&E, &E, &A);
    fe_sub(&E, &E, &B);
    fe_add(&G, &D, &B);
    fe_sub(&F, &G, &C);
    fe_sub(&H, &D, &B);

    fe_mul(&r.X, &E, &F);
    fe_mul(&r.Y, &G, &H);
    fe_mul(&r.T, &E, &H);
    fe_mul(&r.Z, &F, &G);
}

/// Constant-time / clean scalar multiplication r = k * p (k is 32-byte LE scalar).
void ge_scalarmul(GeP3* r, const(ubyte)* k, const(GeP3)* p) {
    GeP3 acc;
    ge_zero(&acc);
    for (int byte_idx = 31; byte_idx >= 0; byte_idx--) {
        ubyte b = k[byte_idx];
        for (int bit = 7; bit >= 0; bit--) {
            ge_dbl(&acc, &acc);
            if (((b >> bit) & 1) != 0) {
                ge_add(&acc, &acc, p);
            }
        }
    }
    ge_copy(r, &acc);
}
