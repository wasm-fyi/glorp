module blake2b;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

pragma(inline, true)
ulong load64_le(const(ubyte)* p) {
    return cast(ulong)p[0]
        | (cast(ulong)p[1] << 8)
        | (cast(ulong)p[2] << 16)
        | (cast(ulong)p[3] << 24)
        | (cast(ulong)p[4] << 32)
        | (cast(ulong)p[5] << 40)
        | (cast(ulong)p[6] << 48)
        | (cast(ulong)p[7] << 56);
}

pragma(inline, true)
void store64_le(ubyte* p, ulong v) {
    p[0] = cast(ubyte)(v & 0xff);
    p[1] = cast(ubyte)((v >> 8) & 0xff);
    p[2] = cast(ubyte)((v >> 16) & 0xff);
    p[3] = cast(ubyte)((v >> 24) & 0xff);
    p[4] = cast(ubyte)((v >> 32) & 0xff);
    p[5] = cast(ubyte)((v >> 40) & 0xff);
    p[6] = cast(ubyte)((v >> 48) & 0xff);
    p[7] = cast(ubyte)((v >> 56) & 0xff);
}

pragma(inline, true)
void store32_le(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xff);
    p[1] = cast(ubyte)((v >> 8) & 0xff);
    p[2] = cast(ubyte)((v >> 16) & 0xff);
    p[3] = cast(ubyte)((v >> 24) & 0xff);
}

pragma(inline, true)
ulong rotr64(ulong x, uint n) {
    return (x >>> n) | (x << (64 - n));
}

immutable ulong[8] B2B_IV = [
    0x6a09e667f3bcc908UL, 0xbb67ae8584caa73bUL,
    0x3c6ef372fe94f82bUL, 0xa54ff53a5f1d36f1UL,
    0x510e527fade682d1UL, 0x9b05688c2b3e6c1fUL,
    0x1f83d9abfb41bd6bUL, 0x5be0cd19137e2179UL
];

immutable ubyte[16][12] B2B_SIGMA = [
    [ 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15],
    [14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3],
    [11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4],
    [ 7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8],
    [ 9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13],
    [ 2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9],
    [12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11],
    [13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10],
    [ 6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5],
    [10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0],
    [ 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15],
    [14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3]
];

struct Blake2bState {
    ulong[8] h;
    ulong[2] t;
    ulong[2] f;
    ubyte[128] buf;
    size_t buflen;
    ubyte outlen;
}

private pragma(inline, true)
void g_mix(ulong* v, size_t a, size_t b, size_t c, size_t d, ulong x, ulong y) {
    v[a] = v[a] + v[b] + x;
    v[d] = rotr64(v[d] ^ v[a], 32);
    v[c] = v[c] + v[d];
    v[b] = rotr64(v[b] ^ v[c], 24);
    v[a] = v[a] + v[b] + y;
    v[d] = rotr64(v[d] ^ v[a], 16);
    v[c] = v[c] + v[d];
    v[b] = rotr64(v[b] ^ v[c], 63);
}

private void compress(Blake2bState* st, const(ubyte)* block) {
    ulong[16] m;
    ulong[16] v;

    for (size_t i = 0; i < 16; i++) {
        m[i] = load64_le(block + i * 8);
    }
    for (size_t i = 0; i < 8; i++) {
        v[i] = st.h[i];
        v[i + 8] = B2B_IV[i];
    }
    v[12] ^= st.t[0];
    v[13] ^= st.t[1];
    v[14] ^= st.f[0];
    v[15] ^= st.f[1];

    for (size_t r = 0; r < 12; r++) {
        const(ubyte)* s = &B2B_SIGMA[r][0];
        g_mix(&v[0], 0, 4,  8, 12, m[s[0]],  m[s[1]]);
        g_mix(&v[0], 1, 5,  9, 13, m[s[2]],  m[s[3]]);
        g_mix(&v[0], 2, 6, 10, 14, m[s[4]],  m[s[5]]);
        g_mix(&v[0], 3, 7, 11, 15, m[s[6]],  m[s[7]]);
        g_mix(&v[0], 0, 5, 10, 15, m[s[8]],  m[s[9]]);
        g_mix(&v[0], 1, 6, 11, 12, m[s[10]], m[s[11]]);
        g_mix(&v[0], 2, 7,  8, 13, m[s[12]], m[s[13]]);
        g_mix(&v[0], 3, 4,  9, 14, m[s[14]], m[s[15]]);
    }

    for (size_t i = 0; i < 8; i++) {
        st.h[i] ^= v[i] ^ v[i + 8];
    }
}

private pragma(inline, true)
void inc_counter(Blake2bState* st, ulong inc) {
    st.t[0] += inc;
    if (st.t[0] < inc) {
        st.t[1] += 1;
    }
}

void blake2b_init(Blake2bState* st, ubyte outlen) {
    for (size_t i = 0; i < 8; i++) st.h[i] = B2B_IV[i];
    st.h[0] ^= 0x01010000UL | cast(ulong)outlen;
    st.t[0] = 0;
    st.t[1] = 0;
    st.f[0] = 0;
    st.f[1] = 0;
    st.buflen = 0;
    st.outlen = outlen;
}

void blake2b_update(Blake2bState* st, const(ubyte)* data, size_t inlen) {
    if (inlen == 0) return;
    size_t left = st.buflen;
    size_t fill = 128 - left;
    if (inlen > fill) {
        st.buflen = 0;
        for (size_t i = 0; i < fill; i++) {
            st.buf[left + i] = data[i];
        }
        inc_counter(st, 128);
        compress(st, &st.buf[0]);
        data += fill;
        inlen -= fill;
        while (inlen > 128) {
            inc_counter(st, 128);
            compress(st, data);
            data += 128;
            inlen -= 128;
        }
    }
    for (size_t i = 0; i < inlen; i++) {
        st.buf[st.buflen + i] = data[i];
    }
    st.buflen += inlen;
}

void blake2b_update_u32(Blake2bState* st, uint val) {
    ubyte[4] le;
    store32_le(&le[0], val);
    blake2b_update(st, &le[0], 4);
}

void blake2b_final(Blake2bState* st, ubyte* outbuf) {
    inc_counter(st, cast(ulong)st.buflen);
    st.f[0] = ~0UL;
    for (size_t i = st.buflen; i < 128; i++) {
        st.buf[i] = 0;
    }
    compress(st, &st.buf[0]);

    ubyte[64] full;
    for (size_t i = 0; i < 8; i++) {
        store64_le(&full[i * 8], st.h[i]);
    }
    for (size_t i = 0; i < cast(size_t)st.outlen; i++) {
        outbuf[i] = full[i];
    }
}

// RFC 9106 Section 3.3 variable-length hash H'(tau, X)
void blake2b_long(ubyte* outbuf, size_t outlen, const(ubyte)* inbuf, size_t inlen) {
    ubyte[4] outlen_le;
    store32_le(&outlen_le[0], cast(uint)outlen);

    Blake2bState st;
    if (outlen <= 64) {
        blake2b_init(&st, cast(ubyte)outlen);
        blake2b_update(&st, &outlen_le[0], 4);
        blake2b_update(&st, inbuf, inlen);
        blake2b_final(&st, outbuf);
        return;
    }

    ubyte[64] out_buffer;
    blake2b_init(&st, 64);
    blake2b_update(&st, &outlen_le[0], 4);
    blake2b_update(&st, inbuf, inlen);
    blake2b_final(&st, &out_buffer[0]);

    for (size_t i = 0; i < 32; i++) {
        outbuf[i] = out_buffer[i];
    }
    size_t pos = 32;
    size_t to_produce = outlen - 32;

    while (to_produce > 64) {
        ubyte[64] next_buf;
        blake2b_init(&st, 64);
        blake2b_update(&st, &out_buffer[0], 64);
        blake2b_final(&st, &next_buf[0]);
        for (size_t i = 0; i < 64; i++) out_buffer[i] = next_buf[i];
        for (size_t i = 0; i < 32; i++) outbuf[pos + i] = out_buffer[i];
        pos += 32;
        to_produce -= 32;
    }

    blake2b_init(&st, cast(ubyte)to_produce);
    blake2b_update(&st, &out_buffer[0], 64);
    blake2b_final(&st, outbuf + pos);
}
