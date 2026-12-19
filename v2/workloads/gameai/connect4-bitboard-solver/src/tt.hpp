#pragma once

#include "bitboard.hpp"
#include <stdint.h>

namespace c4 {

enum TTFlag : uint8_t {
    TT_EMPTY = 0,
    TT_EXACT = 1,
    TT_LOWER = 2,
    TT_UPPER = 3,
};

struct alignas(16) TTSlot {
    uint64_t key;
    uint32_t tag;
    int8_t value;
    uint8_t flag;
    uint8_t work;
    uint8_t best_col;
};

struct TTBucket {
    TTSlot slots[2];
};

class TranspositionTable {
public:
    static constexpr uint32_t NUM_BUCKETS = 1u << 16; // 65,536 buckets * 2 slots = 131,072 slots (2 MiB)
    static constexpr uint32_t MASK = NUM_BUCKETS - 1u;

    void init();
    uint64_t zobrist_hash(const Position& pos) const;
    bool probe(uint64_t key, uint64_t zhash, int8_t& out_val, uint8_t& out_flag, uint8_t& out_col) const;
    void store(uint64_t key, uint64_t zhash, int8_t val, uint8_t flag, uint8_t work, uint8_t best_col);

    uint64_t hits() const { return hits_; }
    uint64_t stores() const { return stores_; }

private:
    TTBucket* buckets_ = nullptr;
    uint64_t zobrist_stones_[WIDTH * HEIGHT][2]{};
    uint64_t zobrist_turn_ = 0;
    uint64_t hits_ = 0;
    uint64_t stores_ = 0;
};

} // namespace c4
