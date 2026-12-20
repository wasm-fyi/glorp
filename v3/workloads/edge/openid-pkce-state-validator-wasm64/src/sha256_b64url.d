module sha256_b64url;

private static immutable uint[64] K256 = [
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
];

private uint rotr(uint x, uint n) @nogc nothrow pure {
    return (x >> n) | (x << (32 - n));
}

void sha256(const(ubyte)[] data, out ubyte[32] digest) @nogc nothrow pure {
    uint[8] h = [
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    ];

    ubyte[64] block = 0;
    size_t len = data.length;
    size_t off = 0;

    void compress(const(ubyte)* p) {
        uint[64] w;
        for (int i = 0; i < 16; i++) {
            w[i] = (cast(uint)p[i * 4] << 24) |
                   (cast(uint)p[i * 4 + 1] << 16) |
                   (cast(uint)p[i * 4 + 2] << 8) |
                   cast(uint)p[i * 4 + 3];
        }
        for (int i = 16; i < 64; i++) {
            uint v1 = w[i - 2];
            uint s1 = rotr(v1, 17) ^ rotr(v1, 19) ^ (v1 >> 10);
            uint v2 = w[i - 15];
            uint s0 = rotr(v2, 7) ^ rotr(v2, 18) ^ (v2 >> 3);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint a = h[0], b = h[1], c = h[2], d = h[3];
        uint e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; i++) {
            uint S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            uint ch = (e & f) ^ ((~e) & g);
            uint t1 = hh + S1 + ch + K256[i] + w[i];
            uint S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            uint maj = (a & b) ^ (a & c) ^ (b & c);
            uint t2 = S0 + maj;
            hh = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }

    while (off + 64 <= len) {
        compress(data.ptr + off);
        off += 64;
    }

    size_t rem = len - off;
    for (size_t i = 0; i < rem; i++) block[i] = data[off + i];
    block[rem++] = 0x80;
    if (rem > 56) {
        for (size_t i = rem; i < 64; i++) block[i] = 0;
        compress(block.ptr);
        rem = 0;
    }
    for (size_t i = rem; i < 56; i++) block[i] = 0;
    ulong bitLen = cast(ulong)len * 8UL;
    for (int i = 0; i < 8; i++) {
        block[56 + i] = cast(ubyte)((bitLen >> ((7 - i) * 8)) & 0xFF);
    }
    compress(block.ptr);

    for (int i = 0; i < 8; i++) {
        digest[i * 4]     = cast(ubyte)(h[i] >> 24);
        digest[i * 4 + 1] = cast(ubyte)(h[i] >> 16);
        digest[i * 4 + 2] = cast(ubyte)(h[i] >> 8);
        digest[i * 4 + 3] = cast(ubyte)(h[i]);
    }
}

private static immutable char[64] B64URL =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

/// Encode 32-byte SHA-256 digest into 43-char unpadded base64url (RFC 7636 §4.2).
void encodeBase64Url32(const ref ubyte[32] raw, out char[43] outChars) @nogc nothrow pure {
    size_t j = 0;
    for (size_t i = 0; i < 30; i += 3) {
        uint v = (cast(uint)raw[i] << 16) | (cast(uint)raw[i + 1] << 8) | cast(uint)raw[i + 2];
        outChars[j++] = B64URL[(v >> 18) & 0x3F];
        outChars[j++] = B64URL[(v >> 12) & 0x3F];
        outChars[j++] = B64URL[(v >> 6) & 0x3F];
        outChars[j++] = B64URL[v & 0x3F];
    }
    // Final 2 bytes (indices 30, 31) -> 3 base64url chars (no '=')
    uint tail = (cast(uint)raw[30] << 8) | cast(uint)raw[31];
    outChars[j++] = B64URL[(tail >> 10) & 0x3F];
    outChars[j++] = B64URL[(tail >> 4) & 0x3F];
    outChars[j++] = B64URL[(tail << 2) & 0x3F];
}

bool isValidPkceVerifier(const(char)[] verifier) @nogc nothrow pure {
    if (verifier.length < 43 || verifier.length > 128) return false;
    foreach (c; verifier) {
        bool ok = (c >= 'A' && c <= 'Z') ||
                  (c >= 'a' && c <= 'z') ||
                  (c >= '0' && c <= '9') ||
                  c == '-' || c == '.' || c == '_' || c == '~';
        if (!ok) return false;
    }
    return true;
}

bool ctEqual(const(char)[] a, const(char)[] b) @nogc nothrow pure {
    if (a.length != b.length) return false;
    ubyte diff = 0;
    for (size_t i = 0; i < a.length; i++) {
        diff |= cast(ubyte)(a[i] ^ b[i]);
    }
    return diff == 0;
}
