#include "lzend.hpp"

static uint32_t gen_corpus(uint8_t *buf, uint32_t max_len, int kind, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t pos = 0;
    if (kind == 0) {
        // Repetitive structured log / JSON lines
        static const char *keys[] = {"\"svc\":\"auth\",", "\"svc\":\"edge\",", "\"svc\":\"kv\",", "\"svc\":\"db\","};
        static const char *sts[] = {"\"ok\":1,", "\"ok\":0,", "\"lat\":12,", "\"lat\":48,"};
        for (uint32_t i = 0; pos + 64u < max_len; i++) {
            uint64_t r = glorp_splitmix64(&rng);
            const char *k = keys[r & 3u];
            const char *s = sts[(r >> 2) & 3u];
            buf[pos++] = '{';
            for (uint32_t j = 0; k[j]; j++) buf[pos++] = (uint8_t)k[j];
            for (uint32_t j = 0; s[j]; j++) buf[pos++] = (uint8_t)s[j];
            buf[pos++] = (uint8_t)('0' + (i % 10u));
            buf[pos++] = '}';
            buf[pos++] = '\n';
        }
    } else {
        // Grammar-rich Fibonacci/motif DNA sequence (ideal for LZ-End!)
        static const uint8_t *motifs[] = {
            (const uint8_t *)"ACGTACGTAGCT",
            (const uint8_t *)"GATTACAGATTA",
            (const uint8_t *)"CCGGTTAACCGG",
            (const uint8_t *)"TTTTAAAACCCC",
        };
        while (pos + 24u < max_len) {
            uint64_t r = glorp_splitmix64(&rng);
            const uint8_t *m = motifs[r & 3u];
            for (uint32_t j = 0; j < 12u; j++) buf[pos++] = m[j];
            if ((r & 15u) == 0) buf[pos++] = (uint8_t)('A' + ((r >> 4) & 3u));
        }
    }
    return pos;
}

extern "C" __attribute__((visibility("default"))) uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x12E0D77020260001ULL;
    uint64_t checksum = glorp_fnv1a64_init();

    for (int kind = 0; kind < 2; kind++) {
        uint32_t cap = 4096u;
        uint8_t *text = (uint8_t *)glorp_malloc(cap);
        uint32_t n = gen_corpus(text, cap, kind, 0xA1B2C3D400000000ULL | (uint64_t)kind);

        RevSuffixIndex idx;
        build_rev_suffix_index(text, n, &idx);

        uint32_t num_phrases = lzend_compress(text, n, &idx);
        if (num_phrases == 0 || num_phrases >= n) {
            return 0xDEAD0001ULL ^ (uint64_t)kind;
        }

        // 1. Full decompression check
        uint8_t *dec = (uint8_t *)glorp_malloc(n);
        lzend_decompress_all(num_phrases, dec, n);
        if (memcmp(text, dec, n) != 0) {
            return 0xDEAD0002ULL ^ (uint64_t)kind;
        }

        // 2. Random-access substring extraction directly from isolated $phrase_mem
        uint8_t sub_buf[128];
        for (uint32_t q = 0; q < 256u; q++) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t sub_len = 8u + (uint32_t)(r & 63u);
            uint32_t start = (uint32_t)(glorp_splitmix64(&rng) % (n - sub_len));
            lzend_extract_substr(num_phrases, start, sub_len, sub_buf);
            if (memcmp(text + start, sub_buf, sub_len) != 0) {
                return 0xDEAD0003ULL ^ (uint64_t)q;
            }
            checksum = glorp_fnv1a64_u64(checksum, XXH64(sub_buf, sub_len, r));
        }

        uint64_t h_full = XXH64(dec, n, 0x9E3779B97F4A7C15ULL);
        checksum = glorp_fnv1a64_u64(checksum, h_full);
        checksum = glorp_fnv1a64_u64(checksum, num_phrases);
    }

    return checksum;
}
