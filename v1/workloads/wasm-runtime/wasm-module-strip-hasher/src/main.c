#include <stdint.h>
#include <string.h>
#include "glorp_shim.h"
#include "sha256.h"
#include "strip_hasher.h"

static size_t write_u32_leb(uint8_t *dst, uint32_t v) {
    size_t n = 0;
    do {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v != 0) b |= 0x80u;
        dst[n++] = b;
    } while (v != 0);
    return n;
}

static size_t write_u32_leb_pad(uint8_t *dst, uint32_t v, size_t width) {
    for (size_t i = 0; i < width; i++) {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (i + 1 < width) b |= 0x80u;
        dst[i] = b;
    }
    return width;
}

static size_t append_custom_section(uint8_t *dst, const char *name, uint64_t seed, size_t payload_bytes) {
    size_t nlen = strlen(name);
    uint8_t name_leb[5];
    size_t nleb_len = write_u32_leb(name_leb, (uint32_t)nlen);
    uint32_t sec_len = (uint32_t)(nleb_len + nlen + payload_bytes);

    size_t p = 0;
    dst[p++] = 0x00u;
    p += write_u32_leb(dst + p, sec_len);
    memcpy(dst + p, name_leb, nleb_len);
    p += nleb_len;
    memcpy(dst + p, name, nlen);
    p += nlen;
    uint64_t rng = seed;
    for (size_t i = 0; i < payload_bytes; i++) {
        dst[p++] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
    }
    return p;
}

/* Builds a deterministic Wasm module with optional debug custom sections & padded section lengths */
static size_t build_test_module(
    uint8_t *out,
    uint64_t seed,
    int inject_custom,
    int padded_sec_len,
    uint8_t code_tweak
) {
    static const uint8_t hdr[8] = {0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00};
    size_t p = 0;
    memcpy(out + p, hdr, 8);
    p += 8;

    if (inject_custom) {
        p += append_custom_section(out + p, "producers", seed ^ 0x1111u, 32);
    }

    /* Section 1: Type (i32, i32) -> i32 */
    static const uint8_t type_sec[] = {0x01, 0x60, 0x02, 0x7f, 0x7f, 0x01, 0x7f};
    out[p++] = 1;
    p += padded_sec_len ? write_u32_leb_pad(out + p, sizeof(type_sec), 4)
                        : write_u32_leb(out + p, sizeof(type_sec));
    memcpy(out + p, type_sec, sizeof(type_sec));
    p += sizeof(type_sec);

    /* Section 3: Function [0] */
    static const uint8_t func_sec[] = {0x01, 0x00};
    out[p++] = 3;
    p += write_u32_leb(out + p, sizeof(func_sec));
    memcpy(out + p, func_sec, sizeof(func_sec));
    p += sizeof(func_sec);

    if (inject_custom) {
        p += append_custom_section(out + p, ".debug_info", seed ^ 0x2222u, 96);
    }

    /* Section 7: Export "calc" -> func 0 */
    static const uint8_t exp_sec[] = {0x01, 0x04, 'c', 'a', 'l', 'c', 0x00, 0x00};
    out[p++] = 7;
    p += write_u32_leb(out + p, sizeof(exp_sec));
    memcpy(out + p, exp_sec, sizeof(exp_sec));
    p += sizeof(exp_sec);

    /* Section 10: Code */
    uint8_t code_sec[] = {
        0x01, 0x0b, 0x00,
        0x20, 0x00,
        0x20, 0x01,
        0x6a,
        0x41, (uint8_t)(code_tweak & 0x3fu),
        0x73,
        0x0b
    };
    out[p++] = 10;
    p += padded_sec_len ? write_u32_leb_pad(out + p, sizeof(code_sec), 5)
                        : write_u32_leb(out + p, sizeof(code_sec));
    memcpy(out + p, code_sec, sizeof(code_sec));
    p += sizeof(code_sec);

    if (inject_custom) {
        p += append_custom_section(out + p, "name", seed ^ 0x3333u, 64);
        p += append_custom_section(out + p, "sourceMappingURL", seed ^ 0x4444u, 40);
    }

    return p;
}

static int verify_sha256_kat(void) {
    /* NIST KAT: SHA-256("abc") = ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad */
    static const uint8_t expected[32] = {
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea,
        0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c,
        0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad
    };
    uint8_t digest[32];
    sha256_oneshot((const uint8_t *)"abc", 3, digest);
    return memcmp(digest, expected, 32) == 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_sha256_kat()) return 0xDEAD0001ULL;

    const size_t CAP = 8192;
    uint8_t *mod_a = (uint8_t *)glorp_malloc(CAP);
    uint8_t *mod_b = (uint8_t *)glorp_malloc(CAP);
    uint8_t *out_a = (uint8_t *)glorp_malloc(CAP);
    uint8_t *out_b = (uint8_t *)glorp_malloc(CAP);

    StripResult res_a, res_b;
    uint64_t acc = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 32; round++) {
        uint8_t tweak = (uint8_t)(round & 0x3fu);
        size_t len_a = build_test_module(mod_a, 0xA000u + round, 0, 0, tweak);
        size_t len_b = build_test_module(mod_b, 0xB000u + round * 17u, 1, 1, tweak);

        if (!wasm_strip_and_hash(mod_a, len_a, out_a, CAP, &res_a)) return 0xDEAD0002ULL;
        if (!wasm_strip_and_hash(mod_b, len_b, out_b, CAP, &res_b)) return 0xDEAD0003ULL;

        /* Stripping custom debug sections & normalizing LEB128 lengths MUST yield identical hashes */
        if (res_a.out_len != res_b.out_len) return 0xDEAD0004ULL;
        if (res_a.fnv64 != res_b.fnv64) return 0xDEAD0005ULL;
        if (memcmp(res_a.sha256, res_b.sha256, 32) != 0) return 0xDEAD0006ULL;
        if (memcmp(out_a, out_b, res_a.out_len) != 0) return 0xDEAD0007ULL;
        if (res_b.stripped_custom_sections != 4u) return 0xDEAD0008ULL;

        /* Semantic mutation must produce a different digest */
        size_t len_mut = build_test_module(mod_b, 0xC000u + round, 1, 0, (uint8_t)(tweak ^ 1u));
        if (!wasm_strip_and_hash(mod_b, len_mut, out_b, CAP, &res_b)) return 0xDEAD0009ULL;
        if (memcmp(res_a.sha256, res_b.sha256, 32) == 0) return 0xDEAD000AULL;

        acc = glorp_fnv1a64_u64(acc, res_a.fnv64);
        acc = glorp_fnv1a64_bytes(acc, res_a.sha256, 32);
        acc = glorp_fnv1a64_bytes(acc, res_b.sha256, 32);
        acc = glorp_fnv1a64_u64(acc, res_b.stripped_custom_bytes);
    }

    return acc;
}
