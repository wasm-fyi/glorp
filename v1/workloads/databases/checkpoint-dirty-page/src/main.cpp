#include "glorp_shim.h"
#include "checkpoint.hpp"
#include <stddef.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto* coord = new db::FuzzyCheckpointCoordinator();
    if (!coord) return 0xDEAD0001ULL;
    coord->init();

    uint64_t rng = 0x43484B505F323032ULL;

    // Phase 1: Start initial transactions & dirty pages
    for (uint32_t tx = 1; tx <= 12; tx++) {
        if (coord->tx_begin(tx) == 0) return 0xDEAD0002ULL;
    }

    for (uint32_t round = 0; round < 6; round++) {
        // Generate workload writes before checkpoint
        for (uint32_t step = 0; step < 80; step++) {
            uint64_t z = glorp_splitmix64(&rng);
            uint32_t tx = 1 + (static_cast<uint32_t>(z) % 12);
            uint32_t page = static_cast<uint32_t>((z >> 8) % db::NUM_PAGES);
            uint32_t word = static_cast<uint32_t>((z >> 16) % db::PAGE_WORDS);
            uint32_t xval = static_cast<uint32_t>(z >> 32);
            if (coord->tx_update(tx, page, word, xval) == 0) return 0xDEAD0003ULL;
        }

        // Begin fuzzy checkpoint WITHOUT halting concurrent transactions
        coord->begin_fuzzy_checkpoint();

        // Interleave incremental dirty-page flushing with concurrent writes & commits
        for (uint32_t sub = 0; sub < 8; sub++) {
            coord->flush_dirty_batch(6);

            for (uint32_t w = 0; w < 10; w++) {
                uint64_t z = glorp_splitmix64(&rng);
                uint32_t tx = 1 + (static_cast<uint32_t>(z) % 12);
                uint32_t page = static_cast<uint32_t>((z >> 8) % db::NUM_PAGES);
                uint32_t word = static_cast<uint32_t>((z >> 16) % db::PAGE_WORDS);
                uint32_t xval = static_cast<uint32_t>(z >> 32);
                if (coord->tx_update(tx, page, word, xval) == 0) return 0xDEAD0004ULL;
            }

            if ((sub & 1u) == 1u) {
                uint32_t commit_tx = 1 + ((round * 4 + sub) % 12);
                coord->tx_commit(commit_tx);
                coord->tx_begin(commit_tx);
            }
        }

        if (!coord->end_fuzzy_checkpoint()) return 0xDEAD0005ULL;
        if (!coord->verify_crash_recovery()) return 0xDEAD0006ULL;
    }

    uint64_t res = coord->digest();
    delete coord;
    return res;
}
