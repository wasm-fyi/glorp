module ascon_perm;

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
ulong rotr64(ulong x, uint n) {
    return (x >>> n) | (x << (64 - n));
}

struct AsconState {
    ulong[5] x;
}

immutable ulong[12] ASCON_RC = [
    0xf0, 0xe1, 0xd2, 0xc3, 0xb4, 0xa5,
    0x96, 0x87, 0x78, 0x69, 0x5a, 0x4b
];

void ascon_permute(AsconState* st, uint rounds) {
    uint start = 12 - rounds;
    for (uint r = start; r < 12; r++) {
        st.x[2] ^= ASCON_RC[r];

        st.x[0] ^= st.x[4];
        st.x[4] ^= st.x[3];
        st.x[2] ^= st.x[1];

        ulong t0 = st.x[0] ^ (~st.x[1] & st.x[2]);
        ulong t1 = st.x[1] ^ (~st.x[2] & st.x[3]);
        ulong t2 = st.x[2] ^ (~st.x[3] & st.x[4]);
        ulong t3 = st.x[3] ^ (~st.x[4] & st.x[0]);
        ulong t4 = st.x[4] ^ (~st.x[0] & st.x[1]);

        t1 ^= t0;
        t3 ^= t2;
        t0 ^= t4;

        ulong d2 = t2 ^ rotr64(t2, 5);
        ulong d3 = t3 ^ rotr64(t3, 7);
        ulong d4 = t4 ^ rotr64(t4, 34);
        ulong d0 = t0 ^ rotr64(t0, 9);
        ulong d1 = t1 ^ rotr64(t1, 22);

        st.x[2] = ~(t2 ^ rotr64(d2, 1));
        st.x[3] = t3 ^ rotr64(d3, 10);
        st.x[4] = t4 ^ rotr64(d4, 7);
        st.x[0] = t0 ^ rotr64(d0, 19);
        st.x[1] = t1 ^ rotr64(d1, 39);
    }
}
