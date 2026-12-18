#include "mtf.h"

static void mtf_init_alphabet(uint8_t list[256]) {
    for (uint32_t i = 0; i < 256u; ++i) {
        list[i] = (uint8_t)i;
    }
}

void mtf_encode(const uint8_t *in, uint8_t *out, uint32_t len, mtf_stats_t *stats) {
    uint8_t list[256];
    mtf_init_alphabet(list);

    uint32_t zeros = 0u;
    uint32_t small = 0u;

    for (uint32_t i = 0; i < len; ++i) {
        uint8_t sym = in[i];
        uint32_t idx = 0u;
        while (list[idx] != sym) {
            ++idx;
        }
        out[i] = (uint8_t)idx;
        if (idx == 0u) ++zeros;
        if (idx <= 3u) ++small;

        for (uint32_t k = idx; k > 0u; --k) {
            list[k] = list[k - 1u];
        }
        list[0] = sym;
    }

    if (stats) {
        stats->zero_count = zeros;
        stats->small_count = small;
    }
}

void mtf_decode(const uint8_t *in, uint8_t *out, uint32_t len) {
    uint8_t list[256];
    mtf_init_alphabet(list);

    for (uint32_t i = 0; i < len; ++i) {
        uint32_t idx = (uint32_t)in[i];
        uint8_t sym = list[idx];
        out[i] = sym;

        for (uint32_t k = idx; k > 0u; --k) {
            list[k] = list[k - 1u];
        }
        list[0] = sym;
    }
}
