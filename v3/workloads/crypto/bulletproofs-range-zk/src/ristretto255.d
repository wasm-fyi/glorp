module ristretto255;

import fe25519;
import sc25519;

@nogc nothrow:

extern (C) @nogc nothrow {
    struct blake3_chunk_state {
        uint[8] cv;
        ulong chunk_counter;
        ubyte[64] buf;
        ubyte buf_len;
        ubyte blocks_compressed;
        ubyte flags;
    }

    struct blake3_hasher {
        uint[8] key;
        blake3_chunk_state chunk;
        ubyte cv_stack_len;
        ubyte[(54 + 1) * 32] cv_stack;
    }

    void blake3_hasher_init(blake3_hasher* self);
    void blake3_hasher_update(blake3_hasher* self, const(void)* input, size_t input_len);
    void blake3_hasher_finalize(const(blake3_hasher)* self, ubyte* out_ptr, size_t out_len);

    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
}

/// Extended twisted Edwards point (X : Y : Z : T), X*Y == Z*T, -X^2 + Y^2 == Z^2 + d*T^2
struct R255Point {
    Fe X;
    Fe Y;
    Fe Z;
    Fe T;
}

struct R255Consts {
    bool ready;
    Fe d;
    Fe d2;
    Fe sqrtM1;
    Fe invSqrtAMD;
    Fe sqrtADM1;
    Fe oneMinusDSq;
    Fe dMinusOneSq;
}

__gshared R255Consts g_r255;

void r255InitConsts() {
    if (g_r255.ready) return;

    // d = -121665 / 121666 mod p
    Fe num = feNeg(feFromSmall(121665));
    Fe den = feFromSmall(121666);
    Fe d = feMul(num, feInv(den));
    g_r255.d = d;
    g_r255.d2 = feAdd(d, d);

    // sqrt(-1) = 2^((p - 1) / 4) mod p; p - 1 = 2^255 - 20 => (p - 1) / 4 = 2^253 - 5
    // Note: 2^((p - 5) / 8)^2 * 2? Let's compute 2^((p - 1) / 4) via feSqN(fePow22523(2), 1) * 2!
    // Wait: (p - 5)/8 * 2 + 1 = (p - 5)/4 + 1 = (p - 1)/4! Exact!
    Fe two = feFromSmall(2);
    Fe t = fePow22523(two);
    g_r255.sqrtM1 = feMul(feSq(t), two);

    // amd = -1 - d
    Fe one = feOne();
    Fe amd = feSub(feNeg(one), d);
    Fe invSqrtAMD;
    r255SqrtRatioM1(one, amd, invSqrtAMD);
    g_r255.invSqrtAMD = invSqrtAMD;
    g_r255.sqrtADM1 = feMul(amd, invSqrtAMD);

    Fe dSq = feSq(d);
    g_r255.oneMinusDSq = feSub(one, dSq);
    g_r255.dMinusOneSq = feSq(feSub(d, one));
    g_r255.ready = true;
}

bool r255SqrtRatioM1(const Fe u, const Fe v, out Fe r_out) {
    Fe v2 = feSq(v);
    Fe v3 = feMul(v2, v);
    Fe v4 = feSq(v2);
    Fe v7 = feMul(v3, v4);
    Fe uv7 = feMul(u, v7);
    Fe r = feMul(feMul(u, v3), fePow22523(uv7));

    Fe check = feMul(v, feSq(r));
    if (feEq(check, u)) {
        r_out = r;
        return true;
    }
    Fe negU = feNeg(u);
    if (feEq(check, negU)) {
        r_out = feMul(r, g_r255.sqrtM1);
        return true;
    }
    Fe negUSqrtM1 = feMul(negU, g_r255.sqrtM1);
    if (feEq(check, negUSqrtM1)) {
        r_out = feMul(r, g_r255.sqrtM1);
        return false;
    }
    r_out = r;
    return false;
}

R255Point r255Identity() {
    R255Point p;
    p.X = feZero();
    p.Y = feOne();
    p.Z = feOne();
    p.T = feZero();
    return p;
}

R255Point r255Neg(const R255Point p) {
    R255Point r;
    r.X = feNeg(p.X);
    r.Y = p.Y;
    r.Z = p.Z;
    r.T = feNeg(p.T);
    return r;
}

R255Point r255Dbl(const R255Point p) {
    Fe a = feSq(p.X);
    Fe b = feSq(p.Y);
    Fe z2 = feSq(p.Z);
    Fe c = feAdd(z2, z2);
    Fe d = feNeg(a);
    Fe xy = feAdd(p.X, p.Y);
    Fe e = feSub(feSub(feSq(xy), a), b);
    Fe g = feAdd(d, b);
    Fe f = feSub(g, c);
    Fe h = feSub(d, b);

    R255Point r;
    r.X = feMul(e, f);
    r.Y = feMul(g, h);
    r.T = feMul(e, h);
    r.Z = feMul(f, g);
    return r;
}

R255Point r255Add(const R255Point p, const R255Point q) {
    Fe a = feMul(feSub(p.Y, p.X), feSub(q.Y, q.X));
    Fe b = feMul(feAdd(p.Y, p.X), feAdd(q.Y, q.X));
    Fe c = feMul(feMul(p.T, q.T), g_r255.d2);
    Fe zz = feMul(p.Z, q.Z);
    Fe d = feAdd(zz, zz);
    Fe e = feSub(b, a);
    Fe f = feSub(d, c);
    Fe g = feAdd(d, c);
    Fe h = feAdd(b, a);

    R255Point r;
    r.X = feMul(e, f);
    r.Y = feMul(g, h);
    r.T = feMul(e, h);
    r.Z = feMul(f, g);
    return r;
}

R255Point r255Sub(const R255Point p, const R255Point q) {
    return r255Add(p, r255Neg(q));
}

/// Scalar multiplication using 4-bit fixed window
R255Point r255Mul(const R255Point p, const Scalar s) {
    R255Point[16] tbl;
    tbl[0] = r255Identity();
    tbl[1] = p;
    for (int i = 2; i < 16; i++) {
        tbl[i] = r255Add(tbl[i - 1], p);
    }

    R255Point acc = r255Identity();
    bool started = false;
    for (int widx = 7; widx >= 0; widx--) {
        uint word = s.w[widx];
        for (int nib = 7; nib >= 0; nib--) {
            uint d = (word >> (nib * 4)) & 0xFu;
            if (started) {
                acc = r255Dbl(r255Dbl(r255Dbl(r255Dbl(acc))));
            }
            if (d != 0) {
                if (!started) {
                    acc = tbl[d];
                    started = true;
                } else {
                    acc = r255Add(acc, tbl[d]);
                }
            }
        }
    }
    return acc;
}

/// Pippenger / 4-bit bucket Multi-Scalar Multiplication in memory64
R255Point r255Msm(const R255Point* pts, const Scalar* scalars, size_t count) {
    R255Point[16] buckets;
    R255Point total = r255Identity();

    for (int win = 63; win >= 0; win--) {
        if (win < 63) {
            total = r255Dbl(r255Dbl(r255Dbl(r255Dbl(total))));
        }
        foreach (b; 0 .. 16) buckets[b] = r255Identity();

        size_t widx = cast(size_t)(win >> 3);
        uint shift = cast(uint)((win & 7) * 4);
        for (size_t i = 0; i < count; i++) {
            uint digit = (scalars[i].w[widx] >> shift) & 0xFu;
            if (digit != 0) {
                buckets[digit] = r255Add(buckets[digit], pts[i]);
            }
        }

        R255Point running = r255Identity();
        R255Point sum = r255Identity();
        for (int b = 15; b >= 1; b--) {
            running = r255Add(running, buckets[b]);
            sum = r255Add(sum, running);
        }
        total = r255Add(total, sum);
    }
    return total;
}

void r255Encode(const R255Point p, ubyte* out32) {
    Fe u1 = feMul(feAdd(p.Z, p.Y), feSub(p.Z, p.Y));
    Fe u2 = feMul(p.X, p.Y);
    Fe invSqrt;
    r255SqrtRatioM1(feOne(), feMul(u1, feSq(u2)), invSqrt);

    Fe den1 = feMul(invSqrt, u1);
    Fe den2 = feMul(invSqrt, u2);
    Fe zInv = feMul(feMul(den1, den2), p.T);

    Fe ix = feMul(p.X, g_r255.sqrtM1);
    Fe iy = feMul(p.Y, g_r255.sqrtM1);
    Fe enchanted = feMul(den1, g_r255.invSqrtAMD);

    bool rotate = feIsNeg(feMul(p.T, zInv));
    Fe x = rotate ? iy : p.X;
    Fe y = rotate ? ix : p.Y;
    Fe denInv = rotate ? enchanted : den2;

    if (feIsNeg(feMul(x, zInv))) {
        y = feNeg(y);
    }
    Fe s = feMul(feSub(p.Z, y), denInv);
    s = feAbs(s);
    feToBytes(s, out32);
}

bool r255Decode(const(ubyte)* in32, out R255Point p_out) {
    // Check canonical s < p and bit 255 == 0 and LSB == 0
    if ((in32[31] & 0x80) != 0) return false;
    Fe s = feFromBytes(in32);
    ubyte[32] canon;
    feToBytes(s, canon.ptr);
    foreach (i; 0 .. 32) {
        if (canon[i] != in32[i]) return false;
    }
    if (feIsNeg(s)) return false;

    Fe one = feOne();
    Fe ss = feSq(s);
    Fe u1 = feSub(one, ss);
    Fe u2 = feAdd(one, ss);
    Fe u2Sq = feSq(u2);
    Fe v = feSub(feNeg(feMul(g_r255.d, feSq(u1))), u2Sq);

    Fe invSqrt;
    if (!r255SqrtRatioM1(one, feMul(v, u2Sq), invSqrt)) {
        return false;
    }
    Fe denX = feMul(invSqrt, u2);
    Fe denY = feMul(feMul(invSqrt, denX), v);

    Fe x = feMul(feAdd(s, s), denX);
    x = feAbs(x);
    Fe y = feMul(u1, denY);
    Fe t = feMul(x, y);
    if (feIsNeg(t) || feIsZero(y)) return false;

    p_out.X = x;
    p_out.Y = y;
    p_out.Z = one;
    p_out.T = t;
    return true;
}

R255Point r255MapElligator(const Fe t) {
    Fe one = feOne();
    Fe r = feMul(g_r255.sqrtM1, feSq(t));
    Fe u = feMul(feAdd(r, one), g_r255.oneMinusDSq);
    Fe c = feNeg(one);
    Fe v = feMul(feSub(c, feMul(r, g_r255.d)), feAdd(r, g_r255.d));

    Fe s;
    bool wasSq = r255SqrtRatioM1(u, v, s);
    Fe sPrime = feNeg(feAbs(feMul(s, t)));
    if (!wasSq) {
        s = sPrime;
        c = r;
    }

    Fe N = feSub(feMul(feMul(c, feSub(r, one)), g_r255.dMinusOneSq), v);
    Fe w0 = feMul(feAdd(s, s), v);
    Fe w1 = feMul(N, g_r255.sqrtADM1);
    Fe ss = feSq(s);
    Fe w2 = feSub(one, ss);
    Fe w3 = feAdd(one, ss);

    R255Point p;
    p.X = feMul(w0, w3);
    p.Y = feMul(w2, w1);
    p.Z = feMul(w1, w3);
    p.T = feMul(w0, w2);
    return p;
}

R255Point r255FromUniformBytes(const(ubyte)* bytes64) {
    ubyte[32] lo, hi;
    foreach (i; 0 .. 32) {
        lo[i] = bytes64[i];
        hi[i] = bytes64[32 + i];
    }
    lo[31] &= 0x7F;
    hi[31] &= 0x7F;
    R255Point p0 = r255MapElligator(feFromBytes(lo.ptr));
    R255Point p1 = r255MapElligator(feFromBytes(hi.ptr));
    return r255Add(p0, p1);
}

bool r255IsIdentity(const R255Point p) {
    ubyte[32] enc;
    r255Encode(p, enc.ptr);
    ubyte acc = 0;
    foreach (i; 0 .. 32) acc |= enc[i];
    return acc == 0;
}

/// BLAKE3-based Fiat-Shamir Merlin-style Transcript
struct Transcript {
    @nogc nothrow:
    blake3_hasher hasher;

    void initLabel(const(char)* label, size_t len) {
        blake3_hasher_init(&hasher);
        blake3_hasher_update(&hasher, label, len);
    }

    void appendBytes(const(char)* tag, size_t tagLen, const(ubyte)* data, size_t dataLen) {
        ubyte[4] lbuf;
        lbuf[0] = cast(ubyte)(dataLen);
        lbuf[1] = cast(ubyte)(dataLen >> 8);
        lbuf[2] = cast(ubyte)(dataLen >> 16);
        lbuf[3] = cast(ubyte)(dataLen >> 24);
        blake3_hasher_update(&hasher, tag, tagLen);
        blake3_hasher_update(&hasher, lbuf.ptr, 4);
        blake3_hasher_update(&hasher, data, dataLen);
    }

    void appendPoint(const(char)* tag, size_t tagLen, const R255Point pt) {
        ubyte[32] enc;
        r255Encode(pt, enc.ptr);
        appendBytes(tag, tagLen, enc.ptr, 32);
    }

    void appendScalar(const(char)* tag, size_t tagLen, const Scalar s) {
        ubyte[32] b;
        scToBytes(s, b.ptr);
        appendBytes(tag, tagLen, b.ptr, 32);
    }

    Scalar challengeScalar(const(char)* tag, size_t tagLen) {
        blake3_hasher_update(&hasher, tag, tagLen);
        // Domain-separate challenge squeeze and chain state forward
        blake3_hasher copy = hasher;
        ubyte[64] wide;
        blake3_hasher_finalize(&copy, wide.ptr, 64);
        blake3_hasher_update(&hasher, wide.ptr, 32);
        return scFromWide64(wide.ptr);
    }
}
