#ifndef HOLDEM_INFOSET_HPP
#define HOLDEM_INFOSET_HPP

#include <stdint.h>
#include <stddef.h>

namespace cfr {

struct alignas(16) InfoSet {
    float regret_sum[4];
    float strategy_sum[4];
    float cur_strategy[4];
    uint64_t key;
    uint32_t num_actions;
    uint32_t visits;
    uint8_t occupied;
    uint8_t pad[7];
};

// Open-addressed hash table of poker information sets backed by glorp_calloc arena.
struct InfoSetTable {
    InfoSet* slots;
    uint32_t capacity; // power of 2
    uint32_t mask;
    uint32_t count;
    uint32_t fallback_exceptions; // count of Wasm 3.0 exception simplex recoveries

    void init(uint32_t cap_pow2);
    InfoSet* get_or_create(uint64_t key, uint32_t num_actions);
    const InfoSet* find(uint64_t key) const;
};

// Hash (variant, player, street, canonical_bucket, history_len, history) via vendored XXH3_64bits
uint64_t make_infoset_key(
    uint8_t variant,
    uint8_t player,
    uint8_t street,
    uint32_t canon_bucket,
    uint8_t hist_len,
    uint64_t history
);

// Compute current mixed strategy via CFR+ Regret Matching+ using Wasm 3.0 exceptions + tail-call
void compute_regret_matching_plus(InfoSet& is, InfoSetTable& table);

// Accumulate linear-weighted average strategy using relaxed-simd f32x4.relaxed_madd
void accumulate_strategy_simd(InfoSet& is, float weight);

// Update CFR+ cumulative regrets (floored at 0) using relaxed-simd + simd128
void update_regrets_cfr_plus_simd(
    InfoSet& is,
    const float action_utils[4],
    float node_util,
    float opp_reach
);

// Extract normalized average strategy (falls back to uniform via Wasm 3.0 exception simplex projector)
void get_average_strategy(const InfoSet* is, uint32_t num_actions, float out_strat[4]);

// Quantize average strategy into 0..10000 basis points via saturating-float-to-int SIMD
void quantize_strategy_bps_simd(const float strat[4], int32_t out_bps[4]);

} // namespace cfr

#endif // HOLDEM_INFOSET_HPP
