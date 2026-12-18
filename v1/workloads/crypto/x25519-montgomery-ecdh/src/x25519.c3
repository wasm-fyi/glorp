module x25519;
import fe25519;

fn void clamp_scalar(char* e, char* scalar) {
    for (int i = 0; i < 32; i++) e[i] = scalar[i];
    e[0] &= 248;
    e[31] &= 127;
    e[31] |= 64;
}

fn void x25519_scalarmult(char* out_bytes, char* scalar, char* u_bytes) {
    char[32] e;
    clamp_scalar(&e[0], scalar);

    Fe x1;
    Fe x2;
    Fe z2;
    Fe x3;
    Fe z3;
    Fe tmp0;
    Fe tmp1;

    fe25519::fe_frombytes(&x1, u_bytes);
    fe25519::fe_1(&x2);
    fe25519::fe_0(&z2);
    fe25519::fe_copy(&x3, &x1);
    fe25519::fe_1(&z3);

    uint swap = 0;
    for (int pos = 254; pos >= 0; pos--) {
        uint b = ((uint)e[(usz)(pos >> 3)] >> (uint)(pos & 7)) & 1;
        swap ^= b;
        fe25519::fe_cswap(&x2, &x3, swap);
        fe25519::fe_cswap(&z2, &z3, swap);
        swap = b;

        fe25519::fe_sub(&tmp0, &x3, &z3);
        fe25519::fe_sub(&tmp1, &x2, &z2);
        fe25519::fe_add(&x2, &x2, &z2);
        fe25519::fe_add(&z2, &x3, &z3);
        fe25519::fe_mul(&z3, &tmp0, &x2);
        fe25519::fe_mul(&z2, &z2, &tmp1);
        fe25519::fe_sq(&tmp0, &tmp1);
        fe25519::fe_sq(&tmp1, &x2);
        fe25519::fe_add(&x3, &z3, &z2);
        fe25519::fe_sub(&z2, &z3, &z2);
        fe25519::fe_mul(&x2, &tmp1, &tmp0);
        fe25519::fe_sub(&tmp1, &tmp1, &tmp0);
        fe25519::fe_sq(&z2, &z2);
        fe25519::fe_mul121666(&z3, &tmp1);
        fe25519::fe_sq(&x3, &x3);
        fe25519::fe_add(&tmp0, &tmp0, &z3);
        fe25519::fe_mul(&z3, &x1, &z2);
        fe25519::fe_mul(&z2, &tmp1, &tmp0);
    }

    fe25519::fe_cswap(&x2, &x3, swap);
    fe25519::fe_cswap(&z2, &z3, swap);

    fe25519::fe_invert(&z2, &z2);
    fe25519::fe_mul(&x2, &x2, &z2);
    fe25519::fe_tobytes(out_bytes, &x2);
}

fn void x25519_base(char* pub_out, char* priv_scalar) {
    char[32] base;
    base[0] = 9;
    for (int i = 1; i < 32; i++) base[i] = 0;
    x25519_scalarmult(pub_out, priv_scalar, &base[0]);
}

fn bool is_all_zero(char* p) {
    char acc = 0;
    for (int i = 0; i < 32; i++) acc |= p[i];
    return acc == 0;
}
