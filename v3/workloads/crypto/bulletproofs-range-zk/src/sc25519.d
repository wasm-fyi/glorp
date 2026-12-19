module sc25519;

@nogc nothrow:

/// Scalar mod l = 2^252 + 27742317777372353535851937790883648493 (8 x u32 LE limbs).
struct Scalar {
    uint[8] w;
}

enum uint[8] SC_L = [
    0x5cf5d3edu, 0x5812631au, 0xa2f79cd6u, 0x14def9deu,
    0x00000000u, 0x00000000u, 0x00000000u, 0x10000000u
];

enum uint[8] SC_R1 = [
    0x8d98951du, 0xd6ec3174u, 0x737dcf70u, 0xc6ef5bf4u,
    0xfffffffeu, 0xffffffffu, 0xffffffffu, 0x0fffffffu
];

enum uint[8] SC_R2 = [
    0x449c0f01u, 0xa40611e3u, 0x68859347u, 0xd00e1ba7u,
    0x17f5be65u, 0xceec73d2u, 0x7c309a3du, 0x0399411bu
];

enum uint SC_L_INV = 0x12547e1bu;

Scalar scZero() {
    Scalar r;
    r.w[] = 0;
    return r;
}

Scalar scOne() {
    Scalar r;
    r.w[] = 0;
    r.w[0] = 1;
    return r;
}

Scalar scFromU64(ulong v) {
    Scalar r;
    r.w[] = 0;
    r.w[0] = cast(uint)(v & 0xFFFF_FFFFu);
    r.w[1] = cast(uint)(v >> 32);
    return r;
}

bool scGeL(const uint[9] a) {
    if (a[8] != 0) return true;
    for (int i = 7; i >= 0; i--) {
        if (a[i] > SC_L[i]) return true;
        if (a[i] < SC_L[i]) return false;
    }
    return true;
}

Scalar scSubL9(const uint[9] a) {
    uint[9] tmp = a;
    if (scGeL(tmp)) {
        ulong borrow = 0;
        foreach (i; 0 .. 8) {
            ulong ai = tmp[i];
            ulong bi = cast(ulong)SC_L[i] + borrow;
            if (ai >= bi) {
                tmp[i] = cast(uint)(ai - bi);
                borrow = 0;
            } else {
                tmp[i] = cast(uint)((ai + (1UL << 32)) - bi);
                borrow = 1;
            }
        }
    }
    Scalar outS;
    foreach (i; 0 .. 8) outS.w[i] = tmp[i];
    return outS;
}

Scalar scAdd(const Scalar a, const Scalar b) {
    uint[9] sum;
    ulong carry = 0;
    foreach (i; 0 .. 8) {
        ulong s = cast(ulong)a.w[i] + cast(ulong)b.w[i] + carry;
        sum[i] = cast(uint)s;
        carry = s >> 32;
    }
    sum[8] = cast(uint)carry;
    return scSubL9(sum);
}

Scalar scSub(const Scalar a, const Scalar b) {
    uint[9] diff;
    ulong borrow = 0;
    bool neg = false;
    for (int i = 7; i >= 0; i--) {
        if (a.w[i] < b.w[i]) { neg = true; break; }
        if (a.w[i] > b.w[i]) { break; }
    }
    uint[9] a_adj;
    a_adj[8] = 0;
    if (neg) {
        ulong carry = 0;
        foreach (i; 0 .. 8) {
            ulong s = cast(ulong)a.w[i] + cast(ulong)SC_L[i] + carry;
            a_adj[i] = cast(uint)s;
            carry = s >> 32;
        }
        a_adj[8] = cast(uint)carry;
    } else {
        foreach (i; 0 .. 8) a_adj[i] = a.w[i];
    }
    foreach (i; 0 .. 8) {
        ulong ai = a_adj[i];
        ulong bi = cast(ulong)b.w[i] + borrow;
        if (ai >= bi) {
            diff[i] = cast(uint)(ai - bi);
            borrow = 0;
        } else {
            diff[i] = cast(uint)((ai + (1UL << 32)) - bi);
            borrow = 1;
        }
    }
    diff[8] = cast(uint)(a_adj[8] - borrow);
    return scSubL9(diff);
}

Scalar scNeg(const Scalar a) {
    bool isZ = true;
    foreach (i; 0 .. 8) if (a.w[i] != 0) isZ = false;
    if (isZ) return scZero();
    return scSub(Scalar(SC_L), a);
}

/// Montgomery REDC on 512-bit product T -> T * 2^-256 mod l
Scalar scMontRedc(const ref uint[17] T_in) {
    uint[17] t = T_in;
    foreach (i; 0 .. 8) {
        uint m = t[i] * SC_L_INV;
        ulong carry = 0;
        foreach (j; 0 .. 8) {
            ulong prod = cast(ulong)m * cast(ulong)SC_L[j] + cast(ulong)t[i + j] + carry;
            t[i + j] = cast(uint)prod;
            carry = prod >> 32;
        }
        size_t k = i + 8;
        while (carry != 0 && k < 17) {
            ulong s = cast(ulong)t[k] + carry;
            t[k] = cast(uint)s;
            carry = s >> 32;
            k++;
        }
    }
    uint[9] res;
    foreach (i; 0 .. 9) res[i] = t[8 + i];
    return scSubL9(res);
}

Scalar scMontMul(const Scalar a, const Scalar b) {
    uint[17] t;
    t[] = 0;
    foreach (i; 0 .. 8) {
        ulong carry = 0;
        ulong ai = a.w[i];
        foreach (j; 0 .. 8) {
            ulong p = ai * cast(ulong)b.w[j] + cast(ulong)t[i + j] + carry;
            t[i + j] = cast(uint)p;
            carry = p >> 32;
        }
        t[i + 8] = cast(uint)carry;
    }
    return scMontRedc(t);
}

Scalar scMul(const Scalar a, const Scalar b) {
    Scalar am = scMontMul(a, Scalar(SC_R2));
    return scMontMul(am, b);
}

Scalar scSq(const Scalar a) {
    return scMul(a, a);
}

/// Reduces 64-byte wide little-endian hash modulo l
Scalar scFromWide64(const(ubyte)* h) {
    Scalar lo, hi;
    foreach (i; 0 .. 8) {
        size_t o0 = i * 4;
        size_t o1 = 32 + i * 4;
        lo.w[i] = cast(uint)h[o0] | (cast(uint)h[o0 + 1] << 8) | (cast(uint)h[o0 + 2] << 16) | (cast(uint)h[o0 + 3] << 24);
        hi.w[i] = cast(uint)h[o1] | (cast(uint)h[o1 + 1] << 8) | (cast(uint)h[o1 + 2] << 16) | (cast(uint)h[o1 + 3] << 24);
    }
    Scalar loMod = scMontMul(lo, Scalar(SC_R1));
    Scalar hiMod = scMontMul(hi, Scalar(SC_R2));
    return scAdd(loMod, hiMod);
}

void scToBytes(const Scalar a, ubyte* out32) {
    foreach (i; 0 .. 8) {
        uint v = a.w[i];
        out32[i * 4 + 0] = cast(ubyte)(v);
        out32[i * 4 + 1] = cast(ubyte)(v >> 8);
        out32[i * 4 + 2] = cast(ubyte)(v >> 16);
        out32[i * 4 + 3] = cast(ubyte)(v >> 24);
    }
}

Scalar scFromBytes32(const(ubyte)* in32) {
    uint[9] tmp;
    tmp[8] = 0;
    foreach (i; 0 .. 8) {
        size_t o = i * 4;
        tmp[i] = cast(uint)in32[o] | (cast(uint)in32[o + 1] << 8) | (cast(uint)in32[o + 2] << 16) | (cast(uint)in32[o + 3] << 24);
    }
    return scSubL9(tmp);
}

Scalar scInv(const Scalar a) {
    // a^(l - 2) mod l using Montgomery domain
    Scalar expM2 = scSub(Scalar(SC_L), scFromU64(2));
    Scalar base = scMontMul(a, Scalar(SC_R2));
    Scalar acc = Scalar(SC_R1);
    for (int bit = 252; bit >= 0; bit--) {
        acc = scMontMul(acc, acc);
        if (((expM2.w[bit >> 5] >> (bit & 31)) & 1u) != 0) {
            acc = scMontMul(acc, base);
        }
    }
    return scMontMul(acc, scOne());
}

void scBatchInv(Scalar* elems, size_t n) {
    if (n == 0) return;
    Scalar[64] prefix;
    prefix[0] = elems[0];
    for (size_t i = 1; i < n; i++) {
        prefix[i] = scMul(prefix[i - 1], elems[i]);
    }
    Scalar invAll = scInv(prefix[n - 1]);
    for (size_t k = n - 1; k > 0; k--) {
        Scalar orig = elems[k];
        elems[k] = scMul(invAll, prefix[k - 1]);
        invAll = scMul(invAll, orig);
    }
    elems[0] = invAll;
}

bool scEq(const Scalar a, const Scalar b) {
    foreach (i; 0 .. 8) {
        if (a.w[i] != b.w[i]) return false;
    }
    return true;
}

bool scIsZero(const Scalar a) {
    foreach (i; 0 .. 8) {
        if (a.w[i] != 0) return false;
    }
    return true;
}
