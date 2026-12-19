#include "ribbon.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t *pos_keys = (uint64_t *)glorp_malloc(RIBBON_NUM_KEYS * sizeof(uint64_t));
    uint64_t *neg_keys = (uint64_t *)glorp_malloc(RIBBON_NUM_KEYS * sizeof(uint64_t));

    uint64_t rng = 0x424c4f4f4d524942ULL;
    for (uint32_t i = 0; i < RIBBON_NUM_KEYS; i++) {
        /* Synthesize 64k edge blocklist CIDR/IPv6-prefix signatures */
        pos_keys[i] = glorp_splitmix64(&rng);
        neg_keys[i] = glorp_splitmix64(&rng) ^ 0xA5A55A5AF0F00F0FULL;
    }

    RibbonFilter rf{};
    rf.num_slots = RIBBON_NUM_SLOTS;
    rf.seed = 0;
    rf.sol = nullptr;

    bool built = rf.build(pos_keys, RIBBON_NUM_KEYS);
    uint32_t tp = built ? ribbon_query_batch(&rf, pos_keys, RIBBON_NUM_KEYS) : 0u;
    uint32_t fp = built ? ribbon_query_batch(&rf, neg_keys, RIBBON_NUM_KEYS) : 0u;

    uint64_t sol_hash = XXH64(rf.sol, rf.num_slots, rf.seed);
    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, built ? 1ULL : 0ULL);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)tp << 32) | fp);
    acc = glorp_fnv1a64_u64(acc, sol_hash);
    return acc;
}
