module blake2s;

const uint[8] IV = {
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19
};

const char[16][10] SIGMA = {
    { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
    { 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 },
    { 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4 },
    { 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8 },
    { 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13 },
    { 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9 },
    { 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11 },
    { 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10 },
    { 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5 },
    { 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0 }
};

struct Blake2sParam {
    char digest_length;
    char key_length;
    char fanout;
    char depth;
    uint leaf_length;
    uint node_offset_lo;
    ushort node_offset_hi;
    char node_depth;
    char inner_length;
    char[8] salt;
    char[8] personal;
}

struct Blake2sState {
    uint[8] h;
    uint[2] t;
    uint[2] f;
    char[64] buf;
    usz buflen;
    char outlen;
    char last_node;
}

fn uint load32_le(char* p) @inline {
    return (uint)p[0] | ((uint)p[1] << 8) | ((uint)p[2] << 16) | ((uint)p[3] << 24);
}

fn void store32_le(char* p, uint v) @inline {
    p[0] = (char)(v & 0xff);
    p[1] = (char)((v >> 8) & 0xff);
    p[2] = (char)((v >> 16) & 0xff);
    p[3] = (char)((v >> 24) & 0xff);
}

fn uint rotr32(uint x, uint n) @inline {
    return (x >> n) | (x << (32 - n));
}

fn void g_mix(uint* v, usz a, usz b, usz c, usz d, uint x, uint y) @inline {
    v[a] = v[a] + v[b] + x;
    v[d] = rotr32(v[d] ^ v[a], 16);
    v[c] = v[c] + v[d];
    v[b] = rotr32(v[b] ^ v[c], 12);
    v[a] = v[a] + v[b] + y;
    v[d] = rotr32(v[d] ^ v[a], 8);
    v[c] = v[c] + v[d];
    v[b] = rotr32(v[b] ^ v[c], 7);
}

fn void compress(Blake2sState* st, char* block) {
    uint[16] m;
    uint[16] v;

    for (usz i = 0; i < 16; i++) {
        m[i] = load32_le(block + i * 4);
    }
    for (usz i = 0; i < 8; i++) {
        v[i] = st.h[i];
        v[i + 8] = IV[i];
    }
    v[12] ^= st.t[0];
    v[13] ^= st.t[1];
    v[14] ^= st.f[0];
    v[15] ^= st.f[1];

    for (usz r = 0; r < 10; r++) {
        g_mix(&v[0], 0, 4,  8, 12, m[SIGMA[r][0]],  m[SIGMA[r][1]]);
        g_mix(&v[0], 1, 5,  9, 13, m[SIGMA[r][2]],  m[SIGMA[r][3]]);
        g_mix(&v[0], 2, 6, 10, 14, m[SIGMA[r][4]],  m[SIGMA[r][5]]);
        g_mix(&v[0], 3, 7, 11, 15, m[SIGMA[r][6]],  m[SIGMA[r][7]]);
        g_mix(&v[0], 0, 5, 10, 15, m[SIGMA[r][8]],  m[SIGMA[r][9]]);
        g_mix(&v[0], 1, 6, 11, 12, m[SIGMA[r][10]], m[SIGMA[r][11]]);
        g_mix(&v[0], 2, 7,  8, 13, m[SIGMA[r][12]], m[SIGMA[r][13]]);
        g_mix(&v[0], 3, 4,  9, 14, m[SIGMA[r][14]], m[SIGMA[r][15]]);
    }

    for (usz i = 0; i < 8; i++) {
        st.h[i] ^= v[i] ^ v[i + 8];
    }
}

fn void inc_counter(Blake2sState* st, uint inc) @inline {
    st.t[0] += inc;
    if (st.t[0] < inc) {
        st.t[1] += 1;
    }
}

fn void init_param(Blake2sState* st, Blake2sParam* p) {
    for (usz i = 0; i < 8; i++) st.h[i] = IV[i];
    st.t[0] = 0;
    st.t[1] = 0;
    st.f[0] = 0;
    st.f[1] = 0;
    st.buflen = 0;
    for (usz i = 0; i < 64; i++) st.buf[i] = 0;
    st.outlen = p.digest_length;
    st.last_node = 0;

    uint[8] pw;
    pw[0] = (uint)p.digest_length
          | ((uint)p.key_length << 8)
          | ((uint)p.fanout << 16)
          | ((uint)p.depth << 24);
    pw[1] = p.leaf_length;
    pw[2] = p.node_offset_lo;
    pw[3] = (uint)p.node_offset_hi
          | ((uint)p.node_depth << 16)
          | ((uint)p.inner_length << 24);
    pw[4] = load32_le(&p.salt[0]);
    pw[5] = load32_le(&p.salt[4]);
    pw[6] = load32_le(&p.personal[0]);
    pw[7] = load32_le(&p.personal[4]);

    for (usz i = 0; i < 8; i++) {
        st.h[i] ^= pw[i];
    }
}

fn void init(Blake2sState* st, char outlen, char* key, char keylen, char* salt, char* personal) {
    Blake2sParam p;
    p.digest_length = outlen;
    p.key_length = keylen;
    p.fanout = 1;
    p.depth = 1;
    p.leaf_length = 0;
    p.node_offset_lo = 0;
    p.node_offset_hi = 0;
    p.node_depth = 0;
    p.inner_length = 0;
    for (usz i = 0; i < 8; i++) {
        p.salt[i] = salt != null ? salt[i] : 0;
        p.personal[i] = personal != null ? personal[i] : 0;
    }
    init_param(st, &p);

    if (keylen > 0 && key != null) {
        char[64] key_block;
        for (usz i = 0; i < 64; i++) key_block[i] = 0;
        for (usz i = 0; i < (usz)keylen; i++) key_block[i] = key[i];
        update(st, &key_block[0], 64);
    }
}

fn void update(Blake2sState* st, char* inp, usz inlen) {
    if (inlen == 0) return;
    usz left = st.buflen;
    usz fill = 64 - left;
    if (inlen > fill) {
        st.buflen = 0;
        for (usz i = 0; i < fill; i++) {
            st.buf[left + i] = inp[i];
        }
        inc_counter(st, 64);
        compress(st, &st.buf[0]);
        inp += (sz)fill;
        inlen -= fill;
        while (inlen > 64) {
            inc_counter(st, 64);
            compress(st, inp);
            inp += 64;
            inlen -= 64;
        }
    }
    for (usz i = 0; i < inlen; i++) {
        st.buf[st.buflen + i] = inp[i];
    }
    st.buflen += inlen;
}

fn void final(Blake2sState* st, char* out) {
    inc_counter(st, (uint)st.buflen);
    if (st.last_node != 0) {
        st.f[1] = 0xFFFFFFFF;
    }
    st.f[0] = 0xFFFFFFFF;
    for (usz i = st.buflen; i < 64; i++) {
        st.buf[i] = 0;
    }
    compress(st, &st.buf[0]);

    char[32] full;
    for (usz i = 0; i < 8; i++) {
        store32_le(&full[i * 4], st.h[i]);
    }
    for (usz i = 0; i < (usz)st.outlen; i++) {
        out[i] = full[i];
    }
}
