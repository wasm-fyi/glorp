module blake2s;

extern(C) @nogc nothrow:

private static immutable uint[8] BLAKE2S_IV = [
    0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
    0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u
];

private static immutable ubyte[16][10] BLAKE2S_SIGMA = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
    [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
    [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
    [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
    [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
    [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
    [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
    [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
    [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
    [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
];

private uint rotr32(uint x, uint n) {
    return (x >> n) | (x << (32 - n));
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

struct Blake2sState {
    uint[8] h;
    uint[2] t;
    uint[2] f;
    ubyte[64] buf;
    size_t buflen;
    size_t outlen;
}

private void blake2sCompress(Blake2sState* S, const ubyte* block) {
    uint[16] m;
    uint[16] v;

    for (size_t i = 0; i < 16; i++) {
        m[i] = loadLe32(block + i * 4);
    }
    for (size_t i = 0; i < 8; i++) {
        v[i] = S.h[i];
        v[i + 8] = BLAKE2S_IV[i];
    }
    v[12] ^= S.t[0];
    v[13] ^= S.t[1];
    v[14] ^= S.f[0];
    v[15] ^= S.f[1];

    void mix(size_t a, size_t b, size_t c, size_t d, uint x, uint y) {
        v[a] = v[a] + v[b] + x;
        v[d] = rotr32(v[d] ^ v[a], 16);
        v[c] = v[c] + v[d];
        v[b] = rotr32(v[b] ^ v[c], 12);
        v[a] = v[a] + v[b] + y;
        v[d] = rotr32(v[d] ^ v[a], 8);
        v[c] = v[c] + v[d];
        v[b] = rotr32(v[b] ^ v[c], 7);
    }

    for (size_t r = 0; r < 10; r++) {
        auto s = BLAKE2S_SIGMA[r];
        mix(0, 4, 8,  12, m[s[0]],  m[s[1]]);
        mix(1, 5, 9,  13, m[s[2]],  m[s[3]]);
        mix(2, 6, 10, 14, m[s[4]],  m[s[5]]);
        mix(3, 7, 11, 15, m[s[6]],  m[s[7]]);
        mix(0, 5, 10, 15, m[s[8]],  m[s[9]]);
        mix(1, 6, 11, 12, m[s[10]], m[s[11]]);
        mix(2, 7, 8,  13, m[s[12]], m[s[13]]);
        mix(3, 4, 9,  14, m[s[14]], m[s[15]]);
    }

    for (size_t i = 0; i < 8; i++) {
        S.h[i] ^= v[i] ^ v[i + 8];
    }
}

private void blake2sIncCounter(Blake2sState* S, uint inc) {
    S.t[0] += inc;
    if (S.t[0] < inc) {
        S.t[1] += 1;
    }
}

void blake2sInit(Blake2sState* S, size_t outlen) {
    for (size_t i = 0; i < 8; i++) S.h[i] = BLAKE2S_IV[i];
    S.h[0] ^= 0x01010000u ^ cast(uint)outlen;
    S.t[0] = 0;
    S.t[1] = 0;
    S.f[0] = 0;
    S.f[1] = 0;
    S.buflen = 0;
    S.outlen = outlen;
    for (size_t i = 0; i < 64; i++) S.buf[i] = 0;
}

void blake2sUpdate(Blake2sState* S, const(ubyte)* data, size_t len) {
    if (len == 0) return;
    size_t left = S.buflen;
    size_t fill = 64 - left;
    if (len > fill) {
        for (size_t i = 0; i < fill; i++) S.buf[left + i] = data[i];
        blake2sIncCounter(S, 64);
        blake2sCompress(S, S.buf.ptr);
        S.buflen = 0;
        data += fill;
        len -= fill;
        while (len > 64) {
            blake2sIncCounter(S, 64);
            blake2sCompress(S, data);
            data += 64;
            len -= 64;
        }
    }
    for (size_t i = 0; i < len; i++) {
        S.buf[S.buflen + i] = data[i];
    }
    S.buflen += len;
}

void blake2sFinal(Blake2sState* S, ubyte* outBuf) {
    blake2sIncCounter(S, cast(uint)S.buflen);
    S.f[0] = 0xffffffffu;
    for (size_t i = S.buflen; i < 64; i++) S.buf[i] = 0;
    blake2sCompress(S, S.buf.ptr);

    ubyte[32] buf;
    for (size_t i = 0; i < 8; i++) {
        storeLe32(buf.ptr + i * 4, S.h[i]);
    }
    for (size_t i = 0; i < S.outlen; i++) {
        outBuf[i] = buf[i];
    }
}

void blake2s256(const ubyte* data, size_t len, ubyte* outBuf) {
    Blake2sState st;
    blake2sInit(&st, 32);
    blake2sUpdate(&st, data, len);
    blake2sFinal(&st, outBuf);
}

void hmacBlake2s(const ubyte* key, size_t keyLen, const ubyte* data, size_t dataLen, ubyte* out32) {
    ubyte[64] kpad;
    ubyte[32] khash;
    for (size_t i = 0; i < 64; i++) kpad[i] = 0;
    if (keyLen > 64) {
        blake2s256(key, keyLen, khash.ptr);
        for (size_t i = 0; i < 32; i++) kpad[i] = khash[i];
    } else {
        for (size_t i = 0; i < keyLen; i++) kpad[i] = key[i];
    }

    ubyte[64] ipad;
    ubyte[64] opad;
    for (size_t i = 0; i < 64; i++) {
        ipad[i] = cast(ubyte)(kpad[i] ^ 0x36);
        opad[i] = cast(ubyte)(kpad[i] ^ 0x5c);
    }

    ubyte[32] inner;
    Blake2sState st;
    blake2sInit(&st, 32);
    blake2sUpdate(&st, ipad.ptr, 64);
    blake2sUpdate(&st, data, dataLen);
    blake2sFinal(&st, inner.ptr);

    blake2sInit(&st, 32);
    blake2sUpdate(&st, opad.ptr, 64);
    blake2sUpdate(&st, inner.ptr, 32);
    blake2sFinal(&st, out32);
}

void noiseHkdfBlake2s(
    const ubyte* ck,
    const ubyte* ikm, size_t ikmLen,
    ubyte* out1, ubyte* out2, ubyte* out3
) {
    ubyte[32] tempKey;
    hmacBlake2s(ck, 32, ikm, ikmLen, tempKey.ptr);

    ubyte[1] one = [0x01];
    hmacBlake2s(tempKey.ptr, 32, one.ptr, 1, out1);

    if (out2 !is null) {
        ubyte[33] buf2;
        for (size_t i = 0; i < 32; i++) buf2[i] = out1[i];
        buf2[32] = 0x02;
        hmacBlake2s(tempKey.ptr, 32, buf2.ptr, 33, out2);
    }
    if (out3 !is null) {
        ubyte[33] buf3;
        for (size_t i = 0; i < 32; i++) buf3[i] = out2[i];
        buf3[32] = 0x03;
        hmacBlake2s(tempKey.ptr, 32, buf3.ptr, 33, out3);
    }
}
