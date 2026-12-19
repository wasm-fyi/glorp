#ifndef MAHJONG_HPP
#define MAHJONG_HPP

#include <stdint.h>

static constexpr int NUM_TILES = 34;

struct Hand34 {
    uint8_t counts[36]; /* padded to 36 for 16-byte SIMD alignment */
};

struct DiscardEval {
    int discard_tile;
    int shanten;
    int ukeire_tiles;
    int ukeire_kinds;
    uint32_t wait_mask_lo;
    uint32_t wait_mask_hi;
};

struct HandAnalysis {
    int shanten_std;
    int shanten_chiitoi;
    int shanten_kokushi;
    int shanten_best;
    int ukeire_tiles;
    int ukeire_kinds;
    DiscardEval best_discard;
};

int shanten_standard(const Hand34 &h, int num_melds_open = 0);
int shanten_chiitoitsu(const Hand34 &h);
int shanten_kokushi(const Hand34 &h);
int shanten_overall(const Hand34 &h, int num_melds_open = 0);

void analyze_hand13(const Hand34 &h, const Hand34 &visible_pool, HandAnalysis *out);
void analyze_hand14(const Hand34 &h, const Hand34 &visible_pool, HandAnalysis *out);

#endif
