module md5;

nothrow @nogc extern(C):

struct Md5Ctx {
    uint[4] state;
    ulong bitCount;
    ubyte[64] buffer;
}

private immutable uint[64] K = [
    0xd76aa478u, 0xe8c7b756u, 0x242070dbu, 0xc1bdceeeu,
    0xf57c0fafu, 0x4787c62au, 0xa8304613u, 0xfd469501u,
    0x698098d8u, 0x8b44f7afu, 0xffff5bb1u, 0x895cd7beu,
    0x6b901122u, 0xfd987193u, 0xa679438eu, 0x49b40821u,
    0xf61e2562u, 0xc040b340u, 0x265e5a51u, 0xe9b6c7aau,
    0xd62f105du, 0x02441453u, 0xd8a1e681u, 0xe7d3fbc8u,
    0x21e1cde6u, 0xc33707d6u, 0xf4d50d87u, 0x455a14edu,
    0xa9e3e905u, 0xfcefa3f8u, 0x676f02d9u, 0x8d2a4c8au,
    0xfffa3942u, 0x8771f681u, 0x6d9d6122u, 0xfde5380cu,
    0xa4beea44u, 0x4bdecfa9u, 0xf6bb4b60u, 0xbebfbc70u,
    0x289b7ec6u, 0xeaa127fau, 0xd4ef3085u, 0x04881d05u,
    0xd9d4d039u, 0xe6db99e5u, 0x1fa27cf8u, 0xc4ac5665u,
    0xf4292244u, 0x432aff97u, 0xab9423a7u, 0xfc93a039u,
    0x655b59c3u, 0x8f0ccc92u, 0xffeff47du, 0x85845dd1u,
    0x6fa87e4fu, 0xfe2ce6e0u, 0xa3014314u, 0x4e0811a1u,
    0xf7537e82u, 0xbd3af235u, 0x2ad7d2bbu, 0xeb86d391u,
];

private immutable ubyte[64] S = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
];

private uint rotl(uint x, uint n) {
    return (x << n) | (x >> (32u - n));
}

private uint readLe32(const(ubyte)* p) {
    return cast(uint)p[0] |
           (cast(uint)p[1] << 8) |
           (cast(uint)p[2] << 16) |
           (cast(uint)p[3] << 24);
}

private void writeLe32(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xFFu);
    p[1] = cast(ubyte)((v >> 8) & 0xFFu);
    p[2] = cast(ubyte)((v >> 16) & 0xFFu);
    p[3] = cast(ubyte)((v >> 24) & 0xFFu);
}

private void md5Transform(uint[4]* state, const(ubyte)* block) {
    uint[16] m;
    for (uint i = 0; i < 16; i++) {
        m[i] = readLe32(block + i * 4);
    }

    uint a = (*state)[0];
    uint b = (*state)[1];
    uint c = (*state)[2];
    uint d = (*state)[3];

    for (uint i = 0; i < 64; i++) {
        uint f;
        uint g;
        if (i < 16) {
            f = (b & c) | ((~b) & d);
            g = i;
        } else if (i < 32) {
            f = (d & b) | ((~d) & c);
            g = (5u * i + 1u) & 15u;
        } else if (i < 48) {
            f = b ^ c ^ d;
            g = (3u * i + 5u) & 15u;
        } else {
            f = c ^ (b | (~d));
            g = (7u * i) & 15u;
        }
        uint tmp = d;
        d = c;
        c = b;
        b = b + rotl(a + f + K[i] + m[g], S[i]);
        a = tmp;
    }

    (*state)[0] += a;
    (*state)[1] += b;
    (*state)[2] += c;
    (*state)[3] += d;
}

void md5Init(Md5Ctx* ctx) {
    ctx.state[0] = 0x67452301u;
    ctx.state[1] = 0xefcdab89u;
    ctx.state[2] = 0x98badcfeu;
    ctx.state[3] = 0x10325476u;
    ctx.bitCount = 0;
    for (uint i = 0; i < 64; i++) {
        ctx.buffer[i] = 0;
    }
}

void md5Update(Md5Ctx* ctx, const(ubyte)* input, size_t len) {
    if (len == 0) return;

    size_t idx = cast(size_t)((ctx.bitCount >> 3) & 63u);
    ctx.bitCount += cast(ulong)len << 3;

    size_t partLen = 64 - idx;
    size_t i = 0;

    if (len >= partLen) {
        for (size_t j = 0; j < partLen; j++) {
            ctx.buffer[idx + j] = input[j];
        }
        md5Transform(&ctx.state, ctx.buffer.ptr);
        i = partLen;
        while (i + 64 <= len) {
            md5Transform(&ctx.state, input + i);
            i += 64;
        }
        idx = 0;
    }

    while (i < len) {
        ctx.buffer[idx++] = input[i++];
    }
}

void md5Final(Md5Ctx* ctx, ubyte[16]* digest) {
    ubyte[8] bits;
    uint lo = cast(uint)(ctx.bitCount & 0xFFFF_FFFFu);
    uint hi = cast(uint)(ctx.bitCount >> 32);
    writeLe32(bits.ptr, lo);
    writeLe32(bits.ptr + 4, hi);

    size_t idx = cast(size_t)((ctx.bitCount >> 3) & 63u);
    size_t padLen = (idx < 56) ? (56 - idx) : (120 - idx);

    ubyte[64] pad;
    pad[0] = 0x80;
    for (size_t i = 1; i < padLen; i++) {
        pad[i] = 0;
    }

    md5Update(ctx, pad.ptr, padLen);
    md5Update(ctx, bits.ptr, 8);

    for (uint i = 0; i < 4; i++) {
        writeLe32((*digest).ptr + i * 4, ctx.state[i]);
    }
}

void md5Digest(const(ubyte)* input, size_t len, ubyte[16]* digest) {
    Md5Ctx ctx;
    md5Init(&ctx);
    md5Update(&ctx, input, len);
    md5Final(&ctx, digest);
}

bool verifyRfc1321Vectors() {
    // Vector 1: "" -> d41d8cd98f00b204e9800998ecf8427e
    static immutable ubyte[16] expEmpty = [
        0xd4, 0x1d, 0x8c, 0xd9, 0x8f, 0x00, 0xb2, 0x04,
        0xe9, 0x80, 0x09, 0x98, 0xec, 0xf8, 0x42, 0x7e
    ];
    // Vector 2: "abc" -> 900150983cd24fb0d6963f7d28e17f72
    static immutable ubyte[16] expAbc = [
        0x90, 0x01, 0x50, 0x98, 0x3c, 0xd2, 0x4f, 0xb0,
        0xd6, 0x96, 0x3f, 0x7d, 0x28, 0xe1, 0x7f, 0x72
    ];
    // Vector 3: "message digest" -> f96b697d7cb7938d525a2f31aaf161d0
    static immutable ubyte[16] expMsg = [
        0xf9, 0x6b, 0x69, 0x7d, 0x7c, 0xb7, 0x93, 0x8d,
        0x52, 0x5a, 0x2f, 0x31, 0xaa, 0xf1, 0x61, 0xd0
    ];

    ubyte[16] d;
    md5Digest(null, 0, &d);
    for (uint i = 0; i < 16; i++) if (d[i] != expEmpty[i]) return false;

    static immutable char[3] abc = "abc";
    md5Digest(cast(const(ubyte)*)abc.ptr, 3, &d);
    for (uint i = 0; i < 16; i++) if (d[i] != expAbc[i]) return false;

    static immutable char[14] msg = "message digest";
    md5Digest(cast(const(ubyte)*)msg.ptr, 14, &d);
    for (uint i = 0; i < 16; i++) if (d[i] != expMsg[i]) return false;

    return true;
}
