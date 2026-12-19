#include "glorp_shim.h"
#include "hat_trie.h"
#include "xxhash.h"

/* Freestanding wasm64 compiler-rt helper for 128-bit multiplication */
unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t al = (uint64_t)a;
    uint64_t ah = (uint64_t)(a >> 64);
    uint64_t bl = (uint64_t)b;
    uint64_t bh = (uint64_t)(b >> 64);
    uint64_t a0 = al & 0xFFFFFFFFULL, a1 = al >> 32;
    uint64_t b0 = bl & 0xFFFFFFFFULL, b1 = bl >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + al * bh + ah * bl;
    return ((unsigned __int128)hi << 64) | lo;
}

static size_t synth_key(uint64_t *rng, uint32_t idx, uint8_t *out) {
    static const char *prefixes[8] = {
        "api/v3/users/", "api/v3/orders/", "db/shard01/tbl/", "db/shard02/idx/",
        "metrics/cpu/", "metrics/mem/", "cdn/edge/us/", "cdn/edge/eu/"
    };
    static const size_t plen[8] = {13, 14, 15, 15, 12, 12, 12, 12};

    size_t p = idx & 7u;
    size_t n = 0;
    for (size_t i = 0; i < plen[p]; i++) out[n++] = (uint8_t)prefixes[p][i];

    uint64_t r = glorp_splitmix64(rng);
    uint32_t extra = 6u + (uint32_t)(r % 14u);
    for (uint32_t i = 0; i < extra; i++) {
        uint32_t sym = (uint32_t)((r >> ((i & 7u) * 6u)) ^ (idx + i * 31u)) % 36u;
        out[n++] = (uint8_t)(sym < 10u ? ('0' + sym) : ('a' + (sym - 10u)));
    }
    return n;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    HatTrie *t = hat_create();
    uint64_t rng = 0x4A7713006400CAFEULL;
    uint8_t keybuf[64];

    const uint32_t N = 4096;
    uint64_t insert_acc = 0;
    for (uint32_t i = 0; i < N; i++) {
        size_t len = synth_key(&rng, i, keybuf);
        uint64_t val = ((uint64_t)i << 32) ^ XXH64(keybuf, len, 0x11223344ULL);
        if (hat_insert(t, keybuf, len, val)) {
            insert_acc++;
        }
    }

    /* Update a deterministic subset */
    rng = 0x4A7713006400CAFEULL;
    uint64_t lookup_hits = 0;
    uint64_t val_xor = 0;
    for (uint32_t i = 0; i < N; i++) {
        size_t len = synth_key(&rng, i, keybuf);
        uint64_t expected = ((uint64_t)i << 32) ^ XXH64(keybuf, len, 0x11223344ULL);
        if ((i & 7u) == 0u) {
            uint64_t new_val = expected ^ 0xA5A5A5A55A5A5A5AULL;
            hat_insert(t, keybuf, len, new_val);
            expected = new_val;
        }
        uint64_t got = 0;
        if (hat_lookup(t, keybuf, len, &got) && got == expected) {
            lookup_hits++;
            val_xor ^= got;
        }
    }

    /* Negative lookups */
    uint64_t neg_misses = 0;
    for (uint32_t i = 0; i < 256; i++) {
        uint8_t miss[24] = "missing/hat/key/";
        miss[16] = (uint8_t)('a' + (i & 15u));
        miss[17] = (uint8_t)('0' + ((i >> 4) & 7u));
        uint64_t dummy = 0;
        if (!hat_lookup(t, miss, 18, &dummy)) {
            neg_misses++;
        }
    }

    size_t sorted_count = 0;
    uint64_t sorted_dig = hat_sorted_digest(t, &sorted_count);

    uint64_t summary[9];
    summary[0] = (uint64_t)t->size;
    summary[1] = insert_acc;
    summary[2] = lookup_hits;
    summary[3] = neg_misses;
    summary[4] = (uint64_t)sorted_count;
    summary[5] = sorted_dig;
    summary[6] = val_xor;
    summary[7] = ((uint64_t)t->pure_bursts << 32) | (uint64_t)t->hybrid_bursts;
    summary[8] = ((uint64_t)t->num_nodes << 32) | (uint64_t)t->num_buckets;

    return XXH64(summary, sizeof(summary), 0x4A77721E64649999ULL);
}
