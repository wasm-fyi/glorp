module sha256;

@nogc nothrow:

private immutable uint[64] K = [
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
];

pragma(inline, true)
uint rotr(uint x, uint n) {
    return (x >> n) | (x << (32u - n));
}

struct Sha256Ctx {
    uint[8] state;
    ulong bitLen;
    ubyte[64] buf;
    uint bufLen;
}

void sha256Init(Sha256Ctx* ctx) {
    ctx.state[0] = 0x6a09e667u;
    ctx.state[1] = 0xbb67ae85u;
    ctx.state[2] = 0x3c6ef372u;
    ctx.state[3] = 0xa54ff53au;
    ctx.state[4] = 0x510e527fu;
    ctx.state[5] = 0x9b05688cu;
    ctx.state[6] = 0x1f83d9abu;
    ctx.state[7] = 0x5be0cd19u;
    ctx.bitLen = 0;
    ctx.bufLen = 0;
}

void sha256Transform(Sha256Ctx* ctx, const(ubyte)* blk) {
    uint[64] w;
    foreach (i; 0 .. 16) {
        uint j = i * 4;
        w[i] = (cast(uint)blk[j] << 24) |
               (cast(uint)blk[j + 1] << 16) |
               (cast(uint)blk[j + 2] << 8) |
               cast(uint)blk[j + 3];
    }
    foreach (i; 16 .. 64) {
        uint s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }

    uint a = ctx.state[0];
    uint b = ctx.state[1];
    uint c = ctx.state[2];
    uint d = ctx.state[3];
    uint e = ctx.state[4];
    uint f = ctx.state[5];
    uint g = ctx.state[6];
    uint h = ctx.state[7];

    foreach (i; 0 .. 64) {
        uint S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        uint ch = (e & f) ^ ((~e) & g);
        uint temp1 = h + S1 + ch + K[i] + w[i];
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

    ctx.state[0] += a;
    ctx.state[1] += b;
    ctx.state[2] += c;
    ctx.state[3] += d;
    ctx.state[4] += e;
    ctx.state[5] += f;
    ctx.state[6] += g;
    ctx.state[7] += h;
}

void sha256Update(Sha256Ctx* ctx, const(ubyte)* data, uint len) {
    foreach (i; 0 .. len) {
        ctx.buf[ctx.bufLen++] = data[i];
        if (ctx.bufLen == 64u) {
            sha256Transform(ctx, ctx.buf.ptr);
            ctx.bitLen += 512u;
            ctx.bufLen = 0;
        }
    }
}

void sha256Final(Sha256Ctx* ctx, ubyte* outDigest) {
    uint i = ctx.bufLen;
    if (ctx.bufLen < 56u) {
        ctx.buf[i++] = 0x80;
        while (i < 56u) ctx.buf[i++] = 0;
    } else {
        ctx.buf[i++] = 0x80;
        while (i < 64u) ctx.buf[i++] = 0;
        sha256Transform(ctx, ctx.buf.ptr);
        foreach (k; 0 .. 56) ctx.buf[k] = 0;
    }

    ctx.bitLen += cast(ulong)ctx.bufLen * 8UL;
    ctx.buf[63] = cast(ubyte)(ctx.bitLen);
    ctx.buf[62] = cast(ubyte)(ctx.bitLen >> 8);
    ctx.buf[61] = cast(ubyte)(ctx.bitLen >> 16);
    ctx.buf[60] = cast(ubyte)(ctx.bitLen >> 24);
    ctx.buf[59] = cast(ubyte)(ctx.bitLen >> 32);
    ctx.buf[58] = cast(ubyte)(ctx.bitLen >> 40);
    ctx.buf[57] = cast(ubyte)(ctx.bitLen >> 48);
    ctx.buf[56] = cast(ubyte)(ctx.bitLen >> 56);
    sha256Transform(ctx, ctx.buf.ptr);

    foreach (k; 0 .. 8) {
        uint v = ctx.state[k];
        outDigest[k * 4 + 0] = cast(ubyte)(v >> 24);
        outDigest[k * 4 + 1] = cast(ubyte)(v >> 16);
        outDigest[k * 4 + 2] = cast(ubyte)(v >> 8);
        outDigest[k * 4 + 3] = cast(ubyte)v;
    }
}

void sha256Trunc12Hex(const(ubyte)* data, uint len, char* outHex12) {
    static immutable char[16] HEX = "0123456789abcdef";
    if (len == 0u) {
        foreach (i; 0 .. 12) outHex12[i] = '0';
        return;
    }
    Sha256Ctx ctx;
    ubyte[32] digest;
    sha256Init(&ctx);
    sha256Update(&ctx, data, len);
    sha256Final(&ctx, digest.ptr);
    foreach (i; 0 .. 6) {
        outHex12[i * 2 + 0] = HEX[digest[i] >> 4];
        outHex12[i * 2 + 1] = HEX[digest[i] & 0x0Fu];
    }
}
