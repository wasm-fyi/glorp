module speck;

@nogc nothrow:

pragma(inline, true)
private ulong ror64(ulong x, uint r) {
    return (x >> r) | (x << (64 - r));
}

pragma(inline, true)
private ulong rol64(ulong x, uint r) {
    return (x << r) | (x >> (64 - r));
}

struct Speck128Ctx {
    ulong[32] rk;
}

void speck128_init(Speck128Ctx* ctx, const(ulong)* key) {
    ulong b = key[0];
    ulong a = key[1];
    ctx.rk[0] = a;
    for (ulong i = 0; i < 31; i++) {
        b = (ror64(b, 8) + a) ^ i;
        a = rol64(a, 3) ^ b;
        ctx.rk[cast(size_t)(i + 1)] = a;
    }
}

void speck128_encrypt_block(const(Speck128Ctx)* ctx, const(ulong)* pt, ulong* ct) {
    ulong x = pt[0];
    ulong y = pt[1];
    for (size_t i = 0; i < 32; i++) {
        x = (ror64(x, 8) + y) ^ ctx.rk[i];
        y = rol64(y, 3) ^ x;
    }
    ct[0] = x;
    ct[1] = y;
}

void speck128_decrypt_block(const(Speck128Ctx)* ctx, const(ulong)* ct, ulong* pt) {
    ulong x = ct[0];
    ulong y = ct[1];
    for (size_t i = 32; i > 0; i--) {
        y = ror64(y ^ x, 3);
        x = rol64((x ^ ctx.rk[i - 1]) - y, 8);
    }
    pt[0] = x;
    pt[1] = y;
}

void speck128_ctr_xor(const(Speck128Ctx)* ctx, ulong nonce_hi, ulong nonce_lo, const(ubyte)* src, ubyte* dst, size_t len) {
    ulong[2] ctr;
    ulong[2] stream;
    ctr[0] = nonce_hi;
    ctr[1] = nonce_lo;
    size_t off = 0;
    while (off < len) {
        speck128_encrypt_block(ctx, &ctr[0], &stream[0]);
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
