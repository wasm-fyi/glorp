module main;
import speck;
import simon;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong fnv1a64_mix(ulong h, const(ubyte)* data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

private bool verify_nsa_vectors() {
    ulong[2] key = [0x0f0e0d0c0b0a0908UL, 0x0706050403020100UL];
    ulong[2] out_blk;
    ulong[2] dec_blk;

    // Speck-128/128 (IACR 2013/404)
    ulong[2] speck_pt = [0x6c61766975716520UL, 0x7469206564616d20UL];
    Speck128Ctx sp_ctx;
    speck128_init(&sp_ctx, &key[0]);
    speck128_encrypt_block(&sp_ctx, &speck_pt[0], &out_blk[0]);
    if (out_blk[0] != 0xa65d985179783265UL || out_blk[1] != 0x7860fedf5c570d18UL) {
        return false;
    }
    speck128_decrypt_block(&sp_ctx, &out_blk[0], &dec_blk[0]);
    if (dec_blk[0] != speck_pt[0] || dec_blk[1] != speck_pt[1]) {
        return false;
    }

    // Simon-128/128 (IACR 2013/404)
    ulong[2] simon_pt = [0x6373656420737265UL, 0x6c6c657661727420UL];
    Simon128Ctx si_ctx;
    simon128_init(&si_ctx, &key[0]);
    simon128_encrypt_block(&si_ctx, &simon_pt[0], &out_blk[0]);
    if (out_blk[0] != 0x49681b1e1e54fe3fUL || out_blk[1] != 0x65aa832af84e0bbcUL) {
        return false;
    }
    simon128_decrypt_block(&si_ctx, &out_blk[0], &dec_blk[0]);
    if (dec_blk[0] != simon_pt[0] || dec_blk[1] != simon_pt[1]) {
        return false;
    }

    return true;
}

extern(C) ulong benchmark() {
    if (!verify_nsa_vectors()) return 0xDEAD000200000001UL;

    ulong checksum = 0xcbf29ce484222325UL;
    ulong[2] key;
    ubyte[512] pt;
    ubyte[512] ct1;
    ubyte[512] ct2;
    ubyte[512] dec;

    for (size_t round = 0; round < 96; round++) {
        key[0] = 0x9e3779b97f4a7c15UL ^ (cast(ulong)round * 0xbf58476d1ce4e5b9UL);
        key[1] = 0x517cc1b727220a95UL ^ (cast(ulong)round * 0x94d049bb133111ebUL);

        size_t len = 64 + ((round * 43) % 448);
        for (size_t i = 0; i < len; i++) {
            pt[i] = cast(ubyte)((i * 53 + round * 17 + 9) & 0xff);
        }

        Speck128Ctx sp;
        Simon128Ctx si;
        speck128_init(&sp, &key[0]);
        simon128_init(&si, &key[0]);

        // Cascade CTR encryption: Speck then Simon
        ulong n_hi = cast(ulong)round;
        ulong n_lo = 0x0102030405060708UL + cast(ulong)round;
        speck128_ctr_xor(&sp, n_hi, n_lo, &pt[0], &ct1[0], len);
        simon128_ctr_xor(&si, n_hi ^ 0xffUL, n_lo, &ct1[0], &ct2[0], len);

        // Cascade CTR decryption back to plaintext
        simon128_ctr_xor(&si, n_hi ^ 0xffUL, n_lo, &ct2[0], &dec[0], len);
        speck128_ctr_xor(&sp, n_hi, n_lo, &dec[0], &dec[0], len);

        for (size_t i = 0; i < len; i++) {
            if (dec[i] != pt[i]) return 0xDEAD000200000002UL;
        }

        // Also verify ECB block roundtrip on first 16 bytes
        ulong[2] blk_in;
        ulong[2] blk_mid;
        ulong[2] blk_out;
        const(ulong)* p64 = cast(const(ulong)*)&ct2[0];
        blk_in[0] = p64[0];
        blk_in[1] = p64[1];
        speck128_encrypt_block(&sp, &blk_in[0], &blk_mid[0]);
        simon128_encrypt_block(&si, &blk_mid[0], &blk_out[0]);
        simon128_decrypt_block(&si, &blk_out[0], &blk_mid[0]);
        speck128_decrypt_block(&sp, &blk_mid[0], &blk_out[0]);
        if (blk_out[0] != blk_in[0] || blk_out[1] != blk_in[1]) {
            return 0xDEAD000200000003UL;
        }

        checksum = fnv1a64_mix(checksum, &ct2[0], len);
        checksum = fnv1a64_mix(checksum, cast(const(ubyte)*)&blk_out[0], 16);
    }

    return checksum;
}
