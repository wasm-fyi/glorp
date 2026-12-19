#include "infoset.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <wasm_simd128.h>

extern "C" {
// Provided by src/cfr_v3.wat via wasm-merge (Wasm 3.0 exceptions + tail-call + extended-const)
int32_t cfr_v3_project_simplex(const float* in_ptr, float* out_ptr, int32_t n);
}

namespace cfr {

void InfoSetTable::init(uint32_t cap_pow2) {
    capacity = cap_pow2;
    mask = cap_pow2 - 1u;
    count = 0;
    fallback_exceptions = 0;
    slots = static_cast<InfoSet*>(glorp_calloc(cap_pow2, sizeof(InfoSet)));
}

uint64_t make_infoset_key(
    uint8_t variant,
    uint8_t player,
    uint8_t street,
    uint32_t canon_bucket,
    uint8_t hist_len,
    uint64_t history
) {
    struct KeyBlob {
        uint64_t history;
        uint32_t canon_bucket;
        uint8_t variant;
        uint8_t player;
        uint8_t street;
        uint8_t hist_len;
    };
    KeyBlob blob = {history, canon_bucket, variant, player, street, hist_len};
    uint64_t h = XXH64(&blob, sizeof(KeyBlob), 0x9E3779B97F4A7C15ULL);
    return h == 0 ? 1ULL : h;
}

InfoSet* InfoSetTable::get_or_create(uint64_t key, uint32_t num_actions) {
    uint32_t idx = static_cast<uint32_t>(key) & mask;
    for (uint32_t probe = 0; probe < capacity; ++probe) {
        InfoSet* s = &slots[idx];
        if (!s->occupied) {
            s->occupied = 1;
            s->key = key;
            s->num_actions = num_actions;
            s->visits = 0;
            v128_t zero = wasm_f32x4_splat(0.0f);
            wasm_v128_store(s->regret_sum, zero);
            wasm_v128_store(s->strategy_sum, zero);
            wasm_v128_store(s->cur_strategy, zero);
            ++count;
            return s;
        }
        if (s->key == key) {
            return s;
        }
        idx = (idx + 1u) & mask;
    }
    return &slots[0];
}

const InfoSet* InfoSetTable::find(uint64_t key) const {
    uint32_t idx = static_cast<uint32_t>(key) & mask;
    for (uint32_t probe = 0; probe < capacity; ++probe) {
        const InfoSet* s = &slots[idx];
        if (!s->occupied) {
            return nullptr;
        }
        if (s->key == key) {
            return s;
        }
        idx = (idx + 1u) & mask;
    }
    return nullptr;
}

void compute_regret_matching_plus(InfoSet& is, InfoSetTable& table) {
    int32_t rc = cfr_v3_project_simplex(
        is.regret_sum,
        is.cur_strategy,
        static_cast<int32_t>(is.num_actions)
    );
    if (rc != 0) {
        ++table.fallback_exceptions;
    }
}

void accumulate_strategy_simd(InfoSet& is, float weight) {
    if (weight <= 0.0f) {
        return;
    }
    v128_t strat = wasm_v128_load(is.cur_strategy);
    v128_t ssum = wasm_v128_load(is.strategy_sum);
    v128_t w = wasm_f32x4_splat(weight);
    // Wasm 3.0 Relaxed-SIMD FMA: strategy_sum = strat * weight + strategy_sum
    v128_t next = wasm_f32x4_relaxed_madd(strat, w, ssum);
    wasm_v128_store(is.strategy_sum, next);
}

void update_regrets_cfr_plus_simd(
    InfoSet& is,
    const float action_utils[4],
    float node_util,
    float opp_reach
) {
    v128_t r_old = wasm_v128_load(is.regret_sum);
    v128_t u_act = wasm_v128_load(action_utils);
    v128_t u_node = wasm_f32x4_splat(node_util);
    v128_t diff = wasm_f32x4_sub(u_act, u_node);
    v128_t reach = wasm_f32x4_splat(opp_reach);
    // r_cand = diff * opp_reach + r_old
    v128_t r_cand = wasm_f32x4_relaxed_madd(diff, reach, r_old);
    // CFR+ floors negative regrets to 0 at every update!
    v128_t zero = wasm_f32x4_splat(0.0f);
    v128_t r_plus = wasm_f32x4_max(r_cand, zero);
    wasm_v128_store(is.regret_sum, r_plus);

    // Clear unused lanes cleanly
    for (uint32_t a = is.num_actions; a < 4; ++a) {
        is.regret_sum[a] = 0.0f;
    }
    ++is.visits;
}

void get_average_strategy(const InfoSet* is, uint32_t num_actions, float out_strat[4]) {
    if (!is) {
        alignas(16) float zeros[4] = {0.0f, 0.0f, 0.0f, 0.0f};
        cfr_v3_project_simplex(zeros, out_strat, static_cast<int32_t>(num_actions));
        return;
    }
    cfr_v3_project_simplex(is->strategy_sum, out_strat, static_cast<int32_t>(num_actions));
}

void quantize_strategy_bps_simd(const float strat[4], int32_t out_bps[4]) {
    v128_t s = wasm_v128_load(strat);
    v128_t scale = wasm_f32x4_splat(10000.0f);
    v128_t half = wasm_f32x4_splat(0.5f);
    v128_t scaled = wasm_f32x4_relaxed_madd(s, scale, half);
    // Wasm saturating float-to-int (nontrapping-fptoint)
    v128_t q = wasm_i32x4_trunc_sat_f32x4(scaled);
    wasm_v128_store(out_bps, q);
}

} // namespace cfr
