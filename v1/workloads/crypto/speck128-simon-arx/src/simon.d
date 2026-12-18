module simon;

@nogc nothrow:

pragma(inline, true)
private ulong ror64(ulong x, uint r) {
    return (x >> r) | (x << (64 - r));
}

pragma(inline, true)
private ulong rol64(ulong x, uint r) {
    return (x << r) | (x >> (64 - r));
}

// z2 bit sequence (62-bit period, bit 0 at LSB)
private immutable ulong Z2_BITS = 0x3369F885192C0EF5UL;
// Wait: let's verify exact bit ordering vs z2_str:
// z2_str = "10101111011100000011010010011000101000010001111110010110110011"
// Put bit i at bit position i of a 62-bit integer:
private immutable ubyte[62] Z2 = [
    1,0,1,0,1,1,1,1,0,1,1,1,0,0,0,0,
    0,0,1,1,0,1,0,0,1,0,0,1,1,0,0,0,
    1,0,1,0,0,0,0,1,0,0,0,1,1,1,1,1,
    1,0,0,1,0,1,1,0,1,1,0,0,1,1
];

struct Simon128Ctx {
    ulong[68] rk;
}

void simon128_init(Simon128Ctx* ctx, const(ulong)* key) {
    ctx.rk[0] = key[1];
    ctx.rk[1] = key[0];
    for (size_t i = 2; i < 68; i++) {
        ulong tmp = ror64(ctx.rk[i - 1], 3);
        tmp ^= ror64(tmp, 1);
        ulong zbit = cast(ulong)Z2[(i - 2) % 62];
        ctx.rk[i] = (~ctx.rk[i - 2]) ^ tmp ^ zbit ^ 3UL;
    }
}

void simon128_encrypt_block(const(Simon128Ctx)* ctx, const(ulong)* pt, ulong* ct) {
    ulong x = pt[0];
    ulong y = pt[1];
    for (size_t i = 0; i < 68; i++) {
        ulong tmp = x;
        x = y ^ (rol64(x, 1) & rol64(x, 8)) ^ rol64(x, 2) ^ ctx.rk[i];
        y = tmp;
    }
    ct[0] = x;
    ct[1] = y;
}

void simon128_decrypt_block(const(Simon128Ctx)* ctx, const(ulong)* ct, ulong* pt) {
    ulong x = ct[0];
    ulong y = ct[1];
    for (size_t i = 68; i > 0; i--) {
        ulong tmp = y;
        y = x ^ (rol64(y, 1) & rol64(y, 8)) ^ rol64(y, 2) ^ ctx.rk[i - 1];
        x = tmp;
    }
    pt[0] = x;
    pt[1] = y;
}

void simon128_ctr_xor(const(Simon128Ctx)* ctx, ulong nonce_hi, ulong nonce_lo, const(ubyte)* src, ubyte* dst, size_t len) {
    ulong[2] ctr;
    ulong[2] stream;
    ctr[0] = nonce_hi;
    ctr[1] = nonce_lo;
    size_t off = 0;
    while (off < len) {
        simon128_encrypt_block(ctx, &ctr[0], &stream[0]);
        size_t take = len - off;
        if (take > 16) take = 16;
        const(ubyte)* ks = cast(const(ubyte)*)&stream[0];
        for (size_t j = 0; j < take; j++) {
            dst[off + j] = src[off + j] ^ ks[j];
        }
        off += take;
        ctr[1]++;
        if (ctr[1] == 0) ctr[0]++;
    }
}
