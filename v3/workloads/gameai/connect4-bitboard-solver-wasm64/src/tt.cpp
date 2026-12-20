#include "tt.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

namespace c4 {

void TranspositionTable::init() {
    buckets_ = static_cast<TTBucket*>(glorp_calloc(NUM_BUCKETS, sizeof(TTBucket)));
    hits_ = 0;
    stores_ = 0;

    // Deterministic Zobrist table seeded via XXH64.
    for (int cell = 0; cell < WIDTH * HEIGHT; ++cell) {
        uint32_t seed0 = uint32_t(0xC4000000u + cell * 2);
        uint32_t seed1 = uint32_t(0xC4000001u + cell * 2);
        zobrist_stones_[cell][0] = XXH64(&seed0, sizeof(seed0), 0x9E3779B97F4A7C15ULL);
        zobrist_stones_[cell][1] = XXH64(&seed1, sizeof(seed1), 0xBF58476D1CE4E5B9ULL);
    }
    uint32_t turn_seed = 0x517CC1B7u;
    zobrist_turn_ = XXH64(&turn_seed, sizeof(turn_seed), 0x94D049BB133111EBULL);
}

uint64_t TranspositionTable::zobrist_hash(const Position& pos) const {
    uint64_t h = (pos.moves & 1u) ? zobrist_turn_ : 0ULL;
    uint64_t m = pos.mask;
    uint64_t p0 = pos.current_position;
    while (m) {
        int bit = __builtin_ctzll(m);
        m &= m - 1;
        int col = bit / (HEIGHT + 1);
        int row = bit % (HEIGHT + 1);
        int cell = col * HEIGHT + row;
        int side = (p0 >> bit) & 1ULL;
        h ^= zobrist_stones_[cell][side];
    }
    // Fold key() via fast avalanche to preserve full 64-bit entropy.
    uint64_t k = pos.key();
    h ^= (k * 0x9E3779B97F4A7C15ULL);
    return h ^ (h >> 30);
}

bool TranspositionTable::probe(uint64_t key, uint64_t zhash, int8_t& out_val, uint8_t& out_flag, uint8_t& out_col) const {
    uint32_t idx = uint32_t(zhash) & MASK;
    uint32_t tag = uint32_t(zhash >> 32);
    const TTBucket& b = buckets_[idx];

    // Vectorized SIMD128 key comparison across the 2 slots in the bucket.
    v128_t kvec = wasm_i64x2_splat(int64_t(key));
    v128_t bkeys = wasm_v128_load(&b.slots[0].key);
    // Load slot1.key into lane 1 using unaligned/explicit lane construction.
    v128_t slot_keys = wasm_i64x2_make(int64_t(b.slots[0].key), int64_t(b.slots[1].key));
    (void)bkeys;
    v128_t eq_mask = wasm_i64x2_eq(kvec, slot_keys);
    int mask = wasm_i64x2_bitmask(eq_mask);

    if (mask & 1) {
        const TTSlot& s = b.slots[0];
        if (s.flag != TT_EMPTY && s.tag == tag) {
            out_val = s.value;
            out_flag = s.flag;
            out_col = s.best_col;
            return true;
        }
    }
    if (mask & 2) {
        const TTSlot& s = b.slots[1];
        if (s.flag != TT_EMPTY && s.tag == tag) {
            out_val = s.value;
            out_flag = s.flag;
            out_col = s.best_col;
            return true;
        }
    }
    return false;
}

void TranspositionTable::store(uint64_t key, uint64_t zhash, int8_t val, uint8_t flag, uint8_t work, uint8_t best_col) {
    uint32_t idx = uint32_t(zhash) & MASK;
    uint32_t tag = uint32_t(zhash >> 32);
    TTBucket& b = buckets_[idx];
    ++stores_;

    // 2-slot replacement policy:
    // Slot 0: replace if same key or empty or higher work (depth-preferred).
    // Slot 1: always-replace slot for recent nodes.
    TTSlot& s0 = b.slots[0];
    TTSlot& s1 = b.slots[1];

    if (s0.flag == TT_EMPTY || (s0.key == key && s0.tag == tag) || work >= s0.work) {
        if (s0.flag != TT_EMPTY && !(s0.key == key && s0.tag == tag)) {
            s1 = s0; // Demote previous deep entry to slot 1.
        }
        s0.key = key;
        s0.tag = tag;
        s0.value = val;
        s0.flag = flag;
        s0.work = work;
        s0.best_col = best_col;
    } else {
        s1.key = key;
        s1.tag = tag;
        s1.value = val;
        s1.flag = flag;
        s1.work = work;
        s1.best_col = best_col;
    }
}

} // namespace c4
