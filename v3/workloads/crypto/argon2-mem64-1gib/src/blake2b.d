module blake2b;

@nogc nothrow:

private immutable ulong[8] BLAKE2B_IV = [
    0x6a09e667f3bcc908UL, 0xbb67ae8584caa73bUL,
    0x3c6ef372fe94f82bUL, 0xa54ff53a5f1d36f1UL,
    0x510e527fade682d1UL, 0x9b05688c2b3e6c1fUL,
    0x1f83d9abfb41bd6bUL, 0x5be0cd19137e2179UL,
];

private immutable ubyte[16][12] SIGMA = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
    [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
    [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
    [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
    [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
    [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
    [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
    [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
    [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
    [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
    [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
];

pragma(inline, true)
private ulong rotr64(ulong x, uint n) {
    return (x >> n) | (x << (64 - n));
}

pragma(inline, true)
private ulong load64Le(const(ubyte)* p) {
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
private void store64Le(ubyte* p, ulong v) {
    p[0] = cast(ubyte)(v);
    p[1] = cast(ubyte)(v >> 8);
    p[2] = cast(ubyte)(v >> 16);
    p[3] = cast(ubyte)(v >> 24);
    p[4] = cast(ubyte)(v >> 32);
    p[5] = cast(ubyte)(v >> 40);
    p[6] = cast(ubyte)(v >> 48);
    p[7] = cast(ubyte)(v >> 56);
}

struct Blake2bState {
    ulong[8] h;
    ulong[2] t;
    ulong[2] f;
    ubyte[128] buf;
    size_t buflen;
    size_t outlen;
}

private void blake2bCompress(Blake2bState* S, const(ubyte)* block) {
    ulong[16] m;
    ulong[16] v;

    foreach (i; 0 .. 16) {
        m[i] = load64Le(block + i * 8);
    }
    foreach (i; 0 .. 8) {
        v[i] = S.h[i];
        v[i + 8] = BLAKE2B_IV[i];
    }
    v[12] ^= S.t[0];
    v[13] ^= S.t[1];
    v[14] ^= S.f[0];
    v[15] ^= S.f[1];

    void mix(uint a, uint b, uint c, uint d, ulong x, ulong y) {
        v[a] = v[a] + v[b] + x;
        v[d] = rotr64(v[d] ^ v[a], 32);
        v[c] = v[c] + v[d];
        v[b] = rotr64(v[b] ^ v[c], 24);
        v[a] = v[a] + v[b] + y;
        v[d] = rotr64(v[d] ^ v[a], 16);
        v[c] = v[c] + v[d];
        v[b] = rotr64(v[b] ^ v[c], 63);
    }

    foreach (r; 0 .. 12) {
        mix(0, 4, 8,  12, m[SIGMA[r][0]],  m[SIGMA[r][1]]);
        mix(1, 5, 9,  13, m[SIGMA[r][2]],  m[SIGMA[r][3]]);
        mix(2, 6, 10, 14, m[SIGMA[r][4]],  m[SIGMA[r][5]]);
        mix(3, 7, 11, 15, m[SIGMA[r][6]],  m[SIGMA[r][7]]);
        mix(0, 5, 10, 15, m[SIGMA[r][8]],  m[SIGMA[r][9]]);
        mix(1, 6, 11, 12, m[SIGMA[r][10]], m[SIGMA[r][11]]);
        mix(2, 7, 8,  13, m[SIGMA[r][12]], m[SIGMA[r][13]]);
        mix(3, 4, 9,  14, m[SIGMA[r][14]], m[SIGMA[r][15]]);
    }

    foreach (i; 0 .. 8) {
        S.h[i] ^= v[i] ^ v[i + 8];
    }
}

void blake2bInit(Blake2bState* S, size_t outlen) {
    foreach (i; 0 .. 8) S.h[i] = BLAKE2B_IV[i];
    S.h[0] ^= 0x01010000UL ^ cast(ulong)outlen;
    S.t[0] = 0;
    S.t[1] = 0;
    S.f[0] = 0;
    S.f[1] = 0;
    S.buflen = 0;
    S.outlen = outlen;
    foreach (i; 0 .. 128) S.buf[i] = 0;
}

void blake2bUpdate(Blake2bState* S, const(ubyte)* input, size_t inlen) {
    if (inlen == 0) return;
    size_t pos = 0;
    if (S.buflen + inlen > 128) {
        size_t fill = 128 - S.buflen;
        foreach (i; 0 .. fill) S.buf[S.buflen + i] = input[i];
        S.t[0] += 128;
        if (S.t[0] < 128) S.t[1]++;
        blake2bCompress(S, S.buf.ptr);
        S.buflen = 0;
        pos += fill;
        while (pos + 128 < inlen) {
            S.t[0] += 128;
            if (S.t[0] < 128) S.t[1]++;
            blake2bCompress(S, input + pos);
            pos += 128;
        }
    }
    while (pos < inlen) {
        S.buf[S.buflen++] = input[pos++];
    }
}

void blake2bUpdateU32(Blake2bState* S, uint v) {
    ubyte[4] b;
    b[0] = cast(ubyte)(v);
    b[1] = cast(ubyte)(v >> 8);
    b[2] = cast(ubyte)(v >> 16);
    b[3] = cast(ubyte)(v >> 24);
    blake2bUpdate(S, b.ptr, 4);
}

void blake2bFinal(Blake2bState* S, ubyte* output) {
    S.t[0] += cast(ulong)S.buflen;
    if (S.t[0] < cast(ulong)S.buflen) S.t[1]++;
    foreach (i; S.buflen .. 128) S.buf[i] = 0;
    S.f[0] = ~0UL;
    blake2bCompress(S, S.buf.ptr);

    ubyte[64] full;
    foreach (i; 0 .. 8) store64Le(full.ptr + i * 8, S.h[i]);
    foreach (i; 0 .. S.outlen) output[i] = full[i];
}

// RFC 9106 variable-length Blake2b H'(X)
void blake2bLong(ubyte* outbuf, size_t outlen, const(ubyte)* inbuf, size_t inlen) {
    Blake2bState S;
    ubyte[4] outlen_le;
    outlen_le[0] = cast(ubyte)(outlen);
    outlen_le[1] = cast(ubyte)(outlen >> 8);
    outlen_le[2] = cast(ubyte)(outlen >> 16);
    outlen_le[3] = cast(ubyte)(outlen >> 24);

    if (outlen <= 64) {
        blake2bInit(&S, outlen);
        blake2bUpdate(&S, outlen_le.ptr, 4);
        blake2bUpdate(&S, inbuf, inlen);
        blake2bFinal(&S, outbuf);
        return;
    }

    ubyte[64] v_prev;
    blake2bInit(&S, 64);
    blake2bUpdate(&S, outlen_le.ptr, 4);
    blake2bUpdate(&S, inbuf, inlen);
    blake2bFinal(&S, v_prev.ptr);

    foreach (i; 0 .. 32) outbuf[i] = v_prev[i];
    size_t pos = 32;
    size_t rem = outlen - 32;

    while (rem > 64) {
        ubyte[64] v_next;
        blake2bInit(&S, 64);
        blake2bUpdate(&S, v_prev.ptr, 64);
        blake2bFinal(&S, v_next.ptr);
        foreach (i; 0 .. 32) outbuf[pos + i] = v_next[i];
        v_prev = v_next;
        pos += 32;
        rem -= 32;
    }

    blake2bInit(&S, rem);
    blake2bUpdate(&S, v_prev.ptr, 64);
    blake2bFinal(&S, outbuf + pos);
}
