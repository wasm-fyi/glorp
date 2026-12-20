#include <stdint.h>
#include "mtf.h"

#define BLOCK_SIZE 4096u
#define NUM_BLOCKS 4u

static uint8_t g_input[BLOCK_SIZE];
static uint8_t g_encoded[BLOCK_SIZE];
static uint8_t g_decoded[BLOCK_SIZE];

static uint32_t xorshift32(uint32_t *state) {
    uint32_t x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x;
    return x;
}

static void generate_block(uint8_t *buf, uint32_t len, uint32_t block_id) {
    uint32_t rng = 0x9E3779B9u * (block_id + 1u);
    static const uint8_t vocab[8] = {'a', 'b', 'c', 'e', 'i', 'n', 'r', 't'};

    uint32_t i = 0u;
    while (i < len) {
        if (block_id == 0u) {
            /* Clustered symbol runs mimicking BWT output */
            uint8_t sym = vocab[(xorshift32(&rng) >> 4) & 7u];
            uint32_t run = 1u + (xorshift32(&rng) & 15u);
            for (uint32_t k = 0u; k < run && i < len; ++k) {
                buf[i++] = sym;
            }
        } else if (block_id == 1u) {
            /* Locally oscillating small alphabet */
            uint32_t phase = (i >> 6) & 31u;
            uint8_t base = (uint8_t)('A' + phase);
            buf[i++] = (uint8_t)(base + (xorshift32(&rng) & 3u));
        } else if (block_id == 2u) {
            /* Byte-level transition across all 256 symbols with local repeats */
            uint8_t s = (uint8_t)((i >> 4) & 0xFFu);
            buf[i++] = (xorshift32(&rng) & 3u) == 0u ? (uint8_t)(s ^ 1u) : s;
        } else {
            /* Structured repeating 16-byte record */
            static const char tmpl[17] = "MTF256_TEST_0123";
            buf[i] = (uint8_t)tmpl[i & 15u];
            ++i;
        }
    }
}

static uint32_t crc32_update(uint32_t crc, const uint8_t *data, uint32_t len) {
    uint32_t c = ~crc;
    for (uint32_t i = 0u; i < len; ++i) {
        c ^= (uint32_t)data[i];
        for (int b = 0; b < 8; ++b) {
            uint32_t mask = (uint32_t)(-(int32_t)(c & 1u));
            c = (c >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~c;
}

static uint64_t fnv1a_update(uint64_t h, const uint8_t *data, uint32_t len) {
    for (uint32_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    uint32_t enc_crc = 0u;
    uint32_t dec_crc = 0u;
    uint64_t enc_fnv = 14695981039346656037ULL;
    uint64_t dec_fnv = 14695981039346656037ULL;
    uint64_t stat_acc = 0ULL;

    for (uint32_t b = 0u; b < NUM_BLOCKS; ++b) {
        generate_block(g_input, BLOCK_SIZE, b);

        mtf_stats_t stats = {0u, 0u};
        mtf_encode(g_input, g_encoded, BLOCK_SIZE, &stats);

        for (uint32_t i = 0u; i < BLOCK_SIZE; ++i) {
            g_decoded[i] = 0x55u;
        }
        mtf_decode(g_encoded, g_decoded, BLOCK_SIZE);

        for (uint32_t i = 0u; i < BLOCK_SIZE; ++i) {
            if (g_decoded[i] != g_input[i]) {
                return 0xDEAD000100000000ULL | ((uint64_t)b << 16) | (uint64_t)i;
            }
        }

        enc_crc = crc32_update(enc_crc, g_encoded, BLOCK_SIZE);
        dec_crc = crc32_update(dec_crc, g_decoded, BLOCK_SIZE);
        enc_fnv = fnv1a_update(enc_fnv, g_encoded, BLOCK_SIZE);
        dec_fnv = fnv1a_update(dec_fnv, g_decoded, BLOCK_SIZE);
        stat_acc += ((uint64_t)stats.zero_count << 20) ^ (uint64_t)stats.small_count;
    }

    uint64_t digest = enc_fnv ^ ((dec_fnv << 15) | (dec_fnv >> 49));
    digest ^= ((uint64_t)enc_crc << 32) | (uint64_t)dec_crc;
    digest ^= stat_acc;
    return digest;
}
