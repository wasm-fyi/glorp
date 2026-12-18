module main;
import ascon_perm;
import ascon_aead;

@nogc nothrow:

private ulong fnv1a64_mix(ulong h, const(ubyte)* data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

private bool eq_bytes(const(ubyte)* a, const(ubyte)* b, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

private bool verify_nist_vectors() {
    immutable ubyte[16] key = [
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F
    ];
    immutable ubyte[16] nonce = [
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F
    ];

    // KAT 1: empty PT, empty AD
    ubyte[16] tag;
    immutable ubyte[16] exp_tag1 = [
        0x4F, 0x9C, 0x27, 0x82, 0x11, 0xBE, 0xC9, 0x31,
        0x6B, 0xF6, 0x8F, 0x46, 0xEE, 0x8B, 0x2E, 0xC6
    ];
    ascon_aead128_encrypt(null, &tag[0], null, 0, null, 0, &nonce[0], &key[0]);
    if (!eq_bytes(&tag[0], &exp_tag1[0], 16)) return false;

    // KAT 2: empty PT, AD = 0x30
    ubyte[1] ad2 = [0x30];
    immutable ubyte[16] exp_tag2 = [
        0xCC, 0xCB, 0x67, 0x4F, 0xE1, 0x8A, 0x09, 0xA2,
        0x85, 0xD6, 0xAB, 0x11, 0xB3, 0x56, 0x75, 0xC0
    ];
    ascon_aead128_encrypt(null, &tag[0], null, 0, &ad2[0], 1, &nonce[0], &key[0]);
    if (!eq_bytes(&tag[0], &exp_tag2[0], 16)) return false;

    // KAT 3: PT = 20 21 22, empty AD
    ubyte[3] pt3 = [0x20, 0x21, 0x22];
    ubyte[3] ct3;
    ubyte[3] dec3;
    immutable ubyte[3] exp_ct3 = [0xE8, 0xC3, 0xDE];
    immutable ubyte[16] exp_tag3 = [
        0xAF, 0x8E, 0x12, 0x81, 0x6B, 0x8E, 0xDF, 0x39,
        0xAD, 0x15, 0x71, 0xA9, 0x49, 0x2B, 0x7C, 0xA2
    ];
    ascon_aead128_encrypt(&ct3[0], &tag[0], &pt3[0], 3, null, 0, &nonce[0], &key[0]);
    if (!eq_bytes(&ct3[0], &exp_ct3[0], 3)) return false;
    if (!eq_bytes(&tag[0], &exp_tag3[0], 16)) return false;
    if (!ascon_aead128_decrypt(&dec3[0], &ct3[0], 3, &tag[0], null, 0, &nonce[0], &key[0])) return false;
    if (!eq_bytes(&dec3[0], &pt3[0], 3)) return false;

    // Tamper check
    ct3[1] ^= 0x01;
    if (ascon_aead128_decrypt(&dec3[0], &ct3[0], 3, &tag[0], null, 0, &nonce[0], &key[0])) return false;

    // Ascon-Hash256 KAT: 0x00, 0x01, 0x02
    ubyte[3] hmsg = [0x00, 0x01, 0x02];
    ubyte[32] digest;
    immutable ubyte[32] exp_hash = [
        0x26, 0x5A, 0xB8, 0x9A, 0x60, 0x9F, 0x5A, 0x05,
        0xDC, 0xA5, 0x7E, 0x83, 0xFB, 0xBA, 0x70, 0x0F,
        0x9A, 0x2D, 0x2C, 0x42, 0x11, 0xBA, 0x4C, 0xC9,
        0xF0, 0xA1, 0xA3, 0x69, 0xE1, 0x7B, 0x91, 0x5C
    ];
    AsconHash256 hasher;
    ascon_hash256_init(&hasher);
    ascon_hash256_update(&hasher, &hmsg[0], 3);
    ascon_hash256_final(&hasher, &digest[0]);
    if (!eq_bytes(&digest[0], &exp_hash[0], 32)) return false;

    return true;
}

extern(C) ulong benchmark() {
    if (!verify_nist_vectors()) return 0;

    ulong checksum = 0xcbf29ce484222325UL;
    ubyte[16] key;
    ubyte[16] nonce;
    ubyte[256] pt;
    ubyte[256] ct;
    ubyte[256] dec;
    ubyte[64] ad;
    ubyte[16] tag;
    ubyte[32] digest;

    for (size_t round = 0; round < 128; round++) {
        for (size_t i = 0; i < 16; i++) {
            key[i] = cast(ubyte)((round * 31 + i * 17 + 7) & 0xff);
            nonce[i] = cast(ubyte)((round * 19 + i * 23 + 11) & 0xff);
        }
        size_t pt_len = (round * 29 + 3) % 256;
        size_t ad_len = (round * 13 + 5) % 64;
        for (size_t i = 0; i < pt_len; i++) {
            pt[i] = cast(ubyte)((i * 71 + round * 37 + 9) & 0xff);
        }
        for (size_t i = 0; i < ad_len; i++) {
            ad[i] = cast(ubyte)((i * 43 + round * 11 + 3) & 0xff);
        }

        ascon_aead128_encrypt(&ct[0], &tag[0], &pt[0], pt_len, &ad[0], ad_len, &nonce[0], &key[0]);
        checksum = fnv1a64_mix(checksum, &ct[0], pt_len);
        checksum = fnv1a64_mix(checksum, &tag[0], 16);

        if (!ascon_aead128_decrypt(&dec[0], &ct[0], pt_len, &tag[0], &ad[0], ad_len, &nonce[0], &key[0])) {
            return 0;
        }
        if (!eq_bytes(&dec[0], &pt[0], pt_len)) return 0;

        // Also hash associated data + ciphertext + tag with streaming Ascon-Hash256
        AsconHash256 h;
        ascon_hash256_init(&h);
        ascon_hash256_update(&h, &ad[0], ad_len);
        ascon_hash256_update(&h, &ct[0], pt_len);
        ascon_hash256_update(&h, &tag[0], 16);
        ascon_hash256_final(&h, &digest[0]);
        checksum = fnv1a64_mix(checksum, &digest[0], 32);

        if ((round & 7) == 0 && pt_len > 0) {
            ct[pt_len >> 1] ^= 0x20;
            if (ascon_aead128_decrypt(&dec[0], &ct[0], pt_len, &tag[0], &ad[0], ad_len, &nonce[0], &key[0])) {
                return 0;
            }
            checksum ^= 0x9e3779b97f4a7c15UL;
        }
    }

    return checksum;
}
