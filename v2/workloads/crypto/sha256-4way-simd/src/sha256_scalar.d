module sha256_scalar;

@nogc nothrow:

immutable uint[64] SHA256_K = [
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
];

immutable uint[8] SHA256_IV = [
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
];

pragma(inline, true)
private uint rotr(uint x, uint n) {
    return (x >> n) | (x << (32 - n));
}

pragma(inline, true)
private uint loadBe32(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) |
           (cast(uint)p[1] << 16) |
           (cast(uint)p[2] << 8)  |
           (cast(uint)p[3]);
}

pragma(inline, true)
private void storeBe32(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)(v >> 16);
    p[2] = cast(ubyte)(v >> 8);
    p[3] = cast(ubyte)(v);
}

struct Sha256Ctx {
    uint[8] state;
    ulong bitLen;
    ubyte[64] buf;
    size_t bufLen;
}

void sha256Init(Sha256Ctx* ctx) {
    for (size_t i = 0; i < 8; i++) {
        ctx.state[i] = SHA256_IV[i];
    }
    ctx.bitLen = 0;
    ctx.bufLen = 0;
}

private void sha256Compress(uint* state, const(ubyte)* block) {
    uint[64] w;
    for (size_t i = 0; i < 16; i++) {
        w[i] = loadBe32(block + i * 4);
    }
    for (size_t i = 16; i < 64; i++) {
        uint s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }

    uint a = state[0];
    uint b = state[1];
    uint c = state[2];
    uint d = state[3];
    uint e = state[4];
    uint f = state[5];
    uint g = state[6];
    uint h = state[7];

    for (size_t i = 0; i < 64; i++) {
        uint S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        uint ch = (e & f) ^ ((~e) & g);
        uint temp1 = h + S1 + ch + SHA256_K[i] + w[i];
        uint S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        uint maj = (a & b) ^ (a & c) ^ (b & c);
        uint temp2 = S0 + maj;

        h = g;
        g = f;
        f = e;
        e = d + temp1;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2;
    }

    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
    state[4] += e;
    state[5] += f;
    state[6] += g;
    state[7] += h;
}

void sha256Update(Sha256Ctx* ctx, const(ubyte)* data, size_t len) {
    ctx.bitLen += cast(ulong)len * 8;
    size_t pos = 0;
    if (ctx.bufLen > 0) {
        size_t need = 64 - ctx.bufLen;
        size_t take = len < need ? len : need;
        for (size_t i = 0; i < take; i++) {
            ctx.buf[ctx.bufLen + i] = data[i];
        }
        ctx.bufLen += take;
        pos += take;
        if (ctx.bufLen == 64) {
            sha256Compress(ctx.state.ptr, ctx.buf.ptr);
            ctx.bufLen = 0;
        }
    }
    while (pos + 64 <= len) {
        sha256Compress(ctx.state.ptr, data + pos);
        pos += 64;
    }
    while (pos < len) {
        ctx.buf[ctx.bufLen++] = data[pos++];
    }
}

void sha256Final(Sha256Ctx* ctx, ubyte* digest) {
    ctx.buf[ctx.bufLen++] = 0x80;
    if (ctx.bufLen > 56) {
        while (ctx.bufLen < 64) {
            ctx.buf[ctx.bufLen++] = 0;
        }
        sha256Compress(ctx.state.ptr, ctx.buf.ptr);
        ctx.bufLen = 0;
    }
    while (ctx.bufLen < 56) {
        ctx.buf[ctx.bufLen++] = 0;
    }
    ulong bits = ctx.bitLen;
    storeBe32(ctx.buf.ptr + 56, cast(uint)(bits >> 32));
    storeBe32(ctx.buf.ptr + 60, cast(uint)(bits & 0xffffffffu));
    sha256Compress(ctx.state.ptr, ctx.buf.ptr);
    for (size_t i = 0; i < 8; i++) {
        storeBe32(digest + i * 4, ctx.state[i]);
    }
}

void sha256Scalar(const(ubyte)* data, size_t len, ubyte* digest) {
    Sha256Ctx ctx;
    sha256Init(&ctx);
    sha256Update(&ctx, data, len);
    sha256Final(&ctx, digest);
}
