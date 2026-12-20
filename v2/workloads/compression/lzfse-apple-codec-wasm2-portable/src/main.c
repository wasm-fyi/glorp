#include "lzfse.h"

static uint32_t gen_mixed_payload(uint8_t *buf, uint32_t cap, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t pos = 0;

    /* Part 1 (0..2048): Compressible structured text/JSON (triggers bvx2 FSE) */
    static const char *fields[] = {
        "{\"svc\":\"lzfse\",\"mode\":\"fse\",\"blk\":",
        "{\"svc\":\"lzvn\",\"mode\":\"fast\",\"blk\":",
    };
    while (pos + 64u < 2048u && pos + 64u < cap) {
        uint64_t r = glorp_splitmix64(&rng);
        const char *f = fields[r & 1u];
        for (uint32_t j = 0; f[j]; j++) buf[pos++] = (uint8_t)f[j];
        buf[pos++] = (uint8_t)('0' + ((r >> 2) % 10u));
        buf[pos++] = '}';
        buf[pos++] = '\n';
    }

    /* Part 2 (2048..3072): Medium binary records (triggers bvxn LZVN) */
    uint32_t p2_end = pos + 1024u;
    if (p2_end > cap) p2_end = cap;
    while (pos + 16u <= p2_end) {
        uint64_t r = glorp_splitmix64(&rng);
        for (uint32_t k = 0; k < 8u; k++) buf[pos++] = (uint8_t)(0x40u + (k & 3u));
        for (uint32_t k = 0; k < 8u; k++) buf[pos++] = (uint8_t)((r >> (k * 4u)) & 0x0Fu);
    }

    /* Part 3 (3072..5120): Repetitive ARM64-like instruction stream (triggers bvx2 FSE) */
    uint32_t p3_end = pos + 2048u;
    if (p3_end > cap) p3_end = cap;
    while (pos + 8u <= p3_end) {
        uint64_t r = glorp_splitmix64(&rng);
        buf[pos++] = 0xFDu; buf[pos++] = 0x7Bu; buf[pos++] = (uint8_t)(0xA8u + (r & 3u)); buf[pos++] = 0xA9u;
        buf[pos++] = (uint8_t)(0xE0u + ((r >> 2) & 7u)); buf[pos++] = 0x03u; buf[pos++] = 0x00u; buf[pos++] = 0x91u;
    }

    /* Part 4: High-entropy incompressible chunk (triggers bvx- raw fallback) */
    uint32_t p4_end = pos + 512u;
    if (p4_end > cap) p4_end = cap;
    while (pos < p4_end) {
        uint64_t r = glorp_splitmix64(&rng);
        for (uint32_t k = 0; k < 8u && pos < p4_end; k++) {
            buf[pos++] = (uint8_t)((r >> (k * 8u)) & 0xFFu);
        }
    }

    return pos;
}

__attribute__((visibility("default"))) uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    for (uint32_t run = 0; run < 2u; run++) {
        uint32_t cap = 6144u;
        uint8_t *src = (uint8_t *)glorp_malloc(cap);
        uint32_t src_len = gen_mixed_payload(src, cap, 0xAF5E202600010000ULL + run);

        uint8_t *comp = (uint8_t *)glorp_malloc(cap * 2u + 512u);
        uint32_t comp_len = lzfse_encode_blocks(src, src_len, comp, cap * 2u + 512u);
        if (comp_len == 0u || comp_len >= src_len) {
            return 0xDEAD0001ULL ^ run;
        }

        uint8_t *dec = (uint8_t *)glorp_malloc(src_len + 16u);
        uint32_t dec_len = lzfse_decode_blocks(comp, comp_len, dec, src_len + 16u);
        if (dec_len != src_len || memcmp(src, dec, src_len) != 0) {
            return 0xDEAD0002ULL ^ run;
        }

        uint64_t h_comp = XXH64(comp, comp_len, 0x123456789ABCDEF0ULL);
        uint64_t h_dec = XXH64(dec, dec_len, 0xFEDCBA9876543210ULL);
        checksum = glorp_fnv1a64_u64(checksum, h_comp);
        checksum = glorp_fnv1a64_u64(checksum, h_dec);
        checksum = glorp_fnv1a64_u64(checksum, comp_len);
    }
    return checksum;
}
