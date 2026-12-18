module main;
import aes;
import cmac;
import siv;

fn ulong fnv1a_mix(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn bool eq_bytes(char* a, char* b, usz n) {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn bool verify_rfc_vectors() {
    // RFC 4493 AES-128-CMAC key
    char[16] cmac_key = {
        0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6,
        0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c
    };
    Aes128Ctx cmac_ctx;
    aes::aes128_init(&cmac_ctx, &cmac_key[0]);

    char[16] tag;
    char[16] exp_m0 = {
        0xbb, 0x1d, 0x69, 0x29, 0xe9, 0x59, 0x37, 0x28,
        0x7f, 0xa3, 0x7d, 0x12, 0x9b, 0x75, 0x67, 0x46
    };
    cmac::aes128_cmac(&cmac_ctx, null, 0, &tag[0]);
    if (!eq_bytes(&tag[0], &exp_m0[0], 16)) return false;

    char[16] m16 = {
        0x6b, 0xc1, 0xbe, 0xe2, 0x2e, 0x40, 0x9f, 0x96,
        0xe9, 0x3d, 0x7e, 0x11, 0x73, 0x93, 0x17, 0x2a
    };
    char[16] exp_m16 = {
        0x07, 0x0a, 0x16, 0xb4, 0x6b, 0x4d, 0x41, 0x44,
        0xf7, 0x9b, 0xdd, 0x9d, 0xd0, 0x4a, 0x28, 0x7c
    };
    cmac::aes128_cmac(&cmac_ctx, &m16[0], 16, &tag[0]);
    if (!eq_bytes(&tag[0], &exp_m16[0], 16)) return false;

    char[40] m40 = {
        0x6b, 0xc1, 0xbe, 0xe2, 0x2e, 0x40, 0x9f, 0x96,
        0xe9, 0x3d, 0x7e, 0x11, 0x73, 0x93, 0x17, 0x2a,
        0xae, 0x2d, 0x8a, 0x57, 0x1e, 0x03, 0xac, 0x9c,
        0x9e, 0xb7, 0x6f, 0xac, 0x45, 0xaf, 0x8e, 0x51,
        0x30, 0xc8, 0x1c, 0x46, 0xa3, 0x5c, 0xe4, 0x11
    };
    char[16] exp_m40 = {
        0xdf, 0xa6, 0x67, 0x47, 0xde, 0x9a, 0xe6, 0x30,
        0x30, 0xca, 0x32, 0x61, 0x14, 0x97, 0xc8, 0x27
    };
    cmac::aes128_cmac(&cmac_ctx, &m40[0], 40, &tag[0]);
    if (!eq_bytes(&tag[0], &exp_m40[0], 16)) return false;

    // RFC 5297 Appendix A.1 Deterministic Authenticated Encryption
    char[32] siv_key = {
        0xff, 0xfe, 0xfd, 0xfc, 0xfb, 0xfa, 0xf9, 0xf8,
        0xf7, 0xf6, 0xf5, 0xf4, 0xf3, 0xf2, 0xf1, 0xf0,
        0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7,
        0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe, 0xff
    };
    char[24] ad1 = {
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
        0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27
    };
    char[14] pt1 = {
        0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88,
        0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee
    };
    char[16] exp_iv = {
        0x85, 0x63, 0x2d, 0x07, 0xc6, 0xe8, 0xf3, 0x7f,
        0x95, 0x0a, 0xcd, 0x32, 0x0a, 0x2e, 0xcc, 0x93
    };
    char[14] exp_ct = {
        0x40, 0xc0, 0x2b, 0x96, 0x90, 0xc4, 0xdc, 0x04,
        0xda, 0xef, 0x7f, 0x6a, 0xfe, 0x5c
    };

    SivCtx sc;
    siv::siv_init(&sc, &siv_key[0]);
    char*[1] ads = { &ad1[0] };
    usz[1] ad_lens = { 24 };
    char[16] iv;
    char[14] ct;
    char[14] dec;

    siv::siv_encrypt(&sc, &ads[0], &ad_lens[0], 1, &pt1[0], 14, &iv[0], &ct[0]);
    if (!eq_bytes(&iv[0], &exp_iv[0], 16)) return false;
    if (!eq_bytes(&ct[0], &exp_ct[0], 14)) return false;
    if (!siv::siv_decrypt(&sc, &ads[0], &ad_lens[0], 1, &iv[0], &ct[0], 14, &dec[0])) return false;
    if (!eq_bytes(&dec[0], &pt1[0], 14)) return false;

    ct[5] ^= 0x01;
    if (siv::siv_decrypt(&sc, &ads[0], &ad_lens[0], 1, &iv[0], &ct[0], 14, &dec[0])) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_rfc_vectors()) return 0;

    ulong checksum = 0xcbf29ce484222325;
    char[32] key;
    char[512] pt;
    char[512] ct;
    char[512] dec;
    char[64] ad_buf0;
    char[48] ad_buf1;
    char[32] ad_buf2;
    char[16] iv;

    for (usz round = 0; round < 64; round++) {
        for (usz i = 0; i < 32; i++) {
            key[i] = (char)((round * 37 + i * 13 + 7) & 0xff);
        }
        usz pt_len = (round * 29 + 5) % 512;
        for (usz i = 0; i < pt_len; i++) {
            pt[i] = (char)((i * 73 + round * 19 + 3) & 0xff);
        }
        for (usz i = 0; i < 64; i++) ad_buf0[i] = (char)((i * 11 + round) & 0xff);
        for (usz i = 0; i < 48; i++) ad_buf1[i] = (char)((i * 23 + round * 3) & 0xff);
        for (usz i = 0; i < 32; i++) ad_buf2[i] = (char)((i * 41 + round * 5) & 0xff);

        usz num_ad = round & 3;
        char*[3] ad_ptrs = { &ad_buf0[0], &ad_buf1[0], &ad_buf2[0] };
        usz[3] ad_lens = { (round * 7) % 64 + 1, (round * 5) % 48, (round * 3) % 32 + 1 };

        SivCtx ctx;
        siv::siv_init(&ctx, &key[0]);
        siv::siv_encrypt(&ctx, &ad_ptrs[0], &ad_lens[0], num_ad, &pt[0], pt_len, &iv[0], &ct[0]);

        checksum = fnv1a_mix(checksum, &iv[0], 16);
        checksum = fnv1a_mix(checksum, &ct[0], pt_len);

        bool ok = siv::siv_decrypt(&ctx, &ad_ptrs[0], &ad_lens[0], num_ad, &iv[0], &ct[0], pt_len, &dec[0]);
        if (!ok || !eq_bytes(&dec[0], &pt[0], pt_len)) return 0;

        // Verify tamper rejection every 4th round
        if ((round & 3) == 0 && pt_len > 0) {
            ct[pt_len >> 1] ^= 0x80;
            bool tampered_ok = siv::siv_decrypt(&ctx, &ad_ptrs[0], &ad_lens[0], num_ad, &iv[0], &ct[0], pt_len, &dec[0]);
            if (tampered_ok) return 0;
            checksum ^= 0x9e3779b97f4a7c15;
        }
    }

    return checksum;
}
