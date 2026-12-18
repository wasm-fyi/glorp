module main;
import blake2b;
import blamka;
import argon2id;

extern(C) @nogc nothrow:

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

private bool verify_rfc9106_vector() {
    ubyte[32] pwd;
    ubyte[16] salt;
    ubyte[8] secret;
    ubyte[12] ad;
    for (size_t i = 0; i < 32; i++) pwd[i] = 0x01;
    for (size_t i = 0; i < 16; i++) salt[i] = 0x02;
    for (size_t i = 0; i < 8; i++)  secret[i] = 0x03;
    for (size_t i = 0; i < 12; i++) ad[i] = 0x04;

    Argon2idConfig cfg;
    cfg.lanes = 4;
    cfg.mem_kib = 32;
    cfg.passes = 3;
    cfg.tag_len = 32;

    ubyte[32] tag;
    if (!argon2id_derive(&tag[0], &cfg, &pwd[0], 32, &salt[0], 16, &secret[0], 8, &ad[0], 12)) {
        return false;
    }

    immutable ubyte[32] exp_tag = [
        0x0d, 0x64, 0x0d, 0xf5, 0x8d, 0x78, 0x76, 0x6c,
        0x08, 0xc0, 0x37, 0xa3, 0x4a, 0x8b, 0x53, 0xc9,
        0xd0, 0x1e, 0xf0, 0x45, 0x2d, 0x75, 0xb6, 0x5e,
        0xb5, 0x25, 0x20, 0xe9, 0x6b, 0x01, 0xe6, 0x59
    ];
    return eq_bytes(&tag[0], &exp_tag[0], 32);
}

ulong benchmark() {
    if (!verify_rfc9106_vector()) return 0;

    ulong checksum = 0xcbf29ce484222325UL;

    immutable Argon2idConfig[4] configs = [
        Argon2idConfig(2, 128, 3, 32),
        Argon2idConfig(4, 256, 2, 64),
        Argon2idConfig(2, 512, 2, 32),
        Argon2idConfig(1,  64, 4, 48)
    ];

    ubyte[64] pwd;
    ubyte[32] salt;
    ubyte[16] secret;
    ubyte[24] ad;
    ubyte[64] tag;

    for (size_t c = 0; c < 4; c++) {
        size_t pwd_len = 16 + c * 11;
        size_t salt_len = 16 + (c & 1) * 8;
        size_t sec_len = (c & 1) != 0 ? 12 : 0;
        size_t ad_len = (c & 2) != 0 ? 20 : 0;

        for (size_t i = 0; i < pwd_len; i++) pwd[i] = cast(ubyte)((c * 43 + i * 19 + 5) & 0xff);
        for (size_t i = 0; i < salt_len; i++) salt[i] = cast(ubyte)((c * 29 + i * 31 + 7) & 0xff);
        for (size_t i = 0; i < sec_len; i++) secret[i] = cast(ubyte)((c * 13 + i * 41 + 3) & 0xff);
        for (size_t i = 0; i < ad_len; i++) ad[i] = cast(ubyte)((c * 17 + i * 53 + 11) & 0xff);

        if (!argon2id_derive(
            &tag[0],
            &configs[c],
            &pwd[0], pwd_len,
            &salt[0], salt_len,
            sec_len > 0 ? &secret[0] : null, sec_len,
            ad_len > 0 ? &ad[0] : null, ad_len
        )) {
            return 0;
        }
        checksum = fnv1a64_mix(checksum, &tag[0], configs[c].tag_len);
    }

    return checksum;
}
