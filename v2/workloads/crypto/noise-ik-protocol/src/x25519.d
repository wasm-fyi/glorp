module x25519;

extern(C) @nogc nothrow:

// Curve25519 X25519 scalar multiplication over GF(2^255 - 19) using 16x 16-bit limbs (TweetNaCl style).
private alias gf = long[16];

private static immutable gf GF_121665 = [
    0xDB41, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
];

private void car25519(ref gf o) {
    long c;
    for (int i = 0; i < 16; i++) {
        o[i] += 1L << 16;
        c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c << 16;
    }
}

private void sel25519(ref gf p, ref gf q, int b) {
    long t;
    long c = ~cast(long)(b - 1);
    for (int i = 0; i < 16; i++) {
        t = c & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

private void pack25519(ubyte* o, const ref gf n) {
    gf t, m;
    for (int i = 0; i < 16; i++) t[i] = n[i];
    car25519(t);
    car25519(t);
    car25519(t);
    for (int j = 0; j < 2; j++) {
        m[0] = t[0] - 0xffed;
        for (int i = 1; i < 15; i++) {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        int b = cast(int)((m[15] >> 16) & 1);
        m[14] &= 0xffff;
        sel25519(t, m, 1 - b);
    }
    for (int i = 0; i < 16; i++) {
        o[2 * i] = cast(ubyte)(t[i] & 0xff);
        o[2 * i + 1] = cast(ubyte)(t[i] >> 8);
    }
}

private void unpack25519(ref gf o, const ubyte* n) {
    for (int i = 0; i < 16; i++) {
        o[i] = cast(long)n[2 * i] + (cast(long)n[2 * i + 1] << 8);
    }
    o[15] &= 0x7fff;
}

private void fadd(ref gf o, const ref gf a, const ref gf b) {
    for (int i = 0; i < 16; i++) o[i] = a[i] + b[i];
}

private void fsub(ref gf o, const ref gf a, const ref gf b) {
    for (int i = 0; i < 16; i++) o[i] = a[i] - b[i];
}

private void fmul(ref gf o, const ref gf a, const ref gf b) {
    long[31] t;
    for (int i = 0; i < 31; i++) t[i] = 0;
    for (int i = 0; i < 16; i++) {
        for (int j = 0; j < 16; j++) {
            t[i + j] += a[i] * b[j];
        }
    }
    for (int i = 0; i < 15; i++) t[i] += 38 * t[i + 16];
    for (int i = 0; i < 16; i++) o[i] = t[i];
    car25519(o);
    car25519(o);
}

private void fsqr(ref gf o, const ref gf a) {
    fmul(o, a, a);
}

private void inv25519(ref gf o, const ref gf i) {
    gf c;
    for (int a = 0; a < 16; a++) c[a] = i[a];
    for (int a = 253; a >= 0; a--) {
        fsqr(c, c);
        if (a != 2 && a != 4) fmul(c, c, i);
    }
    for (int a = 0; a < 16; a++) o[a] = c[a];
}

void x25519Scalarmult(ubyte* q, const ubyte* n, const ubyte* p) {
    ubyte[32] z;
    gf x;
    gf a, b, c, d, e, f;

    for (int i = 0; i < 31; i++) z[i] = n[i];
    z[31] = cast(ubyte)((n[31] & 127) | 64);
    z[0] &= 248;

    unpack25519(x, p);
    for (int i = 0; i < 16; i++) {
        b[i] = x[i];
        d[i] = 0;
        a[i] = 0;
        c[i] = 0;
    }
    a[0] = 1;
    d[0] = 1;

    for (int i = 254; i >= 0; i--) {
        int r = (z[i >> 3] >> (i & 7)) & 1;
        sel25519(a, b, r);
        sel25519(c, d, r);
        fadd(e, a, c);
        fsub(a, a, c);
        fadd(c, b, d);
        fsub(b, b, d);
        fsqr(d, e);
        fsqr(f, a);
        fmul(a, c, a);
        fmul(c, b, e);
        fadd(e, a, c);
        fsub(a, a, c);
        fsqr(b, a);
        fsub(c, d, f);
        fmul(a, c, GF_121665);
        fadd(a, a, d);
        fmul(c, c, a);
        fmul(a, d, f);
        fmul(d, b, x);
        fsqr(b, e);
        sel25519(a, b, r);
        sel25519(c, d, r);
    }

    inv25519(c, c);
    fmul(a, a, c);
    pack25519(q, a);
}

void x25519Base(ubyte* q, const ubyte* n) {
    ubyte[32] base;
    base[0] = 9;
    for (int i = 1; i < 32; i++) base[i] = 0;
    x25519Scalarmult(q, n, base.ptr);
}
