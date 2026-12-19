module main;

import aes;
import ocb3;

ocb3::Ocb3Ctx g_ctx;
char[8192] g_pt;
char[8192] g_ct;
char[8192] g_dec;
char[512] g_ad;

fn ulong fnv1a_bytes(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

// Implement memcpy/memset using volatile or byte loops only as fallback if LLVM emits a call;
// With -mbulk-memory, LLVM lowers memcpy/memset intrinsics to memory.copy / memory.fill.
fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int c, usz n) @export("memset") {
    char* d = (char*)dst;
    char v = (char)c;
    for (usz i = 0; i < n; i++) {
        d[i] = v;
    }
    return dst;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;
    ulong rng = 0x72530cb3a35128;

    // 1. FIPS 197 Appendix B AES-128 Known-Answer Test
    char[16] fips_key = {
        0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,
        0x08,0x09,0x0a,0x0b,0x0c,0x0d,0x0e,0x0f
    };
    char[16] fips_pt = {
        0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,
        0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff
    };
    char[16] fips_expected = {
        0x69,0xc4,0xe0,0xd8,0x6a,0x7b,0x04,0x30,
        0xd8,0xcd,0xb7,0x80,0x70,0xb4,0xc5,0x5a
    };
    aes::Aes128Key fk;
    aes::aes128_init(&fk, &fips_key[0]);
    char[16] fips_ct;
    char[16] fips_dec;
    aes::aes128_encrypt_block(&fk, &fips_pt[0], &fips_ct[0]);
    aes::aes128_decrypt_block(&fk, &fips_ct[0], &fips_dec[0]);
    uint kat_ok = 1;
    for (int i = 0; i < 16; i++) {
        if (fips_ct[i] != fips_expected[i] || fips_dec[i] != fips_pt[i]) {
            kat_ok = 0;
        }
    }
    h = fnv1a_u64(h, (ulong)kat_ok);
    h = fnv1a_bytes(h, &fips_ct[0], 16);

    // 2. Multi-message RFC 7253 AES-128-OCB3 encryption, single-pass checksum & decryption
    usz[6] msg_lens = { 0, 13, 64, 527, 2048, 8192 };
    usz[6] ad_lens  = { 0, 7, 16, 45, 128, 300 };

    char[16] key;
    char[12] nonce;
    char[16] tag;

    for (int round = 0; round < 6; round++) {
        for (int i = 0; i < 16; i += 8) {
            ulong v = splitmix64(&rng);
            for (int b = 0; b < 8; b++) key[i + b] = (char)((v >> (b * 8)) & 0xff);
        }
        for (int i = 0; i < 12; i++) {
            nonce[i] = (char)(splitmix64(&rng) & 0xff);
        }

        usz plen = msg_lens[round];
        usz alen = ad_lens[round];

        for (usz i = 0; i < plen; i++) {
            g_pt[i] = (char)((splitmix64(&rng) >> 16) & 0xff);
        }
        for (usz i = 0; i < alen; i++) {
            g_ad[i] = (char)((splitmix64(&rng) >> 24) & 0xff);
        }

        ocb3::ocb3_init(&g_ctx, &key[0], &aes::aes128_encrypt_block, &aes::aes128_decrypt_block);
        ocb3::ocb3_encrypt(&g_ctx, &nonce[0], 12, &g_ad[0], alen, &g_pt[0], plen, &g_ct[0], &tag[0]);

        h = fnv1a_bytes(h, &g_ct[0], plen);
        h = fnv1a_bytes(h, &tag[0], 16);

        int dec_ok = ocb3::ocb3_decrypt(&g_ctx, &nonce[0], 12, &g_ad[0], alen, &g_ct[0], plen, &tag[0], &g_dec[0]);
        uint match = (dec_ok == 1) ? 1 : 0;
        for (usz i = 0; i < plen; i++) {
            if (g_dec[i] != g_pt[i]) match = 0;
        }
        h = fnv1a_u64(h, (ulong)match);

        // Verify tampered tag fails authentication
        tag[0] ^= 0x01;
        int tamper_ok = ocb3::ocb3_decrypt(&g_ctx, &nonce[0], 12, &g_ad[0], alen, &g_ct[0], plen, &tag[0], &g_dec[0]);
        h = fnv1a_u64(h, (ulong)(tamper_ok == 0 ? 1 : 0));
    }

    // 3. Repeated 4-block bulk throughput pass on 8192 bytes (4 iterations)
    for (int iter = 0; iter < 4; iter++) {
        nonce[11] = (char)(nonce[11] + 1);
        ocb3::ocb3_encrypt(&g_ctx, &nonce[0], 12, &g_ad[0], 256, &g_pt[0], 8192, &g_ct[0], &tag[0]);
        h = fnv1a_bytes(h, &tag[0], 16);
        h = fnv1a_bytes(h, &g_ct[iter * 64], 64);
    }

    return h;
}
