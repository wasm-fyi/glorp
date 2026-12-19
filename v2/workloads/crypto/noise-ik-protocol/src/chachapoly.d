module chachapoly;

extern(C) @nogc nothrow:

// RFC 8439 ChaCha20-Poly1305 AEAD

private uint rotl32(uint x, uint n) {
    return (x << n) | (x >> (32 - n));
}

private uint loadLe32(const ubyte* p) {
    return cast(uint)p[0] | (cast(uint)p[1] << 8) |
           (cast(uint)p[2] << 16) | (cast(uint)p[3] << 24);
}

private void storeLe32(ubyte* p, uint v) {
    p[0] = cast(ubyte)v;
    p[1] = cast(ubyte)(v >> 8);
    p[2] = cast(ubyte)(v >> 16);
    p[3] = cast(ubyte)(v >> 24);
}

private void storeLe64(ubyte* p, ulong v) {
    for (int i = 0; i < 8; i++) {
        p[i] = cast(ubyte)(v >> (i * 8));
    }
}

void chacha20Block(const ubyte* key32, uint counter, const ubyte* nonce12, ubyte* out64) {
    uint[16] st;
    uint[16] x;

    st[0] = 0x61707865u;
    st[1] = 0x3320646eu;
    st[2] = 0x79622d32u;
    st[3] = 0x6b206574u;
    for (size_t i = 0; i < 8; i++) {
        st[4 + i] = loadLe32(key32 + i * 4);
    }
    st[12] = counter;
    st[13] = loadLe32(nonce12 + 0);
    st[14] = loadLe32(nonce12 + 4);
    st[15] = loadLe32(nonce12 + 8);

    for (size_t i = 0; i < 16; i++) x[i] = st[i];

    void qr(size_t a, size_t b, size_t c, size_t d) {
        x[a] += x[b]; x[d] = rotl32(x[d] ^ x[a], 16);
        x[c] += x[d]; x[b] = rotl32(x[b] ^ x[c], 12);
        x[a] += x[b]; x[d] = rotl32(x[d] ^ x[a], 8);
        x[c] += x[d]; x[b] = rotl32(x[b] ^ x[c], 7);
    }

    for (int r = 0; r < 10; r++) {
        qr(0, 4, 8,  12);
        qr(1, 5, 9,  13);
        qr(2, 6, 10, 14);
        qr(3, 7, 11, 15);
        qr(0, 5, 10, 15);
        qr(1, 6, 11, 12);
        qr(2, 7, 8,  13);
        qr(3, 4, 9,  14);
    }

    for (size_t i = 0; i < 16; i++) {
        storeLe32(out64 + i * 4, x[i] + st[i]);
    }
}

void chacha20Xor(
    const ubyte* key32,
    uint initCounter,
    const ubyte* nonce12,
    const ubyte* src,
    ubyte* dst,
    size_t len
) {
    ubyte[64] block;
    uint counter = initCounter;
    size_t off = 0;
    while (off < len) {
        chacha20Block(key32, counter, nonce12, block.ptr);
        counter++;
        size_t take = len - off;
        if (take > 64) take = 64;
        for (size_t i = 0; i < take; i++) {
            dst[off + i] = cast(ubyte)(src[off + i] ^ block[i]);
        }
        off += take;
    }
}

struct Poly1305 {
    ulong[5] r;
    ulong[5] h;
    uint[4] pad;
    ubyte[16] buf;
    size_t leftover;
}

void poly1305Init(Poly1305* st, const ubyte* key32) {
    ubyte[16] rk;
    for (int i = 0; i < 16; i++) rk[i] = key32[i];
    rk[3] &= 15;
    rk[7] &= 15;
    rk[11] &= 15;
    rk[15] &= 15;
    rk[4] &= 252;
    rk[8] &= 252;
    rk[12] &= 252;

    st.r[0] = (loadLe32(rk.ptr + 0)) & 0x3ffffff;
    st.r[1] = (loadLe32(rk.ptr + 3) >> 2) & 0x3ffffff;
    st.r[2] = (loadLe32(rk.ptr + 6) >> 4) & 0x3ffffff;
    st.r[3] = (loadLe32(rk.ptr + 9) >> 6) & 0x3ffffff;
    st.r[4] = (loadLe32(rk.ptr + 12) >> 8) & 0x3ffffff;

    for (int i = 0; i < 5; i++) st.h[i] = 0;
    for (int i = 0; i < 4; i++) st.pad[i] = loadLe32(key32 + 16 + i * 4);
    st.leftover = 0;
}

private void poly1305Blocks(Poly1305* st, const(ubyte)* m, size_t bytes, uint hibit) {
    ulong r0 = st.r[0], r1 = st.r[1], r2 = st.r[2], r3 = st.r[3], r4 = st.r[4];
    ulong s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
    ulong h0 = st.h[0], h1 = st.h[1], h2 = st.h[2], h3 = st.h[3], h4 = st.h[4];

    while (bytes >= 16) {
        h0 += (loadLe32(m + 0)) & 0x3ffffff;
        h1 += (loadLe32(m + 3) >> 2) & 0x3ffffff;
        h2 += (loadLe32(m + 6) >> 4) & 0x3ffffff;
        h3 += (loadLe32(m + 9) >> 6) & 0x3ffffff;
        h4 += (loadLe32(m + 12) >> 8) | (cast(ulong)hibit << 24);

        ulong d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1;
        ulong d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2;
        ulong d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3;
        ulong d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4;
        ulong d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0;

        ulong c = d0 >> 26; h0 = d0 & 0x3ffffff;
        d1 += c; c = d1 >> 26; h1 = d1 & 0x3ffffff;
        d2 += c; c = d2 >> 26; h2 = d2 & 0x3ffffff;
        d3 += c; c = d3 >> 26; h3 = d3 & 0x3ffffff;
        d4 += c; c = d4 >> 26; h4 = d4 & 0x3ffffff;
        h0 += c * 5; c = h0 >> 26; h0 &= 0x3ffffff;
        h1 += c;

        m += 16;
        bytes -= 16;
    }

    st.h[0] = h0; st.h[1] = h1; st.h[2] = h2; st.h[3] = h3; st.h[4] = h4;
}

void poly1305Update(Poly1305* st, const(ubyte)* m, size_t bytes) {
    if (st.leftover > 0) {
        size_t want = 16 - st.leftover;
        if (want > bytes) want = bytes;
        for (size_t i = 0; i < want; i++) st.buf[st.leftover + i] = m[i];
        bytes -= want;
        m += want;
        st.leftover += want;
        if (st.leftover < 16) return;
        poly1305Blocks(st, st.buf.ptr, 16, 1);
        st.leftover = 0;
    }
    if (bytes >= 16) {
        size_t want = bytes & ~cast(size_t)15;
        poly1305Blocks(st, m, want, 1);
        m += want;
        bytes -= want;
    }
    if (bytes > 0) {
        for (size_t i = 0; i < bytes; i++) st.buf[i] = m[i];
        st.leftover = bytes;
    }
}

void poly1305Final(Poly1305* st, ubyte* mac16) {
    if (st.leftover > 0) {
        size_t i = st.leftover;
        st.buf[i++] = 1;
        while (i < 16) st.buf[i++] = 0;
        poly1305Blocks(st, st.buf.ptr, 16, 0);
    }

    ulong h0 = st.h[0], h1 = st.h[1], h2 = st.h[2], h3 = st.h[3], h4 = st.h[4];
    ulong c = h1 >> 26; h1 &= 0x3ffffff;
    h2 += c; c = h2 >> 26; h2 &= 0x3ffffff;
    h3 += c; c = h3 >> 26; h3 &= 0x3ffffff;
    h4 += c; c = h4 >> 26; h4 &= 0x3ffffff;
    h0 += c * 5; c = h0 >> 26; h0 &= 0x3ffffff;
    h1 += c;

    ulong g0 = h0 + 5; c = g0 >> 26; g0 &= 0x3ffffff;
    ulong g1 = h1 + c; c = g1 >> 26; g1 &= 0x3ffffff;
    ulong g2 = h2 + c; c = g2 >> 26; g2 &= 0x3ffffff;
    ulong g3 = h3 + c; c = g3 >> 26; g3 &= 0x3ffffff;
    ulong g4 = h4 + c - (1UL << 26);

    ulong mask = (g4 >> 63) - 1;
    g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask;
    mask = ~mask;
    h0 = (h0 & mask) | g0;
    h1 = (h1 & mask) | g1;
    h2 = (h2 & mask) | g2;
    h3 = (h3 & mask) | g3;
    h4 = (h4 & mask) | g4;

    h0 = (h0 | (h1 << 26)) & 0xffffffffu;
    h1 = ((h1 >> 6) | (h2 << 20)) & 0xffffffffu;
    h2 = ((h2 >> 12) | (h3 << 14)) & 0xffffffffu;
    h3 = ((h3 >> 18) | (h4 << 8)) & 0xffffffffu;

    ulong f;
    f = h0 + st.pad[0]; h0 = f & 0xffffffffu;
    f = h1 + st.pad[1] + (f >> 32); h1 = f & 0xffffffffu;
    f = h2 + st.pad[2] + (f >> 32); h2 = f & 0xffffffffu;
    f = h3 + st.pad[3] + (f >> 32); h3 = f & 0xffffffffu;

    storeLe32(mac16 + 0, cast(uint)h0);
    storeLe32(mac16 + 4, cast(uint)h1);
    storeLe32(mac16 + 8, cast(uint)h2);
    storeLe32(mac16 + 12, cast(uint)h3);
}

private void poly1305Pad16(Poly1305* st, size_t len) {
    size_t rem = len & 15;
    if (rem != 0) {
        ubyte[16] zeros;
        for (size_t i = 0; i < 16; i++) zeros[i] = 0;
        poly1305Update(st, zeros.ptr, 16 - rem);
    }
}

void aeadChaChaPolyEncrypt(
    const ubyte* key32,
    const ubyte* nonce12,
    const ubyte* ad, size_t adLen,
    const ubyte* pt, size_t ptLen,
    ubyte* ct,
    ubyte* tag16
) {
    ubyte[64] otk;
    chacha20Block(key32, 0, nonce12, otk.ptr);
    if (ptLen > 0) {
        chacha20Xor(key32, 1, nonce12, pt, ct, ptLen);
    }

    Poly1305 poly;
    poly1305Init(&poly, otk.ptr);
    if (adLen > 0) {
        poly1305Update(&poly, ad, adLen);
        poly1305Pad16(&poly, adLen);
    }
    if (ptLen > 0) {
        poly1305Update(&poly, ct, ptLen);
        poly1305Pad16(&poly, ptLen);
    }
    ubyte[16] lens;
    storeLe64(lens.ptr, cast(ulong)adLen);
    storeLe64(lens.ptr + 8, cast(ulong)ptLen);
    poly1305Update(&poly, lens.ptr, 16);
    poly1305Final(&poly, tag16);
}

bool aeadChaChaPolyDecrypt(
    const ubyte* key32,
    const ubyte* nonce12,
    const ubyte* ad, size_t adLen,
    const ubyte* ct, size_t ctLen,
    const ubyte* tag16,
    ubyte* pt
) {
    ubyte[64] otk;
    chacha20Block(key32, 0, nonce12, otk.ptr);

    Poly1305 poly;
    poly1305Init(&poly, otk.ptr);
    if (adLen > 0) {
        poly1305Update(&poly, ad, adLen);
        poly1305Pad16(&poly, adLen);
    }
    if (ctLen > 0) {
        poly1305Update(&poly, ct, ctLen);
        poly1305Pad16(&poly, ctLen);
    }
    ubyte[16] lens;
    storeLe64(lens.ptr, cast(ulong)adLen);
    storeLe64(lens.ptr + 8, cast(ulong)ctLen);
    poly1305Update(&poly, lens.ptr, 16);

    ubyte[16] computed;
    poly1305Final(&poly, computed.ptr);

    ubyte diff = 0;
    for (int i = 0; i < 16; i++) {
        diff |= cast(ubyte)(computed[i] ^ tag16[i]);
    }
    if (diff != 0) {
        return false;
    }

    if (ctLen > 0) {
        chacha20Xor(key32, 1, nonce12, ct, pt, ctLen);
    }
    return true;
}
