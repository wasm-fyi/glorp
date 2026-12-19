#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "mahjong.hpp"

static Hand34 make_hand(const int *tiles, int n) {
    Hand34 h{};
    for (int i = 0; i < n; i++) {
        int t = tiles[i];
        if (t >= 0 && t < NUM_TILES && h.counts[t] < 4) {
            h.counts[t]++;
        }
    }
    return h;
}

static uint64_t fold_analysis(uint64_t digest, const HandAnalysis &a) {
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.shanten_std);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.shanten_chiitoi);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.shanten_kokushi);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.shanten_best);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.ukeire_tiles);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.ukeire_kinds);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)a.best_discard.discard_tile);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)a.best_discard.wait_mask_lo);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)a.best_discard.wait_mask_hi);
    return digest;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();
    HandAnalysis res{};

    /* 1. Classic 13-tile Chinitsu (pure Manzu 1112345678999 -> 9-way chuuren tenpai!) */
    const int chuuren[13] = {0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 8, 8};
    Hand34 h_chuuren = make_hand(chuuren, 13);
    analyze_hand13(h_chuuren, h_chuuren, &res);
    digest = fold_analysis(digest, res);

    /* 2. Complex 14-tile Chinitsu (Souzu 18..26): tests deep standard decomposition & discard ukeire */
    const int chinitsu14[14] = {19, 19, 20, 20, 21, 22, 22, 23, 24, 24, 25, 25, 26, 28};
    Hand34 h_chin14 = make_hand(chinitsu14, 14);
    analyze_hand14(h_chin14, h_chin14, &res);
    digest = fold_analysis(digest, res);

    /* 3. Chiitoitsu vs Standard Iishanten dilemma (14 tiles) */
    const int chiitoi14[14] = {1, 1, 4, 4, 11, 11, 14, 14, 20, 20, 23, 24, 31, 31};
    Hand34 h_chiitoi = make_hand(chiitoi14, 14);
    analyze_hand14(h_chiitoi, h_chiitoi, &res);
    digest = fold_analysis(digest, res);

    /* 4. Kokushi Musou 13-way tenpai (13 tiles) and 1-shanten (14 tiles) */
    const int kokushi13[13] = {0, 8, 9, 17, 18, 26, 27, 28, 29, 30, 31, 32, 33};
    Hand34 h_kok13 = make_hand(kokushi13, 13);
    analyze_hand13(h_kok13, h_kok13, &res);
    digest = fold_analysis(digest, res);

    const int kokushi14[14] = {0, 8, 9, 17, 18, 26, 27, 28, 29, 30, 31, 32, 4, 13};
    Hand34 h_kok14 = make_hand(kokushi14, 14);
    analyze_hand14(h_kok14, h_kok14, &res);
    digest = fold_analysis(digest, res);

    /* 5. Deterministic 136-tile wall shuffle & 16-hand discard/draw simulation */
    uint8_t wall[136];
    for (int i = 0; i < 136; i++) wall[i] = (uint8_t)(i >> 2);
    uint64_t rng = 0x5249494348494D4AULL;
    for (int i = 135; i > 0; i--) {
        int j = (int)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
        uint8_t tmp = wall[i];
        wall[i] = wall[j];
        wall[j] = tmp;
    }

    int cursor = 0;
    for (int round = 0; round < 16; round++) {
        Hand34 h{};
        Hand34 vis{};
        for (int k = 0; k < 14; k++) {
            uint8_t t = wall[(cursor + k) % 136];
            h.counts[t]++;
            vis.counts[t]++;
        }
        /* Also mark 4 dora/pond tiles visible in pool */
        for (int k = 14; k < 18; k++) {
            uint8_t t = wall[(cursor + k) % 136];
            if (vis.counts[t] < 4) vis.counts[t]++;
        }
        cursor = (cursor + 18) % 136;

        analyze_hand14(h, vis, &res);
        digest = fold_analysis(digest, res);
    }

    uint64_t wall_hash = XXH64(wall, sizeof(wall), 0x4D41484AULL);
    return glorp_fnv1a64_u64(digest, wall_hash);
}
